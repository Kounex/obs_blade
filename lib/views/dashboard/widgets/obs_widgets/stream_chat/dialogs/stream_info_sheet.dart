import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:get_it/get_it.dart';
import 'package:mobx/mobx.dart';

import '../../../../../../models/enums/chat_type.dart';
import '../../../../../../shared/design/design.dart';
import '../../../../../../stores/views/combined_chat.dart';
import '../../../../../../stores/views/kick_chat.dart';
import '../../../../../../stores/views/twitch_chat.dart';
import '../../../../../../stores/views/youtube_chat.dart';
import '../../../../../../utils/modal_handler.dart';
import '../../../../../../utils/stream_info/obs_chapter_port.dart';
import '../../../../../../utils/stream_info/stream_info_backend.dart';
import '../../../../../../utils/stream_info/stream_info_controller.dart';
import '../../../../../../utils/stream_info/stream_title_all.dart';
import '../../../../../../utils/stream_info/stream_title_history.dart';
import '../../../../../../utils/stream_info/twitch_raid_controller.dart';
import '../native_chat_chrome.dart';
import 'combined_channel_mod_sheet.dart' show CombinedPlatformTab;
import 'stream_info_all_panel.dart';
import 'stream_info_panel.dart';

/// Platforms with a stream info sheet: title / category (+ Twitch
/// markers and raids); YouTube the current broadcast's title,
/// description, tags and video category (`videos.update` round trip - see
/// `docs/youtube-native-chat-audit.md`).
const Set<ChatType> kStreamInfoPlatforms = {
  ChatType.Twitch,
  ChatType.Kick,
  ChatType.YouTube,
};

/// The platforms whose stream info the user can open from [chatType]'s
/// chat: their own channel on each platform they're signed in to - in
/// Combined, the combo's own sources (one tab each). Reads the platform
/// stores' observable sign-in state (call inside an `Observer`).
List<ChatType> streamInfoPlatformsFor(ChatType chatType) {
  final getIt = GetIt.instance;
  bool twitch() =>
      getIt.isRegistered<TwitchChatStore>() &&
      getIt<TwitchChatStore>().isLoggedIn;
  bool kick() =>
      getIt.isRegistered<KickChatStore>() &&
      getIt<KickChatStore>().isSignedInState;

  /// Signed in with a channel (a channel-less Google account has no
  /// stream to title)
  YouTubeChatStore? youTube() {
    if (!getIt.isRegistered<YouTubeChatStore>()) return null;
    final store = getIt<YouTubeChatStore>();
    return store.isSignedInState && store.ownChannel != null ? store : null;
  }

  switch (chatType) {
    case ChatType.Twitch:
      return twitch() ? const [ChatType.Twitch] : const [];
    case ChatType.Kick:
      return kick() ? const [ChatType.Kick] : const [];
    case ChatType.YouTube:
      return youTube() != null ? const [ChatType.YouTube] : const [];
    case ChatType.Combined:
      if (!getIt.isRegistered<CombinedChatStore>()) return const [];
      return [
        for (final source in getIt<CombinedChatStore>().activeSources)
          if (!source.unavailable &&
              switch (source.platform) {
                /// The own Twitch channel is the source without a key
                ChatType.Twitch => source.key == null && twitch(),
                ChatType.Kick =>
                  kick() && getIt<KickChatStore>().isOwnChannel(source.key),

                /// The own channel is the "You" entry
                ChatType.YouTube =>
                  youTube()?.isOwnChannel(source.key) ?? false,
                _ => false,
              })
            source.platform,
      ];
    case ChatType.Owncast:
      return const [];
  }
}

/// Opens the stream info sheet over [context] (the chat view) for
/// [platforms] (one tab each when more than one, after an "All" tab),
/// starting on [initial] - the "All" tab when it's null or
/// [ChatType.Combined]. With [back] the header gets a back chevron that
/// pops with it (the options run reopens where it came from). [backends]
/// / [obs] replace the live ones (tests, widget shots).
Future<T?> showStreamInfoSheet<T>(
  BuildContext context, {
  required List<ChatType> platforms,
  ChatType? initial,
  T? back,
  Map<ChatType, StreamInfoBackend>? backends,
  ObsChapterPort? obs,
  TwitchRaidController? raid,
}) => ModalHandler.showBaseBottomSheet<T>(
  context: context,
  height: BaseSheetHeight.tall,
  builder: (sheet) => StreamInfoSheet(
    platforms: platforms,
    initial: initial,
    hostContext: context,
    backends: backends,
    obs: obs,
    raid: raid,
    onBack: back == null ? null : () => Navigator.of(sheet).pop(back),
  ),
);

