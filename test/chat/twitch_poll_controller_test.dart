import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:obs_blade/types/classes/twitch/twitch_poll.dart';
import 'package:obs_blade/utils/stream_info/twitch_poll_controller.dart';
import 'package:obs_blade/utils/stream_info/twitch_poll_draft.dart';
import 'package:obs_blade/utils/stream_info/twitch_vote_controller.dart';
import 'package:obs_blade/utils/twitch/twitch_vote_common.dart';

import 'support/fake_twitch_polls.dart';
import 'support/twitch_vote_fixtures.dart';

const TwitchPollDraft _valid = TwitchPollDraft(
  title: 'Heads or Tails?',
  choices: ['Heads', 'Tails'],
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

  Future<void> start() async {
    controller.syncSession();
    await pumpEventQueue();
  }

  group('access', () {
    test('signed out / token from before the bundle: no reads', () async {
      backend.signInAs(null);
      await start();
      expect(controller.access, TwitchVoteAccess.signedOut);
      backend
        ..signInAs('user-1')
        ..hasScope = false;
      await start();
      expect(controller.access, TwitchVoteAccess.missingScope);
      expect(backend.typeCalls, 0);
      expect(backend.latestCalls, 0);
    });

    test('a session reads the broadcaster type, then the newest poll; '
        'checking while it\'s out', () async {
      backend.typeGate = Completer<void>();
      controller.syncSession();
      expect(controller.access, TwitchVoteAccess.checking);
      backend.typeGate!.complete();
      await pumpEventQueue();
      expect(controller.access, TwitchVoteAccess.ready);
      expect(backend.latestCalls, 1);
    });

    test('a normal broadcaster: not eligible, no poll read', () async {
      backend.typeAnswer = TwitchBroadcasterType.normal;
      await start();
      expect(controller.access, TwitchVoteAccess.notEligible);
      expect(backend.latestCalls, 0);
      expect(controller.canStart, isFalse);
    });

    test('a failed type check leaves the form (the 403 decides) and says '
        'the read failed', () async {
      backend.typeAnswer = const TwitchVoteException(TwitchVoteFailure.failed);
      await start();
      expect(controller.access, TwitchVoteAccess.ready);
      expect(controller.loadError?.kind, TwitchVoteFailure.failed);
      expect(controller.canStart, isTrue);
    });

    test('a scope upgrade arriving with the EventSub reconnect resets and '
        'reads', () async {
      backend.hasScope = false;
      await start();
      backend.hasScope = true;
      backend.resyncController.add(null);
      await pumpEventQueue();
      expect(controller.access, TwitchVoteAccess.ready);
      expect(backend.latestCalls, 1);
    });
  });

  group('reads', () {
    test('an active poll from the read is current', () async {
      backend.latestAnswer = fakePoll(
        votes: const [2, 1],
        endsAt: clock.value.add(const Duration(minutes: 1)),
      );
      await start();
      expect(controller.current?.id, 'poll-1');
      expect(controller.remaining, const Duration(minutes: 1));
      expect(controller.canStart, isFalse);
    });

    test('an ended poll from the read this session never saw running is '
        'history, not a result', () async {
      backend.latestAnswer = fakePoll(status: TwitchPollStatus.completed);
      await start();
      expect(controller.current, isNull);
      expect(controller.result, isNull);
    });

    test('a resync re-reads: a poll seen running that ended while the '
        'socket was down shows its result', () async {
      backend.latestAnswer = fakePoll(votes: const [1, 0]);
      await start();
      backend.latestAnswer = fakePoll(
        status: TwitchPollStatus.completed,
        votes: const [4, 2],
      );
      backend.resyncController.add(null);
      await pumpEventQueue();
      expect(controller.current, isNull);
      expect(controller.result?.totalVotes, 6);
    });

    test('a read whose newest poll is another one (it ended unseen) drops '
        'the stale current - the form comes back', () async {
      backend.latestAnswer = fakePoll(id: 'a', votes: const [1, 0]);
      await start();
      expect(controller.current?.id, 'a');

      /// Socket down: A ended and B ran and ended on twitch.tv
      backend.latestAnswer = fakePoll(
        id: 'b',
        status: TwitchPollStatus.completed,
      );
      backend.resyncController.add(null);
      await pumpEventQueue();
      expect(controller.current, isNull);
      expect(controller.result, isNull, reason: 'B was never seen running');
      expect(controller.canStart, isTrue);

      /// Not marked ended - a later read can still bring A back
      backend.latestAnswer = fakePoll(id: 'a', votes: const [2, 0]);
      await controller.load();
      expect(controller.current?.id, 'a');

      /// No poll at all in the list: the held one goes too
      backend.latestAnswer = null;
      await controller.load();
      expect(controller.current, isNull);
    });

    test('a newer poll that began while the read was out is kept', () async {
      backend.latestAnswer = fakePoll(id: 'a', votes: const [1, 0]);
      await start();
      backend
        ..latestGate = Completer<void>()
        ..latestAnswer = fakePoll(id: 'b', status: TwitchPollStatus.completed);
      final read = controller.load();
      backend.emit(fakePoll(id: 'c'));
      backend.latestGate!.complete();
      await read;
      expect(controller.current?.id, 'c');
    });

    test('overdue: past the deadline + grace without an end event, one '
        'read per poll', () async {
      backend.latestAnswer = fakePoll(
        endsAt: clock.value.add(const Duration(seconds: 30)),
      );
      await start();
      clock.advance(const Duration(seconds: 32));
      controller.checkOverdue();
      expect(backend.latestCalls, 1, reason: 'within the grace');
      clock.advance(const Duration(seconds: 5));
      controller.checkOverdue();
      await pumpEventQueue();
      controller.checkOverdue();
      await pumpEventQueue();
      expect(backend.latestCalls, 2);
      expect(controller.remaining, Duration.zero);
    });
  });

  group('events', () {
    test('begin / progress / end (the reference\'s payloads) -> current, '
        'counts, result', () async {
      await start();
      backend.emit(
        pollFromEventSubExample(
          kEventSubPollBeginExample,
          'channel.poll.begin',
        ),
      );
      expect(controller.current?.choices, hasLength(3));
      backend.emit(
        pollFromEventSubExample(
          kEventSubPollProgressExample,
          'channel.poll.progress',
        ),
      );
      expect(controller.current?.totalVotes, 35);

      /// A late begin doesn't wipe the counts
      backend.emit(
        pollFromEventSubExample(
          kEventSubPollBeginExample,
          'channel.poll.begin',
        ),
      );
      expect(controller.current?.totalVotes, 35);

      backend.emit(
        pollFromEventSubExample(kEventSubPollEndExample, 'channel.poll.end'),
      );
      expect(controller.current, isNull);
      expect(controller.result?.status, TwitchPollStatus.completed);
      expect(controller.result?.totalVotes, 340);
    });

    test('the second end (archived) keeps the result as it was; a '
        'dismissed result never comes back', () async {
      await start();
      backend
        ..emit(fakePoll(votes: const [1, 0]))
        ..emit(
          fakePoll(status: TwitchPollStatus.completed, votes: const [3, 1]),
        )
        ..emit(
          fakePoll(status: TwitchPollStatus.archived, votes: const [3, 1]),
        );
      expect(controller.result?.status, TwitchPollStatus.completed);
      controller.dismissResult();
      backend.emit(
        fakePoll(status: TwitchPollStatus.archived, votes: const [3, 1]),
      );
      expect(controller.result, isNull);
      backend.emit(fakePoll(votes: const [9, 9]));
      expect(controller.current, isNull, reason: 'never back from ended');
    });

    test('archived while running (Remove) arrives alone and is the '
        'result', () async {
      await start();
      backend
        ..emit(fakePoll(votes: const [1, 0]))
        ..emit(
          fakePoll(status: TwitchPollStatus.archived, votes: const [2, 0]),
        );
      expect(controller.result?.status, TwitchPollStatus.archived);
    });

    test('a new poll beginning clears the last result', () async {
      await start();
      backend
        ..emit(fakePoll(votes: const [1, 0]))
        ..emit(fakePoll(status: TwitchPollStatus.terminated))
        ..emit(fakePoll(id: 'poll-2'));
      expect(controller.result, isNull);
      expect(controller.current?.id, 'poll-2');
    });

    test(
      'another channel\'s poll and a signed-out session are ignored',
      () async {
        await start();
        backend.emit(fakePoll(broadcaster: 'someone-else'));
        expect(controller.current, isNull);
        backend.signInAs(null);
        backend.emit(fakePoll(broadcaster: 'user-1'));
        expect(controller.current, isNull);
        expect(controller.access, TwitchVoteAccess.signedOut);
      },
    );
  });

  group('writes', () {
    test('start: busy while out, the answer is current; a second tap '
        'waits', () async {
      await start();
      backend.createGate = Completer<void>();
      final first = controller.start(_valid);
      expect(controller.busy, isTrue);
      expect(await controller.start(_valid), isFalse);
      backend.createGate!.complete();
      expect(await first, isTrue);
      expect(backend.creates, hasLength(1));
      expect(controller.busy, isFalse);
      expect(controller.current?.id, 'created-1');
    });

    test('an invalid draft never goes out', () async {
      await start();
      expect(
        await controller.start(const TwitchPollDraft(title: 'Q')),
        isFalse,
      );
      expect(backend.creates, isEmpty);
    });

    test('already running (twitch.tv, a bot): loads it instead of an '
        'error loop', () async {
      await start();
      backend
        ..createAnswer = const TwitchVoteException(
          TwitchVoteFailure.alreadyRunning,
        )
        ..latestAnswer = fakePoll(id: 'elsewhere');
      expect(await controller.start(_valid), isFalse);
      await pumpEventQueue();
      expect(controller.current?.id, 'elsewhere');
      expect(backend.latestCalls, 2);
    });

    test('403 not Affiliate: the form gives way to the explanation', () async {
      await start();
      backend.createAnswer = const TwitchVoteException(
        TwitchVoteFailure.notEligible,
      );
      await controller.start(_valid);
      expect(controller.access, TwitchVoteAccess.notEligible);
    });

    test('other refusals stay as the error until the form changes', () async {
      await start();
      for (final kind in [
        TwitchVoteFailure.channelPointsOff,
        TwitchVoteFailure.automod,
        TwitchVoteFailure.tooLong,
        TwitchVoteFailure.refused,
        TwitchVoteFailure.rateLimited,
        TwitchVoteFailure.signInAgain,
        TwitchVoteFailure.failed,
      ]) {
        backend.createAnswer = TwitchVoteException(kind);
        expect(await controller.start(_valid), isFalse);
        expect(controller.error?.kind, kind);
        expect(controller.current, isNull);
        expect(twitchVoteFailureText(controller.error!, 'poll'), isNotEmpty);
      }
      controller.clearError();
      expect(controller.error, isNull);
    });

    test('end: TERMINATED answer -> result; Remove sends archive', () async {
      backend.latestAnswer = fakePoll(votes: const [1, 0]);
      await start();
      expect(await controller.end(), isTrue);
      expect(backend.ends.single, ('poll-1', false));
      expect(controller.current, isNull);
      expect(controller.result?.status, TwitchPollStatus.terminated);

      backend.emit(fakePoll(id: 'poll-2'));
      await controller.end(archive: true);
      expect(backend.ends.last, ('poll-2', true));
      expect(controller.result?.status, TwitchPollStatus.archived);
    });

    test('end after it already ended ("must be ACTIVE"): re-reads', () async {
      backend.latestAnswer = fakePoll(votes: const [1, 0]);
      await start();
      backend
        ..endAnswer = const TwitchVoteException(TwitchVoteFailure.wrongState)
        ..latestAnswer = fakePoll(
          status: TwitchPollStatus.completed,
          votes: const [2, 0],
        );
      await controller.end();
      await pumpEventQueue();
      expect(controller.current, isNull);
      expect(controller.result?.status, TwitchPollStatus.completed);
    });

    test('an answer after a sign-out / another account is dropped', () async {
      await start();
      backend.createGate = Completer<void>();
      final pending = controller.start(_valid);
      backend.signInAs('user-2');
      controller.syncSession();
      backend.createGate!.complete();
      expect(await pending, isFalse);
      expect(controller.current, isNull);
      expect(controller.busy, isFalse);
    });
  });

  test('dispose disposes the backend', () {
    final b = FakeTwitchPollBackend();
    TwitchPollController(b).dispose();
    expect(b.disposed, isTrue);
  });
}
