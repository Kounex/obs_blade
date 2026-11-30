import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:obs_blade/types/classes/twitch/eventsub/automod_events.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_chat_message.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_chat_notification.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_poll_event.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_prediction_event.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_raid_event.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/chat_lifecycle_events.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_moderate_event.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/eventsub_envelope.dart';
import 'package:obs_blade/utils/general_helper.dart';
import 'package:obs_blade/utils/twitch/twitch_auth_service.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:obs_blade/utils/renewing_http_client.dart';

enum TwitchEventSubState { disconnected, connecting, connected, reconnecting }

/// Dedicated EventSub WebSocket session for chat messages + moderation
/// lifecycle events (`message_delete`, `clear_user_messages`, `clear`,
/// optionally `channel.moderate` v2 for the deleting-mod reveal).
/// Completely separate from the OBS WebSocket — owns its socket, keepalive
/// watchdog and reconnect backoff. [channelFactory] and [sleep] are
/// injectable for tests.
class TwitchEventSubService {
  static const String _wsUrl =
      'wss://eventsub.wss.twitch.tv/ws?keepalive_timeout_seconds=30';
  static const String _subscriptionsUrl =
      'https://api.twitch.tv/helix/eventsub/subscriptions';

  /// No message (not even a keepalive) for this long → treat as dead
  static const Duration _watchdogWindow = Duration(seconds: 75);
  static const Duration _maxBackoff = Duration(seconds: 30);

  /// Subscription types created on a fresh session, in POST order.
  /// `channel.chat.message` is mandatory — a failure routes to [onRevoked].
  /// The three lifecycle types are best-effort: failures are logged and
  /// degrade tombstones, never chat.
  static const List<String> _kSubscriptionTypes = <String>[
    'channel.chat.message',
    'channel.chat.notification',
    'channel.chat.message_delete',
    'channel.chat.clear_user_messages',
    'channel.chat.clear',
  ];
  static const String _kMessageType = 'channel.chat.message';

  /// `stream.online` / `stream.offline` v1 — the channel's on-air flips,
  /// pushed the moment they happen (no scope; condition is the
  /// broadcaster only). Best-effort like the lifecycle types.
  static const List<String> _kStreamTypes = <String>[
    'stream.online',
    'stream.offline',
  ];

  /// `channel.moderate` v2 — optional best-effort type after the channel
  /// chat suite, created only when [connect] passes `includeModeration`
  /// (the token must carry the full moderator:read bundle; condition
  /// uses `moderator_user_id`).
  static const String _kModerateType = 'channel.moderate';

  /// `automod.message.hold/.update` v2 — the AutoMod queue pair, created
  /// per selected channel when [connect] passes `includeAutoMod` (the
  /// token must carry `moderator:manage:automod`; the moderator condition
  /// slot pins the session user, valid for any channel they moderate).
  static const String _kAutoModHoldType = 'automod.message.hold';
  static const String _kAutoModUpdateType = 'automod.message.update';

  /// Activity feed types, always for the user's OWN channel (never follow
  /// [switchChannel]): version, the scope the token must carry, and
  /// whether the condition needs the moderator slot. Twitch EventSub
  /// reference (2026-10): follow is v2, hype train v2 (v1 deprecated).
  static const Map<String, ({String version, String scope, bool moderator})>
  kActivityTypes = {
    'channel.follow': (
      version: '2',
      scope: 'moderator:read:followers',
      moderator: true,
    ),

    /// Cheers AND Power-ups (`channel.cheer` misses Power-ups) - same
    /// scope, so old tokens with `bits:read` get them without a sign-in
    'channel.bits.use': (version: '1', scope: 'bits:read', moderator: false),
    'channel.channel_points_custom_reward_redemption.add': (
      version: '1',
      scope: 'channel:read:redemptions',
      moderator: false,
    ),
    'channel.hype_train.begin': (
      version: '2',
      scope: 'channel:read:hype_train',
      moderator: false,
    ),
    'channel.hype_train.progress': (
      version: '2',
      scope: 'channel:read:hype_train',
      moderator: false,
    ),
    'channel.hype_train.end': (
      version: '2',
      scope: 'channel:read:hype_train',
      moderator: false,
    ),
  };
  static const String _kNotificationType = 'channel.chat.notification';

  /// Outgoing raids - see [onOutgoingRaid].
  static const String _kRaidType = 'channel.raid';

  final http.Client _client;
  final WebSocketChannel Function(Uri) _channelFactory;
  final Future<void> Function(Duration) _sleep;

  final void Function(ChatMessageEvent event) onChatMessage;

  /// Chat notifications (subs, streaks, raids…) — best-effort; null skips.
  final void Function(ChatNotificationEvent event)? onChatNotification;

