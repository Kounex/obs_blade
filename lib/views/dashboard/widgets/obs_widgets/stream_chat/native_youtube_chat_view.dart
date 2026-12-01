import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:get_it/get_it.dart';
import 'package:obs_blade/shared/design/design.dart';
import 'package:obs_blade/shared/general/hive_builder.dart';
import 'package:obs_blade/stores/views/youtube_chat.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/utils/styling_helper.dart';
import 'package:obs_blade/utils/youtube_target.dart';

import 'dialogs/mod_action_sheet.dart';
import 'dialogs/youtube_mod_action_sheet.dart';
import 'dialogs/youtube_user_card_sheet.dart';
import '../../../../../models/enums/chat_type.dart';
import 'chat_scrollback.dart';
import 'chat_type_brand.dart';
import 'native_chat_appearance.dart';
import 'native_chat_chrome.dart';
import 'chat_message_jump.dart';
import 'chat_row_context.dart';
import 'youtube_chat_message_row.dart';

/// Native YouTube chat timeline, driven by [YouTubeChatStore]'s message
/// buffer (REST polling — reads work signed-out once an API key is
/// configured). Mirrors [NativeTwitchChatView]'s scroll/pin logic and
/// pause chip; no notices/pin/emote layers — YouTube's API surface for
/// those is either absent or not wired this wave.
class NativeYouTubeChatView extends StatefulWidget {
  /// Puts `@handle ` into the chat input (the message sheet's Mention
  /// row). Null hides Mention - e.g. a host without an input.
  final void Function(String handle)? onMention;

  const NativeYouTubeChatView({super.key, this.onMention});

  @override
  State<NativeYouTubeChatView> createState() => _NativeYouTubeChatViewState();
}

class _NativeYouTubeChatViewState extends State<NativeYouTubeChatView> {
  final ScrollController _scrollController = ScrollController();
  final ChatRowParity _rowParity = ChatRowParity();

  /// Empty-timeline copy for a channel entry between streams — a lookup
  /// failure (network / consent wall) stays visible in [chatError].
  String _awaitingStreamCopy() {
    /// The entry's name (the own entry: its channel title) - the target's
    /// own form is a bare `UC…` id for channel-id entries
    final selected = this._store.selectedChannel;
    final name = selected != null && selected.target is YouTubeChannelTarget
        ? selected.displayName
        : 'This channel';

    /// The own channel answered "live streaming not turned on" - not
    /// live, and it won't be until that changes
    if (this._store.isViewingOwnChannel &&
        this._store.ownLiveStreamingNotEnabled) {
      return '$name can\'t go live yet: live streaming isn\'t turned on for '
          'this channel (YouTube Studio → Create → Go live). The chat '
          'connects on its own once you stream.';
    }
    final lookupError = this._store.chatError;
    return lookupError != null
        ? '$lookupError - retrying shortly.'
        : '$name isn\'t live right now. The chat connects on its own as soon '
              'as the next stream starts.';
  }

  /// Pinned to the newest message until the user scrolls up
  bool _pinnedToBottom = true;
  bool _unreadWhileScrolledUp = false;
  int _lastRenderedCount = 0;

  /// Identity of the newest rendered item. At the buffer cap every new
  /// row evicts one from the front, so the count stays flat — the tail
  /// changing is what says "new content arrived".
  Object? _lastRenderedNewest;

  /// Messages that arrived since scrolling up — shown inline on the pill
  /// (`"3 new messages ↓"`). Resets whenever [_unreadWhileScrolledUp]
  /// clears.
  int _unreadCount = 0;

  /// Message targeted by the open mod sheet (gray wash while sheet is up).
  String? _modTargetMessageId;

  YouTubeChatStore get _store => GetIt.instance<YouTubeChatStore>();

  /// Scrolled up: the store stops dropping rows above the reader
  late final ChatScrollback _scrollback = ChatScrollback(
    hold: () => this._store.holdScrollback(),
    release: () => this._store.releaseScrollback(),
  );

  /// A tap in the mentions sheet: scroll to the message and flash it
  late final ChatMessageJump _jump = ChatMessageJump(
    controller: this._scrollController,
    onUnpin: this._leaveBottomForJump,
    setState: this.setState,
  );

