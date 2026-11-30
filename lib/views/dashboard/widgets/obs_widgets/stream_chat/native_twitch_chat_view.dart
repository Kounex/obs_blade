import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:get_it/get_it.dart';
import 'package:obs_blade/shared/design/design.dart';
import 'package:obs_blade/shared/general/hive_builder.dart';
import 'package:obs_blade/stores/views/third_party_emotes.dart';
import 'package:obs_blade/stores/views/twitch_chat.dart';
import 'package:obs_blade/types/classes/twitch/chat_system_notice.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_chat_message.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_chat_notification.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/utils/styling_helper.dart';

import 'chat_notice_chrome.dart';
import 'chat_notice_visibility.dart';
import 'chat_message_jump.dart';
import 'chat_row_context.dart';
import 'chat_tombstone.dart';
import 'dialogs/chat_user_card_sheet.dart';
import 'dialogs/mod_action_sheet.dart';
import '../../../../../models/enums/chat_type.dart';
import 'chat_scrollback.dart';
import 'chat_type_brand.dart';
import 'native_chat_appearance.dart';
import 'native_chat_chrome.dart';
import 'pinned_chat_banner.dart';
import 'twitch_vote_banner.dart';
import 'twitch_chat_message_row.dart';
import 'twitch_chat_notification_row.dart';

/// Native read-only Twitch chat. Lives in the same dashboard slot the
/// WebView chat uses — driven by [TwitchChatStore]'s message buffer.
class NativeTwitchChatView extends StatefulWidget {
  /// Fired after a reply target gets set from a message sheet — the
  /// caller (owner of the input dock) uses it to focus the text field.
  final VoidCallback? onReplyTargetSet;

  const NativeTwitchChatView({super.key, this.onReplyTargetSet});

  @override
  State<NativeTwitchChatView> createState() => _NativeTwitchChatViewState();
}

class _NativeTwitchChatViewState extends State<NativeTwitchChatView> {
  final ScrollController _scrollController = ScrollController();
  final ChatRowParity _rowParity = ChatRowParity();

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

  /// Ids of deleted messages whose actor reveal is expanded — toggled by
  /// tapping the row. Survives lifecycle rebuilds; dead ids (evicted,
  /// logged out) never render, so the set stays session-bounded.
  final Set<String> _expandedDeletedIds = <String>{};

  /// Message targeted by the open mod sheet (gray wash while sheet is up).
  /// Hold wash during the press is local to the row — do not setState here
  /// or username/link [Pressable]s get disposed mid-gesture.
  String? _modTargetMessageId;

  TwitchChatStore get _store => GetIt.instance<TwitchChatStore>();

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

  Future<void> _openModActions(ChatMessageEvent event) async {
    this.setState(() => this._modTargetMessageId = event.messageId);
    try {
      await showModActionSheet(
        this.context,
        event,
        onReply: this._store.canWriteChat ? () => this._replyTo(event) : null,
      );
    } finally {
      if (this.mounted) {
        this.setState(() => this._modTargetMessageId = null);
      }
    }
  }

  /// Non-mod long-press: Copy always, plus Reply when the account may
  /// write chat (fully read-only viewers just get Copy).
  Future<void> _openReplyActions(ChatMessageEvent event) async {
    this.setState(() => this._modTargetMessageId = event.messageId);
    try {
      await showMessageActionSheet(
        this.context,
        authorName: event.chatterUserName,
        messageText: event.message.text,
        userListName: event.chatterUserLogin,
        onReply: this._store.canWriteChat ? () => this._replyTo(event) : null,
      );
    } finally {
      if (this.mounted) {
        this.setState(() => this._modTargetMessageId = null);
      }
    }
  }

