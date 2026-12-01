import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obs_blade/shared/general/base/sheet.dart';
import 'package:obs_blade/types/classes/twitch/twitch_poll.dart';
import 'package:obs_blade/types/classes/twitch/twitch_prediction.dart';
import 'package:obs_blade/utils/stream_info/twitch_poll_controller.dart';
import 'package:obs_blade/utils/stream_info/twitch_prediction_controller.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/twitch_prediction_sheet.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/pinned_chat_banner.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/twitch_vote_banner.dart';

import '../../test/chat/support/fake_twitch_polls.dart';
import '../../test/chat/support/fake_twitch_predictions.dart';
import 'support/shots_harness.dart';

/// E2 predictions: the sheet (form, limits, running, locked + pick the
/// winner, result) and the chat banners (a poll and a prediction stacked
/// above a pin, expanded, locked, result) - phone, 320 pt, tablet.
void main() {
  final harness = ShotsHarness();
  late FakeTwitchPredictionBackend backend;
  late FakeVoteClock clock;
  late TwitchPredictionController controller;

  setUpAll(ShotsHarness.loadFonts);
  setUp(() async {
    await harness.setUp();
    backend = FakeTwitchPredictionBackend();
    clock = FakeVoteClock();
    controller = TwitchPredictionController(backend, now: clock.now);
  });
  tearDown(() async {
    controller.dispose();
    await harness.tearDown();
  });

  TwitchPrediction prediction({
    TwitchPredictionStatus status = TwitchPredictionStatus.active,
    String? winner,
  }) => TwitchPrediction(
    id: 'pred-1',
    broadcasterId: 'user-1',
    title: 'Do we beat Radiance before 10 pm?',
    outcomes: const [
      TwitchPredictionOutcome(
        id: 'o0',
        title: 'Easy, first try',
        users: 48,
        channelPoints: 182400,
      ),
      TwitchPredictionOutcome(
        id: 'o1',
        title: 'Not a chance tonight',
        color: TwitchPredictionColor.pink,
        users: 31,
        channelPoints: 96250,
      ),
    ],
    status: status,
    winningOutcomeId: winner,
    locksAt: clock.value.add(const Duration(seconds: 84)),
  );

  Widget sheet() => ShotsHarness.inSheet(
    () => TwitchPredictionSheet(controller: controller),
    height: BaseSheetHeight.tall,
  );

  Widget chat(TwitchPollController polls) => TwitchVoteBannerStack(
    enabled: true,
    polls: polls,
    predictions: controller,
    builder: (context, topOffset) => PinnedChatBanner(
      messageId: 'pin',
      senderName: 'Mod_Mia',
      text: 'Bracket is on the stream page - !bracket',
      topOffset: topOffset,
      child: ListView(
        padding: const EdgeInsets.all(8),
        children: [
          for (var i = 0; i < 30; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text('viewer_$i: message number $i in the chat'),
            ),
        ],
      ),
    ),
  );

  Future<void> snap(WidgetTester tester, String name) => expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('../../build/widget_shots/$name.png'),
  );

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key(key)).last);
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

  Future<void> unmount(WidgetTester tester) =>
      tester.pumpWidget(const SizedBox());

  for (final (suffix, size) in [
    ('phone', kShotPhone),
    ('narrow', const Size(320, 568)),
    ('tablet', kShotTablet),
  ]) {
    testWidgets('sheet: form, limits, $suffix', (tester) async {
      await harness.shot(
        tester,
        'prediction_form_$suffix',
        sheet(),
        size: size,
      );
      await type(tester, 'twitch-prediction-title', 'a' * 48);
      await type(
        tester,
        'twitch-prediction-outcome-field-0',
        'Easy, first try, obviously',
      );
      await tap(tester, 'twitch-prediction-add-outcome');
      await snap(tester, 'prediction_limits_$suffix');
    });

    testWidgets('sheet: running, locked + pick, result, $suffix', (
      tester,
    ) async {
      backend.latestAnswer = prediction();
      await harness.shot(
        tester,
        'prediction_running_$suffix',
        sheet(),
        size: size,
      );
      backend.emit(prediction(status: TwitchPredictionStatus.locked));
      await tester.pumpAndSettle();
      await tap(tester, 'twitch-prediction-resolve');
      await snap(tester, 'prediction_pick_$suffix');
      backend.emit(
        prediction(status: TwitchPredictionStatus.resolved, winner: 'o1'),
      );
      await tester.pumpAndSettle();
      await snap(tester, 'prediction_result_sheet_$suffix');
      await unmount(tester);
    });

    testWidgets('banners: poll + prediction over a pin, expanded, locked, '
        'result, $suffix', (tester) async {
      final pollBackend = FakeTwitchPollBackend()
        ..latestAnswer = TwitchPoll(
          id: 'poll-1',
          broadcasterId: 'user-1',
          title: 'Which boss do we fight first after the break?',
          choices: const [
            TwitchPollChoice(id: 'a', title: 'Hollow Knight', votes: 41),
            TwitchPollChoice(id: 'b', title: 'Radiance', votes: 29),
          ],
          status: TwitchPollStatus.active,
          endsAt: clock.value.add(const Duration(seconds: 95)),
        );
      final polls = TwitchPollController(pollBackend, now: clock.now);
      addTearDown(polls.dispose);
      backend.latestAnswer = prediction();
      await harness.shot(
        tester,
        'prediction_banners_$suffix',
        chat(polls),
        size: size,
      );
      await tester.tap(find.textContaining('Do we beat').first);
      await tester.pumpAndSettle();
      await snap(tester, 'prediction_banner_expanded_$suffix');
      backend.emit(prediction(status: TwitchPredictionStatus.locked));
      await tester.pumpAndSettle();
      await snap(tester, 'prediction_banner_locked_$suffix');
      backend.emit(
        prediction(status: TwitchPredictionStatus.resolved, winner: 'o0'),
      );
      await tester.pumpAndSettle();
      await snap(tester, 'prediction_banner_result_$suffix');
      await unmount(tester);
    });
  }

  /// Short panes: the streaming-mode chat pane on a phone (~300 pt), a
  /// landscape phone, 320 pt - the expanded prediction under a poll keeps
  /// its actions inside the pane
  for (final (suffix, size, pane) in [
    ('stream_pane', kShotPhone, 300.0),
    ('landscape', const Size(844, 390), 330.0),
    ('narrow_pane', const Size(320, 568), 260.0),
  ]) {
    testWidgets('banner in a short pane, $suffix', (tester) async {
      final pollBackend = FakeTwitchPollBackend()
        ..latestAnswer = TwitchPoll(
          id: 'poll-1',
          broadcasterId: 'user-1',
          title: 'Which boss first?',
          choices: const [
            TwitchPollChoice(id: 'a', title: 'Hollow Knight', votes: 41),
            TwitchPollChoice(id: 'b', title: 'Radiance', votes: 29),
          ],
          status: TwitchPollStatus.active,
        );
      final polls = TwitchPollController(pollBackend, now: clock.now);
      addTearDown(polls.dispose);
      backend.latestAnswer = prediction(status: TwitchPredictionStatus.locked);
      await harness.shot(
        tester,
        'prediction_${suffix}_base',
        Align(
          alignment: Alignment.bottomCenter,
          child: SizedBox(height: pane, child: chat(polls)),
        ),
        size: size,
      );
      await tester.tap(find.textContaining('Do we beat').first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const Key('twitch-prediction-cancel')),
      );
      await tester.pumpAndSettle();
      await snap(tester, 'prediction_$suffix');
      await unmount(tester);
    });
  }
}
