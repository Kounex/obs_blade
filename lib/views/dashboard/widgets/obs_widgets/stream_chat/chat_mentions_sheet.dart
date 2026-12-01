import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';

import '../../../../../models/enums/chat_engine.dart';
import '../../../../../models/enums/chat_type.dart';
import '../../../../../shared/design/design.dart';
import '../../../../../shared/dialogs/confirmation.dart';
import '../../../../../shared/general/base/sheet.dart';
import '../../../../../stores/views/chat_mentions.dart';
import '../../../../../stores/views/combined_chat.dart';
import '../../../../../stores/views/kick_chat.dart';
import '../../../../../stores/views/third_party_emotes.dart';
import '../../../../../stores/views/twitch_chat.dart';
import '../../../../../stores/views/youtube_chat.dart';
import '../../../../../types/classes/kick/kick_chat_message.dart';
import '../../../../../types/classes/twitch/eventsub/channel_chat_message.dart';
import '../../../../../types/classes/youtube/youtube_chat_message.dart';
import '../../../../../types/enums/hive_keys.dart';
import '../../../../../types/enums/settings_keys.dart';
import '../../../../../utils/get_it_helper.dart';
import '../../../../../utils/modal_handler.dart';
import 'chat_row_context.dart';
import 'chat_tombstone.dart';
import 'dialogs/kick_mod_action_sheet.dart';
import 'dialogs/mod_action_sheet.dart';
import 'dialogs/youtube_mod_action_sheet.dart';
import 'kick_chat_message_row.dart';
import 'native_chat_options_sheet.dart';
import 'native_combined_chat_view.dart' show CombinedPlatformBadge;
import 'twitch_chat_message_row.dart';
import 'youtube_chat_message_row.dart';

/// What the sheet lists: everything, only mentions of your name, or only
/// keyword / highlighted-user matches.
enum ChatMentionFilter {
  all('All'),
  mentions('Mentions'),
  highlights('Highlights');

  final String label;

  const ChatMentionFilter(this.label);

  bool accepts(ChatMention row) => switch (this) {
    ChatMentionFilter.all => true,
    ChatMentionFilter.mentions => row.mention,
    ChatMentionFilter.highlights => row.highlight,
  };
}

/// Opens [ChatMentionsSheet] over [context] (the chat bar). Opening reads
/// everything ([ChatMentionsStore.markRead]) - and closing too: what
/// arrived while the sheet was open was in front of the user.
Future<void> showChatMentionsSheet(BuildContext context) async {
  final store = GetIt.instance<ChatMentionsStore>();
  store.markRead();
  await ModalHandler.showBaseBottomSheet<void>(
    context: context,
    height: BaseSheetHeight.tall,
    builder: (sheet) => ChatMentionsSheet(hostContext: context),
  );
  store.markRead();
}

/// Show [mention]'s room and ask its timeline to scroll to the message
/// (the sheet's row tap) - [showChatMessageRoom].
Future<void> showChatMentionRoom(ChatMention mention, {Box? settingsBox}) =>
    showChatMessageRoom(
      platform: mention.platform,
      room: mention.room,
      messageId: mention.messageId,
      settingsBox: settingsBox,
    );

/// Show [platform]'s [room] and ask its timeline to scroll to
/// [messageId] (a mentions row, a chat search result still buffered).
/// In Combined: a combined source's message focuses its platform
/// ([CombinedChatStore.focus] - the combo stays, "↩ Combined" leads
/// back); any other room leaves Combined first
/// ([CombinedChatStore.leaveFor], so the restore can't switch the room
/// back). Elsewhere it switches the chat type and the channel.
/// Never touches the saved chat engine - [chatMentionNeedsNativeEngine]
/// says when the caller has to ask first ([confirmNativeChatEngine]).
Future<void> showChatMessageRoom({
  required ChatType platform,
  required String room,
  required String messageId,
  Box? settingsBox,
}) async {
  final getIt = GetIt.instance;
  final box = settingsBox ?? Hive.box(HiveKeys.Settings.name);
  final combined = lazySingletonCreated<CombinedChatStore>()
      ? getIt<CombinedChatStore>()
      : null;

  if (combined != null && combined.active) {
    if (_inCombinedSources(combined, platform, room)) {
      if (box.get(SettingsKeys.SelectedChatType.name) != platform) {
        combined.focus(platform);
      }
    } else {
      await combined.leaveFor(platform);
    }
  } else if (box.get(SettingsKeys.SelectedChatType.name) != platform) {
    await box.put(SettingsKeys.SelectedChatType.name, platform);
  }

  /// Request first: a Twitch switch awaits its EventSub move, the
  /// timeline picks the request up once the room's rows are back
  getIt<ChatMentionsStore>().requestJumpTo(
    platform: platform,
    room: room,
    messageId: messageId,
  );
  await _selectRoom(platform, room);
}

