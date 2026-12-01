import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';
import 'package:mobx/mobx.dart';
import 'package:obs_blade/models/twitch_auth.dart';
import 'package:obs_blade/stores/shared/chat_buffer_cap.dart';
import 'package:obs_blade/stores/pro_store.dart';
import 'package:obs_blade/stores/views/chat_history.dart';
import 'package:obs_blade/stores/views/third_party_emotes.dart';
import 'package:obs_blade/stores/views/twitch_badges.dart';
import 'package:obs_blade/stores/views/twitch_emotes.dart';
import 'package:obs_blade/types/classes/activity/activity_event.dart';
import 'package:obs_blade/types/classes/twitch/chat_settings.dart';
import 'package:obs_blade/types/classes/twitch/chat_system_notice.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/automod_events.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_chat_message.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_chat_notification.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_moderate_event.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_poll_event.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_prediction_event.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_raid_event.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/chat_lifecycle_events.dart';
import 'package:obs_blade/types/classes/twitch/twitch_banned_user.dart';
import 'package:obs_blade/types/classes/twitch/twitch_channel_ref.dart';
import 'package:obs_blade/types/classes/twitch/twitch_drop_reason.dart';
import 'package:obs_blade/types/classes/twitch/twitch_pinned_message.dart';
import 'package:obs_blade/types/classes/twitch/twitch_token.dart';
import 'package:obs_blade/types/classes/twitch/twitch_user.dart';
import 'package:obs_blade/types/classes/twitch/twitch_poll.dart';
import 'package:obs_blade/types/classes/twitch/twitch_prediction.dart';
import 'package:obs_blade/types/classes/twitch/twitch_warning.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/utils/activity/activity_mappers.dart';
import 'package:obs_blade/utils/general_helper.dart';
import 'package:obs_blade/utils/twitch/twitch_auth_service.dart';
import 'package:obs_blade/utils/twitch/twitch_channel_service.dart';
import 'package:obs_blade/utils/twitch/twitch_eventsub_service.dart';
import 'package:obs_blade/utils/twitch/twitch_user_service.dart';
import 'package:obs_blade/utils/twitch/twitch_irc_sidecar.dart';
import 'package:obs_blade/utils/twitch/twitch_recent_messages_service.dart';
import 'package:obs_blade/utils/twitch/twitch_message_service.dart';
import 'package:obs_blade/utils/twitch/twitch_moderation_service.dart';
import 'package:obs_blade/utils/twitch/twitch_shoutout.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/chat_tombstone.dart';

part 'twitch_chat.g.dart';

enum TwitchAuthState {
  loggedOut,
  requestingCode,
  awaitingAuthorization,
  loggingIn,
  loggedIn,
  error,
}

enum TwitchChatConnectionState {
  disconnected,
  connecting,
  live,
  reconnecting,
  failed,
}

class TwitchChatStore = _TwitchChatStore with _$TwitchChatStore;

/// In-memory per-channel chat snapshot (multi-chat) — swapped in/out of
/// the live containers on `_TwitchChatStore.selectChannel` so switching
/// back restores recent history. Dies with the app session; never
/// persisted (chat content never touches Hive).
class _ChannelBuffer {
  final List<ChatMessageEvent> messages;
  final Set<String> deletedMessageIds;
  final Map<String, String> deletedMessageActors;
  final Map<String, ChatTombstoneInfo> tombstoneInfos;
  final List<ChatSystemNotice> systemNotices;
  final List<ChatNotificationNotice> chatNotifications;
  int arrivalSeq;

  _ChannelBuffer({
    required this.messages,
    required this.deletedMessageIds,
    required this.deletedMessageActors,
    required this.tombstoneInfos,
    required this.systemNotices,
    required this.chatNotifications,
    required this.arrivalSeq,
  });

  factory _ChannelBuffer.empty() => _ChannelBuffer(
    messages: <ChatMessageEvent>[],
    deletedMessageIds: <String>{},
    deletedMessageActors: <String, String>{},
    tombstoneInfos: <String, ChatTombstoneInfo>{},
    systemNotices: <ChatSystemNotice>[],
    chatNotifications: <ChatNotificationNotice>[],
    arrivalSeq: 0,
  );
}

/// Owns the native Twitch chat: device-flow login state, the persisted
/// [TwitchAuth] record and the EventSub-backed message buffer.
/// Live status + viewers poll — one Helix `streams` request covers the
/// own and every saved channel (≤100 ids), so 10 s stays far inside the
/// ~800 requests/min per-user budget. `stream.online/offline` EventSub
/// flips the selected channel instantly in between.
const Duration kTwitchLivePollInterval = Duration(seconds: 10);

abstract class _TwitchChatStore with Store {
  static const int kMaxMessages = 500;

  /// The selected channel's cap - raised while a reader is scrolled up
  /// in it ([holdScrollback]); background channel buffers keep 500
  final ChatBufferCap messageCap = ChatBufferCap(base: kMaxMessages);

  /// Ids dropped past the held cap: their delete / tombstone records stay
  /// until [releaseScrollback] (the scrolled-up view may still show them)
  final List<String> _evictedWhileHeld = [];
  static const Duration kRefreshWindow = Duration(minutes: 5);

  /// The shared refresh behind [_validAccessToken] while one is running,
  /// for [_refreshInFlightAuth]'s session only (one refresh per session).
  Future<String>? _refreshInFlight;
  TwitchAuth? _refreshInFlightAuth;

  final TwitchAuthService _authService;
  final TwitchEventSubService Function(
    void Function(ChatMessageEvent) onChatMessage,
    void Function(ChatNotificationEvent) onChatNotification,
    void Function(ChatMessageDeleteEvent) onMessageDelete,
    void Function(ChatClearUserMessagesEvent) onClearUserMessages,
    void Function(ChatClearEvent) onChatClear,
    void Function(ChannelModerateEvent) onChannelModerate,
    void Function(AutoModMessageHoldEvent) onAutoModMessageHold,
    void Function(AutoModMessageUpdateEvent) onAutoModMessageUpdate,
    void Function(TwitchEventSubState) onStateChanged,
    void Function(String) onRevoked,
  )
  _eventSubFactory;
  final TwitchIrcSidecar Function(
    void Function(String messageId) onFirstMessage,
  )
  _ircSidecarFactory;
  final TwitchBadgeStore Function() _badgeStoreResolver;
  final ThirdPartyEmoteStore Function() _emoteStoreResolver;
  final TwitchEmoteStore Function() _userEmoteStoreResolver;
  final TwitchMessageService _messageService;
  final TwitchChannelService _channelService;
  final TwitchModerationService _moderationService;
  final TwitchRecentMessagesService _recentMessagesService;

  /// Broadcaster ids whose history was already backfilled this session —
  /// history loads once per channel, switch-backs restore the buffer.
  final Set<String> _backfilledBroadcasters = <String>{};

  /// Max history rows merged on join (Chatterino defaults to ~800; a
  /// phone screen is served well by far fewer).
  static const int kHistoryLimit = 100;

  /// Rows fetched for the resume catch-up (robotty's max) — the window
  /// must cover real background stays, not just the join scrollback.
  static const int kResumeCatchUpLimit = 800;

  /// The resume catch-up's oldest row must postdate the pre-resume tail
  /// by more than this to count as an uncovered gap (adjacency tolerance
  /// for quiet chats and robotty's dropped moderated rows).
  static const Duration kResumeGapEpsilon = Duration(seconds: 2);

  /// Pro entitlement read (test seam, same pattern as the store
  /// resolvers above) - native chat "just doesn't work" without Pro:
  /// [connectChat] refuses, so neither a persisted engine selection nor
  /// the cold-start login restore can bring chat up behind the locked
  /// pane.
  final bool Function() _isProResolver;

  /// Session chat history beyond the buffer cap (user-card history) —
  /// resolved lazily; null when unregistered (isolated store tests, same
  /// tolerance as the settings-box guard in [_backfillHistory]).
  final ChatHistoryStore? Function() _chatHistoryResolver;

  ChatHistoryStore? get _chatHistory => this._chatHistoryResolver();

  TwitchEventSubService? _eventSub;
  TwitchIrcSidecar? _ircSidecar;

  /// IRC `first-msg` ids that arrived before the matching EventSub row.
  final LinkedHashSet<String> _pendingFirstMessageIds = LinkedHashSet();
  static const int _kPendingFirstMessageCap = 200;

  StreamSubscription<BoxEvent>? _authBoxSub;
  bool _loginCancelled = false;

  /// Whether [_loadChannelsFromSettings] already ran for this instance —
  /// the settings load is idempotent per store instance.
  bool _channelsLoaded = false;

  /// Identifies the active login flow — a superseded flow's stale
  /// continuations (e.g. a poll still mid-sleep) must not touch state.
  int _loginFlow = 0;

  _TwitchChatStore({
    TwitchAuthService? authService,
    TwitchEventSubService Function(
      void Function(ChatMessageEvent),
      void Function(ChatNotificationEvent),
      void Function(ChatMessageDeleteEvent),
      void Function(ChatClearUserMessagesEvent),
      void Function(ChatClearEvent),
      void Function(ChannelModerateEvent),
      void Function(AutoModMessageHoldEvent),
      void Function(AutoModMessageUpdateEvent),
      void Function(TwitchEventSubState),
      void Function(String),
    )?
    eventSubFactory,
    TwitchIrcSidecar Function(void Function(String messageId))?
    ircSidecarFactory,
    TwitchBadgeStore Function()? badgeStoreResolver,
    ThirdPartyEmoteStore Function()? emoteStoreResolver,
    TwitchEmoteStore Function()? userEmoteStoreResolver,
    TwitchMessageService? messageService,
    TwitchChannelService? channelService,
    TwitchModerationService? moderationService,
    TwitchRecentMessagesService? recentMessagesService,
    bool Function()? isProResolver,
    ChatHistoryStore? Function()? chatHistoryResolver,
  }) : _authService = authService ?? TwitchAuthService(),
       _eventSubFactory =
           eventSubFactory ??
           ((
             onChatMessage,
             onChatNotification,
             onMessageDelete,
             onClearUserMessages,
             onChatClear,
             onChannelModerate,
             onAutoModMessageHold,
             onAutoModMessageUpdate,
             onStateChanged,
             onRevoked,
           ) => TwitchEventSubService(
             onChatMessage: onChatMessage,
             onChatNotification: onChatNotification,
             onMessageDelete: onMessageDelete,
             onClearUserMessages: onClearUserMessages,
             onChatClear: onChatClear,
             onChannelModerate: onChannelModerate,
             onAutoModMessageHold: onAutoModMessageHold,
             onAutoModMessageUpdate: onAutoModMessageUpdate,
             onStateChanged: onStateChanged,
             onRevoked: onRevoked,
           )),
       _ircSidecarFactory =
           ircSidecarFactory ??
           ((onFirstMessage) =>
               TwitchIrcSidecar(onFirstMessage: onFirstMessage)),
       _badgeStoreResolver =
           badgeStoreResolver ?? (() => GetIt.instance<TwitchBadgeStore>()),
       _emoteStoreResolver =
           emoteStoreResolver ?? (() => GetIt.instance<ThirdPartyEmoteStore>()),
       _userEmoteStoreResolver =
           userEmoteStoreResolver ?? (() => GetIt.instance<TwitchEmoteStore>()),
       _messageService = messageService ?? TwitchMessageService(),
       _channelService = channelService ?? TwitchChannelService(),
       _moderationService = moderationService ?? TwitchModerationService(),
       _recentMessagesService =
           recentMessagesService ?? TwitchRecentMessagesService(),
       _isProResolver =
           isProResolver ?? (() => GetIt.instance<ProStore>().isPro),
       _chatHistoryResolver =
           chatHistoryResolver ??
           (() => GetIt.instance.isRegistered<ChatHistoryStore>()
               ? GetIt.instance<ChatHistoryStore>()
               : null);

  Box<TwitchAuth> get _authBox =>
      Hive.box<TwitchAuth>(HiveKeys.TwitchAuth.name);

  @observable
  TwitchAuthState authState = TwitchAuthState.loggedOut;

  @observable
  String? authError;

  @observable
  String? pendingUserCode;

  @observable
  String? pendingVerificationUri;

  @observable
  TwitchUser? user;

  @observable
  TwitchChatConnectionState chatConnection =
      TwitchChatConnectionState.disconnected;

  @observable
  String? chatError;

  /// When the current chat session went live — drives the connection
  /// sheet's uptime line. In-memory only.
  @observable
  DateTime? chatConnectedAt;

  /// A send is in flight — drives the dock's disabled/spinner state and
  /// guards against concurrent sends.
  @observable
  bool sendingChat = false;

  /// Transient send failure for the dock's error line; cleared on the next
  /// attempt.
  @observable
  String? sendChatError;

  /// Reply target for the next sent message (long-press → Reply) — the
  /// full event, so the dock strip can show author + excerpt while the
  /// send forwards [ChatMessageEvent.messageId]. Cleared on a successful
  /// send and on [selectChannel]; kept on failure so the user can retry.
  @observable
  ChatMessageEvent? replyTarget;

  /// Multi-chat: channels the user added (persisted in the settings box as
  /// json maps, [SettingsKeys.NativeChatChannels]). The user's own channel
  /// is never in this list — it is derived from [user].
  final ObservableList<TwitchChannelRef> channels =
      ObservableList<TwitchChannelRef>();

  /// Multi-chat: the currently viewed channel — null means the user's own
  /// channel (the default; persisted as
  /// [SettingsKeys.SelectedNativeChatChannelId]).
  @observable
  String? selectedChannelId;

  /// Whether the effective (selected) channel is currently live — refreshed
  /// on connect/switch and on a light poll. Header LIVE chip. Kept in sync
  /// with [channelLiveViewers] for the effective broadcaster.
  @observable
  bool selectedChannelIsLive = false;

  /// Viewer count when [selectedChannelIsLive]; null when offline/unknown.
  @observable
  int? selectedChannelViewerCount;

  /// Batch-polled live viewer counts keyed by broadcaster id (own + saved
  /// channels). Absent key = offline/unknown. Feeds the channel dropdown
  /// LIVE chips and keeps [selectedChannelIsLive] in sync.
  /// Broadcaster ids the last batch poll answered for — for these, absent
  /// from [channelLiveViewers] means offline; any other id (not polled
  /// yet, added since) is unknown to the pickers.
  final ObservableSet<String> liveCheckedIds = ObservableSet<String>();

  final ObservableMap<String, int> channelLiveViewers =
      ObservableMap<String, int>();

  /// When each live channel's stream started (Helix `started_at`), same
  /// poll as [channelLiveViewers] - activity sessions start there.
  final ObservableMap<String, DateTime> channelLiveSince = ObservableMap();

  Timer? _livePollTimer;

  /// Ids of channels the user moderates (from Get Moderated Channels on
  /// login) — gates dropdown Mod chips and the mod action sheet.
  final ObservableSet<String> moderatedChannelIds = ObservableSet<String>();

  /// Whether [moderatedChannelIds] loaded this session — a cold start
  /// offline retries it once chat connects.
  bool _moderatedChannelsFetched = false;
  bool _moderatedChannelsFetching = false;

  /// Per-channel chat snapshots keyed by broadcaster id (in-memory only).
  final Map<String, _ChannelBuffer> _channelBuffers =
      <String, _ChannelBuffer>{};

  /// True while [selectChannel] awaits EventSub resubscribe + buffer
  /// restore — [_appendMessage] routes into [_channelBuffers] by
  /// `broadcasterUserId` so the clear cannot drop mid-switch arrivals.
  bool _channelSwitchInProgress = false;

  /// The [selectChannel] switch currently running, if any. Switches run
  /// one at a time: each saves the visible chat as the previous channel's
  /// buffer and moves the EventSub subscriptions, so two overlapping ones
  /// would file one channel's messages under the other and leak a
  /// subscription.
  Future<void>? _activeChannelSwitch;

