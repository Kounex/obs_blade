import 'dart:async';

import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';
import 'package:mobx/mobx.dart';
import 'package:obs_blade/stores/shared/chat_buffer_cap.dart';
import 'package:obs_blade/models/enums/chat_type.dart';
import 'package:obs_blade/stores/views/kick_chat.dart';
import 'package:obs_blade/stores/views/twitch_chat.dart';
import 'package:obs_blade/stores/views/youtube_chat.dart';
import 'package:obs_blade/types/classes/combined/combined_combo.dart';
import 'package:obs_blade/types/classes/kick/kick_chat_message.dart';
import 'package:obs_blade/types/classes/twitch/chat_system_notice.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_chat_message.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_chat_notification.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/utils/general_helper.dart';
import 'package:obs_blade/utils/youtube_target.dart';

part 'combined_chat.g.dart';

/// Per-source health, rendered as the combined chat's status dots.
/// Chat-connection health only — whether the streamer is on air is
/// [CombinedChatStore.liveSources]. "Live" / green are reserved for on
/// air in the UI; a healthy connection shows nothing.
enum CombinedSourceStatus {
  connected,
  connecting,

  /// Reachable but nothing to show (stream offline, channel between
  /// streams, not selected yet).
  offline,

  /// The platform needs the user first (sign in, API key).
  needsSetup,
  error,
}

/// One channel feeding the combined timeline. Wave 1 only builds these
/// from the signed-in "You" entries; [key] is what the platform store's
/// `selectChannel` takes (Twitch: null = own channel).
class CombinedSource {
  final ChatType platform;
  final String? key;
  final String label;

  /// A saved combo's source that its platform can't show right now (not
  /// signed in to Twitch, YouTube not set up) — kept in the combo, shown
  /// as needing setup, skipped when selecting.
  final bool unavailable;

  /// [unavailable] because it is an account's own channel and that
  /// account isn't the signed-in one - the fix is a sign-in, not setup.
  final bool needsSignIn;

  const CombinedSource({
    required this.platform,
    required this.key,
    required this.label,
    this.unavailable = false,
    this.needsSignIn = false,
  });

  @override
  bool operator ==(Object other) =>
      other is CombinedSource &&
      other.platform == this.platform &&
      other.key == this.key;

  @override
  int get hashCode => Object.hash(this.platform, this.key);
}

/// One row of the merged timeline: a platform store's own item (Twitch
/// message / notice, YouTube message, Kick message) plus its sort time.
class CombinedItem {
  final ChatType platform;

  /// The platform's own model — rendered by that platform's row widget.
  final Object payload;

  /// Platform timestamp; null only for Twitch notices and undated rows
  /// (they inherit their stream predecessor's time for sorting).
  final DateTime? at;

  /// Stable identity across rebuilds (row keys, zebra parity, the
  /// stick-to-bottom newest check).
  final String key;

  const CombinedItem({
    required this.platform,
    required this.payload,
    required this.at,
    required this.key,
  });
}

/// Synthetic timeline row: a platform store's resume catch-up couldn't
/// reach back to the last pre-resume row — the window between them is
/// lost. Inserted right before the catch-up block's oldest row in that
/// platform's stream (its [CombinedItem.at] is the boundary row's
/// timestamp), so the merged timeline draws the
/// [ChatResumeGapDivider] at the boundary. Not a store buffer entry —
/// the platform stores signal the boundary via their `resumeGapBoundaries`.
class ChatResumeGapMarker {
  const ChatResumeGapMarker();
}

/// Whether a saved combo's YouTube [source] is the signed-in account's
/// [own] channel (the "You" entry) - matched by target, so a combo saved
/// under an older channel title still matches.
bool isOwnYouTubeComboSource(
  CombinedYouTubeSource source,
  YouTubeChatChannel? own,
) => own != null && parseYouTubeTarget(source.value)?.key == own.target.key;

/// Entries of the YouTube channel list (label -> value) that a saved
/// combo created as a copy of the [own] channel before combos used the
/// "You" entry: the own channel's target, added under its title, and
/// still referenced by a combo. The "You" entry replaces them.
/// The WebView engine's selection ([webViewSelected]) is kept: the
/// WebView has no "You" entry and shows that channel through it.
List<String> ownYouTubeComboCopies(
  Map<dynamic, dynamic> entries,
  List<CombinedCombo> combos,
  YouTubeChatChannel own, {
  Object? webViewSelected,
}) => [
  for (final MapEntry(:key, :value) in entries.entries)
    if (key is String &&
        value is String &&
        key != webViewSelected &&
        key == own.displayName &&
        parseYouTubeTarget(value)?.key == own.target.key &&
        combos.any((combo) => combo.youTube?.label == key))
      key,
];

/// Saved combos (settings JSON) whose YouTube source is [own]'s channel,
/// marked as own sources (`own: true`) - null when none changed. Combos
/// saved before the flag existed get it once the channel is known, so a
/// later sign-out shows "Sign in" instead of re-adding a copy.
List<Object?>? markOwnYouTubeComboSources(
  Object? rawCombos,
  YouTubeChatChannel own,
) {
  if (rawCombos is! List) return null;
  var changed = false;
  final marked = <Object?>[];
  for (final raw in rawCombos) {
    final source = raw is Map ? raw['youtube'] : null;
    final value = source is Map ? source['value'] : null;
    if (raw is Map &&
        source is Map &&
        source['own'] != true &&
        value is String &&
        parseYouTubeTarget(value)?.key == own.target.key) {
      changed = true;
      marked.add({
        ...raw,
        'youtube': {...source, 'own': true},
      });
    } else {
      marked.add(raw);
    }
  }
  return changed ? marked : null;
}

