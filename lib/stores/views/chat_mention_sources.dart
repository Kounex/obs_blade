import 'package:mobx/mobx.dart';

import '../../models/enums/chat_type.dart';
import '../../types/classes/kick/kick_chat_message.dart';
import '../../types/classes/twitch/eventsub/channel_chat_message.dart';
import '../../types/classes/youtube/youtube_chat_message.dart';
import 'chat_history.dart';
import 'kick_chat.dart';
import 'twitch_chat.dart';
import 'youtube_chat.dart';

/// One platform store as the cross-room views read it (the mentions view
/// [ChatMentionsStore], chat search's `ChatSearchController`):
/// its live list (observed for arrivals), every room it buffers, and how
/// to read a row - the platform specifics in one small class each, so the
/// store itself stays platform-agnostic and the big chat stores only grow
/// the read accessors ([TwitchChatStore.bufferedRooms] & co.).
///
/// Room keys are the store's own: Twitch broadcaster id, Kick slug,
/// YouTube channel entry label - the keys the session history and
/// [ChatRowContext]'s channel argument use too.
abstract class ChatMentionSource<T extends Object> {
  ChatType get platform;

  /// The same platform in [ChatHistoryStore]'s terms (eviction signals).
  ChatHistoryPlatform get historyPlatform;

  /// The selected room's rows - observed for arrivals, in-place updates
  /// (tombstones) and removals.
  ObservableList<T> get live;

  /// The room a row arriving in [live] right now belongs to.
  String? roomOfLive(T message);

  /// The room [live] shows now (selection), null before one is picked.
  String? get selectedRoom;

  /// Every buffered room's rows (the selected room's live list included).
  Map<String, List<T>> bufferedRooms();

  String idOf(T message);

  /// [idOf] for a row typed only as [Object] (eviction signals).
  String? idOfAny(Object message) => message is T ? this.idOf(message) : null;

  DateTime? atOf(T message);

  /// The text the highlight rule reads - null for rows that aren't a
  /// chat message by someone (system rows, authorless events): those are
  /// never listed.
  String? contentOf(T message);

  /// The author's names as the highlight / ignore lists match them.
  List<String?> authorNamesOf(T message);

  /// Sent by the signed-in account - never listed (your own message
  /// naming yourself is no mention).
  bool isOwn(T message);

  /// Backfilled history (said before this session joined): listed, but
  /// not counted as new.
  bool isHistorical(T message);

  /// A first-time chatter's message (search's `is:first-msg`) - only
  /// Twitch marks them (IRC `first-msg`, `user_intro`).
  bool isFirstMessage(T message) => false;

  /// Deleted / purged as the live buffer shows it now.
  bool isDeleted(T message);

  /// The signed-in account's names on this platform (self mentions).
  List<String?> get selfNames;

  /// An observable read that changes with the signed-in identity - a
  /// change re-matches this platform's rows (new self names).
  Object? identity();

  /// What the pickers call [room] - a name, never an id.
  String roomName(String room);

  /// Whether this platform has a sign-in right now (the mentions sheet's
  /// "signed out everywhere" state).
  bool get signedIn;
}

class TwitchMentionSource extends ChatMentionSource<ChatMessageEvent> {
  final TwitchChatStore store;

  TwitchMentionSource(this.store);

  @override
  ChatType get platform => ChatType.Twitch;

  @override
  ChatHistoryPlatform get historyPlatform => ChatHistoryPlatform.twitch;

  @override
  ObservableList<ChatMessageEvent> get live => this.store.messages;

  /// The event's own room - Twitch restores a room's rows after an await,
  /// when the selection already names the next one.
  @override
  String? roomOfLive(ChatMessageEvent message) => message.broadcasterUserId;

  @override
  String? get selectedRoom =>
      this.store.selectedChannelId ?? this.store.user?.id;

  @override
  Map<String, List<ChatMessageEvent>> bufferedRooms() =>
      this.store.bufferedRooms();

  @override
  String idOf(ChatMessageEvent message) => message.messageId;

  @override
  DateTime? atOf(ChatMessageEvent message) => message.receivedAt;

  @override
  String? contentOf(ChatMessageEvent message) => message.message.text;

  @override
  List<String?> authorNamesOf(ChatMessageEvent message) => [
    message.chatterUserLogin,
    message.chatterUserName,
  ];

  @override
  bool isOwn(ChatMessageEvent message) =>
      message.chatterUserId == this.store.user?.id;

  @override
  bool isHistorical(ChatMessageEvent message) => message.isHistorical;

  @override
  bool isFirstMessage(ChatMessageEvent message) => message.isFirstMessage;