  /// Bumped by every [selectChannel] call; a call that was overtaken by
  /// a newer one while it waited for the running switch is skipped
  /// (latest pick wins).
  int _channelSwitchRequest = 0;

  /// Recently applied moderation keys (deletes / purges / clears) — local
  /// mod actions tombstone immediately and the EventSub echo must not
  /// double-apply (also fixes duplicate `/clear` double-banners). Bounded
  /// FIFO, oldest keys evicted.
  static const int _kMaxAppliedModerationKeys = 256;
  final Set<String> _appliedModerationKeys = <String>{};
  final Queue<String> _appliedModerationOrder = Queue<String>();

  final ObservableList<ChatMessageEvent> messages =
      ObservableList<ChatMessageEvent>();

  /// Ids of visible messages tombstoned by moderation (delete / timeout /
  /// ban / /clear) — plain Set, pruned with the 500-cap. UI reactivity
  /// rides [lifecycleVersion]: rows build inside the window's HiveBuilder
  /// (untracked by the outer Observer), so the version read is the only
  /// rebuild trigger — same pattern as the emote catalogs.
  final Set<String> _deletedMessageIds = <String>{};

  /// Display name of the moderator who deleted a message, keyed by
  /// messageId — plain Map, same [lifecycleVersion] reactivity story as
  /// [_deletedMessageIds]. The actor arrives via `channel.moderate` delete
  /// actions (only when the token carries the moderation scope bundle);
  /// purge and /clear ids never have one.
  final Map<String, String> _deletedMessageActors = <String, String>{};

  /// Per-message tombstone kind (`deleted` / `timedOut` / `banned`).
  /// Missing key with an id in [_deletedMessageIds] → treat as deleted.
  final Map<String, ChatTombstoneInfo> _tombstoneInfos =
      <String, ChatTombstoneInfo>{};

  /// Pending purge reason keyed by target user id — set by
  /// `channel.moderate` timeout/ban (or local mod actions) so a later
  /// `clear_user_messages` stamps the right marker. Cleared on apply.
  final Map<String, ChatTombstoneInfo> _pendingUserPurgeReasons =
      <String, ChatTombstoneInfo>{};

  /// System banners merged into the scroll by arrival sequence — plain
  /// List, same [lifecycleVersion] reactivity story as [_deletedMessageIds].
  final List<ChatSystemNotice> systemNotices = <ChatSystemNotice>[];

  /// Chat notifications (subs, streaks, raids…) merged like [systemNotices].
  final List<ChatNotificationNotice> chatNotifications =
      <ChatNotificationNotice>[];

  /// Recent chatter colors for @mention styling — keyed by user id.
  final Map<String, String> _chatterColors = <String, String>{};

  /// Bumped on every lifecycle mutation (tombstone / banner) — the
  /// window's tracked rebuild signal for the two plain containers above.
  @observable
  int lifecycleVersion = 0;

  /// Ids of the OLDEST rows of each resume catch-up block whose fetch
  /// couldn't reach back to the last pre-resume row — the timeline draws
  /// the "some messages while away are missing" divider above them
  /// ([ChatResumeGapDivider]). Observable so the views and the combined
  /// timeline's computed follow it; entries die with their row's cap
  /// eviction and with [_clearLifecycle].
  final ObservableSet<String> resumeGapBoundaries = ObservableSet<String>();

  /// Monotonic arrival counter — a message at index i has arrival seq
  /// [_arrivalSeq] - messages.length + i + 1 (front eviction shifts
  /// indices, not seqs). Reset on logout/session wipe.
  int _arrivalSeq = 0;

  /// Cached chat mode settings for the effective channel — loaded by
  /// [refreshRoomModState], patched after successful updates. In-memory
  /// only; null until first fetch.
  @observable
  TwitchChatSettings? roomChatSettings;

  /// Cached Shield Mode flag for the effective channel — same lifecycle
  /// as [roomChatSettings]. Null until first fetch.
  @observable
  bool? roomShieldModeActive;

  /// The pinned chat message in the effective channel — fetched by
  /// [refreshPinnedMessage] (no EventSub exists for pins, so the store
  /// re-fetches on connect/switch and after local pin/unpin mutations).
  /// Null when nothing is pinned or the fetch hasn't run/failed.
  @observable
  TwitchPinnedMessage? pinnedMessage;

  /// Ban inbox for the effective channel — banned/timed-out users (own
  /// channel only; Helix serves no other) and pending unban requests.
  /// Loaded by [refreshBanInbox] when the sheet opens; in-memory only.
  final ObservableList<TwitchBannedUser> bannedUsers =
      ObservableList<TwitchBannedUser>();
  final ObservableList<TwitchUnbanRequest> unbanRequests =
      ObservableList<TwitchUnbanRequest>();

  /// Ban inbox fetch state — the sheet shows a spinner / error strip.
  @observable
  bool banInboxLoading = false;
  @observable
  String? banInboxError;

  /// AutoMod queue for the effective channel — held messages arrive via
  /// `automod.message.hold` v2 (the ONLY source; Helix has no "list held
  /// messages" GET) and leave via `automod.message.update` (resolved by
  /// us or another mod, or expired) or a local allow/deny. In-memory
  /// only; dies with a channel switch or logout.
  final ObservableList<AutoModMessageHoldEvent> autoModQueue =
      ObservableList<AutoModMessageHoldEvent>();

  @computed
  bool get isLoggedIn => this.authState == TwitchAuthState.loggedIn;

  /// Whether the persisted token carries the write scope. Deliberately a
  /// plain getter (not reactive): scopes change only at login/logout, and
  /// those transitions flip [user]/[authState], which rebuild observers.
  bool get canWriteChat =>
      this._authBox
          .get(TwitchAuth.kBoxKey)
          ?.scopes
          .contains('user:write:chat') ??
      false;

  /// Whether the persisted token carries the read-emotes scope (emote
  /// picker). Same deliberately plain (non-reactive) pattern as
  /// [canWriteChat].
  bool get canReadEmotes =>
      this._authBox
          .get(TwitchAuth.kBoxKey)
          ?.scopes
          .contains('user:read:emotes') ??
      false;

  /// Whether the persisted token carries the full moderation read bundle
  /// (`channel.moderate` v2 → deleting-mod reveal). Same deliberately
  /// plain (non-reactive) pattern as [canReadEmotes].
  bool get canReadModeration {
    final scopes = this._authBox.get(TwitchAuth.kBoxKey)?.scopes;
    return scopes != null && kTwitchModerationScopes.every(scopes.contains);
  }

  /// Whether the persisted token can list the channels the user moderates
  /// (multi-chat: moderated picker section + mod gating). Same
  /// deliberately plain (non-reactive) pattern as [canReadEmotes].
  bool get canReadModeratedChannels =>
      this._authBox
          .get(TwitchAuth.kBoxKey)
          ?.scopes
          .contains('user:read:moderated_channels') ??
      false;

  /// Whether the persisted token can list followed channels (multi-chat:
  /// followed picker section). Same deliberately plain pattern.
  bool get canReadFollows =>
      this._authBox
          .get(TwitchAuth.kBoxKey)
          ?.scopes
          .contains('user:read:follows') ??
      false;

  /// Whether the persisted token carries the mod-action manage scopes
  /// (delete / timeout / ban). Same deliberately plain (non-reactive)
  /// pattern as [canReadModeration].
  bool get canModerateChats {
    final scopes = this._authBox.get(TwitchAuth.kBoxKey)?.scopes;
    return scopes != null &&
        scopes.contains('moderator:manage:chat_messages') &&
        scopes.contains('moderator:manage:banned_users');
  }

  /// Whether the persisted token can get/update chat mode settings.
  /// Same deliberately plain (non-reactive) pattern as [canWriteChat].
  bool get canManageChatSettings =>
      this._authBox
          .get(TwitchAuth.kBoxKey)
          ?.scopes
          .contains('moderator:manage:chat_settings') ??
      false;

  /// Whether the persisted token can get/update Shield Mode.
  /// Same deliberately plain (non-reactive) pattern as [canWriteChat].
  bool get canManageShieldMode =>
      this._authBox
          .get(TwitchAuth.kBoxKey)
          ?.scopes
          .contains('moderator:manage:shield_mode') ??
      false;

  /// Whether the persisted token can send chat announcements.
  /// Same deliberately plain (non-reactive) pattern as [canWriteChat].
  bool get canSendAnnouncements =>
      this._authBox
          .get(TwitchAuth.kBoxKey)
          ?.scopes
          .contains('moderator:manage:announcements') ??
      false;

  /// Whether the persisted token can warn users (Wave 3). Same
  /// deliberately plain (non-reactive) pattern as [canWriteChat] —
  /// pre-upgrade tokens get the re-login CTA on the gated row.
  bool get canWarnUsers =>
      this._authBox
          .get(TwitchAuth.kBoxKey)
          ?.scopes
          .contains('moderator:manage:warnings') ??
      false;

  /// Whether the persisted token can approve/deny unban requests
  /// (Wave 3). Same deliberately plain pattern as [canWarnUsers].
  bool get canManageUnbanRequests =>
      this._authBox
          .get(TwitchAuth.kBoxKey)
          ?.scopes
          .contains('moderator:manage:unban_requests') ??
      false;

  /// Whether the persisted token can work the AutoMod queue — both the
  /// allow/deny Helix call and the `automod.message.*` v2 subscriptions
  /// need `moderator:manage:automod`. Same deliberately plain pattern.
  bool get canManageAutoMod =>
      this._authBox
          .get(TwitchAuth.kBoxKey)
          ?.scopes
          .contains('moderator:manage:automod') ??
      false;

  /// Stream tools ([kTwitchStreamToolsScopes]): one getter per
  /// capability, same deliberately plain pattern as [canWarnUsers].
  /// None of them gates sign-in, reads or writes - a token from before
  /// the bundle keeps chatting and the gated rows offer the
  /// sign-in-again flow.
  bool _hasScope(String scope) =>
      this._authBox.get(TwitchAuth.kBoxKey)?.scopes.contains(scope) ?? false;

  /// Shoutouts (`moderator:manage:shoutouts`) - broadcaster or mods.
  bool get canShoutout => this._hasScope('moderator:manage:shoutouts');

  /// Title / category and stream markers (`channel:manage:broadcast`) -
  /// broadcaster only.
  bool get canManageBroadcast => this._hasScope('channel:manage:broadcast');

  /// Start / cancel raids (`channel:manage:raids`) - broadcaster only.
  bool get canManageRaids => this._hasScope('channel:manage:raids');

  /// Polls (`channel:manage:polls`) - broadcaster only.
  bool get canManagePolls => this._hasScope('channel:manage:polls');

  /// Predictions (`channel:manage:predictions`) - broadcaster only.
  bool get canManagePredictions => this._hasScope('channel:manage:predictions');

  /// The chatters list (`moderator:read:chatters`) - broadcaster or mods.
  bool get canReadChatters => this._hasScope('moderator:read:chatters');

  /// The channel chat is read from / sent to — the selected multi-chat
  /// channel or the user's own. Only valid while logged in ([user] set).
  String get effectiveBroadcasterId => this.selectedChannelId ?? this.user!.id;

  /// Login used for IRC `JOIN #…` — own login or the selected channel ref.
  String get effectiveBroadcasterLogin {
    final id = this.selectedChannelId;
    if (id == null) return this.user!.login;
    for (final ref in this.channels) {
      if (ref.id == id) return ref.login;
    }
    return this.user!.login;
  }

  /// Whether the visible chat is the signed-in account's own channel (the
  /// "You" entry) — same contract as the Kick / YouTube stores'
  /// `isViewingOwnChannel`.
  bool get isViewingOwnChannel =>
      this.user != null && this.selectedChannelId == null;

  /// Null-safe [effectiveBroadcasterId] for moderation dedup keys — the
  /// lifecycle apply methods can run without a login (tests, a session
  /// wipe mid-stream).
  String get effectiveBroadcasterIdSafe =>
      this.selectedChannelId ?? this.user?.id ?? '';

  /// Whether mod actions (delete / timeout / ban) are offered in the
  /// currently selected channel: the token must carry the manage scopes
  /// and the channel must be the user's own (implicit full mod) or one
  /// they moderate.
  bool get canModerateSelectedChannel =>
      this.canModerateChats &&
      (this.selectedChannelId == null ||
          this.moderatedChannelIds.contains(this.selectedChannelId));

  /// Registers the box watcher (idempotent) so external wipes — e.g.
  /// data management clearing the Twitch box — reset the feature even
  /// when [init] never ran for this instance (fresh login path).
  void _ensureAuthBoxWatcher() {
    this._authBoxSub ??= this._authBox.watch(key: TwitchAuth.kBoxKey).listen((
      event,
    ) {
      if (event.deleted && this.authState != TwitchAuthState.loggedOut) {
        this._resetToLoggedOut();
      }
    });
  }

  /// Cold start: validate a stored token (Twitch requires periodic
  /// validation); when still valid, log straight in and connect chat.
  /// Access tokens live ~4h, so an app closed overnight comes back with
  /// an expired one: an expired (or rejected) token is refreshed first,
  /// and only a dead refresh token ends the session.
  @action
  Future<void> init() async {
    this._ensureAuthBoxWatcher();
    this._ensureChannelsLoaded();

    final auth = this._authBox.get(TwitchAuth.kBoxKey);
    if (auth == null) return;

    late bool valid;
    try {
      final refreshed = auth.isExpired;
      valid = await this._authService.validate(
        refreshed
            ? await this._validAccessToken(forceRefresh: true)
            : auth.accessToken,
      );
      if (!valid && !refreshed) {
        valid = await this._authService.validate(
          await this._validAccessToken(forceRefresh: true),
        );
      }
    } on _StaleTwitchSession {
      /// Logged out / in again while the refresh was out: that flow
      /// already set the state.
      return;
    } on TwitchAuthException catch (e) {
      if (!_TwitchChatStore._isDeadRefresh(e)) {
        GeneralHelper.logFailure('Twitch token restore failed', e);
        if (auth.userId == null) return;
        valid = true;
      } else {
        valid = false;
      }
    } catch (e) {
      /// A transient failure (offline, Twitch 5xx) keeps the stored
      /// session instead of showing a login prompt for the whole run:
      /// chat shows its connection state (EventSub retries the socket on
      /// its own, a failed refresh offers retry), and a dead token still
      /// ends the session on its first 401. A record without the user id
      /// can't be restored blind.
      GeneralHelper.logFailure('Twitch token validation failed (offline?)', e);
      if (auth.userId == null) return;
      valid = true;
    }
    if (!valid) {
      await this._handleInvalidAuth(
        'Twitch session expired - please log in again',
      );
      return;
    }
    this.user = TwitchUser(
      id: auth.userId ?? '',
      login: auth.userLogin ?? '',
      displayName: auth.userDisplayName,
    );
    this.authState = TwitchAuthState.loggedIn;
    this._fetchModeratedChannels();
    await this.connectChat();
  }

