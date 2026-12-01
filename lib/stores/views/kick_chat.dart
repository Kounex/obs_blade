import 'dart:async';
import 'dart:collection';

import 'package:hive_ce/hive.dart';
import 'package:mobx/mobx.dart';
import 'package:obs_blade/stores/shared/chat_buffer_cap.dart';
import 'package:get_it/get_it.dart';
import 'package:obs_blade/models/kick_auth.dart';
import 'package:obs_blade/stores/pro_store.dart';
import 'package:obs_blade/stores/views/chat_history.dart';
import 'package:obs_blade/stores/views/kick_emotes.dart';
import 'package:obs_blade/stores/views/third_party_emotes.dart';
import 'package:obs_blade/types/classes/activity/activity_event.dart';
import 'package:obs_blade/types/classes/chat/chat_ban_entry.dart';
import 'package:obs_blade/types/classes/kick/kick_channel.dart';
import 'package:obs_blade/types/classes/kick/kick_channel_suggestion.dart';
import 'package:obs_blade/types/classes/kick/kick_chat_message.dart';
import 'package:obs_blade/types/classes/kick/kick_pusher_event.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/utils/activity/activity_mappers.dart';
import 'package:obs_blade/utils/general_helper.dart';
import 'package:obs_blade/utils/kick/kick_api_service.dart';
import 'package:obs_blade/types/classes/kick/kick_token.dart';
import 'package:obs_blade/utils/kick/kick_auth_service.dart';
import 'package:obs_blade/utils/kick/kick_channel_service.dart';
import 'package:obs_blade/utils/kick/kick_pusher_service.dart';
import 'package:obs_blade/utils/kick/kick_realtime_config_service.dart';
import 'package:obs_blade/utils/kick_channel_slug.dart';

part 'kick_chat.g.dart';

enum KickChatConnectionState {
  /// No selected channel (or not started yet).
  idle,
  connecting,
  connected,

  /// Socket dropped, reconnect with backoff in flight (messages stay).
  reconnecting,

  /// The channel does not resolve (bad slug / deleted channel) — not an
  /// error.
  offline,
  error,
}

/// Sign-in lifecycle for the optional Kick account (writes/moderation).
/// Reads are anonymous, so there is no `unconfigured` gating state — a
/// missing OAuth client id only blocks the login start (surfaced as
/// [KickChatStore.authError]).
enum KickAuthState {
  signedOut,

  /// Browser opened with the authorize URL — waiting for the pasted
  /// redirect URL (manual-paste PKCE; Kick has no device flow).
  awaitingRedirect,
  signingIn,
  signedIn,
  error,
}

/// Where an on-demand stream tools sign-in ([KickChatStore.beginLogin]
/// with `streamTools`) stands. It runs next to a stored session, which
/// stays signed in throughout - [KickChatStore.authState] isn't touched.
enum KickStreamToolsUpgrade {
  idle,

  /// Browser opened - waiting for the exchange host / the pasted URL
  awaitingRedirect,
  signingIn,

  /// Stored: the grant may still lack the scopes (Kick dropped them -
  /// `streamInfoScopesNotGranted`)
  done,

  /// Failed or refused - the old session is untouched;
  /// [KickChatStore.streamToolsUpgradeError] says why
  failed,
}

/// Send refusal before the channel resolved — cleared once it does.
const String _kSendNotResolvedText =
    'Chat is still connecting - try again in a moment';

class KickChatStore = _KickChatStore with _$KickChatStore;

/// In-memory per-channel chat snapshot — swapped in/out of the live
/// [messages] list on selectChannel so switching back restores recent
/// history and skips the backfill. Dies with the app session; never
/// persisted (chat content never touches Hive).
class _ChannelBuffer {
  List<KickChatMessage> messages;
  KickChannelInfo? channelInfo;
  KickChatMessage? pinnedMessage;
  List<ChatBanEntry> bans = <ChatBanEntry>[];

  _ChannelBuffer({List<KickChatMessage>? messages, this.channelInfo})
    : messages = messages ?? <KickChatMessage>[];
}

/// Live preview cadence: the channel on screen vs the rest of the list
/// (one anonymous `/channels/{slug}` request per channel per round; Kick
/// publishes no limit and throttles aggressive clients).
const Duration kKickSelectedLiveInterval = Duration(seconds: 15);
const Duration kKickListLiveInterval = Duration(minutes: 1);

/// Factory seam for the realtime transport — tests substitute a fake
/// pusher; production uses [KickPusherService.new].
typedef KickPusherFactory =
    KickPusherService Function({
      required void Function(KickPusherEvent event) onEvent,
      required void Function(KickPusherConnectionState state) onStateChanged,
    });

/// Owns the native Kick chat: anonymous reads (channel resolution +
/// history backfill over REST, live events over Kick's public Pusher
/// socket) with per-channel buffers, plus the optional signed-in account
/// (manual-paste PKCE OAuth) that unlocks sends/replies and moderation
/// via Kick's official API.
abstract class _KickChatStore with Store {
  static const int kMaxMessages = 500;

  /// The selected channel's cap - raised while a reader is scrolled up
  /// in it ([holdScrollback]); background channel buffers keep 500
  final ChatBufferCap messageCap = ChatBufferCap(base: kMaxMessages);
  static const Duration kRefreshWindow = Duration(minutes: 5);

  /// Rolling cap for the sent-message id bookkeeping (echo marker).
  static const int kMaxSentIds = 50;

  /// The resume catch-up's oldest row must postdate the pre-resume tail
  /// by more than this to count as an uncovered gap (adjacency tolerance
  /// for quiet chats; same value as the Twitch engine's).
  static const Duration kResumeGapEpsilon = Duration(seconds: 2);

  final KickChannelService _channelService;
  final KickPusherFactory _pusherFactory;
  final KickAuthService _authService;

  /// Assigned in the ctor body — the default instance rides this store's
  /// token lifecycle (refresh + persist), which needs `this`.
  late final KickApiService _apiService;

  /// The live socket session for the selected channel; swapped on
  /// selectChannel, torn down on dispose.
  KickPusherService? _pusher;

  /// Identifies the active connection flow — selectChannel/dispose bump
  /// this so a stale flow's continuations (mid-resolve, mid-backfill or
  /// socket callbacks of the previous channel) bail out.
  int _connectFlow = 0;

  /// Whether [_ensureChannelsLoaded] already ran for this instance —
  /// the settings load is idempotent per store instance.
  bool _channelsLoaded = false;

  /// External wipe watcher (data management clears the auth box).
  StreamSubscription<BoxEvent>? _authBoxSub;

  /// Pending PKCE login between "Open Kick login" and the pasted redirect
  /// URL. In-memory only — a dismissed login simply drops it.
  KickPkceSession? _pendingLogin;

  /// The scopes the pending login asked for - recorded with the session
  /// it stores ([KickAuth.requestedScopes])
  List<String> _pendingScopes = kKickChatScopes;

  /// The pending login is an on-demand stream tools sign-in next to a
  /// stored session (see [KickStreamToolsUpgrade])
  bool _pendingUpgrade = false;

  /// State of the on-demand stream tools sign-in - plain MobX observables
  /// (no codegen), read by the setup sheet and the stream info panel.
  final Observable<KickStreamToolsUpgrade> streamToolsUpgrade =
      Observable<KickStreamToolsUpgrade>(KickStreamToolsUpgrade.idle);
  final Observable<String?> streamToolsUpgradeError = Observable<String?>(null);

  /// Ids of messages we sent (the `POST /chat` response). There is no
  /// optimistic append — the Pusher echo is the only render path — so the
  /// set only marks own echoes; the id-dedup in [_applyEvent] is the
  /// actual backstop. Insertion-ordered, rolled at [kMaxSentIds].
  final Set<String> _sentMessageIds = <String>{};

  /// Pro entitlement read (test seam) - native chat "just doesn't work"
  /// without Pro: [connectChat] refuses, so neither a persisted engine
  /// selection nor the cold-start auto-select can connect behind the
  /// locked pane.
  final bool Function() _isProResolver;

  /// Third-party (7TV) emote catalog fetch — shared singleton with the
  /// Twitch engine (7TV's global set is platform-agnostic; only the
  /// per-channel scope differs, see [ThirdPartyEmoteStore.fetch]'s
  /// `isKick` param).
  final ThirdPartyEmoteStore Function() _emoteStoreResolver;

  /// First-party (channel + Global + Emojis) emote catalog fetch for the
  /// compose-time picker — Kick-only store, no scope gate (anonymous
  /// read; see [KickEmoteService.fetchChannelEmotes]).
  final KickEmoteStore Function() _kickEmoteStoreResolver;

  _KickChatStore({
    KickChannelService? channelService,
    KickPusherFactory? pusherFactory,
    KickAuthService? authService,
    KickApiService? apiService,
    bool Function()? isProResolver,
    ThirdPartyEmoteStore Function()? emoteStoreResolver,
    KickEmoteStore Function()? kickEmoteStoreResolver,
    ChatHistoryStore? Function()? chatHistoryResolver,
  }) : _channelService = channelService ?? KickChannelService(),
       _pusherFactory =
           pusherFactory ??
           (({required onEvent, required onStateChanged}) => KickPusherService(
             onEvent: onEvent,
             onStateChanged: onStateChanged,
             appResolver: KickRealtimeConfigService().pusherApp,
           )),
       _authService = authService ?? KickAuthService(),
       _isProResolver =
           isProResolver ?? (() => GetIt.instance<ProStore>().isPro),
       _emoteStoreResolver =
           emoteStoreResolver ?? (() => GetIt.instance<ThirdPartyEmoteStore>()),
       _kickEmoteStoreResolver =
           kickEmoteStoreResolver ?? (() => GetIt.instance<KickEmoteStore>()),
       _chatHistoryResolver =
           chatHistoryResolver ??
           (() => GetIt.instance.isRegistered<ChatHistoryStore>()
               ? GetIt.instance<ChatHistoryStore>()
               : null) {
    /// The default API service rides this store's token lifecycle
    /// (refresh + persist); tests inject a fake instead.
    this._apiService =
        apiService ??
        KickApiService(
          tokenProvider: ({required forceRefresh}) =>
              this._validAccessToken(forceRefresh: forceRefresh),
        );
  }

  /// Session chat history beyond the buffer cap (user-card history) —
  /// resolved lazily; null when unregistered (isolated store tests).
  final ChatHistoryStore? Function() _chatHistoryResolver;

  ChatHistoryStore? get _chatHistory => this._chatHistoryResolver();

  Box<KickAuth> get _authBox => Hive.box<KickAuth>(HiveKeys.KickAuth.name);

  @observable
  KickChatConnectionState chatConnection = KickChatConnectionState.idle;

  @observable
  String? chatError;

  /// When the current session went live — feeds the connection sheet's
  /// uptime line.
  @observable
  DateTime? chatConnectedAt;

  /// The selected channel's resolution (chatroom modes, live status,
  /// viewer count) — drives the header LIVE chip.
  @observable
  KickChannelInfo? channelInfo;

