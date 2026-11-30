import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart' show Durations;
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';
import 'package:mobx/mobx.dart' show runInAction;
import 'package:obs_blade/models/enums/chat_type.dart';
import 'package:obs_blade/models/kick_auth.dart';
import 'package:obs_blade/models/twitch_auth.dart';
import 'package:obs_blade/models/youtube_auth.dart';
import 'package:obs_blade/stores/views/chat_history.dart';
import 'package:obs_blade/stores/views/chat_mention_sources.dart';
import 'package:obs_blade/stores/views/chat_mentions.dart';
import 'package:obs_blade/stores/views/kick_chat.dart';
import 'package:obs_blade/stores/views/kick_emotes.dart';
import 'package:obs_blade/stores/views/third_party_emotes.dart';
import 'package:obs_blade/stores/views/twitch_badges.dart';
import 'package:obs_blade/stores/views/twitch_chat.dart';
import 'package:obs_blade/stores/views/youtube_chat.dart';
import 'package:obs_blade/types/classes/kick/kick_channel.dart';
import 'package:obs_blade/types/classes/kick/kick_pusher_event.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_chat_message.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/chat_lifecycle_events.dart';
import 'package:obs_blade/types/classes/twitch/twitch_channel_ref.dart';
import 'package:obs_blade/types/classes/youtube/youtube_chat_message.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/utils/chat_store_hooks.dart';
import 'package:obs_blade/utils/get_it_helper.dart';
import 'package:obs_blade/utils/kick/kick_auth_service.dart';
import 'package:obs_blade/utils/youtube/youtube_auth_service.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/chat_row_context.dart';

import '../persistence/support/hive_test_harness.dart';
import 'support/fake_kick_services.dart';
import 'support/fake_twitch_services.dart';

ChatMessageEvent twitchMessage(
  String id,
  String text, {
  String room = 'user-1',
  String chatter = 'u2',
  bool historical = false,
}) => ChatMessageEvent(
  broadcasterUserId: room,
  chatterUserId: chatter,
  chatterUserLogin: 'login$chatter',
  chatterUserName: 'Name$chatter',
  messageId: id,
  message: ChatMessageText(
    text: text,
    fragments: [ChatMessageFragment(type: 'text', text: text)],
  ),
  receivedAt: DateTime.utc(2026, 11, 30, 12),
  isHistorical: historical,
);

YouTubeChatMessage youTubeMessage(
  String id,
  String text, {
  String author = 'UCviewer',
  String name = 'Viewer',
}) => YouTubeChatMessage(
  id: id,
  snippet: YouTubeChatMessageSnippet(
    type: YouTubeChatMessageType.textMessage,
    publishedAt: DateTime.utc(2026, 11, 30, 12),
    authorChannelId: author,
    displayMessage: text,
    textMessageDetails: YouTubeTextMessageDetails(messageText: text),
  ),
  authorDetails: YouTubeChatAuthorDetails(channelId: author, displayName: name),
);

KickPusherEvent kickMessage(
  String id,
  String content, {
  int chatroom = 42,
  int senderId = 1,
}) => KickPusherEvent(
  event: 'App\\Events\\ChatMessageEvent',
  channel: 'chatrooms.$chatroom.v2',
  data: <String, Object?>{
    'id': id,
    'chatroom_id': chatroom,
    'content': content,
    'type': 'message',
    'created_at': '2026-11-30T12:00:00+00:00',
    'sender': <String, Object?>{
      'id': senderId,
      'username': 'user-$senderId',
      'slug': 'user-$senderId',
      'identity': <String, Object?>{'color': '#FFAE76', 'badges': []},
    },
  },
);

KickChannelInfo kickChannel(String slug, int id, int chatroom) =>
    KickChannelInfo(
      id: id,
      userId: id + 1000,
      slug: slug,
      username: slug,
      chatroom: KickChatroom(id: chatroom),
    );