  /// Twitch keeps deletes beside the rows, not on them.
  @override
  bool isDeleted(ChatMessageEvent message) =>
      this.store.isMessageDeleted(message.messageId);

  @override
  List<String?> get selfNames => [
    this.store.user?.login,
    this.store.user?.displayName,
  ];

  @override
  Object? identity() => (
    this.store.user?.id,
    this.store.user?.login,
    this.store.user?.displayName,
  );

  @override
  String roomName(String room) {
    final user = this.store.user;
    if (user != null && room == user.id) return user.displayName ?? user.login;
    for (final ref in this.store.channels) {
      if (ref.id == room) return ref.displayName;
    }
    return 'Twitch channel';
  }

  @override
  bool get signedIn => this.store.isLoggedIn;
}

class KickMentionSource extends ChatMentionSource<KickChatMessage> {
  final KickChatStore store;

  KickMentionSource(this.store);

  @override
  ChatType get platform => ChatType.Kick;

  @override
  ChatHistoryPlatform get historyPlatform => ChatHistoryPlatform.kick;

  @override
  ObservableList<KickChatMessage> get live => this.store.messages;

  /// A switch sets the selection before it swaps the rows, synchronously.
  @override
  String? roomOfLive(KickChatMessage message) => this.store.selectedChannelSlug;

  @override
  String? get selectedRoom => this.store.selectedChannelSlug;

  @override
  Map<String, List<KickChatMessage>> bufferedRooms() =>
      this.store.bufferedRooms();

  @override
  String idOf(KickChatMessage message) => message.id;

  @override
  DateTime? atOf(KickChatMessage message) => message.createdAt;

  @override
  String? contentOf(KickChatMessage message) =>
      message.type == KickChatMessageType.system || message.sender == null
      ? null
      : message.content;

  @override
  List<String?> authorNamesOf(KickChatMessage message) => [
    message.sender?.username,
    message.sender?.slug,
  ];

  @override
  bool isOwn(KickChatMessage message) {
    final self = this.store.selfUserId;
    return self != null && message.sender?.id == self;
  }

  @override
  bool isHistorical(KickChatMessage message) => message.isHistorical;

  @override
  bool isDeleted(KickChatMessage message) => message.isTombstoned;

  @override
  List<String?> get selfNames => [this.store.selfUsername];

  @override
  Object? identity() => this.store.authState;

  @override
  String roomName(String room) => room;

  @override
  bool get signedIn => this.store.isSignedInState;
}

class YouTubeMentionSource extends ChatMentionSource<YouTubeChatMessage> {
  final YouTubeChatStore store;

  YouTubeMentionSource(this.store);

  @override
  ChatType get platform => ChatType.YouTube;

  @override
  ChatHistoryPlatform get historyPlatform => ChatHistoryPlatform.youtube;

  @override
  ObservableList<YouTubeChatMessage> get live => this.store.messages;

  /// A switch sets the selection before it swaps the rows, synchronously.
  @override
  String? roomOfLive(YouTubeChatMessage message) =>
      this.store.selectedChannelLabel;

  @override
  String? get selectedRoom => this.store.selectedChannelLabel;

  @override
  Map<String, List<YouTubeChatMessage>> bufferedRooms() =>
      this.store.bufferedRooms();

  @override
  String idOf(YouTubeChatMessage message) => message.id;

  @override
  DateTime? atOf(YouTubeChatMessage message) => message.publishedAt;

  /// Messages people write: text, Super Chats and member milestones (their
  /// comment) - not membership / ban / poll events.
  @override
  String? contentOf(YouTubeChatMessage message) {
    if (message.authorChannelId == null) return null;
    return switch (message.type) {
      YouTubeChatMessageType.textMessage ||
      YouTubeChatMessageType.superChat ||
      YouTubeChatMessageType.memberMilestone =>
        message.snippet.textMessageDetails?.messageText ??
            message.displayText ??
            '',
      _ => null,
    };
  }

  @override
  List<String?> authorNamesOf(YouTubeChatMessage message) => [
    message.authorName,
  ];

  @override
  bool isOwn(YouTubeChatMessage message) {
    final self = this.store.selfChannelId;
    return self != null && message.authorChannelId == self;
  }

  @override
  bool isHistorical(YouTubeChatMessage message) => message.isHistorical;

  @override
  bool isDeleted(YouTubeChatMessage message) => message.isTombstoned;

  @override
  List<String?> get selfNames => [this.store.selfChannelTitle];

  @override
  Object? identity() => (this.store.authState, this.store.ownChannel?.label);

  @override
  String roomName(String room) =>
      this.store.channelDisplayName(room) ??
      (room == kYouTubeOwnChannelLabel ? 'Your channel' : room);

  @override
  bool get signedIn => this.store.isSignedInState;
}
