import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obs_blade/models/twitch_auth.dart';
import 'package:obs_blade/stores/views/twitch_badges.dart';
import 'package:obs_blade/stores/views/twitch_chat.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_prediction_event.dart';
import 'package:obs_blade/types/classes/twitch/twitch_prediction.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/utils/stream_info/twitch_prediction_backend.dart';
import 'package:obs_blade/utils/stream_info/twitch_prediction_draft.dart';
import 'package:obs_blade/utils/twitch/twitch_auth_service.dart';
import 'package:obs_blade/utils/twitch/twitch_prediction_service.dart';
import 'package:obs_blade/utils/twitch/twitch_vote_common.dart';

import '../persistence/support/hive_test_harness.dart';
import 'support/fake_twitch_services.dart';
import 'support/twitch_vote_fixtures.dart';

http.Response helixError(int status, String message) => http.Response(
  json.encode({'error': 'x', 'status': status, 'message': message}),
  status,
);

Matcher voteFailure(TwitchVoteFailure kind) =>
    isA<TwitchVoteException>().having((e) => e.kind, 'kind', kind);

TwitchVoteFailure classify(int status, String message, {bool create = false}) =>
    classifyTwitchVoteError(
      TwitchAuthException(
        'x',
        cause: json.encode({'message': message}),
        statusCode: status,
      ),
      create: create,
    ).kind;