Future<void> until(bool Function() condition) async {
  for (var i = 0; i < 1000 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

/// Settings-box events and the left-row check run on the event loop.
Future<void> settle() => Future<void>.delayed(Duration.zero);

void main() {
  late Directory tempDir;
  late HiveTestHarness harness;
  late ChatHistoryStore history;
  late ChatMentionsStore mentions;

  Box settings() => Hive.box(HiveKeys.Settings.name);

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('chat_mentions_test');
    harness = HiveTestHarness(tempDir);
    await harness.init();
    await Hive.openBox(HiveKeys.Settings.name);
    await Hive.openBox<TwitchAuth>(HiveKeys.TwitchAuth.name);
    await Hive.openBox<KickAuth>(HiveKeys.KickAuth.name);
    await Hive.openBox<YouTubeAuth>(HiveKeys.YouTubeAuth.name);
    history = ChatHistoryStore();
    mentions = ChatMentionsStore(
      settingsBox: settings,
      chatHistory: () => history,
    );
  });

  tearDown(() async {
    mentions.dispose();
    await harness.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  group('Twitch', () {
    late FakeTwitchAuthService authService;
    late FakeTwitchEventSubService eventSub;
    late TwitchChatStore store;

    setUp(() async {
      authService = FakeTwitchAuthService()
        ..tokenScopes = const ['user:read:chat', 'user:write:chat'];
      eventSub = FakeTwitchEventSubService();
      store = TwitchChatStore(
        authService: authService,
        eventSubFactory: (_, _, _, _, _, _, _, _, _, _) => eventSub,
        badgeStoreResolver: () =>
            TwitchBadgeStore(service: FakeTwitchBadgeService()),
        ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
        isProResolver: () => true,
        chatHistoryResolver: () => history,
      );
      await store.startLogin();
      mentions.attach(TwitchMentionSource(store));
    });

    tearDown(() => store.dispose());

    TwitchChannelRef ref(String id) => TwitchChannelRef(
      id: id,
      login: 'login-$id',
      displayName: 'Channel $id',
      addedAt: DateTime.utc(2026, 11, 30),
    );

    test('a live mention is listed once, with its room, and counts as '
        'new; plain rows, your own and history rows don\'t count', () {
      store.appendChatMessageForTest(twitchMessage('m1', 'hey @Kounex'));
      store.appendChatMessageForTest(twitchMessage('m2', 'hello chat'));
      store.appendChatMessageForTest(
        twitchMessage('m3', 'kounex talking to myself', chatter: 'user-1'),
      );
      store.appendChatMessageForTest(
        twitchMessage('m4', 'old kounex', historical: true),
      );

      expect(mentions.mentions.map((m) => m.messageId), ['m4', 'm1']);
      final first = mentions.mentions.last;
      expect(first.platform, ChatType.Twitch);
      expect(first.room, 'user-1');
      expect(first.mention, isTrue);
      expect(first.highlight, isFalse);
      expect(mentions.unreadCount, 1, reason: 'history rows are listed only');

      mentions.markRead();
      expect(mentions.unreadCount, 0);
      expect(mentions.mentions, hasLength(2));
    });

    test('keywords and highlighted users are highlights; a settings change '
        're-matches what is buffered without counting it as new', () async {
      store.appendChatMessageForTest(twitchMessage('m1', 'giveaway soon'));
      store.appendChatMessageForTest(twitchMessage('m2', 'hi', chatter: 'vip'));
      expect(mentions.mentions, isEmpty);

      await settings().put(SettingsKeys.ChatHighlightKeywords.name, 'giveaway');
      await settings().put(SettingsKeys.ChatHighlightUsers.name, 'loginvip');
      await settle();

      expect(mentions.mentions.map((m) => m.messageId).toSet(), {'m1', 'm2'});
      expect(mentions.mentions.every((m) => m.highlight && !m.mention), isTrue);
      expect(mentions.unreadCount, 0);

      store.appendChatMessageForTest(twitchMessage('m3', 'GIVEAWAY now'));
      expect(mentions.unreadCount, 1);

      /// Rules removed: the rows leave the list (and the badge)
      await settings().put(SettingsKeys.ChatHighlightKeywords.name, '');
      await settings().put(SettingsKeys.ChatHighlightUsers.name, '');
      await settle();
      expect(mentions.mentions, isEmpty);
      expect(mentions.unreadCount, 0);
    });

    test('what the chat hides stays out (ignored user, mute word)', () async {
      await settings().put(SettingsKeys.ChatIgnoredUsers.name, 'loginu9');
      await settings().put(SettingsKeys.ChatMuteWords.name, 'spoiler');
      await settle();

      store.appendChatMessageForTest(
        twitchMessage('m1', 'kounex hi', chatter: 'u9'),
      );
      store.appendChatMessageForTest(twitchMessage('m2', 'kounex spoiler'));
      expect(mentions.mentions, isEmpty);
    });

    test('switching away and back keeps the list and the badge as they '
        'were; each room keeps its own rows', () async {
      store.appendChatMessageForTest(twitchMessage('own1', 'kounex?'));
      await store.addChannel(ref('chan-1'));
      store.appendChatMessageForTest(
        twitchMessage('c1', 'yo kounex', room: 'chan-1'),
      );
      await settle();
      expect(mentions.mentions.map((m) => (m.room, m.messageId)).toSet(), {
        ('user-1', 'own1'),
        ('chan-1', 'c1'),
      });
      expect(mentions.unreadCount, 2);
      mentions.markRead();

      await store.selectChannel(null);
      await settle();
      expect(mentions.mentions, hasLength(2));
      expect(mentions.unreadCount, 0);

      await store.selectChannel('chan-1');
      await settle();
      expect(mentions.mentions, hasLength(2));
      expect(mentions.unreadCount, 0);
    });

    test('a row evicted by the cap leaves the list and the badge', () async {
      store.appendChatMessageForTest(twitchMessage('m0', 'kounex first'));
      expect(mentions.unreadCount, 1);
      for (var i = 1; i <= 500; i++) {
        store.appendChatMessageForTest(twitchMessage('m$i', 'row $i'));
      }
      await settle();

      expect(mentions.mentions, isEmpty);
      expect(mentions.unreadCount, 0);
    });

    test('a background room evicted from the history signals: removed '
        'channel and logout drop their rows', () async {
      store.appendChatMessageForTest(twitchMessage('own1', 'kounex'));
      await store.addChannel(ref('chan-1'));
      store.appendChatMessageForTest(
        twitchMessage('c1', 'kounex', room: 'chan-1'),
      );
      await store.selectChannel(null);
      await settle();
      expect(mentions.mentions, hasLength(2));

      await store.removeChannel('chan-1');
      await settle();
      expect(mentions.mentions.map((m) => m.messageId), ['own1']);

      await store.logout();
      await settle();
      expect(mentions.mentions, isEmpty);
    });

    test('room facts per row: a background room\'s context and its '
        'snapshot\'s tombstones', () async {
      await store.addChannel(ref('chan-1'));
      store.appendChatMessageForTest(
        twitchMessage('c1', 'kounex', room: 'chan-1'),
      );
      store.applyMessageDelete(
        const ChatMessageDeleteEvent(
          messageId: 'c1',
          targetUserId: 'u2',
          userName: 'Mod',
        ),
      );
      await store.selectChannel(null);
      await settle();

      final row = mentions.mentions.single;
      final room = ChatRowContext.twitch(store, channel: row.room);
      expect(room.broadcasterId, 'chan-1');
      expect(room.canModerate, isFalse);
      expect(store.tombstoneInfoIn('chan-1', 'c1'), isNotNull);
      expect(store.tombstoneInfo('c1'), isNull, reason: 'not the live room');
      expect(TwitchMentionSource(store).roomName('chan-1'), 'Channel chan-1');
      expect(TwitchMentionSource(store).roomName('user-1'), 'Kounex');
    });
  });

  group('Kick', () {
    late FakeKickChannelService channelService;
    late List<FakeKickPusherService> pushers;
    late KickChatStore store;

    setUp(() async {
      channelService = FakeKickChannelService()
        ..channels['aaa'] = kickChannel('aaa', 101, 42)
        ..channels['bbb'] = kickChannel('bbb', 102, 43);
      pushers = [];
      await settings().put(SettingsKeys.KickUsernames.name, ['aaa', 'bbb']);
      await Hive.box<KickAuth>(HiveKeys.KickAuth.name).put(
        KickAuth.kBoxKey,
        KickAuth(
          accessToken: 'access-1',
          refreshToken: 'refresh-1',
          expiresAtMs: DateTime.now().millisecondsSinceEpoch + 3600 * 1000,
          scopes: kKickChatScopes,
          userId: 9001,
          username: 'kicker',
        ),
      );
      store = KickChatStore(
        channelService: channelService,
        authService: FakeKickAuthService(),
        apiService: FakeKickApiService(),
        pusherFactory: ({required onEvent, required onStateChanged}) {
          final created = FakeKickPusherService(
            onEvent: onEvent,
            onStateChanged: onStateChanged,
          );
          pushers.add(created);
          return created;
        },
        isProResolver: () => true,
        emoteStoreResolver: () =>
            ThirdPartyEmoteStore(service: FakeThirdPartyEmoteService()),
        kickEmoteStoreResolver: () =>
            KickEmoteStore(service: FakeKickEmoteService()),
        chatHistoryResolver: () => history,
      );
      mentions.attach(KickMentionSource(store));
      unawaited(store.selectChannel('aaa'));
      await until(
        () => store.chatConnection == KickChatConnectionState.connected,
      );
    });

    tearDown(() => store.dispose());

    test('a mention in one channel keeps that channel\'s owner for its '
        'emotes after a switch; /clear drops only the cleared room', () async {
      pushers.last.emitEvent(kickMessage('a1', 'hi kicker'));
      await until(() => mentions.mentions.isNotEmpty);
      expect(mentions.mentions.single.room, 'aaa');

      await store.selectChannel('bbb');
      await until(
        () => store.chatConnection == KickChatConnectionState.connected,
      );
      pushers.last.emitEvent(kickMessage('b1', 'KICKER!', chatroom: 43));
      await until(() => mentions.mentions.length == 2);

      final aaa = mentions.mentions.firstWhere((m) => m.room == 'aaa');
      expect(
        ChatRowContext.kick(store, slug: aaa.room).broadcasterId,
        '1101',
        reason: 'aaa\'s owner, not the selected bbb\'s',
      );
      expect(ChatRowContext.kick(store).broadcasterId, '1102');

      pushers.last.emitEvent(
        const KickPusherEvent(
          event: 'App\\Events\\ChatroomClearEvent',
          channel: 'chatrooms.43.v2',
        ),
      );
      await until(() => mentions.mentions.length == 1);
      await settle();
      expect(mentions.mentions.single.room, 'aaa');
    });

    test('your own message naming yourself is no mention', () async {
      pushers.last.emitEvent(kickMessage('a1', 'kicker here', senderId: 9001));
      await until(() => store.messages.isNotEmpty);
      expect(mentions.mentions, isEmpty);
    });
  });

  group('YouTube', () {
    late YouTubeChatStore store;

    setUp(() async {
      await Hive.box<YouTubeAuth>(HiveKeys.YouTubeAuth.name).put(
        YouTubeAuth.kBoxKey,
        YouTubeAuth(
          accessToken: 'a',
          refreshToken: 'r',
          expiresAtMs: DateTime.now().millisecondsSinceEpoch + 3600000,
          scopes: kYouTubeChatScopes,
          channelTitle: 'My Channel',
          channelId: 'UCown',
        ),
      );
      store = YouTubeChatStore(
        isProResolver: () => false,
        chatHistoryResolver: () => history,
      );
      await store.selectChannel('Friend');
      mentions.attach(YouTubeMentionSource(store));
    });

    tearDown(() => store.dispose());

    void add(YouTubeChatMessage message) =>
        runInAction(() => store.messages.add(message));

    test('channel title mentions are listed per entry; a delete swaps '
        'the copy in place (it stays, dimmed by the row)', () async {
      add(youTubeMessage('y1', 'love it My Channel'));
      add(youTubeMessage('y2', 'my channel rocks', author: 'UCown'));
      expect(mentions.mentions.single.messageId, 'y1');
      expect(mentions.mentions.single.room, 'Friend');

      runInAction(
        () =>
            store.messages[0] = store.messages[0].copyWith(isTombstoned: true),
      );
      await settle();
      final row = mentions.mentions.single;
      expect((row.message as YouTubeChatMessage).isTombstoned, isTrue);
      expect(mentions.unreadCount, 1);

      await store.selectChannel('Other');
      await settle();
      expect(mentions.mentions.single.room, 'Friend');
      await store.selectChannel('Friend');
      await settle();
      expect(mentions.mentions, hasLength(1));
      expect(mentions.unreadCount, 1);
    });
  });

  test('wiring: the mentions store attaches to a chat store created after '
      'it (main.dart\'s onCreated hook) and never creates one', () async {
    final getIt = GetIt.instance;
    addTearDown(getIt.reset);
    getIt.registerLazySingleton<ChatMentionsStore>(
      () =>
          ChatMentionsStore(settingsBox: settings, chatHistory: () => history)
            ..chatStoreCreated(),
      dispose: (store) => store.dispose(),
    );
    getIt.registerLazySingleton<YouTubeChatStore>(
      () => YouTubeChatStore(
        isProResolver: () => false,
        chatHistoryResolver: () => history,
      ),
      dispose: (store) => store.dispose(),
      onCreated: (_) => notifyChatStoreCreated(),
    );

    final wired = getIt<ChatMentionsStore>();
    expect(wired.platforms, isEmpty);
    expect(lazySingletonCreated<YouTubeChatStore>(), isFalse);

    final youTube = getIt<YouTubeChatStore>();
    expect(wired.platforms, [ChatType.YouTube]);

    await youTube.selectChannel('Friend');
    runInAction(
      () => youTube.messages.add(youTubeMessage('y1', 'hi My Channel')),
    );
    await Hive.box<YouTubeAuth>(HiveKeys.YouTubeAuth.name).put(
      YouTubeAuth.kBoxKey,
      YouTubeAuth(
        accessToken: 'a',
        refreshToken: 'r',
        expiresAtMs: DateTime.now().millisecondsSinceEpoch + 3600000,
        scopes: kYouTubeChatScopes,
        channelTitle: 'My Channel',
        channelId: 'UCown',
      ),
    );
    runInAction(
      () => youTube.messages.add(youTubeMessage('y2', 'My Channel again')),
    );
    expect(wired.mentions.map((m) => m.messageId), contains('y2'));
    expect(wired.unreadCount, greaterThanOrEqualTo(1));
  });

  group('jump requests', () {
    test('requested from a row, consumed once; a newer one replaces it; '
        'old ones expire', () {
      final row = ChatMention(
        platform: ChatType.Kick,
        room: 'aaa',
        messageId: 'a1',
        message: Object(),
        at: null,
        mention: true,
        highlight: false,
        seq: 1,
      );
      final now = DateTime.utc(2026, 11, 30, 12);
      final first = mentions.requestJump(row, now: now);
      final second = mentions.requestJump(row, now: now);
      expect(second.id, isNot(first.id));

      mentions.consumeJump(first);
      expect(mentions.jumpRequest, same(second), reason: 'not the stale one');
      mentions.consumeJump(second);
      expect(mentions.jumpRequest, isNull);

      expect(second.isExpired(now.add(kChatJumpRequestTtl)), isFalse);
      expect(
        second.isExpired(now.add(kChatJumpRequestTtl).add(Durations.short1)),
        isTrue,
      );
    });

    test('the row leaving its buffer drops its pending jump', () async {
      final store = YouTubeChatStore(
        isProResolver: () => false,
        chatHistoryResolver: () => history,
      );
      addTearDown(store.dispose);
      await store.selectChannel('Friend');
      mentions.attach(YouTubeMentionSource(store));
      await settings().put(SettingsKeys.ChatHighlightKeywords.name, 'hype');
      await settle();
      runInAction(() => store.messages.add(youTubeMessage('y1', 'hype')));

      mentions.requestJump(mentions.mentions.single);
      expect(mentions.jumpRequest, isNotNull);

      runInAction(() => store.messages.removeAt(0));
      await settle();
      expect(mentions.mentions, isEmpty);
      expect(mentions.jumpRequest, isNull);
    });
  });
}
