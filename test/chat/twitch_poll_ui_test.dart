import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obs_blade/shared/design/design.dart';
import 'package:obs_blade/types/classes/twitch/twitch_poll.dart';
import 'package:obs_blade/utils/stream_info/twitch_poll_controller.dart';
import 'package:obs_blade/utils/twitch/twitch_vote_common.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/twitch_poll_sheet.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/twitch_vote_banner.dart';

import 'support/fake_twitch_polls.dart';

Widget wrap(Widget child) => MaterialApp(
  theme: ThemeData(
    extensions: const [AppStatusColors.standard, AppTextColors.standard],
  ),
  home: Scaffold(body: child),
);

void main() {
  late FakeTwitchPollBackend backend;
  late FakeVoteClock clock;
  late TwitchPollController controller;

  setUp(() {
    backend = FakeTwitchPollBackend();
    clock = FakeVoteClock();
    controller = TwitchPollController(backend, now: clock.now);
  });
  tearDown(() => controller.dispose());

  /// Unmounts (stops the banner clocks) so no timer outlives the test
  Future<void> unmount(WidgetTester tester) =>
      tester.pumpWidget(const SizedBox());

  Future<void> pumpSheet(WidgetTester tester) async {
    await tester.pumpWidget(wrap(TwitchPollSheet(controller: controller)));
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

  group('sheet', () {
    testWidgets('token from before the bundle: the sign-in-again row, no '
        'form', (tester) async {
      backend.hasScope = false;
      await pumpSheet(tester);
      expect(
        find.byKey(const Key('twitch-poll-sign-in-again')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('twitch-poll-title')), findsNothing);
      expect(backend.typeCalls, 0);
    });

    testWidgets('not Affiliate / Partner: the explanation, no form', (
      tester,
    ) async {
      backend.typeAnswer = TwitchBroadcasterType.normal;
      await pumpSheet(tester);
      expect(find.textContaining('Affiliates and Partners'), findsOneWidget);
      expect(find.byKey(const Key('twitch-poll-title')), findsNothing);
    });

    testWidgets('form: Start stays off and says why until a question and '
        'two choices; start sends the draft and shows the running '
        'poll', (tester) async {
      await pumpSheet(tester);
      expect(find.text('Add a question.'), findsOneWidget);
      await tap(tester, 'twitch-poll-start');
      expect(backend.creates, isEmpty);

      await type(tester, 'twitch-poll-title', 'Heads or Tails?');
      expect(find.text('Add at least 2 choices.'), findsOneWidget);
      await type(tester, 'twitch-poll-choice-field-0', 'Heads');
      await type(tester, 'twitch-poll-choice-field-1', 'Tails');
      await tap(tester, 'twitch-poll-duration-300');
      await tap(tester, 'twitch-poll-start');

      final sent = backend.creates.single;
      expect(sent.trimmedTitle, 'Heads or Tails?');
      expect(sent.filledChoices, ['Heads', 'Tails']);
      expect(sent.durationSeconds, 300);
      expect(find.text('Running now'), findsOneWidget);
      expect(find.byKey(const Key('twitch-poll-end')), findsOneWidget);
      expect(find.byKey(const Key('twitch-poll-title')), findsNothing);
    });

    testWidgets('limits as typed: a long question says so; choices add up '
        'to 5 and remove down to 2', (tester) async {
      await pumpSheet(tester);
      await type(tester, 'twitch-poll-title', 'a' * 61);
      expect(find.text('Questions are up to 60 characters'), findsOneWidget);
      expect(find.text('61 / 60'), findsOneWidget);

      expect(
        find.byKey(const Key('twitch-poll-choice-remove-0')),
        findsNothing,
      );
      for (var i = 0; i < 3; i++) {
        await tap(tester, 'twitch-poll-add-choice');
      }
      expect(find.byKey(const Key('twitch-poll-add-choice')), findsNothing);
      expect(
        find.byKey(const Key('twitch-poll-choice-field-4')),
        findsOneWidget,
      );
      await tap(tester, 'twitch-poll-choice-remove-4');
      expect(find.byKey(const Key('twitch-poll-add-choice')), findsOneWidget);

      await type(tester, 'twitch-poll-choice-field-0', 'b' * 26);
      expect(find.text('Up to 25 characters'), findsOneWidget);
    });

    testWidgets('extra votes: the points field shows and is checked', (
      tester,
    ) async {
      await pumpSheet(tester);
      expect(find.byKey(const Key('twitch-poll-points')), findsNothing);
      await tap(tester, 'twitch-poll-channel-points');
      await type(tester, 'twitch-poll-points', '0');
      expect(find.text('Enter 1 to 1,000,000 points'), findsOneWidget);
    });

    testWidgets('a refusal is worded under Start', (tester) async {
      backend.createAnswer = const TwitchVoteException(
        TwitchVoteFailure.channelPointsOff,
      );
      await pumpSheet(tester);
      await type(tester, 'twitch-poll-title', 'Q');
      await type(tester, 'twitch-poll-choice-field-0', 'A');
      await type(tester, 'twitch-poll-choice-field-1', 'B');
      await tap(tester, 'twitch-poll-start');
      expect(find.textContaining('Channel Points are off'), findsOneWidget);
    });

    testWidgets('running: the sheet\'s clock ticks', (tester) async {
      backend.latestAnswer = fakePoll(
        votes: const [3, 1],
        endsAt: clock.value.add(const Duration(minutes: 2)),
      );
      await pumpSheet(tester);
      expect(find.textContaining('2:00 left'), findsOneWidget);
      clock.advance(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 1));
      expect(find.textContaining('1:55 left'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('running: End asks first, then shows the result above a '
        'fresh form', (tester) async {
      backend.latestAnswer = fakePoll(
        votes: const [3, 1],
        endsAt: clock.value.add(const Duration(minutes: 2)),
      );
      await pumpSheet(tester);
      expect(find.text('Running now'), findsOneWidget);
      expect(find.textContaining('4 votes · 2:00 left'), findsOneWidget);
      await tap(tester, 'twitch-poll-end');
      expect(find.text('End the poll?'), findsOneWidget);
      await tester.tap(find.text('End'));
      await tester.pumpAndSettle();
      expect(backend.ends.single, ('poll-1', false));
      expect(find.text('Last poll'), findsOneWidget);
      expect(find.textContaining('ended early'), findsOneWidget);
      expect(find.byKey(const Key('twitch-poll-title')), findsOneWidget);
    });
  });

  group('banner stack', () {
    Future<double?> pumpStack(
      WidgetTester tester, {
      bool enabled = true,
    }) async {
      double? offset;
      await tester.pumpWidget(
        wrap(
          SizedBox(
            height: 600,
            child: TwitchVoteBannerStack(
              enabled: enabled,
              polls: controller,
              builder: (context, topOffset) {
                offset = topOffset;
                return const ColoredBox(color: Colors.black);
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return offset;
    }

    testWidgets('nothing running: no banner, the pins start at the top', (
      tester,
    ) async {
      expect(await pumpStack(tester), 0.0);
      expect(find.byKey(const ValueKey('twitch-poll-banner')), findsNothing);
      expect(backend.latestCalls, 1, reason: 'attaching syncs the session');
    });

    testWidgets('a running poll: one line (question, leader, clock), the '
        'pins one step lower; expanded: shares and End', (tester) async {
      backend.latestAnswer = fakePoll(
        votes: const [3, 1],
        endsAt: clock.value.add(const Duration(seconds: 65)),
      );
      expect(await pumpStack(tester), kChatBannerStackStep);
      expect(find.text('75% · 1:05'), findsOneWidget);
      expect(find.byKey(const Key('twitch-poll-end')), findsNothing);

      await tester.tap(find.textContaining('Heads or Tails?'));
      await tester.pumpAndSettle();
      expect(find.text('75% · 3'), findsOneWidget);
      expect(find.byKey(const Key('twitch-poll-end')), findsOneWidget);

      /// The clock ticks
      clock.advance(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('75% · 1:00'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('the result: winner on the line, ✕ hides it for good', (
      tester,
    ) async {
      await pumpStack(tester);
      backend
        ..emit(fakePoll(votes: const [1, 0]))
        ..emit(
          fakePoll(status: TwitchPollStatus.completed, votes: const [1, 3]),
        );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Tails won with 75%', findRichText: true),
        findsOneWidget,
      );
      await tester.tap(find.bySemanticsLabel('Hide poll result'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('twitch-poll-banner')), findsNothing);
      await unmount(tester);
    });

    testWidgets('a banner coming and going never remounts the timeline', (
      tester,
    ) async {
      var mounts = 0;
      await tester.pumpWidget(
        wrap(
          SizedBox(
            height: 600,
            child: TwitchVoteBannerStack(
              enabled: true,
              polls: controller,
              builder: (context, topOffset) =>
                  _Counted(onMount: () => mounts++),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      backend
        ..emit(fakePoll(votes: const [1, 0]))
        ..emit(fakePoll(status: TwitchPollStatus.completed));
      await tester.pumpAndSettle();
      controller.dismissResult();
      await tester.pumpAndSettle();
      expect(mounts, 1);
    });

    testWidgets('another channel on screen: no banner', (tester) async {
      backend.latestAnswer = fakePoll();
      expect(await pumpStack(tester, enabled: false), 0.0);
      expect(find.byKey(const ValueKey('twitch-poll-banner')), findsNothing);
    });
  });
}

class _Counted extends StatefulWidget {
  final VoidCallback onMount;

  const _Counted({required this.onMount});

  @override
  State<_Counted> createState() => _CountedState();
}

class _CountedState extends State<_Counted> {
  @override
  void initState() {
    super.initState();
    this.widget.onMount();
  }

  @override
  Widget build(BuildContext context) => const ColoredBox(color: Colors.black);
}