  /// Lifecycle callbacks — optional; a null callback skips parsing for
  /// that type (tests / non-lifecycle consumers).
  final void Function(ChatMessageDeleteEvent event)? onMessageDelete;
  final void Function(ChatClearUserMessagesEvent event)? onClearUserMessages;
  final void Function(ChatClearEvent event)? onChatClear;

  /// `channel.moderate` v2 — delete / timeout / ban (tombstone markers +
  /// delete actor reveal). Optional; a null callback skips parsing.
  final void Function(ChannelModerateEvent event)? onChannelModerate;

  /// `automod.message.hold/.update` v2 — AutoMod queue arrivals and
  /// resolutions. Optional; a null callback skips parsing.
  final void Function(AutoModMessageHoldEvent event)? onAutoModMessageHold;
  final void Function(AutoModMessageUpdateEvent event)? onAutoModMessageUpdate;

  /// `stream.online` (true) / `stream.offline` (false) for the chat's
  /// channel — null skips the subscriptions. Settable after construction
  /// (before [connect]) so the store can wire it without widening its
  /// factory seam.
  void Function(bool online)? onStreamStatus;

  /// Fresh access token before subscribing on a new session or channel.
  /// The token handed to [connect] expires (~4h) while the socket keeps
  /// reconnecting on its own, and a subscription POST with it would 401
  /// and read as a revoked session. Settable like [onStreamStatus];
  /// null keeps the [connect] token.
  Future<String> Function()? tokenProvider;

  /// Activity feed: every own-channel delivery of [activityTypes] plus
  /// the own channel's chat notifications (subs, gifts, raids), raw. Null
  /// skips the activity subscriptions entirely. Settable like
  /// [onStreamStatus].
  void Function(
    String type,
    Map<String, Object?> event,
    String messageId,
    DateTime sentAt,
  )?
  onActivity;

  /// Subset of [kActivityTypes] to subscribe (the store passes the ones
  /// its token has scopes for).
  Set<String> activityTypes = const <String>{};

  /// `channel.raid` v1 for the user's OWN outgoing raids (condition
  /// `from_broadcaster_user_id` only - both slots fail the request; no
  /// authorization required, cost 0 for the token's own user). Null
  /// skips the subscription; settable like [onStreamStatus]. Never
  /// follows [switchChannel].
  void Function(ChannelRaidEvent event)? onOutgoingRaid;

  /// `channel.poll.begin` / `.progress` / `.end` v1 for the user's OWN
  /// channel (condition `broadcaster_user_id`; `channel:read:polls` or
  /// `channel:manage:polls`; cost 0). Null skips the subscriptions;
  /// settable like [onStreamStatus]. Never follows [switchChannel].
  void Function(ChannelPollEvent event)? onPollEvent;

  /// `channel.prediction.begin` / `.progress` / `.lock` / `.end` v1 for
  /// the user's OWN channel (condition `broadcaster_user_id`;
  /// `channel:read:predictions` or `channel:manage:predictions`; cost 0).
  /// Null skips the subscriptions; like [onPollEvent].
  void Function(ChannelPredictionEvent event)? onPredictionEvent;

  final void Function(TwitchEventSubState state) onStateChanged;

  /// Subscription revoked by Twitch (e.g. `authorization_revoked`) or
  /// creation failed (`subscription_failed:<status>`)
  final void Function(String reason) onRevoked;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _socketSub;

  /// Opened at `session_reconnect`'s url while [_channel] stays up until
  /// the pending socket receives `session_welcome` (Twitch open-before-close).
  WebSocketChannel? _pendingReconnectChannel;
  StreamSubscription<dynamic>? _pendingReconnectSub;
  Timer? _watchdog;

  String? _accessToken;

  /// The session's authenticated user — keepalive of `user_id` in chat
  /// conditions and BOTH slots of the own-channel `channel.moderate` sub.
  String? _userId;

  /// The channel chat is read from / sent to — `broadcaster_user_id` in
  /// the chat + lifecycle conditions. Own id in single-chat mode, any
  /// added channel after a multi-chat [switchChannel].
  String? _broadcasterId;
  bool _includeModeration = false;
  bool _includeAutoMod = false;
  String? _sessionId;

  /// Channel-scoped ids created on the current session (message +
  /// whichever lifecycle subscriptions succeeded) — resume check, channel
  /// switch teardown + best-effort cleanup. The moderate sub is tracked
  /// separately: it is own-channel and never channel-scoped.
  List<String> _subscriptionIds = <String>[];

  /// The own-channel `channel.moderate` v2 subscription id — untouched by
  /// [switchChannel], deleted on [dispose].
  String? _moderateSubscriptionId;