  @action
  Future<void> startLogin() async {
    this._loginCancelled = false;
    final flow = ++this._loginFlow;
    this._ensureAuthBoxWatcher();
    this.authError = null;
    this.pendingUserCode = null;
    this.pendingVerificationUri = null;
    this.authState = TwitchAuthState.requestingCode;

    try {
      final deviceCode = await this._authService.requestDeviceCode();
      this.pendingUserCode = deviceCode.userCode;
      this.pendingVerificationUri = deviceCode.verificationUri;
      this.authState = TwitchAuthState.awaitingAuthorization;

      final token = await this._authService.pollForToken(
        deviceCode,
        onPending: () {},
        isCancelled: () => this._loginCancelled || flow != this._loginFlow,
      );

      // A superseded flow must not write state — its stale continuation
      // resumes here before the next isCancelled check would run.
      if (flow != this._loginFlow) return;

      this.authState = TwitchAuthState.loggingIn;
      final user = await this._authService.fetchOwnUser(token.accessToken);
      await this._persistAuth(token, user);
      this.user = user;
      this.pendingUserCode = null;
      this.pendingVerificationUri = null;
      this.authState = TwitchAuthState.loggedIn;
      this._ensureChannelsLoaded();
      this._fetchModeratedChannels();
      await this.connectChat();
    } on TwitchAuthException catch (e) {
      // A superseded flow must not clobber the new flow's state.
      if (flow != this._loginFlow) return;
      this.pendingUserCode = null;
      if (this._loginCancelled) {
        // Cancelling an upgrade re-login while a session is live must not
        // misreport it: the persisted auth and the EventSub connection
        // were never torn down, so the store is still logged in.
        this.authState =
            this.user != null && this._authBox.get(TwitchAuth.kBoxKey) != null
            ? TwitchAuthState.loggedIn
            : TwitchAuthState.loggedOut;
      } else {
        this.authState = TwitchAuthState.error;
        this.authError = e.message;
      }
    } catch (e) {
      if (flow != this._loginFlow) return;
      GeneralHelper.logFailure('Twitch login failed unexpectedly', e);
      this.pendingUserCode = null;
      this.authState = TwitchAuthState.error;
      this.authError = 'Unexpected login error';
    }
  }

  @action
  void cancelLogin() {
    this._loginCancelled = true;
  }

  @action
  Future<void> logout() async {
    // Supersede any in-flight login flow so its stale continuations bail.
    this._loginFlow++;
    final auth = this._authBox.get(TwitchAuth.kBoxKey);
    await this._disconnectChat();
    this.messages.clear();
    this._clearLifecycle();
    try {
      this._badgeStoreResolver().clear();
    } catch (e) {
      GeneralHelper.logFailure('Twitch badge catalog clear failed', e);
    }

    /// The third-party emote catalogs stay: public data, no account in
    /// them - and the store is shared with Kick, whose channel emotes a
    /// clear here wiped
    try {
      this._userEmoteStoreResolver().clear();
    } catch (e) {
      GeneralHelper.logFailure('Twitch user emote catalog clear failed', e);
    }
    this.user = null;
    this.authState = TwitchAuthState.loggedOut;
    this._resetMultiChatState();
    await this._authBox.delete(TwitchAuth.kBoxKey);
    if (auth != null) {
      await this._authService.revoke(auth.accessToken);
    }
  }

  /// (Re)connect the EventSub session — called after login and by the UI
  /// retry action. Hard entitlement gate: without Pro the native engine
  /// never comes up, no matter which entry point asks (persisted engine
  /// selection, cold-start session restore, UI retry).
  @action
  Future<void> connectChat() async {
    if (this.authState != TwitchAuthState.loggedIn) return;
    if (!this._isProResolver()) return;
    this.chatError = null;
    this.chatConnection = TwitchChatConnectionState.connecting;

    try {
      final token = await this._validAccessToken();
      await this._eventSub?.dispose();
      this._eventSub =
          this._eventSubFactory(
              this._appendMessage,
              this._appendNotification,
              (event) => this.applyMessageDelete(event),
              (event) => this.applyClearUserMessages(
                event.targetUserId,
                broadcasterId: event.broadcasterUserId,
              ),
              (event) =>
                  this.applyChatClear(broadcasterId: event.broadcasterUserId),
              (event) => this.applyChannelModerate(event),
              (event) => this.applyAutoModMessageHold(event),
              (event) => this.applyAutoModMessageUpdate(event),
              this._onEventSubState,
              this._onEventSubRevoked,
            )
            ..onStreamStatus = this._onStreamStatus
            ..tokenProvider = this._validAccessToken
            ..onActivity = this._onActivity
            ..activityTypes = this.activityEventSubTypes
            ..onOutgoingRaid = this.canManageRaids ? this._onOutgoingRaid : null
            ..onPollEvent = this.canManagePolls ? this._onPollEvent : null
            ..onPredictionEvent = this.canManagePredictions
                ? this._onPredictionEvent
                : null;
      await this._eventSub!.connect(
        accessToken: token,
        userId: this.user!.id,
        broadcasterId: this.effectiveBroadcasterId,
        includeModeration: this.canReadModeration,

        /// Scope-only gate, mirroring includeModeration: the pair is
        /// channel-scoped (re-created on every switchChannel), so a
        /// connect-time role check would go stale — a 403 on a channel
        /// the user doesn't mod is the best-effort degrade path.
        includeAutoMod: this.canManageAutoMod,
      );

      await this._connectIrcSidecar(token);

      unawaited(this._backfillHistory());
      this._refetchCatalogs(token, this.effectiveBroadcasterId);
      unawaited(this.refreshPinnedMessage());

      /// Live poll starts when EventSub reports connected (see
      /// [_onEventSubState]) — not here, so a failed handshake never
      /// leaves a dangling Timer in tests.
    } on _StaleTwitchSession {
      /// The session this connect ran for is gone - the new one connects
      /// on its own.
      return;
    } on TwitchAuthException catch (e) {
      // Wipe the stored session only on a definitive auth failure: a
      // 401/403 on refresh means the refresh token is dead, and a null
      // status is our own pre-flight "Not logged in" throw. Anything else
      // (e.g. a 5xx during a Twitch incident) is transient — keep the
      // session and surface a generic connection failure instead.
      if (e.statusCode == null || _TwitchChatStore._isDeadRefresh(e)) {
        await this._handleInvalidAuth(e.message);
      } else {
        GeneralHelper.logFailure('Twitch chat connect failed', e);
        this.chatConnection = TwitchChatConnectionState.failed;
        this.chatError = 'Could not connect to Twitch chat';
        this.chatConnectedAt = null;
      }
    } catch (e) {
      GeneralHelper.logFailure('Twitch chat connect failed', e);
      this.chatConnection = TwitchChatConnectionState.failed;
      this.chatError = 'Could not connect to Twitch chat';
      this.chatConnectedAt = null;
    }
  }

  void _startLivePoll() {
    this._livePollTimer?.cancel();
    this._livePollTimer = Timer.periodic(kTwitchLivePollInterval, (_) {
      unawaited(this.refreshSelectedChannelLive());
    });
    unawaited(this.refreshSelectedChannelLive());
  }

  void _stopLivePoll() {
    this._livePollTimer?.cancel();
    this._livePollTimer = null;
    runInAction(() {
      this.channelLiveViewers.clear();
      this.channelLiveSince.clear();
      this.liveCheckedIds.clear();
      this.selectedChannelIsLive = false;
      this.selectedChannelViewerCount = null;
    });
  }

  /// Best-effort Helix streams check for own + every saved channel
  /// (dropdown LIVE chips + header for the effective channel). Failures
  /// leave the previous map alone.
  @action
  Future<void> refreshSelectedChannelLive() async {
    if (this.authState != TwitchAuthState.loggedIn || this.user == null) {
      this.channelLiveViewers.clear();
      this.channelLiveSince.clear();
      this.liveCheckedIds.clear();
      this.selectedChannelIsLive = false;
      this.selectedChannelViewerCount = null;
      return;
    }
    try {
      final token = await this._validAccessToken();
      final ids = <String>[
        this.user!.id,
        for (final ref in this.channels) ref.id,
      ];
      final since = <String, DateTime>{};
      final live = await this._channelService.getLiveBroadcasterIds(
        accessToken: token,
        broadcasterIds: ids,
        startedAt: since,
      );
      this.channelLiveSince
        ..clear()
        ..addAll(since);
      this.channelLiveViewers
        ..clear()
        ..addAll(live);
      this.liveCheckedIds
        ..clear()
        ..addAll(ids);
      final id = this.effectiveBroadcasterId;
      this.selectedChannelIsLive = live.containsKey(id);
      this.selectedChannelViewerCount = live[id];
    } catch (e) {
      GeneralHelper.logFailure('Twitch live status refresh failed', e);
    }
  }

  /// `stream.online` / `.offline` pushed for the chat's channel: flip the
  /// LIVE state right away (the next poll fills in the viewer count), so
  /// going live / ending shows within seconds, not at the next poll.
  void _onStreamStatus(bool online) {
    runInAction(() {
      final id = this.effectiveBroadcasterIdSafe;
      if (id.isEmpty) return;
      this.selectedChannelIsLive = online;
      this.liveCheckedIds.add(id);
      if (online) {
        this.channelLiveViewers.putIfAbsent(id, () => 0);
      } else {
        this.channelLiveViewers.remove(id);
        this.selectedChannelViewerCount = null;
      }
    });
    if (online) unawaited(this.refreshSelectedChannelLive());
  }

  /// Whether [channelId] (null = own) is currently live per the batch poll.
  bool isChannelLive(String? channelId) {
    final id = channelId ?? this.user?.id;
    if (id == null) return false;
    return this.channelLiveViewers.containsKey(id);
  }

  /// Picker live state of [channelId] (null = own): true / false once the
  /// batch poll has answered, null before (or for a channel added since).
  bool? liveStateForChannel(String? channelId) {
    final id = channelId ?? this.user?.id;
    if (id == null) return null;
    if (this.channelLiveViewers.containsKey(id)) return true;
    return this.liveCheckedIds.contains(id) ? false : null;
  }

  /// Viewer count when [isChannelLive]; null when offline/unknown.
  int? viewerCountForChannel(String? channelId) {
    final id = channelId ?? this.user?.id;
    if (id == null) return null;
    return this.channelLiveViewers[id];
  }

  /// Dropdown Mod chip: own channel when manage scopes allow (same as the
  /// header); other channels when listed in [moderatedChannelIds] (same as
  /// the add-chat picker — that list is itself scope-gated on fetch).
  bool canModerateChannel(String? channelId) {
    if (channelId == null) return this.canModerateChats;
    return this.moderatedChannelIds.contains(channelId);
  }

  /// Fire-and-forget catalog refetches for [broadcasterId] — badges,
  /// third-party emotes (when the user left them enabled) and first-party
  /// user emotes (when scoped). All nice-to-have: a fetch problem must
  /// never affect chat, so failures are logged, never surfaced. Shared by
  /// [connectChat] and [selectChannel].
  void _refetchCatalogs(String token, String broadcasterId) {
    try {
      unawaited(
        this
            ._badgeStoreResolver()
            .fetch(accessToken: token, broadcasterId: broadcasterId)
            .catchError((Object e) {
              GeneralHelper.logFailure('Twitch badge fetch failed', e);
            }),
      );
    } catch (e) {
      GeneralHelper.logFailure('Twitch badge fetch could not start', e);
    }

    /// Third-party emote catalogs (7TV/BTTV/FFZ) — skipped entirely when the
    /// user disabled them (no third-party contact at all). The whole block
    /// is guarded: a missing Settings box or store lookup must never break
    /// the chat connect.
    try {
      if (Hive.box(
        HiveKeys.Settings.name,
      ).get(SettingsKeys.TwitchChatThirdPartyEmotes.name, defaultValue: true)) {
        unawaited(
          this
              ._emoteStoreResolver()
              .fetch(broadcasterId: broadcasterId)
              .catchError((Object e) {
                GeneralHelper.logFailure('Third-party emote fetch failed', e);
              }),
        );
      }
    } catch (e) {
      GeneralHelper.logFailure('Third-party emote fetch could not start', e);
    }

    /// First-party emote catalog (picker) — skipped entirely when the
    /// persisted token predates the read-emotes scope (pre-upgrade
    /// session — the picker shows a re-login CTA instead).
    try {
      if (this.canReadEmotes) {
        unawaited(
          this
              ._userEmoteStoreResolver()
              .fetch(
                accessToken: token,
                userId: this.user!.id,
                broadcasterId: broadcasterId,
              )
              .catchError((Object e) {
                GeneralHelper.logFailure('Twitch user emote fetch failed', e);
              }),
        );
      }
    } catch (e) {
      GeneralHelper.logFailure('Twitch user emote fetch could not start', e);
    }
  }

  /// Multi-chat: fetch the channels the user moderates (dropdown shields
  /// + mod gating). Fire-and-forget — mod status is nice-to-have, a
  /// failure degrades to an empty set (no shields, no mod actions), never
  /// to a chat error.
  void _fetchModeratedChannels() {
    if (!this.canReadModeratedChannels || this.user == null) return;
    this._moderatedChannelsFetching = true;
    unawaited(() async {
      try {
        final token = await this._validAccessToken();
        final moderated = await this._channelService.getModeratedChannels(
          accessToken: token,
          userId: this.user!.id,
        );
        this._moderatedChannelsFetched = true;
        runInAction(() {
          this.moderatedChannelIds
            ..clear()
            ..addAll(moderated.map((ref) => ref.id));
        });
      } catch (e) {
        GeneralHelper.logFailure('Twitch moderated-channels fetch failed', e);
      } finally {
        this._moderatedChannelsFetching = false;
      }
    }());
  }

  /// Idempotent settings load (init + fresh login): restores [channels]
  /// and [selectedChannelId]. Missing keys degrade to empty/null; garbage
  /// entries are skipped one by one. A persisted selection that no longer
  /// matches a stored channel falls back to own (null).
  void _ensureChannelsLoaded() {
    if (this._channelsLoaded) return;
    this._channelsLoaded = true;
    try {
      final box = Hive.box(HiveKeys.Settings.name);
      final raw = box.get(
        SettingsKeys.NativeChatChannels.name,
        defaultValue: <dynamic>[],
      );
      if (raw is List) {
        for (final entry in raw) {
          try {
            if (entry is Map) {
              this.channels.add(
                TwitchChannelRef.fromJson(Map<String, Object?>.from(entry)),
              );
            }
          } catch (_) {
            // garbage entry — skipped, the rest still load
          }
        }
      }
      final selected = box.get(SettingsKeys.SelectedNativeChatChannelId.name);
      if (selected is String &&
          this.channels.any((ref) => ref.id == selected)) {
        this.selectedChannelId = selected;
      }
    } catch (e) {
      GeneralHelper.logFailure('Multi-chat settings load failed', e);
    }
  }

  void _persistChannels() {
    try {
      Hive.box(HiveKeys.Settings.name).put(
        SettingsKeys.NativeChatChannels.name,
        [for (final ref in this.channels) ref.toJson()],
      );
    } catch (e) {
      GeneralHelper.logFailure('Multi-chat channel persist failed', e);
    }
  }

  void _persistSelectedChannel() {
    try {
      final box = Hive.box(HiveKeys.Settings.name);
      if (this.selectedChannelId == null) {
        box.delete(SettingsKeys.SelectedNativeChatChannelId.name);
      } else {
        box.put(
          SettingsKeys.SelectedNativeChatChannelId.name,
          this.selectedChannelId,
        );
      }
    } catch (e) {
      GeneralHelper.logFailure('Multi-chat selection persist failed', e);
    }
  }

  /// Multi-chat: add a channel and switch to it (adding expresses intent
  /// to view). Dedupes by channel id; persists the list.
  @action
  Future<void> addChannel(TwitchChannelRef ref) async {
    if (!this.channels.contains(ref)) {
      this.channels.add(ref);
      this._persistChannels();
    }
    await this.selectChannel(ref.id);
  }

  /// Multi-chat: put [ref] in the channel list without switching to it
  /// (a saved combined chat registers its sources this way). No-op when
  /// it's already listed or is the user's own channel.
  @action
  void ensureChannel(TwitchChannelRef ref) {
    if (ref.id == this.user?.id || this.channels.contains(ref)) return;
    this.channels.add(ref);
    this._persistChannels();
  }

  /// Multi-chat: drop a channel (and its in-memory buffer); removing the
  /// selected channel falls back to the user's own. The buffer drop runs
  /// AFTER the fallback switch — the switch re-snapshots the current
  /// channel on its way out.
  @action
  Future<void> removeChannel(String id) async {
    this.channels.removeWhere((ref) => ref.id == id);
    this._persistChannels();
    this.channelLiveViewers.remove(id);
    if (this.selectedChannelId == id) {
      await this.selectChannel(null);
    } else {
      /// List changed while staying on the current channel — refresh so
      /// dropdown LIVE chips drop the removed id promptly.
      unawaited(this.refreshSelectedChannelLive());
    }
    this._channelBuffers.remove(id);
    this._chatHistory?.clearChannel(ChatHistoryPlatform.twitch, id);
  }