/// Chats on WebView (only possible from Combined, which is native-only):
/// ask before the engine switch - a tap never changes the saved engine
/// on its own. True when the chat may go on to [platform] (native
/// already, or the user said yes and it is saved now); Cancel keeps
/// everything as it is.
Future<bool> confirmNativeChatEngine(
  BuildContext context,
  ChatType platform,
) async {
  if (!chatMentionNeedsNativeEngine()) return true;
  var open = false;
  await ModalHandler.showBaseDialog<void>(
    context: context,
    barrierDismissible: true,
    dialogWidget: ConfirmationDialog(
      title: 'Open in native chat?',
      body:
          'Your chats are set to WebView, which can\'t show this message. '
          'Switch to the native chat to open it in '
          '${platform.text}? You can switch back with the '
          'WebView / Native switch in the chat bar.',
      noText: 'Cancel',
      okText: 'Open in native chat',
      onOk: (_) => open = true,
    ),
  );
  if (!open) return false;
  await Hive.box(
    HiveKeys.Settings.name,
  ).put(SettingsKeys.SelectedChatEngine.name, ChatEngine.native);
  return true;
}

/// Whether showing a mention lands on a WebView chat: the engine switch
/// is global and only Combined (native-only) shows the @ tile while it is
/// on WebView - a tap there lands in a platform's chat, which would be the
/// WebView, unable to show the message.
bool chatMentionNeedsNativeEngine({Box? settingsBox}) =>
    (settingsBox ?? Hive.box(HiveKeys.Settings.name)).get(
      SettingsKeys.SelectedChatEngine.name,
      defaultValue: ChatEngine.webView,
    ) !=
    ChatEngine.native;

bool _inCombinedSources(
  CombinedChatStore combined,
  ChatType platform,
  String room,
) {
  final twitchUser = lazySingletonCreated<TwitchChatStore>()
      ? GetIt.instance<TwitchChatStore>().user?.id
      : null;
  return combined.activeSources.any(
    (source) =>
        !source.unavailable &&
        source.platform == platform &&
        (source.platform == ChatType.Twitch
                ? (source.key ?? twitchUser)
                : source.key) ==
            room,
  );
}

Future<void> _selectRoom(ChatType platform, String room) async {
  final getIt = GetIt.instance;
  switch (platform) {
    case ChatType.Twitch:
      final store = getIt<TwitchChatStore>();

      /// The own channel is selected as null, not by its id
      await store.selectChannel(room == store.user?.id ? null : room);
    case ChatType.Kick:
      await getIt<KickChatStore>().selectChannel(room);
    case ChatType.YouTube:
      await getIt<YouTubeChatStore>().selectChannel(room);
    case ChatType.Owncast:
    case ChatType.Combined:
      break;
  }
}

/// Mentions & highlights across every room the native chats buffer
/// ([ChatMentionsStore]), newest first: each row drawn by its platform's
/// own row widget with its own room ([ChatRowContext] for that channel),
/// under a line naming the platform, the channel and the time. Tap: that
/// room in the chat, scrolled to the message ([showChatMentionRoom]);
/// long press: the platform's message sheet - the mod sheet only in the
/// room the platform shows (its mod actions act there), else Copy.
class ChatMentionsSheet extends StatefulWidget {
  /// The chat the sheet was opened over - the options sheet opens there.
  final BuildContext hostContext;

  const ChatMentionsSheet({super.key, required this.hostContext});

  @override
  State<ChatMentionsSheet> createState() => _ChatMentionsSheetState();
}