  /// Own-channel activity subscriptions - like the moderate sub, untouched
  /// by [switchChannel].
  List<String> _activitySubscriptionIds = <String>[];

  /// Own-channel `channel.chat.notification`, only while ANOTHER channel
  /// is viewed (the channel-scoped one covers the own channel otherwise;
  /// a second sub with the same condition is a 409).
  String? _ownNotificationSubscriptionId;

  /// Own outgoing `channel.raid` - like the moderate sub, untouched by
  /// [switchChannel].
  String? _outgoingRaidSubscriptionId;

  /// Own-channel poll / prediction subscriptions - like the raid sub,
  /// untouched by [switchChannel].
  List<String> _voteSubscriptionIds = <String>[];
  int _reconnectAttempts = 0;
  bool _disposed = false;

  TwitchEventSubService({
    required this.onChatMessage,
    this.onChatNotification,
    this.onMessageDelete,
    this.onClearUserMessages,
    this.onChatClear,
    this.onChannelModerate,
    this.onAutoModMessageHold,
    this.onAutoModMessageUpdate,
    this.onStreamStatus,
    required this.onStateChanged,
    required this.onRevoked,
    http.Client? client,
    WebSocketChannel Function(Uri)? channelFactory,
    Future<void> Function(Duration)? sleep,
  }) : _client = client ?? RenewingHttpClient(),
       _channelFactory = channelFactory ?? WebSocketChannel.connect,
       _sleep = sleep ?? Future.delayed;

  Future<void> connect({
    required String accessToken,
    required String userId,
    required String broadcasterId,
    bool includeModeration = false,
    bool includeAutoMod = false,
  }) async {
    this._accessToken = accessToken;
    this._userId = userId;
    this._broadcasterId = broadcasterId;
    this._includeModeration = includeModeration;
    this._includeAutoMod = includeAutoMod;
    this._disposed = false;
    this._reconnectAttempts = 0;
    this._openSocket(Uri.parse(_wsUrl));
  }

  /// Move the chat to another channel ON THE SAME websocket session
  /// (multi-chat switch): the channel-scoped subscriptions are deleted
  /// best-effort and re-created with [broadcasterId]; the own-channel
  /// `channel.moderate` sub is not channel-scoped and stays untouched.
  Future<void> switchChannel(String broadcasterId) async {
    final subscriptionIds = List<String>.of(this._subscriptionIds);
    this._subscriptionIds = <String>[];
    final token = this._accessToken;
    if (token != null) {
      for (final id in subscriptionIds) {
        try {
          await this._client.delete(
            Uri.parse('$_subscriptionsUrl?id=$id'),
            headers: TwitchAuthService.helixHeaders(token),
          );
        } catch (_) {
          // best effort — Twitch drops them anyway once superseded
        }
      }
    }
    this._broadcasterId = broadcasterId;
    await this._refreshAccessToken();

    /// Back on the own channel: its channel-scoped notification sub takes
    /// over - the own-scoped one has the same condition (409) and goes.
    if (broadcasterId == this._userId) {
      await this._deleteOwnNotificationSubscription();
    }
    final subscribed = await this._createChannelSubscriptions();
    if (subscribed) await this._ensureOwnNotificationSubscription();

    /// The store shows a connecting state during the switch — the socket
    /// never left the session, so a successful re-subscription is the live
    /// signal (a mandatory failure already routed to [onRevoked]).
    if (subscribed) this.onStateChanged(TwitchEventSubState.connected);
  }

  void _openSocket(Uri uri) {
    if (this._disposed) return;
    this.onStateChanged(
      this._reconnectAttempts == 0
          ? TwitchEventSubState.connecting
          : TwitchEventSubState.reconnecting,
    );
    this._channel = this._channelFactory(uri);
    this._socketSub = this._channel!.stream.listen(
      this._handleRawMessage,
      onDone: this._handleDisconnect,
      onError: (_) => this._handleDisconnect(),
      cancelOnError: true,
    );
    this._resetWatchdog();
  }

  void _handleRawMessage(dynamic raw) {
    this._resetWatchdog();

    Map<String, dynamic> decoded;
    try {
      decoded = json.decode(raw as String) as Map<String, dynamic>;
    } catch (e) {
      GeneralHelper.advLog('Twitch EventSub: undecodable message - $e');
      return;
    }

    final envelope = EventSubEnvelope.fromJson(decoded);
    switch (envelope.metadata.messageType) {
      case 'session_welcome':
        this._handleWelcome(envelope.payload);
        break;
      case 'session_keepalive':
        break; // watchdog already reset
      case 'notification':
        this._handleNotification(envelope);
        break;
      case 'session_reconnect':
        this._handleReconnectRequest(envelope.payload);
        break;
      case 'revocation':
        this._handleRevocation(envelope.payload);
        break;
      default:
        GeneralHelper.advLog(
          'Twitch EventSub: unknown message_type '
          '${envelope.metadata.messageType}',
        );
    }
  }