  /// Multi-chat: switch the visible channel (null = own). Only the
  /// visible channel holds live EventSub subscriptions — the switch
  /// happens on the same websocket session; the old channel's chat
  /// snapshot is buffered in memory and restored on switch-back.
  @action
  Future<void> selectChannel(String? id) async {
    final request = ++this._channelSwitchRequest;
    while (this._activeChannelSwitch != null) {
      await this._activeChannelSwitch!.catchError((Object _) {});
      if (request != this._channelSwitchRequest) return;
    }
    final run = this._switchChannel(id);
    this._activeChannelSwitch = run;
    try {
      await run;
    } finally {
      if (identical(this._activeChannelSwitch, run)) {
        this._activeChannelSwitch = null;
      }
    }
  }

  Future<void> _switchChannel(String? id) async {
    if (id == this.selectedChannelId ||
        this.authState != TwitchAuthState.loggedIn ||
        this.user == null) {
      return;
    }
    final userId = this.user!.id;
    bool sameSession() =>
        this.authState == TwitchAuthState.loggedIn && this.user?.id == userId;
    final previousBroadcasterId = this.effectiveBroadcasterId;
    final newBroadcasterId = id ?? this.user!.id;

    this._channelBuffers[previousBroadcasterId] = _ChannelBuffer(
      messages: List.of(this.messages),
      deletedMessageIds: Set.of(this._deletedMessageIds),
      deletedMessageActors: Map.of(this._deletedMessageActors),
      tombstoneInfos: Map.of(this._tombstoneInfos),
      systemNotices: List.of(this.systemNotices),
      chatNotifications: List.of(this.chatNotifications),
      arrivalSeq: this._arrivalSeq,
    );

    /// Ensure the destination has a buffer so mid-switch EventSub rows
    /// for the new channel aren't wiped by the post-switch clear.
    this._channelBuffers.putIfAbsent(newBroadcasterId, _ChannelBuffer.empty);

    this.selectedChannelId = id;
    this._persistSelectedChannel();

    /// A pending reply target points at a message in the previous
    /// channel — meaningless here.
    this.replyTarget = null;

    // Feedback belongs to the conversation that initiated the send.
    this.sendChatError = null;

    /// Room mod state is the previous channel's — the mod sheets must not
    /// show (or patch on top of) it here. They re-fetch on open.
    this.roomChatSettings = null;
    this.roomShieldModeActive = null;
    this.bannedUsers.clear();
    this.unbanRequests.clear();
    this.banInboxError = null;

    this.chatConnection = TwitchChatConnectionState.connecting;
    this._channelSwitchInProgress = true;
    try {
      if (this._eventSub != null) {
        try {
          await this._eventSub!.switchChannel(newBroadcasterId);
          await this._ircSidecar?.switchChannel(this.effectiveBroadcasterLogin);
        } catch (e) {
          /// Switch failed — the pane shows the error state (with retry);
          /// the selection is kept (no silent revert, spec §5).
          GeneralHelper.logFailure('Twitch channel switch failed', e);
          this.chatConnection = TwitchChatConnectionState.failed;
          this.chatError = 'Could not switch to that channel';
          this.chatConnectedAt = null;
        }
      } else {
        /// No live session to move — a full connect targets the effective
        /// broadcaster.
        await this.connectChat();
      }

      /// Logged out (or the session died) while the switch awaited: the
      /// reset already wiped the chat, don't restore a buffer into it.
      if (!sameSession()) return;

      this._pendingFirstMessageIds.clear();
      final buffer = this._channelBuffers[newBroadcasterId];
      this.messages.clear();
      this._deletedMessageIds.clear();
      this._deletedMessageActors.clear();
      this._tombstoneInfos.clear();
      this._pendingUserPurgeReasons.clear();
      this.systemNotices.clear();
      this.chatNotifications.clear();
      this._chatterColors.clear();
      this._pinGeneration++;
      this.pinnedMessage = null;
      this.autoModQueue.clear();
      if (buffer != null) {
        this.messages.addAll(buffer.messages);
        this._deletedMessageIds.addAll(buffer.deletedMessageIds);
        this._deletedMessageActors.addAll(buffer.deletedMessageActors);
        this._tombstoneInfos.addAll(buffer.tombstoneInfos);
        this.systemNotices.addAll(buffer.systemNotices);
        this.chatNotifications.addAll(buffer.chatNotifications);
        this._arrivalSeq = buffer.arrivalSeq;
        for (final message in buffer.messages) {
          final color = message.color;
          if (color != null && color.isNotEmpty) {
            this._chatterColors[message.chatterUserId] = color;
          }
        }
      } else {
        this._arrivalSeq = 0;
      }
      this.lifecycleVersion++;
    } finally {
      this._channelSwitchInProgress = false;
    }

    try {
      final token = await this._validAccessToken();
      if (!sameSession()) return;
      this._refetchCatalogs(token, newBroadcasterId);
    } on TwitchAuthException catch (e) {
      /// Same policy as [connectChat]: a definitively dead token wipes
      /// the session, a transient one is only logged.
      if (e.statusCode == null || _TwitchChatStore._isDeadRefresh(e)) {
        await this._handleInvalidAuth(e.message);
      } else {
        GeneralHelper.logFailure('Twitch token refresh on switch failed', e);
      }
    } catch (e) {
      GeneralHelper.logFailure('Twitch token refresh on switch failed', e);
    }
    unawaited(this._backfillHistory());
    unawaited(this.refreshSelectedChannelLive());
    unawaited(this.refreshPinnedMessage());
  }

  /// Whether [key] was already applied — first-time keys are recorded
  /// (bounded FIFO) and reported as new. See [_appliedModerationKeys].
  bool _moderationKeyIsNew(String key) {
    if (!this._appliedModerationKeys.add(key)) return false;
    this._appliedModerationOrder.addLast(key);
    while (this._appliedModerationOrder.length > _kMaxAppliedModerationKeys) {
      this._appliedModerationKeys.remove(
        this._appliedModerationOrder.removeFirst(),
      );
    }
    return true;
  }

  /// Long-press → Reply: target the next sent message at [event]. The
  /// dock strip renders from [replyTarget]; sending forwards its id.
  @action
  void setReplyTarget(ChatMessageEvent event) => this.replyTarget = event;

  /// Cancel the pending reply (strip ✕, or [selectChannel]).
  @action
  void clearReplyTarget() => this.replyTarget = null;

  /// Send a chat message as the logged-in user into the effective
  /// channel (their own, or the selected multi-chat channel). Returns
  /// whether it was delivered — never throws; failures surface in
  /// [sendChatError]. The sent message renders via the EventSub echo.
  @action
  Future<bool> sendChatMessage(String text) async {
    final trimmed = text.trim();
    final senderId = this.user?.id;
    if (this.authState != TwitchAuthState.loggedIn ||
        senderId == null ||
        !this.canWriteChat ||
        trimmed.isEmpty ||
        this.sendingChat) {
      return false;
    }
    final broadcasterId = this.effectiveBroadcasterId;
    final reply = this.replyTarget;
    final loginFlow = this._loginFlow;
    bool sameSession() =>
        loginFlow == this._loginFlow &&
        this.user?.id == senderId &&
        this.isLoggedIn;
    bool sameChannel() =>
        sameSession() && this.effectiveBroadcasterIdSafe == broadcasterId;
    this.sendingChat = true;
    this.sendChatError = null;

    try {
      final token = await this._validAccessToken();
      if (!sameSession()) return false;
      final result = await this._messageService.sendChatMessage(
        accessToken: token,
        senderId: senderId,
        broadcasterId: broadcasterId,
        message: trimmed,
        replyParentMessageId: reply?.messageId,
      );
      if (result.isSent) {
        if (sameChannel() && identical(this.replyTarget, reply)) {
          this.replyTarget = null;
        }
        return true;
      }
      if (sameChannel()) {
        this.sendChatError = _dropReasonText(result.dropReason);
      }
      return false;
    } catch (e) {
      GeneralHelper.logFailure('Twitch chat send failed', e);
      if (sameChannel()) {
        this.sendChatError = 'Could not send - try again';
      }
      return false;
    } finally {
      this.sendingChat = false;
    }
  }

  /// Human text for Helix `drop_reason` objects (200-but-dropped sends).
  /// Twitch's code list is open-ended (documented example:
  /// `channel_settings_block`) — unknown codes surface Twitch's own
  /// message when it carries one.
  static String _dropReasonText(TwitchDropReason? dropReason) {
    if (dropReason == null) return 'Message not delivered';
    return switch (dropReason.code) {
      'automod_blocked' || 'automod_held' => 'Message held by AutoMod',
      'duplicate' => 'Duplicate message',
      'rate_limited' => 'Sending too fast - slow down',
      _ =>
        (dropReason.message?.isNotEmpty ?? false)
            ? dropReason.message!
            : 'Message not delivered (${dropReason.code})',
    };
  }

  /// Mod action sheet: delete [event]'s message in the effective channel.
  /// Returns whether it was applied — never throws; the sheet surfaces a
  /// snackbar on `false`. On success the tombstone is applied locally with
  /// the local user as the actor, and both EventSub echoes
  /// (`channel.chat.message_delete` and the `channel.moderate` delete) are
  /// pre-marked so they land as no-ops.
  @action
  Future<bool> deleteMessage(ChatMessageEvent event) async {
    if (!this.canModerateSelectedChannel || this.user == null) return false;
    try {
      final token = await this._validAccessToken();
      await this._moderationService.deleteChatMessage(
        accessToken: token,
        broadcasterId: this.effectiveBroadcasterId,
        moderatorId: this.user!.id,
        messageId: event.messageId,
      );
    } catch (e) {
      GeneralHelper.logFailure('Twitch message delete failed', e);
      return false;
    }
    this._moderationKeyIsNew(
      '${this.effectiveBroadcasterIdSafe}:delete:${event.messageId}',
    );
    this.applyModerationDelete(
      event.messageId,
      this.user!.displayName ?? this.user!.login,
    );
    return true;
  }

  /// Mod action sheet: time [targetUserId] out for [durationSeconds] in
  /// the effective channel. Same return/echo contract as [deleteMessage].
  @action
  Future<bool> timeoutUser(String targetUserId, int durationSeconds) =>
      this._banOrTimeout(targetUserId, durationSeconds: durationSeconds);

  /// Mod action sheet: ban [targetUserId] permanently in the effective
  /// channel. Same return/echo contract as [deleteMessage].
  @action
  Future<bool> banUser(String targetUserId) => this._banOrTimeout(targetUserId);

  /// Shared timeout/ban body — the local purge marks the
  /// `clear_user_messages` echo key first, so the EventSub echo of the
  /// timeout/ban lands as a no-op.
  Future<bool> _banOrTimeout(
    String targetUserId, {
    int? durationSeconds,
  }) async {
    if (!this.canModerateSelectedChannel || this.user == null) return false;
    try {
      final token = await this._validAccessToken();
      await this._moderationService.banUser(
        accessToken: token,
        broadcasterId: this.effectiveBroadcasterId,
        moderatorId: this.user!.id,
        userId: targetUserId,
        durationSeconds: durationSeconds,
      );
    } catch (e) {
      GeneralHelper.logFailure('Twitch ban/timeout failed', e);
      return false;
    }
    this._moderationKeyIsNew(
      '${this.effectiveBroadcasterIdSafe}:purge:$targetUserId',
    );
    final info = durationSeconds != null
        ? ChatTombstoneInfo.timedOut(Duration(seconds: durationSeconds))
        : const ChatTombstoneInfo.banned();
    this._pendingUserPurgeReasons[targetUserId] = info;
    this._purgeUserMessages(targetUserId, info);
    return true;
  }

  /// Room mod sheet: clear all chat in the effective channel. Returns
  /// whether it was applied — never throws; on success the local clear
  /// helper runs immediately (same dedup/banner path as EventSub).
  @action
  Future<bool> clearSelectedChannelChat() async {
    if (!this.canModerateSelectedChannel || this.user == null) return false;
    try {
      final token = await this._validAccessToken();
      await this._moderationService.clearChat(
        accessToken: token,
        broadcasterId: this.effectiveBroadcasterId,
        moderatorId: this.user!.id,
      );
    } catch (e) {
      GeneralHelper.logFailure('Twitch chat clear failed', e);
      return false;
    }
    this.applyChatClear();
    return true;
  }

  /// Room mod sheet: patch chat mode settings in the effective channel.
  /// Returns whether it was applied — never throws; [roomChatSettings] is
  /// patched only on success.
  @action
  Future<bool> updateSelectedChatSettings({
    bool? emoteMode,
    bool? followerMode,
    int? followerModeDurationMinutes,
    bool? subscriberMode,
    bool? slowMode,
    int? slowModeWaitTimeSeconds,
    bool? uniqueChatMode,
  }) async {
    if (!this.canManageChatSettings ||
        !this.canModerateSelectedChannel ||
        this.user == null) {
      return false;
    }
    final broadcasterId = this.effectiveBroadcasterId;
    try {
      final token = await this._validAccessToken();
      await this._moderationService.updateChatSettings(
        accessToken: token,
        broadcasterId: broadcasterId,
        moderatorId: this.user!.id,
        emoteMode: emoteMode,
        followerMode: followerMode,
        followerModeDurationMinutes: followerModeDurationMinutes,
        subscriberMode: subscriberMode,
        slowMode: slowMode,
        slowModeWaitTimeSeconds: slowModeWaitTimeSeconds,
        uniqueChatMode: uniqueChatMode,
      );
    } catch (e) {
      GeneralHelper.logFailure('Twitch chat settings update failed', e);
      return false;
    }
    if (this.effectiveBroadcasterIdSafe != broadcasterId) return true;
    final base =
        this.roomChatSettings ??
        const TwitchChatSettings(
          emoteMode: false,
          followerMode: false,
          followerModeDurationMinutes: null,
          subscriberMode: false,
          slowMode: false,
          slowModeWaitTimeSeconds: null,
          uniqueChatMode: false,
        );
    this.roomChatSettings = base.copyWithWithUpdates(
      emoteMode: emoteMode,
      followerMode: followerMode,
      followerModeDurationMinutes: followerModeDurationMinutes,
      subscriberMode: subscriberMode,
      slowMode: slowMode,
      slowModeWaitTimeSeconds: slowModeWaitTimeSeconds,
      uniqueChatMode: uniqueChatMode,
    );
    return true;
  }

  /// Room mod sheet: enable or disable Shield Mode in the effective
  /// channel. Returns whether it was applied — never throws;
  /// [roomShieldModeActive] updates only on success.
  @action
  Future<bool> setShieldMode(bool isActive) async {
    if (!this.canManageShieldMode ||
        !this.canModerateSelectedChannel ||
        this.user == null) {
      return false;
    }
    final broadcasterId = this.effectiveBroadcasterId;
    try {
      final token = await this._validAccessToken();
      await this._moderationService.updateShieldModeStatus(
        accessToken: token,
        broadcasterId: broadcasterId,
        moderatorId: this.user!.id,
        isActive: isActive,
      );
    } catch (e) {
      GeneralHelper.logFailure('Twitch Shield Mode update failed', e);
      return false;
    }
    if (this.effectiveBroadcasterIdSafe != broadcasterId) return true;
    this.roomShieldModeActive = isActive;
    return true;
  }

  /// Room mod sheet: post a chat announcement in the effective channel.
  /// Returns whether it was sent — never throws.
  @action
  Future<bool> sendAnnouncement(String message, String color) async {
    if (!this.canSendAnnouncements ||
        !this.canModerateSelectedChannel ||
        this.user == null) {
      return false;
    }
    try {
      final token = await this._validAccessToken();
      await this._moderationService.sendChatAnnouncement(
        accessToken: token,
        broadcasterId: this.effectiveBroadcasterId,
        moderatorId: this.user!.id,
        message: message,
        color: color,
      );
    } catch (e) {
      GeneralHelper.logFailure('Twitch chat announcement failed', e);
      return false;
    }
    return true;
  }