class CombinedChatStore = _CombinedChatStore with _$CombinedChatStore;

/// Merges the three native chat stores into one read-only timeline.
///
/// "Shared" coupling (spec): the combined view does not open connections
/// of its own — [activate] points each platform store at the combo's
/// channel and [deactivate] puts back whatever it showed before.
abstract class _CombinedChatStore with Store {
  /// Merged view cap — each store keeps its own 500-row buffer.
  static const int kMaxItems = 500;

  /// [kMaxItems], raised while a reader is scrolled up ([holdScrollback])
  final ChatBufferCap itemCap = ChatBufferCap(base: kMaxItems);

  /// While held, the timeline starts at the row that was oldest when the
  /// hold began - merged rows past [kMaxItems] that were cut off must not
  /// come back above the reader (that would jump the list)
  final Observable<String?> _heldFrom = Observable(null);

  /// A reader scrolled up in the combined chat: neither the merged cut
  /// nor any platform buffer drops rows under them ([ChatBufferCap]).
  /// Pair with [releaseScrollback].
  void holdScrollback() {
    if (!this.itemCap.holding) {
      final oldest = this.timeline.firstOrNull?.key;
      runInAction(() => this._heldFrom.value = oldest);
    }
    this.itemCap.hold();
    this._twitch().holdScrollback();
    this._youTube().holdScrollback();
    this._kick().holdScrollback();
  }

  /// The reader is back at the newest row: everything trims back.
  void releaseScrollback() {
    if (this.itemCap.release()) {
      runInAction(() => this._heldFrom.value = null);
    }
    this._twitch().releaseScrollback();
    this._youTube().releaseScrollback();
    this._kick().releaseScrollback();
  }

  final TwitchChatStore Function() _twitch;
  final YouTubeChatStore Function() _youTube;
  final KickChatStore Function() _kick;

  /// The settings box (injectable so tests can make its writes fail).
  final Box Function() _settings;

  _CombinedChatStore({
    TwitchChatStore Function()? twitchStore,
    YouTubeChatStore Function()? youTubeStore,
    KickChatStore Function()? kickStore,
    Box Function()? settingsBox,
  }) : _twitch = twitchStore ?? (() => GetIt.instance<TwitchChatStore>()),
       _youTube = youTubeStore ?? (() => GetIt.instance<YouTubeChatStore>()),
       _kick = kickStore ?? (() => GetIt.instance<KickChatStore>()),
       _settings = settingsBox ?? (() => Hive.box(HiveKeys.Settings.name));

  /// Whether the combined view currently owns the platform stores'
  /// selections.
  @observable
  bool active = false;

  /// Platforms switched off in "My chats" (persisted as
  /// [SettingsKeys.MyChatsDisabledPlatforms]).
  @observable
  ObservableSet<ChatType> disabledPlatforms = ObservableSet<ChatType>();

  /// Saved combos (persisted as [SettingsKeys.CombinedChatCombos]).
  final ObservableList<CombinedCombo> combos = ObservableList<CombinedCombo>();

  /// The combo the combined view shows — [kMyChatsComboId] or a saved
  /// combo's id (persisted as [SettingsKeys.SelectedCombinedCombo]).
  @observable
  String selectedComboId = kMyChatsComboId;

  /// The saved combo being shown, null for "My chats".
  @computed
  CombinedCombo? get selectedCombo {
    for (final combo in this.combos) {
      if (combo.id == this.selectedComboId) return combo;
    }
    return null;
  }

  /// What the combined view merges: "My chats" or the selected combo's
  /// sources.
  @computed
  List<CombinedSource> get activeSources {
    final combo = this.selectedCombo;
    return combo == null ? this.mySources : this._sourcesOf(combo);
  }

  /// [combo]'s sources resolved against the platform stores (the sheets
  /// show a combo that isn't the one on screen too).
  List<CombinedSource> sourcesOf(CombinedCombo combo) => this._sourcesOf(combo);

  List<CombinedSource> _sourcesOf(CombinedCombo combo) {
    final twitch = this._twitch();
    final youTube = this._youTube();
    return [
      if (combo.twitch case final ref?)
        CombinedSource(
          platform: ChatType.Twitch,
          key: ref.id == twitch.user?.id ? null : ref.id,
          label: ref.displayName,
          unavailable: !twitch.isLoggedIn,
        ),
      if (combo.youTube case final source?)
        /// The own channel is the "You" entry (owner-only features, the
        /// activity feed), never a copy in the channel list
        if (youTube.ownChannel case final own?
            when isOwnYouTubeComboSource(source, own))
          CombinedSource(
            platform: ChatType.YouTube,
            key: own.label,
            label: own.displayName,
          )
        else if (source.own)
          /// Someone's own channel while that account isn't signed in -
          /// never a list entry, so only a sign-in brings it back
          CombinedSource(
            platform: ChatType.YouTube,
            key: source.label,
            label: source.label,
            unavailable: true,
            needsSignIn: youTube.authState != YouTubeAuthState.unconfigured,
          )
        else
          CombinedSource(
            platform: ChatType.YouTube,
            key: source.label,
            label: source.label,
            unavailable: youTube.authState == YouTubeAuthState.unconfigured,
          ),
      if (combo.kickSlug case final slug?)
        CombinedSource(platform: ChatType.Kick, key: slug, label: slug),
    ];
  }

