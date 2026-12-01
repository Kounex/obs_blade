import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:get_it/get_it.dart';

import '../../../../../../models/enums/chat_type.dart';
import '../../../../../../shared/design/design.dart';
import '../../../../../../stores/views/combined_chat.dart';
import '../../../../../../stores/views/kick_chat.dart';
import '../../../../../../stores/views/twitch_chat.dart';
import '../../../../../../stores/views/youtube_chat.dart';
import '../../../../../../utils/modal_handler.dart';
import '../../../../../../utils/stream_info/obs_chapter_port.dart';
import '../../../../../../utils/stream_info/stream_info_backend.dart';
import '../../../../../../utils/stream_info/twitch_raid_controller.dart';
import '../native_chat_chrome.dart';
import 'combined_channel_mod_sheet.dart' show CombinedPlatformTab;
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
/// [platforms] (one tab each when more than one), starting on [initial].
/// With [back] the header gets a back chevron that pops with it (the
/// options run reopens where it came from). [backends] / [obs] replace
/// the live ones (tests, widget shots).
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
/// tab per platform in [platforms]. Each tab is a [StreamInfoPanel] with
/// its own state; switching tabs keeps it (each panel stays alive).
class StreamInfoSheet extends StatefulWidget {
  final List<ChatType> platforms;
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

  const StreamInfoSheet({
    super.key,
    required this.platforms,
    this.initial,
    this.hostContext,
    this.onBack,
    this.backends,
    this.obs,
    this.raid,
  });

  @override
  State<StreamInfoSheet> createState() => _StreamInfoSheetState();
}

class _StreamInfoSheetState extends State<StreamInfoSheet> {
  late ChatType? _selected = this.widget.initial;

  /// One backend per platform for the sheet's lifetime (a tab switch
  /// doesn't reload)
  final Map<ChatType, StreamInfoBackend> _backends = {};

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

  @override
  Widget build(BuildContext context) {
    final platforms = [
      for (final platform in this.widget.platforms)
        if (kStreamInfoPlatforms.contains(platform)) platform,
    ];
    final selected = platforms.contains(this._selected)
        ? this._selected!
        : platforms.firstOrNull;
    final title = Text('Stream info', style: baseSheetTitleStyle(context));
    return BaseSheetScaffold(
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (this.widget.onBack != null)
            BaseSheetBackTitle(title: 'Stream info', onBack: this.widget.onBack)
          else
            title,
          if (platforms.length > 1) ...[
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                for (final platform in platforms)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.xs / 2,
                      ),
                      child: CombinedPlatformTab(
                        keyPrefix: 'stream-info-tab',
                        platform: platform,
                        label: platform.text,
                        selected: platform == selected,
                        onTap: () =>
                            this.setState(() => this._selected = platform),
                      ),
                    ),
                  ),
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
                for (final platform in platforms)
                  Offstage(
                    offstage: platform != selected,
                    child: StreamInfoPanel(
                      key: ValueKey('stream-info-panel-${platform.name}'),
                      backend: this._backendFor(platform),
                      hostContext: this.widget.hostContext,
                      obs: this.widget.obs,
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