  /// Room mod sheet: load chat settings and Shield Mode for the effective
  /// channel. Failures are logged; existing snapshots are left unchanged.
  @action
  Future<void> refreshRoomModState() async {
    if (this.authState != TwitchAuthState.loggedIn || this.user == null) {
      return;
    }
    final broadcasterId = this.effectiveBroadcasterId;
    final moderatorId = this.user!.id;

    /// A switch while a read is out: its answer is the old channel's.
    bool sameChannel() =>
        this.user?.id == moderatorId &&
        this.effectiveBroadcasterIdSafe == broadcasterId;
    try {
      final token = await this._validAccessToken();
      if (this.canManageChatSettings) {
        final settings = await this._moderationService.getChatSettings(
          accessToken: token,
          broadcasterId: broadcasterId,
          moderatorId: moderatorId,
        );
        if (!sameChannel()) return;
        this.roomChatSettings = settings;
      }
      if (this.canManageShieldMode) {
        final shield = await this._moderationService.getShieldModeStatus(
          accessToken: token,
          broadcasterId: broadcasterId,
          moderatorId: moderatorId,
        );
        if (!sameChannel()) return;
        this.roomShieldModeActive = shield;
      }
    } catch (e) {
      GeneralHelper.logFailure('Twitch room mod state refresh failed', e);
    }
  }

  /// Whether the pin endpoints may be called for the selected channel:
  /// the token must read pins (read bundle or the manage scope) and the
  /// channel must be the user's own or one they moderate.
  bool get _canUsePins =>
      (this.canReadModeration || this.canModerateChats) &&
      (this.selectedChannelId == null ||
          this.moderatedChannelIds.contains(this.selectedChannelId));

  /// Fetch the pinned message for the effective channel. Best-effort —
  /// failures are only logged and leave [pinnedMessage] unchanged.
  @action
  Future<void> refreshPinnedMessage() => this._fetchPinnedMessage();

  /// Body of [refreshPinnedMessage], also called straight from
  /// [pinMessage]: a public action awaiting another public action would
  /// nest a second `AsyncAction`, and mobx's cached zone binds to whatever
  /// zone first ran it — under `testWidgets` (fake async) that silently
  /// parks the refetch outside the flushable zone when the first use
  /// happened in `setUp`.
  Future<void> _fetchPinnedMessage() async {
    if (this.authState != TwitchAuthState.loggedIn ||
        this.user == null ||
        !this._canUsePins) {
      return;
    }
    final broadcasterId = this.effectiveBroadcasterId;
    final moderatorId = this.user!.id;
    final generation = ++this._pinGeneration;
    try {
      final token = await this._validAccessToken();
      final pinned = await this._moderationService.getPinnedChatMessage(
        accessToken: token,
        broadcasterId: broadcasterId,
        moderatorId: moderatorId,
      );

      /// A switch, a newer fetch or an unpin landed meanwhile: this
      /// answer is stale.
      if (generation != this._pinGeneration ||
          !this._samePinTarget(broadcasterId, moderatorId)) {
        return;
      }
      this.pinnedMessage = pinned;
    } catch (e) {
      GeneralHelper.logFailure('Twitch pinned message refresh failed', e);
    }
  }

  /// Bumped by every pin fetch and every local change of [pinnedMessage]
  /// (unpin, channel switch, reset): an answer from an older generation
  /// is dropped.
  int _pinGeneration = 0;

  /// Whether [broadcasterId] / [moderatorId] still name the effective
  /// channel and the signed-in user.
  bool _samePinTarget(String broadcasterId, String moderatorId) =>
      this.user?.id == moderatorId &&
      this.effectiveBroadcasterIdSafe == broadcasterId;

  /// Mod action sheet: pin [event]'s message in the effective channel
  /// (until the stream ends; Helix auto-replaces an existing pin). Returns
  /// whether it was applied — never throws; [pinnedMessage] is refetched
  /// on success.
  @action
  Future<bool> pinMessage(ChatMessageEvent event) async {
    if (!this.canModerateSelectedChannel || this.user == null) return false;

    /// The channel the message was pinned in, even if the user switches
    /// while the token refreshes.
    final broadcasterId = this.effectiveBroadcasterId;
    final moderatorId = this.user!.id;
    try {
      final token = await this._validAccessToken();
      await this._moderationService.pinChatMessage(
        accessToken: token,
        broadcasterId: broadcasterId,
        moderatorId: moderatorId,
        messageId: event.messageId,
      );
    } catch (e) {
      GeneralHelper.logFailure('Twitch message pin failed', e);
      return false;
    }

    /// Switched away meanwhile: the new channel fetched its own pin.
    if (this._samePinTarget(broadcasterId, moderatorId)) {
      await this._fetchPinnedMessage();
    }
    return true;
  }

  /// Unpin the currently pinned message in the effective channel. Returns
  /// whether it was applied — never throws; [pinnedMessage] clears
  /// optimistically on success.
  @action
  Future<bool> unpinMessage() async {
    final pinned = this.pinnedMessage;
    if (!this.canModerateSelectedChannel ||
        this.user == null ||
        pinned == null) {
      return false;
    }
    final broadcasterId = this.effectiveBroadcasterId;
    final moderatorId = this.user!.id;
    try {
      final token = await this._validAccessToken();
      await this._moderationService.unpinChatMessage(
        accessToken: token,
        broadcasterId: broadcasterId,
        moderatorId: moderatorId,
        messageId: pinned.messageId,
      );
    } catch (e) {
      GeneralHelper.logFailure('Twitch message unpin failed', e);
      return false;
    }

    /// Switched away meanwhile: the banner shows the new channel's pin.
    if (this._samePinTarget(broadcasterId, moderatorId)) {
      this._pinGeneration++;
      this.pinnedMessage = null;
    }
    return true;
  }

  /// Whether the ban inbox may fetch anything for the selected channel —
  /// same role/scope gate as the other moderation reads.
  bool get _canUseBanInbox =>
      (this.canReadModeration || this.canModerateChats) &&
      (this.selectedChannelId == null ||
          this.moderatedChannelIds.contains(this.selectedChannelId));

  /// Ban inbox sheet: load the banned/timed-out users and the pending
  /// unban requests for the effective channel. The banned-users list is
  /// own-channel-only (Helix 401s for other channels even with a mod
  /// token) — for moderated channels only the requests load. Best-effort:
  /// failures set [banInboxError] and keep the previous lists.
  @action
  Future<void> refreshBanInbox() async {
    if (this.authState != TwitchAuthState.loggedIn ||
        this.user == null ||
        !this._canUseBanInbox) {
      return;
    }
    final fetchBans = this.selectedChannelId == null && this.canModerateChats;
    final broadcasterId = this.effectiveBroadcasterId;
    final moderatorId = this.user!.id;
    bool sameChannel() =>
        this.user?.id == moderatorId &&
        this.effectiveBroadcasterIdSafe == broadcasterId;
    this.banInboxLoading = true;
    this.banInboxError = null;
    try {
      final token = await this._validAccessToken();
      if (fetchBans) {
        final bans = await this._moderationService.getBannedUsers(
          accessToken: token,
          broadcasterId: broadcasterId,
        );
        if (!sameChannel()) return;
        this.bannedUsers
          ..clear()
          ..addAll(bans);
      } else {
        this.bannedUsers.clear();
      }
      final requests = await this._moderationService.getPendingUnbanRequests(
        accessToken: token,
        broadcasterId: broadcasterId,
        moderatorId: moderatorId,
      );
      if (!sameChannel()) return;
      this.unbanRequests
        ..clear()
        ..addAll(requests);
    } catch (e) {
      GeneralHelper.logFailure('Twitch ban inbox refresh failed', e);
      if (sameChannel()) {
        this.banInboxError = 'Could not load bans and requests';
      }
    } finally {
      this.banInboxLoading = false;
    }
  }

  /// Ban inbox: unban [userId] in the effective channel (also lifts a
  /// timeout and resolves their pending unban request). Returns whether
  /// it was applied — never throws; both inbox lists drop the user
  /// optimistically on success.
  @action
  Future<bool> unbanUser(String userId) async {
    if (!this.canModerateSelectedChannel || this.user == null) return false;
    try {
      final token = await this._validAccessToken();
      await this._moderationService.unbanUser(
        accessToken: token,
        broadcasterId: this.effectiveBroadcasterId,
        moderatorId: this.user!.id,
        userId: userId,
      );
    } catch (e) {
      GeneralHelper.logFailure('Twitch unban failed', e);
      return false;
    }
    this.bannedUsers.removeWhere((user) => user.userId == userId);
    this.unbanRequests.removeWhere((request) => request.userId == userId);
    return true;
  }

  /// Ban inbox: approve or deny the pending unban request [requestId] in
  /// the effective channel (Wave 3 manage scope). Returns whether it was
  /// applied — never throws; the request leaves the inbox optimistically
  /// on success, and an approval also drops the user from the ban list.
  @action
  Future<bool> resolveUnbanRequest(
    String requestId, {
    required bool approved,
  }) async {
    if (!this.canManageUnbanRequests ||
        !this.canModerateSelectedChannel ||
        this.user == null) {
      return false;
    }
    String? resolvedUserId;
    for (final request in this.unbanRequests) {
      if (request.id == requestId) resolvedUserId = request.userId;
    }
    try {
      final token = await this._validAccessToken();
      await this._moderationService.resolveUnbanRequest(
        accessToken: token,
        broadcasterId: this.effectiveBroadcasterId,
        moderatorId: this.user!.id,
        requestId: requestId,
        approved: approved,
      );
    } catch (e) {
      GeneralHelper.logFailure('Twitch unban-request resolve failed', e);
      return false;
    }
    this.unbanRequests.removeWhere((request) => request.id == requestId);
    if (approved && resolvedUserId != null) {
      this.bannedUsers.removeWhere((user) => user.userId == resolvedUserId);
    }
    return true;
  }

  /// Mod action sheet: warn [targetUserId] in the effective channel with
  /// [reason] (Wave 3 manage scope). Returns whether it was applied —
  /// never throws; the sheet surfaces a snackbar on `false`.
  @action
  Future<bool> warnUser(String targetUserId, String reason) async {
    final trimmed = reason.trim();
    if (!this.canWarnUsers ||
        !this.canModerateSelectedChannel ||
        this.user == null ||
        trimmed.isEmpty) {
      return false;
    }
    try {
      final token = await this._validAccessToken();
      await this._moderationService.warnUser(
        accessToken: token,
        broadcasterId: this.effectiveBroadcasterId,
        moderatorId: this.user!.id,
        userId: targetUserId,
        reason: trimmed,
      );
    } catch (e) {
      GeneralHelper.logFailure('Twitch warn failed', e);
      return false;
    }
    return true;
  }

  /// Whether the Shoutout row belongs on [userId]'s card / message sheet
  /// in the selected room: signed in, the room is the user's own channel
  /// or one they moderate, and [userId] is neither the user (no row on
  /// your own messages) nor the room's broadcaster (Twitch refuses a
  /// shoutout of the channel itself). Scope-agnostic on purpose - without
  /// [canShoutout] the row offers the sign-in-again flow instead.
  bool canOfferShoutoutTo(String userId) {
    final user = this.user;
    if (user == null || userId.isEmpty || userId == user.id) return false;
    final selected = this.selectedChannelId;
    if (selected != null && !this.moderatedChannelIds.contains(selected)) {
      return false;
    }
    return userId != this.effectiveBroadcasterId;
  }

  /// Shout out [toUserId] in the selected room (C3). The room and the
  /// moderator are captured before any await, so a channel switch while
  /// the call is out still sends it where it was asked. A 401 refreshes
  /// the token once and retries; a second 401 means the grant itself
  /// lacks the scope (or was revoked) -> [TwitchShoutoutResult.signInAgain]
  /// without ending the session. Never throws; failures are logged.
  Future<TwitchShoutoutResult> sendShoutout(String toUserId) async {
    final user = this.user;
    if (user == null ||
        !this.canShoutout ||
        !this.canOfferShoutoutTo(toUserId)) {
      return TwitchShoutoutResult.failed;
    }
    final fromId = this.effectiveBroadcasterId;
    final moderatorId = user.id;

    /// Null when no token could be had (logged) - the token endpoint's
    /// own 400/401 must not read as a shoutout answer
    Future<String?> token({bool forceRefresh = false}) async {
      try {
        return await this._validAccessToken(forceRefresh: forceRefresh);
      } on _StaleTwitchSession {
        /// Signed out / in again meanwhile - that flow owns the state
        return null;
      } catch (e) {
        GeneralHelper.logFailure('Twitch shoutout token refresh failed', e);
        return null;
      }
    }

    Future<void> send(String token) => this._moderationService.sendShoutout(
      accessToken: token,
      fromBroadcasterId: fromId,
      toBroadcasterId: toUserId,
      moderatorId: moderatorId,
    );
    try {
      final first = await token();
      if (first == null) return TwitchShoutoutResult.failed;
      try {
        await send(first);
      } on TwitchAuthException catch (e) {
        if (e.statusCode != 401) rethrow;
        final refreshed = await token(forceRefresh: true);
        if (refreshed == null) return TwitchShoutoutResult.failed;
        await send(refreshed);
      }
      return TwitchShoutoutResult.sent;
    } catch (e) {
      GeneralHelper.logFailure('Twitch shoutout failed', e);
      return classifyTwitchShoutoutError(e);
    }
  }

  /// User card: warnings issued to [userId] in the effective channel,
  /// newest first. Read-only (the read scope is in the always-held
  /// bundle) — returns null on failure so the card can hide the section.
  Future<List<TwitchWarning>?> fetchUserWarnings(String userId) async {
    if (!this.canReadModeration ||
        this.user == null ||
        (this.selectedChannelId != null &&
            !this.moderatedChannelIds.contains(this.selectedChannelId))) {
      return null;
    }
    try {
      final token = await this._validAccessToken();
      return await this._moderationService.getWarnings(
        accessToken: token,
        broadcasterId: this.effectiveBroadcasterId,
        moderatorId: this.user!.id,
        userId: userId,
      );
    } catch (e) {
      GeneralHelper.logFailure('Twitch warnings fetch failed', e);
      return null;
    }
  }

  /// AutoMod queue: allow or deny the held message [messageId] (Wave 3
  /// manage scope). Returns whether it was applied — never throws; the
  /// row leaves [autoModQueue] optimistically on success (the
  /// `automod.message.update` echo then lands as a no-op).
  @action
  Future<bool> resolveAutoModMessage(
    String messageId, {
    required bool allow,
  }) async {
    if (!this.canManageAutoMod ||
        !this.canModerateSelectedChannel ||
        this.user == null) {
      return false;
    }
    try {
      final token = await this._validAccessToken();
      await this._moderationService.handleAutoModMessage(
        accessToken: token,
        moderatorId: this.user!.id,
        messageId: messageId,
        allow: allow,
      );
    } catch (e) {
      GeneralHelper.logFailure('Twitch automod resolve failed', e);
      return false;
    }
    this.autoModQueue.removeWhere((held) => held.messageId == messageId);
    return true;
  }

  /// `automod.message.hold` v2 — queue the held message (deduped by
  /// message id: Twitch redelivers after socket reconnects).
  @action
  void applyAutoModMessageHold(AutoModMessageHoldEvent event) {
    if (!this._isCurrentRoom(event.broadcasterUserId)) return;
    if (!this._moderationKeyIsNew(
      '${this.effectiveBroadcasterIdSafe}:automod-hold:${event.messageId}',
    )) {
      return;
    }
    this.autoModQueue.add(event);
  }

