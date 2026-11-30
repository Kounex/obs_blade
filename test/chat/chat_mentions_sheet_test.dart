import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';
import 'package:mobx/mobx.dart' show runInAction;
import 'package:obs_blade/models/enums/chat_engine.dart';
import 'package:obs_blade/models/enums/chat_type.dart';
import 'package:obs_blade/models/kick_auth.dart';
import 'package:obs_blade/models/twitch_auth.dart';
import 'package:obs_blade/models/youtube_auth.dart';
import 'package:obs_blade/stores/views/chat_history.dart';
import 'package:obs_blade/stores/views/chat_mention_sources.dart';
import 'package:obs_blade/stores/views/chat_mentions.dart';
import 'package:obs_blade/stores/views/combined_chat.dart';
import 'package:obs_blade/stores/views/kick_chat.dart';
import 'package:obs_blade/stores/views/third_party_emotes.dart';
import 'package:obs_blade/stores/views/twitch_badges.dart';
import 'package:obs_blade/stores/views/twitch_chat.dart';
import 'package:obs_blade/stores/views/youtube_chat.dart';
import 'package:obs_blade/types/classes/combined/combined_combo.dart';
import 'package:obs_blade/types/classes/kick/kick_chat_message.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_chat_message.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/chat_lifecycle_events.dart';
import 'package:obs_blade/types/classes/twitch/twitch_channel_ref.dart';
import 'package:obs_blade/types/classes/youtube/youtube_chat_message.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/utils/kick/kick_auth_service.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/chat_mentions_button.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/chat_mentions_sheet.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/mod_action_sheet.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/kick_chat_message_row.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/twitch_chat_message_row.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/youtube_chat_message_row.dart';

import '../persistence/support/hive_test_harness.dart';
import 'support/fake_kick_services.dart';
import 'support/fake_twitch_services.dart';

KickChatMessage kickMessage(String id, String content, {int sender = 1}) =>
    KickChatMessage(
      id: id,
      content: content,
      createdAt: DateTime.utc(2026, 11, 30, 12, 1),
      sender: KickChatSender(
        id: sender,
        username: 'viewer$sender',
        slug: 'viewer$sender',
      ),
    );

YouTubeChatMessage youTubeMessage(String id, String text) => YouTubeChatMessage(
  id: id,
  snippet: YouTubeChatMessageSnippet(
    type: YouTubeChatMessageType.textMessage,
    publishedAt: DateTime.utc(2026, 11, 30, 12, 2),
    authorChannelId: 'UCviewer',
    displayMessage: text,
    textMessageDetails: YouTubeTextMessageDetails(messageText: text),
  ),
  authorDetails: const YouTubeChatAuthorDetails(
    channelId: 'UCviewer',
    displayName: 'Viewer',
  ),
);

ChatMessageEvent twitchMessage(String id, String text, {String room = 'r'}) =>
    ChatMessageEvent(
      broadcasterUserId: room,
      chatterUserId: 'u2',
      chatterUserLogin: 'viewer',
      chatterUserName: 'Viewer',
      messageId: id,
      message: ChatMessageText(
        text: text,
        fragments: [ChatMessageFragment(type: 'text', text: text)],
      ),
      receivedAt: DateTime.utc(2026, 11, 30, 12),
    );