  /// Native Kick channels — the [SettingsKeys.KickUsernames] slugs (the
  /// WebView list doubles as the native channel list; slug == identity).
  final ObservableList<String> channels = ObservableList<String>();

  /// Best-effort live/viewer preview for every added channel (dropdown
  /// LIVE chips), refreshed on a timer. Kick has no Helix-style batch
  /// endpoint — unlike Twitch's single multi-id poll, this resolves each
  /// slug individually, so a failure for one channel never clears
  /// another's entry. Absent from the map just means the preview hasn't
  /// resolved yet, not that the channel is offline.
  final ObservableMap<String, KickChannelInfo> channelLivePreview =
      ObservableMap<String, KickChannelInfo>();

  Timer? _livePreviewTimer;

  /// Slug of the signed-in account's own channel (the native "You" entry,
  /// always first in [nativeChannels]) — null while signed out or when the
  /// slug could not be verified. Native-only: never written into
  /// [SettingsKeys.KickUsernames], so the WebView list stays the user's.
  @observable
  String? ownChannelSlug;

  /// The native channel list: [ownChannelSlug] first, then the added
  /// [channels] (an added copy of the own slug is folded into the own
  /// entry).
  @computed
  List<String> get nativeChannels {
    final own = this.ownChannelSlug;
    return [
      ?own,
      for (final slug in this.channels)
        if (slug != own) slug,
    ];
  }

  /// Whether [slug] is the signed-in account's own channel.
  bool isOwnChannel(String? slug) =>
      slug != null && slug == this.ownChannelSlug;

  /// Whether the visible chat is the signed-in account's own channel.
  bool get isViewingOwnChannel => this.isOwnChannel(this.selectedChannelSlug);

  /// Currently viewed channel slug, persisted as
  /// [SettingsKeys.SelectedKickUsername] (shared with the WebView path) —
  /// or, for an own channel the WebView list doesn't carry, as
  /// [SettingsKeys.SelectedKickNativeOwnChannel]. Null = no selection.
  @observable
  String? selectedChannelSlug;

  /// Per-channel chat snapshots keyed by slug (in-memory only).
  final Map<String, _ChannelBuffer> _channelBuffers =
      <String, _ChannelBuffer>{};

  final ObservableList<KickChatMessage> messages =
      ObservableList<KickChatMessage>();

  /// Ids of the OLDEST rows of each resume catch-up block whose fetch
  /// couldn't reach back to the last pre-resume row — the timeline draws
  /// the "some messages while away are missing" divider above them
  /// ([ChatResumeGapDivider]). Observable so the views and the combined
  /// timeline's computed follow it; entries die with their row's cap
  /// eviction and with a `/clear`.
  final ObservableSet<String> resumeGapBoundaries = ObservableSet<String>();

  /// Sign-in lifecycle of the optional Kick account (writes/mod).
  @observable
  KickAuthState authState = KickAuthState.signedOut;

  /// Transient auth failure for the setup sheet's inline error line.
  @observable
  String? authError;

  /// A send is in flight — drives the dock's disabled/spinner state and
  /// guards against concurrent sends.
  @observable
  bool sendingChat = false;

  /// Transient send failure for the dock's error line; cleared on the
  /// next attempt.
  @observable
  String? sendChatError;

  /// Transient moderation failure (delete / timeout / ban / unban) the UI
  /// surfaces via snackbar; cleared on the next mod action. Mirrors
  /// YouTubeChatStore.moderationError.
  @observable
  String? modActionError;

  /// The last mod action came back 403 — Kick's answer when the account
  /// isn't a moderator here. The UI explains it instead of a raw error.
  @observable
  bool modActionForbidden = false;

  /// Bans / timeouts seen in the selected channel this session (issued
  /// here or echoed from other mods), newest first — Kick has no ban-list
  /// API. Swapped with the channel buffer; unbans drop the entry.
  final ObservableList<ChatBanEntry> recentBans =
      ObservableList<ChatBanEntry>();

  /// The channel's current pin (history `pinned_message`, then live
  /// create/delete events). One pin per channel; swapped with the buffer
  /// on [selectChannel].
  @observable
  KickChatMessage? pinnedMessage;

  /// Reply target for the next sent message (long-press → Reply) — the
  /// full message, so the dock strip can show author + excerpt while the
  /// send forwards its id. Cleared on a successful send and on
  /// [selectChannel]; kept on failure so the user can retry.
  @observable
  KickChatMessage? replyTarget;

  /// Whether a Kick OAuth client id resolves non-empty (BYO setting wins
  /// over the app-owned constant). Gates the login start — reads are
  /// anonymous and unaffected.
  bool get isConfigured => this._authService.resolveClientId().isNotEmpty;

  @computed
  bool get isSignedInState => this.authState == KickAuthState.signedIn;

  /// Whether the persisted token is usable for writes: present, carrying
  /// the full scope bundle, and either unexpired or backed by a refresh
  /// token (every write refreshes a due token first). Deliberately a
  /// plain getter (not reactive): the record changes only at
  /// sign-in/sign-out, which flips [authState] and rebuilds observers.
  bool get isSignedIn {
    final auth = this._authBox.get(KickAuth.kBoxKey);
    return auth != null &&
        (auth.refreshToken.isNotEmpty || !auth.isExpired) &&
        kKickChatScopes.every(auth.scopes.contains);
  }

  /// Writes (send / delete / ban) require a signed-in, scoped token.
  bool get canWrite => this.isSignedIn;

  /// Stream info sheet (title / category of the own channel): the token
  /// carries [kKickStreamToolsScopes]. Never part of [isSignedIn] - a
  /// token from before the bundle keeps chatting. Same deliberately
  /// plain (non-reactive) pattern as [isSignedIn].
  bool get canEditStreamInfo {
    final scopes = this._authBox.get(KickAuth.kBoxKey)?.scopes;
    return scopes != null && kKickStreamToolsScopes.every(scopes.contains);
  }

  /// The session's sign-in asked for [kKickStreamToolsScopes] and Kick
  /// left at least one out of the grant (an app registration without
  /// them) - signing in again asks the same app, so the sheet explains
  /// instead of looping on "Sign in again".
  bool get streamInfoScopesNotGranted {
    final auth = this._authBox.get(KickAuth.kBoxKey);
    final requested = auth?.requestedScopes;
    if (auth == null || requested == null) return false;
    return kKickStreamToolsScopes.every(requested.contains) &&
        !kKickStreamToolsScopes.every(auth.scopes.contains);
  }

  /// Every room this store holds rows for, keyed by slug: the selected
  /// channel's live [messages] and the snapshots of the channels switched
  /// away from. Read-only, for surfaces across rooms (the mentions view);
  /// plain read, not observable.
  Map<String, List<KickChatMessage>> bufferedRooms() {
    final current = this.selectedChannelSlug;
    return {
      for (final MapEntry(:key, :value) in this._channelBuffers.entries)
        if (key != current) key: List.unmodifiable(value.messages),
      ?current: UnmodifiableListView(this.messages),
    };
  }

  /// Lowercase username -> Kick user id for @mentions (null = Kick has no
  /// such channel), from the buffer and verified lookups
  final Map<String, int?> _mentionIds = <String, int?>{};
  final Map<String, Future<String?>> _mentionLookups =
      <String, Future<String?>>{};

  /// The user id behind @[name] when someone with that username (or
  /// slug) has a row in the open chat, or it was looked up - colour and
  /// tap of a mention. Kick sends mentions as plain text.
  String? mentionUserIdFor(String name) {
    final key = name.toLowerCase();
    if (this._mentionIds.containsKey(key)) {
      return this._mentionIds[key]?.toString();
    }
    for (final message in this.messages.reversed) {
      final sender = message.sender;
      final id = sender?.id;
      if (id == null) continue;
      if (sender?.username?.toLowerCase() == key ||
          sender?.slug?.toLowerCase() == key) {
        this._mentionIds[key] = id;
        return id.toString();
      }
    }
    return null;
  }

  /// [mentionUserIdFor], else kick.com's channel lookup by slug (the
  /// username, `_` also tried as `-`), accepted only when the channel's
  /// username is [name] - a slug guess never opens a stranger's card. A
  /// failed request isn't remembered (the next tap asks again); "no such
  /// channel" is.
  Future<String?> resolveMentionUserId(String name) {
    final key = name.toLowerCase();
    final known = this.mentionUserIdFor(name);
    if (known != null || this._mentionIds.containsKey(key)) {
      return Future.value(known);
    }
    return this._mentionLookups[key] ??= this._lookUpMention(key).whenComplete(
      () {
        /// A block, not `=>`: remove() returns this very future, and
        /// whenComplete would wait on it forever
        this._mentionLookups.remove(key);
      },
    );
  }

  Future<String?> _lookUpMention(String key) async {
    final base = extractKickChannelSlug(key);
    if (base == null) return null;
    try {
      for (final slug in {base, base.replaceAll('_', '-')}) {
        final info = await this._channelService.resolveChannel(slug);
        final id = info?.userId;
        if (id != null && info?.username?.toLowerCase() == key) {
          this._mentionIds[key] = id;
          return id.toString();
        }
      }
    } catch (e) {
      GeneralHelper.logFailure('Kick mention: channel lookup failed', e);
      return null;
    }
    this._mentionIds[key] = null;
    return null;
  }

  /// A chatter's `#RRGGBB` name colour from their newest row in the open
  /// chat (mention colour), null when they have none there.
  String? chatterColorFor(String userId) {
    for (final message in this.messages.reversed) {
      if (message.sender?.id?.toString() == userId) {
        return message.sender?.identity?.color;
      }
    }
    return null;
  }

  /// [slug]'s resolved channel: [channelInfo] for the selected channel,
  /// the buffer's for one switched away from (null until it resolved).
  KickChannelInfo? channelInfoFor(String slug) =>
      slug == this.selectedChannelSlug
      ? this.channelInfo
      : this._channelBuffers[slug]?.channelInfo;

  /// Kick user id of the signed-in account (echo-dedup marker).
  int? get selfUserId => this._authBox.get(KickAuth.kBoxKey)?.userId;

  /// Username of the signed-in account (display only).
  String? get selfUsername => this._authBox.get(KickAuth.kBoxKey)?.username;

  /// Profile picture URL of the signed-in account (display only).
  String? get selfProfilePicture =>
      this._authBox.get(KickAuth.kBoxKey)?.profilePicture;

  /// Registers the box watcher (idempotent) so external wipes — e.g.
  /// data management clearing the Kick box — reset the auth state even
  /// when [init] never ran for this instance.
  void _ensureAuthBoxWatcher() {
    this._authBoxSub ??= this._authBox.watch(key: KickAuth.kBoxKey).listen((
      event,
    ) {
      if (event.deleted && this.authState != KickAuthState.signedOut) {
        this._resetToSignedOut();
      }
    });
  }

  void _resetToSignedOut() {
    runInAction(() {
      this._pendingLogin = null;
      this.replyTarget = null;
      this.sendChatError = null;
      this.modActionError = null;
      this.authError = null;
      this.authState = KickAuthState.signedOut;
    });
    this._syncOwnChannel();
  }