  /// `automod.message.update` v2 — the held message was resolved (by any
  /// mod) or expired. Idempotent remove; no dedup key needed.
  @action
  void applyAutoModMessageUpdate(AutoModMessageUpdateEvent event) {
    this.autoModQueue.removeWhere((held) => held.messageId == event.messageId);
  }

  /// A usable access token — refreshes (and persists the new pair) when
  /// due or forced. Refresh tokens of device-flow clients are single-use,
  /// so concurrent callers share one in-flight refresh: a second refresh
  /// with the same token would be rejected and read as a dead session.
  /// A valid access token for a one-off read outside the store (the user
  /// card's Helix lookups) - refreshed when it is about to expire. Null
  /// when logged out or the refresh fails (logged).
  Future<String?> accessTokenForRead() async {
    if (!this.isLoggedIn) return null;
    try {
      return await this._validAccessToken();
    } catch (e) {
      GeneralHelper.logFailure('Twitch access token refresh failed', e);
      return null;
    }
  }

  /// A current access token for one-off calls outside the store (the
  /// stream info sheet's `TwitchStreamInfoService`); [forceRefresh] is
  /// the 401 retry path. Throws [TwitchAuthException] without a session,
  /// also when it was replaced meanwhile (never the old one's token).
  Future<String> accessTokenForCall({bool forceRefresh = false}) async {
    try {
      return await this._validAccessToken(forceRefresh: forceRefresh);
    } on _StaleTwitchSession {
      throw const TwitchAuthException('Twitch session changed meanwhile');
    }
  }

  Future<String> _validAccessToken({bool forceRefresh = false}) async {
    final auth = this._authBox.get(TwitchAuth.kBoxKey);
    if (auth == null) throw const TwitchAuthException('Not logged in');

    if (!forceRefresh && !auth.expiresWithin(kRefreshWindow)) {
      return auth.accessToken;
    }
    final inFlight = this._refreshInFlight;
    if (inFlight != null && identical(this._refreshInFlightAuth, auth)) {
      return inFlight;
    }
    late final Future<String> refresh;
    refresh = this._refreshAuth(auth).whenComplete(() {
      if (identical(this._refreshInFlight, refresh)) {
        this._refreshInFlight = null;
        this._refreshInFlightAuth = null;
      }
    });
    this._refreshInFlight = refresh;
    this._refreshInFlightAuth = auth;
    return refresh;
  }

  /// Whether [auth] is still the stored session (not logged out, wiped or
  /// replaced by a new login).
  bool _isCurrentSession(TwitchAuth auth) =>
      identical(this._authBox.get(TwitchAuth.kBoxKey), auth);

  Future<String> _refreshAuth(TwitchAuth auth) async {
    final TwitchToken token;
    try {
      token = await this._authService.refreshToken(auth.refreshToken);
    } catch (_) {
      /// A dead grant (or an offline failure) of a session that is
      /// already gone must not log out - or fail - the one that
      /// replaced it.
      if (!this._isCurrentSession(auth)) throw const _StaleTwitchSession();
      rethrow;
    }
    if (!this._isCurrentSession(auth)) throw const _StaleTwitchSession();
    auth
      ..accessToken = token.accessToken
      ..refreshToken = token.refreshToken ?? auth.refreshToken
      ..expiresAtMs =
          DateTime.now().millisecondsSinceEpoch + token.expiresIn * 1000;
    await auth.save();
    return auth.accessToken;
  }

  /// A 400/401/403 from the token endpoint: the refresh token is dead
  /// (Twitch answers an invalid one with 400).
  static bool _isDeadRefresh(TwitchAuthException e) =>
      e.statusCode == 400 || e.statusCode == 401 || e.statusCode == 403;

  Future<void> _persistAuth(TwitchToken token, TwitchUser user) async {
    await this._authBox.put(
      TwitchAuth.kBoxKey,
      TwitchAuth(
        accessToken: token.accessToken,
        refreshToken: token.refreshToken ?? '',
        expiresAtMs:
            DateTime.now().millisecondsSinceEpoch + token.expiresIn * 1000,
        scopes: token.scope,
        userId: user.id,
        userLogin: user.login,
        userDisplayName: user.displayName,
      ),
    );
  }

  /// Live rows of the selected channel as they arrive - no history
  /// backfill, no channel-switch restores (text-to-speech listens here)
  final StreamController<ChatMessageEvent> _liveMessages =
      StreamController.broadcast();

  Stream<ChatMessageEvent> get liveMessages => this._liveMessages.stream;

  /// Activity feed rows for the user's OWN channel (follows, cheers,
  /// points, hype trains, subs / gifts / raids from chat notices) -
  /// whichever channel the chat shows. `ActivityStore` listens.
  final StreamController<ActivityEvent> _activityEvents =
      StreamController.broadcast();

  Stream<ActivityEvent> get activityEvents => this._activityEvents.stream;

  /// The user's own raids as they go out (`channel.raid` with
  /// `from_broadcaster_user_id`), subscribed only for a token with
  /// `channel:manage:raids` - the raid controller confirms a pending
  /// raid with it.
  final StreamController<ChannelRaidEvent> _outgoingRaids =
      StreamController.broadcast();

  Stream<ChannelRaidEvent> get outgoingRaids => this._outgoingRaids.stream;

  void _onOutgoingRaid(ChannelRaidEvent event) {
    if (this._outgoingRaids.isClosed ||
        event.fromBroadcasterId != this.user?.id) {
      return;
    }
    this._outgoingRaids.add(event);
  }

  /// The own channel's polls as EventSub reports them (`channel.poll.*`),
  /// subscribed only for a token with `channel:manage:polls` - the poll
  /// controller follows them.
  final StreamController<TwitchPoll> _pollEvents = StreamController.broadcast();

  Stream<TwitchPoll> get pollEvents => this._pollEvents.stream;

  void _onPollEvent(ChannelPollEvent event) {
    if (this._pollEvents.isClosed ||
        event.poll.broadcasterId != this.user?.id) {
      return;
    }
    this._pollEvents.add(event.poll);
  }

  /// The own channel's predictions as EventSub reports them
  /// (`channel.prediction.*`), subscribed only for a token with
  /// `channel:manage:predictions` - the prediction controller follows them.
  final StreamController<TwitchPrediction> _predictionEvents =
      StreamController.broadcast();

  Stream<TwitchPrediction> get predictionEvents =>
      this._predictionEvents.stream;

  void _onPredictionEvent(ChannelPredictionEvent event) {
    if (this._predictionEvents.isClosed ||
        event.prediction.broadcasterId != this.user?.id) {
      return;
    }
    this._predictionEvents.add(event.prediction);
  }

  /// Activity scopes the token lacks (empty once signed in after the
  /// activity upgrade) - the feed offers a new sign-in for them.
  List<String> get missingActivityScopes {
    final scopes = this._authBox.get(TwitchAuth.kBoxKey)?.scopes ?? const [];
    return [
      for (final scope in kTwitchActivityScopes)
        if (!scopes.contains(scope)) scope,
    ];
  }

  /// EventSub activity types the token can subscribe.
  Set<String> get activityEventSubTypes {
    final scopes = this._authBox.get(TwitchAuth.kBoxKey)?.scopes ?? const [];
    return {
      for (final entry in TwitchEventSubService.kActivityTypes.entries)
        if (scopes.contains(entry.value.scope)) entry.key,
    };
  }

  void _onActivity(
    String type,
    Map<String, Object?> event,
    String messageId,
    DateTime sentAt,
  ) {
    final ownId = this.user?.id;
    if (ownId == null || this._activityEvents.isClosed) return;
    final activity = twitchActivityFromEventSub(
      type: type,
      event: event,
      channelId: ownId,
      messageId: messageId,
      sentAt: sentAt,
    );
    if (activity != null) this._activityEvents.add(activity);
  }

  /// Newest followers of the own channel as feed rows (fills the gap
  /// while the app was closed). Empty on any failure.
  Future<List<ActivityEvent>> recentFollowerActivity() async {
    final ownId = this.user?.id;
    if (ownId == null || this.authState != TwitchAuthState.loggedIn) {
      return const [];
    }
    try {
      final rows = await this._channelService.getRecentFollowers(
        accessToken: await this._validAccessToken(),
        broadcasterId: ownId,
      );
      return [for (final row in rows) ?twitchActivityFromFollower(row, ownId)];
    } catch (e) {
      GeneralHelper.logFailure('Twitch follower backfill failed', e);
      return const [];
    }
  }

  @action
  void _appendMessage(ChatMessageEvent event) {
    if (this._channelSwitchInProgress) {
      this._bufferMessageDuringSwitch(event);
      return;
    }
    if (!event.isHistorical && !this._liveMessages.isClosed) {
      this._liveMessages.add(event);
    }
    final color = event.color;
    if (color != null && color.isNotEmpty) {
      this._chatterColors[event.chatterUserId] = color;
    }
    final fromPending = this._pendingFirstMessageIds.remove(event.messageId);
    final isFirst =
        event.isFirstMessage ||
        fromPending ||
        event.messageType == 'user_intro';
    this.messages.add(
      isFirst && !event.isFirstMessage
          ? event.copyWith(isFirstMessage: true)
          : event,
    );
    this._arrivalSeq++;
    this._trimMessages();
  }

  /// Drops the oldest rows past [messageCap] with their delete /
  /// tombstone records - kept for now while a reader is scrolled up
  void _trimMessages() {
    while (this.messages.length > this.messageCap.value) {
      final evictedMessage = this.messages.first;
      final evicted = evictedMessage.messageId;

      /// Into the session history BEFORE [_forgetEvicted] wipes the
      /// tombstone records — the snapshot is all the user card gets.
      this._recordHistory(
        evictedMessage,
        isDeleted: this._deletedMessageIds.contains(evicted),
        info: this._tombstoneInfos[evicted],
        actor: this._deletedMessageActors[evicted],
      );
      this.resumeGapBoundaries.remove(evicted);
      if (this.messageCap.holding) {
        this._evictedWhileHeld.add(evicted);

        /// Only rows a frozen view can still show need their records
        if (this._evictedWhileHeld.length > kChatHeldRows) {
          this._forgetEvicted(this._evictedWhileHeld.removeAt(0));
        }
      } else {
        this._forgetEvicted(evicted);
      }
      this.messages.removeAt(0);
    }
  }

  /// A message left a buffer because of the cap (and only then): retain
  /// it in the session history for the user card, with its tombstone
  /// state frozen as of now.
  void _recordHistory(
    ChatMessageEvent message, {
    required bool isDeleted,
    ChatTombstoneInfo? info,
    String? actor,
  }) {
    this._chatHistory?.record(
      platform: ChatHistoryPlatform.twitch,
      channelKey: message.broadcasterUserId,
      authorKey: message.chatterUserId,
      message: message,
      tombstone: ChatHistoryTombstone(
        isDeleted: isDeleted,
        marker: chatTombstoneMarker(info ?? const ChatTombstoneInfo.deleted()),
        actor: actor,
      ),
    );
  }

  void _forgetEvicted(String messageId) {
    this._deletedMessageIds.remove(messageId);
    this._deletedMessageActors.remove(messageId);
    this._tombstoneInfos.remove(messageId);
  }

  /// A reader scrolled up in the chat: stop dropping the oldest rows
  /// under them ([ChatBufferCap]). Pair with [releaseScrollback].
  void holdScrollback() => this.messageCap.hold();

  /// The reader is back at the newest row: trim back to 500.
  void releaseScrollback() {
    if (!this.messageCap.release()) return;
    runInAction(() {
      this._evictedWhileHeld
        ..forEach(this._forgetEvicted)
        ..clear();
      this._trimMessages();
    });
  }

  /// Route a live EventSub row into the matching channel buffer so the
  /// post-[selectChannel] clear/restore cannot drop it.
  void _bufferMessageDuringSwitch(ChatMessageEvent event) {
    final buffer = this._channelBuffers.putIfAbsent(
      event.broadcasterUserId,
      _ChannelBuffer.empty,
    );
    final fromPending = this._pendingFirstMessageIds.remove(event.messageId);
    final isFirst =
        event.isFirstMessage ||
        fromPending ||
        event.messageType == 'user_intro';
    buffer.messages.add(
      isFirst && !event.isFirstMessage
          ? event.copyWith(isFirstMessage: true)
          : event,
    );
    buffer.arrivalSeq++;
    while (buffer.messages.length > kMaxMessages) {
      final evictedMessage = buffer.messages.first;
      final evicted = evictedMessage.messageId;
      this._recordHistory(
        evictedMessage,
        isDeleted: buffer.deletedMessageIds.contains(evicted),
        info: buffer.tombstoneInfos[evicted],
        actor: buffer.deletedMessageActors[evicted],
      );
      buffer.deletedMessageIds.remove(evicted);
      buffer.deletedMessageActors.remove(evicted);
      buffer.tombstoneInfos.remove(evicted);
      this.resumeGapBoundaries.remove(evicted);
      buffer.messages.removeAt(0);
    }
  }

  /// Merge the effective channel's recent history (once per channel per
  /// session) ahead of whatever arrived live meanwhile. Best-effort and
  /// anonymous: any failure just leaves the live-only timeline.
  ///
  /// History rows are prepended without touching [_arrivalSeq], so every
  /// live row keeps its seq (base = seq - length shifts down with the
  /// prepend) and banner placement stays put.
  Future<void> _backfillHistory() async {
    if (this.user == null) return;
    final broadcasterId = this.effectiveBroadcasterId;
    final login = this.effectiveBroadcasterLogin;
    if (this._backfilledBroadcasters.contains(broadcasterId)) return;

    /// Settings box may be closed in isolated store tests — no history.
    if (!Hive.isBoxOpen(HiveKeys.Settings.name)) return;
    final enabled = Hive.box(
      HiveKeys.Settings.name,
    ).get(SettingsKeys.TwitchChatLoadHistory.name, defaultValue: true);
    if (enabled != true) return;
    this._backfilledBroadcasters.add(broadcasterId);

    List<ChatMessageEvent> history;
    try {
      history = await this._recentMessagesService.fetch(
        login,
        limit: kHistoryLimit,
      );
    } catch (e) {
      GeneralHelper.logFailure('Twitch chat history backfill failed', e);
      this._backfilledBroadcasters.remove(broadcasterId);
      return;
    }
    if (history.isEmpty) return;

    runInAction(() {
      final visible =
          !this._channelSwitchInProgress &&
          this.effectiveBroadcasterIdSafe == broadcasterId;
      final List<ChatMessageEvent> destination;
      if (visible) {
        destination = this.messages;
      } else {
        final buffer = this._channelBuffers[broadcasterId];
        if (buffer == null) return;
        destination = buffer.messages;
      }

      final known = {for (final m in destination) m.messageId};

      /// Only rows older than the first live row — a history entry that
      /// also arrived live is already on screen.
      final fresh = [
        for (final m in history)
          if (!known.contains(m.messageId) &&
              m.broadcasterUserId == broadcasterId)
            m,
      ];
      final room = kMaxMessages - destination.length;
      if (fresh.isEmpty || room <= 0) return;
      final merged = fresh.length > room
          ? fresh.sublist(fresh.length - room)
          : fresh;
      destination.insertAll(0, merged);
      if (visible) {
        for (final message in merged) {
          final color = message.color;
          if (color != null &&
              color.isNotEmpty &&
              !this._chatterColors.containsKey(message.chatterUserId)) {
            this._chatterColors[message.chatterUserId] = color;
          }
        }
        this.lifecycleVersion++;
      }
    });
  }

