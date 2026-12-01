import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:obs_blade/stores/views/chat_history.dart';
import 'package:obs_blade/types/classes/kick/kick_chat_message.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_chat_message.dart';
import 'package:obs_blade/types/classes/youtube/youtube_chat_message.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';

import '../persistence/support/hive_test_harness.dart';

ChatMessageEvent twitchMessage(String id, String chatterId) => ChatMessageEvent(
  broadcasterUserId: 'b1',
  chatterUserId: chatterId,
  chatterUserLogin: 'login-$chatterId',
  chatterUserName: 'Name$chatterId',
  messageId: id,
  message: ChatMessageText(
    text: 'msg $id',
    fragments: [ChatMessageFragment(type: 'text', text: 'msg $id')],
  ),
);

YouTubeChatMessage youTubeMessage(String id, String authorId) =>
    YouTubeChatMessage(
      id: id,
      snippet: YouTubeChatMessageSnippet(
        type: YouTubeChatMessageType.textMessage,
        liveChatId: 'chat-1',
        authorChannelId: authorId,
        publishedAt: DateTime.utc(2026, 10, 5),
        hasDisplayContent: true,
        displayMessage: 'msg $id',
        textMessageDetails: YouTubeTextMessageDetails(messageText: 'msg $id'),
      ),
      authorDetails: YouTubeChatAuthorDetails(
        channelId: authorId,
        channelUrl: '',
        displayName: 'Name$authorId',
        profileImageUrl: '',
      ),
    );

KickChatMessage kickMessage(String id, int senderId) => KickChatMessage(
  id: id,
  chatroomId: 42,
  content: 'msg $id',
  createdAt: DateTime.utc(2026, 10, 5),
  sender: KickChatSender(id: senderId, username: 'user-$senderId'),
);

