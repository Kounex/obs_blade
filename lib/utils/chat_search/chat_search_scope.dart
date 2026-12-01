import 'package:get_it/get_it.dart';

import '../../models/enums/chat_type.dart';
import '../../stores/views/chat_history.dart';
import '../../stores/views/chat_mention_sources.dart';
import '../../stores/views/combined_chat.dart';
import '../../stores/views/kick_chat.dart';
import '../../stores/views/twitch_chat.dart';
import '../../stores/views/youtube_chat.dart';

/// One platform room a search covers: how to read its rows
/// ([ChatMentionSource]) and its key - the platform store's selected room
/// key, the one [ChatHistoryStore] files its rows under. An empty key (no
/// room selected yet, signed out) still searches the live buffer, but no
/// history.
class ChatSearchRoom {
  final ChatMentionSource source;
  final String room;

  const ChatSearchRoom(this.source, this.room);

  ChatType get platform => this.source.platform;

  ChatHistoryRoom get historyRoom =>
      (platform: this.source.historyPlatform, channel: this.room);
}

/// What chat search covers: the chat on screen - one platform's selected
/// room, or each room Combined merges. Per room its live buffer (the
/// platform store's `messages`) and, through [historyRooms], what the
/// cap evicted from it into the session history - so every row the room
/// kept this session is found once: the live part first, the history
/// below it (it only holds rows older than the buffer).
class ChatSearchScope {
  final List<ChatSearchRoom> rooms;

  const ChatSearchScope(this.rooms);

  static const ChatSearchScope none = ChatSearchScope([]);

  /// The scope of [chatType]'s chat as it shows now. Only reads stores
  /// that exist (creating one would start its chat).
  factory ChatSearchScope.of(ChatType chatType) {
    final getIt = GetIt.instance;
    ChatSearchRoom? twitch() {
      if (!getIt.isRegistered<TwitchChatStore>()) return null;
      final store = getIt<TwitchChatStore>();
      return ChatSearchRoom(
        TwitchMentionSource(store),
        store.effectiveBroadcasterIdSafe,
      );
    }

    ChatSearchRoom? kick() {
      if (!getIt.isRegistered<KickChatStore>()) return null;
      final store = getIt<KickChatStore>();
      return ChatSearchRoom(
        KickMentionSource(store),
        store.selectedChannelSlug ?? '',
      );
    }

    ChatSearchRoom? youTube() {
      if (!getIt.isRegistered<YouTubeChatStore>()) return null;
      final store = getIt<YouTubeChatStore>();
      return ChatSearchRoom(
        YouTubeMentionSource(store),
        store.selectedChannelLabel ?? '',
      );
    }

    ChatSearchRoom? of(ChatType platform) => switch (platform) {
      ChatType.Twitch => twitch(),
      ChatType.Kick => kick(),
      ChatType.YouTube => youTube(),
      ChatType.Owncast || ChatType.Combined => null,
    };

    if (chatType != ChatType.Combined) {
      final room = of(chatType);
      return room == null ? none : ChatSearchScope([room]);
    }
    if (!getIt.isRegistered<CombinedChatStore>()) return none;
    final combined = getIt<CombinedChatStore>();
    return ChatSearchScope([
      for (final platform in {
        for (final source in combined.activeSources)
          if (!source.unavailable) source.platform,
      })
        ?of(platform),
    ]);
  }

  bool get isEmpty => this.rooms.isEmpty;

  Set<ChatType> get platforms => {for (final room in this.rooms) room.platform};

  ChatSearchRoom? roomOf(ChatHistoryPlatform platform, String channel) {
    for (final room in this.rooms) {
      if (room.source.historyPlatform == platform && room.room == channel) {
        return room;
      }
    }
    return null;
  }

  Set<ChatHistoryRoom> get historyRooms => {
    for (final room in this.rooms)
      if (room.room.isNotEmpty) room.historyRoom,
  };

  /// Every room's live rows, newest first (Combined: merged by time, the
  /// buffer order within a room kept).
  List<(ChatSearchRoom, Object)> liveNewestFirst() {
    if (this.rooms.length == 1) {
      final room = this.rooms.single;
      final live = room.source.live;
      return [for (var i = live.length - 1; i >= 0; i--) (room, live[i])];
    }
    final lists = [
      for (final room in this.rooms) (room, room.source.live.toList()),
    ];
    final cursors = [for (final (_, list) in lists) list.length - 1];

    /// A row without a time sorts right after its newer neighbour (the
    /// newest one first) - it must not hold its room back
    final lastAt = List<DateTime?>.filled(lists.length, null);
    final newest = DateTime.utc(9999);
    final merged = <(ChatSearchRoom, Object)>[];
    while (true) {
      var pick = -1;
      DateTime? pickAt;
      for (var i = 0; i < lists.length; i++) {
        final at = cursors[i];
        if (at < 0) continue;
        final (room, list) = lists[i];
        final time = _atOf(room.source, list[at]) ?? lastAt[i] ?? newest;
        if (pick < 0 || time.isAfter(pickAt!)) {
          pick = i;
          pickAt = time;
        }
      }
      if (pick < 0) break;
      final (room, list) = lists[pick];
      merged.add((room, list[cursors[pick]]));
      lastAt[pick] = pickAt;
      cursors[pick]--;
    }
    return merged;
  }

  static DateTime? _atOf<T extends Object>(
    ChatMentionSource<T> source,
    Object message,
  ) => message is T ? source.atOf(message) : null;
}
