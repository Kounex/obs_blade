import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obs_blade/shared/general/base/sheet.dart';
import 'package:obs_blade/types/classes/twitch/twitch_poll.dart';
import 'package:obs_blade/utils/stream_info/twitch_poll_controller.dart';
import 'package:obs_blade/utils/twitch/twitch_vote_common.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/twitch_poll_sheet.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/pinned_chat_banner.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/twitch_vote_banner.dart';

import '../../test/chat/support/fake_twitch_polls.dart';
import 'support/shots_harness.dart';

/// E2 polls: the sheet (form, limits, refusal, running, last result, not
/// Affiliate, old sign-in) and the chat banner above a pin (running,
/// expanded, result) - each at phone, 320 pt and tablet.
void main() {
  final harness = ShotsHarness();
  late FakeTwitchPollBackend backend;
  late FakeVoteClock clock;
  late TwitchPollController controller;

  setUpAll(ShotsHarness.loadFonts);
  setUp(() async {
    await harness.setUp();
    backend = FakeTwitchPollBackend();
    clock = FakeVoteClock();
    controller = TwitchPollController(backend, now: clock.now);
  });
  tearDown(() async {
    controller.dispose();
    await harness.tearDown();
  });

  TwitchPoll running({List<int> votes = const [41, 17, 9, 3]}) => TwitchPoll(
    id: 'poll-1',
    broadcasterId: 'user-1',
    title: 'Which boss do we fight first after the break?',
    choices: [
      for (var i = 0; i < votes.length; i++)
        TwitchPollChoice(
          id: 'c$i',
          title: [
            'The Hollow Knight',
            'Radiance',
            'Nightmare King Grimm',
            'Absolute Radiance',
          ][i],
          votes: votes[i],
        ),
    ],
    channelPointsVoting: true,
    channelPointsPerVote: 250,
    status: TwitchPollStatus.active,
    endsAt: clock.value.add(const Duration(seconds: 95)),
  );

  Widget sheet() => ShotsHarness.inSheet(
    () => TwitchPollSheet(controller: controller),
    height: BaseSheetHeight.tall,
  );

  Widget chat() => TwitchVoteBannerStack(
    enabled: true,
    polls: controller,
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

  Future<void> show(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)).last);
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
    testWidgets('sheet: form, limits, refused, $suffix', (tester) async {
      await harness.shot(tester, 'poll_form_$suffix', sheet(), size: size);
      await type(tester, 'twitch-poll-title', 'a' * 64);
      await type(tester, 'twitch-poll-choice-field-0', 'The Hollow Knight');
      await type(
        tester,
        'twitch-poll-choice-field-1',
        'Nightmare King Grimm, again',
      );
      await tester.tap(find.byKey(const Key('twitch-poll-add-choice')));
      await tester.pumpAndSettle();
      await show(tester, 'twitch-poll-choice-field-1');
      await snap(tester, 'poll_limits_$suffix');

      await type(tester, 'twitch-poll-title', 'Which boss first?');
      await type(tester, 'twitch-poll-choice-field-1', 'Radiance');
      await tester.tap(find.byKey(const Key('twitch-poll-channel-points')));
      await tester.pumpAndSettle();
      backend.createAnswer = const TwitchVoteException(
        TwitchVoteFailure.channelPointsOff,
      );
      await show(tester, 'twitch-poll-start');
      await tester.tap(find.byKey(const Key('twitch-poll-start')));
      await tester.pumpAndSettle();
      await snap(tester, 'poll_refused_$suffix');
    });

    testWidgets('sheet: running, last result, $suffix', (tester) async {
      backend.latestAnswer = running();
      await harness.shot(tester, 'poll_running_$suffix', sheet(), size: size);
      backend.emit(
        TwitchPoll(
          id: 'poll-1',
          broadcasterId: 'user-1',
          title: running().title,
          choices: running().choices,
          status: TwitchPollStatus.completed,
        ),
      );
      await tester.pumpAndSettle();
      await snap(tester, 'poll_result_sheet_$suffix');
      await unmount(tester);
    });

    testWidgets('sheet: not Affiliate, old sign-in, $suffix', (tester) async {
      backend.typeAnswer = TwitchBroadcasterType.normal;
      await harness.shot(
        tester,
        'poll_not_affiliate_$suffix',
        sheet(),
        size: size,
      );
      await unmount(tester);
      controller.dispose();
      backend = FakeTwitchPollBackend(hasScope: false);
      controller = TwitchPollController(backend, now: clock.now);
      await harness.shot(
        tester,
        'poll_old_sign_in_$suffix',
        sheet(),
        size: size,
      );
    });

    testWidgets('banner: running over a pin, expanded, result, $suffix', (
      tester,
    ) async {
      backend.latestAnswer = running();
      await harness.shot(tester, 'poll_banner_$suffix', chat(), size: size);
      await tester.tap(find.textContaining('Which boss').first);
      await tester.pumpAndSettle();
      await snap(tester, 'poll_banner_expanded_$suffix');
      backend.emit(
        TwitchPoll(
          id: 'poll-1',
          broadcasterId: 'user-1',
          title: running().title,
          choices: running().choices,
          status: TwitchPollStatus.terminated,
        ),
      );
      await tester.pumpAndSettle();
      await snap(tester, 'poll_banner_result_$suffix');
      await unmount(tester);
    });
  }
}
