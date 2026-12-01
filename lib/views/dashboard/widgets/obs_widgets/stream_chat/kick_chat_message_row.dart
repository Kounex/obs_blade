import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/chat_mention_spans.dart';
import 'package:obs_blade/shared/design/design.dart';
import 'package:obs_blade/stores/views/third_party_emotes.dart';
import 'package:obs_blade/types/classes/kick/kick_chat_message.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/utils/icons/jam_icons.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/chat_link.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/chat_row_context.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/native_chat_appearance.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/native_chat_chrome.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/third_party_emote_spans.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/twitch_chat_message_row.dart';

/// Kick sends a per-chatter chat color in `identity.color` (`#RRGGBB`).
/// Falls back to the plain body color (what the Twitch row does for
/// uncolored names) when absent or malformed.
Color kickAuthorColor(BuildContext context, String? colorHex) {
  final hex = colorHex;
  if (hex != null) {
    final value = int.tryParse(hex.replaceFirst('#', ''), radix: 16);
    if (value != null) return Color(0xFF000000 | value);
  }
  return Theme.of(context).textTheme.bodyMedium?.color ??
      (Theme.of(context).extension<AppTextColors>() ?? AppTextColors.standard)
          .textOrnament;
}

/// One native Kick chat line, mirroring [TwitchChatMessageRow]'s visual
/// idiom but bound to [KickChatMessage]: v2 badge artwork chips before the
/// name (legacy text-chip fallback), name in `identity.color`, link-aware
/// body with `[emote:id:name]` tokens rendered inline, reply context line
/// and the dimmed ` —Deleted` tombstone treatment. `system` rows (the
/// `/clear` notice) render as a muted system line.
class KickChatMessageRow extends StatelessWidget {
  final KickChatMessage message;

  /// Settings box — appearance keys ([NativeChatAppearance]), read with
  /// defaults.
  final Box settingsBox;

  /// Long-press handler for reply/mod actions on a live message
  /// (signed-in only — gated by the caller).
  final VoidCallback? onMessageLongPress;

  /// Tap handler for badges + username → user card. The caller gates
  /// this on `message.authorId != null` (system rows have no sender).
  final VoidCallback? onAuthorTap;

  /// Tap on an @mention in the message (Kick user id, resolved through
  /// [room]) - the chat views open the card. Null: mentions are coloured
  /// text only.
  final ValueChanged<String>? onMentionTap;

  /// Light gray wash while this row is the open mod-sheet target.
  final bool highlighted;

  /// Injectable for tests — defaults to the shared GetIt singleton (same
  /// instance the Twitch engine populates its global catalog into).
  final ThirdPartyEmoteStore? emoteStore;

  /// Prefix [message.createdAt] as `12:29 PM` (user-card LIVE list).
  final bool showTimestamp;

  /// Inline widget in front of the line (before timestamp and badges),
  /// on the text's middle line — the combined chat's platform badge.
  final Widget? leading;

  /// The room this row is drawn in ([ChatRowContext]) - the only source
  /// of the channel owner's user id (7TV's `kick` platform is keyed by
  /// it; null until the channel resolved = no channel emotes) and the
  /// self names for the self-mention wash. Null (tests, isolated hosts):
  /// neither.
  final ChatRowContext? room;

  const KickChatMessageRow({
    super.key,
    required this.message,
    required this.settingsBox,
    this.onMessageLongPress,
    this.onAuthorTap,
    this.onMentionTap,
    this.highlighted = false,
    this.emoteStore,
    this.showTimestamp = false,
    this.leading,
    this.room,
  });

  String? get _broadcasterId => this.room?.broadcasterId;

  List<String?> get _selfDisplayNames =>
      this.room?.selfDisplayNames ?? const [];

  double get _textSize => NativeChatAppearance.textSize(this.settingsBox);
  double get _emoteSize => NativeChatAppearance.emoteSize(this.settingsBox);
  double get _spacing => NativeChatAppearance.messageSpacing(this.settingsBox);