  /// Cold start: restore channels + selection + a stored session, then
  /// connect (the entitlement gate sits in [connectChat]). Kick has no
  /// cheap token-validation endpoint — a stored record is trusted until a
  /// call 401s it.
  @action
  Future<void> init() async {
    this._ensureAuthBoxWatcher();
    this._ensureChannelsLoaded();
    await this._restoreAuth();
    this._syncOwnChannel();

    /// The own-channel flag wins over the shared WebView selection: it is
    /// only set while the native engine shows the own chat (and cleared
    /// on any other native pick), which leaves the shared key stale.
    if (this.ownChannelSlug != null && this._readOwnChannelSelected()) {
      this.selectedChannelSlug = this.ownChannelSlug;
    }
    if (this.selectedChannelSlug == null && this.nativeChannels.isNotEmpty) {
      unawaited(this.selectChannel(this.nativeChannels.first));
    } else if (this.selectedChannelSlug != null) {
      this.connectChat();
    }
    this._startLivePreviewPoll();
  }

  /// Refreshes [channelLivePreview] for every added channel, then starts a
  /// minute-interval timer that repeats it — reads are anonymous, so this
  /// runs regardless of sign-in state, unlike Twitch's auth-gated poll.
  ///
  /// The channel on screen (the selected one — in a combined chat too, the
  /// combo points the store at it) refreshes faster on its own timer
  /// ([kKickSelectedLiveInterval]): one anonymous request per round, so
  /// the header / combined viewer counts stay current without hammering
  /// Kick for the whole list.
  void _startLivePreviewPoll() {
    this._livePreviewTimer?.cancel();
    this._livePreviewTimer = Timer.periodic(kKickListLiveInterval, (_) {
      unawaited(this.refreshChannelLivePreviews());
    });
    this._selectedLiveTimer?.cancel();
    this._selectedLiveTimer = Timer.periodic(kKickSelectedLiveInterval, (_) {
      unawaited(this.refreshSelectedLivePreview());
    });
    unawaited(this.refreshChannelLivePreviews());
  }

  void _stopLivePreviewPoll() {
    this._livePreviewTimer?.cancel();
    this._livePreviewTimer = null;
    this._selectedLiveTimer?.cancel();
    this._selectedLiveTimer = null;
  }

  Timer? _selectedLiveTimer;

  /// One preview round for the selected channel only.
  Future<void> refreshSelectedLivePreview() async {
    final slug = this.selectedChannelSlug;
    if (slug == null || !this._isProResolver()) return;
    try {
      final info = await this._channelService.resolveChannel(slug);
      if (info == null) return;
      runInAction(() {
        this.channelLivePreview[slug] = info;
        this._applyLiveInfo(slug, info);
      });
    } catch (e) {
      GeneralHelper.logFailure('Kick live refresh failed for $slug', e);
    }
  }

  /// Resolves every added channel's slug to get fresh live/viewer data
  /// for the dropdown. Each slug is independent: a 404/error for one
  /// leaves the others' entries (and that slug's own stale entry, if
  /// any) untouched. Entries for channels no longer tracked are dropped.
  /// Gated on the same Pro entitlement as [connectChat] — this preview
  /// only feeds a dropdown inside the native Kick pane, which doesn't
  /// render at all without Pro, so it shouldn't make network calls either.
  @action
  Future<void> refreshChannelLivePreviews() async {
    if (!this._isProResolver()) return;
    final slugs = List<String>.from(this.nativeChannels);
    if (slugs.isEmpty) {
      runInAction(() => this.channelLivePreview.clear());
      return;
    }
    await Future.wait([
      for (final slug in slugs)
        this._channelService
            .resolveChannel(slug)
            .then((info) {
              if (info == null) return;
              runInAction(() {
                this.channelLivePreview[slug] = info;
                this._applyLiveInfo(slug, info);
              });
            })
            .catchError((Object e) {
              GeneralHelper.logFailure(
                'Kick live preview refresh failed for $slug',
                e,
              );
            }),
    ]);
    runInAction(() {
      this.channelLivePreview.removeWhere(
        (slug, _) => !this.nativeChannels.contains(slug),
      );
    });
  }

  /// Stream went on / off air (socket push): flip the LIVE state right
  /// away, then fetch the viewer count — seconds instead of the next poll.
  void _applyStreamStatus(String slug, {required bool online}) {
    final current = this.channelInfo;
    if (slug != this.selectedChannelSlug || current == null) return;
    final updated = current.copyWith(
      livestream: online
          ? KickLivestreamInfo(
              isLive: true,
              viewerCount: current.livestream?.viewerCount,
            )
          : null,
    );
    this.channelInfo = updated;
    this._channelBuffers[slug]?.channelInfo = updated;
    this.channelLivePreview[slug] = updated;
    if (online) unawaited(this.refreshSelectedLivePreview());
  }

  /// Carry a fresh preview's live state + viewer count into the selected
  /// channel's [channelInfo] (header LIVE chip, combined chips) — it is
  /// otherwise resolved once per connect. The chatroom modes stay as the
  /// socket keeps them (`ChatroomUpdatedEvent`).
  void _applyLiveInfo(String slug, KickChannelInfo fresh) {
    final current = this.channelInfo;
    if (slug != this.selectedChannelSlug || current == null) return;
    if (current.livestream == fresh.livestream) return;
    final updated = current.copyWith(livestream: fresh.livestream);
    this.channelInfo = updated;
    this._channelBuffers[slug]?.channelInfo = updated;
  }

  /// Dropdown LIVE chip — true once [channelLivePreview] has resolved
  /// [slug] as live. False (not unknown) while unresolved: the dropdown
  /// simply omits the chip rather than showing a loading state.
  bool isChannelLive(String slug) =>
      this.channelLivePreview[slug]?.isLive ?? false;

  /// Picker live state of [slug]: true / false once its preview resolved,
  /// null before.
  bool? liveStateForChannel(String slug) =>
      this.channelLivePreview[slug]?.isLive;

  /// Viewer count when [isChannelLive]; null when offline/unresolved.
  int? viewerCountForChannel(String slug) =>
      this.channelLivePreview[slug]?.viewerCount;

  /// Pick up a stored session: refresh when due; wipe only on a
  /// definitive auth failure (a 400/401/403 on refresh means the refresh
  /// token is dead) — transient 5xx/offline keeps the record.
  Future<void> _restoreAuth() async {
    final auth = this._authBox.get(KickAuth.kBoxKey);
    if (auth == null) {
      this.authState = KickAuthState.signedOut;
      return;
    }
    try {
      await this._validAccessToken();
    } on _StaleKickSession {
      /// Signed out / in again while the refresh was out: that flow
      /// already set the state.
      return;
    } on KickAuthException catch (e) {
      if (e.statusCode == null ||
          e.statusCode == 400 ||
          e.statusCode == 401 ||
          e.statusCode == 403) {
        await this._handleInvalidAuth(
          'Kick session expired - please sign in again',
        );
        return;
      }

      /// Transient (Kick 5xx): keep the session — the next write refreshes
      /// again, and a dead token still ends it then.
      GeneralHelper.logFailure('Kick token refresh on init failed', e);
    } catch (e) {
      /// Offline: same — and init must go on to start the (anonymous)
      /// chat reads.
      GeneralHelper.logFailure(
        'Kick token refresh on init failed (offline?)',
        e,
      );
    }
    this.authState = KickAuthState.signedIn;
    if (auth.channelSlug == null && auth.userId != null) {
      unawaited(this._backfillOwnChannel(auth));
    }
  }

  /// Sessions persisted before [KickAuth.channelSlug] existed resolve it
  /// once on restore; the entry appears when it lands.
  Future<void> _backfillOwnChannel(KickAuth auth) async {
    final slug = await this._resolveOwnChannelSlug(
      userId: auth.userId!,
      username: auth.username,
    );
    if (slug == null) return;
    final current = this._authBox.get(KickAuth.kBoxKey);
    if (current == null || current.userId != auth.userId) return;
    current.channelSlug = slug;
    await current.save();
    this._syncOwnChannel();
    unawaited(this.refreshChannelLivePreviews());
  }

  /// The account's own channel slug. Kick's public users endpoint has no
  /// slug and `GET /channels` (own channel) would need an extra
  /// `channel:read` scope, so the slug is derived from the username
  /// (`Ice_Poseidon` → `ice-poseidon`) and only accepted when the
  /// resolved channel's `user_id` is the account's. Null when no
  /// candidate verifies (or on any network failure).
  Future<String?> _resolveOwnChannelSlug({
    required int userId,
    required String? username,
  }) async {
    final base = extractKickChannelSlug(username);
    if (base == null) return null;
    final candidates = {base, base.replaceAll('_', '-')};
    for (final candidate in candidates) {
      try {
        final info = await this._channelService.resolveChannel(candidate);
        if (info != null && info.userId == userId) return info.slug;
      } catch (e) {
        GeneralHelper.logFailure('Kick own channel resolve failed', e);
      }
    }
    return null;
  }

  /// Mirror the stored session's own slug into [ownChannelSlug]. When the
  /// own entry disappears (sign-out, wiped session) while it is the
  /// visible chat and the user never added it themselves, the view falls
  /// back to the first added channel (or none) — the dropdown can't show
  /// a vanished value.
  void _syncOwnChannel() {
    final slug = this.authState == KickAuthState.signedIn
        ? this._authBox.get(KickAuth.kBoxKey)?.channelSlug
        : null;
    final previous = this.ownChannelSlug;
    runInAction(() => this.ownChannelSlug = slug);
    final selected = this.selectedChannelSlug;
    if (previous != null &&
        previous != slug &&
        selected == previous &&
        !this.channels.contains(previous)) {
      unawaited(this.selectChannel(this.channels.firstOrNull));
    }
  }

  /// A login step failed: an on-demand stream tools sign-in reports it on
  /// its own state and leaves the stored session signed in; a plain
  /// sign-in sets [authState] / [authError] as before.
  void _loginFailed(String message) {
    if (this._pendingUpgrade) {
      runInAction(() {
        this.streamToolsUpgrade.value = KickStreamToolsUpgrade.failed;
        this.streamToolsUpgradeError.value = message;
      });
      return;
    }
    this.authState = KickAuthState.error;
    this.authError = message;
  }

