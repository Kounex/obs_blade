import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';
import 'package:obs_blade/models/enums/chat_type.dart';
import 'package:obs_blade/models/kick_auth.dart';
import 'package:obs_blade/models/twitch_auth.dart';
import 'package:obs_blade/models/youtube_auth.dart';
import 'package:obs_blade/shared/design/design.dart';
import 'package:obs_blade/stores/views/kick_chat.dart';
import 'package:obs_blade/stores/views/twitch_chat.dart';
import 'package:obs_blade/stores/views/youtube_chat.dart';
import 'package:obs_blade/types/classes/kick/kick_channel.dart';
import 'package:obs_blade/types/classes/youtube/youtube_chat_message.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/utils/kick/kick_auth_service.dart';
import 'package:obs_blade/utils/youtube/youtube_auth_service.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/chat_row_context.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/youtube_chat_message_row.dart';

import '../persistence/support/hive_test_harness.dart';
import 'support/fake_twitch_services.dart';

/// [ChatRowContext]: each platform's factory reads its room from the
/// store the same way the timelines did by hand, and a row given a room
/// takes its facts from it.
void main() {
  late Directory tempDir;
  late HiveTestHarness harness;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('chat_row_context_test');
    harness = HiveTestHarness(tempDir);
    await harness.init();
    await Hive.openBox(HiveKeys.Settings.name);
    await Hive.openBox<TwitchAuth>(HiveKeys.TwitchAuth.name);
    await Hive.openBox<KickAuth>(HiveKeys.KickAuth.name);
    await Hive.openBox<YouTubeAuth>(HiveKeys.YouTubeAuth.name);
  });

  tearDown(() async {
    await GetIt.instance.reset();
    await harness.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('Twitch', () {
    test('own channel: the user is the room, self names are login + '
        'display name', () {
      final store = TwitchChatStore(
        ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
      );
      store.user = FakeTwitchAuthService.user;

      final room = ChatRowContext.twitch(store);

      expect(room.platform, ChatType.Twitch);
      expect(room.sourceChannel, 'user-1');
      expect(room.broadcasterId, 'user-1');
      expect(room.selfDisplayNames, ['kounex', 'Kounex']);
      expect(room.canModerate, isFalse, reason: 'no manage scopes');
      expect(room.mentionHexFor, isNotNull);
      expect(room.mentionHexFor!('unknown'), isNull);
    });

    test('a selected channel is the room; the version follows the '
        'store', () {
      final store = TwitchChatStore(
        ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
      );
      store.user = FakeTwitchAuthService.user;
      store.selectedChannelId = 'other-9';
      store.lifecycleVersion = 4;

      final room = ChatRowContext.twitch(store);

      expect(room.sourceChannel, 'other-9');
      expect(room.broadcasterId, 'other-9');
      expect(room.lifecycleVersion, 4);
    });

    test('another buffered room: its own id, no mod sheet, no chatter '
        'colors (they are the selected room\'s)', () {
      final store = TwitchChatStore(
        ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
      );
      store.user = FakeTwitchAuthService.user;

      final room = ChatRowContext.twitch(store, channel: 'other-9');

      expect(room.sourceChannel, 'other-9');
      expect(room.broadcasterId, 'other-9');
      expect(room.selfDisplayNames, ['kounex', 'Kounex']);
      expect(room.canModerate, isFalse);
      expect(room.mentionHexFor, isNull);

      /// The selected room passed explicitly is the selected room
      final own = ChatRowContext.twitch(store, channel: 'user-1');
      expect(own.mentionHexFor, isNotNull);
    });

    test('signed out: no room, no self names', () {
      final store = TwitchChatStore(
        ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
      );

      final room = ChatRowContext.twitch(store);

      expect(room.sourceChannel, isNull);
      expect(room.selfDisplayNames.whereType<String>(), isEmpty);
    });
  });

  group('Kick', () {
    test('broadcaster id is the channel owner\'s user id once the channel '
        'resolved; self name and write access from the sign-in', () async {
      final store = KickChatStore();
      expect(ChatRowContext.kick(store).broadcasterId, isNull);
      expect(ChatRowContext.kick(store).canModerate, isFalse);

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
      store.authState = KickAuthState.signedIn;
      store.selectedChannelSlug = 'streamer';
      store.channelInfo = const KickChannelInfo(
        id: 5,
        userId: 1101,
        slug: 'streamer',
        chatroom: KickChatroom(id: 42),
      );

      final room = ChatRowContext.kick(store);

      expect(room.platform, ChatType.Kick);
      expect(room.sourceChannel, 'streamer');
      expect(room.broadcasterId, '1101');
      expect(room.selfDisplayNames, ['kicker']);
      expect(room.canModerate, store.canWrite);
      expect(room.canModerate, isTrue);
      expect(room.lifecycleVersion, 0);

      /// Kick sends @mentions as plain text: the row resolves names (and
      /// their colour) through the store
      expect(room.mentionHexFor, isNotNull);
      expect(room.mentionUserIdFor, isNotNull);
      expect(room.resolveMentionUserId, isNotNull);
    });
  });

  test('Kick: another channel keys its emotes by that channel\'s owner '
      '(none until it resolved) and gets no mod sheet', () {
    final store = KickChatStore();
    store.selectedChannelSlug = 'streamer';
    store.channelInfo = const KickChannelInfo(
      id: 5,
      userId: 1101,
      slug: 'streamer',
      chatroom: KickChatroom(id: 42),
    );

    expect(ChatRowContext.kick(store, slug: 'streamer').broadcasterId, '1101');
    final other = ChatRowContext.kick(store, slug: 'never-opened');
    expect(other.sourceChannel, 'never-opened');
    expect(other.broadcasterId, isNull);
    expect(other.canModerate, isFalse);
  });

  group('YouTube', () {
    test(
      'self name is the signed-in channel title; no broadcaster id',
      () async {
        await Hive.box<YouTubeAuth>(HiveKeys.YouTubeAuth.name).put(
          YouTubeAuth.kBoxKey,
          YouTubeAuth(
            accessToken: 'a',
            refreshToken: 'r',
            expiresAtMs: DateTime.now().millisecondsSinceEpoch + 3600000,
            scopes: kYouTubeChatScopes,
            channelTitle: 'My Channel',
            channelId: 'UCownchannel000000000000',
          ),
        );
        final store = YouTubeChatStore();

        final room = ChatRowContext.youTube(store);

        expect(room.platform, ChatType.YouTube);
        expect(room.selfDisplayNames, ['My Channel']);
        expect(room.broadcasterId, isNull);
        expect(room.canModerate, store.canWrite);
      },
    );
  });

  test('forPlatform: the registered store\'s room, null without one', () {
    expect(ChatRowContext.forPlatform(ChatType.Kick), isNull);
    expect(ChatRowContext.forPlatform(ChatType.Combined), isNull);

    GetIt.instance.registerSingleton<KickChatStore>(KickChatStore());
    expect(ChatRowContext.forPlatform(ChatType.Kick)?.platform, ChatType.Kick);
    expect(ChatRowContext.forPlatform(ChatType.Twitch), isNull);
  });

  testWidgets('a row given a room takes the self names from it', (
    tester,
  ) async {
    final washColor = AppStatusColors.standard.warning.withValues(alpha: 0.12);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: YouTubeChatMessageRow(
            message: YouTubeChatMessage(
              id: 'm1',
              snippet: YouTubeChatMessageSnippet(
                type: YouTubeChatMessageType.textMessage,
                publishedAt: DateTime.utc(2026, 11, 30),
                authorChannelId: 'chan-1',
                displayMessage: 'hey kounex',
                textMessageDetails: const YouTubeTextMessageDetails(
                  messageText: 'hey kounex',
                ),
              ),
              authorDetails: const YouTubeChatAuthorDetails(
                channelId: 'chan-1',
                displayName: 'Viewer',
              ),
            ),
            settingsBox: Hive.box(HiveKeys.Settings.name),
            room: const ChatRowContext(
              platform: ChatType.YouTube,
              selfDisplayNames: ['kounex'],
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(
      find.byWidgetPredicate((w) => w is ColoredBox && w.color == washColor),
      findsOneWidget,
    );
  });
}
