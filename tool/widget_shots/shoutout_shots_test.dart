import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';
import 'package:obs_blade/models/twitch_auth.dart';
import 'package:obs_blade/stores/views/chat_history.dart';
import 'package:obs_blade/stores/views/third_party_emotes.dart';
import 'package:obs_blade/stores/views/twitch_badges.dart';
import 'package:obs_blade/stores/views/twitch_chat.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_chat_message.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/utils/twitch/twitch_auth_service.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/chat_user_card_sheet.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/mod_action_sheet.dart';

import '../../test/chat/support/fake_twitch_services.dart';
import 'support/shots_harness.dart';

/// C3 Twitch shoutout: the row in the message mod sheet and on the user
/// card - available, sign-in-again (token from before the stream tools
/// scopes) and in flight.
void main() {
  final harness = ShotsHarness();
  late FakeTwitchAuthService auth;
  late FakeTwitchModerationService moderation;
  late TwitchChatStore store;

  final event = ChatMessageEvent(
    broadcasterUserId: 'user-1',
    chatterUserId: 'u9',
    chatterUserLogin: 'averyverylongchatterlogin',
    chatterUserName: 'AVeryVeryLongChatterLogin',
    messageId: 'm1',
    message: ChatMessageText(
      text: 'gg, that raid was huge',
      fragments: [
        ChatMessageFragment(type: 'text', text: 'gg, that raid was huge'),
      ],
    ),
  );

  setUpAll(ShotsHarness.loadFonts);
  setUp(() async {
    await harness.setUp();
    auth = FakeTwitchAuthService();
    moderation = FakeTwitchModerationService();
    store = TwitchChatStore(
      authService: auth,
      isProResolver: () => true,
      eventSubFactory: (_, _, _, _, _, _, _, _, _, _) =>
          FakeTwitchEventSubService(),
      ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
      badgeStoreResolver: () =>
          TwitchBadgeStore(service: FakeTwitchBadgeService()),
      messageService: FakeTwitchMessageService(),
      channelService: FakeTwitchChannelService(),
      moderationService: moderation,
    );
    GetIt.instance
      ..registerSingleton<ChatHistoryStore>(ChatHistoryStore())
      ..registerSingleton<ThirdPartyEmoteStore>(
        ThirdPartyEmoteStore(service: FakeThirdPartyEmoteService()),
      )
      ..registerSingleton<TwitchBadgeStore>(
        TwitchBadgeStore(service: FakeTwitchBadgeService()),
      )
      ..registerSingleton<TwitchChatStore>(store);
  });
  tearDown(() async {
    await GetIt.instance.reset();
    await harness.tearDown();
  });

  /// Signed in with [scopes] - the Hive write runs outside the fake zone
  Future<void> signIn(WidgetTester tester, List<String> scopes) async {
    auth.tokenScopes = scopes;
    await tester.runAsync(store.startLogin);
    expect(
      Hive.box<TwitchAuth>(HiveKeys.TwitchAuth.name).get(TwitchAuth.kBoxKey),
      isNotNull,
    );
    store.appendChatMessageForTest(event);
  }

  final preUpgrade = [
    for (final scope in kTwitchChatScopes)
      if (!kTwitchStreamToolsScopes.contains(scope)) scope,
  ];

  /// As a mod sees it (Reply with write access)
  Widget sheet() => ShotsHarness.inSheet(
    () => ModActionSheet(
      event: event,
      onFailure: (_) {},
      onCopy: () {},
      onReply: () {},
    ),
  );

  for (final (suffix, size) in [
    ('phone', kShotPhone),
    ('se', const Size(375, 667)),
    ('narrow', const Size(320, 568)),
    ('tablet', kShotTablet),
  ]) {
    testWidgets('mod sheet, available, $suffix', (tester) async {
      await signIn(tester, kTwitchChatScopes);
      await harness.shot(tester, 'shoutout_sheet_$suffix', sheet(), size: size);
    });

    testWidgets('mod sheet, sign in again, $suffix', (tester) async {
      await signIn(tester, preUpgrade);
      await harness.shot(
        tester,
        'shoutout_sheet_cta_$suffix',
        sheet(),
        size: size,
      );
    });
  }

  testWidgets('mod sheet, in flight', (tester) async {
    await signIn(tester, kTwitchChatScopes);
    moderation.shoutoutGate = Completer<void>();
    await harness.shot(tester, 'shoutout_sheet_flight_base', sheet());
    await tester.tap(find.text('Shoutout AVeryVeryLongChatterLogin'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../../build/widget_shots/shoutout_sheet_flight.png'),
    );
    moderation.shoutoutGate!.complete();
    await tester.pump(const Duration(seconds: 5));
  });

  for (final (suffix, scopes) in [
    ('available', kTwitchChatScopes),
    ('cta', preUpgrade),
  ]) {
    testWidgets('user card, $suffix', (tester) async {
      await signIn(tester, scopes);
      await harness.shot(
        tester,
        'shoutout_card_$suffix',
        Builder(
          builder: (context) => ChatUserCardSheet(
            userId: 'u9',
            userService: FakeTwitchUserService(),
            hostContext: context,
          ),
        ),
      );
    });
  }
}