  /// Step 1 of login: create the PKCE session, register it with the
  /// exchange host when this build uses the app-owned client, and return
  /// the authorize URL. Null (with [authError] set) when no client id is
  /// configured or the host rejects the registration.
  ///
  /// A plain sign-in asks for [kKickChatScopes] only. [streamTools] (the
  /// stream info sheet's "Allow stream tools", signed in) asks for
  /// [kKickSignInScopes] on demand - Kick's docs don't say whether its
  /// authorize page refuses a scope the app registration lacks, so the
  /// everyday sign-in never risks it. That sign-in runs next to the
  /// stored session: it stays signed in (and chatting) until new tokens
  /// with the chat scopes arrive, and a failure only sets
  /// [streamToolsUpgrade] / [streamToolsUpgradeError].
  @action
  Future<Uri?> beginLogin({bool streamTools = false}) async {
    final upgrade = streamTools && this.isSignedInState;
    this._pendingUpgrade = upgrade;
    this._pendingScopes = upgrade ? kKickSignInScopes : kKickChatScopes;
    if (upgrade) {
      runInAction(() {
        this.streamToolsUpgrade.value = KickStreamToolsUpgrade.idle;
        this.streamToolsUpgradeError.value = null;
      });
    }
    if (!this.isConfigured) {
      this._loginFailed('Add your Kick app\'s client id below first');
      return null;
    }
    this._pendingLogin = this._authService.beginSession();
    if (kickUsesExchangeHost()) {
      try {
        await this._authService.registerProxyLogin(this._pendingLogin!);
      } on KickAuthException catch (e) {
        this._pendingLogin = null;
        this._loginFailed(e.message);
        return null;
      }
    }
    if (upgrade) {
      runInAction(
        () => this.streamToolsUpgrade.value =
            KickStreamToolsUpgrade.awaitingRedirect,
      );
    } else {
      this.authError = null;
      this.authState = KickAuthState.awaitingRedirect;
    }
    return this._authService.authorizeUrl(
      this._pendingLogin!,
      scopes: this._pendingScopes,
    );
  }

  /// While the browser is approving: null means still waiting, true means
  /// the exchange host finished and the session is stored, false means
  /// the login failed ([authError] is set).
  @action
  Future<bool?> pollProxyLogin() async {
    final session = this._pendingLogin;
    if (session == null) return false;
    final KickToken token;
    try {
      final polled = await this._authService.pollProxyLogin(session);
      if (polled == null) return null;
      token = polled;
    } on KickAuthException catch (e) {
      this._loginFailed(e.message);
      return false;
    }
    return this._storeToken(token);
  }

  /// Step 2: the pasted redirect URL → state-checked code → token
  /// exchange → identity fetch → persist. Returns whether the sign-in
  /// completed — never throws; failures land in [authError]/[authState].
  /// The pending session survives failures so a botched paste can be
  /// retried.
  @action
  Future<bool> completeLogin(String pastedRedirectUrl) async {
    final session = this._pendingLogin;
    if (session == null) {
      this.authError = 'Start the login first (Open Kick login)';
      return false;
    }
    final String code;
    try {
      code = this._authService.parseRedirectCode(
        pastedRedirectUrl,
        expectedState: session.state,
      );
    } on KickAuthException catch (e) {
      this._loginFailed(e.message);
      return false;
    }

    if (this._pendingUpgrade) {
      runInAction(
        () => this.streamToolsUpgrade.value = KickStreamToolsUpgrade.signingIn,
      );
    } else {
      this.authState = KickAuthState.signingIn;
    }
    try {
      final token = await this._authService.exchangeCode(
        code: code,
        session: session,
      );
      return await this._storeToken(token);
    } on KickAuthException catch (e) {
      this._loginFailed(e.message);
      return false;
    } catch (e) {
      GeneralHelper.logFailure('Kick login failed unexpectedly', e);
      this._loginFailed('Unexpected login error');
      return false;
    }
  }

  /// Persist [token] and the account identity. Shared by the paste path
  /// and the exchange-host poll.
  Future<bool> _storeToken(KickToken token) async {
    final upgrade = this._pendingUpgrade;
    final previous = this._authBox.get(KickAuth.kBoxKey);

    /// A stream tools sign-in that came back without the chat scopes would
    /// end chatting - keep the session that works instead
    if (upgrade && !kKickChatScopes.every(token.scope.contains)) {
      this._pendingLogin = null;
      this._loginFailed(
        'Kick didn\'t grant the permissions chat needs - your sign-in stays '
        'as it was.',
      );
      this._pendingUpgrade = false;
      unawaited(this._authService.revoke(token.accessToken));
      return false;
    }

    /// Identity feeds the account chip and the echo-dedup marker — a
    /// fetch failure must not fail the sign-in.
    KickUserIdentity? identity;
    try {
      identity = await this._authService.fetchOwnUser(token.accessToken);
    } catch (e) {
      GeneralHelper.logFailure('Kick user fetch failed', e);
    }
    var ownSlug = identity == null
        ? null
        : await this._resolveOwnChannelSlug(
            userId: identity.userId,
            username: identity.name,
          );

    /// A stream tools upgrade replaces a session that already knows who
    /// the user is: a failed lookup keeps that identity (else "You" and
    /// the echo-dedup marker vanish until the next full sign-in). A
    /// different account in the browser brings its own identity.
    final keepPrevious =
        upgrade &&
        previous != null &&
        (identity == null || identity.userId == previous.userId);
    if (keepPrevious) {
      identity ??= previous.userId == null
          ? null
          : KickUserIdentity(
              userId: previous.userId!,
              name: previous.username,
              profilePicture: previous.profilePicture,
            );
      ownSlug ??= previous.channelSlug;
    }
    await this._authBox.put(
      KickAuth.kBoxKey,
      KickAuth(
        accessToken: token.accessToken,
        refreshToken: token.refreshToken ?? '',
        expiresAtMs:
            DateTime.now().millisecondsSinceEpoch + token.expiresIn * 1000,
        scopes: token.scope,
        userId: identity?.userId,
        username: identity?.name,
        profilePicture: identity?.profilePicture,
        channelSlug: ownSlug,
        requestedScopes: this._pendingScopes,
      ),
    );
    this._pendingLogin = null;
    this._pendingUpgrade = false;
    this.authError = null;
    this.authState = KickAuthState.signedIn;
    if (upgrade) {
      runInAction(() {
        this.streamToolsUpgrade.value = KickStreamToolsUpgrade.done;
        this.streamToolsUpgradeError.value = null;
      });

      /// The replaced pair stays valid until it expires - revoke it
      if (previous != null && previous.accessToken != token.accessToken) {
        unawaited(this._authService.revoke(previous.accessToken));
      }
    }
    this._syncOwnChannel();

    /// Signing in with nothing selected lands on the own chat — the same
    /// default the Twitch engine has.
    if (this.selectedChannelSlug == null && this.ownChannelSlug != null) {
      unawaited(this.selectChannel(this.ownChannelSlug));
    }
    unawaited(this.refreshChannelLivePreviews());
    return true;
  }

  /// Abandon a pending login (sheet dismissed without pasting).
  @action
  void cancelLogin() {
    this._pendingLogin = null;
    if (this._pendingUpgrade) {
      this._pendingUpgrade = false;
      if (this.streamToolsUpgrade.value != KickStreamToolsUpgrade.failed) {
        this.streamToolsUpgrade.value = KickStreamToolsUpgrade.idle;
      }
    }
    if (this.authState != KickAuthState.signedIn) {
      this.authState = this._authBox.get(KickAuth.kBoxKey) != null
          ? KickAuthState.signedIn
          : KickAuthState.signedOut;
    }
  }

  /// Sign out: wipe the local session, revoke best-effort. Reads are
  /// anonymous, so the chat connection is deliberately untouched.
  @action
  Future<void> logout() async {
    this._pendingLogin = null;
    this._pendingUpgrade = false;
    this.streamToolsUpgrade.value = KickStreamToolsUpgrade.idle;
    this.streamToolsUpgradeError.value = null;
    this.replyTarget = null;
    this.sendingChat = false;
    this.sendChatError = null;
    this.modActionError = null;
    this.authError = null;
    this.authState = KickAuthState.signedOut;
    this._syncOwnChannel();
    final auth = this._authBox.get(KickAuth.kBoxKey);
    await this._authBox.delete(KickAuth.kBoxKey);
    if (auth != null) {
      await this._authService.revoke(auth.accessToken);
    }
  }

  /// (Re)start the connection for the selected channel — called after
  /// init and by the UI retry action. Hard entitlement gate: without Pro
  /// the native engine never comes up, no matter which entry point asks
  /// (persisted engine selection, cold-start auto-select, UI retry).
  @action
  void connectChat() {
    if (!this._isProResolver()) return;
    if (this.selectedChannelSlug == null) {
      this.chatConnection = KickChatConnectionState.idle;
      return;
    }
    this._restartConnection();
  }

  void _restartConnection() {
    final slug = this.selectedChannelSlug;
    if (slug == null) return;
    final flow = ++this._connectFlow;
    this._disconnectPusher();
    this.chatConnection = KickChatConnectionState.connecting;
    this.chatError = null;
    unawaited(this._runConnection(slug, flow));
  }

  /// App back in the foreground (main.dart's lifecycle observer, next to
  /// the YouTube engine's hook): iOS suspends the app with its sockets,
  /// so the Pusher connection died with the background stay. A connection
  /// backing off (or in error) restarts NOW instead of waiting out the
  /// pusher's backoff; either way the background window the socket missed
  /// is re-fetched ([_catchUpMissed]) — Kick's socket never replays
  /// a lost session. A live connection is not disturbed.
  @action
  void reconnectAfterResume() {
    final slug = this.selectedChannelSlug;
    if (slug == null) return;

    /// Explicit state coverage, not accidental no-ops: `connecting`
    /// means the app was backgrounded mid-connect — the in-flight
    /// connect flow owns the channel (its backfill runs when it lands)
    /// and [channelInfo] may still be null, so there is nothing to
    /// restart or fetch here. `idle` with a selection is
    /// no-connection-by-design (the Pro gate keeps the pick without
    /// starting one), not a dead socket — deliberately no catch-up.
    if (this.chatConnection == KickChatConnectionState.connecting ||
        this.chatConnection == KickChatConnectionState.idle) {
      return;
    }
    if (this.chatConnection == KickChatConnectionState.reconnecting ||
        this.chatConnection == KickChatConnectionState.error) {
      this._restartConnection();
    }
    unawaited(this._catchUpMissed(slug));
  }

