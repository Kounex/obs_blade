import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:obs_blade/utils/stream_info/twitch_poll_controller.dart';
import 'package:obs_blade/utils/stream_info/twitch_prediction_controller.dart';
import 'package:hive_ce/hive.dart';
import 'package:obs_blade/models/twitch_auth.dart';
import 'package:obs_blade/stores/views/third_party_emotes.dart';
import 'package:obs_blade/stores/views/twitch_badges.dart';
import 'package:obs_blade/stores/views/twitch_chat.dart';
import 'package:obs_blade/types/classes/twitch/chat_settings.dart';
import 'package:obs_blade/types/classes/twitch/chat_system_notice.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/automod_events.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_chat_message.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/utils/twitch/twitch_auth_service.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/automod_queue_sheet.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/channel_bans_sheet.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/channel_mod_sheet.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/twitch_chatters_sheet.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/native_chat_text_field.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/twitch_device_code_dialog.dart';

import '../persistence/support/hive_test_harness.dart';
import 'support/fake_twitch_services.dart';
import 'support/fake_twitch_polls.dart';
import 'support/fake_twitch_predictions.dart';

ChatMessageEvent chatMessage(String id, String chatterId) => ChatMessageEvent(
  broadcasterUserId: 'user-1',
  chatterUserId: chatterId,
  chatterUserLogin: 'user$chatterId',
  chatterUserName: 'User$chatterId',
  messageId: id,
  message: ChatMessageText(
    text: 'text $id',
    fragments: [ChatMessageFragment(type: 'text', text: 'text $id')],
  ),
);

const _fullRoomScopes = [
  'user:read:chat',
  'user:write:chat',
  'moderator:manage:chat_messages',
  'moderator:manage:banned_users',
  'moderator:manage:chat_settings',
  'moderator:manage:shield_mode',
  'moderator:manage:announcements',
];

const _clearOnlyScopes = [
  'user:read:chat',
  'user:write:chat',
  'moderator:manage:chat_messages',
  'moderator:manage:banned_users',
];

const _automodScopes = [..._fullRoomScopes, 'moderator:manage:automod'];