  /// The jump reads back from the newest row - like a reader scrolling up
  void _leaveBottomForJump() {
    if (!this.mounted) return;
    this.setState(() => this._pinnedToBottom = false);
    this._scrollback.update(scrolledUp: true);
  }

  Future<void> _openModActions(String messageId) async {
    final index = this._store.messages.indexWhere(
      (message) => message.id == messageId,
    );
    if (index < 0) return;
    final message = this._store.messages[index];
    final handle = message.mentionHandle;
    final mention = this.widget.onMention;
    this.setState(() => this._modTargetMessageId = messageId);
    try {
      await showYouTubeModActionSheet(
        this.context,
        message,
        onMention:
            mention == null ||
                handle == null ||
                /// The field is locked while a send runs, and the sent
                /// text is still in it - a mention would join that text
                /// and survive the send's clear
                this._store.sendingChat ||
                message.authorChannelId == this._store.selfChannelId
            ? null
            : () => mention(handle),
      );
    } finally {
      if (this.mounted) {
        this.setState(() => this._modTargetMessageId = null);
      }
    }
  }

  /// Read-only long-press (not a moderator/signed out): Copy only — there
  /// is nothing to reply with here (YouTube reads work signed-out).
  Future<void> _openReadOnlyActions(String messageId) async {
    final index = this._store.messages.indexWhere(
      (message) => message.id == messageId,
    );
    if (index < 0) return;
    final message = this._store.messages[index];
    this.setState(() => this._modTargetMessageId = messageId);
    try {
      await showMessageActionSheet(
        this.context,
        authorName: message.authorName ?? 'this user',
        messageText: message.copyText,
      );
    } finally {
      if (this.mounted) {
        this.setState(() => this._modTargetMessageId = null);
      }
    }
  }

  @override
  void initState() {
    super.initState();
    this._scrollController.addListener(this._onScroll);
  }

  void _onScroll() {
    if (!this._scrollController.hasClients) return;
    final position = this._scrollController.position;
    if (!position.hasContentDimensions) return;
    final atBottom = position.pixels >= position.maxScrollExtent - 24.0;
    if (atBottom && !this._pinnedToBottom) {
      setState(() {
        this._pinnedToBottom = true;
        this._unreadWhileScrolledUp = false;
        this._unreadCount = 0;
      });
    } else if (!atBottom && this._pinnedToBottom) {
      setState(() => this._pinnedToBottom = false);
    }
    this._scrollback.update(scrolledUp: !this._pinnedToBottom);
  }

  /// Instant pin to the newest message. Prefer [jumpTo] over [animateTo]
  /// so we never race a post-frame stick-to-bottom jump.
  void _jumpToBottomIfPossible() {
    if (!this.mounted || !this._scrollController.hasClients) return;
    final position = this._scrollController.position;
    if (!position.hasContentDimensions) return;
    final target = position.maxScrollExtent;
    if ((position.pixels - target).abs() < 0.5) return;
    position.jumpTo(target);
  }

  void _resumePinnedToBottom() {
    setState(() {
      this._pinnedToBottom = true;
      this._unreadWhileScrolledUp = false;
      this._unreadCount = 0;
    });
    this._scrollback.update(scrolledUp: false);
    this._jumpToBottomIfPossible();
    SchedulerBinding.instance.addPostFrameCallback((_) {
      this._jumpToBottomIfPossible();
    });
  }