  /// Re-fetch the selected channel's recent history after a background
  /// stay, or after the socket came back from a drop mid-session (the
  /// pusher's watchdog / backoff - a quiet socket death lost up to 60 s
  /// of rows, dogfood 2026-10-20), and merge only the rows of the missed
  /// window: newer than the pre-resume tail, deduped by id (live rows that beat the fetch win),
  /// inserted timestamp-sorted mid-buffer (live rows may already sit past
  /// them), NOT `isHistorical` (the reader had the chat open — these are
  /// late, not join-history). Silent for text-to-speech: the live stream
  /// is not touched (same contract as the connect-time backfill).
  ///
  /// Kick's history reaches only ~50 rows back, so busy chats nearly
  /// always outrun it: when the window's oldest row postdates its actual
  /// buffer predecessor beyond [kResumeGapEpsilon], the boundary id lands
  /// in [resumeGapBoundaries] so the timeline draws the "some messages
  /// while away are missing" divider. The normal cap trim runs
  /// afterwards, so evicted rows keep feeding the session
  /// ChatHistoryStore.
  ///
  /// The symmetric hole is deliberately unhandled: when the fetch window
  /// sits inside live coverage (a gap in live DELIVERY, not in the
  /// history), nothing is fetched and no gap is marked — too narrow to
  /// chase.
  ///
  /// Best-effort and anonymous: any failure just leaves the live-only
  /// timeline.
  Future<void> _catchUpMissed(String slug) async {
    /// Only a different selection discards the answer: a same-slug
    /// restart ([_restartConnection] bumps the connect flow) keeps the
    /// channel's buffer, so rows fetched for it stay valid to apply.
    bool superseded() => slug != this.selectedChannelSlug;

    final info = this.channelInfo;
    if (info == null) return;

    /// The pre-resume tail: catch-up rows must not be OLDER than it (rows
    /// older than it were either seen or cap-evicted — never resurrected).
    /// Timestamp-equal unknown rows pass; the id dedupe below already
    /// protects the tail row itself.
    final tailAt = this.messages.isEmpty ? null : this.messages.last.createdAt;

    final List<KickChatMessage> history;
    try {
      history = (await this._channelService.backfillMessages(info.id)).messages;
    } catch (e) {
      if (superseded()) return;
      GeneralHelper.logFailure('Kick chat catch-up failed', e);
      return;
    }
    if (superseded() || history.isEmpty) return;

    runInAction(() {
      final known = {for (final m in this.messages) m.id};
      final fresh = [
        for (final m in history)
          if (!known.contains(m.id) &&
              m.createdAt != null &&
              (tailAt == null || !m.createdAt!.isBefore(tailAt)))
            m,
      ];
      if (fresh.isEmpty) return;

      /// Timestamp-sorted mid-buffer insert, oldest first — a live row
      /// that arrived during the fetch keeps its newer slot.
      var oldestInsertIndex = -1;
      for (final row in fresh) {
        final at = row.createdAt!;
        final index =
            this.messages.lastIndexWhere((m) {
              final mine = m.createdAt;
              return mine == null || !mine.isAfter(at);
            }) +
            1;
        this.messages.insert(index, row);
        if (oldestInsertIndex < 0) oldestInsertIndex = index;
      }

      /// The window didn't reach back → the gap divider goes above the
      /// oldest catch-up row. Judged against the row it ACTUALLY follows,
      /// not the pre-fetch tail: live rows that arrived mid-fetch may
      /// bridge the window contiguously even when the history itself is
      /// truncated. "Reached back" is the history's oldest row, not the
      /// first missed one - in a quiet chat that one sits a normal pause
      /// after its predecessor and nothing is missing.
      final predecessorAt = oldestInsertIndex > 0
          ? this.messages[oldestInsertIndex - 1].createdAt
          : null;
      final oldestAt = history
          .map((m) => m.createdAt)
          .whereType<DateTime>()
          .reduce((a, b) => a.isBefore(b) ? a : b);
      if (predecessorAt != null &&
          oldestAt.difference(predecessorAt) > kResumeGapEpsilon) {
        this.resumeGapBoundaries.add(fresh.first.id);
      }
      this._trimMessages();
    });
  }

  void _disconnectPusher() {
    final pusher = this._pusher;
    this._pusher = null;
    if (pusher != null) unawaited(pusher.disconnect());
  }

  /// The read pipeline: resolve the slug (cached in the channel buffer),
  /// backfill recent history (best-effort — only into an empty buffer),
  /// then subscribe to `chatrooms.{chatroomId}.v2` via the pusher socket
  /// (which owns keepalive + reconnect). A bumped [_connectFlow]
  /// (selectChannel / dispose) cancels the flow.
  Future<void> _runConnection(String slug, int flow) async {
    final buffer = this._channelBuffers.putIfAbsent(slug, _ChannelBuffer.new);

    bool superseded() =>
        flow != this._connectFlow || slug != this.selectedChannelSlug;

    var info = buffer.channelInfo;
    if (info == null) {
      try {
        info = await this._channelService.resolveChannel(slug);
      } catch (e) {
        if (superseded()) return;
        GeneralHelper.logFailure('Kick channel resolve failed', e);
        runInAction(() {
          this.chatConnection = KickChatConnectionState.error;
          this.chatError = 'Could not resolve the Kick channel';
        });
        return;
      }
      if (superseded()) return;
      if (info == null) {
        /// Unknown slug — a normal state, not an error.
        runInAction(() {
          this.channelInfo = null;
          this.chatConnection = KickChatConnectionState.offline;
        });
        return;
      }
      buffer.channelInfo = info;
    }
    runInAction(() {
      this.channelInfo = info;
      if (this.sendChatError == _kSendNotResolvedText) {
        this.sendChatError = null;
      }
    });
    this._refetchThirdPartyEmotes(info.userId);
    this._refetchChannelEmotes(slug);

    if (buffer.messages.isEmpty) {
      try {
        final history = await this._channelService.backfillMessages(info.id);
        if (superseded()) return;
        runInAction(() {
          this._applyBackfill(history.messages);
          this.pinnedMessage = history.pinnedMessage;
          buffer.pinnedMessage = history.pinnedMessage;
        });
      } catch (e) {
        if (superseded()) return;

        /// History is a nicety — a failure must not block the live feed.
        GeneralHelper.logFailure('Kick chat backfill failed', e);
      }
    }
    if (superseded()) return;

    final pusher = this._pusherFactory(
      onEvent: (event) {
        if (superseded()) return;
        runInAction(() => this._applyEvent(slug, event));
      },
      onStateChanged: (state) {
        if (superseded()) return;

        /// Back from a drop: Kick never replays what the dead socket
        /// missed (the first connect's backfill covers the join)
        final cameBack =
            state == KickPusherConnectionState.connected &&
            this.chatConnection == KickChatConnectionState.reconnecting;
        runInAction(() {
          switch (state) {
            case KickPusherConnectionState.connected:
              this.chatConnection = KickChatConnectionState.connected;
              this.chatConnectedAt = DateTime.now();
            case KickPusherConnectionState.connecting:
              this.chatConnection = KickChatConnectionState.connecting;
            case KickPusherConnectionState.reconnecting:
              this.chatConnection = KickChatConnectionState.reconnecting;
            case KickPusherConnectionState.disconnected:
              this.chatConnection = KickChatConnectionState.idle;
          }
        });
        if (cameBack) unawaited(this._catchUpMissed(slug));
      },
    );
    this._pusher = pusher;
    await pusher.connect(chatroomId: info.chatroomId, channelId: info.id);
  }

  /// History lands below any live messages that beat it, deduped by id
  /// (the backfill window overlaps the first live frames).
  void _applyBackfill(List<KickChatMessage> history) {
    for (final message in history) {
      if (this.messages.any((existing) => existing.id == message.id)) {
        continue;
      }
      this.messages.add(message.copyWith(isHistorical: true));
    }
    this._trimMessages();
  }

  /// Routes one chatroom event: lifecycle events (delete / ban / clear /
  /// modes update) mutate the buffer, messages append as rows (deduped by
  /// id). A malformed payload is logged and skipped — one bad event must
  /// not break the socket loop.
  /// Live chat rows of the selected channel as they arrive - no join
  /// backfill (text-to-speech listens here)
  final StreamController<KickChatMessage> _liveMessages =
      StreamController.broadcast();

  Stream<KickChatMessage> get liveMessages => this._liveMessages.stream;

  /// Activity feed rows from Pusher for the user's OWN channel while it is
  /// the selected one. Payloads are guessed (see
  /// [KickChatroomEventKind.subscription]), so the feed ranks these below
  /// the events relay's webhook copies.
  final StreamController<ActivityEvent> _activityEvents =
      StreamController.broadcast();

  Stream<ActivityEvent> get activityEvents => this._activityEvents.stream;

  void _emitPusherActivity(String slug, String kind, KickPusherEvent event) {
    final ownId = this.selfUserId;
    if (ownId == null ||
        !this.isOwnChannel(slug) ||
        this._activityEvents.isClosed) {
      return;
    }
    final username = switch (kind) {
      'subscription' => event.subscriberUsername,
      'gift' => event.gifterUsername,
      _ => event.hostUsername,
    };
    final now = DateTime.now();
    final activity = kickActivityFromPusher(
      kind: kind,
      channelId: '$ownId',
      eventId: '$kind-${username ?? 'anon'}-${now.microsecondsSinceEpoch}',
      at: now,
      username: username,
      months: event.subscriptionMonths,
      recipients: kind == 'gift' ? event.giftedUsernames : const [],
      viewers: event.hostViewerCount,
    );
    if (activity != null) this._activityEvents.add(activity);
  }

  /// A current Kick access token for the events relay to check which
  /// channel this is (refreshed when close to expiry). Throws when signed
  /// out.
  Future<String> relayAccessToken() => this._validAccessToken();

  /// A current access token for one-off calls outside the store (the
  /// stream info sheet's `KickStreamInfoService`); [forceRefresh] is the
  /// 401 retry path. A dead refresh ends the session like a write does
  /// (the sheet then offers a real sign-in, not a Retry that can't work);
  /// a session replaced meanwhile throws instead of handing out its token.
  Future<String> accessTokenForCall({bool forceRefresh = false}) async {
    try {
      return await this._validAccessToken(forceRefresh: forceRefresh);
    } on _StaleKickSession {
      throw const KickAuthException('Kick session changed meanwhile');
    } on KickAuthException catch (e) {
      await this._endSessionIfDead(e);
      rethrow;
    }
  }

  void _applyEvent(String slug, KickPusherEvent event) {
    try {
      switch (event.kind) {
        case KickChatroomEventKind.message:
          final message = KickChatMessage.fromJson(event.data);
          if (this.messages.any((existing) => existing.id == message.id)) {
            return;
          }

          /// Own-send echo (bookkeeping only — no optimistic append
          /// exists, so the echo IS the render; the dedup above is the
          /// backstop for socket replays).
          this._sentMessageIds.remove(message.id);
          this.messages.add(message);
          this._trimMessages();
          if (!this._liveMessages.isClosed) this._liveMessages.add(message);
        case KickChatroomEventKind.messageDeleted:
          this._applyMessageDeleted(event);
        case KickChatroomEventKind.userBanned:
          this._applyUserBanned(event);
        case KickChatroomEventKind.chatroomClear:
          this._applyChatroomClear();
        case KickChatroomEventKind.chatroomUpdated:
          this._applyChatroomUpdated(slug, event);
        case KickChatroomEventKind.userUnbanned:

          /// Unbans don't resurrect tombstoned rows — only the ban list
          /// forgets the user.
          if (event.targetUserId case final id?) this._forgetBan('$id');
        case KickChatroomEventKind.pinnedMessage:
          this._applyPinned(slug, event);
        case KickChatroomEventKind.subscription:
          this._applySubscription(event);
          this._emitPusherActivity(slug, 'subscription', event);
        case KickChatroomEventKind.giftedSubscriptions:
          this._applyGiftedSubscriptions(event);
          this._emitPusherActivity(slug, 'gift', event);
        case KickChatroomEventKind.streamHost:
          this._applyStreamHost(event);
          this._emitPusherActivity(slug, 'host', event);
        case KickChatroomEventKind.streamStarted:
          this._applyStreamStatus(slug, online: true);
        case KickChatroomEventKind.streamStopped:
          this._applyStreamStatus(slug, online: false);
        case KickChatroomEventKind.unknown:
          break;
      }
    } catch (e) {
      GeneralHelper.logFailure(
        'Kick chat event handling failed (${event.event})',
        e,
      );
    }
  }