  /// One coherent announcement for the whole row — built from the raw
  /// fields (not the rendered spans), since the author name flips
  /// between a plain [TextSpan] and a [WidgetSpan] depending on
  /// [onAuthorTap] and badge artwork carries no semantic label of its
  /// own. Screen readers get this single label instead of swiping
  /// through one fragment per badge/emote/link.
  String get _semanticsLabel {
    if (this.message.type == KickChatMessageType.system) {
      return this.message.content.isNotEmpty
          ? this.message.content
          : 'Chat was cleared by a moderator';
    }
    final buffer = StringBuffer();
    if (this.showTimestamp && this.message.createdAt != null) {
      buffer.write('${formatChatMessageTime(this.message.createdAt!)}. ');
    }
    final reply = this.message.metadata;
    final senderName = reply?.originalSenderName;
    if (this.message.type == KickChatMessageType.reply &&
        senderName != null &&
        senderName.isNotEmpty) {
      buffer.write('Replying to @$senderName');
      final content = reply?.originalMessageContent;
      if (content != null && content.isNotEmpty) {
        buffer.write(': $content');
      }
      buffer.write('. ');
    }
    buffer.write(this.message.authorName);
    buffer.write(': ');
    buffer.write(this.message.content);
    if (this.message.isTombstoned) {
      buffer.write(' -Deleted');
    }
    return buffer.toString();
  }

  /// The shared rule ([ChatHighlightRules]) - the mentions view lists
  /// exactly the rows this washes.
  bool get _isHighlightMatch =>
      ChatHighlightRules.of(this.settingsBox).match(
        this.message.content,
        selfNames: this._selfDisplayNames,
        authorNames: [this.message.sender?.username, this.message.sender?.slug],
      ) !=
      null;

  /// Badge artwork size — matches the Twitch row's badge artwork.
  static const double _badgeSize = 16.0;