  /// Selections the platform stores had before [activate] — put back by
  /// [deactivate]. Twitch/YouTube/Kick keys as their `selectChannel`
  /// takes them.
  final Map<ChatType, String?> _restore = <ChatType, String?>{};

  /// Bumped by every [activate] / [deactivate] — a superseded activation
  /// (the user left Combined while it was still switching stores) stops
  /// selecting instead of undoing the restore.
  int _generation = 0;

  bool _settingsLoaded = false;

  /// Set while the user jumped from the combined view into one platform
  /// (tapping a source): that platform keeps showing the combo's channel,
  /// shows a "↩ Combined" chip, and leaving it does NOT restore — the
  /// user is expected back. Transient (not persisted).
  @observable
  ChatType? focusedPlatform;

  /// The chat type switch [focus] is doing right now — the chat-type
  /// watcher must not treat it as leaving Combined.
  bool _focusSwitch = false;

  StreamSubscription<BoxEvent>? _chatTypeSub;
  ReactionDisposer? _sourcesReaction;

  /// Follow the persisted chat type app-wide: Combined selected →
  /// [activate], anything else → [deactivate]. One owner for every host
  /// (Chat tab, streaming mode) — widgets never drive activation. While
  /// active, a source appearing (sign-in) is selected right away.
  void bindToChatType() {
    if (this._chatTypeSub != null) return;
    final box = this._settings();
    void sync() {
      final type = box.get(SettingsKeys.SelectedChatType.name);
      if (type == ChatType.Combined) {
        unawaited(this.activate());
      } else if (this._focusSwitch || type == this.focusedPlatform) {
        /// Focus jump: the combo stays owned, only YouTube pauses.
        this._focusSwitch = false;
        this._pauseBackground(except: type is ChatType ? type : null);
      } else {
        /// Any other type switch leaves Combined for real.
        this.focusedPlatform = null;
        unawaited(this.deactivate());
      }
    }

    this._chatTypeSub = box
        .watch(key: SettingsKeys.SelectedChatType.name)
        .listen((_) => sync());

    /// Reads the sources only while Combined is active: reading them
    /// creates the platform stores, and a created store starts its own
    /// chat (YouTube polls on the user's API quota, Kick opens a socket)
    /// - at app start, for chats nobody opened. [activate] selects the
    /// sources itself, so the switch from inactive to active is skipped.
    var wasActive = false;
    this._sourcesReaction = reaction<List<CombinedSource>?>(
      (_) => this.active ? this.activeSources : null,
      (sources) {
        final changedWhileActive = wasActive && sources != null;
        wasActive = sources != null;

        /// Not during a focus jump: activate() ends the focus and resumes
        /// YouTube while the user is still on the other platform — the
        /// way back ("↩ Combined") re-activates anyway.
        if (changedWhileActive && this.focusedPlatform == null) {
          unawaited(this.activate());
        }
      },
    );
    sync();
  }

  Future<void> dispose() async {
    await this._chatTypeSub?.cancel();
    this._chatTypeSub = null;
    this._sourcesReaction?.call();
    this._sourcesReaction = null;
  }

  /// The signed-in account's own channel on each platform ("You"
  /// entries), minus the ones switched off.
  @computed
  List<CombinedSource> get mySources => [
    for (final source in this.availableSources)
      if (!this.disabledPlatforms.contains(source.platform)) source,
  ];

  /// Every platform with a "You" entry, switched off or not — the
  /// per-platform toggles list these.
  @computed
  List<CombinedSource> get availableSources {
    final twitch = this._twitch();
    final youTube = this._youTube();
    final kick = this._kick();
    final user = twitch.user;
    final ownYouTube = youTube.ownChannel;
    final ownKick = kick.ownChannelSlug;
    return [
      if (twitch.isLoggedIn && user != null)
        CombinedSource(
          platform: ChatType.Twitch,
          key: null,
          label: user.displayName ?? user.login,
        ),
      if (ownYouTube != null)
        CombinedSource(
          platform: ChatType.YouTube,
          key: ownYouTube.label,
          label: ownYouTube.displayName,
        ),
      if (ownKick != null)
        CombinedSource(platform: ChatType.Kick, key: ownKick, label: ownKick),
    ];
  }

  /// Health of each source in [activeSources].
  @computed
  Map<ChatType, CombinedSourceStatus> get sourceStatus => {
    for (final source in this.activeSources)
      source.platform: source.unavailable
          ? CombinedSourceStatus.needsSetup
          : this._statusOf(source.platform),
  };