  void _trimMessages() {
    while (this.messages.length > this.messageCap.value) {
      this._recordHistory(this.messages.first);
      this.resumeGapBoundaries.remove(this.messages.first.id);
      this.messages.removeAt(0);
    }
  }

  /// A message left the buffer because of the cap (and only then):
  /// retain it in the session history for the user card, keyed by the
  /// selected channel's slug.
  void _recordHistory(KickChatMessage message) {
    final slug = this.selectedChannelSlug;
    final author = message.sender?.id;
    if (slug == null || author == null) return;
    this._chatHistory?.record(
      platform: ChatHistoryPlatform.kick,
      channelKey: slug,
      authorKey: '$author',
      message: message,
      tombstone: ChatHistoryTombstone(isDeleted: message.isTombstoned),
    );
  }

  /// A reader scrolled up in the chat: stop dropping the oldest rows
  /// under them ([ChatBufferCap]). Pair with [releaseScrollback].
  void holdScrollback() => this.messageCap.hold();

  /// The reader is back at the newest row: trim back to 500.
  void releaseScrollback() {
    if (!this.messageCap.release()) return;
    runInAction(() {
      while (this.messages.length > this.messageCap.value) {
        this._recordHistory(this.messages.first);
        this.resumeGapBoundaries.remove(this.messages.first.id);
        this.messages.removeAt(0);
      }
    });
  }

  /// Fire-and-forget 7TV catalog refetch for the resolved channel's Kick
  /// user id — skipped entirely when the user disabled third-party
  /// emotes, or when the channel has no user id (junk/partial resolve).
  /// Nice-to-have: any failure is logged, never surfaced (same contract
  /// as the Twitch engine's `_refetchCatalogs`).
  void _refetchThirdPartyEmotes(int? kickUserId) {
    if (kickUserId == null) return;
    try {
      if (Hive.box(
        HiveKeys.Settings.name,
      ).get(SettingsKeys.KickChatThirdPartyEmotes.name, defaultValue: true)) {
        unawaited(
          this
              ._emoteStoreResolver()
              .fetch(broadcasterId: kickUserId.toString(), isKick: true)
              .catchError((Object e) {
                GeneralHelper.logFailure(
                  'Kick third-party emote fetch failed',
                  e,
                );
              }),
        );
      }
    } catch (e) {
      GeneralHelper.logFailure(
        'Kick third-party emote fetch could not start',
        e,
      );
    }
  }

  /// Fire-and-forget first-party (channel + Global + Emojis) catalog
  /// refetch for the picker — no scope gate (anonymous read), so this
  /// always runs on a successful connect, unlike [_refetchThirdPartyEmotes].
  void _refetchChannelEmotes(String slug) {
    try {
      unawaited(
        this._kickEmoteStoreResolver().fetch(slug).catchError((Object e) {
          GeneralHelper.logFailure('Kick channel emote fetch failed', e);
        }),
      );
    } catch (e) {
      GeneralHelper.logFailure('Kick channel emote fetch could not start', e);
    }
  }

  /// `MessageDeletedEvent` — mark the buffered copy (dim + marker, same
  /// UX as Twitch); unknown ids are dropped.
  void _applyMessageDeleted(KickPusherEvent event) {
    final messageId = event.deletedMessageId;
    if (messageId == null) return;
    final index = this.messages.indexWhere(
      (message) => message.id == messageId,
    );
    if (index < 0) {
      /// Already in the session history: found by its id
      if (this.selectedChannelSlug case final slug?) {
        this._chatHistory?.markMessageDeleted(
          room: (platform: ChatHistoryPlatform.kick, channel: slug),
          matches: (message) =>
              message is KickChatMessage && message.id == messageId,
          tombstone: const ChatHistoryTombstone(isDeleted: true),
        );
      }
      return;
    }
    this.messages[index] = this.messages[index].copyWith(isTombstoned: true);
  }

  /// `UserBannedEvent` (timeout when `expires_at` is set, permaban when
  /// null — both purge the same way) — tombstone every buffered message
  /// of the banned author (Twitch precedent: purge = tombstone, not
  /// removal).
  void _applyUserBanned(KickPusherEvent event) {
    final userId = event.targetUserId;
    if (userId == null) return;
    String? name = event.targetUsername;
    for (final message in this.messages) {
      if (name != null) break;
      if (message.sender?.id == userId) name = message.sender?.username;
    }
    this._recordBan(
      ChatBanEntry(
        userId: '$userId',
        userName: name,
        expiresAt: event.banExpiresAt,
        bannedBy: event.bannedByUsername,
        at: DateTime.now(),
      ),
    );
    for (var i = 0; i < this.messages.length; i++) {
      final message = this.messages[i];
      if (message.sender?.id == userId && !message.isTombstoned) {
        this.messages[i] = message.copyWith(isTombstoned: true);
      }
    }

    /// Their older rows in the session history too (search, user card)
    if (this.selectedChannelSlug case final slug?) {
      this._chatHistory?.markDeleted(
        platform: ChatHistoryPlatform.kick,
        channelKey: slug,
        authorKey: '$userId',
        tombstone: const ChatHistoryTombstone(isDeleted: true),
      );
    }
  }

  /// One pin per channel. Delete clears it; create replaces it with the
  /// nested chat message. A junk create is ignored so a bad frame cannot
  /// wipe a good pin.
  void _applyPinned(String slug, KickPusherEvent event) {
    if (event.isPinDeleted) {
      this.pinnedMessage = null;
    } else {
      final message = event.pinnedChatMessage;
      if (message == null) return;
      this.pinnedMessage = message;
    }
    this._channelBuffers[slug]?.pinnedMessage = this.pinnedMessage;
  }

  /// `ChatroomClearEvent` — drop the buffer and leave a system notice row
  /// (the Twitch engine's `/clear` banner equivalent).
  void _applyChatroomClear() {
    if (this.messages.isEmpty) return;
    this.messages.clear();
    this.resumeGapBoundaries.clear();

    /// The session history intentionally survives the /clear (ratified):
    /// the platforms' /clear UX is content-visible tombstones, and rows
    /// evicted after the clear carry that tombstone into their snapshot.
    /// Its rows are cleared too, so they don't stay searchable.
    if (this.selectedChannelSlug case final slug?) {
      this._chatHistory?.markRoomDeleted(
        room: (platform: ChatHistoryPlatform.kick, channel: slug),
        tombstone: const ChatHistoryTombstone(isDeleted: true),
      );
    }
    this._appendNotice(
      idPrefix: 'system-clear',
      content: 'Chat was cleared by a moderator',
    );
  }

  /// Appends a synthetic [KickChatMessageType.system] row — shared by
  /// `/clear` and the sub/gift/host notices below. [idPrefix] both
  /// dedupes the icon lookup in the row widget and keeps ids unique.
  void _appendNotice({required String idPrefix, required String content}) {
    this.messages.add(
      KickChatMessage(
        id: '$idPrefix-${DateTime.now().microsecondsSinceEpoch}',
        type: KickChatMessageType.system,
        content: content,
        createdAt: DateTime.now(),
      ),
    );
    this._trimMessages();
  }

  /// `SubscriptionEvent` — reverse-engineered shape (see
  /// [KickChatroomEventKind.subscription]); a missing field means the
  /// shape didn't hold, so the event is dropped rather than showing a
  /// garbled notice.
  void _applySubscription(KickPusherEvent event) {
    final username = event.subscriberUsername;
    final months = event.subscriptionMonths;
    if (username == null || months == null) return;
    this._appendNotice(
      idPrefix: 'system-sub',
      content: months > 1
          ? '$username subscribed - $months months'
          : '$username subscribed',
    );
  }

  /// `GiftedSubscriptionsEvent` — same caveat as [_applySubscription].
  void _applyGiftedSubscriptions(KickPusherEvent event) {
    final gifter = event.gifterUsername;
    final recipients = event.giftedUsernames;
    if (gifter == null || recipients.isEmpty) return;
    this._appendNotice(
      idPrefix: 'system-gift',
      content: recipients.length == 1
          ? '$gifter gifted a sub to ${recipients.first}'
          : '$gifter gifted ${recipients.length} subs',
    );
  }

  /// `StreamHostEvent` — same caveat as [_applySubscription].
  void _applyStreamHost(KickPusherEvent event) {
    final hostUsername = event.hostUsername;
    if (hostUsername == null) return;
    final viewers = event.hostViewerCount;
    this._appendNotice(
      idPrefix: 'system-host',
      content: viewers != null
          ? '$hostUsername is hosting you with $viewers viewers'
          : '$hostUsername is hosting you',
    );
  }

  /// `ChatroomUpdatedEvent` — refresh the cached chatroom modes (payload
  /// is the chatroom object; it may omit the id, so fall back to the
  /// resolved one).
  void _applyChatroomUpdated(String slug, KickPusherEvent event) {
    final info = this.channelInfo;
    if (info == null) return;
    try {
      final chatroom = KickChatroom.fromJson(<String, Object?>{
        'id': info.chatroomId,
        ...kickNormalizeChatroomUpdate(event.data),
      });
      final updated = info.copyWith(chatroom: chatroom);
      this.channelInfo = updated;
      this._channelBuffers[slug]?.channelInfo = updated;
    } catch (e) {
      GeneralHelper.logFailure('Kick chatroom update parse failed', e);
    }
  }

  /// Long-press → Reply: target the next sent message at [message]. The
  /// dock strip renders from [replyTarget]; sending forwards its id as
  /// `reply_to_message_id`.
  @action
  void setReplyTarget(KickChatMessage message) => this.replyTarget = message;

  /// Cancel the pending reply (strip ✕, or [selectChannel]).
  @action
  void clearReplyTarget() => this.replyTarget = null;

  /// Send a chat message as the signed-in user into the selected channel.
  /// Returns whether it was delivered — never throws; failures surface in
  /// [sendChatError]. No optimistic append: the Pusher socket echoes own
  /// messages back (`sender.id == selfUserId`); the returned message id
  /// is remembered in [_sentMessageIds] and the id-dedup in [_applyEvent]
  /// is the backstop.
  @action
  Future<bool> sendChatMessage(String text, {String? replyToMessageId}) async {
    final trimmed = text.trim();
    if (!this.canWrite || trimmed.isEmpty || this.sendingChat) {
      return false;
    }

    /// Sends are REST calls — a reconnecting socket doesn't block them,
    /// only a channel that never resolved (no broadcaster id yet).
    final broadcasterUserId = this.channelInfo?.userId;
    if (broadcasterUserId == null) {
      this.sendChatError = _kSendNotResolvedText;
      return false;
    }
    final reply = this.replyTarget;
    final replyId = replyToMessageId ?? reply?.id;
    this.sendingChat = true;
    this.sendChatError = null;

    try {
      final messageId = await this._apiService.sendMessage(
        broadcasterUserId: broadcasterUserId,
        content: trimmed,
        replyToMessageId: replyId,
      );
      this._rememberSentId(messageId);
      if (reply != null && identical(this.replyTarget, reply)) {
        this.replyTarget = null;
      }
      return true;
    } on KickApiException catch (e) {
      GeneralHelper.logFailure('Kick chat send failed', e);
      this.sendChatError = e.message;
      return false;
    } on KickAuthException catch (e) {
      GeneralHelper.logFailure('Kick chat send failed', e);
      this.sendChatError = e.message;
      await this._endSessionIfDead(e);
      return false;
    } catch (e) {
      GeneralHelper.logFailure('Kick chat send failed', e);
      this.sendChatError = 'Could not send - try again';
      return false;
    } finally {
      this.sendingChat = false;
    }
  }