  @override
  void dispose() {
    this._jump.dispose();
    this._scrollback.dispose();
    this._scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Observer(
      builder: (_) {
        final connection = this._store.chatConnection;

        /// Reading the observable list tracks it — tombstones mutate
        /// entries in place, so also read the length for the pin logic.
        final items = this._store.messages.toList();
        final timelineEmpty = items.isEmpty;

        if (connection == YouTubeChatConnectionState.connecting &&
            timelineEmpty) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                StylingHelper.isApple(context)
                    ? const CupertinoActivityIndicator()
                    : const CircularProgressIndicator(),
                const SizedBox(height: AppSpacing.md),
                Text(
                  'Connecting to YouTube chat…',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          );
        }

        if (connection == YouTubeChatConnectionState.error && timelineEmpty) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.xl,
                  ),
                  child: Text(
                    this._store.chatError ??
                        'Could not connect to YouTube chat',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Pressable(
                  haptic: true,
                  onTap: () => this._store.connectChat(),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.lg,
                      vertical: AppSpacing.sm,
                    ),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.secondary,
                      borderRadius: AppRadius.pill,
                    ),
                    child: Text(
                      'Retry',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Colors.white,
                        fontSize: 17.0,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        }

        final awaitingStream = this._store.awaitingLiveStream;
        if (timelineEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.xl),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    /// `offline` = no active live chat (not live / chat
                    /// disabled) — a normal state, not an error. Channel
                    /// entries keep watching for the next stream.
                    awaitingStream
                        ? this._awaitingStreamCopy()
                        : connection == YouTubeChatConnectionState.offline
                        ? 'No active live chat - the stream is offline or chat is disabled.'
                        : 'Connected - waiting for messages…',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (awaitingStream) ...[
                    const SizedBox(height: AppSpacing.md),
                    _CheckNowButton(onTap: this._store.recheckLiveNow),
                  ],
                ],
              ),
            ),
          );
        }

        /// Stick to bottom only when the timeline length changes while
        /// pinned — tombstones don't change the count (no jump / unread).
        final newest = items.isEmpty ? null : items.last.id;
        final countChanged =
            items.length != this._lastRenderedCount ||
            newest != this._lastRenderedNewest;
        if (this._pinnedToBottom) {
          this._unreadWhileScrolledUp = false;
          this._unreadCount = 0;
          if (countChanged) {
            SchedulerBinding.instance.addPostFrameCallback((_) {
              this._jumpToBottomIfPossible();
            });
          }
        } else if (countChanged) {
          /// At the cap the count stays flat — at least one row arrived.
          final grown = items.length - this._lastRenderedCount;
          final added = grown > 0
              ? grown
              : (newest != this._lastRenderedNewest ? 1 : 0);
          SchedulerBinding.instance.addPostFrameCallback((_) {
            if (this.mounted) {
              setState(() {
                this._unreadWhileScrolledUp = true;
                if (added > 0) this._unreadCount += added;
              });
            }
          });
        }
        this._lastRenderedCount = items.length;
        this._lastRenderedNewest = newest;

        /// What the list shows - the live rows, or the rows it stopped
        /// at while scrolled up (the unread count above stays live)
        final shown = this._scrollback.rows(
          items,
          buffered: items.length,
          keyOf: (message) => message.id,
        );

        /// The rows' room. Signed-in users get the mod long-press
        /// ([ChatRowContext.canModerate]) — YouTube has no cheap mod
        /// lookup, so a non-mod's action 403s into the snackbar (plan §7).
        /// Signed-out/read-only viewers still get a Copy-only long-press
        /// via [_openReadOnlyActions].
        final room = ChatRowContext.youTube(this._store);

        /// A mentions-sheet jump waiting for this room (tracked read)
        final jumpRequest = ChatMessageJump.pendingFor(
          ChatType.YouTube,
          room.sourceChannel,
        );

        /// Appearance toggles re-render in place (shared keys with the
        /// Twitch engine — the appearance options sheet is reused as-is).
        return HiveBuilder<dynamic>(
          hiveKey: HiveKeys.Settings,
          rebuildKeys: const [
            SettingsKeys.TwitchChatTextSize,
            SettingsKeys.TwitchChatMessageSpacing,
            SettingsKeys.TwitchChatMessageSeparators,
            SettingsKeys.ChatShowTimestamps,
            SettingsKeys.ChatAlternateRows,
            SettingsKeys.ChatReadableNameColors,
            SettingsKeys.ChatHighlightSelfMention,
            SettingsKeys.ChatHighlightKeywords,
            ...ChatFilterSettings.keys,
          ],
          builder: (context, settingsBox, child) {
            final separators = NativeChatAppearance.separators(settingsBox);
            final filters = ChatFilterSettings.of(settingsBox);
            final visibleItems = shown
                .where(
                  (message) => !filters.hides(
                    [message.authorName],
                    message.snippet.textMessageDetails?.messageText ??
                        message.displayText ??
                        '',
                  ),
                )
                .toList();
            this._jump.handle(jumpRequest, [
              for (final message in visibleItems) message.id,
            ]);
            final historyDivider = chatHistoryDividerIndex([
              for (final message in visibleItems) message.isHistorical,
            ]);
            final brand = ChatType.YouTube.brandColor!;
            final tinted = NativeChatAppearance.alternateRows(settingsBox)
                ? this._rowParity.assign([
                    for (final message in visibleItems) message.id,
                  ])
                : null;
            return Stack(
              children: [
                ListView.separated(
                  controller: this._scrollController,
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                    vertical: AppSpacing.xs,
                  ),
                  itemCount: visibleItems.length,
                  findItemIndexCallback: (key) {
                    if (key is ValueKey<String>) {
                      final index = visibleItems.indexWhere(
                        (message) => message.id == key.value,
                      );
                      return index < 0 ? null : index;
                    }
                    return null;
                  },
                  separatorBuilder: (context, index) => separators
                      ? Divider(
                          height: 1.0,
                          thickness: 0.5,
                          color: Theme.of(
                            context,
                          ).dividerColor.withValues(alpha: 0.35),
                        )
                      : const SizedBox.shrink(),
                  itemBuilder: (context, index) {
                    final message = visibleItems[index];
                    final channelId = message.authorChannelId;
                    final row = YouTubeChatMessageRow(
                      message: message,
                      settingsBox: settingsBox,
                      room: room,
                      highlighted: this._modTargetMessageId == message.id,
                      onMentionTap: (id) =>
                          showYouTubeUserCardSheet(context, channelId: id),
                      onMessageLongPress: message.isTombstoned
                          ? null
                          /// Author-less rows ("Live chat has ended") have
                          /// no one to moderate - Copy at most
                          : (room.canModerate && channelId != null
                                ? () => this._openModActions(message.id)
                                : (message.copyText.isNotEmpty
                                      ? () => this._openReadOnlyActions(
                                          message.id,
                                        )
                                      : null)),
                      onAuthorTap: channelId == null
                          ? null
                          : () => showYouTubeUserCardSheet(
                              context,
                              channelId: channelId,
                              fallbackName: message.authorName,
                              fallbackAvatarUrl: message.authorProfileImageUrl,
                            ),
                    );
                    final withTint = tinted == null
                        ? row
                        : chatAlternateRow(context, tinted[index], row);

                    /// Keyed on the outermost wrapper, so the tint/divider
                    /// variants don't break the sliver's child matching.
                    return KeyedSubtree(
                      key: ValueKey(message.id),
                      child: this._jump.wrap(
                        message.id,
                        index == historyDivider
                            ? Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  ChatHistoryDivider(color: brand),
                                  withTint,
                                ],
                              )
                            : withTint,
                      ),
                    );
                  },
                ),
                if (awaitingStream)
                  Positioned(
                    left: 0,
                    right: 0,
                    top: AppSpacing.sm,
                    child: Center(
                      child: _BetweenStreamsPill(
                        onTap: this._store.recheckLiveNow,
                      ),
                    ),
                  ),
                if (!this._pinnedToBottom)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: AppSpacing.sm,
                    child: Center(
                      child: NativeChatScrollPill(
                        hasNewMessages: this._unreadWhileScrolledUp,
                        newMessageCount: this._unreadCount,
                        onTap: this._resumePinnedToBottom,
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}

/// Glass pill over a timeline whose stream ended — the store is watching
/// the channel for its next stream; tap skips the wait.
class _BetweenStreamsPill extends StatelessWidget {
  final VoidCallback onTap;

  const _BetweenStreamsPill({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Pressable(
      haptic: true,
      onTap: this.onTap,
      child: ClipRRect(
        borderRadius: AppRadius.pill,
        child: GlassBar(
          contentEdge: GlassBarEdge.bottom,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.xs,
            ),
            child: Text(
              'Stream ended - waiting for the next one · Check now',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ),
      ),
    );
  }
}

class _CheckNowButton extends StatelessWidget {
  final VoidCallback onTap;

  const _CheckNowButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Pressable(
      haptic: true,
      onTap: this.onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.secondary,
          borderRadius: AppRadius.pill,
        ),
        child: Text(
          'Check now',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: Colors.white,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}