void main() {
  late Directory tempDir;
  late HiveTestHarness harness;
  late FakeTwitchAuthService authService;
  late FakeTwitchEventSubService eventSubService;
  late FakeTwitchModerationService moderationService;
  late TwitchChatStore store;

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
    await settle(tester);
  }

  Future<void> openSheet(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showChannelModSheet(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await settle(tester);
    // Let refreshRoomModState finish and rebuild the sheet.
    await settle(tester);
  }

  Future<void> login({List<String> scopes = _fullRoomScopes}) async {
    authService.tokenScopes = scopes;
    store = TwitchChatStore(
      authService: authService,
      isProResolver: () => true,
      eventSubFactory:
          (
            _,
            __,
            ___,
            ____,
            _____,
            ______,
            _______,
            ________,
            _________,
            __________,
          ) => eventSubService,
      badgeStoreResolver: () =>
          TwitchBadgeStore(service: FakeTwitchBadgeService()),
      moderationService: moderationService,
      channelService: FakeTwitchChannelService(),
      ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
    );
    await store.startLogin();
    store.chatConnection = TwitchChatConnectionState.live;
    if (GetIt.instance.isRegistered<TwitchChatStore>()) {
      await GetIt.instance.reset();
    }
    GetIt.instance.registerSingleton<TwitchChatStore>(store);
    GetIt.instance.registerSingleton<TwitchBadgeStore>(
      TwitchBadgeStore(service: FakeTwitchBadgeService()),
    );
    GetIt.instance.registerSingleton<ThirdPartyEmoteStore>(
      ThirdPartyEmoteStore(service: FakeThirdPartyEmoteService()),
    );
  }

  Future<void> harnessSetUp({List<String> scopes = _fullRoomScopes}) async {
    tempDir = await Directory.systemTemp.createTemp('channel_mod_sheet_test');
    harness = HiveTestHarness(tempDir);
    await harness.init();
    await Hive.openBox(HiveKeys.Settings.name);
    await Hive.openBox<TwitchAuth>(HiveKeys.TwitchAuth.name);
    authService = FakeTwitchAuthService();
    eventSubService = FakeTwitchEventSubService();
    moderationService = FakeTwitchModerationService();
    await login(scopes: scopes);
  }

  Future<void> harnessTearDown() async {
    await GetIt.instance.reset();
    await store.dispose();
    await harness.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  }

  group('full room scopes', () {
    setUp(() => harnessSetUp());
    tearDown(harnessTearDown);

    testWidgets('open sheet shows channel title and sections', (tester) async {
      await openSheet(tester);

      expect(find.textContaining('Moderate'), findsOneWidget);
      expect(find.textContaining('kounex'), findsOneWidget);
      expect(find.text('Chat'), findsOneWidget);
      expect(find.text('Modes'), findsOneWidget);
      expect(find.text('Shield'), findsOneWidget);
      expect(find.text('Announce'), findsOneWidget);
      expect(find.text('Clear chat'), findsOneWidget);
      expect(find.textContaining('Emote'), findsOneWidget);
      expect(moderationService.getSettingsCalls, 1);
      expect(moderationService.getShieldCalls, 1);
    });

    testWidgets('"Stream info" on the own channel, not in a moderated one', (
      tester,
    ) async {
      await openSheet(tester);
      expect(find.byKey(const Key('stream-info-entry-Twitch')), findsOneWidget);
      Navigator.of(tester.element(find.text('Chat'))).pop();
      await settle(tester);

      store.moderatedChannelIds.add('chan-mod');
      store.selectedChannelId = 'chan-mod';
      await openSheet(tester);
      expect(find.byKey(const Key('stream-info-entry-Twitch')), findsNothing);
    });

    testWidgets('"Polls & predictions" on the own channel only; Poll… opens '
        'the poll sheet', (tester) async {
      final polls = TwitchPollController(FakeTwitchPollBackend());
      final predictions = TwitchPredictionController(
        FakeTwitchPredictionBackend(),
      );
      GetIt.instance
        ..registerSingleton<TwitchPollController>(polls)
        ..registerSingleton<TwitchPredictionController>(predictions);
      addTearDown(polls.dispose);
      addTearDown(predictions.dispose);

      await openSheet(tester);
      expect(find.text('Polls & predictions'), findsOneWidget);
      expect(find.byKey(const Key('twitch-poll-entry')), findsOneWidget);
      expect(find.byKey(const Key('twitch-prediction-entry')), findsOneWidget);
      await tapVisible(tester, find.byKey(const Key('twitch-poll-entry')));
      await settle(tester);
      expect(find.byKey(const Key('twitch-poll-title')), findsOneWidget);
      Navigator.of(tester.element(find.text('Poll'))).pop();
      await settle(tester);

      store.moderatedChannelIds.add('chan-mod');
      store.selectedChannelId = 'chan-mod';
      await openSheet(tester);
      expect(find.byKey(const Key('twitch-poll-entry')), findsNothing);
      expect(find.byKey(const Key('twitch-prediction-entry')), findsNothing);
    });

    testWidgets('a token from before the stream tools bundle: the chatters '
        'row asks for a sign-in', (tester) async {
      await openSheet(tester);
      expect(find.text('Viewers'), findsOneWidget);
      expect(find.text('Sign in again for the chatters list'), findsOneWidget);
      expect(find.text('Chatters…'), findsNothing);
    });

    testWidgets('no chatters row where the user can\'t moderate', (
      tester,
    ) async {
      store.selectedChannelId = 'not-a-mod-here';
      await openSheet(tester);
      expect(find.text('Viewers'), findsNothing);
      expect(find.text('Sign in again for the chatters list'), findsNothing);
    });

    testWidgets('Bans & requests… opens the ban inbox sheet', (tester) async {
      await openSheet(tester);

      expect(find.text('Bans'), findsOneWidget);
      await tapVisible(tester, find.text('Bans & requests…'));

      expect(find.byType(ChannelBansSheet), findsOneWidget);
      expect(find.text('Unban requests'), findsOneWidget);
    });

    testWidgets('Clear → confirm → Helix clear, local clear, sheet closes', (
      tester,
    ) async {
      store.appendChatMessageForTest(chatMessage('m1', 'u1'));
      store.appendChatMessageForTest(chatMessage('m2', 'u2'));

      await openSheet(tester);
      await tapVisible(tester, find.text('Clear chat'));

      expect(find.textContaining('Clear'), findsWidgets);
      expect(moderationService.clearCalls, 0);

      await tapVisible(tester, find.text('Clear').last);

      expect(moderationService.clearCalls, 1);
      expect(moderationService.lastClearBroadcasterId, 'user-1');
      expect(store.isMessageDeleted('m1'), isTrue);
      expect(store.isMessageDeleted('m2'), isTrue);
      expect(store.systemNotices.single.kind, ChatSystemNoticeKind.chatCleared);
      expect(find.byType(ChannelModSheet), findsNothing);
    });

    testWidgets('canceling Clear confirm leaves sheet open and skips Helix', (
      tester,
    ) async {
      store.appendChatMessageForTest(chatMessage('m1', 'u1'));

      await openSheet(tester);
      await tapVisible(tester, find.text('Clear chat'));
      await tapVisible(tester, find.text('Cancel'));

      expect(moderationService.clearCalls, 0);
      expect(store.isMessageDeleted('m1'), isFalse);
      expect(find.byType(ChannelModSheet), findsOneWidget);
      expect(find.text('Clear chat'), findsOneWidget);
    });

    testWidgets('toggle emote-only off→on confirms then updates settings', (
      tester,
    ) async {
      moderationService.chatSettings = const TwitchChatSettings(
        emoteMode: false,
        followerMode: false,
        followerModeDurationMinutes: null,
        subscriberMode: false,
        slowMode: false,
        slowModeWaitTimeSeconds: null,
        uniqueChatMode: false,
      );
      store.roomChatSettings = moderationService.chatSettings;

      await openSheet(tester);
      await tapVisible(tester, find.textContaining('Emote'));

      expect(moderationService.updateSettingsCalls, 0);
      await tapVisible(tester, find.text('Enable').last);

      expect(moderationService.updateSettingsCalls, 1);
      expect(moderationService.lastUpdateEmoteMode, isTrue);
      expect(store.roomChatSettings?.emoteMode, isTrue);
      expect(find.byType(ChannelModSheet), findsOneWidget);
    });

    testWidgets('followers-only enable → preset → confirm with minutes', (
      tester,
    ) async {
      moderationService.chatSettings = const TwitchChatSettings(
        emoteMode: false,
        followerMode: false,
        followerModeDurationMinutes: null,
        subscriberMode: false,
        slowMode: false,
        slowModeWaitTimeSeconds: null,
        uniqueChatMode: false,
      );
      store.roomChatSettings = moderationService.chatSettings;

      await openSheet(tester);
      await tapVisible(tester, find.textContaining('Followers'));

      expect(find.byIcon(CupertinoIcons.chevron_back), findsOneWidget);
      expect(find.text('10 minutes'), findsOneWidget);
      expect(moderationService.updateSettingsCalls, 0);

      await tapVisible(tester, find.text('10 minutes'));

      expect(find.textContaining('Followers'), findsWidgets);
      await tapVisible(tester, find.text('Enable').last);

      expect(moderationService.updateSettingsCalls, 1);
      expect(moderationService.lastUpdateFollowerMode, isTrue);
      expect(moderationService.lastUpdateFollowerDurationMinutes, 10);
    });

    testWidgets('a preset step is a sheet of its own: back brings the root '
        'back, and so does applying a preset', (tester) async {
      moderationService.chatSettings = const TwitchChatSettings(
        emoteMode: false,
        followerMode: false,
        followerModeDurationMinutes: null,
        subscriberMode: false,
        slowMode: false,
        slowModeWaitTimeSeconds: null,
        uniqueChatMode: false,
      );
      store.roomChatSettings = moderationService.chatSettings;

      await openSheet(tester);
      final root = find.text('Moderate #${store.effectiveBroadcasterLogin}');
      expect(root, findsOneWidget);

      await tapVisible(tester, find.textContaining('Slow mode').first);
      expect(root, findsNothing);
      expect(find.text('Slow mode delay'), findsOneWidget);
      expect(find.byType(ChannelModSheet), findsOneWidget);

      await tapVisible(tester, find.byKey(const Key('chat-sheet-back')));
      expect(root, findsOneWidget);
      expect(find.text('Slow mode delay'), findsNothing);

      await tapVisible(tester, find.textContaining('Slow mode').first);
      await tapVisible(tester, find.text('30 seconds'));
      await tapVisible(tester, find.text('Enable').last);
      expect(moderationService.lastUpdateSlowModeWaitSeconds, 30);
      expect(root, findsOneWidget);
      expect(find.byType(ChannelModSheet), findsOneWidget);
    });

    testWidgets('Shield on → confirm → update shield', (tester) async {
      moderationService.shieldModeActive = false;
      store.roomShieldModeActive = false;

      await openSheet(tester);
      await tapVisible(tester, find.textContaining('Shield Mode'));

      expect(moderationService.updateShieldCalls, 0);
      await tapVisible(tester, find.text('Enable').last);

      expect(moderationService.updateShieldCalls, 1);
      expect(moderationService.lastShieldIsActive, isTrue);
      expect(store.roomShieldModeActive, isTrue);
    });

    testWidgets('Announce compose Send with color closes sheet', (
      tester,
    ) async {
      await openSheet(tester);
      await tapVisible(tester, find.text('Announce…'));

      expect(find.byIcon(CupertinoIcons.chevron_back), findsOneWidget);
      expect(find.text('Announce'), findsOneWidget);
      expect(find.byIcon(CupertinoIcons.paperplane_fill), findsOneWidget);

      /// Empty → Send disabled.
      await tester.tap(find.byIcon(CupertinoIcons.paperplane_fill));
      await settle(tester);
      expect(moderationService.announceCalls, 0);

      expect(find.byType(NativeChatTextField), findsOneWidget);
      await tester.enterText(
        find.descendant(
          of: find.byType(NativeChatTextField),
          matching: find.byType(TextField),
        ),
        'Hello chat',
      );
      await tester.pump();
      await tapVisible(tester, find.text('Blue'));
      await tester.tap(find.byIcon(CupertinoIcons.paperplane_fill));
      await settle(tester);

      expect(moderationService.announceCalls, 1);
      expect(moderationService.lastAnnounceMessage, 'Hello chat');
      expect(moderationService.lastAnnounceColor, 'blue');
      expect(find.byType(ChannelModSheet), findsNothing);
    });

    testWidgets('AutoMod row stays hidden without the manage scope', (
      tester,
    ) async {
      await openSheet(tester);

      expect(find.textContaining('AutoMod'), findsNothing);
    });
  });

  group('clear-only scopes', () {
    setUp(() => harnessSetUp(scopes: _clearOnlyScopes));
    tearDown(harnessTearDown);

    testWidgets(
      'missing manage scopes: modes/shield/announce re-login; Clear works',
      (tester) async {
        /// Next device-code poll fails so the re-login dialog stays open.
        authService.failPollWith = const TwitchAuthException('denied');
        store.appendChatMessageForTest(chatMessage('m1', 'u1'));

        await openSheet(tester);
        expect(find.text('Clear chat'), findsOneWidget);
        expect(find.textContaining('Emote'), findsOneWidget);

        await tapVisible(tester, find.textContaining('Emote'));

        expect(moderationService.updateSettingsCalls, 0);
        expect(find.byType(TwitchDeviceCodeDialog), findsOneWidget);

        Navigator.of(tester.element(find.byType(TwitchDeviceCodeDialog))).pop();
        store.cancelLogin();
        await settle(tester);

        await tapVisible(tester, find.text('Clear chat'));
        await tapVisible(tester, find.text('Clear').last);

        expect(moderationService.clearCalls, 1);
        expect(store.isMessageDeleted('m1'), isTrue);
        expect(find.byType(ChannelModSheet), findsNothing);
      },
    );
  });

  group('automod manage scope', () {
    setUp(() => harnessSetUp(scopes: _automodScopes));
    tearDown(harnessTearDown);

    testWidgets('AutoMod row opens the queue sheet', (tester) async {
      await openSheet(tester);

      expect(find.text('AutoMod'), findsOneWidget);
      expect(find.text('AutoMod queue…'), findsOneWidget);

      await tapVisible(tester, find.text('AutoMod queue…'));
      await settle(tester);

      expect(find.byType(AutoModQueueSheet), findsOneWidget);
      expect(find.text('No held messages'), findsOneWidget);
    });

    testWidgets('the row shows the live queue count', (tester) async {
      store.applyAutoModMessageHold(
        const AutoModMessageHoldEvent(
          messageId: 'am-1',
          userId: 'u-1',
          userLogin: 'shady',
          userName: 'Shady',
          message: AutoModMessageContent(text: 'held text'),
          reason: 'automod',
        ),
      );

      await openSheet(tester);

      expect(find.text('AutoMod queue (1)…'), findsOneWidget);
    });
  });

  group('chatters scope', () {
    setUp(
      () =>
          harnessSetUp(scopes: [..._fullRoomScopes, 'moderator:read:chatters']),
    );
    tearDown(harnessTearDown);

    testWidgets('Chatters… closes the mod sheet and opens the list', (
      tester,
    ) async {
      await openSheet(tester);
      expect(find.text('Chatters…'), findsOneWidget);
      await tapVisible(tester, find.text('Chatters…'));
      await settle(tester);
      expect(find.byType(ChannelModSheet), findsNothing);
      expect(find.byType(TwitchChattersSheet), findsOneWidget);
    });
  });
}
