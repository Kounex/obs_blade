import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:hive_ce/hive.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/chat_mention_spans.dart';
import 'package:obs_blade/shared/design/design.dart';
import 'package:obs_blade/types/classes/youtube/youtube_chat_message.dart';
import 'package:obs_blade/utils/icons/jam_icons.dart';
import 'package:obs_blade/utils/styling_helper.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/chat_row_context.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/native_chat_appearance.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/native_chat_chrome.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/twitch_chat_message_row.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/youtube_emoji_spans.dart';

/// YouTube's published Super Chat / Super Sticker tier color table
/// (support.google.com/youtube/answer/7277005 — tiers map to price bands,
/// blue → red ascending). The API reports `tier` 1–11; tiers above 7 share
/// the top red band.
Color youTubeSuperChatTierColor(int tier) => switch (tier) {
  1 => const Color(0xFF1565C0),
  2 => const Color(0xFF00B8D4),
  3 => const Color(0xFF00BFA5),
  4 => const Color(0xFFFFB300),
  5 => const Color(0xFFE65100),
  6 => const Color(0xFFC2185B),
  _ => const Color(0xFFD50000),
};

/// YouTube sends no per-chatter chat color (unlike Twitch) — derive a
/// stable pastel from the author channel id so names stay distinguishable
/// without clashing with the tier card colors. Authors without a channel
/// id fall back to the plain body color (what the Twitch row does for
/// uncolored names).
Color youTubeAuthorColor(BuildContext context, String? authorChannelId) {
  final id = authorChannelId;
  if (id == null || id.isEmpty) {
    return Theme.of(context).textTheme.bodyMedium?.color ??
        (Theme.of(context).extension<AppTextColors>() ?? AppTextColors.standard)
            .textOrnament;
  }
  var hash = 0;
  for (final unit in id.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return HSLColor.fromAHSL(1.0, (hash % 360).toDouble(), 0.55, 0.62).toColor();
}

/// Accent for member notices (new member / milestone / gifts) — YouTube's
/// member green.
const Color kYouTubeMemberAccent = Color(0xFF2BA640);

/// One native YouTube chat line, mirroring [TwitchChatMessageRow]'s
/// structure but bound to [YouTubeChatMessage]: icon badges (no badge
/// artwork exists in the API), hash-colored author, link-aware body,
/// Super Chat / Super Sticker tier cards, member/poll notice rows and the
/// dimmed ` —Deleted` tombstone treatment.
class YouTubeChatMessageRow extends StatelessWidget {
  final YouTubeChatMessage message;

  /// Settings box — appearance keys ([NativeChatAppearance]), read with
  /// defaults.
  final Box settingsBox;

  /// Long-press handler for mod actions on a live message (signed-in
  /// only — gated by the caller, plan §7).
  final VoidCallback? onMessageLongPress;

  /// Tap handler for badges + name → user card. The caller gates this
  /// on `message.authorChannelId != null`.
  final VoidCallback? onAuthorTap;

  /// Tap on an @mention in the message (YouTube channel id, resolved through
  /// [room]) - the chat views open the card. Null: mentions are coloured
  /// text only.
  final ValueChanged<String>? onMentionTap;

  /// Light gray wash while this row is the open mod-sheet target.
  final bool highlighted;

  /// Prefix [message.publishedAt] as `12:29 PM` (user-card LIVE list).
  final bool showTimestamp;

  /// Inline widget in front of the line (before timestamp and badges),
  /// on the text's middle line — the combined chat's platform badge.
  final Widget? leading;

  /// The room this row is drawn in ([ChatRowContext]) - the only source
  /// of the self names for the self-mention wash. Null (tests, isolated
  /// hosts): no wash.
  final ChatRowContext? room;

  const YouTubeChatMessageRow({
    super.key,
    required this.message,
    required this.settingsBox,
    this.onMessageLongPress,
    this.onAuthorTap,
    this.onMentionTap,
    this.highlighted = false,
    this.showTimestamp = false,
    this.leading,
    this.room,
  });

  List<String?> get _selfDisplayNames =>
      this.room?.selfDisplayNames ?? const [];

  double get _textSize => NativeChatAppearance.textSize(this.settingsBox);
  double get _spacing => NativeChatAppearance.messageSpacing(this.settingsBox);

  /// One coherent announcement for the whole row, mirroring
  /// [_buildByType]'s per-type text so a screen reader hears the same
  /// content a sighted user sees — badges/tier-card chrome carry no
  /// semantic label of their own, and the author name flips between a
  /// plain [TextSpan] and a [WidgetSpan] depending on [onAuthorTap].
  String get _semanticsLabel {
    final label = this._typeLabel;
    if (this.showTimestamp && label.isNotEmpty) {
      return '${formatChatMessageTime(this.message.publishedAt)}. $label';
    }
    return label;
  }

  String get _typeLabel {
    final author = this.message.authorName ?? 'Unknown';
    final snippet = this.message.snippet;
    switch (this.message.type) {
      case YouTubeChatMessageType.superChat:
        final details = snippet.superChatDetails;
        final amount = details?.amountDisplayString;
        final comment = details?.userComment;
        return [
          'Super Chat from $author'
              '${amount != null ? ' of $amount' : ''}',
          if (comment != null && comment.isNotEmpty) comment,
        ].join('. ');
      case YouTubeChatMessageType.superSticker:
        final altText =
            snippet.superStickerDetails?.superStickerMetadata?.altText;
        return 'Super Sticker from $author'
            '${altText != null ? ': $altText' : ''}';
      case YouTubeChatMessageType.newSponsor:
        final level = snippet.newSponsorDetails?.memberLevelName;
        return '$author became a member'
            '${level != null ? ' ($level)' : ''}';
      case YouTubeChatMessageType.memberMilestone:
        final details = snippet.memberMilestoneChatDetails;
        final months = details?.memberMonth ?? 0;
        final comment = details?.userComment;
        return [
          months > 0
              ? '$author has been a member for $months months'
              : '$author celebrated a membership milestone',
          if (comment != null && comment.isNotEmpty) comment,
        ].join('. ');
      case YouTubeChatMessageType.membershipGifting:
        final details = snippet.membershipGiftingDetails;
        final count = details?.giftMembershipsCount ?? 0;
        return count > 0
            ? '$author gifted $count '
                      '${details?.giftMembershipsLevelName ?? ''} memberships'
                  .replaceAll('  ', ' ')
            : '$author gifted memberships';
      case YouTubeChatMessageType.giftMembershipReceived:
        final level = snippet.giftMembershipReceivedDetails?.memberLevelName;
        return '$author received a gift membership'
            '${level != null ? ' ($level)' : ''}';
      case YouTubeChatMessageType.poll:
        final question = snippet.pollDetails?.metadata?.questionText;
        return question != null ? 'Poll: $question' : 'Poll';
      case YouTubeChatMessageType.sponsorOnlyModeStarted:
        return '$author turned on members-only mode';
      case YouTubeChatMessageType.sponsorOnlyModeEnded:
        return '$author turned off members-only mode';
      case YouTubeChatMessageType.chatEnded:
        return 'Live chat has ended';
      case YouTubeChatMessageType.tombstone:
      case YouTubeChatMessageType.userBanned:
        return '';
      case YouTubeChatMessageType.textMessage:
      case YouTubeChatMessageType.unknown:
        final text = this.message.copyText;
        return this.message.isTombstoned
            ? '$author: $text -Deleted'
            : '$author: $text';
    }
  }

  /// The shared rule ([ChatHighlightRules]) - the mentions view lists
  /// exactly the rows this washes.
  bool get _isHighlightMatch =>
      ChatHighlightRules.of(this.settingsBox).match(
        this.message.snippet.textMessageDetails?.messageText ??
            this.message.displayText ??
            '',
        selfNames: this._selfDisplayNames,
        authorNames: [this.message.authorName],
      ) !=
      null;

  /// Role badge glyph size — matches the Twitch row's badge artwork.
  static const double _badgeSize = 16.0;

  /// Owner badge gold.
  static const Color _ownerBadgeColor = Color(0xFFFFB300);

  /// Mod + verified badges share YouTube's neutral blue-grey.
  static const Color _neutralBadgeColor = Color(0xFF78909C);

  /// Role badges as inline icons, in YouTube's own order (owner, mod,
  /// member, verified).
  List<Widget> _badgeWidgets() {
    return [
      if (this.message.isOwner)
        this._badge(
          key: const Key('yt-badge-owner'),
          icon: JamIcons.crown_f,
          color: _ownerBadgeColor,
        ),
      if (this.message.isModerator)
        this._badge(
          key: const Key('yt-badge-mod'),
          icon: JamIcons.wrench_f,
          color: _neutralBadgeColor,
        ),
      if (this.message.isSponsor)
        this._badge(
          key: const Key('yt-badge-member'),
          icon: JamIcons.star_f,
          color: kYouTubeMemberAccent,
        ),
      if (this.message.isVerified)
        this._badge(
          key: const Key('yt-badge-verified'),
          icon: CupertinoIcons.checkmark_seal_fill,
          color: _neutralBadgeColor,
        ),
    ];
  }

  Widget _badge({required Key key, required IconData icon, Color? color}) =>
      Padding(
        key: key,
        padding: const EdgeInsets.only(right: AppSpacing.xs / 2),
        child: Icon(icon, size: _badgeSize, color: color),
      );

  List<InlineSpan> _badgeSpans() => [
    for (final widget in this._badgeWidgets())
      WidgetSpan(alignment: PlaceholderAlignment.middle, child: widget),
  ];

  InlineSpan _authorSpan(BuildContext context) {
    final authorStyle = TextStyle(
      fontWeight: FontWeight.w600,
      color: NativeChatAppearance.readableNames(this.settingsBox)
          ? readableNameColor(
              youTubeAuthorColor(context, this.message.authorChannelId),
              Theme.of(context).cardColor,
            )
          : youTubeAuthorColor(context, this.message.authorChannelId),
    );
    final name = this.message.authorName ?? 'Unknown';
    if (this.onAuthorTap == null) {
      return TextSpan(text: name, style: authorStyle);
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
            Text(name, style: authorStyle),
          ],
        ),
      ),
    );
  }

  List<InlineSpan> _messageSpans(BuildContext context) => [
    for (final run in splitChatMentions(
      ChatFilterSettings.of(this.settingsBox).display(
        this.message.snippet.textMessageDetails?.messageText ??
            this.message.displayText ??
            '',
      ),
      kYouTubeMentionPattern,
    ))
      if (run.isMention)
        this._mentionSpan(context, run)
      else
        ...youTubeEmojiTextSpans(context, run.text, emojiSize: this._emojiSize),
  ];

  /// YouTube sends mentions as plain text: @handle, resolved through the
  /// room (buffer, then `channels.list?forHandle=` on tap)
  InlineSpan _mentionSpan(BuildContext context, ChatMentionRun run) {
    final handle = run.name!;
    final channelId = this.room?.mentionUserIdFor?.call(handle);
    final resolve = this.room?.resolveMentionUserId;
    return chatMentionSpan(
      text: run.text,
      style: chatMentionStyle(context),
      userId: channelId,
      resolve: resolve == null ? null : () => resolve(handle),
      onTap: this.onMentionTap,
    );
  }

  double get _emojiSize => NativeChatAppearance.emoteSize(this.settingsBox);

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
          if (this.showTimestamp)
            TextSpan(
              text: '${formatChatMessageTime(this.message.publishedAt)} ',
              style: TextStyle(
                color: Theme.of(context).textTheme.bodySmall?.color,
                fontSize: this._textSize * 0.9,
                fontWeight: FontWeight.w400,
              ),
            )
          else if (NativeChatAppearance.timestamps(this.settingsBox))
            chatLineTimeSpan(context, this.message.publishedAt, this._textSize),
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

  /// Tier-colored money card (Super Chat with comment / Super Sticker).
  Widget _tierCard(
    BuildContext context, {
    required Key key,
    required int tier,
    required String? amountDisplayString,
    required List<InlineSpan> bodySpans,
  }) {
    final tierColor = youTubeSuperChatTierColor(tier);
    final baseStyle = Theme.of(
      context,
    ).textTheme.bodyMedium?.copyWith(fontSize: this._textSize);
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text.rich(
                TextSpan(
                  style: baseStyle,
                  children: [
                    if (this.leading case final leading?)
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Padding(
                          padding: const EdgeInsets.only(right: AppSpacing.xs),
                          child: leading,
                        ),
                      ),
                    if (this.onAuthorTap == null) ...this._badgeSpans(),
                    this._authorSpan(context),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (amountDisplayString != null) ...[
              const SizedBox(width: AppSpacing.sm),
              Text(
                amountDisplayString,
                style: baseStyle?.copyWith(
                  // Tier hues remain on the card; the amount needs the normal
                  // foreground contrast in both light and dark themes.
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ],
        ),
        if (bodySpans.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.xs / 2),
          Text.rich(
            TextSpan(
              style: baseStyle,
              children: [
                if (this.message.isTombstoned) ...[
                  ...dimmedChatContentSpans(context, bodySpans),
                  this._deletedMarkerSpan(context),
                ] else
                  ...bodySpans,
              ],
            ),
          ),
        ],
      ],
    );

    final card = Container(
      key: key,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: tierColor.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(
          color: tierColor.withValues(alpha: 0.55),
          width: 1.0,
        ),
      ),
      child: content,
    );

    /// A tombstoned card keeps its structure but dims — the tier band is
    /// part of the message, not live content.
    return this.message.isTombstoned
        ? Opacity(opacity: 0.6, child: card)
        : card;
  }

  /// Member/system notice: small icon + author + one-line notice, with an
  /// optional comment line below (milestones carry a user comment).
  Widget _noticeRow(
    BuildContext context, {
    required IconData icon,
    required Color accent,
    required String notice,
    String? comment,

    /// Member notices name the author; pure system lines (chat ended)
    /// don't have a meaningful one.
    bool showAuthor = true,
  }) {
    final baseStyle = Theme.of(
      context,
    ).textTheme.bodyMedium?.copyWith(fontSize: this._textSize);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2.0),
          child: Icon(icon, size: 14.0, color: accent),
        ),
        const SizedBox(width: AppSpacing.xs),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text.rich(
                TextSpan(
                  style: baseStyle,
                  children: [
                    if (showAuthor) ...[
                      this._authorSpan(context),
                      const TextSpan(text: ' '),
                    ],
                    TextSpan(text: notice),
                  ],
                ),
              ),
              if (comment != null && comment.trim().isNotEmpty) ...[
                const SizedBox(height: AppSpacing.xs / 2),
                Text.rich(
                  TextSpan(
                    style: baseStyle,
                    children: youTubeEmojiTextSpans(
                      context,
                      comment,
                      emojiSize: this._emojiSize,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _pollCard(BuildContext context, YouTubePollMetadata metadata) {
    final baseStyle = Theme.of(
      context,
    ).textTheme.bodyMedium?.copyWith(fontSize: this._textSize);
    final mutedStyle = Theme.of(context).textTheme.bodySmall;
    return Container(
      key: const Key('yt-poll-card'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: StylingHelper.lightenDarkenColor(Theme.of(context).cardColor),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(
          color: Theme.of(context).dividerColor.withValues(alpha: 0.4),
          width: 1.0,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                CupertinoIcons.chart_bar,
                size: 14.0,
                color:
                    (Theme.of(context).extension<AppTextColors>() ??
                            AppTextColors.standard)
                        .textTertiary,
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  metadata.questionText ?? 'Poll',
                  style: baseStyle?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              if (metadata.status == 'closed')
                Text('closed', style: mutedStyle),
            ],
          ),
          for (final option in metadata.options)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs / 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(option.optionText ?? '', style: baseStyle),
                  ),

                  /// Tallies are owner-only in the API — show when present.
                  if (option.tally != null)
                    Text(option.tally!, style: mutedStyle),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildByType(BuildContext context) {
    final snippet = this.message.snippet;
    switch (this.message.type) {
      case YouTubeChatMessageType.superChat:
        final details = snippet.superChatDetails;
        final comment = details?.userComment;
        return this._tierCard(
          context,
          key: const Key('yt-super-chat-card'),
          tier: details?.tier ?? 0,
          amountDisplayString: details?.amountDisplayString,
          bodySpans: comment == null
              ? const []
              : youTubeEmojiTextSpans(
                  context,
                  comment,
                  emojiSize: this._emojiSize,
                ),
        );
      case YouTubeChatMessageType.superSticker:

        /// No sticker image exists in the API — alt text is all we get.
        final details = snippet.superStickerDetails;
        final altText = details?.superStickerMetadata?.altText;
        return this._tierCard(
          context,
          key: const Key('yt-super-sticker-card'),
          tier: details?.tier ?? 0,
          amountDisplayString: details?.amountDisplayString,
          bodySpans: [
            TextSpan(
              text: altText == null ? 'Sent a sticker' : 'Sent a sticker: ',
            ),
            if (altText != null)
              TextSpan(
                text: altText,
                style: const TextStyle(fontStyle: FontStyle.italic),
              ),
          ],
        );
      case YouTubeChatMessageType.newSponsor:
        final level = snippet.newSponsorDetails?.memberLevelName;
        return this._noticeRow(
          context,
          icon: JamIcons.star_f,
          accent: kYouTubeMemberAccent,
          notice: level == null
              ? 'became a member'
              : 'became a member ($level)',
        );
      case YouTubeChatMessageType.memberMilestone:
        final details = snippet.memberMilestoneChatDetails;
        final months = details?.memberMonth ?? 0;
        return this._noticeRow(
          context,
          icon: JamIcons.star_f,
          accent: kYouTubeMemberAccent,
          notice: months > 0
              ? 'has been a member for $months months'
              : 'celebrated a membership milestone',
          comment: details?.userComment,
        );
      case YouTubeChatMessageType.membershipGifting:
        final details = snippet.membershipGiftingDetails;
        final count = details?.giftMembershipsCount ?? 0;
        return this._noticeRow(
          context,
          icon: JamIcons.gift_f,
          accent: kYouTubeMemberAccent,
          notice: count > 0
              ? 'gifted $count ${details?.giftMembershipsLevelName ?? ''} memberships'
                    .replaceAll('  ', ' ')
              : 'gifted memberships',
        );
      case YouTubeChatMessageType.giftMembershipReceived:
        final level = snippet.giftMembershipReceivedDetails?.memberLevelName;
        return this._noticeRow(
          context,
          icon: JamIcons.gift_f,
          accent: kYouTubeMemberAccent,
          notice: level == null
              ? 'received a gift membership'
              : 'received a gift membership ($level)',
        );
      case YouTubeChatMessageType.poll:
        final metadata = snippet.pollDetails?.metadata;
        if (metadata == null) return const SizedBox.shrink();
        return this._pollCard(context, metadata);
      case YouTubeChatMessageType.sponsorOnlyModeStarted:
        return this._noticeRow(
          context,
          icon: JamIcons.shield_f,
          accent: kYouTubeMemberAccent,
          notice: 'turned on members-only mode',
        );
      case YouTubeChatMessageType.sponsorOnlyModeEnded:
        return this._noticeRow(
          context,
          icon: JamIcons.shield,
          accent:
              (Theme.of(context).extension<AppTextColors>() ??
                      AppTextColors.standard)
                  .textOrnament,
          notice: 'turned off members-only mode',
        );
      case YouTubeChatMessageType.chatEnded:
        return this._noticeRow(
          context,
          icon: CupertinoIcons.stop_circle,
          accent:
              (Theme.of(context).extension<AppTextColors>() ??
                      AppTextColors.standard)
                  .textOrnament,
          notice: 'Live chat has ended',
          showAuthor: false,
        );

      /// Lifecycle events (tombstone / userBanned) are consumed by the
      /// store — they never land in the message buffer as rows.
      case YouTubeChatMessageType.tombstone:
      case YouTubeChatMessageType.userBanned:
        return const SizedBox.shrink();
      case YouTubeChatMessageType.textMessage:
      case YouTubeChatMessageType.unknown:
        return this._textRow(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    /// Lifecycle pseudo-events render nothing at all — skip the padding
    /// and the long-press chrome too.
    if (this.message.type == YouTubeChatMessageType.tombstone ||
        this.message.type == YouTubeChatMessageType.userBanned) {
      return const SizedBox.shrink();
    }

    /// A code in the text: watch the emoji catalog, so one learned after
    /// the row was built swaps in its image
    final text =
        this.message.snippet.textMessageDetails?.messageText ??
        this.message.snippet.superChatDetails?.userComment ??
        this.message.snippet.memberMilestoneChatDetails?.userComment ??
        this.message.displayText ??
        '';
    final padded = Padding(
      padding: EdgeInsets.symmetric(vertical: this._spacing),
      child: mayHaveYouTubeEmoji(text) && youTubeEmojiStoreOrNull() != null
          ? Observer(builder: (context) => this._buildByType(context))
          : this._buildByType(context),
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
