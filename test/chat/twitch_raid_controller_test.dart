import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:obs_blade/utils/stream_info/twitch_raid_controller.dart';
import 'package:obs_blade/utils/twitch/twitch_raid_service.dart';

import 'support/fake_twitch_raid.dart';

void main() {
  late FakeTwitchRaidBackend backend;
  late FakeRaidClock clock;
  late TwitchRaidController controller;

  setUp(() {
    backend = FakeTwitchRaidBackend();
    clock = FakeRaidClock();
    controller = TwitchRaidController(backend, now: clock.now)..syncSession();
  });
  tearDown(() => controller.dispose());

  /// Search, pick Friend (live), ready to confirm
  Future<void> confirmFriend() async {
    await controller.search('fri');
    controller.pick(controller.results.first);
    expect(controller.phase, TwitchRaidPhase.confirming);
  }

  Future<void> startFriend() async {
    await confirmFriend();
    await controller.start();
    expect(controller.phase, TwitchRaidPhase.pending);
  }

  group('search', () {
    test('live channels first, the own channel left out', () async {
      await controller.search('fri');
      expect(controller.results.map((r) => r.id), ['7', '8']);
      expect(backend.searches, ['fri']);
    });

    test('fewer than two characters asks nothing', () async {
      await controller.search(' f ');
      expect(backend.searches, isEmpty);
      expect(controller.results, isEmpty);
    });

    test('only the newest query\'s answer shows', () async {
      final gate = backend.searchGate = Completer<void>();
      final first = controller.search('fri');
      backend.searchGate = null;
      await controller.search('friend');
      final latest = controller.results;
      gate.complete();
      await first;
      expect(controller.query, 'friend');
      expect(identical(controller.results, latest), isTrue);
    });

    test('a failure is shown and the results cleared', () async {
      backend.searchAnswer = const TwitchRaidException(
        TwitchRaidFailure.rateLimited,
      );
      await controller.search('fri');
      expect(controller.searchError?.kind, TwitchRaidFailure.rateLimited);
      expect(controller.results, isEmpty);
    });
  });

  group('start', () {
    test('success: pending with a 90 s countdown from the answer', () async {
      await confirmFriend();
      final gate = backend.startGate = Completer<void>();
      final start = controller.start();
      expect(controller.phase, TwitchRaidPhase.starting);
      clock.advance(const Duration(seconds: 2));
      gate.complete();
      await start;
      expect(backend.starts, ['7']);
      expect(controller.phase, TwitchRaidPhase.pending);
      expect(controller.target?.displayName, 'Friend');
      expect(controller.remaining, kTwitchRaidCountdown);
      expect(controller.canCancel, isTrue);

      clock.advance(const Duration(seconds: 30));
      expect(controller.remaining, const Duration(seconds: 60));
      expect(formatRaidCountdown(controller.remaining!), '1:00');
    });

    test('start is ignored outside the confirm', () async {
      await controller.start();
      expect(backend.starts, isEmpty);
    });

    for (final kind in [
      TwitchRaidFailure.blocked,
      TwitchRaidFailure.notAccepted,
      TwitchRaidFailure.tooManyViewers,
      TwitchRaidFailure.refused,
      TwitchRaidFailure.targetNotFound,
      TwitchRaidFailure.rateLimited,
      TwitchRaidFailure.signInAgain,
      TwitchRaidFailure.failed,
    ]) {
      test('${kind.name}: back to the confirm with the reason', () async {
        await confirmFriend();
        backend.startAnswer = TwitchRaidException(kind, detail: 'why');
        await controller.start();
        expect(controller.phase, TwitchRaidPhase.confirming);
        expect(controller.error?.kind, kind);
        expect(controller.target?.id, '7');
        expect(twitchRaidFailureText(controller.error!), isNotEmpty);
      });
    }

    test('409: a raid is already waiting - pending without a known '
        'target, Cancel offered', () async {
      await confirmFriend();
      backend.startAnswer = const TwitchRaidException(
        TwitchRaidFailure.alreadyRaiding,
      );
      await controller.start();
      expect(controller.phase, TwitchRaidPhase.pending);
      expect(controller.target, isNull);
      expect(controller.error, isNull);
      expect(controller.canCancel, isTrue);
    });

    test('a transport failure, then a retry\'s 409, ends on the pending '
        'raid', () async {
      await confirmFriend();
      backend.startAnswer = const TwitchRaidException(TwitchRaidFailure.failed);
      await controller.start();
      expect(controller.error?.kind, TwitchRaidFailure.failed);
      backend.startAnswer = const TwitchRaidException(
        TwitchRaidFailure.alreadyRaiding,
      );
      await controller.start();
      expect(controller.phase, TwitchRaidPhase.pending);
      expect(backend.starts, hasLength(2));
    });
  });

  group('countdown and channel.raid', () {
    test('the event confirms the raid with Twitch\'s name and '
        'viewers', () async {
      await startFriend();
      backend.raidWentOut(viewers: 42);
      expect(controller.phase, TwitchRaidPhase.sent);
      expect(controller.sentEvent?.viewers, 42);
      expect(controller.canCancel, isFalse);
    });

    test('past the countdown without an event it should have gone out; '
        'a late event still confirms', () async {
      await startFriend();
      clock.advance(const Duration(seconds: 91));
      expect(controller.phase, TwitchRaidPhase.pending);
      expect(controller.countdownOver, isTrue);
      expect(controller.canCancel, isFalse);
      backend.raidWentOut();
      expect(controller.phase, TwitchRaidPhase.sent);
    });

    test('another broadcaster\'s raid / no raid pending: ignored', () async {
      backend.raidWentOut();
      expect(controller.phase, TwitchRaidPhase.idle);
      await startFriend();
      backend.raidWentOut(from: 'someone-else');
      expect(controller.phase, TwitchRaidPhase.pending);
    });

    test('Done after the outcome goes back to the search; not while the '
        'countdown runs', () async {
      await startFriend();
      controller.reset();
      expect(controller.phase, TwitchRaidPhase.pending);
      backend.raidWentOut();
      controller.reset();
      expect(controller.phase, TwitchRaidPhase.idle);
      expect(controller.target, isNull);
    });
  });

  group('cancel', () {
    test('204: cancelled', () async {
      await startFriend();
      final gate = backend.cancelGate = Completer<void>();
      final cancel = controller.cancel();
      expect(controller.cancelling, isTrue);
      expect(controller.canCancel, isFalse);
      gate.complete();
      await cancel;
      expect(backend.cancels, 1);
      expect(controller.phase, TwitchRaidPhase.cancelled);
      expect(controller.cancelling, isFalse);
    });

    test('404: no pending raid any more - a normal end, not an '
        'error', () async {
      await startFriend();
      backend.cancelAnswer = const TwitchRaidException(
        TwitchRaidFailure.noPendingRaid,
      );
      await controller.cancel();
      expect(controller.phase, TwitchRaidPhase.gone);
      expect(controller.error, isNull);
    });

    test('429 / failures keep the raid pending with the reason', () async {
      await startFriend();
      backend.cancelAnswer = const TwitchRaidException(
        TwitchRaidFailure.rateLimited,
      );
      await controller.cancel();
      expect(controller.phase, TwitchRaidPhase.pending);
      expect(controller.error?.kind, TwitchRaidFailure.rateLimited);
      expect(controller.canCancel, isTrue);
    });

    test('the raid going out while the cancel is out wins over the cancel\'s '
        '404', () async {
      await startFriend();
      final gate = backend.cancelGate = Completer<void>();
      backend.cancelAnswer = const TwitchRaidException(
        TwitchRaidFailure.noPendingRaid,
      );
      final cancel = controller.cancel();
      backend.raidWentOut();
      gate.complete();
      await cancel;
      expect(controller.phase, TwitchRaidPhase.sent);
      expect(controller.cancelling, isFalse);
    });
  });

  group('session', () {
    test('a sign-out mid-countdown drops the raid and a late answer', () async {
      await confirmFriend();
      final gate = backend.startGate = Completer<void>();
      final start = controller.start();
      backend.signInAs(null);
      controller.syncSession();
      expect(controller.phase, TwitchRaidPhase.idle);
      gate.complete();
      await start;
      expect(controller.phase, TwitchRaidPhase.idle);
    });

    test('another account: the old account\'s pending raid is gone', () async {
      await startFriend();
      backend.signInAs('user-2');
      controller.syncSession();
      expect(controller.phase, TwitchRaidPhase.idle);
      expect(controller.results, isEmpty);
      backend.raidWentOut(from: 'user-1');
      expect(controller.phase, TwitchRaidPhase.idle);
    });

    test('the controller outlives the sheet: state is kept between '
        'listeners', () async {
      await startFriend();
      var calls = 0;
      void listener() => calls++;
      controller
        ..addListener(listener)
        ..removeListener(listener);
      controller.syncSession();
      expect(controller.phase, TwitchRaidPhase.pending);
      expect(calls, 0);
    });
  });

  test('raid files never reach OBS (independent of the stream)', () {
    for (final path in [
      'lib/utils/twitch/twitch_raid_service.dart',
      'lib/utils/stream_info/twitch_raid_backend.dart',
      'lib/utils/stream_info/twitch_raid_controller.dart',
      'lib/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/'
          'stream_info_raid_section.dart',
    ]) {
      final source = File(path).readAsStringSync();
      expect(source, isNot(contains('network_helper')), reason: path);
      expect(source, isNot(contains('stores/shared/network')), reason: path);
      expect(source, isNot(contains('dashboard.dart')), reason: path);
      expect(source, isNot(contains('obs_chapter_port')), reason: path);
    }
  });
}