  /// Whether each source's streamer is live (not the chat connection —
  /// that's [sourceStatus]): live platforms map to their viewer count
  /// (null when unknown); offline / unknown ones are absent. Read off the
  /// platform stores, which the combo points at the source channels.
  @computed
  Map<ChatType, int?> get liveSources {
    final twitch = this._twitch();
    final youTube = this._youTube();
    final kick = this._kick();
    return {
      for (final source in this.activeSources)
        if (!source.unavailable)
          ...switch (source.platform) {
            ChatType.Twitch
                when twitch.isLoggedIn && twitch.selectedChannelIsLive =>
              {ChatType.Twitch: twitch.selectedChannelViewerCount},

            /// YouTube only connects to a live stream's chat.
            ChatType.YouTube
                when youTube.chatConnection ==
                    YouTubeChatConnectionState.connected =>
              {ChatType.YouTube: youTube.selectedChannelViewerCount},
            ChatType.Kick when kick.channelInfo?.isLive ?? false => {
              ChatType.Kick: kick.channelInfo?.viewerCount,
            },
            _ => const <ChatType, int?>{},
          },
    };
  }

  /// On air state of any combo's [sources] (not just the shown one) from
  /// each platform's per-channel live data — Twitch's batch poll over
  /// its list, Kick's channel previews, YouTube's `/live` page checks
  /// ([refreshLivePreviews]). Live sources map to their viewer count.
  Map<ChatType, int?> liveSourcesOf(List<CombinedSource> sources) {
    final twitch = this._twitch();
    final youTube = this._youTube();
    final kick = this._kick();
    return {
      for (final source in sources)
        if (!source.unavailable)
          ...switch (source.platform) {
            ChatType.Twitch
                when twitch.liveStateForChannel(source.key) ?? false =>
              {ChatType.Twitch: twitch.viewerCountForChannel(source.key)},
            ChatType.YouTube
                when youTube.liveStateForChannel(source.key ?? '') ?? false =>
              {
                ChatType.YouTube: source.key == youTube.selectedChannelLabel
                    ? youTube.selectedChannelViewerCount
                    : null,
              },
            ChatType.Kick
                when kick.liveStateForChannel(source.key ?? '') ?? false =>
              {ChatType.Kick: kick.viewerCountForChannel(source.key ?? '')},
            _ => const <ChatType, int?>{},
          },
    };
  }

  /// Ask every platform for fresh per-channel live data (the switcher
  /// sheet opening). Twitch / Kick poll on their own timers anyway;
  /// YouTube's check is throttled to once a minute.
  void refreshLivePreviews() {
    final twitch = this._twitch();
    if (twitch.isLoggedIn) unawaited(twitch.refreshSelectedChannelLive());
    unawaited(this._kick().refreshChannelLivePreviews());
    unawaited(this._youTube().refreshChannelLivePreviews());
  }

  CombinedSourceStatus _statusOf(ChatType platform) {
    switch (platform) {
      case ChatType.Twitch:
        final store = this._twitch();
        if (!store.isLoggedIn) return CombinedSourceStatus.needsSetup;
        return switch (store.chatConnection) {
          TwitchChatConnectionState.live => CombinedSourceStatus.connected,
          TwitchChatConnectionState.connecting ||
          TwitchChatConnectionState.reconnecting =>
            CombinedSourceStatus.connecting,
          TwitchChatConnectionState.failed => CombinedSourceStatus.error,
          TwitchChatConnectionState.disconnected =>
            CombinedSourceStatus.offline,
        };
      case ChatType.YouTube:
        final store = this._youTube();
        if (store.authState == YouTubeAuthState.unconfigured) {
          return CombinedSourceStatus.needsSetup;
        }
        if (store.awaitingLiveStream) return CombinedSourceStatus.offline;
        return switch (store.chatConnection) {
          YouTubeChatConnectionState.connected =>
            CombinedSourceStatus.connected,
          YouTubeChatConnectionState.connecting =>
            CombinedSourceStatus.connecting,
          YouTubeChatConnectionState.error => CombinedSourceStatus.error,
          YouTubeChatConnectionState.idle ||
          YouTubeChatConnectionState.offline => CombinedSourceStatus.offline,
        };
      case ChatType.Kick:
        return switch (this._kick().chatConnection) {
          KickChatConnectionState.connected => CombinedSourceStatus.connected,
          KickChatConnectionState.connecting ||
          KickChatConnectionState.reconnecting =>
            CombinedSourceStatus.connecting,
          KickChatConnectionState.error => CombinedSourceStatus.error,
          KickChatConnectionState.idle ||
          KickChatConnectionState.offline => CombinedSourceStatus.offline,
        };
      case ChatType.Owncast:
      case ChatType.Combined:
        return CombinedSourceStatus.offline;
    }
  }

  /// The merged timeline: each active source's visible items, interleaved
  /// by platform timestamp. A platform's own order never changes (undated
  /// items inherit their predecessor's time; ties keep stream order), and
  /// only the newest [kMaxItems] are kept.
  @computed
  List<CombinedItem> get timeline {
    final streams = <List<CombinedItem>>[
      for (final source in this.activeSources)
        if (!source.unavailable)
          switch (source.platform) {
            ChatType.Twitch => this._twitchItems(),
            ChatType.YouTube => this._youTubeItems(),
            ChatType.Kick => this._kickItems(),
            ChatType.Owncast || ChatType.Combined => const <CombinedItem>[],
          },
    ];
    final merged = mergeCombinedStreams(streams);
    final from = this.itemCap.holding ? this._heldFrom.value : null;
    final start = from == null
        ? -1
        : merged.indexWhere((item) => item.key == from);
    final anchored = start > 0 ? merged.sublist(start) : merged;
    final cap = this.itemCap.value;
    return anchored.length > cap
        ? anchored.sublist(anchored.length - cap)
        : anchored;
  }