  /// Target the next sent message at [event] (reply strip appears) and
  /// let the caller focus the input dock.
  void _replyTo(ChatMessageEvent event) {
    this._store.setReplyTarget(event);
    this.widget.onReplyTargetSet?.call();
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
  /// so we never race a post-frame stick-to-bottom jump (that combo could
  /// leave pixels past [maxScrollExtent] and throw every rebuild).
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

    /// Layout may still be settling after the chip disappears — one
    /// follow-up jump is enough (not a per-rebuild schedule).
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

        /// Tracked so the visible list rebuilds once when third-party
        /// emote catalogs land (pop-in) — rows resolve tokens
        /// non-reactively at build time, so this read is the only
        /// rebuild trigger.
        // ignore: unused_local_variable
        final emoteCatalogVersion =
            GetIt.instance<ThirdPartyEmoteStore>().catalogVersion;

        /// The rows' room. Building it reads [lifecycleVersion], so
        /// lifecycle changes (tombstones, /clear banner, chat
        /// notifications) rebuild the list — notices live in a plain
        /// List, so this version read is their only trigger.
        final room = ChatRowContext.twitch(this._store);

        /// A mentions-sheet jump waiting for this room (tracked read)
        final jumpRequest = ChatMessageJump.pendingFor(
          ChatType.Twitch,
          room.sourceChannel,
        );

        /// Include notices — an announce-only buffer must not stick on
        /// "waiting for messages…" until a PRIVMSG arrives.
        final items = this._store.messagesWithNotices();
        final timelineEmpty = items.isEmpty;

        if (connection == TwitchChatConnectionState.connecting &&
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
                  'Connecting to Twitch chat…',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          );
        }

