import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';
import 'package:obs_blade/models/enums/chat_type.dart';
import 'package:obs_blade/models/kick_auth.dart';
import 'package:obs_blade/models/youtube_auth.dart';
import 'package:obs_blade/stores/views/chat_history.dart';
import 'package:obs_blade/stores/views/combined_chat.dart';
import 'package:obs_blade/stores/views/kick_chat.dart';
import 'package:obs_blade/stores/views/twitch_chat.dart';
import 'package:obs_blade/stores/views/youtube_chat.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/classes/kick/kick_chat_message.dart';
import 'package:obs_blade/types/classes/youtube/youtube_chat_message.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/chat_search_sheet.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/chat_tts_controls.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/native_chat_chrome.dart';

import 'package:obs_blade/utils/kick/kick_auth_service.dart';
import 'package:obs_blade/utils/youtube/youtube_auth_service.dart';
import 'package:obs_blade/utils/youtube_target.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/native_chat_options_sheet.dart';

import '../../test/chat/support/fake_kick_services.dart';
import '../../test/chat/support/fake_twitch_services.dart';
import '../../test/chat/support/fake_youtube_services.dart';
import 'support/shots_harness.dart';

/// Native chat options per platform and in combined chat: "All chats"
/// rows, then the platform's own section (combined: platform tabs).
void main() {
  final harness = ShotsHarness();

  setUpAll(ShotsHarness.loadFonts);
  setUp(() async {
    await harness.setUp();
    await Hive.box<KickAuth>(HiveKeys.KickAuth.name).put(
      KickAuth.kBoxKey,
      KickAuth(
        accessToken: 'a',
        refreshToken: 'r',
        expiresAtMs: DateTime.now().millisecondsSinceEpoch + 3600000,
        scopes: kKickChatScopes,
        userId: 9001,
        username: 'kicker',
        channelSlug: 'kicker',
      ),
    );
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
    final twitch = TwitchChatStore(
      authService: FakeTwitchAuthService(),
      isProResolver: () => true,
      eventSubFactory: (_, _, _, _, _, _, _, _, _, _) =>
          FakeTwitchEventSubService(),
      ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
    );
    final youTube = YouTubeChatStore(
      authService: FakeYouTubeAuthService(),
      chatService: FakeYouTubeLiveChatService(),
      liveResolver: FakeYouTubeLiveResolver(),
      isProResolver: () => true,
    );
    final kick = KickChatStore(
      channelService: FakeKickChannelService(),
      apiService: FakeKickApiService(),
      isProResolver: () => true,
      pusherFactory: ({required onEvent, required onStateChanged}) =>
          FakeKickPusherService(
            onEvent: onEvent,
            onStateChanged: onStateChanged,
          ),
    );
    kick.authState = KickAuthState.signedIn;
    kick.ownChannelSlug = 'kicker';
    youTube.authState = YouTubeAuthState.signedIn;
    youTube.ownChannel = const YouTubeChatChannel(
      label: kYouTubeOwnChannelLabel,
      target: YouTubeChannelTarget('channel/UCownchannel000000000000'),
      isOwn: true,
      title: 'My Channel',
    );
    GetIt.instance
      ..registerSingleton<TwitchChatStore>(twitch)
      ..registerSingleton<YouTubeChatStore>(youTube)
      ..registerSingleton<KickChatStore>(kick)
      ..registerSingleton<CombinedChatStore>(
        CombinedChatStore(
          twitchStore: () => twitch,
          youTubeStore: () => youTube,
          kickStore: () => kick,
        ),
      );
  });
  tearDown(() async {
    await GetIt.instance.reset();
    await harness.tearDown();
  });

  for (final type in [
    ChatType.Twitch,
    ChatType.YouTube,
    ChatType.Kick,
    ChatType.Combined,
  ]) {
    testWidgets('options ${type.name}', (tester) async {
      await harness.shot(
        tester,
        'options_${type.name.toLowerCase()}',
        NativeChatOptionsSheet(chatType: type),
      );
    });
  }

  testWidgets('combined narrow, Kick tab', (tester) async {
    await harness.shot(
      tester,
      'options_combined_narrow_base',
      const NativeChatOptionsSheet(chatType: ChatType.Combined),
      size: const Size(320, 640),
    );
    await tester.ensureVisible(find.byKey(const Key('options-tab-Kick')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('options-tab-Kick')));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile(
        '../../build/widget_shots/options_combined_narrow_kick.png',
      ),
    );
  });

  testWidgets('text to speech: headings over their rows', (tester) async {
    await harness.shot(
      tester,
      'tts_settings',
      Builder(
        builder: (context) => BaseSheetScaffold(
          header: Text('Text to speech', style: baseSheetTitleStyle(context)),
          body: const ChatTtsSettingsRows(),
        ),
      ),
      size: const Size(390, 1400),
    );
  });

  testWidgets('combined search with a hidden match', (tester) async {
    final kick = GetIt.instance<KickChatStore>();
    final youTube = GetIt.instance<YouTubeChatStore>();
    youTube.messages.add(
      YouTubeChatMessage(
        id: 'yt-1',
        snippet: YouTubeChatMessageSnippet(
          type: YouTubeChatMessageType.textMessage,
          publishedAt: DateTime.utc(2026, 10, 5, 12),
          authorChannelId: 'chan-1',
          displayMessage: 'gg that was clean',
          textMessageDetails: const YouTubeTextMessageDetails(
            messageText: 'gg that was clean',
          ),
        ),
        authorDetails: const YouTubeChatAuthorDetails(
          channelId: 'chan-1',
          displayName: 'Tuber',
        ),
      ),
    );
    kick.messages.add(
      KickChatMessage(
        id: 'k-1',
        content: 'gg ez noobs',
        type: KickChatMessageType.message,
        createdAt: DateTime.utc(2026, 10, 5, 12, 1),
        sender: const KickChatSender(id: 5, username: 'troll'),
      ),
    );
    await tester.runAsync(() async {
      await Hive.box(
        HiveKeys.Settings.name,
      ).put(SettingsKeys.ChatIgnoredUsers.name, 'troll');
      await Hive.box(HiveKeys.Settings.name).flush();
    });
    await harness.shot(
      tester,
      'search_combined_hidden_base',
      ChatSearchSheet(chatType: ChatType.Combined, onBack: () {}),
    );
    await tester.enterText(find.byKey(const Key('chat-search-field')), 'gg');
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile(
        '../../build/widget_shots/search_combined_hidden_off.png',
      ),
    );
    await tester.tap(find.byKey(const Key('chat-search-show-hidden')));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile(
        '../../build/widget_shots/search_combined_hidden_on.png',
      ),
    );
  });

  /// Search rows wash a mention of the signed-in user like the chat does
  /// (batch B2, 2026-11-30): Kick `kicker`, YouTube "My Channel"
  testWidgets('combined search with self mentions', (tester) async {
    final kick = GetIt.instance<KickChatStore>();
    final youTube = GetIt.instance<YouTubeChatStore>();
    youTube.messages.add(
      YouTubeChatMessage(
        id: 'yt-1',
        snippet: YouTubeChatMessageSnippet(
          type: YouTubeChatMessageType.textMessage,
          publishedAt: DateTime.utc(2026, 10, 5, 12),
          authorChannelId: 'chan-1',
          displayMessage: 'gg My Channel, that was clean',
          textMessageDetails: const YouTubeTextMessageDetails(
            messageText: 'gg My Channel, that was clean',
          ),
        ),
        authorDetails: const YouTubeChatAuthorDetails(
          channelId: 'chan-1',
          displayName: 'Tuber',
        ),
      ),
    );
    kick.messages.addAll([
      KickChatMessage(
        id: 'k-1',
        content: 'gg kicker',
        type: KickChatMessageType.message,
        createdAt: DateTime.utc(2026, 10, 5, 12, 1),
        sender: const KickChatSender(id: 5, username: 'fan'),
      ),
      KickChatMessage(
        id: 'k-2',
        content: 'gg all',
        type: KickChatMessageType.message,
        createdAt: DateTime.utc(2026, 10, 5, 12, 2),
        sender: const KickChatSender(id: 6, username: 'other'),
      ),
    ]);
    await harness.shot(
      tester,
      'search_combined_self_base',
      ChatSearchSheet(chatType: ChatType.Combined, onBack: () {}),
    );
    await tester.enterText(find.byKey(const Key('chat-search-field')), 'gg');
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../../build/widget_shots/search_combined_self.png'),
    );
  });

  /// A page is a sheet of its own: mid-hop (options sliding down, the
  /// page up) and settled
  testWidgets('options page as its own sheet', (tester) async {
    await harness.shot(
      tester,
      'options_page_base',
      Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () =>
                showNativeChatOptionsSheet(context, chatType: ChatType.Twitch),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(find.text('Appearance'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../../build/widget_shots/options_page_midway.png'),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../../build/widget_shots/options_page_sheet.png'),
    );
  });

  /// Session history page at the three memory-estimate color states
  /// (default 50k = green (≤ 75 MB band), 100k = amber, max = red),
  /// phone + 320 pt narrow
  for (final (name, cap) in [
    ('default', kChatHistoryCapDefault),
    ('mid', 100000),
    ('max', kChatHistoryCapMax),
  ]) {
    for (final narrow in [false, true]) {
      testWidgets('chat history page $name${narrow ? ' narrow' : ''}', (
        tester,
      ) async {
        await tester.runAsync(() async {
          await Hive.box(
            HiveKeys.Settings.name,
          ).put(SettingsKeys.ChatHistoryCap.name, cap);
          await Hive.box(HiveKeys.Settings.name).flush();
        });
        await harness.shot(
          tester,
          'options_chat_history_host',
          Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showNativeChatOptionsSheet(
                  context,
                  chatType: ChatType.Twitch,
                ),
                child: const Text('open'),
              ),
            ),
          ),
          size: narrow ? const Size(320, 640) : kShotPhone,
        );
        await tester.tap(find.text('open'));
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        await tester.ensureVisible(find.text('Session history'));
        await tester.pump();
        await tester.tap(find.text('Session history'));
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile(
            '../../build/widget_shots/options_chat_history_$name${narrow ? '_narrow' : ''}.png',
          ),
        );
      });
    }
  }
}