  List<CombinedItem> _twitchItems() {
    final store = this._twitch();

    /// Notices live in plain lists — this version read is their only
    /// reactivity trigger (same as the Twitch view).
    store.lifecycleVersion;
    DateTime? last;
    return [
      for (final item in store.messagesWithNotices()) ...[
        /// A resume gap boundary sorts right before its catch-up block's
        /// oldest row (same timestamp; stream order keeps it first).
        if (item is ChatMessageEvent &&
            store.resumeGapBoundaries.contains(item.messageId))
          CombinedItem(
            platform: ChatType.Twitch,
            payload: const ChatResumeGapMarker(),
            at: item.receivedAt ?? last,
            key: 'twitch:resume-gap:${item.messageId}',
          ),
        CombinedItem(
          platform: ChatType.Twitch,
          payload: item,
          at: item is ChatMessageEvent
              ? (last = item.receivedAt ?? last)
              : last,
          key: switch (item) {
            final ChatMessageEvent event => 'twitch:${event.messageId}',

            /// Notices by what they are, not by object identity — the
            /// store replaces a notice object on a same-id update, and a
            /// changed key would re-tint the zebra and fake an arrival.
            final ChatNotificationNotice notice =>
              'twitch:notice:${notice.event.messageId}',
            final ChatSystemNotice notice =>
              'twitch:system:${notice.kind.name}:${notice.afterSeq}',
            _ => 'twitch:other:${identityHashCode(item)}',
          },
        ),
      ],
    ];
  }

  List<CombinedItem> _youTubeItems() => [
    for (final message in this._youTube().messages)
      CombinedItem(
        platform: ChatType.YouTube,
        payload: message,
        at: message.publishedAt,
        key: 'youtube:${message.id}',
      ),
  ];

  List<CombinedItem> _kickItems() {
    final store = this._kick();
    DateTime? last;
    return [
      for (final message in store.messages) ...[
        if (store.resumeGapBoundaries.contains(message.id))
          CombinedItem(
            platform: ChatType.Kick,
            payload: const ChatResumeGapMarker(),
            at: message.createdAt ?? last,
            key: 'kick:resume-gap:${message.id}',
          ),
        CombinedItem(
          platform: ChatType.Kick,
          payload: message,
          at: last = message.createdAt ?? last,
          key: 'kick:${message.id}',
        ),
      ],
    ];
  }

  /// The user's last pick of the input's target chip (persisted as
  /// [SettingsKeys.CombinedChatSendTarget]); only honored while that
  /// platform is writable.
  @observable
  ChatType? sendTargetChoice;

  /// Active sources the signed-in accounts may write to, in source order —
  /// what the target chip offers.
  @computed
  List<ChatType> get writableTargets => [
    for (final source in this.activeSources)
      if (!source.unavailable && this._canWrite(source.platform))
        source.platform,
  ];

  bool _canWrite(ChatType platform) => switch (platform) {
    ChatType.Twitch => this._twitch().isLoggedIn && this._twitch().canWriteChat,
    ChatType.YouTube =>
      this._youTube().isSignedInState && this._youTube().canWrite,
    ChatType.Kick => this._kick().isSignedInState && this._kick().canWrite,
    ChatType.Owncast || ChatType.Combined => false,
  };

  /// The platform with a pending reply (Twitch / Kick — YouTube has no
  /// replies), when it is a writable source here.
  @computed
  ChatType? get replyPlatform {
    final writable = this.writableTargets;
    if (writable.contains(ChatType.Twitch) &&
        this._twitch().replyTarget != null) {
      return ChatType.Twitch;
    }
    if (writable.contains(ChatType.Kick) && this._kick().replyTarget != null) {
      return ChatType.Kick;
    }
    return null;
  }

  /// Where the input sends: a pending reply's platform, else the user's
  /// last pick, else the first writable source. Null = nothing writable.
  @computed
  ChatType? get sendTarget {
    final writable = this.writableTargets;
    if (writable.isEmpty) return null;
    final reply = this.replyPlatform;
    if (reply != null) return reply;
    final choice = this.sendTargetChoice;
    if (choice != null && writable.contains(choice)) return choice;
    return writable.first;
  }

  /// The target store's send state (dock spinner / error line).
  @computed
  bool get sendingChat => switch (this.sendTarget) {
    ChatType.Twitch => this._twitch().sendingChat,
    ChatType.YouTube => this._youTube().sendingChat,
    ChatType.Kick => this._kick().sendingChat,
    _ => false,
  };

  @computed
  String? get sendChatError => switch (this.sendTarget) {
    ChatType.Twitch => this._twitch().sendChatError,
    ChatType.YouTube => this._youTube().sendChatError,
    ChatType.Kick => this._kick().sendChatError,
    _ => null,
  };

  /// Pick the target chip's platform (remembered across sessions). A
  /// pending reply elsewhere is dropped — the reply locks its platform.
  @action
  void selectSendTarget(ChatType platform) {
    this._ensureSettingsLoaded();
    if (platform != this.replyPlatform) this.clearReplyTarget();
    this.sendTargetChoice = platform;
    this._writeSettings(
      'Combined chat send target persist failed',
      (box) => box.put(SettingsKeys.CombinedChatSendTarget.name, platform.name),
    );
  }