  Future<void> _handleWelcome(Map<String, Object?> payload) async {
    final session = payload['session'] as Map<String, dynamic>;
    final sessionId = session['id'] as String;
    final resumed =
        sessionId == this._sessionId && this._subscriptionIds.isNotEmpty;
    this._sessionId = sessionId;
    this._reconnectAttempts = 0;
    this.onStateChanged(TwitchEventSubState.connected);

    /// A socket opened from `session_reconnect`'s reconnect_url resumes the
    /// session with subscriptions intact — only subscribe on fresh sessions.
    if (!resumed) {
      await this._refreshAccessToken();
      await this._createSubscriptions();
    }
  }

  /// Pull a current token from [tokenProvider]. A failure keeps the one
  /// we have — if it is really dead, the subscription POST says so.
  Future<void> _refreshAccessToken() async {
    final provider = this.tokenProvider;
    if (provider == null) return;
    try {
      this._accessToken = await provider();
    } catch (e) {
      GeneralHelper.logFailure('Twitch EventSub token refresh failed', e);
    }
  }

  void _handleNotification(EventSubEnvelope envelope) {
    final type = envelope.metadata.subscriptionType;
    try {
      switch (type) {
        case 'channel.chat.message':
          this.onChatMessage(
            ChatMessageEvent.fromJson(
              envelope.payload['event'] as Map<String, Object?>,
            ).copyWith(receivedAt: envelope.metadata.messageTimestamp),
          );
        case 'channel.chat.notification':
          final eventJson = Map<String, dynamic>.from(
            envelope.payload['event'] as Map,
          );
          final noticeBroadcaster = '${eventJson['broadcaster_user_id']}';
          final activity = this.onActivity;
          if (activity != null && noticeBroadcaster == this._userId) {
            activity(
              _kNotificationType,
              Map<String, Object?>.from(eventJson),
              envelope.metadata.messageId,
              envelope.metadata.messageTimestamp ?? DateTime.now(),
            );
          }

          /// The own-scoped sub delivers the own channel's notices while
          /// another channel is viewed - those are feed-only, never rows
          /// in the viewed channel's chat.
          final callback = this.onChatNotification;
          if (callback != null && noticeBroadcaster == this._broadcasterId) {
            final event = ChatNotificationEvent.fromJson(
              Map<String, Object?>.from(eventJson),
            );
            if (event.noticeType == 'announcement' ||
                event.noticeType == 'shared_chat_announcement') {
              GeneralHelper.advLog(
                'Twitch announcement color='
                '${event.announcement?.color ?? 'null'} '
                'raw=${eventJson['announcement'] ?? eventJson['shared_chat_announcement']}',
              );
            }
            callback(event);
          }
        case 'channel.chat.message_delete':
          final callback = this.onMessageDelete;
          if (callback != null) {
            callback(
              ChatMessageDeleteEvent.fromJson(
                envelope.payload['event'] as Map<String, Object?>,
              ),
            );
          }
        case 'channel.chat.clear_user_messages':
          final callback = this.onClearUserMessages;
          if (callback != null) {
            callback(
              ChatClearUserMessagesEvent.fromJson(
                envelope.payload['event'] as Map<String, Object?>,
              ),
            );
          }
        case 'channel.chat.clear':
          final callback = this.onChatClear;
          if (callback != null) {
            callback(
              ChatClearEvent.fromJson(
                envelope.payload['event'] as Map<String, Object?>,
              ),
            );
          }
        case 'channel.moderate':
          final callback = this.onChannelModerate;
          if (callback != null) {
            callback(
              ChannelModerateEvent.fromJson(
                envelope.payload['event'] as Map<String, Object?>,
              ),
            );
          }
        case final activityType? when kActivityTypes.containsKey(activityType):
          this.onActivity?.call(
            activityType,
            Map<String, Object?>.from(envelope.payload['event'] as Map),
            envelope.metadata.messageId,
            envelope.metadata.messageTimestamp ?? DateTime.now(),
          );
        case _kRaidType:
          final event = envelope.payload['event'];
          final raid = event is Map
              ? ChannelRaidEvent.tryParse(Map<String, Object?>.from(event))
              : null;
          if (raid != null && raid.fromBroadcasterId == this._userId) {
            this.onOutgoingRaid?.call(raid);
          }
        case final pollType? when ChannelPollEvent.types.containsKey(pollType):
          final poll = ChannelPollEvent.tryParse(
            pollType,
            envelope.payload['event'],
          );
          if (poll != null && poll.poll.broadcasterId == this._userId) {
            this.onPollEvent?.call(poll);
          }
        case final predictionType?
            when ChannelPredictionEvent.types.containsKey(predictionType):
          final prediction = ChannelPredictionEvent.tryParse(
            predictionType,
            envelope.payload['event'],
          );
          if (prediction != null &&
              prediction.prediction.broadcasterId == this._userId) {
            this.onPredictionEvent?.call(prediction);
          }
        case 'stream.online':
          this.onStreamStatus?.call(true);
        case 'stream.offline':
          this.onStreamStatus?.call(false);
        case 'automod.message.hold':
          final callback = this.onAutoModMessageHold;
          if (callback != null) {
            callback(
              AutoModMessageHoldEvent.fromJson(
                envelope.payload['event'] as Map<String, Object?>,
              ),
            );
          }
        case 'automod.message.update':
          final callback = this.onAutoModMessageUpdate;
          if (callback != null) {
            callback(
              AutoModMessageUpdateEvent.fromJson(
                envelope.payload['event'] as Map<String, Object?>,
              ),
            );
          }
      }
    } catch (e) {
      GeneralHelper.logFailure(
        'Twitch EventSub event dropped (unparseable)',
        '$type: $e',
      );
    }
  }