        if (connection == TwitchChatConnectionState.failed && timelineEmpty) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.xl,
                  ),
                  child: Text(
                    this._store.chatError ?? 'Could not connect to Twitch chat',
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

        if (timelineEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.xl),
              child: Text(
                'Connected - waiting for messages…',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          );
        }

        /// Stick to bottom only when the timeline length changes while
        /// pinned — not on every Observer rebuild (lifecycle/emote/etc.),
        /// which used to schedule a jump every frame and could race the
        /// pause-chip resume path into an overscrolled, exception-spamming
        /// state. Tombstones don't change the count (no jump / unread);
        /// a /clear banner does.
        final newest = switch (items.isEmpty ? null : items.last) {
          /// Messages by id — an in-place upgrade (first-message flag)
          /// of the newest row is not a new arrival.
          final ChatMessageEvent event => event.messageId,
          final other => other,
        };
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
          buffered: this._store.messages.length,
          keyOf: (item) => item is ChatMessageEvent ? item.messageId : item,
        );

        /// Tracked so the pinned-message banner appears/clears with the
        /// store's refetch (connect/switch and local pin mutations).
        final pinned = this._store.pinnedMessage;

        /// Toggle changes re-filter badges and re-render emote tokens in
        /// place; row-level Observers pick up badge catalog arrivals
        /// (emote catalog arrivals ride the outer Observer's
        /// catalogVersion read above).
        final timeline = HiveBuilder<dynamic>(
          hiveKey: HiveKeys.Settings,
          rebuildKeys: const [
            SettingsKeys.TwitchChatBadgeBroadcaster,
            SettingsKeys.TwitchChatBadgeModerator,
            SettingsKeys.TwitchChatBadgeVip,
            SettingsKeys.TwitchChatBadgeSubscriber,
            SettingsKeys.TwitchChatBadgeFounder,
            SettingsKeys.TwitchChatBadgeBits,
            SettingsKeys.TwitchChatBadgeOther,
            SettingsKeys.TwitchChatThirdPartyEmotes,
            SettingsKeys.TwitchChatTextSize,
            SettingsKeys.TwitchChatEmoteSize,
            SettingsKeys.TwitchChatMessageSpacing,
            SettingsKeys.TwitchChatMessageSeparators,
            SettingsKeys.ChatShowTimestamps,
            SettingsKeys.ChatAlternateRows,
            SettingsKeys.ChatReadableNameColors,
            SettingsKeys.ChatHighlightSelfMention,
            SettingsKeys.ChatHighlightKeywords,
            ...ChatFilterSettings.keys,
            SettingsKeys.TwitchChatNoticeSubs,
            SettingsKeys.TwitchChatNoticeStreaks,
            SettingsKeys.TwitchChatNoticeRaids,
            SettingsKeys.TwitchChatNoticeAnnouncements,
            SettingsKeys.TwitchChatNoticeBitsBadge,
            SettingsKeys.TwitchChatNoticeCharity,
            SettingsKeys.TwitchChatNoticeModiversary,
            SettingsKeys.TwitchChatNoticeOther,
            SettingsKeys.TwitchChatNoticeFirstMessage,
          ],
          builder: (context, settingsBox, child) {
            final separators = NativeChatAppearance.separators(settingsBox);

            /// Announce bodies render on the banner — drop the twin
            /// `channel.chat.message` with the same id so it doesn't show
            /// as a plain line under the notice.
            final announceBodyIds = <String>{
              for (final item in shown)
                if (item is ChatNotificationNotice &&
                    chatNoticeChrome(item.event.noticeType).color ==
                        ChatNoticeColorSeed.announce &&
                    item.event.message != null &&
                    item.event.message!.text.trim().isNotEmpty)
                  item.event.messageId,
            };
            final filters = ChatFilterSettings.of(settingsBox);
            final visibleItems = shown.where((item) {
              if (item is ChatNotificationNotice) {
                return isChatNoticeTypeVisible(
                  settingsBox,
                  item.event.noticeType,
                );
              }
              if (item is ChatMessageEvent) {
                if (announceBodyIds.contains(item.messageId)) return false;
                if (filters.hides([
                  item.chatterUserLogin,
                  item.chatterUserName,
                ], item.message.text)) {
                  return false;
                }
              }
              return true;
            }).toList();
            final chatMessageIds = {
              for (final item in visibleItems)
                if (item is ChatMessageEvent) item.messageId,
            };
            this._jump.handle(jumpRequest, [
              for (final item in visibleItems)
                item is ChatMessageEvent ? item.messageId : null,
            ]);
            final historyDivider = chatHistoryDividerIndex([
              for (final item in visibleItems)
                item is ChatMessageEvent && item.isHistorical,
            ]);
            final brand = ChatType.Twitch.brandColor!;
            final alternate = NativeChatAppearance.alternateRows(settingsBox);
            final tinted = alternate
                ? this._rowParity.assign([
                    for (final item in visibleItems)
                      item is ChatMessageEvent ? item.messageId : '',
                  ])
                : null;

            /// Row identity, same scheme as CombinedChatStore's item keys:
            /// with the keys on the outermost row widget and
            /// [ListView.findItemIndexCallback] below, a row follows its
            /// message across the cap's eviction shift instead of
            /// rematching by index (which replayed the notice rows'
            /// entrance on every arrival).
            String keyOf(Object item) => switch (item) {
              final ChatMessageEvent event => 'twitch:${event.messageId}',
              final ChatNotificationNotice notice =>
                'twitch:notice:${notice.event.messageId}',
              final ChatSystemNotice notice =>
                'twitch:system:${notice.kind.name}:${notice.afterSeq}',
              _ => 'twitch:other:${identityHashCode(item)}',
            };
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
                        (item) => keyOf(item) == key.value,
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
                    final item = visibleItems[index];
                    final rowKey = ValueKey(keyOf(item));
                    Widget keyed(Widget row) =>
                        KeyedSubtree(key: rowKey, child: row);
                    if (item is ChatSystemNotice) {
                      return keyed(
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: AppSpacing.sm,
                          ),
                          child: Row(
                            children: [
                              const Expanded(child: Divider()),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AppSpacing.sm,
                                ),
                                child: Text(
                                  'Chat was cleared by a moderator',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                              const Expanded(child: Divider()),
                            ],
                          ),
                        ),
                      );
                    }
                    if (item is ChatNotificationNotice) {
                      final next = index + 1 < visibleItems.length
                          ? visibleItems[index + 1]
                          : null;
                      final announce =
                          chatNoticeChrome(item.event.noticeType).color ==
                          ChatNoticeColorSeed.announce;

                      /// Announce chrome is self-contained (Twitch doesn't
                      /// paint the next PRIVMSG with announce rails). Other
                      /// notices may continue the accent onto the chatter's
                      /// following line.
                      final continues =
                          !announce &&
                          next is ChatMessageEvent &&
                          next.chatterUserId == item.event.chatterUserId;
                      final attachedOnNotice =
                          item.event.message != null &&
                          item.event.message!.text.trim().isNotEmpty;
                      return keyed(
                        TwitchChatNotificationRow(
                          event: item.event,
                          settingsBox: settingsBox,
                          accentContinues: continues,

                          /// Prefer the body on the announce banner; hide the
                          /// duplicate `channel.chat.message` with the same id
                          /// below. Other notices keep the prior split layout.
                          showAttachedMessage: announce
                              ? attachedOnNotice
                              : !chatMessageIds.contains(item.event.messageId),
                          room: room,
                          onAuthorTap: () => showChatUserCardSheet(
                            context,
                            userId: item.event.chatterUserId,
                          ),
                          onMentionTap: (userId) =>
                              showChatUserCardSheet(context, userId: userId),
                        ),
                      );
                    }
                    final event = item as ChatMessageEvent;
                    final actor = this._store.deletedMessageActor(
                      event.messageId,
                    );
                    final deleted = this._store.isMessageDeleted(
                      event.messageId,
                    );
                    final tombstone = this._store.tombstoneInfo(
                      event.messageId,
                    );
                    Color? accent;
                    if (index > 0) {
                      final prev = visibleItems[index - 1];
                      if (prev is ChatNotificationNotice &&
                          prev.event.chatterUserId == event.chatterUserId) {
                        final seed = chatNoticeChrome(
                          prev.event.noticeType,
                        ).color;

                        /// Announce → next chat must not keep an orange strip.
                        if (seed != ChatNoticeColorSeed.announce) {
                          accent = chatNoticeAccentColor(seed);
                        }
                      }
                    }

                    final row = TwitchChatMessageRow(
                      event: event,
                      settingsBox: settingsBox,
                      isDeleted: deleted,
                      deletedMarker: tombstone == null
                          ? ' -Deleted'
                          : chatTombstoneMarker(tombstone),
                      deletedActor: actor,
                      isDeletedExpanded: this._expandedDeletedIds.contains(
                        event.messageId,
                      ),
                      accentBarColor: accent,
                      room: room,
                      onDeletedTap: actor == null
                          ? null
                          : () => setState(() {
                              final id = event.messageId;
                              if (!this._expandedDeletedIds.remove(id)) {
                                this._expandedDeletedIds.add(id);
                              }
                            }),

                      onAuthorTap: () => showChatUserCardSheet(
                        context,
                        userId: event.chatterUserId,
                      ),
                      onMentionTap: (userId) =>
                          showChatUserCardSheet(context, userId: userId),
                      highlighted: this._modTargetMessageId == event.messageId,
                      onMessageLongPress: deleted
                          ? null
                          : (room.canModerate
                                ? () => this._openModActions(event)
                                : () => this._openReplyActions(event)),
                    );
                    final withTint = tinted == null
                        ? row
                        : chatAlternateRow(context, tinted[index], row);
                    final gapBoundary = this._store.resumeGapBoundaries
                        .contains(event.messageId);
                    return keyed(
                      this._jump.wrap(
                        event.messageId,
                        index == historyDivider || gapBoundary
                            ? Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (gapBoundary)
                                    ChatResumeGapDivider(color: brand),
                                  if (index == historyDivider)
                                    ChatHistoryDivider(color: brand),
                                  withTint,
                                ],
                              )
                            : withTint,
                      ),
                    );
                  },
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

        /// Read here, inside the Observer (the banner stack builds later)
        final canUnpin = this._store.canModerateSelectedChannel;

        /// The own channel's running poll stacks above the pin
        return TwitchVoteBannerStack(
          enabled: this._store.isViewingOwnChannel,
          builder: (context, topOffset) => pinned == null
              ? Column(children: [Expanded(child: timeline)])
              : PinnedChatBanner(
                  messageId: pinned.messageId,
                  senderName: pinned.senderUserName,
                  text: pinned.message.text,
                  onUnpin: canUnpin ? this._store.unpinMessage : null,
                  topOffset: topOffset,
                  child: timeline,
                ),
        );
      },
    );
  }
}