  /// Reply to a merged-timeline message: its platform's store takes the
  /// target (and sends it along), any other platform's pending reply is
  /// dropped so only one reply strip shows.
  @action
  void setReplyTarget(Object payload) {
    switch (payload) {
      case ChatMessageEvent():
        this._kick().clearReplyTarget();
        this._twitch().setReplyTarget(payload);
      case KickChatMessage():
        this._twitch().clearReplyTarget();
        this._kick().setReplyTarget(payload);
    }
  }

  @action
  void clearReplyTarget() {
    this._twitch().clearReplyTarget();
    this._kick().clearReplyTarget();
  }

  /// Send [text] to [sendTarget] (with its pending reply). Never throws;
  /// failures surface in [sendChatError].
  Future<bool> send(String text) async {
    switch (this.sendTarget) {
      case ChatType.Twitch:
        return this._twitch().sendChatMessage(text);
      case ChatType.YouTube:
        return this._youTube().sendChatMessage(text);
      case ChatType.Kick:
        return this._kick().sendChatMessage(text);
      case ChatType.Owncast:
      case ChatType.Combined:
      case null:
        return false;
    }
  }

  /// Jump from the combined view into [platform]'s own chat, still on the
  /// combo's channel ("↩ Combined" brings the user back). The other
  /// sources stay selected: Twitch / Kick keep running, YouTube pauses.
  @action
  void focus(ChatType platform) {
    if (!this.active) return;
    this.focusedPlatform = platform;
    this._focusSwitch = true;
    this._writeSettings(
      'Combined chat focus persist failed',
      (box) => box.put(SettingsKeys.SelectedChatType.name, platform),
    );
  }

  /// Back from a [focus] jump to the combined view.
  @action
  void returnToCombined() {
    this._writeSettings(
      'Combined chat return persist failed',
      (box) => box.put(SettingsKeys.SelectedChatType.name, ChatType.Combined),
    );
  }

  /// Leave Combined for [platform]'s own chat with the platform stores
  /// put back first ([deactivate]), then switch the chat type. A caller
  /// that selects a channel right after (the mentions sheet's tap) lands
  /// last - switching the type alone lets the chat-type watcher start
  /// the restore later, which would switch the channel back.
  @action
  Future<void> leaveFor(ChatType platform) async {
    this.focusedPlatform = null;
    await this.deactivate();
    this._writeSettings(
      'Combined chat leave persist failed',
      (box) => box.put(SettingsKeys.SelectedChatType.name, platform),
    );
  }

  /// YouTube polls on quota — pause it while the user looks at another
  /// platform. Twitch / Kick connections cost nothing and keep running,
  /// so the combined timeline stays complete for the way back.
  ///
  /// A focus jump onto YouTube resumes it: it may have been paused by an
  /// earlier jump to another platform (the mentions sheet focuses from a
  /// focused view, not only from Combined). Twitch / Kick are never
  /// paused.
  void _pauseBackground({ChatType? except}) {
    if (except == ChatType.YouTube) {
      this._youTube().resumePolling();
      return;
    }
    if (this.activeSources.any((s) => s.platform == ChatType.YouTube)) {
      this._youTube().pausePolling();
    }
  }

  /// Point every source's platform store at the source (remembering the
  /// previous selection once). Idempotent — re-run it when [mySources]
  /// changes while active (a sign-in adds a source live).
  @action
  Future<void> activate() async {
    this._ensureSettingsLoaded();
    this.focusedPlatform = null;
    this._youTube().resumePolling();
    final generation = ++this._generation;
    this.active = true;

    /// A combo channel removed from its platform's list meanwhile comes
    /// back - the platform stores can only show listed channels
    if (this.selectedCombo case final combo?) this._registerSources(combo);
    for (final source in this.activeSources) {
      if (generation != this._generation) return;
      if (source.unavailable) continue;
      await this._select(source);
    }
  }

  /// Put back what each platform store showed before [activate].
  @action
  Future<void> deactivate() async {
    this._ensureSettingsLoaded();
    this.focusedPlatform = null;

    /// Never active since launch: nothing to put back, and no platform
    /// store to touch (touching one creates it).
    if (!this.active && this._restore.isEmpty) return;
    this._youTube().resumePolling();
    final generation = ++this._generation;
    this.active = false;

    /// Each restore point is dropped only once its platform is back. An
    /// [activate] while this loop still awaits stops it, and finds the
    /// platforms not restored yet still remembered — otherwise it would
    /// remember their combo channel as the selection to come back to.
    final restore = Map<ChatType, String?>.of(this._restore);
    for (final entry in restore.entries) {
      if (generation != this._generation) return;
      try {
        switch (entry.key) {
          case ChatType.Twitch:
            await this._twitch().selectChannel(entry.value);
          case ChatType.YouTube:
            await this._youTube().selectChannel(entry.value);
          case ChatType.Kick:
            await this._kick().selectChannel(entry.value);
          case ChatType.Owncast:
          case ChatType.Combined:
            break;
        }
      } catch (e) {
        GeneralHelper.logFailure('Combined chat restore failed', e);
      }
      if (generation != this._generation) return;
      this._restore.remove(entry.key);
      this._persistRestore();
    }
  }