  void _handleReconnectRequest(Map<String, Object?> payload) {
    final session = payload['session'] as Map<String, dynamic>;
    final reconnectUrl = session['reconnect_url'] as String?;
    if (reconnectUrl == null) {
      this._handleDisconnect();
      return;
    }
    this._openPendingReconnect(Uri.parse(reconnectUrl));
  }

  /// Twitch: connect to [reconnect_url] first, keep the old socket until
  /// the new one welcomes, then close the old one. Closing first creates
  /// a delivery hole for chat notifications.
  void _openPendingReconnect(Uri uri) {
    if (this._disposed) return;
    this._cancelPendingReconnect();
    this.onStateChanged(TwitchEventSubState.reconnecting);

    final pending = this._channelFactory(uri);
    this._pendingReconnectChannel = pending;
    this._pendingReconnectSub = pending.stream.listen(
      this._handlePendingReconnectRaw,
      onDone: this._onPendingReconnectClosed,
      onError: (_) => this._onPendingReconnectClosed(),
      cancelOnError: true,
    );
  }

  void _handlePendingReconnectRaw(dynamic raw) {
    this._resetWatchdog();

    /// After promote, this subscription is the active socket — same path.
    if (this._pendingReconnectChannel == null) {
      this._handleRawMessage(raw);
      return;
    }

    Map<String, dynamic> decoded;
    try {
      decoded = json.decode(raw as String) as Map<String, dynamic>;
    } catch (e) {
      GeneralHelper.advLog('Twitch EventSub: undecodable reconnect - $e');
      return;
    }

    final envelope = EventSubEnvelope.fromJson(decoded);
    if (envelope.metadata.messageType != 'session_welcome') {
      /// Keepalives / stray traffic before welcome — ignore; old socket
      /// still carries live notifications.
      return;
    }

    this._promotePendingReconnect();
    unawaited(this._handleWelcome(envelope.payload));
  }

  void _promotePendingReconnect() {
    final pending = this._pendingReconnectChannel;
    final pendingSub = this._pendingReconnectSub;
    this._pendingReconnectChannel = null;
    this._pendingReconnectSub = null;
    if (pending == null || pendingSub == null) return;

    /// Retire the old socket without scheduling a hard reconnect.
    final oldSub = this._socketSub;
    final oldChannel = this._channel;
    this._socketSub = null;
    this._channel = null;
    unawaited(oldSub?.cancel());
    try {
      oldChannel?.sink.close();
    } catch (_) {}

    this._channel = pending;
    this._socketSub = pendingSub;
  }

  void _onPendingReconnectClosed() {
    if (this._disposed) return;
    if (this._pendingReconnectChannel == null) {
      /// Promoted socket closed — normal disconnect path.
      this._handleDisconnect();
      return;
    }

    /// Pending died before welcome — keep the old socket; log and drop
    /// the attempt (Twitch will reconnect again or keepalive continues).
    GeneralHelper.advLog(
      'Twitch EventSub: pending session_reconnect socket closed before welcome',
    );
    this._cancelPendingReconnect();
    this.onStateChanged(TwitchEventSubState.connected);
  }

  void _cancelPendingReconnect() {
    final sub = this._pendingReconnectSub;
    final channel = this._pendingReconnectChannel;
    this._pendingReconnectSub = null;
    this._pendingReconnectChannel = null;
    unawaited(sub?.cancel());
    try {
      channel?.sink.close();
    } catch (_) {}
  }