  /// Role badge artwork before the name — gated by a single master
  /// toggle (`KickChatBadges`), unlike Twitch's per-category rows: Kick's
  /// `badge_type` values are free-form and unverified, so there is no
  /// stable catalog to build per-category toggles from.
  List<Widget> _badgeWidgets() {
    if (!this.settingsBox.get(
      SettingsKeys.KickChatBadges.name,
      defaultValue: true,
    )) {
      return const [];
    }
    final identity = this.message.sender?.identity;
    if (identity == null) return const [];
    final v2 = identity.displayBadges;
    if (v2.isNotEmpty) {
      return [
        for (final badge in v2)
          Padding(
            key: Key('kick-badge-${badge.name ?? badge.badgeType}'),
            padding: const EdgeInsets.only(right: AppSpacing.xs / 2),
            child: Image.network(
              badge.imageUrl!,
              height: _badgeSize,
              width: _badgeSize,
              fit: BoxFit.contain,
              frameBuilder: chatImageFadeIn,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
      ];
    }

    /// Legacy badges carry no artwork — small neutral text chips (same
    /// contained idiom as the header Mod chip), only as a fallback.
    return [
      for (final badge in identity.badges)
        if (badge.text != null && badge.text!.isNotEmpty)
          Padding(
            key: Key('kick-badge-legacy-${badge.type}'),
            padding: const EdgeInsets.only(right: AppSpacing.xs / 2),
            child: NativeChatStatusChip(
              label: badge.count != null && badge.count! > 0
                  ? '${badge.text} (${badge.count})'
                  : badge.text!,
            ),
          ),
    ];
  }

  List<InlineSpan> _badgeSpans() => [
    for (final widget in this._badgeWidgets())
      WidgetSpan(alignment: PlaceholderAlignment.middle, child: widget),
  ];

  InlineSpan _authorSpan(BuildContext context) {
    final authorStyle = TextStyle(
      fontWeight: FontWeight.w600,
      color: this._readable(
        context,
        kickAuthorColor(context, this.message.sender?.identity?.color),
      ),
    );
    if (this.onAuthorTap == null) {
      return TextSpan(text: this.message.authorName, style: authorStyle);
    }
    return WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: Pressable(
        haptic: true,
        onTap: this.onAuthorTap,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ...this._badgeWidgets(),
            Text(this.message.authorName, style: authorStyle),
          ],
        ),
      ),
    );
  }

  /// Content with first-party `[emote:id:name]` tokens and third-party
  /// (7TV) plain-text tokens swapped to inline images at the app's emote
  /// sizing (same rendering contract as the Twitch row).
  List<InlineSpan> _messageSpans(BuildContext context) {
    final spans = <InlineSpan>[];
    for (final fragment in parseKickChatContent(this.message.content)) {
      if (fragment.isEmote) {
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Image.network(
              kickEmoteUrl(fragment.emoteId!),
              height: this._emoteSize,
              width: this._emoteSize,
              fit: BoxFit.contain,
              frameBuilder: chatImageFadeIn,
              errorBuilder: (_, _, _) => Text('[${fragment.emoteName}]'),
            ),
          ),
        );
      } else {
        final text = ChatFilterSettings.of(
          this.settingsBox,
        ).display(fragment.text);
        for (final run in splitChatMentions(text, kKickMentionPattern)) {
          spans.addAll(
            run.isMention
                ? [this._mentionSpan(context, run)]
                : this._thirdPartyTextSpans(context, run.text),
          );
        }
      }
    }
    return spans;
  }

  /// Kick sends mentions as plain text: @username, resolved through the
  /// room (buffer, then a verified channel lookup on tap)
  InlineSpan _mentionSpan(BuildContext context, ChatMentionRun run) {
    final name = run.name!;
    final userId = this.room?.mentionUserIdFor?.call(name);
    final resolve = this.room?.resolveMentionUserId;
    final hex = userId == null ? null : this.room?.mentionHexFor?.call(userId);
    final style = chatMentionStyle(
      context,
      userId: userId,
      broadcasterId: this._broadcasterId,
      chatterHex: hex,
    );
    return chatMentionSpan(
      text: run.text,
      style: style.copyWith(
        color: hex == null
            ? style.color
            : this._readable(context, style.color!),
      ),
      userId: userId,
      resolve: resolve == null ? null : () => resolve(name),
      onTap: this.onMentionTap,
    );
  }

  /// Third-party (7TV) emotes arrive as plain text within a text
  /// fragment — split on spaces and swap known tokens for inline images,
  /// preserving spacing exactly. Unknown tokens (and the toggle-off /
  /// unresolved-channel case) stay text / links — same contract as the
  /// Twitch row's `_textSpans`.
  List<InlineSpan> _thirdPartyTextSpans(BuildContext context, String text) {
    final broadcasterId = this._broadcasterId;
    if (broadcasterId == null ||
        !this.settingsBox.get(
          SettingsKeys.KickChatThirdPartyEmotes.name,
          defaultValue: true,
        )) {
      return chatLinkTextSpans(context, text);
    }
    return thirdPartyEmoteTextSpans(
      context,
      text,
      store: this.emoteStore ?? GetIt.instance<ThirdPartyEmoteStore>(),
      broadcasterId: broadcasterId,
      emoteSize: this._emoteSize,
    );
  }

  /// Tombstone treatment — the content stays visible but dims (same UX
  /// as the Twitch row), with the italic marker appended.
  List<InlineSpan> _dimmedMessageSpans(BuildContext context) =>
      dimmedChatContentSpans(context, this._messageSpans(context));

  TextSpan _deletedMarkerSpan(BuildContext context) => TextSpan(
    text: ' -Deleted',
    style: TextStyle(
      fontStyle: FontStyle.italic,
      color: Theme.of(context).textTheme.bodySmall?.color,
    ),
  );

  /// Reply context line above the message (`type: reply`) —
  /// `@original_sender: original_message`, muted, one line.
  Widget? _replyHeader(BuildContext context) {
    if (this.message.type != KickChatMessageType.reply) return null;
    final metadata = this.message.metadata;
    final senderName = metadata?.originalSenderName;
    if (senderName == null || senderName.isEmpty) return null;
    final content = metadata?.originalMessageContent;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xs / 2),
      child: Text.rich(
        TextSpan(
          style: Theme.of(context).textTheme.bodySmall,
          children: [
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(right: AppSpacing.xs / 2),
                child: Icon(
                  CupertinoIcons.arrowshape_turn_up_left_fill,
                  size: 12.0,
                  color:
                      (Theme.of(context).extension<AppTextColors>() ??
                              AppTextColors.standard)
                          .textTertiary,
                ),
              ),
            ),
            TextSpan(
              text:
                  '@$senderName${content != null && content.isNotEmpty ? ': $content' : ''}',
            ),
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  /// A synthetic notice line — `/clear` plus the sub/gift/host notices
  /// the store appends (see `_appendNotice` there). Icon is picked from
  /// the message id's `system-<kind>-…` prefix; text is the message's
  /// own [KickChatMessage.content] (falls back to the `/clear` copy for
  /// any older/unrecognized synthetic row with no content set).
  Widget _systemRow(BuildContext context) {
    final accent =
        (Theme.of(context).extension<AppTextColors>() ?? AppTextColors.standard)
            .textOrnament;
    final id = this.message.id;
    final icon = id.startsWith('system-sub-')
        ? CupertinoIcons.star_fill
        : id.startsWith('system-gift-')
        ? CupertinoIcons.gift_fill
        : id.startsWith('system-host-')
        ? CupertinoIcons.person_2_fill
        : JamIcons.shield_f;
    final text = this.message.content.isNotEmpty
        ? this.message.content
        : 'Chat was cleared by a moderator';
    return Row(
      children: [
        if (this.leading case final leading?) ...[
          leading,
          const SizedBox(width: AppSpacing.xs),
        ],
        Icon(icon, size: 14.0, color: accent),
        const SizedBox(width: AppSpacing.xs),
        Expanded(
          child: Text(
            text,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(fontSize: this._textSize),
          ),
        ),
      ],
    );
  }

  Color _readable(BuildContext context, Color color) =>
      NativeChatAppearance.readableNames(this.settingsBox)
      ? readableNameColor(color, Theme.of(context).cardColor)
      : color;

  /// The plain chat line: badges + colored author + body.
  Widget _textRow(BuildContext context) {
    final Widget row = Text.rich(
      TextSpan(
        style: Theme.of(
          context,
        ).textTheme.bodyMedium?.copyWith(fontSize: this._textSize),
        children: [
          if (this.leading case final leading?)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(right: AppSpacing.xs),
                child: leading,
              ),
            ),
          if (this.showTimestamp && this.message.createdAt != null)
            TextSpan(
              text: '${formatChatMessageTime(this.message.createdAt!)} ',
              style: TextStyle(
                color: Theme.of(context).textTheme.bodySmall?.color,
                fontSize: this._textSize * 0.9,
                fontWeight: FontWeight.w400,
              ),
            )
          else if (NativeChatAppearance.timestamps(this.settingsBox) &&
              this.message.createdAt != null)
            chatLineTimeSpan(context, this.message.createdAt!, this._textSize),
          if (this.onAuthorTap == null) ...this._badgeSpans(),
          this._authorSpan(context),
          const TextSpan(text: ': '),
          if (this.message.isTombstoned) ...[
            ...this._dimmedMessageSpans(context),
            this._deletedMarkerSpan(context),
          ] else
            ...this._messageSpans(context),
        ],
      ),
    );
    if (this.message.isTombstoned) return ChatTombstoneFade(child: row);

    /// Backfilled history reads a step quieter than live chat (same as
    /// the Twitch row).
    return this.message.isHistorical
        ? Opacity(opacity: kChatHistoryOpacity, child: row)
        : row;
  }

  @override
  Widget build(BuildContext context) {
    final padded = Padding(
      padding: EdgeInsets.symmetric(vertical: this._spacing),
      child: this.message.type == KickChatMessageType.system
          ? this._systemRow(context)
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [?this._replyHeader(context), this._textRow(context)],
            ),
    );

    Widget child;
    if (this.onMessageLongPress != null && !this.message.isTombstoned) {
      child = ChatRowLongPressListener(
        highlighted: this.highlighted,
        onLongPress: this.onMessageLongPress!,
        child: padded,
      );
    } else if (this.highlighted) {
      child = ColoredBox(
        color: TwitchChatMessageRow.holdHighlightColor(context),
        child: padded,
      );
    } else {
      child = padded;
    }

    if (this._isHighlightMatch) {
      child = ColoredBox(
        color: chatMentionHighlightColor(context),
        child: child,
      );
    }

    /// Collapse the whole row into one accessibility node with a clean
    /// label — same rationale as [TwitchChatMessageRow]'s equivalent
    /// wrap. The primary/secondary actions survive as explicit
    /// `onTap`/`onLongPress` on this same node.
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: this._semanticsLabel,
      onTap: this.onAuthorTap,
      onLongPress: this.onMessageLongPress,
      child: child,
    );
  }
}