  /// Saved combos changed in settings outside this store (the YouTube
  /// store marking own-channel sources) - re-read them.
  void reloadCombos() {
    if (!this._settingsLoaded) return;
    try {
      final combos = parseCombinedCombos(
        this._settings().get(SettingsKeys.CombinedChatCombos.name),
      );
      runInAction(
        () => this.combos
          ..clear()
          ..addAll(combos),
      );
    } catch (e) {
      GeneralHelper.logFailure('Combined chat combos reload failed', e);
    }
  }

  /// The YouTube channel list dropped [from] in favour of the "You" entry
  /// ([ownYouTubeComboCopies]) - a restore point on it follows.
  void renameYouTubeRestore(String from, String to) {
    this._ensureSettingsLoaded();
    if (this._restore[ChatType.YouTube] != from) return;
    this._restore[ChatType.YouTube] = to;
    this._persistRestore();
  }

  /// Remember [platform]'s pre-combo selection once, durably — a restart
  /// while Combined is active must still restore it later.
  void _remember(ChatType platform, String? selection) {
    if (this._restore.containsKey(platform)) return;
    this._restore[platform] = selection;
    this._persistRestore();
  }

  Future<void> _select(CombinedSource source) async {
    switch (source.platform) {
      case ChatType.Twitch:
        final store = this._twitch();
        this._remember(ChatType.Twitch, store.selectedChannelId);
        await store.selectChannel(source.key);
      case ChatType.YouTube:
        final store = this._youTube();
        this._remember(ChatType.YouTube, store.selectedChannelLabel);
        await store.selectChannel(source.key);
      case ChatType.Kick:
        final store = this._kick();
        this._remember(ChatType.Kick, store.selectedChannelSlug);
        await store.selectChannel(source.key);
      case ChatType.Owncast:
      case ChatType.Combined:
        break;
    }
  }

  /// Switch a platform on/off in "My chats" (persisted). Turning one on
  /// while active selects its own channel right away; turning one off
  /// leaves the store where it is until [deactivate] restores it.
  @action
  Future<void> setPlatformEnabled(ChatType platform, bool enabled) async {
    this._ensureSettingsLoaded();
    if (enabled) {
      this.disabledPlatforms.remove(platform);
    } else {
      this.disabledPlatforms.add(platform);
    }
    this._persistDisabled();
    if (enabled && this.active && this.selectedCombo == null) {
      for (final source in this.mySources) {
        if (source.platform == platform) await this._select(source);
      }
    }
  }

  /// Show [comboId] ("My chats" or a saved combo). While active the new
  /// sources are selected right away; the restore point stays the one
  /// taken when Combined was entered.
  @action
  Future<void> selectCombo(String comboId) async {
    this._ensureSettingsLoaded();
    if (comboId != kMyChatsComboId &&
        !this.combos.any((combo) => combo.id == comboId)) {
      comboId = kMyChatsComboId;
    }
    if (comboId == this.selectedComboId) return;
    this.selectedComboId = comboId;
    this._persistSelectedCombo();
    final combo = this.selectedCombo;
    if (combo != null) this._registerSources(combo);
    if (this.active) await this.activate();
  }

  /// Create or update a combo (matched by id) and show it. Its sources
  /// are added to their platform's own channel list first — the platform
  /// stores can only show channels they list.
  @action
  Future<void> saveCombo(CombinedCombo combo) async {
    this._ensureSettingsLoaded();
    final index = this.combos.indexWhere((c) => c.id == combo.id);
    if (index >= 0) {
      this.combos[index] = combo;
    } else {
      this.combos.add(combo);
    }
    this._persistCombos();
    this._registerSources(combo);
    if (this.selectedComboId == combo.id) {
      if (this.active) await this.activate();
    } else {
      await this.selectCombo(combo.id);
    }
  }

  /// Drop a saved combo; showing it falls back to "My chats". The
  /// channels stay in the platform lists (the user may use them there).
  @action
  Future<void> deleteCombo(String comboId) async {
    this._ensureSettingsLoaded();
    this.combos.removeWhere((combo) => combo.id == comboId);
    this._persistCombos();
    if (this.selectedComboId == comboId) {
      await this.selectCombo(kMyChatsComboId);
    }
  }

  /// Put every source of [combo] into its platform's channel list
  /// (idempotent; a YouTube entry deleted meanwhile is re-created).
  void _registerSources(CombinedCombo combo) {
    try {
      if (combo.twitch case final ref?) this._twitch().ensureChannel(ref);
      final box = this._settings();
      final ownYouTube = combo.youTube == null
          ? null
          : this._youTube().ownChannel;
      if (combo.youTube case final source?
          when !source.own && !isOwnYouTubeComboSource(source, ownYouTube)) {
        final entries = Map<String, String>.from(
          box.get(
            SettingsKeys.YouTubeUsernames.name,
            defaultValue: <String, String>{},
          ),
        );
        if (entries[source.label] != source.value) {
          entries[source.label] = source.value;
          this._writeSettings(
            'Combined chat source registration failed',
            (box) => box.put(SettingsKeys.YouTubeUsernames.name, entries),
          );
          this._youTube().reloadChannels();
        }
      }
      if (combo.kickSlug case final slug?) {
        final kick = this._kick();
        if (!kick.isOwnChannel(slug)) {
          final slugs = List<String>.from(
            box.get(SettingsKeys.KickUsernames.name, defaultValue: <String>[]),
          );
          if (!slugs.contains(slug)) {
            slugs.add(slug);
            this._writeSettings(
              'Combined chat source registration failed',
              (box) => box.put(SettingsKeys.KickUsernames.name, slugs),
            );
            kick.reloadChannels();
          }
        }
      }
    } catch (e) {
      GeneralHelper.logFailure('Combined chat source registration failed', e);
    }
  }

