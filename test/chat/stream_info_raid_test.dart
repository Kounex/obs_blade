import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obs_blade/models/enums/chat_type.dart';
import 'package:obs_blade/shared/design/design.dart';
import 'package:obs_blade/types/classes/chat/stream_info.dart';
import 'package:obs_blade/utils/stream_info/stream_info_backend.dart';
import 'package:obs_blade/utils/stream_info/twitch_raid_controller.dart';
import 'package:obs_blade/utils/twitch/twitch_raid_service.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/stream_info_raid_section.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/stream_info_sheet.dart';

import 'support/fake_stream_info.dart';
import 'support/fake_twitch_raid.dart';

Widget wrap(Widget child) => MaterialApp(
  theme: ThemeData(
    extensions: const [AppStatusColors.standard, AppTextColors.standard],
  ),
  home: Scaffold(body: child),
);

void main() {
  late FakeStreamInfoBackend twitch;
  late FakeStreamInfoBackend kick;
  late FakeTwitchRaidBackend raids;
  late FakeRaidClock clock;
  late TwitchRaidController raid;

  setUp(() {
    twitch = FakeStreamInfoBackend();
    kick = FakeStreamInfoBackend(
      platform: ChatType.Kick,
      session: '9001',
      titleMaxLength: null,
      readsWithoutScope: false,
    );
    raids = FakeTwitchRaidBackend();
    clock = FakeRaidClock();
    raid = TwitchRaidController(raids, now: clock.now);
  });
  tearDown(() => raid.dispose());

  Future<void> pumpSheet(
    WidgetTester tester, {
    List<ChatType> platforms = const [ChatType.Twitch],
    ChatType? initial,
  }) async {
    await tester.pumpWidget(
      wrap(
        StreamInfoSheet(
          platforms: platforms,
          initial: initial,
          backends: {ChatType.Twitch: twitch, ChatType.Kick: kick},
          obs: FakeObsChapterPort(),
          raid: raid,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder searchField() => find.descendant(
    of: find.byKey(const Key('stream-info-raid-search')),
    matching: find.byType(TextField),
  );

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  Future<void> searchAndPick(WidgetTester tester) async {
    await tester.ensureVisible(searchField());
    await tester.enterText(searchField(), 'fri');
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();
    await tap(tester, 'stream-info-raid-target-7');
  }

  testWidgets('live: search (live first, own channel left out), pick, '
      'confirm says the stream keeps running', (tester) async {
    await pumpSheet(tester);
    expect(find.byKey(const Key('stream-info-raid')), findsOneWidget);
    await tester.ensureVisible(searchField());
    await tester.enterText(searchField(), 'fri');
    await tester.pump(const Duration(milliseconds: 200));
    expect(raids.searches, isEmpty, reason: 'debounced');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(raids.searches, ['fri']);
    expect(
      find.byKey(const Key('stream-info-raid-target-user-1')),
      findsNothing,
    );
    final live = tester.getTopLeft(
      find.byKey(const Key('stream-info-raid-target-7')),
    );
    final offline = tester.getTopLeft(
      find.byKey(const Key('stream-info-raid-target-8')),
    );
    expect(live.dy, lessThan(offline.dy));

    await tap(tester, 'stream-info-raid-target-7');
    expect(find.textContaining('Raid Friend?'), findsOneWidget);
    expect(find.textContaining('keeps running until you end it'), findsWidgets);
    expect(raids.starts, isEmpty, reason: 'nothing sent before Start');

    await tap(tester, 'stream-info-raid-back');
    expect(raid.phase, TwitchRaidPhase.idle);
  });

  testWidgets('start → countdown with Cancel; close and reopen the sheet '
      'mid-countdown keeps it; cancel', (tester) async {
    await pumpSheet(tester);
    await searchAndPick(tester);
    await tap(tester, 'stream-info-raid-start');
    expect(raids.starts, ['7']);
    expect(find.textContaining('Raiding Friend'), findsOneWidget);
    expect(find.textContaining('1:30'), findsOneWidget);

    clock.advance(const Duration(seconds: 25));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('1:05'), findsOneWidget);

    /// Sheet gone, back again: the raid and its Cancel are still there
    await tester.pumpWidget(wrap(const SizedBox()));
    await pumpSheet(tester);
    expect(find.textContaining('Raiding Friend'), findsOneWidget);

    await tap(tester, 'stream-info-raid-cancel');
    expect(raids.cancels, 1);
    expect(find.textContaining('Raid cancelled'), findsOneWidget);
    await tap(tester, 'stream-info-raid-done');
    expect(find.byKey(const Key('stream-info-raid-search')), findsOneWidget);
  });

  testWidgets('a pick left on the confirm doesn\'t survive the sheet; a '
      'pending raid shows its Cancel even when the info fails to '
      'load', (tester) async {
    await pumpSheet(tester);
    await searchAndPick(tester);
    await tester.pumpWidget(wrap(const SizedBox()));
    expect(raid.phase, TwitchRaidPhase.idle);

    await pumpSheet(tester);
    await searchAndPick(tester);
    await tap(tester, 'stream-info-raid-start');
    await tester.pumpWidget(wrap(const SizedBox()));
    twitch.loadAnswer = const StreamToolException(StreamToolFailure.failed);
    await pumpSheet(tester);
    expect(find.byKey(const Key('stream-info-retry')), findsOneWidget);
    expect(find.textContaining('Raiding Friend'), findsOneWidget);
    await tap(tester, 'stream-info-raid-cancel');
    expect(raids.cancels, 1);
  });

  testWidgets('channel.raid confirms it; the countdown running out '
      'without one says it should have gone out', (tester) async {
    await pumpSheet(tester);
    await searchAndPick(tester);
    await tap(tester, 'stream-info-raid-start');
    raids.raidWentOut(viewers: 42);
    await tester.pumpAndSettle();
    expect(find.text('Raid sent: 42 viewers went to Friend.'), findsOneWidget);
    expect(find.byKey(const Key('stream-info-raid-cancel')), findsNothing);

    await tap(tester, 'stream-info-raid-done');
    await searchAndPick(tester);
    await tap(tester, 'stream-info-raid-start');
    clock.advance(const Duration(seconds: 95));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('should have gone out'), findsOneWidget);
    expect(find.byKey(const Key('stream-info-raid-cancel')), findsNothing);
  });

  testWidgets('refusals: the reason under the confirm; 409 offers Cancel; '
      'cancel 404 is a normal end', (tester) async {
    await pumpSheet(tester);
    await searchAndPick(tester);
    raids.startAnswer = const TwitchRaidException(
      TwitchRaidFailure.notAccepted,
    );
    await tap(tester, 'stream-info-raid-start');
    expect(find.textContaining('doesn\'t accept raids'), findsOneWidget);

    raids.startAnswer = const TwitchRaidException(TwitchRaidFailure.failed);
    await tap(tester, 'stream-info-raid-start');
    expect(find.textContaining('may have started anyway'), findsOneWidget);

    raids.startAnswer = const TwitchRaidException(
      TwitchRaidFailure.alreadyRaiding,
    );
    await tap(tester, 'stream-info-raid-start');
    expect(find.textContaining('already waiting on Twitch'), findsOneWidget);

    raids.cancelAnswer = const TwitchRaidException(
      TwitchRaidFailure.noPendingRaid,
    );
    await tap(tester, 'stream-info-raid-cancel');
    expect(find.textContaining('No raid was waiting'), findsOneWidget);
  });

  testWidgets('offline: no search, the reason and Check again (drafts '
      'stay)', (tester) async {
    twitch.loadAnswer = const StreamInfoSnapshot(
      title: 'Speedrun night',
      category: StreamCategory(id: '1', name: 'Celeste'),
      isLive: false,
    );
    await pumpSheet(tester);
    expect(find.byKey(const Key('stream-info-raid-search')), findsNothing);
    expect(find.textContaining('You\'re offline'), findsOneWidget);

    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('stream-info-title')),
        matching: find.byType(TextField),
      ),
      'Draft title',
    );

    /// A focused field scrolls itself back into view on the next frames
    /// (the panel is taller than the test screen since F2's sections)
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    twitch.loadAnswer = const StreamInfoSnapshot(
      title: 'Speedrun night',
      category: StreamCategory(id: '1', name: 'Celeste'),
      isLive: true,
    );
    await tap(tester, 'stream-info-raid-check-live');
    expect(find.byKey(const Key('stream-info-raid-search')), findsOneWidget);
    expect(find.text('Draft title'), findsOneWidget);
  });

  testWidgets('live state unknown: says so and offers Check again', (
    tester,
  ) async {
    twitch.loadAnswer = const StreamInfoSnapshot(title: 'T');
    await pumpSheet(tester);
    expect(find.textContaining('Couldn\'t check whether'), findsOneWidget);
    expect(
      find.byKey(const Key('stream-info-raid-check-live')),
      findsOneWidget,
    );
  });

  testWidgets('a token from before the bundle: the panel\'s sign-in-again '
      'row, no raid part; Kick has none', (tester) async {
    twitch.accessState.value = StreamInfoAccess.missingScope;
    await pumpSheet(tester);
    expect(find.byKey(const Key('stream-info-sign-in-again')), findsOneWidget);
    expect(find.textContaining('set markers and raid'), findsOneWidget);
    expect(find.byKey(const Key('stream-info-raid')), findsNothing);

    await pumpSheet(tester, platforms: const [ChatType.Kick]);
    expect(find.byKey(const Key('stream-info-raid')), findsNothing);
  });

  testWidgets('bundle granted but the raids scope missing: its own '
      'sign-in row', (tester) async {
    raids.canRaid = false;
    await pumpSheet(tester);
    expect(find.byKey(const Key('stream-info-raid-sign-in')), findsOneWidget);
    expect(find.byKey(const Key('stream-info-raid-search')), findsNothing);
  });

  testWidgets('a sign-out with the sheet open drops the pending raid', (
    tester,
  ) async {
    await pumpSheet(tester);
    await searchAndPick(tester);
    await tap(tester, 'stream-info-raid-start');
    expect(raid.phase, TwitchRaidPhase.pending);
    raids.signInAs('user-2');
    await tester.pumpAndSettle();
    expect(raid.phase, TwitchRaidPhase.idle);
  });

  test('the keeps-running note names the stream, not a guess', () {
    expect(kRaidKeepsStreamingNote, contains('keeps running until you end'));
  });
}