  void _handleRevocation(Map<String, Object?> payload) {
    final subscription = payload['subscription'] as Map<String, dynamic>;
    final type = subscription['type'] as String?;
    if (type == null || type == _kMessageType) {
      /// A missing type is treated as the message subscription — the only
      /// one whose loss kills chat.
      this.onRevoked(subscription['status'] as String? ?? 'revoked');
    } else {
      GeneralHelper.advLog(
        'Twitch EventSub: lifecycle subscription $type revoked '
        '(${subscription['status']}) - tombstones degraded this session',
      );
    }
  }

  Future<void> _createSubscriptions() async {
    final subscribed = await this._createChannelSubscriptions();
    if (this._includeModeration) await this._createModerateSubscription();
    if (this.onActivity != null) {
      /// A fresh session: whatever ids the old one had are gone with it
      this._ownNotificationSubscriptionId = null;
      this._activitySubscriptionIds = await this._createActivitySubscriptions();
      if (subscribed) await this._ensureOwnNotificationSubscription();
    }
    final userId = this._userId;
    if (this.onOutgoingRaid != null && userId != null) {
      this._outgoingRaidSubscriptionId = await this._subscribe(
        _kRaidType,
        '1',
        {'from_broadcaster_user_id': userId},
      );
    }
    this._voteSubscriptionIds = await this._createVoteSubscriptions();
  }

  /// Own-channel `channel.poll.*` (with [onPollEvent]) and
  /// `channel.prediction.*` (with [onPredictionEvent]) - best-effort per
  /// type, v1, condition `broadcaster_user_id` only.
  Future<List<String>> _createVoteSubscriptions() async {
    final userId = this._userId;
    if (userId == null) return const [];
    final created = <String>[];
    for (final type in [
      if (this.onPollEvent != null) ...ChannelPollEvent.types.keys,
      if (this.onPredictionEvent != null) ...ChannelPredictionEvent.types.keys,
    ]) {
      final id = await this._subscribe(type, '1', {
        'broadcaster_user_id': userId,
      });
      if (id != null) created.add(id);
    }
    return created;
  }

  /// One best-effort subscription POST; the created id or null.
  Future<String?> _subscribe(
    String type,
    String version,
    Map<String, String> condition,
  ) async {
    final token = this._accessToken;
    final sessionId = this._sessionId;
    if (token == null || sessionId == null) return null;
    try {
      final response = await this._client.post(
        Uri.parse(_subscriptionsUrl),
        headers: {
          ...TwitchAuthService.helixHeaders(token),
          'Content-Type': 'application/json',
        },
        body: json.encode({
          'type': type,
          'version': version,
          'condition': condition,
          'transport': {'method': 'websocket', 'session_id': sessionId},
        }),
      );
      if (response.statusCode == 202) {
        final data =
            (json.decode(response.body) as Map<String, dynamic>)['data'];
        return (data as List).first['id'] as String?;
      }
      GeneralHelper.advLog(
        'Twitch EventSub: activity subscription $type failed '
        '(${response.statusCode}) - the feed misses it this session',
      );
    } catch (e) {
      GeneralHelper.advLog(
        'Twitch EventSub: activity subscription $type failed - $e',
      );
    }
    return null;
  }

  /// [activityTypes] for the own channel. Best-effort per type.
  Future<List<String>> _createActivitySubscriptions() async {
    final userId = this._userId;
    if (userId == null) return const [];
    final created = <String>[];
    for (final type in this.activityTypes) {
      final spec = kActivityTypes[type];
      if (spec == null) continue;
      final id = await this._subscribe(type, spec.version, {
        'broadcaster_user_id': userId,
        if (spec.moderator) 'moderator_user_id': userId,
      });
      if (id != null) created.add(id);
    }
    return created;
  }

  /// While another channel is viewed, the own channel's chat notices
  /// (subs, gifts, raids) still reach the feed through an own-scoped sub.
  Future<void> _ensureOwnNotificationSubscription() async {
    final userId = this._userId;
    if (this.onActivity == null ||
        userId == null ||
        this._broadcasterId == userId ||
        this._ownNotificationSubscriptionId != null) {
      return;
    }
    this._ownNotificationSubscriptionId = await this._subscribe(
      _kNotificationType,
      '1',
      {'broadcaster_user_id': userId, 'user_id': userId},
    );
  }

  Future<void> _deleteOwnNotificationSubscription() async {
    final id = this._ownNotificationSubscriptionId;
    final token = this._accessToken;
    this._ownNotificationSubscriptionId = null;
    if (id == null || token == null) return;
    try {
      await this._client.delete(
        Uri.parse('$_subscriptionsUrl?id=$id'),
        headers: TwitchAuthService.helixHeaders(token),
      );
    } catch (_) {
      // best effort - it would only duplicate notices the feed dedupes
    }
  }