  void _rememberSentId(String messageId) {
    this._sentMessageIds.add(messageId);
    while (this._sentMessageIds.length > kMaxSentIds) {
      this._sentMessageIds.remove(this._sentMessageIds.first);
    }
  }

  /// Long-press mod sheet: delete [messageId] in the selected channel.
  /// Returns whether the server accepted — never throws; failures surface
  /// in [modActionError] (403 = not a mod, surfaced honestly). The Pusher
  /// `MessageDeletedEvent` echo reconciles the buffer (tombstone) — no
  /// local pre-marking.
  @action
  Future<bool> deleteChatMessage(String messageId) async {
    if (!this.canWrite) return false;
    this.modActionError = null;
    this.modActionForbidden = false;
    try {
      await this._apiService.deleteMessage(messageId: messageId);
      return true;
    } on KickApiException catch (e) {
      GeneralHelper.logFailure('Kick message delete failed', e);
      this.modActionError = e.message;
      this.modActionForbidden = e.statusCode == 403;
      return false;
    } on KickAuthException catch (e) {
      GeneralHelper.logFailure('Kick message delete failed', e);
      this.modActionError = e.message;
      await this._endSessionIfDead(e);
      return false;
    } catch (e) {
      GeneralHelper.logFailure('Kick message delete failed', e);
      this.modActionError = 'Could not delete the message';
      return false;
    }
  }

  /// Mod sheet: time [userId] out for [durationMinutes] (1..10080) in the
  /// selected channel. Same return/echo contract as [deleteChatMessage]
  /// (the `UserBannedEvent` echo purges the author's buffered messages).
  @action
  Future<bool> timeoutUser(int userId, int durationMinutes) =>
      this._banOrTimeout(userId, durationMinutes: durationMinutes);

  /// Mod sheet: ban [userId] permanently in the selected channel. Same
  /// return/echo contract as [deleteChatMessage].
  @action
  Future<bool> banUser(int userId) => this._banOrTimeout(userId);

  Future<bool> _banOrTimeout(int userId, {int? durationMinutes}) async {
    final broadcasterUserId = this.channelInfo?.userId;
    if (!this.canWrite || broadcasterUserId == null) return false;
    this.modActionError = null;
    this.modActionForbidden = false;
    try {
      await this._apiService.banUser(
        broadcasterUserId: broadcasterUserId,
        userId: userId,
        durationMinutes: durationMinutes,
      );
      String? name;
      for (final message in this.messages) {
        if (message.sender?.id == userId) name = message.sender?.username;
      }
      this._recordBan(
        ChatBanEntry(
          userId: '$userId',
          userName: name,
          expiresAt: durationMinutes == null
              ? null
              : DateTime.now().add(Duration(minutes: durationMinutes)),
          bannedBy: this.selfUsername,
          at: DateTime.now(),
        ),
      );
      return true;
    } on KickApiException catch (e) {
      GeneralHelper.logFailure('Kick ban/timeout failed', e);
      this.modActionError = e.message;
      this.modActionForbidden = e.statusCode == 403;
      return false;
    } on KickAuthException catch (e) {
      GeneralHelper.logFailure('Kick ban/timeout failed', e);
      this.modActionError = e.message;
      await this._endSessionIfDead(e);
      return false;
    } catch (e) {
      GeneralHelper.logFailure('Kick ban/timeout failed', e);
      this.modActionError = 'Could not ban the user';
      return false;
    }
  }

  /// Lift a ban / remove a timeout for [userId] in the selected channel.
  /// No local reconcile: unbans don't resurrect tombstoned rows.
  @action
  Future<bool> unbanUser(int userId) async {
    final broadcasterUserId = this.channelInfo?.userId;
    if (!this.canWrite || broadcasterUserId == null) return false;
    this.modActionError = null;
    this.modActionForbidden = false;
    try {
      await this._apiService.unbanUser(
        broadcasterUserId: broadcasterUserId,
        userId: userId,
      );
      this._forgetBan('$userId');
      return true;
    } on KickApiException catch (e) {
      GeneralHelper.logFailure('Kick unban failed', e);
      this.modActionError = e.message;
      this.modActionForbidden = e.statusCode == 403;
      return false;
    } on KickAuthException catch (e) {
      GeneralHelper.logFailure('Kick unban failed', e);
      this.modActionError = e.message;
      await this._endSessionIfDead(e);
      return false;
    } catch (e) {
      GeneralHelper.logFailure('Kick unban failed', e);
      this.modActionError = 'Could not lift the ban';
      return false;
    }
  }

  /// Unban by name (channel mod sheet): Kick user ids aren't typed by
  /// people, so [nameOrSlug] resolves through the anonymous channel
  /// lookup (every Kick user has a channel; its `user_id` is the id the
  /// ban API takes). False with [modActionError] set when nobody matches.
  @action
  Future<bool> unbanUsername(String nameOrSlug) async {
    final slug = extractKickChannelSlug(
      nameOrSlug.trim().replaceFirst(RegExp('^@'), ''),
    );
    this.modActionError = null;
    this.modActionForbidden = false;
    if (slug == null) {
      this.modActionError = 'Enter a Kick username';
      return false;
    }
    final KickChannelInfo? info;
    try {
      info =
          await this._channelService.resolveChannel(slug) ??
          (slug.contains('_')
              ? await this._channelService.resolveChannel(
                  slug.replaceAll('_', '-'),
                )
              : null);
    } catch (e) {
      GeneralHelper.logFailure('Kick unban lookup failed', e);
      this.modActionError = 'Could not look up "$slug"';
      return false;
    }
    final userId = info?.userId;
    if (userId == null) {
      this.modActionError = 'No Kick user "$slug"';
      return false;
    }
    return this.unbanUser(userId);
  }

  /// Newest first; one entry per user (a re-ban replaces the old one).
  void _recordBan(ChatBanEntry entry) {
    final index = this.recentBans.indexWhere((b) => b.userId == entry.userId);
    final kept = index >= 0 ? this.recentBans.removeAt(index) : null;
    this.recentBans.insert(
      0,
      entry.userName == null && kept?.userName != null
          ? entry.copyWith(userName: kept!.userName)
          : entry,
    );
    this._syncBansToBuffer();
  }

  void _syncBansToBuffer() {
    final slug = this.selectedChannelSlug;
    if (slug == null) return;
    this._channelBuffers.putIfAbsent(slug, _ChannelBuffer.new).bans = List.of(
      this.recentBans,
    );
  }

  void _forgetBan(String userId) {
    this.recentBans.removeWhere((b) => b.userId == userId);
    this._syncBansToBuffer();
  }

  /// Messages from [userId] in the current channel for the user card,
  /// newest first: the live buffer's matches (null snapshot on the
  /// entry) preceded by the session history's older ones. Live and
  /// history never overlap — history holds only cap-evicted rows.
  List<UserCardMessage<KickChatMessage>> messagesForChatter(int userId) {
    final slug = this.selectedChannelSlug;
    final history = slug == null
        ? const <ChatHistoryEntry>[]
        : this._chatHistory?.historyFor(
                platform: ChatHistoryPlatform.kick,
                channelKey: slug,
                authorKey: '$userId',
              ) ??
              const <ChatHistoryEntry>[];
    final merged = <UserCardMessage<KickChatMessage>>[
      for (final entry in history)
        UserCardMessage(
          entry.message as KickChatMessage,
          tombstoneSnapshot: entry.tombstone,
        ),
      for (final message in this.messages)
        if (message.authorId == userId) UserCardMessage(message),
    ];
    return merged.reversed.toList();
  }

  /// Best-effort avatar/name lookup for the user card — Kick's official
  /// API only allows looking up another user's profile with a
  /// signed-in reader's token (`user:read`); anonymous readers get no
  /// avatar and fall back to the message-buffer identity only. Null on
  /// any failure, so the card can hide the avatar instead of erroring.
  Future<KickUserIdentity?> fetchUserProfile(int userId) async {
    if (!this.canWrite) return null;
    try {
      return await this._apiService.fetchUser(userId);
    } catch (e) {
      GeneralHelper.logFailure('Kick user fetch failed', e);
      return null;
    }
  }

  /// A usable access token for the API service's token provider —
  /// refreshes (and persists the rotated pair) when due or forced (the
  /// 401 retry path).
  Future<String> _validAccessToken({bool forceRefresh = false}) async {
    final auth = this._authBox.get(KickAuth.kBoxKey);
    if (auth == null) throw const KickAuthException('Not signed in');

    if (forceRefresh || auth.expiresWithin(kRefreshWindow)) {
      final KickToken token;
      try {
        token = await this._authService.refreshToken(auth.refreshToken);
      } catch (_) {
        /// A dead grant (or an offline failure) of a session that is
        /// already gone must not sign out the one that replaced it.
        if (!this._isCurrentSession(auth)) throw const _StaleKickSession();
        rethrow;
      }

      /// Signed out / in again meanwhile: the rotated pair belongs to a
      /// session nobody holds any more - don't write it anywhere.
      if (!this._isCurrentSession(auth)) throw const _StaleKickSession();
      auth
        ..accessToken = token.accessToken
        /// Kick rotates BOTH tokens on refresh; keep the stored one only
        /// as a defensive fallback.
        ..refreshToken = token.refreshToken ?? auth.refreshToken
        ..expiresAtMs =
            DateTime.now().millisecondsSinceEpoch + token.expiresIn * 1000;
      if (token.scope.isNotEmpty) auth.scopes = token.scope;
      await auth.save();
    }
    return auth.accessToken;
  }

  /// Whether [auth] is still the stored session (not signed out, wiped or
  /// replaced by a new sign-in).
  bool _isCurrentSession(KickAuth auth) =>
      identical(this._authBox.get(KickAuth.kBoxKey), auth);

  /// A write whose token refresh failed definitively (400/401/403: the
  /// refresh token is dead) signs out, so the UI offers a real sign-in
  /// instead of a signed-in account that can never write.
  Future<void> _endSessionIfDead(KickAuthException e) async {
    if (e.statusCode == 400 || e.statusCode == 401 || e.statusCode == 403) {
      await this._handleInvalidAuth(
        'Kick session expired - please sign in again',
      );
    }
  }

