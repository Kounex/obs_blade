import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obs_blade/shared/design/design.dart';
import 'package:obs_blade/types/classes/twitch/twitch_prediction.dart';
import 'package:obs_blade/utils/stream_info/twitch_poll_controller.dart';
import 'package:obs_blade/utils/stream_info/twitch_prediction_controller.dart';
import 'package:obs_blade/utils/twitch/twitch_vote_common.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/twitch_prediction_sheet.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/twitch_vote_banner.dart';

import 'support/fake_twitch_polls.dart';
import 'support/fake_twitch_predictions.dart';

Widget wrap(Widget child) => MaterialApp(
  theme: ThemeData(
    extensions: const [AppStatusColors.standard, AppTextColors.standard],
  ),
  home: Scaffold(body: child),
);

void main() {
  late FakeTwitchPredictionBackend backend;
  late FakeVoteClock clock;
  late TwitchPredictionController controller;

  setUp(() {
    backend = FakeTwitchPredictionBackend();
    clock = FakeVoteClock();
    controller = TwitchPredictionController(backend, now: clock.now);
  });
  tearDown(() => controller.dispose());

  Future<void> unmount(WidgetTester tester) =>
      tester.pumpWidget(const SizedBox());

  Future<void> pumpSheet(WidgetTester tester) async {
    await tester.pumpWidget(
      wrap(TwitchPredictionSheet(controller: controller)),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String key, String text) async {
    final field = find.descendant(
      of: find.byKey(Key(key)),
      matching: find.byType(TextField),
    );
    await tester.ensureVisible(field);
    await tester.enterText(field, text);
    await tester.pumpAndSettle();
  }

  testWidgets('old token / not Affiliate: no form', (tester) async {
    backend.hasScope = false;
    await pumpSheet(tester);
    expect(
      find.byKey(const Key('twitch-prediction-sign-in-again')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('twitch-prediction-title')), findsNothing);
    await unmount(tester);

    backend.hasScope = true;
    backend.typeAnswer = TwitchBroadcasterType.normal;
    controller.syncSession();
    await pumpSheet(tester);
    expect(find.textContaining('Affiliates and Partners'), findsOneWidget);
    expect(find.byKey(const Key('twitch-prediction-title')), findsNothing);
  });

  testWidgets('form: limits as typed, outcomes up to 10, start sends the '
      'draft with the window', (tester) async {
    await pumpSheet(tester);
    await type(tester, 'twitch-prediction-title', 'a' * 46);
    expect(find.text('Questions are up to 45 characters'), findsOneWidget);
    await type(tester, 'twitch-prediction-title', 'First try?');
    await type(tester, 'twitch-prediction-outcome-field-0', 'Yes');
    await type(tester, 'twitch-prediction-outcome-field-1', 'No');
    for (var i = 0; i < 8; i++) {
      await tap(tester, 'twitch-prediction-add-outcome');
    }
    expect(
      find.byKey(const Key('twitch-prediction-add-outcome')),
      findsNothing,
    );
    await tap(tester, 'twitch-prediction-window-300');
    await tap(tester, 'twitch-prediction-start');
    final sent = backend.creates.single;
    expect(sent.filledOutcomes, ['Yes', 'No']);
    expect(sent.windowSeconds, 300);
    expect(find.text('Running now'), findsOneWidget);
  });

  testWidgets('locked: pick the winner (confirm pays out); cancel '
      'confirms the refund', (tester) async {
    backend.latestAnswer = fakePrediction(
      status: TwitchPredictionStatus.locked,
      points: const [5000, 700],
    );
    await pumpSheet(tester);
    expect(find.byKey(const Key('twitch-prediction-lock')), findsNothing);
    expect(find.textContaining('pick the winner or cancel'), findsOneWidget);

    await tap(tester, 'twitch-prediction-resolve');
    await tap(tester, 'twitch-prediction-pick-o1');
    expect(find.text('"No" won?'), findsOneWidget);
    await tester.tap(find.text('Pay out'));
    await tester.pumpAndSettle();
    expect(backend.ends.single, (
      'pred-1',
      TwitchPredictionStatus.resolved,
      'o1',
    ));
    expect(find.text('Last prediction'), findsOneWidget);

    backend.emit(fakePrediction(id: 'pred-2'));
    await tester.pumpAndSettle();
    await tap(tester, 'twitch-prediction-cancel');
    expect(find.text('Cancel the prediction?'), findsOneWidget);
    await tester.tap(find.text('Cancel prediction'));
    await tester.pumpAndSettle();
    expect(backend.ends.last.$2, TwitchPredictionStatus.canceled);
  });

  testWidgets('banner stack: poll and prediction stacked, pins two steps '
      'down; the prediction line shows the time to lock', (tester) async {
    final pollBackend = FakeTwitchPollBackend()
      ..latestAnswer = fakePoll(
        endsAt: clock.value.add(const Duration(minutes: 1)),
      );
    final polls = TwitchPollController(pollBackend, now: clock.now);
    addTearDown(polls.dispose);
    backend.latestAnswer = fakePrediction(
      points: const [300, 100],
      locksAt: clock.value.add(const Duration(seconds: 75)),
    );
    double? offset;
    await tester.pumpWidget(
      wrap(
        SizedBox(
          height: 600,
          child: TwitchVoteBannerStack(
            enabled: true,
            polls: polls,
            predictions: controller,
            builder: (context, topOffset) {
              offset = topOffset;
              return const ColoredBox(color: Colors.black);
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(offset, 2 * kChatBannerStackStep);
    expect(
      find.byKey(const ValueKey('twitch-prediction-banner')),
      findsOneWidget,
    );
    expect(find.text('1:15'), findsOneWidget);

    backend.emit(
      fakePrediction(
        status: TwitchPredictionStatus.locked,
        points: const [300, 100],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('pick the winner'), findsOneWidget);

    backend.emit(
      fakePrediction(
        status: TwitchPredictionStatus.resolved,
        winner: 'o0',
        points: const [300, 100],
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Yes won · 400 points', findRichText: true),
      findsOneWidget,
    );
    await tester.tap(find.bySemanticsLabel('Hide prediction result'));
    await tester.pumpAndSettle();
    expect(offset, kChatBannerStackStep);
    await unmount(tester);
  });

  group('banner slots', () {
    late FakeTwitchPollBackend pollBackend;
    late TwitchPollController polls;

    setUp(() {
      pollBackend = FakeTwitchPollBackend()
        ..latestAnswer = fakePoll(votes: const [3, 1]);
      polls = TwitchPollController(pollBackend, now: clock.now);
    });
    tearDown(() => polls.dispose());

    Future<void> pumpPane(WidgetTester tester, double height) async {
      await tester.pumpWidget(
        wrap(
          Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              key: const Key('pane'),
              height: height,
              child: TwitchVoteBannerStack(
                enabled: true,
                polls: polls,
                predictions: controller,
                builder: (context, topOffset) =>
                    const ColoredBox(color: Colors.black),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('an expanded poll banner stays expanded when a prediction '
        'appears under it and when its result goes', (tester) async {
      await pumpPane(tester, 600);
      await tester.tap(find.textContaining('Heads or Tails?'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('twitch-poll-end')), findsOneWidget);

      backend.emit(fakePrediction(points: const [300, 100]));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('twitch-prediction-banner')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('twitch-poll-end')), findsOneWidget);

      /// Prediction ends, its result is dismissed - the poll stays open
      backend.emit(
        fakePrediction(
          status: TwitchPredictionStatus.canceled,
          points: const [300, 100],
        ),
      );
      await tester.pumpAndSettle();
      controller.dismissResult();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('twitch-poll-end')), findsOneWidget);
    });

    testWidgets('a short pane (streaming mode): the expanded prediction '
        'under a poll keeps its actions inside the pane', (tester) async {
      backend.latestAnswer = fakePrediction(
        title: 'Four outcomes to make it tall',
        points: const [300, 100, 50, 20],
      );
      await pumpPane(tester, 200);
      await tester.tap(find.textContaining('Four outcomes').first);
      await tester.pumpAndSettle();
      final pane = tester.getRect(find.byKey(const Key('pane')));
      final cancel = find.byKey(const Key('twitch-prediction-cancel'));
      await tester.ensureVisible(cancel);
      await tester.pumpAndSettle();
      expect(tester.getRect(cancel).bottom, lessThanOrEqualTo(pane.bottom));
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      expect(find.text('Cancel the prediction?'), findsOneWidget);
    });
  });
}