  void _ensureSettingsLoaded() {
    if (this._settingsLoaded) return;
    this._settingsLoaded = true;
    try {
      final box = this._settings();
      this.combos.addAll(
        parseCombinedCombos(box.get(SettingsKeys.CombinedChatCombos.name)),
      );
      final selected = box.get(SettingsKeys.SelectedCombinedCombo.name);
      if (selected is String &&
          this.combos.any((combo) => combo.id == selected)) {
        this.selectedComboId = selected;
      }
    } catch (e) {
      GeneralHelper.logFailure('Combined chat combos load failed', e);
    }
    try {
      /// Restore point of a session that ended while Combined was active
      /// (map of `ChatType.name` → selection, null = the store's default).
      final restore = this._settings().get(
        SettingsKeys.CombinedChatRestore.name,
      );
      if (restore is Map) {
        for (final type in ChatType.values) {
          if (restore.containsKey(type.name)) {
            final value = restore[type.name];
            this._restore[type] = value is String ? value : null;
          }
        }
      }
    } catch (e) {
      GeneralHelper.logFailure('Combined chat restore load failed', e);
    }
    try {
      final target = this._settings().get(
        SettingsKeys.CombinedChatSendTarget.name,
      );
      for (final type in ChatType.values) {
        if (type.name == target) this.sendTargetChoice = type;
      }
    } catch (e) {
      GeneralHelper.logFailure('Combined chat send target load failed', e);
    }
    try {
      final raw = this._settings().get(
        SettingsKeys.MyChatsDisabledPlatforms.name,
      );
      if (raw is List) {
        for (final name in raw) {
          for (final type in ChatType.values) {
            if (type.name == name) this.disabledPlatforms.add(type);
          }
        }
      }
    } catch (e) {
      GeneralHelper.logFailure('Combined chat settings load failed', e);
    }
  }

  /// One settings write. Hive's `put` / `delete` hand back a future that
  /// can reject after the in-memory update (disk full, box closed during
  /// a wipe); a sync `try` never sees that, so the future is awaited here
  /// and any failure lands in Settings → Logs instead of going unhandled.
  void _writeSettings(String what, Future<void> Function(Box box) write) {
    unawaited(() async {
      try {
        await write(this._settings());
      } catch (e) {
        GeneralHelper.logFailure(what, e);
      }
    }());
  }

  void _persistRestore() {
    final restore = {
      for (final entry in this._restore.entries) entry.key.name: entry.value,
    };
    this._writeSettings(
      'Combined chat restore persist failed',
      (box) => restore.isEmpty
          ? box.delete(SettingsKeys.CombinedChatRestore.name)
          : box.put(SettingsKeys.CombinedChatRestore.name, restore),
    );
  }

  void _persistCombos() {
    final combos = [for (final combo in this.combos) combo.toJson()];
    this._writeSettings(
      'Combined chat combos persist failed',
      (box) => box.put(SettingsKeys.CombinedChatCombos.name, combos),
    );
  }

  void _persistSelectedCombo() {
    final selected = this.selectedComboId;
    this._writeSettings(
      'Combined chat combo selection persist failed',
      (box) => box.put(SettingsKeys.SelectedCombinedCombo.name, selected),
    );
  }

  void _persistDisabled() {
    final disabled = [for (final type in this.disabledPlatforms) type.name];
    this._writeSettings(
      'Combined chat settings persist failed',
      (box) => box.put(SettingsKeys.MyChatsDisabledPlatforms.name, disabled),
    );
  }
}

/// Stable k-way merge of per-platform streams by [CombinedItem.at]. Each
/// stream stays in its own order: an item never overtakes an earlier item
/// of its own stream, even with skewed or missing timestamps; on equal
/// times the earlier stream in [streams] goes first.
List<CombinedItem> mergeCombinedStreams(List<List<CombinedItem>> streams) {
  final cursors = List<int>.filled(streams.length, 0);
  final total = streams.fold<int>(0, (sum, stream) => sum + stream.length);
  final merged = <CombinedItem>[];
  while (merged.length < total) {
    int? pick;
    for (var i = 0; i < streams.length; i++) {
      if (cursors[i] >= streams[i].length) continue;
      if (pick == null) {
        pick = i;
        continue;
      }
      final candidate = streams[i][cursors[i]].at;
      final best = streams[pick][cursors[pick]].at;

      /// Undated heads go first: they belong right after whatever their
      /// stream emitted last.
      if (candidate == null && best != null) {
        pick = i;
      } else if (candidate != null &&
          best != null &&
          candidate.isBefore(best)) {
        pick = i;
      }
    }
    merged.add(streams[pick!][cursors[pick]++]);
  }
  return merged;
}