/// Title, category and (Twitch) markers of the user's own channel - one
/// tab per platform in [platforms], with an "All" tab first when there
/// are several (one title for every platform). The sheet owns one
/// [StreamInfoController] per platform for its lifetime, each following
/// its platform's session; every tab works on them, so switching tabs
/// keeps an edit in progress and the "All" tab's save shows on the
/// platform tabs.
class StreamInfoSheet extends StatefulWidget {
  final List<ChatType> platforms;

  /// The tab to open on: a platform, or the "All" tab (null /
  /// [ChatType.Combined]) when there are several
  final ChatType? initial;

  /// The chat view - sign-in sheets open there once this one is gone
  final BuildContext? hostContext;

  /// Back chevron in the header (options run)
  final VoidCallback? onBack;

  final Map<ChatType, StreamInfoBackend>? backends;

  /// OBS for the marker's chapter (the live session when null)
  final ObsChapterPort? obs;

  /// The Twitch tab's raid state (the app's [TwitchRaidController] when
  /// null and registered)
  final TwitchRaidController? raid;

  /// Where saved titles are recorded (the settings box's when null)
  final StreamTitleHistory? titleHistory;

  const StreamInfoSheet({
    super.key,
    required this.platforms,
    this.initial,
    this.hostContext,
    this.onBack,
    this.backends,
    this.obs,
    this.raid,
    this.titleHistory,
  });

  @override
  State<StreamInfoSheet> createState() => _StreamInfoSheetState();
}

class _StreamInfoSheetState extends State<StreamInfoSheet> {
  /// A platform, or [ChatType.Combined] for the "All" tab
  late ChatType? _selected = this.widget.initial;

  /// One backend per platform for the sheet's lifetime (a tab switch
  /// doesn't reload)
  final Map<ChatType, StreamInfoBackend> _backends = {};

  /// One controller per platform, each following its session through
  /// its reaction - created once, disposed with the sheet
  final Map<ChatType, StreamInfoController> _controllers = {};
  final List<ReactionDisposer> _sessionReactions = [];

  /// The "All" tab's state over [_allFor]'s controllers (several
  /// platforms only)
  StreamTitleAllController? _all;
  List<ChatType> _allFor = const [];

  StreamInfoBackend _backendFor(ChatType platform) =>
      this._backends[platform] ??=
          this.widget.backends?[platform] ??
          switch (platform) {
            ChatType.Kick => KickStreamInfoBackend(
              GetIt.instance<KickChatStore>(),
            ),
            ChatType.YouTube => YouTubeStreamInfoBackend(
              GetIt.instance<YouTubeChatStore>(),
            ),
            _ => TwitchStreamInfoBackend(GetIt.instance<TwitchChatStore>()),
          };

  TwitchRaidController? get _raid =>
      this.widget.raid ??
      (GetIt.instance.isRegistered<TwitchRaidController>()
          ? GetIt.instance<TwitchRaidController>()
          : null);

  List<ChatType> get _platforms => [
    for (final platform in this.widget.platforms)
      if (kStreamInfoPlatforms.contains(platform)) platform,
  ];

  @override
  void initState() {
    super.initState();
    this._ensureControllers();
  }

  @override
  void didUpdateWidget(StreamInfoSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    this._ensureControllers();
  }