  /// App back in the foreground (main.dart's lifecycle observer, next to
  /// the YouTube engine's hook): iOS suspends the app with its sockets,
  /// so the EventSub session died with the background stay. A session
  /// already backing off reconnects NOW instead of waiting out the
  /// watchdog/backoff; either way the background window the socket missed
  /// is re-fetched ([_catchUpMissed]) — Twitch never replays a lost
  /// session. A live connection is not disturbed.
  @action
  void reconnectAfterResume() {
    if (this.user == null || this._eventSub == null) return;

    /// A resume mid-initial-connect: the join backfill
    /// ([_backfillHistory]) belongs to that connect and prepends ahead of
    /// whatever arrived live — an interleaved catch-up insert could land
    /// older rows above newer prepended ones, so the connect flow owns
    /// this window. Checked BEFORE the restart below flips a backing-off
    /// session to `connecting` (that path's backfill already ran — its
    /// window is exactly what the catch-up re-fetches).
    final joinBackfillOwnsTheWindow =
        this.chatConnection == TwitchChatConnectionState.connecting;
    if (this.chatConnection == TwitchChatConnectionState.reconnecting ||
        this.chatConnection == TwitchChatConnectionState.failed) {
      unawaited(this.connectChat());
    }
    if (!joinBackfillOwnsTheWindow) unawaited(this._catchUpMissed());
  }

  /// Re-fetch the effective channel's recent history after a background
  /// stay, or after the EventSub session came back from a drop
  /// ([_onEventSubState]), and merge only the rows of the missed window:
  /// newer than the pre-resume tail, deduped by id (live rows that beat the fetch win),
  /// inserted timestamp-sorted mid-buffer (live rows may already sit past
  /// them), NOT `isHistorical` (the reader had the chat open — these are
  /// late, not join-history). Silent for text-to-speech: the live stream
  /// is not touched (same contract as the connect-time backfill).
  ///
  /// When the window's oldest row postdates its actual buffer predecessor
  /// beyond [kResumeGapEpsilon], the fetch couldn't reach back — the
  /// boundary id lands in [resumeGapBoundaries] so the timeline draws the
  /// "some messages while away are missing" divider. The normal cap trim
  /// runs afterwards, so evicted rows keep feeding the session
  /// ChatHistoryStore.
  ///
  /// The symmetric hole is deliberately unhandled: when the fetch window
  /// sits inside live coverage (a gap in live DELIVERY, not in the
  /// history), nothing is fetched and no gap is marked — too narrow to
  /// chase.
  ///
  /// Honors the join-history setting (a user who disabled fetched history
  /// gets none here either). Best-effort and anonymous: any failure just
  /// leaves the live-only timeline.
  Future<void> _catchUpMissed() async {
    if (this._channelSwitchInProgress) return;
    final broadcasterId = this.effectiveBroadcasterId;
    final login = this.effectiveBroadcasterLogin;

    /// Settings box may be closed in isolated store tests — no catch-up.
    if (!Hive.isBoxOpen(HiveKeys.Settings.name)) return;
    final enabled = Hive.box(
      HiveKeys.Settings.name,
    ).get(SettingsKeys.TwitchChatLoadHistory.name, defaultValue: true);
    if (enabled != true) return;

    /// The pre-resume tail: catch-up rows must not be OLDER than it (rows
    /// older than it were either seen or cap-evicted — never resurrected).
    /// Timestamp-equal unknown rows pass; the id dedupe below already
    /// protects the tail row itself.
    final tailAt = this.messages.isEmpty ? null : this.messages.last.receivedAt;

    List<ChatMessageEvent> history;
    try {
      history = await this._recentMessagesService.fetch(
        login,
        limit: kResumeCatchUpLimit,
      );
    } catch (e) {
      GeneralHelper.logFailure('Twitch chat catch-up failed', e);
      return;
    }
    if (history.isEmpty) return;

    runInAction(() {
      /// A channel switch mid-fetch: the answer is the old channel's.
      if (this._channelSwitchInProgress ||
          this.effectiveBroadcasterIdSafe != broadcasterId) {
        return;
      }
      final known = {for (final m in this.messages) m.messageId};
      final fresh = [
        for (final m in history)
          if (!known.contains(m.messageId) &&
              m.broadcasterUserId == broadcasterId &&
              m.receivedAt != null &&
              (tailAt == null || !m.receivedAt!.isBefore(tailAt)))
            m.copyWith(isHistorical: false),
      ];
      if (fresh.isEmpty) return;

      /// Timestamp-sorted mid-buffer insert, oldest first — a live row
      /// that arrived during the fetch keeps its newer slot.
      var oldestInsertIndex = -1;
      for (final row in fresh) {
        final at = row.receivedAt!;
        final index =
            this.messages.lastIndexWhere((m) {
              final mine = m.receivedAt;
              return mine == null || !mine.isAfter(at);
            }) +
            1;

        /// Inserting at [index] grows the buffer, so the position-derived
        /// seqs of every row BELOW it (base = _arrivalSeq - length + 1
        /// moves with the length) shift down by one while notices keep
        /// their absolute afterSeq — decrement the anchors in the shifted
        /// region so a banner (e.g. a /clear) stays glued to its row.
        final base = this._arrivalSeq - this.messages.length + 1;
        this.messages.insert(index, row);
        this._shiftNoticeAnchorsForInsert(base + index);
        if (oldestInsertIndex < 0) oldestInsertIndex = index;
        final color = row.color;
        if (color != null &&
            color.isNotEmpty &&
            !this._chatterColors.containsKey(row.chatterUserId)) {
          this._chatterColors[row.chatterUserId] = color;
        }
      }

      /// The window didn't reach back → the gap divider goes above the
      /// oldest catch-up row. Judged against the row it ACTUALLY follows,
      /// not the pre-fetch tail: live rows that arrived mid-fetch may
      /// bridge the window contiguously even when the history itself is
      /// truncated. "Reached back" is the history's oldest row, not the
      /// first missed one - in a quiet chat that one sits a normal pause
      /// after its predecessor and nothing is missing.
      final predecessorAt = oldestInsertIndex > 0
          ? this.messages[oldestInsertIndex - 1].receivedAt
          : null;
      final oldestAt = history
          .where((m) => m.broadcasterUserId == broadcasterId)
          .map((m) => m.receivedAt)
          .whereType<DateTime>()
          .reduce((a, b) => a.isBefore(b) ? a : b);
      if (predecessorAt != null &&
          oldestAt.difference(predecessorAt) > kResumeGapEpsilon) {
        this.resumeGapBoundaries.add(fresh.first.messageId);
      }
      this._trimMessages();
      this.lifecycleVersion++;
    });
  }

  /// A mid-buffer insert whose row took seq [insertedSeq] shifted the
  /// seqs of all rows below it down by one — move every banner anchor in
  /// that region with them (notices are plain containers, replaced in
  /// place like the reconnect-promote path in [_appendNotification]).
  void _shiftNoticeAnchorsForInsert(int insertedSeq) {
    for (var i = 0; i < this.systemNotices.length; i++) {
      final notice = this.systemNotices[i];
      if (notice.afterSeq < insertedSeq) {
        this.systemNotices[i] = ChatSystemNotice(
          afterSeq: notice.afterSeq - 1,
          kind: notice.kind,
        );
      }
    }
    for (var i = 0; i < this.chatNotifications.length; i++) {
      final notice = this.chatNotifications[i];
      if (notice.afterSeq < insertedSeq) {
        this.chatNotifications[i] = ChatNotificationNotice(
          afterSeq: notice.afterSeq - 1,
          event: notice.event,
        );
      }
    }
  }

  @action
  void applyIrcFirstMessage(String messageId) {
    final index = this.messages.indexWhere(
      (message) => message.messageId == messageId,
    );
    if (index >= 0) {
      final current = this.messages[index];
      if (!current.isFirstMessage) {
        this.messages[index] = current.copyWith(isFirstMessage: true);
      }
      return;
    }
    this._pendingFirstMessageIds.add(messageId);
    while (this._pendingFirstMessageIds.length > _kPendingFirstMessageCap) {
      this._pendingFirstMessageIds.remove(this._pendingFirstMessageIds.first);
    }
  }

  /// Debug/dogfood only: inject a crafted event into the live buffer so
  /// rendering paths that are hard to reproduce on demand (GIF fragments,
  /// power-ups, shared-chat source chips) can be exercised in the running
  /// app. Stamps the selected channel + arrival time. No-op in release.
  @action
  void debugInjectMessage(ChatMessageEvent event) {
    if (!kDebugMode) return;
    this._appendMessage(
      event.copyWith(
        broadcasterUserId: this.effectiveBroadcasterIdSafe.isNotEmpty
            ? this.effectiveBroadcasterIdSafe
            : event.broadcasterUserId,
        receivedAt: DateTime.now(),
      ),
    );
  }

  Future<void> _connectIrcSidecar(String token) async {
    final login = this.user?.login;
    if (login == null || login.isEmpty) return;
    try {
      await this._ircSidecar?.dispose();
      this._ircSidecar = this._ircSidecarFactory(this.applyIrcFirstMessage)
        ..tokenProvider = this._validAccessToken;
      await this._ircSidecar!.connect(
        accessToken: token,
        login: login,
        channelLogin: this.effectiveBroadcasterLogin,
      );
    } catch (e) {
      GeneralHelper.logFailure('Twitch IRC sidecar connect failed', e);
    }
  }

  @action
  void _appendNotification(ChatNotificationEvent event) {
    if (this._channelSwitchInProgress) {
      final buffer = this._channelBuffers.putIfAbsent(
        event.broadcasterUserId,
        _ChannelBuffer.empty,
      );
      final existing = buffer.chatNotifications.indexWhere(
        (notice) => notice.event.messageId == event.messageId,
      );
      if (existing >= 0) {
        buffer.chatNotifications[existing] = ChatNotificationNotice(
          afterSeq: buffer.chatNotifications[existing].afterSeq,
          event: event,
        );
      } else {
        buffer.chatNotifications.add(
          ChatNotificationNotice(afterSeq: buffer.arrivalSeq, event: event),
        );
      }
      return;
    }
    final color = event.color;
    if (color != null && color.isNotEmpty) {
      this._chatterColors[event.chatterUserId] = color;
    }

    /// Replace a prior notice with the same message id (shared-chat
    /// promote / reconnect) so announcement color updates land.
    final existing = this.chatNotifications.indexWhere(
      (notice) => notice.event.messageId == event.messageId,
    );
    if (existing >= 0) {
      this.chatNotifications[existing] = ChatNotificationNotice(
        afterSeq: this.chatNotifications[existing].afterSeq,
        event: event,
      );
    } else {
      this.chatNotifications.add(
        ChatNotificationNotice(afterSeq: this._arrivalSeq, event: event),
      );
    }
    this.lifecycleVersion++;
  }

  /// Hex color last seen for [userId], if any (`#RRGGBB`).
  String? chatterColor(String userId) => this._chatterColors[userId];

  /// Lowercase login -> user id, learnt from rows and Helix lookups (an
  /// id never changes; a login can, which the lookup by login then misses).
  final Map<String, String> _loginIds = <String, String>{};

  /// The user id behind an @[login] whose mention fragment has none -
  /// recent-messages history builds mentions from the text alone - when
  /// someone with that login has a row in the buffer or was looked up.
  String? userIdForLogin(String login) {
    final key = login.toLowerCase();
    final known = this._loginIds[key];
    if (known != null) return known;
    for (final message in this.messages) {
      if (message.chatterUserLogin.toLowerCase() == key) {
        return this._loginIds[key] = message.chatterUserId;
      }
    }
    return null;
  }

  /// [userIdForLogin], else Twitch's user lookup by login (tap on a history
  /// @mention). Null when signed out, no such user or the lookup failed.
  Future<String?> resolveUserIdForLogin(
    String login, {
    TwitchUserService? userService,
  }) async {
    final local = this.userIdForLogin(login);
    if (local != null) return local;
    final accessToken = await this.accessTokenForRead();
    if (accessToken == null) return null;
    final service =
        userService ??
        (GetIt.instance.isRegistered<TwitchUserService>()
            ? GetIt.instance<TwitchUserService>()
            : TwitchUserService());
    try {
      final user = await service.fetchUserByLogin(
        accessToken: accessToken,
        login: login,
      );
      if (user == null) return null;
      return this._loginIds[login.toLowerCase()] = user.id;
    } catch (e) {
      GeneralHelper.logFailure(
        'Twitch mention: user lookup by login failed',
        e,
      );
      return null;
    }
  }

  /// Messages from [userId] in the current channel for the user card,
  /// newest first: the live buffer's matches (full fidelity, live
  /// tombstone state — a null snapshot on the entry) preceded by the
  /// session history's older ones (feed-time tombstone snapshot). Live
  /// and history never overlap — history holds only cap-evicted rows.
  List<UserCardMessage<ChatMessageEvent>> messagesForChatter(String userId) {
    final history =
        this._chatHistory?.historyFor(
          platform: ChatHistoryPlatform.twitch,
          channelKey: this.effectiveBroadcasterIdSafe,
          authorKey: userId,
        ) ??
        const <ChatHistoryEntry>[];
    final merged = <UserCardMessage<ChatMessageEvent>>[
      for (final entry in history)
        UserCardMessage(
          entry.message as ChatMessageEvent,
          tombstoneSnapshot: entry.tombstone,
        ),
      for (final message in this.messages)
        if (message.chatterUserId == userId) UserCardMessage(message),
    ];
    return merged.reversed.toList();
  }

  /// Chatter color for the user card header — newest buffered message
  /// first, then the rolling color map.
  String? newestChatterColor(String userId) {
    for (var i = this.messages.length - 1; i >= 0; i--) {
      final message = this.messages[i];
      if (message.chatterUserId == userId) {
        return message.color ?? this._chatterColors[userId];
      }
    }
    return this._chatterColors[userId];
  }

  /// Test seam — the store's message intake is normally fed by the
  /// EventSub service callback.
  @action
  void appendChatMessageForTest(ChatMessageEvent event) =>
      this._appendMessage(event);

  @action
  void appendChatNotificationForTest(ChatNotificationEvent event) =>
      this._appendNotification(event);

  /// Every room this store holds rows for, keyed like the rows' own room
  /// ([ChatMessageEvent.broadcasterUserId]): the selected room's live
  /// [messages] and the snapshots of the rooms switched away from. While
  /// a switch runs only the snapshots - the live list still holds the
  /// room being left. Read-only, for surfaces across rooms (the mentions
  /// view); plain read, not observable.
  Map<String, List<ChatMessageEvent>> bufferedRooms() {
    final current = this._channelSwitchInProgress
        ? null
        : this.effectiveBroadcasterIdSafe;
    return {
      for (final MapEntry(:key, :value) in this._channelBuffers.entries)
        if (key != current) key: List.unmodifiable(value.messages),
      if (current != null && current.isNotEmpty)
        current: UnmodifiableListView(this.messages),
    };
  }

  /// [messageId]'s tombstone in [broadcasterId]'s room: [tombstoneInfo]
  /// for the selected room, the snapshot's record for one switched away
  /// from (rows drawn outside the timeline, e.g. the mentions view).
  ChatTombstoneInfo? tombstoneInfoIn(String broadcasterId, String messageId) {
    if (!this._channelSwitchInProgress &&
        broadcasterId == this.effectiveBroadcasterIdSafe) {
      return this.tombstoneInfo(messageId);
    }
    final buffer = this._channelBuffers[broadcasterId];
    if (buffer == null || !buffer.deletedMessageIds.contains(messageId)) {
      return null;
    }
    return buffer.tombstoneInfos[messageId] ??
        const ChatTombstoneInfo.deleted();
  }

  /// Whether [messageId] is tombstoned — plain read (reactivity rides
  /// [lifecycleVersion]).
  bool isMessageDeleted(String messageId) =>
      this._deletedMessageIds.contains(messageId);

  /// Tombstone kind/marker info for [messageId] — defaults to deleted
  /// when the id is tombstoned without a richer reason.
  ChatTombstoneInfo? tombstoneInfo(String messageId) {
    if (!this._deletedMessageIds.contains(messageId)) return null;
    return this._tombstoneInfos[messageId] ?? const ChatTombstoneInfo.deleted();
  }