class _ChatMentionsSheetState extends State<ChatMentionsSheet> {
  ChatMentionFilter _filter = ChatMentionFilter.all;

  /// Null: every platform.
  ChatType? _platform;

  /// Row under an open long-press sheet (hold wash).
  String? _actionKey;

  ChatMentionsStore get _store => GetIt.instance<ChatMentionsStore>();

  /// Chats on WebView (only possible from Combined): ask before the
  /// engine switch - a tap never changes the saved engine on its own.
  /// Cancel keeps everything as it is.
  Future<void> _open(ChatMention mention) async {
    if (!await confirmNativeChatEngine(this.context, mention.platform)) return;
    if (!this.mounted) return;
    Navigator.of(this.context).pop();
    await showChatMentionRoom(mention);
  }

  void _openOptions() {
    final settings = Hive.box(HiveKeys.Settings.name);
    final ChatType chatType = settings.get(
      SettingsKeys.SelectedChatType.name,
      defaultValue: ChatType.Twitch,
    );
    final host = this.widget.hostContext;
    Navigator.of(this.context).pop();
    if (host.mounted) {
      showNativeChatOptionsSheet(host, chatType: chatType, highlights: true);
    }
  }

  Future<void> _openActions(ChatMention mention, ChatRowContext room) async {
    this.setState(() => this._actionKey = mention.key);
    try {
      switch (mention.message) {
        case final ChatMessageEvent event when room.canModerate:
          await showModActionSheet(this.context, event);
        case final KickChatMessage message when room.canModerate:
          await showKickModActionSheet(this.context, message);
        case final YouTubeChatMessage message when room.canModerate:
          await showYouTubeModActionSheet(this.context, message);
        case final ChatMessageEvent event:
          await showMessageActionSheet(
            this.context,
            authorName: event.chatterUserName,
            messageText: event.message.text,
            userListName: event.chatterUserLogin,
          );
        case final KickChatMessage message:
          await showMessageActionSheet(
            this.context,
            authorName: message.authorName,
            messageText: message.content,
          );
        case final YouTubeChatMessage message:
          await showMessageActionSheet(
            this.context,
            authorName: message.authorName ?? 'Unknown',
            messageText:
                message.snippet.textMessageDetails?.messageText ??
                message.displayText ??
                '',
          );
      }
    } finally {
      if (this.mounted) this.setState(() => this._actionKey = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Observer(
      builder: (context) {
        final all = this._store.mentions;
        final platforms = {for (final row in all) row.platform};
        final platform = platforms.contains(this._platform)
            ? this._platform
            : null;
        final rows = [
          for (final row in all)
            if (this._filter.accepts(row) &&
                (platform == null || row.platform == platform))
              row,
        ];

        /// One room per (platform, channel) shown, built here in the
        /// [Observer] body - not in the lazy item builder, which it
        /// doesn't track: Twitch live deletes / clears only reach the rows
        /// through the room's lifecycle version
        final rooms = <String, ChatRowContext?>{};
        for (final row in rows) {
          rooms.putIfAbsent(
            '${row.platform.name}|${row.room}',
            () => ChatRowContext.forPlatform(row.platform, channel: row.room),
          );
        }

        /// Rows resolve third-party emote tokens at build time - this read
        /// redraws them when a catalog lands (same as the timelines)
        if (GetIt.instance.isRegistered<ThirdPartyEmoteStore>()) {
          GetIt.instance<ThirdPartyEmoteStore>().catalogVersion;
        }

        return BaseSheetScaffold(
          bodyIsScrollable: true,
          header: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Mentions & highlights',
                style: baseSheetTitleStyle(context),
              ),

              /// Filters only once there is something to filter
              if (all.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.sm),
                SizedBox(
                  width: double.infinity,
                  child: CupertinoSlidingSegmentedControl<ChatMentionFilter>(
                    key: const Key('chat-mentions-filter'),
                    groupValue: this._filter,
                    children: {
                      for (final filter in ChatMentionFilter.values)
                        filter: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: AppSpacing.xs,
                          ),
                          child: Text(
                            filter.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    },
                    onValueChanged: (filter) {
                      if (filter == null) return;
                      this.setState(() => this._filter = filter);
                    },
                  ),
                ),
              ],
              if (platforms.length > 1)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: _PlatformFilter(
                    platforms: [
                      for (final type in const [
                        ChatType.Twitch,
                        ChatType.YouTube,
                        ChatType.Kick,
                      ])
                        if (platforms.contains(type)) type,
                    ],
                    selected: platform,
                    onSelected: (type) =>
                        this.setState(() => this._platform = type),
                  ),
                ),
            ],
          ),
          body: rows.isEmpty
              ? SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.md,
                    AppSpacing.lg,
                    AppSpacing.lg,
                  ),
                  child: this._empty(context, anyRows: all.isNotEmpty),
                )
              : this._list(context, rows, rooms),
        );
      },
    );
  }

  Widget _list(
    BuildContext context,
    List<ChatMention> rows,
    Map<String, ChatRowContext?> rooms,
  ) {
    final settingsBox = Hive.box(HiveKeys.Settings.name);
    ChatRowContext? roomOf(ChatMention row) =>
        rooms['${row.platform.name}|${row.room}'];
    return ListView.separated(
      key: const Key('chat-mentions-list'),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.xs,
        AppSpacing.lg,
        AppSpacing.lg,
      ),
      itemCount: rows.length,
      separatorBuilder: (context, index) => Divider(
        height: AppSpacing.md,
        thickness: 0.5,
        color: Theme.of(context).dividerColor.withValues(alpha: 0.35),
      ),
      itemBuilder: (context, index) {
        final row = rows[index];
        final room = roomOf(row);
        if (room == null) return const SizedBox.shrink();
        return _MentionTile(
          key: ValueKey(row.key),
          mention: row,
          room: room,
          roomName:
              this._store.sourceFor(row.platform)?.roomName(row.room) ??
              row.platform.text,
          settingsBox: settingsBox,
          highlighted: this._actionKey == row.key,
          onTap: () => this._open(row),
          onLongPress: () => this._openActions(row, room),
        );
      },
    );
  }

  Widget _empty(BuildContext context, {required bool anyRows}) {
    final textColors =
        Theme.of(context).extension<AppTextColors>() ?? AppTextColors.standard;
    final IconData icon;
    final String title;
    final String body;
    if (anyRows) {
      icon = CupertinoIcons.line_horizontal_3_decrease;
      title = switch (this._filter) {
        ChatMentionFilter.mentions => 'No mentions of your name',
        ChatMentionFilter.highlights => 'No highlights',
        ChatMentionFilter.all => 'Nothing here',
      };
      body = this._platform == null
          ? 'Other rows are hidden by the filter above.'
          : 'Nothing from ${this._platform!.text} with this filter.';
    } else if (!this._store.highlightingEnabled) {
      icon = CupertinoIcons.bell_slash;
      title = 'Highlighting is off';
      body =
          'Turn on mentions of your name, or add keywords or users to '
          'highlight - their messages show up here.';
    } else if (!this._store.anySignedIn) {
      icon = CupertinoIcons.person_crop_circle_badge_xmark;
      title = 'Not signed in';
      body =
          'Sign in to Twitch, YouTube or Kick to catch messages that '
          'mention your name. Keyword and user highlights show up here '
          'without a sign-in.';
    } else {
      icon = CupertinoIcons.at;
      title = 'No mentions yet';
      body =
          'Messages that mention you or match your highlights show up here '
          'while their chat keeps them (the last 500 messages of each '
          'channel you opened).';
    }
    return Column(
      key: const Key('chat-mentions-empty'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 32.0, color: textColors.textOrnament),
        const SizedBox(height: AppSpacing.sm),
        Text(
          title,
          textAlign: TextAlign.center,
          style: Theme.of(
            context,
          ).textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          body,
          textAlign: TextAlign.center,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: textColors.textTertiary),
        ),
        if (!anyRows && !this._store.highlightingEnabled) ...[
          const SizedBox(height: AppSpacing.md),
          Pressable(
            key: const Key('chat-mentions-open-highlights'),
            haptic: true,
            onTap: this._openOptions,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.sm,
              ),
              child: Text(
                'Highlight options',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: textColors.highlightText,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// "All · Twitch · YouTube · Kick" - only when rows come from more than
/// one platform.
class _PlatformFilter extends StatelessWidget {
  final List<ChatType> platforms;
  final ChatType? selected;
  final ValueChanged<ChatType?> onSelected;

  const _PlatformFilter({
    required this.platforms,
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    Widget chip(ChatType? type) {
      final active = this.selected == type;
      final theme = Theme.of(context);
      return Semantics(
        button: true,
        selected: active,
        label: type?.text ?? 'All platforms',
        excludeSemantics: true,
        child: Pressable(
          key: Key('chat-mentions-platform-${type?.name ?? 'all'}'),
          haptic: true,
          onTap: () => this.onSelected(type),
          child: Container(
            constraints: const BoxConstraints(minHeight: 32.0),
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
            decoration: BoxDecoration(
              color: active
                  ? theme.colorScheme.secondary.withValues(alpha: 0.16)
                  : Colors.transparent,
              borderRadius: AppRadius.pill,
              border: Border.all(
                color: active
                    ? theme.colorScheme.secondary
                    : theme.dividerColor.withValues(alpha: 0.5),
                width: 0.75,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (type != null) ...[
                  CombinedPlatformBadge(platform: type, size: 14.0),
                  const SizedBox(width: AppSpacing.xs),
                ],
                Text(type?.text ?? 'All', style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ),
      );
    }

    return Wrap(
      spacing: AppSpacing.xs,
      runSpacing: AppSpacing.xs,
      children: [chip(null), for (final type in this.platforms) chip(type)],
    );
  }
}

/// One listed message: platform icon, channel and time over the
/// platform's own row.
class _MentionTile extends StatelessWidget {
  final ChatMention mention;
  final ChatRowContext room;
  final String roomName;
  final Box settingsBox;
  final bool highlighted;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  const _MentionTile({
    super.key,
    required this.mention,
    required this.room,
    required this.roomName,
    required this.settingsBox,
    required this.highlighted,
    required this.onTap,
    required this.onLongPress,
  });

  Widget _row() {
    switch (this.mention.message) {
      case final ChatMessageEvent event:
        final store = GetIt.instance<TwitchChatStore>();
        final tombstone = store.tombstoneInfoIn(
          this.mention.room,
          event.messageId,
        );
        return TwitchChatMessageRow(
          event: event,
          settingsBox: this.settingsBox,
          room: this.room,
          isDeleted: tombstone != null,
          deletedMarker: tombstone == null
              ? ' -Deleted'
              : chatTombstoneMarker(tombstone),
          highlighted: this.highlighted,
          onMessageLongPress: this.onLongPress,
        );
      case final KickChatMessage message:
        return KickChatMessageRow(
          message: message,
          settingsBox: this.settingsBox,
          room: this.room,
          highlighted: this.highlighted,
          onMessageLongPress: this.onLongPress,
        );
      case final YouTubeChatMessage message:
        return YouTubeChatMessageRow(
          message: message,
          settingsBox: this.settingsBox,
          room: this.room,
          highlighted: this.highlighted,
          onMessageLongPress: this.onLongPress,
        );
      default:
        return const SizedBox.shrink();
    }
  }

  @override
  Widget build(BuildContext context) {
    final textColors =
        Theme.of(context).extension<AppTextColors>() ?? AppTextColors.standard;
    final small = Theme.of(context).textTheme.bodySmall;
    final at = this.mention.at;
    return Semantics(
      button: true,
      onTapHint: 'show it in the chat',
      onTap: this.onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: this.onTap,
        onLongPress: this.onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.xs / 2),
              child: Row(
                children: [
                  CombinedPlatformBadge(platform: this.mention.platform),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: Text(
                      this.roomName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: small?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: textColors.textSecondary,
                      ),
                    ),
                  ),
                  if (at != null) ...[
                    const SizedBox(width: AppSpacing.sm),
                    Text(
                      formatChatMessageTime(at),
                      style: small?.copyWith(color: textColors.textTertiary),
                    ),
                  ],
                ],
              ),
            ),
            this._row(),
          ],
        ),
      ),
    );
  }
}