  /// A controller for every platform shown (kept when a platform goes),
  /// and the "All" tab's state for the current set. Outside build: a new
  /// controller's first sync notifies at once.
  void _ensureControllers() {
    final platforms = this._platforms;
    for (final platform in platforms) {
      if (this._controllers.containsKey(platform)) continue;
      final backend = this._backendFor(platform);
      final controller = StreamInfoController(
        backend,
        obs: this.widget.obs,
        titleHistory: this.widget.titleHistory,
      );
      this._controllers[platform] = controller;

      /// The scope getters are plain reads of the stored token; the
      /// session key / access read the store's observable auth state, so
      /// a sign-in / sign-out / scope upgrade with the sheet open re-runs
      /// this - on whichever tab is showing
      this._sessionReactions.add(
        reaction<String>(
          (_) => '${backend.sessionKey}|${backend.access.name}',
          (_) => controller.syncSession(),
          fireImmediately: true,
        ),
      );
    }
    if (platforms.length < 2) {
      this._all?.dispose();
      this
        .._all = null
        .._allFor = const [];
    } else if (!listEquals(platforms, this._allFor)) {
      this._all?.dispose();
      this
        .._all = StreamTitleAllController([
          for (final platform in platforms) this._controllers[platform]!,
        ])
        .._allFor = platforms;
    }
  }

  @override
  void dispose() {
    this._all?.dispose();
    for (final dispose in this._sessionReactions) {
      dispose();
    }
    for (final controller in this._controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final platforms = this._platforms;
    final all = this._all;

    /// A platform tab, or [ChatType.Combined] for "All"
    final ChatType? selected = platforms.isEmpty
        ? null
        : platforms.contains(this._selected)
        ? this._selected
        : all != null
        ? ChatType.Combined
        : platforms.first;
    final title = Text('Stream info', style: baseSheetTitleStyle(context));

    /// "All" is short - the platform names get the room
    Widget tab(ChatType platform, String label) => Expanded(
      flex: platform == ChatType.Combined ? 2 : 3,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs / 2),
        child: CombinedPlatformTab(
          keyPrefix: 'stream-info-tab',
          platform: platform,
          label: label,
          selected: platform == selected,
          onTap: () => this.setState(() => this._selected = platform),
        ),
      ),
    );
    return BaseSheetScaffold(
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (this.widget.onBack != null)
            BaseSheetBackTitle(title: 'Stream info', onBack: this.widget.onBack)
          else
            title,
          if (all != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                tab(ChatType.Combined, 'All'),
                for (final platform in platforms) tab(platform, platform.text),
              ],
            ),
          ],
        ],
      ),
      body: selected == null
          ? Text(
              'Sign in to Twitch, Kick or YouTube to edit your stream info '
              'here.',
              style: Theme.of(context).textTheme.bodyMedium,
            )
          /// Offstage keeps every tab's panel (its state, an edit in
          /// progress) without taking space
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (all != null)
                  Offstage(
                    offstage: selected != ChatType.Combined,
                    child: StreamInfoAllPanel(
                      key: const ValueKey('stream-info-panel-all'),
                      controller: all,
                      onOpenTab: (platform) =>
                          this.setState(() => this._selected = platform),
                    ),
                  ),
                for (final platform in platforms)
                  Offstage(
                    offstage: platform != selected,
                    child: StreamInfoPanel(
                      key: ValueKey('stream-info-panel-${platform.name}'),
                      controller: this._controllers[platform]!,
                      hostContext: this.widget.hostContext,
                      raid: platform == ChatType.Twitch ? this._raid : null,
                    ),
                  ),
              ],
            ),
    );
  }
}

/// "Stream info…" row for the channel mod panels: shown on the user's
/// own channel only. Pops the mod sheet and opens the stream info sheet
/// on [hostContext] for [chatType]'s platforms, starting on [platform].
class StreamInfoEntryRow extends StatelessWidget {
  final ChatType chatType;
  final ChatType platform;
  final BuildContext? hostContext;

  const StreamInfoEntryRow({
    super.key,
    required this.chatType,
    required this.platform,
    required this.hostContext,
  });

  @override
  Widget build(BuildContext context) => Observer(
    builder: (context) {
      final platforms = streamInfoPlatformsFor(this.chatType);
      if (!platforms.contains(this.platform)) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: AppSpacing.sm),
        child: StreamInfoActionRow(
          key: Key('stream-info-entry-${this.platform.name}'),
          platform: this.platform,
          onTap: () {
            final host = this.hostContext ?? context;
            Navigator.of(context).pop();
            showStreamInfoSheet<void>(
              host,
              platforms: platforms,
              initial: this.platform,
            );
          },
        ),
      );
    },
  );
}