void main() {
  group('TwitchPredictionService', () {
    test(
      'latest: GET with broadcaster_id + first=1; the reference\'s '
      'answer parses (colors, locks = created + window, no winner)',
      () async {
        late http.Request seen;
        final service = TwitchPredictionService(
          client: MockClient((request) async {
            seen = request;
            return http.Response(kHelixGetPredictionsExample, 200);
          }),
        );
        final p = await service.latestPrediction(
          accessToken: 't',
          broadcasterId: '55696719',
        );
        expect(seen.url.path, '/helix/predictions');
        expect(seen.url.queryParameters, {
          'broadcaster_id': '55696719',
          'first': '1',
        });
        expect(p!.status, TwitchPredictionStatus.active);
        expect(p.outcomes.map((o) => o.color), [
          TwitchPredictionColor.blue,
          TwitchPredictionColor.pink,
        ]);
        expect(p.winningOutcomeId, isNull);
        expect(p.locksAt!.difference(p.startedAt!).inSeconds, 600);
        expect(p.stage, 0);
      },
    );

    test('create: POST body as documented', () async {
      late Map<String, dynamic> body;
      final service = TwitchPredictionService(
        client: MockClient((request) async {
          expect(request.method, 'POST');
          body = json.decode(request.body) as Map<String, dynamic>;
          return http.Response(kHelixCreatePredictionExample, 200);
        }),
      );
      final p = await service.createPrediction(
        accessToken: 't',
        broadcasterId: 'me',
        title: 'Any leeks in the stream?',
        outcomes: ['Yes, give it time.', 'Definitely not.'],
        windowSeconds: 120,
      );
      expect(body, {
        'broadcaster_id': 'me',
        'title': 'Any leeks in the stream?',
        'outcomes': [
          {'title': 'Yes, give it time.'},
          {'title': 'Definitely not.'},
        ],
        'prediction_window': 120,
      });
      expect(p.outcomes.first.title, 'Yes, give it time.');
    });

    test('end: PATCH LOCKED / CANCELED without a winner, RESOLVED with '
        'one; the reference\'s answer parses the winner', () async {
      final bodies = <Map<String, dynamic>>[];
      final service = TwitchPredictionService(
        client: MockClient((request) async {
          expect(request.method, 'PATCH');
          bodies.add(json.decode(request.body) as Map<String, dynamic>);
          return http.Response(kHelixEndPredictionExample, 200);
        }),
      );
      for (final status in [
        TwitchPredictionStatus.locked,
        TwitchPredictionStatus.canceled,
      ]) {
        await service.endPrediction(
          accessToken: 't',
          broadcasterId: 'me',
          id: 'p1',
          status: status,
        );
      }
      final p = await service.endPrediction(
        accessToken: 't',
        broadcasterId: 'me',
        id: 'p1',
        status: TwitchPredictionStatus.resolved,
        winningOutcomeId: 'o1',
      );
      expect(bodies[0], {
        'broadcaster_id': 'me',
        'id': 'p1',
        'status': 'LOCKED',
      });
      expect(bodies[1]['status'], 'CANCELED');
      expect(bodies[1].containsKey('winning_outcome_id'), isFalse);
      expect(bodies[2], {
        'broadcaster_id': 'me',
        'id': 'p1',
        'status': 'RESOLVED',
        'winning_outcome_id': 'o1',
      });
      expect(p.status, TwitchPredictionStatus.resolved);
      expect(p.winner?.title, 'yes');
      expect(p.isOver, isTrue);
    });
  });

  group('classifyTwitchVoteError (Create / End Prediction answers)', () {
    test('create 400s', () {
      expect(
        classify(
          400,
          'The broadcaster already has a prediction that\'s running; you '
          'may not create another prediction until the current prediction '
          'is resolved or canceled.',
          create: true,
        ),
        TwitchVoteFailure.alreadyRunning,
      );
      expect(
        classify(400, 'The broadcaster must have Channel Points enabled.'),
        TwitchVoteFailure.channelPointsOff,
      );
      expect(
        classify(400, 'The outcome\'s title failed AutoMod checks.'),
        TwitchVoteFailure.automod,
      );
      expect(
        classify(400, 'The prediction\'s title is too long.'),
        TwitchVoteFailure.tooLong,
      );
      expect(
        classify(
          400,
          'The value in prediction_window is outside the allowed range of '
          'values.',
        ),
        TwitchVoteFailure.refused,
      );
      expect(classify(429, ''), TwitchVoteFailure.rateLimited);
    });

    test('end 400s: wrong state re-reads; a missing winner is refused', () {
      expect(
        classify(
          400,
          'To update the prediction\'s status to RESOLVED or CANCELED, its '
          'current status must be ACTIVE or LOCKED.',
        ),
        TwitchVoteFailure.wrongState,
      );
      expect(
        classify(
          400,
          'To update the prediction\'s status to LOCKED, its current status '
          'must be ACTIVE.',
        ),
        TwitchVoteFailure.wrongState,
      );
      expect(
        classify(
          400,
          'The winning_outcome_id field is required if status is RESOLVED.',
        ),
        TwitchVoteFailure.refused,
      );
      expect(
        classify(403, 'The prediction in the id field belongs to another.'),
        TwitchVoteFailure.removed,
      );
      expect(
        classify(
          404,
          'The outcome in the winning_outcome_id field was not '
          'found.',
        ),
        TwitchVoteFailure.notFound,
      );
    });
  });

  group('LiveTwitchPredictionBackend', () {
    late Directory tempDir;
    late HiveTestHarness harness;
    late FakeTwitchAuthService authService;
    late TwitchChatStore store;
    late List<FakeTwitchEventSubService> eventSubs;
    var created = false;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('twitch_prediction');
      harness = HiveTestHarness(tempDir);
      await harness.init();
      await Hive.openBox(HiveKeys.Settings.name);
      await Hive.openBox<TwitchAuth>(HiveKeys.TwitchAuth.name);
      authService = FakeTwitchAuthService();
      eventSubs = [];
      created = false;
    });

    tearDown(() async {
      if (created) await store.dispose();
      await harness.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    Future<void> login({List<String>? scopes}) async {
      authService.tokenScopes = scopes ?? kTwitchChatScopes;
      created = true;
      store = TwitchChatStore(
        authService: authService,
        eventSubFactory: (_, _, _, _, _, _, _, _, _, _) {
          final eventSub = FakeTwitchEventSubService();
          eventSubs.add(eventSub);
          return eventSub;
        },
        badgeStoreResolver: () =>
            TwitchBadgeStore(service: FakeTwitchBadgeService()),
        ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
        isProResolver: () => true,
        messageService: FakeTwitchMessageService(),
        channelService: FakeTwitchChannelService(),
        moderationService: FakeTwitchModerationService(),
      );
      await store.startLogin();
    }

    LiveTwitchPredictionBackend backend(
      Future<http.Response> Function(http.Request) handler,
    ) => LiveTwitchPredictionBackend(
      store,
      predictions: TwitchPredictionService(client: MockClient(handler)),
    );

    const draft = TwitchPredictionDraft(
      title: ' First try? ',
      outcomes: ['Yes ', '', 'No'],
      windowSeconds: 300,
    );

    test('scope gate: a token from before the bundle has no predictions '
        'and no subscription', () async {
      await login(
        scopes: [
          for (final scope in kTwitchChatScopes)
            if (!kTwitchStreamToolsScopes.contains(scope)) scope,
        ],
      );
      expect(backend((_) async => http.Response('', 500)).hasScope, isFalse);
      expect(eventSubs.last.onPredictionEvent, isNull);
      await store.dispose();
      await login();
      expect(backend((_) async => http.Response('', 500)).hasScope, isTrue);
      expect(eventSubs.last.onPredictionEvent, isNotNull);
    });

    test('create: own id, trimmed draft; a 401 refreshes once', () async {
      await login();
      authService.refreshedAccessToken = 'access-2';
      final bodies = <Map<String, dynamic>>[];
      var calls = 0;
      await backend((request) async {
        calls++;
        if (calls == 1) return helixError(401, 'Invalid OAuth token');
        bodies.add(json.decode(request.body) as Map<String, dynamic>);
        return http.Response(kHelixCreatePredictionExample, 200);
      }).create(draft);
      expect(authService.refreshCalls, 1);
      expect(bodies.single['broadcaster_id'], 'user-1');
      expect(bodies.single['title'], 'First try?');
      expect(bodies.single['outcomes'], [
        {'title': 'Yes'},
        {'title': 'No'},
      ]);
      expect(bodies.single['prediction_window'], 300);
    });

    test('Channel Points off (a channel that isn\'t Affiliate) is worded, '
        'not retried', () async {
      await login();
      var calls = 0;
      await expectLater(
        backend((_) async {
          calls++;
          return helixError(
            400,
            'The broadcaster must have Channel Points enabled.',
          );
        }).create(draft),
        throwsA(voteFailure(TwitchVoteFailure.channelPointsOff)),
      );
      expect(calls, 1);
    });

    test('the store forwards only its own channel\'s predictions', () async {
      await login();
      final seen = <TwitchPrediction>[];
      final sub = store.predictionEvents.listen(seen.add);
      final event =
          (json.decode(kEventSubPredictionLockExample) as Map)['event'] as Map;
      for (final broadcaster in ['someone-else', 'user-1']) {
        eventSubs.last.onPredictionEvent!(
          ChannelPredictionEvent.tryParse('channel.prediction.lock', {
            ...event,
            'broadcaster_user_id': broadcaster,
          })!,
        );
      }
      await pumpEventQueue();
      expect(seen.single.status, TwitchPredictionStatus.locked);
      await sub.cancel();
    });
  });
}