void main() {
  group('ChatHistoryStore', () {
    test('feed then query per platform returns chronological full models', () {
      final store = ChatHistoryStore();
      final twitch = twitchMessage('t1', 'u1');
      final youtube = youTubeMessage('y1', 'c1');
      final kick = kickMessage('k1', 7);

      store.record(
        platform: ChatHistoryPlatform.twitch,
        channelKey: 'b1',
        authorKey: 'u1',
        message: twitch,
      );
      store.record(
        platform: ChatHistoryPlatform.youtube,
        channelKey: 'Some Channel',
        authorKey: 'c1',
        message: youtube,
      );
      store.record(
        platform: ChatHistoryPlatform.kick,
        channelKey: 'some-slug',
        authorKey: '7',
        message: kick,
      );
      store.record(
        platform: ChatHistoryPlatform.twitch,
        channelKey: 'b1',
        authorKey: 'u1',
        message: twitchMessage('t2', 'u1'),
      );

      final twitchHistory = store.historyFor(
        platform: ChatHistoryPlatform.twitch,
        channelKey: 'b1',
        authorKey: 'u1',
      );
      expect(twitchHistory.map((e) => e.message), [twitch, isNotNull]);
      expect(
        twitchHistory.map((e) => (e.message as ChatMessageEvent).messageId),
        ['t1', 't2'],
      );
      expect(identical(twitchHistory.first.message, twitch), isTrue);
      expect(
        store
            .historyFor(
              platform: ChatHistoryPlatform.youtube,
              channelKey: 'Some Channel',
              authorKey: 'c1',
            )
            .single
            .message,
        same(youtube),
      );
      expect(
        store
            .historyFor(
              platform: ChatHistoryPlatform.kick,
              channelKey: 'some-slug',
              authorKey: '7',
            )
            .single
            .message,
        same(kick),
      );

      /// Wrong channel / wrong author / wrong platform: nothing.
      expect(
        store.historyFor(
          platform: ChatHistoryPlatform.twitch,
          channelKey: 'other',
          authorKey: 'u1',
        ),
        isEmpty,
      );
      expect(
        store.historyFor(
          platform: ChatHistoryPlatform.twitch,
          channelKey: 'b1',
          authorKey: 'u2',
        ),
        isEmpty,
      );
      expect(
        store.historyFor(
          platform: ChatHistoryPlatform.kick,
          channelKey: 'b1',
          authorKey: 'u1',
        ),
        isEmpty,
      );
      expect(store.length, 4);
      expect(
        store.countFor(
          platform: ChatHistoryPlatform.twitch,
          channelKey: 'b1',
          authorKey: 'u1',
        ),
        2,
      );
    });

    test('tombstone snapshot rides the entry', () {
      final store = ChatHistoryStore();
      store.record(
        platform: ChatHistoryPlatform.twitch,
        channelKey: 'b1',
        authorKey: 'u1',
        message: twitchMessage('t1', 'u1'),
        tombstone: const ChatHistoryTombstone(
          isDeleted: true,
          marker: ' -Timed out (10m)',
          actor: 'Cool_Mod',
        ),
      );

      final entry = store
          .historyFor(
            platform: ChatHistoryPlatform.twitch,
            channelKey: 'b1',
            authorKey: 'u1',
          )
          .single;
      expect(entry.tombstone.isDeleted, isTrue);
      expect(entry.tombstone.marker, ' -Timed out (10m)');
      expect(entry.tombstone.actor, 'Cool_Mod');
    });

    test('clearChannel drops only that channel', () {
      final store = ChatHistoryStore();
      store.record(
        platform: ChatHistoryPlatform.twitch,
        channelKey: 'b1',
        authorKey: 'u1',
        message: twitchMessage('t1', 'u1'),
      );
      store.record(
        platform: ChatHistoryPlatform.twitch,
        channelKey: 'b2',
        authorKey: 'u1',
        message: twitchMessage('t2', 'u1'),
      );
      store.record(
        platform: ChatHistoryPlatform.kick,
        channelKey: 'b1',
        authorKey: 'u1',
        message: kickMessage('k1', 1),
      );

      store.clearChannel(ChatHistoryPlatform.twitch, 'b1');

      expect(store.length, 2);
      expect(
        store.historyFor(
          platform: ChatHistoryPlatform.twitch,
          channelKey: 'b1',
          authorKey: 'u1',
        ),
        isEmpty,
      );
      expect(
        store.historyFor(
          platform: ChatHistoryPlatform.twitch,
          channelKey: 'b2',
          authorKey: 'u1',
        ),
        hasLength(1),
      );

      /// Same key string on another platform survives.
      expect(
        store.historyFor(
          platform: ChatHistoryPlatform.kick,
          channelKey: 'b1',
          authorKey: 'u1',
        ),
        hasLength(1),
      );
    });

    test('clearPlatform drops only that platform; clearAll empties', () {
      final store = ChatHistoryStore();
      store.record(
        platform: ChatHistoryPlatform.twitch,
        channelKey: 'b1',
        authorKey: 'u1',
        message: twitchMessage('t1', 'u1'),
      );
      store.record(
        platform: ChatHistoryPlatform.youtube,
        channelKey: 'L',
        authorKey: 'c1',
        message: youTubeMessage('y1', 'c1'),
      );

      store.clearPlatform(ChatHistoryPlatform.twitch);
      expect(store.length, 1);
      expect(
        store.historyFor(
          platform: ChatHistoryPlatform.twitch,
          channelKey: 'b1',
          authorKey: 'u1',
        ),
        isEmpty,
      );
      expect(
        store.historyFor(
          platform: ChatHistoryPlatform.youtube,
          channelKey: 'L',
          authorKey: 'c1',
        ),
        hasLength(1),
      );

      store.clearAll();
      expect(store.length, 0);
      expect(
        store.historyFor(
          platform: ChatHistoryPlatform.youtube,
          channelKey: 'L',
          authorKey: 'c1',
        ),
        isEmpty,
      );
    });

    test('global FIFO eviction at the cap drops the oldest across platforms '
        'and keeps the author index consistent', () {
      const cap = 1000;
      final store = ChatHistoryStore(cap: cap);

      /// Platforms cycle i % 3, authors i % 50, channels i % 5: the
      /// first 1000 records (message-0 … message-999) must be gone once
      /// 2000 total are in, regardless of who recorded them.
      for (var i = 0; i < cap + 1000; i++) {
        final platform = switch (i % 3) {
          0 => ChatHistoryPlatform.twitch,
          1 => ChatHistoryPlatform.youtube,
          _ => ChatHistoryPlatform.kick,
        };
        store.record(
          platform: platform,
          channelKey: 'chan-${i % 5}',
          authorKey: 'author-${i % 50}',
          message: 'message-$i',
        );
      }

      expect(store.length, cap);

      /// The FIFO cut: entries with i < 1000 are gone, everything later
      /// retained, indexed under the right (platform, channel, author).
      /// One pass builds the expectation; then compare index contents.
      final expected = <String, Set<String>>{};
      for (var i = 1000; i < cap + 1000; i++) {
        final platform = switch (i % 3) {
          0 => ChatHistoryPlatform.twitch,
          1 => ChatHistoryPlatform.youtube,
          _ => ChatHistoryPlatform.kick,
        };
        expected
            .putIfAbsent(
              '${platform.name}|chan-${i % 5}|author-${i % 50}',
              () => <String>{},
            )
            .add('message-$i');
      }
      var actualTotal = 0;
      for (final platform in ChatHistoryPlatform.values) {
        for (var channel = 0; channel < 5; channel++) {
          for (var author = 0; author < 50; author++) {
            final entries = store.historyFor(
              platform: platform,
              channelKey: 'chan-$channel',
              authorKey: 'author-$author',
            );
            actualTotal += entries.length;
            final key = '${platform.name}|chan-$channel|author-$author';
            expect(
              entries.map((e) => e.message).toSet(),
              expected[key] ?? <String>{},
              reason: key,
            );
            expect(
              store.countFor(
                platform: platform,
                channelKey: 'chan-$channel',
                authorKey: 'author-$author',
              ),
              entries.length,
            );
          }
        }
      }
      expect(actualTotal, cap);

      /// Recording one more evicts message-1000 (the oldest retained).
      store.record(
        platform: ChatHistoryPlatform.kick,
        channelKey: 'chan-0',
        authorKey: 'author-0',
        message: 'message-tail',
      );
      expect(store.length, cap);
      expect(
        store
            .historyFor(
              platform: ChatHistoryPlatform.twitch,
              channelKey: 'chan-0',
              authorKey: 'author-0',
            )
            .map((e) => e.message),
        isNot(contains('message-1000')),
      );
    });
  });

  group('ChatHistoryStore cap', () {
    test('defaults to 50k when no settings box/value exists', () {
      /// This group opens no Hive box - the persisted lookup misses.
      final store = ChatHistoryStore();
      expect(store.cap, kChatHistoryCapDefault);
      expect(kChatHistoryCapDefault, 50000);
    });

    test('lowering the cap trims the oldest immediately, index included', () {
      /// The setter clamps to [kChatHistoryCapMin], so the trim path is
      /// exercised inside the real range (the constructor seam covers
      /// the small-number mechanics in the FIFO test above).
      final store = ChatHistoryStore(cap: 12000);
      for (var i = 0; i < 12000; i++) {
        store.record(
          platform: ChatHistoryPlatform.twitch,
          channelKey: 'chan-${i % 3}',
          authorKey: 'author-${i % 10}',
          message: 'message-$i',
        );
      }
      expect(store.length, 12000);

      store.cap = 10000;

      expect(store.cap, 10000);
      expect(store.length, 10000);

      /// Only message-2000 … message-11999 survive, still indexed per
      /// (channel, author).
      var actualTotal = 0;
      for (var channel = 0; channel < 3; channel++) {
        for (var author = 0; author < 10; author++) {
          final entries = store.historyFor(
            platform: ChatHistoryPlatform.twitch,
            channelKey: 'chan-$channel',
            authorKey: 'author-$author',
          );
          actualTotal += entries.length;
          for (final entry in entries) {
            final id = int.parse(
              (entry.message as String).substring('message-'.length),
            );
            expect(id, greaterThanOrEqualTo(2000));
            expect(id % 3, channel);
            expect(id % 10, author);
          }
        }
      }
      expect(actualTotal, 10000);
    });

    test('raising the cap un-gates growth without touching the rows', () {
      final store = ChatHistoryStore(cap: 10000);
      for (var i = 0; i < 11000; i++) {
        store.record(
          platform: ChatHistoryPlatform.kick,
          channelKey: 'slug',
          authorKey: 'author-${i % 5}',
          message: 'message-$i',
        );
      }
      expect(store.length, 10000);

      store.cap = 20000;
      expect(store.length, 10000);

      for (var i = 11000; i < 21000; i++) {
        store.record(
          platform: ChatHistoryPlatform.kick,
          channelKey: 'slug',
          authorKey: 'author-${i % 5}',
          message: 'message-$i',
        );
      }
      expect(store.length, 20000);
    });

    test('the setter clamps to the 10k … 200k range', () {
      final store = ChatHistoryStore(cap: 100);
      store.cap = 5;
      expect(store.cap, kChatHistoryCapMin);
      expect(store.length, lessThanOrEqualTo(kChatHistoryCapMin));
      store.cap = 999999;
      expect(store.cap, kChatHistoryCapMax);
      store.cap = 50000;
      expect(store.cap, 50000);
    });

    test('memory estimate matches the spike anchors', () {
      expect(chatHistoryEstimatedMb(10000), 13);
      expect(chatHistoryEstimatedMb(50000), 64);
      expect(chatHistoryEstimatedMb(100000), 128);
      expect(chatHistoryEstimatedMb(200000), 256);
    });
  });

  group('ChatHistoryStore persisted cap', () {
    late Directory tempDir;
    late HiveTestHarness harness;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('chat_history_cap_test');
      harness = HiveTestHarness(tempDir);
      await harness.init();
      await Hive.openBox(HiveKeys.Settings.name);
    });

    tearDown(() async {
      await harness.close();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('honored when set, clamped when out of range', () async {
      await Hive.box(
        HiveKeys.Settings.name,
      ).put(SettingsKeys.ChatHistoryCap.name, 120000);
      expect(ChatHistoryStore().cap, 120000);

      await Hive.box(
        HiveKeys.Settings.name,
      ).put(SettingsKeys.ChatHistoryCap.name, 5000);
      expect(ChatHistoryStore().cap, kChatHistoryCapMin);

      await Hive.box(
        HiveKeys.Settings.name,
      ).put(SettingsKeys.ChatHistoryCap.name, 999999);
      expect(ChatHistoryStore().cap, kChatHistoryCapMax);
    });

    test('falls back to the default on a missing/foreign value', () async {
      expect(ChatHistoryStore().cap, kChatHistoryCapDefault);
      await Hive.box(
        HiveKeys.Settings.name,
      ).put(SettingsKeys.ChatHistoryCap.name, 'not-an-int');
      expect(ChatHistoryStore().cap, kChatHistoryCapDefault);
    });
  });

  group('ChatHistoryStore search (E3)', () {
    const twitchB1 = (platform: ChatHistoryPlatform.twitch, channel: 'b1');

    ChatHistoryStore feed(int count, {int? cap}) {
      final store = ChatHistoryStore(cap: cap);
      for (var i = 0; i < count; i++) {
        store.record(
          platform: ChatHistoryPlatform.twitch,
          channelKey: 'b1',
          authorKey: 'u${i % 3}',
          message: twitchMessage('t$i', 'u${i % 3}'),
        );
      }
      return store;
    }

    String idOf(ChatHistoryEntry entry) =>
        (entry.message as ChatMessageEvent).messageId;

    test('newest first, limited, paged by the seq cursor', () {
      final store = feed(10);
      final first = store.search(
        rooms: {twitchB1},
        where: (_) => true,
        limit: 4,
      );
      expect(first.entries.map(idOf), ['t9', 't8', 't7', 't6']);
      final second = store.search(
        rooms: {twitchB1},
        where: (_) => true,
        before: first.before,
        limit: 4,
      );
      expect(second.entries.map(idOf), ['t5', 't4', 't3', 't2']);
      final last = store.search(
        rooms: {twitchB1},
        where: (_) => true,
        before: second.before,
        limit: 4,
      );
      expect(last.entries.map(idOf), ['t1', 't0']);
      expect(last.before, isNull);
    });

    test('maxScan bounds one slice; the cursor continues the scan', () {
      final store = feed(10);
      final slice = store.search(
        rooms: {twitchB1},
        where: (e) => e.authorKey == 'u0',
        maxScan: 3,
      );
      expect(slice.scanned, 3);
      expect(slice.entries.map(idOf), ['t9']);
      expect(slice.before, isNotNull);
      final rest = store.search(
        rooms: {twitchB1},
        where: (e) => e.authorKey == 'u0',
        before: slice.before,
      );
      expect(rest.entries.map(idOf), ['t6', 't3', 't0']);
      expect(rest.before, isNull);
    });

    test('only the given rooms', () {
      final store = feed(3)
        ..record(
          platform: ChatHistoryPlatform.kick,
          channelKey: 'slug',
          authorKey: '7',
          message: kickMessage('k1', 7),
        );
      expect(
        store.search(rooms: {twitchB1}, where: (_) => true).entries,
        hasLength(3),
      );
      expect(
        store
            .search(
              rooms: {(platform: ChatHistoryPlatform.kick, channel: 'slug')},
              where: (_) => true,
            )
            .entries
            .single
            .message,
        isA<KickChatMessage>(),
      );
      expect(store.search(rooms: {}, where: (_) => true).entries, isEmpty);
    });

    test('a cursor survives evictions and erases in between', () {
      final store = feed(10, cap: 10);
      final first = store.search(
        rooms: {twitchB1},
        where: (_) => true,
        limit: 3,
      );
      expect(first.entries.map(idOf), ['t9', 't8', 't7']);

      /// 5 new rows push t0..t4 out; the cursor still points below t7
      for (var i = 10; i < 15; i++) {
        store.record(
          platform: ChatHistoryPlatform.twitch,
          channelKey: 'b1',
          authorKey: 'u',
          message: twitchMessage('t$i', 'u'),
        );
      }
      expect(store.trimmedCount, 5);
      final next = store.search(
        rooms: {twitchB1},
        where: (_) => true,
        before: first.before,
      );
      expect(next.entries.map(idOf), ['t6', 't5']);
      expect(next.before, isNull);

      /// Everything below the cursor gone: an empty, finished page
      store.clearChannel(ChatHistoryPlatform.twitch, 'b1');
      final gone = store.search(
        rooms: {twitchB1},
        where: (_) => true,
        before: next.before ?? 5,
      );
      expect(gone.entries, isEmpty);
      expect(gone.before, isNull);
    });

    test('newest is the just-recorded entry', () {
      final store = feed(2);
      expect(idOf(store.newest!), 't1');
    });

    test('markDeleted reaches an author\'s retained rows, once', () {
      final store = feed(6);
      var heard = 0;
      store.addTombstoneListener(() => heard++);
      final changed = store.markDeleted(
        platform: ChatHistoryPlatform.twitch,
        channelKey: 'b1',
        authorKey: 'u0',
        tombstone: const ChatHistoryTombstone(
          isDeleted: true,
          marker: ' -Banned',
        ),
      );
      expect(changed, 2);
      expect(heard, 1);
      final rows = store.historyFor(
        platform: ChatHistoryPlatform.twitch,
        channelKey: 'b1',
        authorKey: 'u0',
      );
      expect(rows.every((e) => e.tombstone.isDeleted), isTrue);
      expect(rows.first.tombstone.marker, ' -Banned');

      /// Same marker again: nothing to change, nobody told
      expect(
        store.markDeleted(
          platform: ChatHistoryPlatform.twitch,
          channelKey: 'b1',
          authorKey: 'u0',
          tombstone: const ChatHistoryTombstone(
            isDeleted: true,
            marker: ' -Banned',
          ),
        ),
        0,
      );
      expect(heard, 1);

      /// Another author untouched
      expect(
        store
            .historyFor(
              platform: ChatHistoryPlatform.twitch,
              channelKey: 'b1',
              authorKey: 'u1',
            )
            .any((e) => e.tombstone.isDeleted),
        isFalse,
      );
    });

    test('markMessageDeleted finds a row by id, newest first; '
        'markRoomDeleted takes the whole room', () {
      final store = feed(6)
        ..record(
          platform: ChatHistoryPlatform.kick,
          channelKey: 'slug',
          authorKey: '7',
          message: kickMessage('k1', 7),
        );
      var heard = 0;
      store.addTombstoneListener(() => heard++);
      const deleted = ChatHistoryTombstone(isDeleted: true);
      expect(
        store.markMessageDeleted(
          room: (platform: ChatHistoryPlatform.twitch, channel: 'b1'),
          matches: (m) => m is ChatMessageEvent && m.messageId == 't2',
          tombstone: deleted,
        ),
        isTrue,
      );
      bool isDeleted(String id) => store
          .search(
            rooms: {(platform: ChatHistoryPlatform.twitch, channel: 'b1')},
            where: (e) => idOf(e) == id,
          )
          .entries
          .single
          .tombstone
          .isDeleted;
      expect(isDeleted('t2'), isTrue);
      expect(isDeleted('t3'), isFalse);
      expect(heard, 1);

      /// Unknown id, or the right id in another room: nothing
      expect(
        store.markMessageDeleted(
          room: (platform: ChatHistoryPlatform.kick, channel: 'slug'),
          matches: (m) => m is ChatMessageEvent && m.messageId == 't3',
          tombstone: deleted,
        ),
        isFalse,
      );

      /// An actor learnt later is added
      expect(
        store.markMessageDeleted(
          room: (platform: ChatHistoryPlatform.twitch, channel: 'b1'),
          matches: (m) => m is ChatMessageEvent && m.messageId == 't2',
          tombstone: const ChatHistoryTombstone(isDeleted: true, actor: 'Mod'),
        ),
        isTrue,
      );

      expect(
        store.markRoomDeleted(
          room: (platform: ChatHistoryPlatform.twitch, channel: 'b1'),
          tombstone: deleted,
        ),
        5,
      );
      expect(isDeleted('t3'), isTrue);
      expect(
        store
            .historyFor(
              platform: ChatHistoryPlatform.kick,
              channelKey: 'slug',
              authorKey: '7',
            )
            .single
            .tombstone
            .isDeleted,
        isFalse,
      );
    });

    test('markDeleted with only: one message, actor kept', () {
      final store = ChatHistoryStore(cap: 100)
        ..record(
          platform: ChatHistoryPlatform.twitch,
          channelKey: 'b1',
          authorKey: 'u0',
          message: twitchMessage('a', 'u0'),
          tombstone: const ChatHistoryTombstone(isDeleted: false, actor: 'Mod'),
        )
        ..record(
          platform: ChatHistoryPlatform.twitch,
          channelKey: 'b1',
          authorKey: 'u0',
          message: twitchMessage('b', 'u0'),
        );
      store.markDeleted(
        platform: ChatHistoryPlatform.twitch,
        channelKey: 'b1',
        authorKey: 'u0',
        tombstone: const ChatHistoryTombstone(isDeleted: true),
        only: (m) => (m as ChatMessageEvent).messageId == 'a',
      );
      final rows = store.historyFor(
        platform: ChatHistoryPlatform.twitch,
        channelKey: 'b1',
        authorKey: 'u0',
      );
      expect(rows[0].tombstone.isDeleted, isTrue);
      expect(rows[0].tombstone.actor, 'Mod');
      expect(rows[1].tombstone.isDeleted, isFalse);
    });
  });
}