  /// Display name of the moderator who deleted [messageId] — null for
  /// purges, /clear, and unknown/untombstoned ids. Plain read (reactivity
  /// rides [lifecycleVersion]).
  String? deletedMessageActor(String messageId) =>
      this._deletedMessageActors[messageId];

  /// Visible messages + system notices + chat notifications in arrival
  /// order — the window's single render source. A banner sorts after every
  /// message whose seq is <= afterSeq; front eviction drops old seqs
  /// naturally.
  List<Object> messagesWithNotices() {
    final banners = <({int afterSeq, Object item})>[
      for (final notice in this.systemNotices)
        (afterSeq: notice.afterSeq, item: notice),
      for (final notice in this.chatNotifications)
        (afterSeq: notice.afterSeq, item: notice),
    ]..sort((a, b) => a.afterSeq.compareTo(b.afterSeq));
    if (banners.isEmpty) return List.of(this.messages);

    final base = this._arrivalSeq - this.messages.length + 1;
    final merged = <Object>[];
    var bannerIndex = 0;
    for (var i = 0; i < this.messages.length; i++) {
      final seq = base + i;
      while (bannerIndex < banners.length &&
          banners[bannerIndex].afterSeq < seq) {
        merged.add(banners[bannerIndex].item);
        bannerIndex++;
      }
      merged.add(this.messages[i]);
    }
    while (bannerIndex < banners.length) {
      merged.add(banners[bannerIndex].item);
      bannerIndex++;
    }
    return merged;
  }

  /// Whether an EventSub event about [broadcasterId] belongs to the room
  /// on screen. A channel switch selects the new room first, then deletes
  /// the old subscriptions one by one - their clear / purge / delete
  /// events keep arriving meanwhile and must not land on (or in the
  /// session history of) the new room. The own-channel `channel.moderate`
  /// sub delivers the own channel's actions while another channel is
  /// viewed. Null (a local action, an event without the field) = here.
  bool _isCurrentRoom(String? broadcasterId) =>
      broadcasterId == null || broadcasterId == this.effectiveBroadcasterIdSafe;

  /// Moderation lifecycle — all idempotent; events for unknown/evicted
  /// ids are no-ops. [lifecycleVersion] bumps only on real mutations.
  /// Duplicate deliveries (and the EventSub echo of a local mod action)
  /// are skipped via the applied-keys dedup.
  @action
  void applyMessageDelete(ChatMessageDeleteEvent event) {
    if (!this._isCurrentRoom(event.broadcasterUserId)) return;
    if (!this._moderationKeyIsNew(
      '${this.effectiveBroadcasterIdSafe}:delete:${event.messageId}',
    )) {
      return;
    }
    final visible = this.messages.any(
      (message) => message.messageId == event.messageId,
    );
    if (visible &&
        this._stampTombstone(
          event.messageId,
          const ChatTombstoneInfo.deleted(),
        )) {
      final actor = event.userName;
      if (actor != null) {
        this._deletedMessageActors[event.messageId] = actor;
      }
      this.lifecycleVersion++;
    } else if (!visible) {
      /// Already in the session history: the event names its author
      final changed =
          this._chatHistory?.markDeleted(
            platform: ChatHistoryPlatform.twitch,
            channelKey: this.effectiveBroadcasterIdSafe,
            authorKey: event.targetUserId,
            tombstone: ChatHistoryTombstone(
              isDeleted: true,
              marker: chatTombstoneMarker(const ChatTombstoneInfo.deleted()),
              actor: event.userName,
            ),
            only: (message) =>
                message is ChatMessageEvent &&
                message.messageId == event.messageId,
          ) ??
          0;
      if (changed > 0) this.lifecycleVersion++;
    }
  }

  /// `channel.moderate` — delete (actor reveal), timeout / ban (marker).
  @action
  void applyChannelModerate(ChannelModerateEvent event) {
    if (!this._isCurrentRoom(event.broadcasterUserId)) return;
    switch (event.action) {
      case 'delete':
      case 'shared_chat_delete':
        final delete = event.delete ?? event.sharedChatDelete;
        if (delete != null) {
          this.applyModerationDelete(delete.messageId, event.moderatorUserName);
        }
      case 'timeout':
      case 'shared_chat_timeout':
        final timeout = event.timeout ?? event.sharedChatTimeout;
        if (timeout != null) {
          this.applyModerationTimeout(
            timeout.userId,
            timeoutDurationFromExpiresAt(timeout.expiresAt),
          );
        }
      case 'ban':
      case 'shared_chat_ban':
        final ban = event.ban ?? event.sharedChatBan;
        if (ban != null) {
          this.applyModerationBan(ban.userId);
        }
    }
  }

  /// `channel.moderate` delete — tombstone + actor in one event (a
  /// superset of `message_delete`). Both orderings converge: the version
  /// bumps on any real change, so a `message_delete`-first tombstone gains
  /// its actor (and tap target) when this lands; a moderate-first
  /// tombstone makes the later `message_delete` a no-op. The dedup key
  /// includes the actor, so the actor-upgrade ordering is never skipped.
  @action
  void applyModerationDelete(String messageId, String actorName) {
    if (!this._moderationKeyIsNew(
      '${this.effectiveBroadcasterIdSafe}:mod-delete:$messageId:$actorName',
    )) {
      return;
    }
    final visible = this.messages.any(
      (message) => message.messageId == messageId,
    );
    if (!visible) {
      /// Already in the session history: found by its id (this event
      /// doesn't name the author), the actor added
      final changed =
          this._chatHistory?.markMessageDeleted(
            room: (
              platform: ChatHistoryPlatform.twitch,
              channel: this.effectiveBroadcasterIdSafe,
            ),
            matches: (message) =>
                message is ChatMessageEvent && message.messageId == messageId,
            tombstone: ChatHistoryTombstone(
              isDeleted: true,
              marker: chatTombstoneMarker(const ChatTombstoneInfo.deleted()),
              actor: actorName,
            ),
          ) ??
          false;
      if (changed) this.lifecycleVersion++;
      return;
    }
    final tombstoned = this._stampTombstone(
      messageId,
      const ChatTombstoneInfo.deleted(),
    );
    final actorNew = this._deletedMessageActors[messageId] != actorName;
    if (actorNew) this._deletedMessageActors[messageId] = actorName;
    if (tombstoned || actorNew) this.lifecycleVersion++;
  }

  /// `channel.moderate` timeout — remember the duration and stamp any
  /// already-purged rows; also purge if `clear_user_messages` hasn't
  /// arrived yet.
  @action
  void applyModerationTimeout(String targetUserId, Duration duration) {
    if (!this._moderationKeyIsNew(
      '${this.effectiveBroadcasterIdSafe}:mod-timeout:$targetUserId',
    )) {
      return;
    }
    final info = ChatTombstoneInfo.timedOut(duration);
    this._pendingUserPurgeReasons[targetUserId] = info;
    this._purgeUserMessages(targetUserId, info);
  }

  /// `channel.moderate` ban — same correlation story as timeout.
  @action
  void applyModerationBan(String targetUserId) {
    if (!this._moderationKeyIsNew(
      '${this.effectiveBroadcasterIdSafe}:mod-ban:$targetUserId',
    )) {
      return;
    }
    const info = ChatTombstoneInfo.banned();
    this._pendingUserPurgeReasons[targetUserId] = info;
    this._purgeUserMessages(targetUserId, info);
  }

  @action
  void applyClearUserMessages(String targetUserId, {String? broadcasterId}) {
    if (!this._isCurrentRoom(broadcasterId)) return;
    if (!this._moderationKeyIsNew(
      '${this.effectiveBroadcasterIdSafe}:purge:$targetUserId',
    )) {
      return;
    }
    final info =
        this._pendingUserPurgeReasons.remove(targetUserId) ??
        const ChatTombstoneInfo.deleted();
    this._purgeUserMessages(targetUserId, info);
  }

  /// Tombstones every visible message of [targetUserId] (or upgrades the
  /// marker on already-tombstoned ones). Shared by EventSub purge and
  /// local timeout/ban.
  bool _purgeUserMessages(String targetUserId, ChatTombstoneInfo info) {
    var changed = false;
    for (final message in this.messages) {
      if (message.chatterUserId == targetUserId &&
          this._stampTombstone(message.messageId, info)) {
        changed = true;
      }
    }

    /// Their older rows in the session history too - Twitch purges them
    /// all, search and the user card shouldn't show them as standing
    final historyChanged =
        this._chatHistory?.markDeleted(
          platform: ChatHistoryPlatform.twitch,
          channelKey: this.effectiveBroadcasterIdSafe,
          authorKey: targetUserId,
          tombstone: ChatHistoryTombstone(
            isDeleted: true,
            marker: chatTombstoneMarker(info),
          ),
        ) ??
        0;
    if (changed || historyChanged > 0) this.lifecycleVersion++;
    return changed;
  }

  /// Adds/updates the tombstone for [messageId]. Returns true when the
  /// id was newly tombstoned or the kind/duration changed.
  bool _stampTombstone(String messageId, ChatTombstoneInfo info) {
    final added = this._deletedMessageIds.add(messageId);
    final previous = this._tombstoneInfos[messageId];
    final infoChanged =
        previous?.kind != info.kind ||
        previous?.timeoutDuration != info.timeoutDuration;
    this._tombstoneInfos[messageId] = info;
    return added || infoChanged;
  }

  /// `/clear` on an empty chat is a full no-op — nothing was deleted, so
  /// nothing is marked (and the window's empty-states stay correct).
  /// Duplicate deliveries of the SAME /clear (same arrival seq) are
  /// deduped so the banner never doubles.
  @action
  void applyChatClear({String? broadcasterId}) {
    if (!this._isCurrentRoom(broadcasterId)) return;
    if (this.messages.isEmpty) return;
    if (!this._moderationKeyIsNew(
      '${this.effectiveBroadcasterIdSafe}:clear:${this._arrivalSeq}',
    )) {
      return;
    }
    for (final message in this.messages) {
      this._stampTombstone(
        message.messageId,
        const ChatTombstoneInfo.deleted(),
      );
    }

    /// The session history intentionally survives: the buffer's /clear UX
    /// is content-visible tombstones, and rows evicted after the clear
    /// carry that tombstone into their snapshot — erasing would diverge.
    /// Its older rows are cleared too, so they don't stay searchable.
    this._chatHistory?.markRoomDeleted(
      room: (
        platform: ChatHistoryPlatform.twitch,
        channel: this.effectiveBroadcasterIdSafe,
      ),
      tombstone: ChatHistoryTombstone(
        isDeleted: true,
        marker: chatTombstoneMarker(const ChatTombstoneInfo.deleted()),
      ),
    );
    this.systemNotices.add(
      ChatSystemNotice(
        afterSeq: this._arrivalSeq,
        kind: ChatSystemNoticeKind.chatCleared,
      ),
    );
    this.lifecycleVersion++;
  }

  /// Lifecycle wipe shared by logout and external session resets.
  void _clearLifecycle() {
    this._deletedMessageActors.clear();
    this._deletedMessageIds.clear();
    this._tombstoneInfos.clear();
    this._pendingUserPurgeReasons.clear();
    this.systemNotices.clear();
    this.chatNotifications.clear();
    this._chatterColors.clear();
    this.autoModQueue.clear();
    this._arrivalSeq = 0;
    this.resumeGapBoundaries.clear();
  }

  /// Multi-chat wipe on logout/reset: per-channel buffers, the moderated
  /// set and the moderation dedup keys die with the session; the selection
  /// resets to the user's own channel (the persisted channels list stays
  /// in the settings box for the next login).
  void _resetMultiChatState() {
    this._channelBuffers.clear();
    this._chatHistory?.clearPlatform(ChatHistoryPlatform.twitch);
    this._backfilledBroadcasters.clear();
    this.moderatedChannelIds.clear();
    this._moderatedChannelsFetched = false;
    this._appliedModerationKeys.clear();
    this._appliedModerationOrder.clear();
    this.selectedChannelId = null;
    this.roomChatSettings = null;
    this.roomShieldModeActive = null;
    this._pinGeneration++;
    this.pinnedMessage = null;
    this.bannedUsers.clear();
    this.unbanRequests.clear();
    this.autoModQueue.clear();
    this.banInboxLoading = false;
    this.banInboxError = null;
    this._stopLivePoll();
    this._persistSelectedChannel();
  }

  void _onEventSubState(TwitchEventSubState state) {
    /// Back from a drop (keepalive watchdog / backoff): EventSub never
    /// replays what the dead session missed. Twitch's own session
    /// migration passes here too - nothing missed, the fetch dedupes.
    final cameBack =
        state == TwitchEventSubState.connected &&
        this.chatConnection == TwitchChatConnectionState.reconnecting;
    runInAction(() {
      switch (state) {
        case TwitchEventSubState.connected:
          if (this.chatConnection != TwitchChatConnectionState.live) {
            this.chatConnectedAt = DateTime.now();
          }
          this.chatConnection = TwitchChatConnectionState.live;
          this._startLivePoll();
          if (!this._moderatedChannelsFetched &&
              !this._moderatedChannelsFetching) {
            this._fetchModeratedChannels();
          }
          break;
        case TwitchEventSubState.connecting:
          this.chatConnection = TwitchChatConnectionState.connecting;
          break;
        case TwitchEventSubState.reconnecting:
          this.chatConnection = TwitchChatConnectionState.reconnecting;
          break;
        case TwitchEventSubState.disconnected:
          this.chatConnection = TwitchChatConnectionState.disconnected;
          this.chatConnectedAt = null;
          this._stopLivePoll();
          break;
      }
    });
    if (cameBack) unawaited(this._catchUpMissed());
  }

  void _onEventSubRevoked(String reason) {
    GeneralHelper.logFailure('Twitch chat subscription ended', reason);
    if (reason.contains('authorization_revoked') ||
        reason.contains('user_removed') ||
        reason.startsWith('subscription_failed:401')) {
      this._handleInvalidAuth(
        'Twitch access was revoked - please log in again',
      );
    } else {
      runInAction(() {
        this.chatConnection = TwitchChatConnectionState.failed;
        this.chatError = 'Twitch chat subscription failed ($reason)';
        this.chatConnectedAt = null;
      });
    }
  }

  Future<void> _handleInvalidAuth(String message) async {
    await this._disconnectChat();
    await this._authBox.delete(TwitchAuth.kBoxKey);
    runInAction(() {
      /// Same chat wipe as [logout] — the next login (maybe another
      /// account) must not open on this session's messages.
      this.messages.clear();
      this._clearLifecycle();
      this.user = null;
      this.authState = TwitchAuthState.loggedOut;
      this.authError = message;
      this._resetMultiChatState();
    });
  }

  void _resetToLoggedOut() {
    runInAction(() {
      this.messages.clear();
      this._clearLifecycle();
      this.user = null;
      this.authState = TwitchAuthState.loggedOut;
      this._resetMultiChatState();
    });
    this._disconnectChat();
  }

  Future<void> _disconnectChat() async {
    final eventSub = this._eventSub;
    this._eventSub = null;
    await eventSub?.dispose();
    final irc = this._ircSidecar;
    this._ircSidecar = null;
    await irc?.dispose();
    this._pendingFirstMessageIds.clear();
    this._stopLivePoll();
    runInAction(() {
      this.chatConnection = TwitchChatConnectionState.disconnected;
      this.chatConnectedAt = null;
    });
  }

  Future<void> dispose() async {
    this._loginFlow++;
    await this._authBoxSub?.cancel();
    this._stopLivePoll();
    await this._disconnectChat();
    await this._liveMessages.close();
    await this._activityEvents.close();
    await this._outgoingRaids.close();
    await this._pollEvents.close();
    await this._predictionEvents.close();
  }
}

/// A token refresh whose session ended (logout, wipe, new login) while it
/// was out. Not a [TwitchAuthException], so no caller logs the current
/// session out over it.
class _StaleTwitchSession implements Exception {
  const _StaleTwitchSession();

  @override
  String toString() => 'Twitch session ended during a token refresh';
}
