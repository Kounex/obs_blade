import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:obs_blade/types/classes/twitch/twitch_prediction.dart';
import 'package:obs_blade/utils/stream_info/twitch_prediction_controller.dart';
import 'package:obs_blade/utils/stream_info/twitch_prediction_draft.dart';
import 'package:obs_blade/utils/stream_info/twitch_vote_controller.dart';
import 'package:obs_blade/utils/twitch/twitch_vote_common.dart';

import 'support/fake_twitch_polls.dart' show FakeVoteClock;
import 'support/fake_twitch_predictions.dart';
import 'support/twitch_vote_fixtures.dart';

const TwitchPredictionDraft _valid = TwitchPredictionDraft(
  title: 'First try?',
  outcomes: ['Yes', 'No'],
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

  Future<void> start() async {
    controller.syncSession();
    await pumpEventQueue();
  }

  test('a normal broadcaster: not eligible, no read; an old token: no '
      'reads at all', () async {
    backend.typeAnswer = TwitchBroadcasterType.normal;
    await start();
    expect(controller.access, TwitchVoteAccess.notEligible);
    expect(backend.latestCalls, 0);
    controller.dispose();

    backend = FakeTwitchPredictionBackend(hasScope: false);
    controller = TwitchPredictionController(backend, now: clock.now);
    await start();
    expect(controller.access, TwitchVoteAccess.missingScope);
    expect(backend.typeCalls, 0);
  });

  test('a LOCKED one from the read (up to 24 h, e.g. after an app '
      'restart) is current - it blocks a new one and waits for a '
      'winner', () async {
    backend.latestAnswer = fakePrediction(
      status: TwitchPredictionStatus.locked,
      points: const [500, 200],
    );
    await start();
    expect(controller.current?.status, TwitchPredictionStatus.locked);
    expect(controller.canStart, isFalse);
    expect(controller.canLock, isFalse);
    expect(controller.canEnd, isTrue);
    expect(controller.remaining, isNull);
  });

  test('a locked one resolved on twitch.tv while backgrounded, then a '
      'newer one ran and ended: the resume read frees the banner', () async {
    backend.latestAnswer = fakePrediction(
      id: 'a',
      status: TwitchPredictionStatus.locked,
    );
    await start();
    expect(controller.current?.id, 'a');
    backend.latestAnswer = fakePrediction(
      id: 'b',
      status: TwitchPredictionStatus.resolved,
      winner: 'o0',
    );
    backend.resyncController.add(null);
    await pumpEventQueue();
    expect(controller.current, isNull);
    expect(controller.canStart, isTrue);
  });

  test('the reference\'s events: begin -> progress -> lock -> end '
      '(resolved)', () async {
    await start();
    String type(String kind) => 'channel.prediction.$kind';
    backend.emit(
      predictionFromEventSubExample(
        kEventSubPredictionBeginExample,
        type('begin'),
      ),
    );
    expect(controller.current?.stage, 0);
    backend.emit(
      predictionFromEventSubExample(
        kEventSubPredictionProgressExample,
        type('progress'),
      ),
    );
    expect(controller.current?.totalPoints, 5700);
    backend.emit(
      predictionFromEventSubExample(
        kEventSubPredictionLockExample,
        type('lock'),
      ),
    );
    expect(controller.current?.status, TwitchPredictionStatus.locked);

    /// The end example has its own ids - the doc's examples don't share
    /// one; give it the running one's id
    backend.emit(
      predictionFromEventSubExample(
        kEventSubPredictionEndExample,
        type('end'),
        overrides: {'id': 'bc637af0-7766-4525-9308-4112f4cbf178'},
      ),
    );
    expect(controller.current, isNull);
    expect(controller.result?.status, TwitchPredictionStatus.resolved);
    expect(controller.result?.winner?.title, 'Yeah!');
  });

  test(
    'overdue: past locks_at + grace without a lock event, one read',
    () async {
      backend.latestAnswer = fakePrediction(
        locksAt: clock.value.add(const Duration(seconds: 30)),
      );
      await start();
      clock.advance(const Duration(seconds: 36));
      controller.checkOverdue();
      await pumpEventQueue();
      controller.checkOverdue();
      await pumpEventQueue();
      expect(backend.latestCalls, 2);
    },
  );

  test('start / lock / resolve / cancel send what Twitch needs', () async {
    await start();
    expect(await controller.start(_valid), isTrue);
    expect(controller.current?.id, 'created-1');
    expect(controller.canLock, isTrue);

    backend.endAnswer = fakePrediction(
      id: 'created-1',
      status: TwitchPredictionStatus.locked,
      points: const [10, 5],
    );
    expect(await controller.lock(), isTrue);
    expect(backend.ends.last, (
      'created-1',
      TwitchPredictionStatus.locked,
      null,
    ));
    expect(controller.canLock, isFalse);

    backend.endAnswer = null;
    expect(await controller.resolve('nope'), isFalse, reason: 'unknown id');
    expect(await controller.resolve('o1'), isTrue);
    expect(backend.ends.last, (
      'created-1',
      TwitchPredictionStatus.resolved,
      'o1',
    ));
    expect(controller.result?.winner?.title, 'No');

    backend.emit(fakePrediction(id: 'pred-2'));
    expect(controller.result, isNull, reason: 'a new one clears it');
    expect(await controller.cancel(), isTrue);
    expect(backend.ends.last.$2, TwitchPredictionStatus.canceled);
    expect(controller.result?.status, TwitchPredictionStatus.canceled);
  });

  test('a lock that came too late ("must be ACTIVE") re-reads the locked '
      'one', () async {
    backend.latestAnswer = fakePrediction();
    await start();
    backend
      ..endAnswer = const TwitchVoteException(TwitchVoteFailure.wrongState)
      ..latestAnswer = fakePrediction(status: TwitchPredictionStatus.locked);
    await controller.lock();
    await pumpEventQueue();
    expect(controller.current?.status, TwitchPredictionStatus.locked);
  });

  test('Channel Points off is an error, not a state', () async {
    await start();
    backend.createAnswer = const TwitchVoteException(
      TwitchVoteFailure.channelPointsOff,
    );
    expect(await controller.start(_valid), isFalse);
    expect(controller.error?.kind, TwitchVoteFailure.channelPointsOff);
    expect(
      twitchVoteFailureText(controller.error!, 'prediction'),
      contains('Affiliates and Partners'),
    );
  });

  test('a resolve after a sign-out is dropped', () async {
    backend.latestAnswer = fakePrediction(
      status: TwitchPredictionStatus.locked,
    );
    await start();
    backend.endGate = Completer<void>();
    final pending = controller.resolve('o0');
    backend.signInAs(null);
    controller.syncSession();
    backend.endGate!.complete();
    expect(await pending, isFalse);
    expect(controller.result, isNull);
    expect(controller.current, isNull);
  });
}