  /// The channel-scoped subs (message + notification + lifecycle) for the
  /// CURRENT [_broadcasterId] — run on a fresh session and on every
  /// [switchChannel]. `channel.chat.message` is mandatory — a failure
  /// routes to [onRevoked] and reports false. Notification + lifecycle
  /// types are best-effort: failures are logged and degrade features,
  /// never chat.
  Future<bool> _createChannelSubscriptions() async {
    final token = this._accessToken;
    final userId = this._userId;
    final broadcasterId = this._broadcasterId;
    final sessionId = this._sessionId;
    if (token == null ||
        userId == null ||
        broadcasterId == null ||
        sessionId == null) {
      return false;
    }

    final created = <String>[];
    for (final type in _kSubscriptionTypes) {
      final mandatory = type == _kMessageType;

      /// The socket-level failure path (DNS/socket/timeout) must not
      /// escape this unawaited future — surface it like a failed
      /// subscription.
      try {
        final response = await this._client.post(
          Uri.parse(_subscriptionsUrl),
          headers: {
            ...TwitchAuthService.helixHeaders(token),
            'Content-Type': 'application/json',
          },
          body: json.encode({
            'type': type,
            'version': '1',
            'condition': {
              'broadcaster_user_id': broadcasterId,
              'user_id': userId,
            },
            'transport': {'method': 'websocket', 'session_id': sessionId},
          }),
        );

        if (response.statusCode == 202) {
          final data =
              (json.decode(response.body) as Map<String, dynamic>)['data'];
          final id = (data as List).first['id'] as String?;
          if (id != null) created.add(id);
        } else if (mandatory) {
          this.onRevoked('subscription_failed:${response.statusCode}');
          return false;
        } else {
          GeneralHelper.advLog(
            'Twitch EventSub: lifecycle subscription $type failed '
            '(${response.statusCode}) - tombstones degraded this session',
          );
        }
      } catch (e) {
        if (mandatory) {
          GeneralHelper.logFailure(
            'Twitch EventSub chat subscription failed',
            e,
          );
          this.onRevoked('subscription_failed:$e');
          return false;
        }
        GeneralHelper.advLog(
          'Twitch EventSub: lifecycle subscription $type failed - $e',
        );
      }
    }
    if (this._includeAutoMod) {
      created.addAll(await this._createAutoModSubscriptions());
    }
    if (this.onStreamStatus != null) {
      created.addAll(await this._createStreamSubscriptions());
    }
    this._subscriptionIds = created;
    return true;
  }

  /// `stream.online` / `stream.offline` for the CURRENT [_broadcasterId]
  /// (channel-scoped, follows [switchChannel]). Best-effort: without them
  /// the live state still follows the store's poll.
  Future<List<String>> _createStreamSubscriptions() async {
    final token = this._accessToken;
    final broadcasterId = this._broadcasterId;
    final sessionId = this._sessionId;
    if (token == null || broadcasterId == null || sessionId == null) {
      return const [];
    }
    final created = <String>[];
    for (final type in _kStreamTypes) {
      try {
        final response = await this._client.post(
          Uri.parse(_subscriptionsUrl),
          headers: {
            ...TwitchAuthService.helixHeaders(token),
            'Content-Type': 'application/json',
          },
          body: json.encode({
            'type': type,
            'version': '1',
            'condition': {'broadcaster_user_id': broadcasterId},
            'transport': {'method': 'websocket', 'session_id': sessionId},
          }),
        );
        if (response.statusCode == 202) {
          final data =
              (json.decode(response.body) as Map<String, dynamic>)['data'];
          final id = (data as List).first['id'] as String?;
          if (id != null) created.add(id);
        } else {
          GeneralHelper.advLog(
            'Twitch EventSub: stream subscription $type failed '
            '(${response.statusCode}) - live state follows the poll',
          );
        }
      } catch (e) {
        GeneralHelper.advLog(
          'Twitch EventSub: stream subscription $type failed - $e',
        );
      }
    }
    return created;
  }