  Future<void> _handleInvalidAuth(String message) async {
    await this._authBox.delete(KickAuth.kBoxKey);
    runInAction(() {
      this._pendingLogin = null;
      this.replyTarget = null;
      this.sendChatError = null;
      this.modActionError = null;
      this.authState = KickAuthState.signedOut;
      this.authError = message;
    });
    this._syncOwnChannel();
  }

  /// Multi-chat: switch the visible channel (null = no selection / stop).
  /// Only the visible channel is connected — the old channel's chat
  /// snapshot is buffered in memory and restored on switch-back.
  @action
  Future<void> selectChannel(String? slug) async {
    if (slug == this.selectedChannelSlug) return;

    // Cancel the running flow BEFORE touching state so its continuations
    // cannot write into the new channel's buffer.
    this._connectFlow++;
    this._disconnectPusher();

    final previousSlug = this.selectedChannelSlug;
    if (previousSlug != null) {
      final previous = this._channelBuffers.putIfAbsent(
        previousSlug,
        _ChannelBuffer.new,
      );
      previous.messages = List.of(this.messages);
      previous.pinnedMessage = this.pinnedMessage;
    }

    this.selectedChannelSlug = slug;
    this._persistSelectedChannel();

    this.messages.clear();
    this.chatConnectedAt = null;
    this.chatError = null;

    /// A pending reply target points at a message in the previous
    /// channel — meaningless here.
    this.replyTarget = null;
    this.sendChatError = null;
    this.modActionError = null;
    this.modActionForbidden = false;
    this.recentBans.clear();
    if (slug != null) {
      final buffer = this._channelBuffers.putIfAbsent(slug, _ChannelBuffer.new);
      this.messages.addAll(buffer.messages);
      this.recentBans.addAll(buffer.bans);
      this.pinnedMessage = buffer.pinnedMessage;
      this.channelInfo = buffer.channelInfo;
      if (this._isProResolver()) {
        this.chatConnection = KickChatConnectionState.connecting;
        this.chatError = null;
        final flow = this._connectFlow;
        unawaited(this._runConnection(slug, flow));
      } else {
        /// Hard entitlement gate (mirrors [connectChat]): the selection
        /// is kept, but without Pro no connection starts.
        this.chatConnection = KickChatConnectionState.idle;
      }
    } else {
      this.channelInfo = null;
      this.pinnedMessage = null;
      this.chatConnection = KickChatConnectionState.idle;
    }
  }

  /// "Add chat" picker: put [slug] on the shared Kick list (shared with
  /// the WebView path, like the add dialog) and switch to it. The own
  /// channel and listed slugs are only switched to.
  @action
  Future<void> addChannel(String slug) async {
    if (!this.isOwnChannel(slug) && !this.channels.contains(slug)) {
      try {
        final box = Hive.box(HiveKeys.Settings.name);
        final slugs = List<String>.from(
          box.get(SettingsKeys.KickUsernames.name, defaultValue: <String>[]),
        );
        if (!slugs.contains(slug)) {
          slugs.add(slug);
          box.put(SettingsKeys.KickUsernames.name, slugs);
        }
      } catch (e) {
        GeneralHelper.logFailure('Kick channel add failed', e);
        return;
      }
      this.reloadChannels();
    }
    await this.selectChannel(slug);
  }

  /// "Add chat" picker search — the website's channel search, anonymous
  /// (see [KickChannelService.searchChannels]). Failures are logged and
  /// rethrown for the picker's retry row.
  Future<List<KickChannelSuggestion>> searchChannels(String query) async {
    try {
      return await this._channelService.searchChannels(query);
    } catch (e) {
      GeneralHelper.logFailure('Kick channel search failed', e);
      rethrow;
    }
  }

  /// "Popular live now" for the picker: the official listing in
  /// [languageCode] (the device language), falling back to every language
  /// when that one has nothing live. Needs a session — the listing takes
  /// any token but none without one, so signed-out pickers skip it.
  Future<List<KickChannelSuggestion>> loadPopularLive({
    String? languageCode,
  }) async {
    if (!this.canWrite) return const [];
    try {
      if (languageCode != null && languageCode.isNotEmpty) {
        final local = await this._apiService.fetchPopularLivestreams(
          language: languageCode,
        );
        if (local.isNotEmpty) return local;
      }
      return await this._apiService.fetchPopularLivestreams();
    } on KickAuthException catch (e) {
      /// A dead session signs out (same rule as writes) - the picker then
      /// shows its signed-out state instead of a Retry that can't work.
      GeneralHelper.logFailure('Kick live listing failed', e);
      await this._endSessionIfDead(e);
      if (!this.canWrite) return const [];
      rethrow;
    } catch (e) {
      GeneralHelper.logFailure('Kick live listing failed', e);
      rethrow;
    }
  }

  /// After an add dialog: re-read the list and show the channel it added
  /// (the dialog's own pick when it is one of them) - adding from the
  /// "can't be found" state or the channel menu means "show me that".
  /// Nothing added (cancelled): the selection stays.
  @action
  void showAddedChannel(List<String> before) {
    this.reloadChannels();
    final added = [
      for (final slug in this.channels)
        if (!before.contains(slug)) slug,
    ];
    if (added.isEmpty) return;
    final picked = Hive.box(
      HiveKeys.Settings.name,
    ).get(SettingsKeys.SelectedKickUsername.name);
    unawaited(
      this.selectChannel(
        added.contains(picked) ? picked as String : added.first,
      ),
    );
  }

  /// Re-read the channel list from settings (after the user edited
  /// [SettingsKeys.KickUsernames] outside this store). Slug == identity,
  /// so a re-edited entry simply retires the old slug's buffer. A
  /// vanished selection falls back to none.
  @action
  void reloadChannels() {
    final parsed = this._readChannelsFromSettings();
    final own = this.ownChannelSlug;
    final retired = {
      for (final slug in this.channels)
        if (!parsed.contains(slug) && slug != own) slug,
    };
    final selected = this.selectedChannelSlug;
    final retireSelection =
        selected != null &&
        selected != own &&
        (retired.contains(selected) || !parsed.contains(selected));
    if (retireSelection) {
      // Invalidate in-flight reads before clearing their visible destination.
      // Do not call selectChannel: it would save the retired messages again.
      this._connectFlow++;
      this._disconnectPusher();
      this.resumeGapBoundaries.removeAll(
        this.messages.map((message) => message.id),
      );
      this.messages.clear();
      this.chatConnectedAt = null;
      this.channelInfo = null;
      this.pinnedMessage = null;
      this.chatConnection = KickChatConnectionState.idle;
      this.chatError = null;
      this.replyTarget = null;
      this.sendChatError = null;
      this.modActionError = null;
    }
    this.channels
      ..clear()
      ..addAll(parsed);

    /// Retired/vanished slugs lose their buffer AND their session
    /// history — the channel left the user's list. Their rows' resume
    /// gap markers go with them (they die with the row everywhere else).
    bool retiredSlug(String slug) =>
        slug != own && (retired.contains(slug) || !parsed.contains(slug));
    for (final slug in {...retired, ...this._channelBuffers.keys}) {
      if (retiredSlug(slug)) {
        this._chatHistory?.clearChannel(ChatHistoryPlatform.kick, slug);
        final buffer = this._channelBuffers[slug];
        if (buffer != null) {
          this.resumeGapBoundaries.removeAll(
            buffer.messages.map((message) => message.id),
          );
        }
      }
    }
    this._channelBuffers.removeWhere((slug, _) => retiredSlug(slug));
    this.channelLivePreview.removeWhere((slug, _) => retiredSlug(slug));
    if (retireSelection) {
      this.selectedChannelSlug = null;
      this._persistSelectedChannel();
    }
    unawaited(this.refreshChannelLivePreviews());
  }

  /// Idempotent settings load (init): restores [channels] and
  /// [selectedChannelSlug]. Missing keys degrade to empty/null; entries
  /// are re-validated through the slug extractor one by one. A persisted
  /// selection that no longer matches a stored channel falls back to none.
  void _ensureChannelsLoaded() {
    if (this._channelsLoaded) return;
    this._channelsLoaded = true;
    this.channels.addAll(this._readChannelsFromSettings());
    try {
      final selected = Hive.box(
        HiveKeys.Settings.name,
      ).get(SettingsKeys.SelectedKickUsername.name);
      if (selected is String && this.channels.contains(selected)) {
        this.selectedChannelSlug = selected;
      }
    } catch (e) {
      GeneralHelper.logFailure('Kick chat selection load failed', e);
    }
  }

  List<String> _readChannelsFromSettings() {
    final parsed = <String>[];
    try {
      final raw = Hive.box(
        HiveKeys.Settings.name,
      ).get(SettingsKeys.KickUsernames.name, defaultValue: <String>[]);
      if (raw is List) {
        for (final entry in raw) {
          if (entry is String && entry.isNotEmpty && !parsed.contains(entry)) {
            parsed.add(entry);
          }
        }
      }
    } catch (e) {
      GeneralHelper.logFailure('Kick chat channels load failed', e);
    }
    return parsed;
  }

  /// The shared [SettingsKeys.SelectedKickUsername] only ever holds a slug
  /// of the WebView list — an own channel outside that list is remembered
  /// as [SettingsKeys.SelectedKickNativeOwnChannel] instead (the WebView
  /// dropdown can't show a value it doesn't list).
  void _persistSelectedChannel() {
    try {
      final box = Hive.box(HiveKeys.Settings.name);
      final slug = this.selectedChannelSlug;
      if (slug == null) {
        box.delete(SettingsKeys.SelectedKickUsername.name);
        box.delete(SettingsKeys.SelectedKickNativeOwnChannel.name);
      } else if (this.channels.contains(slug)) {
        box.put(SettingsKeys.SelectedKickUsername.name, slug);
        box.delete(SettingsKeys.SelectedKickNativeOwnChannel.name);
      } else if (this.isOwnChannel(slug)) {
        box.put(SettingsKeys.SelectedKickNativeOwnChannel.name, true);
      }
    } catch (e) {
      GeneralHelper.logFailure('Kick chat selection persist failed', e);
    }
  }

  bool _readOwnChannelSelected() {
    try {
      return Hive.box(
            HiveKeys.Settings.name,
          ).get(SettingsKeys.SelectedKickNativeOwnChannel.name) ==
          true;
    } catch (_) {
      return false;
    }
  }

  Future<void> dispose() async {
    this._connectFlow++;
    this._stopLivePreviewPoll();
    await this._authBoxSub?.cancel();
    final pusher = this._pusher;
    this._pusher = null;
    if (pusher != null) await pusher.dispose();
    await this._liveMessages.close();
    await this._activityEvents.close();
  }
}

/// A token refresh whose session ended (sign-out, wipe, new sign-in)
/// while it was out. Not a [KickAuthException], so no caller signs the
/// current session out over it.
class _StaleKickSession implements Exception {
  const _StaleKickSession();

  @override
  String toString() => 'Kick session ended during a token refresh';
}
