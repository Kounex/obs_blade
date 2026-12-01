import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';
import 'package:obs_blade/models/twitch_auth.dart';
import 'package:obs_blade/stores/views/third_party_emotes.dart';
import 'package:obs_blade/stores/views/twitch_badges.dart';
import 'package:obs_blade/stores/views/twitch_chat.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/utils/twitch/twitch_chatters_service.dart';
import 'package:obs_blade/utils/twitch/twitch_user_service.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/chat_user_card_sheet.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/twitch_chatters_sheet.dart';

import '../persistence/support/hive_test_harness.dart';
import 'support/fake_twitch_chatters.dart';
import 'support/fake_twitch_services.dart';

void main() {
  late Directory tempDir;
  late HiveTestHarness harness;
  late FakeTwitchChattersBackend backend;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('twitch_chatters_sheet');
    harness = HiveTestHarness(tempDir);
    await harness.init();
    await Hive.openBox(HiveKeys.Settings.name);
    await Hive.openBox<TwitchAuth>(HiveKeys.TwitchAuth.name);
    backend = FakeTwitchChattersBackend();
    GetIt.instance
      ..registerSingleton<TwitchChatStore>(
        TwitchChatStore(ircSidecarFactory: (_) => FakeSilentIrcSidecar()),
      )
      ..registerSingleton<TwitchUserService>(FakeTwitchUserService())
      ..registerSingleton<TwitchBadgeStore>(
        TwitchBadgeStore(service: FakeTwitchBadgeService()),
      )
      ..registerSingleton<ThirdPartyEmoteStore>(
        ThirdPartyEmoteStore(service: FakeThirdPartyEmoteService()),
      );
  });

  tearDown(() async {
    await GetIt.instance.reset();
    await harness.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: TwitchChattersSheet(backend: backend)),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the count, the rows, a name filter over the loaded ones', (
    tester,
  ) async {
    backend.answers.add(
      fakeChattersPage(
        ['alpha', 'beta', 'alphabet'],
        cursor: 'c1',
        total: 1400,
      ),
    );
    await open(tester);
    expect(find.text('1,400 in chat'), findsOneWidget);
    expect(find.byKey(const Key('twitch-chatters-loaded')), findsOneWidget);
    expect(find.text('beta'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('twitch-chatters-filter')),
      'ALPH',
    );
    await tester.pumpAndSettle();
    expect(find.text('beta'), findsNothing);
    expect(find.text('alpha'), findsOneWidget);
    expect(find.text('alphabet'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('twitch-chatters-filter')),
      'zzz',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('twitch-chatters-no-match')), findsOneWidget);
  });

  testWidgets('Load more adds the next page', (tester) async {
    backend.answers.addAll([
      fakeChattersPage(['a'], cursor: 'c1', total: 2),
      fakeChattersPage(['b'], total: 2),
    ]);
    await open(tester);
    await tester.tap(find.byKey(const Key('twitch-chatters-more')));
    await tester.pumpAndSettle();
    expect(backend.calls, [null, 'c1']);
    expect(find.text('b'), findsOneWidget);
    expect(find.byKey(const Key('twitch-chatters-more')), findsNothing);
  });

  testWidgets('a list that moved under the cursor offers a reload', (
    tester,
  ) async {
    backend.answers.addAll([
      fakeChattersPage(['a'], cursor: 'c1', total: 2),
      const TwitchChattersException(TwitchChattersFailure.listChanged),
      fakeChattersPage(['a', 'c']),
    ]);
    await open(tester);
    await tester.tap(find.byKey(const Key('twitch-chatters-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('twitch-chatters-more-error')), findsOneWidget);
    await tester.tap(find.text('Reload the list'));
    await tester.pumpAndSettle();
    expect(find.text('c'), findsOneWidget);
  });

  testWidgets('an empty channel says so, with the delay', (tester) async {
    backend.answers.add(fakeChattersPage([]));
    await open(tester);
    expect(find.text('Nobody in chat right now'), findsOneWidget);
    expect(find.textContaining('with a delay'), findsOneWidget);
  });

  testWidgets('403: not a moderator, no retry', (tester) async {
    backend.answers.add(
      const TwitchChattersException(TwitchChattersFailure.notModerator),
    );
    await open(tester);
    expect(find.text('Not a moderator here'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
  });

  testWidgets('401 after the refresh: sign in again', (tester) async {
    backend.answers.add(
      const TwitchChattersException(TwitchChattersFailure.signInAgain),
    );
    await open(tester);
    expect(find.text('Sign in again'), findsNWidgets(2));
  });

  testWidgets('429: the wait text and Try again', (tester) async {
    backend.answers.addAll([
      const TwitchChattersException(TwitchChattersFailure.rateLimited),
      fakeChattersPage(['a']),
    ]);
    await open(tester);
    expect(find.text('Too many requests'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('a'), findsOneWidget);
  });

  testWidgets('a row opens the chatter\'s card', (tester) async {
    backend.answers.add(fakeChattersPage(['smittysmithers']));
    await open(tester);
    await tester.tap(
      find.byKey(const ValueKey('twitch-chatter-id-smittysmithers')),
    );
    await tester.pumpAndSettle();
    final card = tester.widget<ChatUserCardSheet>(
      find.byType(ChatUserCardSheet),
    );
    expect(card.userId, 'id-smittysmithers');
  });
}