  /// `automod.message.hold/.update` v2 for the CURRENT [_broadcasterId] —
  /// channel-scoped (unlike the own-channel `channel.moderate` sub), so
  /// the queue follows [switchChannel]: the moderator condition slot is
  /// the session user, valid for any channel they moderate. Best-effort:
  /// failures degrade the queue, never chat. Returns the created ids.
  Future<List<String>> _createAutoModSubscriptions() async {
    final token = this._accessToken;
    final userId = this._userId;
    final broadcasterId = this._broadcasterId;
    final sessionId = this._sessionId;
    if (token == null ||
        userId == null ||
        broadcasterId == null ||
        sessionId == null) {
      return const [];
    }

    final created = <String>[];
    for (final type in const [_kAutoModHoldType, _kAutoModUpdateType]) {
      try {
        final response = await this._client.post(
          Uri.parse(_subscriptionsUrl),
          headers: {
            ...TwitchAuthService.helixHeaders(token),
            'Content-Type': 'application/json',
          },
          body: json.encode({
            'type': type,
            'version': '2',
            'condition': {
              'broadcaster_user_id': broadcasterId,
              'moderator_user_id': userId,
            },
            'transport': {'method': 'websocket', 'session_id': sessionId},
          }),
        );

        if (response.statusCode == 202) {
          final data =
              (json.decode(response.body) as Map<String, dynamic>)['data'];
          final id = (data as List).first['id'] as String?;
          if (id != null) created.add(id);
        } else {
          GeneralHelper.advLog(
            'Twitch EventSub: automod subscription $type failed '
            '(${response.statusCode}) - queue degraded this session',
          );
        }
      } catch (e) {
        GeneralHelper.advLog(
          'Twitch EventSub: automod subscription $type failed - $e',
        );
      }
    }
    return created;
  }

  /// `channel.moderate` v2 — own-channel only (both condition slots are
  /// the session user), created once per session for the deleting-mod
  /// reveal. Best-effort: failures degrade the reveal, never chat.
  Future<void> _createModerateSubscription() async {
    final token = this._accessToken;
    final userId = this._userId;
    final sessionId = this._sessionId;
    if (token == null || userId == null || sessionId == null) return;

    try {
      final response = await this._client.post(
        Uri.parse(_subscriptionsUrl),
        headers: {
          ...TwitchAuthService.helixHeaders(token),
          'Content-Type': 'application/json',
        },
        body: json.encode({
          'type': _kModerateType,
          'version': '2',
          'condition': {
            'broadcaster_user_id': userId,
            'moderator_user_id': userId,
          },
          'transport': {'method': 'websocket', 'session_id': sessionId},
        }),
      );

      if (response.statusCode == 202) {
        final data =
            (json.decode(response.body) as Map<String, dynamic>)['data'];
        this._moderateSubscriptionId = (data as List).first['id'] as String?;
      } else {
        GeneralHelper.advLog(
          'Twitch EventSub: lifecycle subscription $_kModerateType failed '
          '(${response.statusCode}) - tombstones degraded this session',
        );
      }
    } catch (e) {
      GeneralHelper.advLog(
        'Twitch EventSub: lifecycle subscription $_kModerateType failed - $e',
      );
    }
  }

  void _handleDisconnect() {
    if (this._disposed) return;
    this._closeSocket();
    this._reconnectAttempts++;
    this.onStateChanged(TwitchEventSubState.reconnecting);
    final backoff = Duration(
      seconds: (this._reconnectAttempts * 2).clamp(2, _maxBackoff.inSeconds),
    );
    this._sleep(backoff).then((_) {
      if (!this._disposed) this._openSocket(Uri.parse(_wsUrl));
    });
  }

  void _resetWatchdog() {
    this._watchdog?.cancel();
    this._watchdog = Timer(_watchdogWindow, this._handleDisconnect);
  }

  void _closeSocket() {
    this._watchdog?.cancel();
    this._cancelPendingReconnect();
    this._socketSub?.cancel();
    this._socketSub = null;
    this._channel?.sink.close();
    this._channel = null;
  }

  /// Tear down the session. Deleting the subscriptions is best effort —
  /// Twitch drops them anyway once the session times out.
  Future<void> dispose() async {
    this._disposed = true;
    this._closeSocket();

    final subscriptionIds = <String>[
      ...this._subscriptionIds,
      ?this._moderateSubscriptionId,
      ...this._activitySubscriptionIds,
      ?this._ownNotificationSubscriptionId,
      ?this._outgoingRaidSubscriptionId,
      ...this._voteSubscriptionIds,
    ];
    final token = this._accessToken;
    this._subscriptionIds = <String>[];
    this._moderateSubscriptionId = null;
    this._activitySubscriptionIds = <String>[];
    this._ownNotificationSubscriptionId = null;
    this._outgoingRaidSubscriptionId = null;
    this._voteSubscriptionIds = <String>[];
    if (token != null) {
      for (final id in subscriptionIds) {
        try {
          await this._client.delete(
            Uri.parse('$_subscriptionsUrl?id=$id'),
            headers: TwitchAuthService.helixHeaders(token),
          );
        } catch (_) {
          // best effort
        }
      }
    }
  }
}
