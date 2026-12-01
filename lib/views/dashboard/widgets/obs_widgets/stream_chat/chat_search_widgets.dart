import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/intl.dart';

import '../../../../../models/enums/chat_type.dart';
import '../../../../../shared/design/design.dart';
import '../../../../../stores/views/chat_history.dart';
import '../../../../../stores/views/twitch_chat.dart';
import '../../../../../types/classes/kick/kick_chat_message.dart';
import '../../../../../types/classes/twitch/eventsub/channel_chat_message.dart';
import '../../../../../types/classes/youtube/youtube_chat_message.dart';
import '../../../../../utils/chat_search/chat_search_controller.dart';
import '../../../../../utils/chat_search_query.dart';
import 'chat_row_context.dart';
import 'chat_tombstone.dart';
import 'kick_chat_message_row.dart';
import 'native_combined_chat_view.dart' show CombinedPlatformBadge;
import 'twitch_chat_message_row.dart';
import 'youtube_chat_message_row.dart';

/// A pill like the mentions sheet's platform filter: [label], an optional
/// trailing ✕ ([onRemove]) or a plain tap ([onTap]).
class ChatSearchPill extends StatelessWidget {
  final String label;
  final String semanticsLabel;
  final VoidCallback? onTap;
  final VoidCallback? onRemove;
  final bool active;