Future<void> until(bool Function() condition) async {
  for (var i = 0; i < 1000 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

void main() {
  late Directory tempDir;
  late HiveTestHarness harness;
  late ChatHistoryStore history;
  late ChatMentionsStore mentions;
  late KickChatStore kick;
  late YouTubeChatStore youTube;

  Box settings() => Hive.box(HiveKeys.Settings.name);

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('chat_mentions_sheet');
    harness = HiveTestHarness(tempDir);
    await harness.init();
    await Hive.openBox(HiveKeys.Settings.name);
    await Hive.openBox<TwitchAuth>(HiveKeys.TwitchAuth.name);
    await Hive.openBox<KickAuth>(HiveKeys.KickAuth.name);
    await Hive.openBox<YouTubeAuth>(HiveKeys.YouTubeAuth.name);
    await settings().put(SettingsKeys.KickUsernames.name, ['aaa', 'bbb']);
    await Hive.box<KickAuth>(HiveKeys.KickAuth.name).put(
      KickAuth.kBoxKey,
      KickAuth(
        accessToken: 'a',
        refreshToken: 'r',
        expiresAtMs: DateTime.now().millisecondsSinceEpoch + 3600000,
        scopes: kKickChatScopes,
        userId: 9001,
        username: 'kicker',
      ),
    );
    history = ChatHistoryStore();
    kick = KickChatStore(
      channelService: FakeKickChannelService(),
      isProResolver: () => false,
      chatHistoryResolver: () => history,
    )..authState = KickAuthState.signedIn;
    youTube = YouTubeChatStore(
      isProResolver: () => false,
      chatHistoryResolver: () => history,
    );
    mentions = ChatMentionsStore(
      settingsBox: settings,
      chatHistory: () => history,
    );
    GetIt.instance
      ..registerSingleton<KickChatStore>(kick)
      ..registerSingleton<YouTubeChatStore>(youTube)
      ..registerSingleton<ChatMentionsStore>(mentions)
      ..registerSingleton<ThirdPartyEmoteStore>(
        ThirdPartyEmoteStore(service: FakeThirdPartyEmoteService()),
      );
  });

  tearDown(() async {
    await GetIt.instance.reset();
    mentions.dispose();
    await kick.dispose();
    await youTube.dispose();
    await harness.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  Future<void> select({String? kickSlug, String? youTubeLabel}) async {
    if (kickSlug != null) await kick.selectChannel(kickSlug);
    if (youTubeLabel != null) await youTube.selectChannel(youTubeLabel);
  }

  Widget host() => MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ChatMentionsButton(),
              TextButton(
                onPressed: () => showChatMentionsSheet(context),
                child: const Text('open'),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  group('sheet', () {
    testWidgets('rows from several platforms, each in its own row widget '
        'under platform, channel and time; filters narrow them', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await settings().put(SettingsKeys.ChatHighlightKeywords.name, 'hype');
        await select(kickSlug: 'aaa', youTubeLabel: 'Friend');
      });
      mentions
        ..attach(KickMentionSource(kick))
        ..attach(YouTubeMentionSource(youTube));
      runInAction(() {
        kick.messages.add(kickMessage('k1', 'hey kicker'));
        youTube.messages.add(youTubeMessage('y1', 'hype train'));
      });

      await tester.pumpWidget(host());
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('Mentions & highlights'), findsOneWidget);
      expect(find.byType(KickChatMessageRow), findsOneWidget);
      expect(find.byType(YouTubeChatMessageRow), findsOneWidget);
      expect(find.text('aaa'), findsOneWidget, reason: 'the Kick channel');
      expect(find.text('Friend'), findsOneWidget, reason: 'the YouTube entry');

      /// Mentions only: the keyword row goes
      await tester.tap(find.text('Mentions'));
      await tester.pumpAndSettle();
      expect(find.byType(KickChatMessageRow), findsOneWidget);
      expect(find.byType(YouTubeChatMessageRow), findsNothing);

      /// All + YouTube only
      await tester.tap(find.text('All').first);
      await tester.tap(find.byKey(const Key('chat-mentions-platform-YouTube')));
      await tester.pumpAndSettle();
      expect(find.byType(KickChatMessageRow), findsNothing);
      expect(find.byType(YouTubeChatMessageRow), findsOneWidget);
    });

    testWidgets('empty: highlighting off links to the options; signed out '
        'everywhere; nothing yet', (tester) async {
      await tester.runAsync(
        () => settings().put(SettingsKeys.ChatHighlightSelfMention.name, false),
      );
      mentions.attach(KickMentionSource(kick));
      await tester.pump();
      await tester.pumpWidget(host());
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Highlighting is off'), findsOneWidget);
      expect(
        find.byKey(const Key('chat-mentions-open-highlights')),
        findsOneWidget,
      );

      await tester.runAsync(() async {
        await settings().put(SettingsKeys.ChatHighlightSelfMention.name, true);
        await Future<void>.delayed(Duration.zero);
      });
      runInAction(() => kick.authState = KickAuthState.signedOut);
      await tester.pumpAndSettle();
      expect(find.text('Not signed in'), findsOneWidget);

      runInAction(() => kick.authState = KickAuthState.signedIn);
      await tester.pumpAndSettle();
      expect(find.text('No mentions yet'), findsOneWidget);
    });

    testWidgets('a Twitch delete while the sheet is open dims the row', (
      tester,
    ) async {
      final twitch =
          TwitchChatStore(
              ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
              isProResolver: () => false,
              chatHistoryResolver: () => history,
            )
            ..authState = TwitchAuthState.loggedIn
            ..user = FakeTwitchAuthService.user;
      addTearDown(twitch.dispose);
      GetIt.instance.registerSingleton<TwitchChatStore>(twitch);
      mentions.attach(TwitchMentionSource(twitch));
      twitch.appendChatMessageForTest(
        twitchMessage('t1', 'hey kounex', room: 'user-1'),
      );

      await tester.pumpWidget(host());
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      TwitchChatMessageRow row() => tester.widget<TwitchChatMessageRow>(
        find.byType(TwitchChatMessageRow),
      );
      expect(row().isDeleted, isFalse);

      twitch.applyMessageDelete(
        const ChatMessageDeleteEvent(
          messageId: 't1',
          targetUserId: 'u2',
          userName: 'Mod',
        ),
      );
      await tester.pump();

      expect(row().isDeleted, isTrue);
    });

    testWidgets('long press on a row of a channel not on screen offers Copy, '
        'not the mod sheet (mod actions act on the channel on screen)', (
      tester,
    ) async {
      await tester.runAsync(() => select(kickSlug: 'aaa'));
      mentions.attach(KickMentionSource(kick));
      runInAction(() => kick.messages.add(kickMessage('k1', 'kicker!')));
      await tester.runAsync(() => select(kickSlug: 'bbb'));
      expect(mentions.mentions.single.room, 'aaa');

      await tester.pumpWidget(host());
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.longPress(find.byType(KickChatMessageRow));
      await tester.pumpAndSettle();

      expect(find.byType(MessageActionSheet), findsOneWidget);
    });
  });

  group('badge', () {
    testWidgets('counts new matches; opening the sheet clears it', (
      tester,
    ) async {
      await tester.runAsync(() => select(kickSlug: 'aaa'));
      mentions.attach(KickMentionSource(kick));
      await tester.pumpWidget(host());
      expect(find.byKey(const Key('chat-mentions-badge')), findsNothing);

      runInAction(() {
        kick.messages.add(kickMessage('k1', 'kicker one'));
        kick.messages.add(kickMessage('k2', 'kicker two'));
        kick.messages.add(kickMessage('k3', 'unrelated'));
      });
      await tester.pump();
      expect(find.byKey(const Key('chat-mentions-badge')), findsOneWidget);
      expect(find.text('2'), findsOneWidget);

      await tester.tap(find.byKey(const Key('chat-mentions-button')));
      await tester.pumpAndSettle();
      expect(mentions.unreadCount, 0);
      expect(find.byKey(const Key('chat-mentions-badge')), findsNothing);
    });
  });

  group('tap -> room', () {
    test('another platform: switches the chat type and the channel and '
        'asks for the jump', () async {
      await settings().put(
        SettingsKeys.SelectedChatType.name,
        ChatType.YouTube,
      );
      await settings().put(
        SettingsKeys.SelectedChatEngine.name,
        ChatEngine.webView,
      );
      await select(kickSlug: 'aaa');
      mentions.attach(KickMentionSource(kick));
      runInAction(() => kick.messages.add(kickMessage('k1', 'kicker')));
      await select(kickSlug: 'bbb');

      await showChatMentionRoom(mentions.mentions.single);

      expect(settings().get(SettingsKeys.SelectedChatType.name), ChatType.Kick);
      expect(
        settings().get(SettingsKeys.SelectedChatEngine.name),
        ChatEngine.webView,
        reason: 'showing a room never changes the saved engine',
      );
      expect(kick.selectedChannelSlug, 'aaa');
      expect(kick.messages.map((m) => m.id), contains('k1'));
      expect(mentions.jumpRequest?.messageId, 'k1');
      expect(mentions.jumpRequest?.room, 'aaa');
    });

    testWidgets('a tap with chats on WebView asks first: Cancel changes '
        'nothing, "Open in native chat" switches the engine and shows the '
        'room', (tester) async {
      await tester.runAsync(() async {
        await settings().put(
          SettingsKeys.SelectedChatType.name,
          ChatType.YouTube,
        );
        await settings().put(
          SettingsKeys.SelectedChatEngine.name,
          ChatEngine.webView,
        );
        await select(kickSlug: 'aaa');
      });
      mentions.attach(KickMentionSource(kick));
      runInAction(() => kick.messages.add(kickMessage('k1', 'kicker hi')));
      await tester.runAsync(() => select(kickSlug: 'bbb'));

      await tester.pumpWidget(host());
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(KickChatMessageRow));
      await tester.pumpAndSettle();
      expect(find.text('Open in native chat?'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Mentions & highlights'), findsOneWidget);
      expect(
        settings().get(SettingsKeys.SelectedChatEngine.name),
        ChatEngine.webView,
      );
      expect(
        settings().get(SettingsKeys.SelectedChatType.name),
        ChatType.YouTube,
      );
      expect(kick.selectedChannelSlug, 'bbb');

      /// Real async from here: the confirmed tap writes the engine to Hive
      await tester.runAsync(() => tester.tap(find.byType(KickChatMessageRow)));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text('Open in native chat'));
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await tester.pumpAndSettle();

      expect(find.text('Mentions & highlights'), findsNothing);
      expect(
        settings().get(SettingsKeys.SelectedChatEngine.name),
        ChatEngine.native,
      );
      expect(settings().get(SettingsKeys.SelectedChatType.name), ChatType.Kick);
      expect(kick.selectedChannelSlug, 'aaa');
      expect(mentions.jumpRequest?.messageId, 'k1');
    });

    testWidgets('with native chats a tap closes the sheet and shows the '
        'room straight away', (tester) async {
      await tester.runAsync(() async {
        await settings().put(
          SettingsKeys.SelectedChatEngine.name,
          ChatEngine.native,
        );
        await select(kickSlug: 'aaa');
      });
      mentions.attach(KickMentionSource(kick));
      runInAction(() => kick.messages.add(kickMessage('k1', 'kicker hi')));
      await tester.runAsync(() => select(kickSlug: 'bbb'));

      await tester.pumpWidget(host());
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.byType(KickChatMessageRow));
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await tester.pumpAndSettle();

      expect(find.text('Open in native chat?'), findsNothing);
      expect(find.text('Mentions & highlights'), findsNothing);
      expect(kick.selectedChannelSlug, 'aaa');
    });

    group('Twitch', () {
      late TwitchChatStore twitch;

      setUp(() async {
        twitch = TwitchChatStore(
          authService: FakeTwitchAuthService()
            ..tokenScopes = const ['user:read:chat', 'user:write:chat'],
          eventSubFactory: (_, _, _, _, _, _, _, _, _, _) =>
              FakeTwitchEventSubService(),
          badgeStoreResolver: () =>
              TwitchBadgeStore(service: FakeTwitchBadgeService()),
          ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
          isProResolver: () => true,
          chatHistoryResolver: () => history,
        );
        await twitch.startLogin();
        GetIt.instance.registerSingleton<TwitchChatStore>(twitch);
        mentions.attach(TwitchMentionSource(twitch));
      });

      tearDown(() => twitch.dispose());

      test('the own channel is selected as null, another by its id', () async {
        await settings().put(
          SettingsKeys.SelectedChatType.name,
          ChatType.Twitch,
        );
        twitch.appendChatMessageForTest(
          twitchMessage('t1', 'kounex!', room: 'user-1'),
        );
        await twitch.addChannel(
          TwitchChannelRef(
            id: 'chan-1',
            login: 'chan1',
            displayName: 'Chan One',
            addedAt: DateTime.utc(2026, 11, 30),
          ),
        );
        expect(twitch.selectedChannelId, 'chan-1');

        await showChatMentionRoom(
          mentions.mentions.singleWhere((m) => m.messageId == 't1'),
        );
        expect(twitch.selectedChannelId, isNull);
        expect(twitch.canModerateSelectedChannel, twitch.canModerateChats);
        expect(mentions.jumpRequest?.room, 'user-1');
      });
    });

    group('Combined', () {
      late TwitchChatStore twitch;
      late CombinedChatStore combined;
      late FakeTwitchEventSubService eventSub;

      /// A combo of a Twitch channel and Kick 'aaa': leaving restores
      /// Twitch first (an awaited EventSub move), then Kick
      setUp(() async {
        eventSub = FakeTwitchEventSubService();
        twitch = TwitchChatStore(
          authService: FakeTwitchAuthService()
            ..tokenScopes = const ['user:read:chat', 'user:write:chat'],
          eventSubFactory: (_, _, _, _, _, _, _, _, _, _) => eventSub,
          badgeStoreResolver: () =>
              TwitchBadgeStore(service: FakeTwitchBadgeService()),
          ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
          isProResolver: () => true,
          chatHistoryResolver: () => history,
        );
        await twitch.startLogin();
        GetIt.instance.registerSingleton<TwitchChatStore>(twitch);
        await select(kickSlug: 'bbb');
        await settings().put(SettingsKeys.CombinedChatCombos.name, [
          CombinedCombo(
            id: 'c1',
            twitch: TwitchChannelRef(
              id: 'chan-1',
              login: 'chan1',
              displayName: 'Chan One',
              addedAt: DateTime.utc(2026, 11, 30),
            ),
            kickSlug: 'aaa',
          ).toJson(),
        ]);
        await settings().put(SettingsKeys.SelectedCombinedCombo.name, 'c1');
        combined = CombinedChatStore(
          twitchStore: () => twitch,
          youTubeStore: () => youTube,
          kickStore: () => kick,
          settingsBox: settings,
        );
        GetIt.instance.registerSingleton<CombinedChatStore>(combined);
        combined.bindToChatType();
        await settings().put(
          SettingsKeys.SelectedChatType.name,
          ChatType.Combined,
        );
        await until(
          () =>
              kick.selectedChannelSlug == 'aaa' &&
              twitch.selectedChannelId == 'chan-1',
        );
        mentions.attach(KickMentionSource(kick));

        /// Twitch moves its EventSub subscriptions over the network
        eventSub.onSwitchChannel = (_) =>
            Future<void>.delayed(const Duration(milliseconds: 40));
      });

      tearDown(() async {
        await combined.dispose();
        await twitch.dispose();
      });

      test('a message in a combined source focuses its platform (the '
          'combo stays)', () async {
        runInAction(() => kick.messages.add(kickMessage('k1', 'kicker')));

        await showChatMentionRoom(mentions.mentions.single);
        await until(() => combined.focusedPlatform == ChatType.Kick);

        expect(
          settings().get(SettingsKeys.SelectedChatType.name),
          ChatType.Kick,
        );
        expect(combined.active, isTrue);
        expect(kick.selectedChannelSlug, 'aaa');
        expect(mentions.jumpRequest?.messageId, 'k1');
      });

      test('a message from another room leaves Combined; the restore of '
          'the pre-combo channel doesn\'t switch it back', () async {
        /// A row buffered in 'ccc' before Combined took Kick over
        await kick.selectChannel('ccc');
        runInAction(() => kick.messages.add(kickMessage('c1', 'kicker')));
        await kick.selectChannel('aaa');
        expect(mentions.mentions.single.room, 'ccc');

        await showChatMentionRoom(mentions.mentions.single);
        await Future<void>.delayed(const Duration(milliseconds: 200));

        expect(combined.active, isFalse);
        expect(
          settings().get(SettingsKeys.SelectedChatType.name),
          ChatType.Kick,
        );
        expect(kick.selectedChannelSlug, 'ccc');
        expect(mentions.jumpRequest?.room, 'ccc');
      });
    });
  });
}