  const ChatSearchPill({
    super.key,
    required this.label,
    required this.semanticsLabel,
    this.onTap,
    this.onRemove,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textColors =
        theme.extension<AppTextColors>() ?? AppTextColors.standard;
    return Semantics(
      button: true,
      label: this.semanticsLabel,
      excludeSemantics: true,
      child: Pressable(
        haptic: true,
        onTap: this.onRemove ?? this.onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 32.0),
          padding: EdgeInsets.only(
            left: AppSpacing.sm,
            right: this.onRemove == null ? AppSpacing.sm : AppSpacing.xs,
          ),
          decoration: BoxDecoration(
            color: this.active
                ? theme.colorScheme.secondary.withValues(alpha: 0.16)
                : Colors.transparent,
            borderRadius: AppRadius.pill,
            border: Border.all(
              color: this.active
                  ? theme.colorScheme.secondary
                  : theme.dividerColor.withValues(alpha: 0.5),
              width: 0.75,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  this.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
              ),
              if (this.onRemove != null) ...[
                const SizedBox(width: AppSpacing.xs / 2),
                Icon(
                  CupertinoIcons.xmark,
                  size: 12.0,
                  color: textColors.textTertiary,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// What a chip reads for an operator token.
String chatSearchOperatorLabel(ChatSearchToken token) => switch (token.kind) {
  ChatSearchTokenKind.from => 'From ${token.names.join(' or ')}',
  ChatSearchTokenKind.hasLink => 'Has a link',
  ChatSearchTokenKind.firstMessage => 'First message',
  ChatSearchTokenKind.deleted => 'Deleted',
  ChatSearchTokenKind.text => token.phrase ?? '',
};

/// The query's operators as chips; ✕ takes one out of the field.
class ChatSearchOperatorChips extends StatelessWidget {
  final ChatSearchQuery query;
  final ValueChanged<String> onChanged;

  const ChatSearchOperatorChips({
    super.key,
    required this.query,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => Wrap(
    key: const Key('chat-search-chips'),
    spacing: AppSpacing.xs,
    runSpacing: AppSpacing.xs,
    children: [
      for (final token in this.query.operators)
        ChatSearchPill(
          label: chatSearchOperatorLabel(token),
          semanticsLabel: 'Remove filter ${chatSearchOperatorLabel(token)}',
          active: true,
          onRemove: () => this.onChanged(this.query.without(token)),
        ),
    ],
  );
}

/// While the field is empty: the operators to tap into it.
class ChatSearchOperatorHints extends StatelessWidget {
  final ValueChanged<String> onInsert;

  const ChatSearchOperatorHints({super.key, required this.onInsert});

  static String _describe(String operator) => switch (operator) {
    'from:' => 'from: - messages by a name',
    'has:link' => 'has:link - messages with a link',
    'is:first-msg' => 'is:first-msg - a first-time chatter (Twitch)',
    'is:deleted' => 'is:deleted - deleted or timed out',
    _ => operator,
  };

  @override
  Widget build(BuildContext context) => Wrap(
    key: const Key('chat-search-hints'),
    spacing: AppSpacing.xs,
    runSpacing: AppSpacing.xs,
    children: [
      for (final operator in kChatSearchOperatorHints)
        ChatSearchPill(
          key: Key('chat-search-hint-$operator'),
          label: operator,
          semanticsLabel: 'Add filter ${_describe(operator)}',
          onTap: () => this.onInsert(operator),
        ),
    ],
  );
}

/// One result: the platform's own row (its room, its deleted state) under
/// a line with the platform badge (Combined) and the time; tap opens it.
class ChatSearchResultTile extends StatelessWidget {
  final ChatSearchResult result;

  /// The row's model as its buffer holds it now (Kick / YouTube replace
  /// it on a delete) - [ChatSearchResult.message] once it left the buffer.
  final Object message;
  final ChatRowContext room;
  final Box settingsBox;
  final bool showPlatform;
  final VoidCallback onTap;

  const ChatSearchResultTile({
    super.key,
    required this.result,
    required this.message,
    required this.room,
    required this.settingsBox,
    required this.showPlatform,
    required this.onTap,
  });

  Widget _row() {
    /// A row a /clear dropped from its buffer reads as deleted
    final snapshot = this.result.removed
        ? const ChatHistoryTombstone(isDeleted: true)
        : this.result.entry?.tombstone;
    final leading = this.showPlatform
        ? CombinedPlatformBadge(platform: this.result.platform)
        : null;
    switch (this.message) {
      case final ChatMessageEvent event:
        final store = GetIt.instance<TwitchChatStore>();
        final live = snapshot == null
            ? store.tombstoneInfo(event.messageId)
            : null;
        return TwitchChatMessageRow(
          event: event,
          settingsBox: this.settingsBox,
          room: this.room,
          leading: leading,
          showTimestamp: true,
          isDeleted: snapshot?.isDeleted ?? live != null,
          deletedMarker:
              snapshot?.marker ??
              (live == null ? ' -Deleted' : chatTombstoneMarker(live)),
          deletedActor: snapshot != null
              ? snapshot.actor
              : store.deletedMessageActor(event.messageId),
        );
      case final KickChatMessage message:
        return KickChatMessageRow(
          message:
              snapshot != null && snapshot.isDeleted != message.isTombstoned
              ? message.copyWith(isTombstoned: snapshot.isDeleted)
              : message,
          settingsBox: this.settingsBox,
          room: this.room,
          leading: leading,
          showTimestamp: true,
        );
      case final YouTubeChatMessage message:
        return YouTubeChatMessageRow(
          message:
              snapshot != null && snapshot.isDeleted != message.isTombstoned
              ? message.copyWith(isTombstoned: snapshot.isDeleted)
              : message,
          settingsBox: this.settingsBox,
          room: this.room,
          leading: leading,
          showTimestamp: true,
        );
      default:
        return const SizedBox.shrink();
    }
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    hint: this.result.hidden ? 'hidden in the chat' : null,
    onTapHint: this.result.entry == null
        ? 'show it in the chat'
        : 'open the chatter\'s card',
    onTap: this.onTap,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: this.onTap,

      /// What the chat hides, listed on request: dimmed like before
      child: this.result.hidden
          ? Opacity(opacity: 0.45, child: this._row())
          : this._row(),
    ),
  );
}

/// Below the results: the history scan's progress, "Show older matches",
/// or the end of what the session keeps.
class ChatSearchListFooter extends StatelessWidget {
  final ChatSearchController controller;

  /// Entries the cap dropped this session (the end note says older ones
  /// aren't kept).
  final int trimmed;

  const ChatSearchListFooter({
    super.key,
    required this.controller,
    required this.trimmed,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textColors =
        theme.extension<AppTextColors>() ?? AppTextColors.standard;
    final small = theme.textTheme.bodySmall?.copyWith(
      color: textColors.textTertiary,
    );
    final controller = this.controller;
    final hidden = controller.hiddenCount;
    final Widget main;
    if (controller.searching) {
      main = Row(
        key: const Key('chat-search-searching'),
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const CupertinoActivityIndicator(radius: 7.0),
          const SizedBox(width: AppSpacing.sm),
          Flexible(
            child: Text(
              'Searching older messages… '
              '${NumberFormat.decimalPattern().format(controller.historyScanned)} '
              'looked at',
              style: small,
            ),
          ),
        ],
      );
    } else if (controller.hasMore) {
      main = Pressable(
        key: const Key('chat-search-more'),
        haptic: true,
        onTap: controller.loadMore,
        child: Container(
          constraints: const BoxConstraints(
            minHeight: kMinInteractiveDimensionCupertino,
          ),
          alignment: Alignment.center,
          child: Text(
            'Show older matches',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.secondary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      );
    } else {
      main = Text(
        controller.historySearched
            ? this.trimmed > 0
                  ? 'That\'s everything this session still keeps - older '
                        'messages were dropped (Session history in the chat '
                        'options sets how many it keeps).'
                  : 'That\'s everything from this session.'
            : 'That\'s everything the chat still shows.',
        key: const Key('chat-search-end'),
        textAlign: TextAlign.center,
        style: small,
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          main,
          if (hidden > 0 && !controller.showHidden)
            Padding(
              key: const Key('chat-search-hidden-hint'),
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Text(
                chatSearchHiddenText(hidden, soFar: controller.hasMore),
                textAlign: TextAlign.center,
                style: small,
              ),
            ),
        ],
      ),
    );
  }
}

/// "3 more matches are hidden…" - [soFar] while the scan can go on.
String chatSearchHiddenText(int hidden, {required bool soFar}) {
  final count = hidden == 1
      ? '1 more match is hidden'
      : '$hidden more matches are hidden';
  return '$count in the chat (ignored users or muted words)'
      '${soFar ? ' so far' : ''}.';
}

/// Says when `is:first-msg` can't match everything in [platforms]: only
/// Twitch marks first-time chatters.
String? chatSearchFirstMessageNote(
  ChatSearchQuery query,
  Set<ChatType> platforms,
) {
  if (!query.firstMessage) return null;
  if (!platforms.contains(ChatType.Twitch)) {
    return 'Only Twitch marks first-time chatters - this chat has none to '
        'find.';
  }
  if (platforms.length > 1) {
    return 'Only Twitch marks first-time chatters - Kick and YouTube '
        'messages don\'t show for this filter.';
  }
  return null;
}
