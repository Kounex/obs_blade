import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obs_blade/models/twitch_auth.dart';
import 'package:obs_blade/stores/views/twitch_badges.dart';
import 'package:obs_blade/stores/views/twitch_chat.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_poll_event.dart';
import 'package:obs_blade/types/classes/twitch/twitch_poll.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/utils/stream_info/twitch_poll_backend.dart';
import 'package:obs_blade/utils/stream_info/twitch_poll_controller.dart';
import 'package:obs_blade/utils/stream_info/twitch_vote_controller.dart';
import 'package:obs_blade/utils/twitch/twitch_eventsub_service.dart';
import 'package:obs_blade/utils/stream_info/twitch_poll_draft.dart';
import 'package:obs_blade/utils/twitch/twitch_auth_service.dart';
import 'package:obs_blade/utils/twitch/twitch_poll_service.dart';
import 'package:obs_blade/utils/twitch/twitch_vote_common.dart';

import '../persistence/support/hive_test_harness.dart';
import 'support/fake_twitch_services.dart';
import 'support/twitch_vote_fixtures.dart';

/// A Helix error body as Twitch sends it.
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
  group('TwitchPollService', () {
    test(
      'latest: GET with broadcaster_id + first=1; the reference\'s '
      'answer parses (ACTIVE, no ended_at, ends = start + duration)',
      () async {
        late http.Request seen;
        final service = TwitchPollService(
          client: MockClient((request) async {
            seen = request;
            return http.Response(kHelixGetPollsExample, 200);
          }),
        );
        final poll = await service.latestPoll(
          accessToken: 't',
          broadcasterId: '141981764',
        );
        expect(seen.method, 'GET');
        expect(seen.url.path, '/helix/polls');
        expect(seen.url.queryParameters, {
          'broadcaster_id': '141981764',
          'first': '1',
        });
        expect(seen.headers['Authorization'], 'Bearer t');
        expect(poll!.id, 'ed961efd-8a3f-4cf5-a9d0-e616c590cd2a');
        expect(poll.status, TwitchPollStatus.active);
        expect(poll.title, 'Heads or Tails?');
        expect(poll.choices.map((c) => c.title), ['Heads', 'Tails']);
        expect(poll.endedAt, isNull);
        expect(poll.endsAt!.difference(poll.startedAt!).inSeconds, 1800);
        expect(poll.stage, 0);
      },
    );

    test('latest: an empty list (no poll in 90 days) is null', () async {
      final service = TwitchPollService(
        client: MockClient(
          (_) async =>
              http.Response(json.encode({'data': [], 'pagination': {}}), 200),
        ),
      );
      expect(
        await service.latestPoll(accessToken: 't', broadcasterId: 'me'),
        isNull,
      );
    });

    test('create: POST body as documented; channel points only when '
        'on', () async {
      final bodies = <Map<String, dynamic>>[];
      final service = TwitchPollService(
        client: MockClient((request) async {
          bodies.add(json.decode(request.body) as Map<String, dynamic>);
          expect(request.method, 'POST');
          expect(
            request.headers['Content-Type'],
            startsWith('application/json'),
          );
          return http.Response(kHelixCreatePollExample, 200);
        }),
      );
      final poll = await service.createPoll(
        accessToken: 't',
        broadcasterId: 'me',
        title: 'Heads or Tails?',
        choices: ['Heads', 'Tails'],
        durationSeconds: 1800,
        channelPointsPerVote: 100,
      );
      await service.createPoll(
        accessToken: 't',
        broadcasterId: 'me',
        title: 'Q',
        choices: ['A', 'B'],
        durationSeconds: 15,
      );
      expect(bodies.first, {
        'broadcaster_id': 'me',
        'title': 'Heads or Tails?',
        'choices': [
          {'title': 'Heads'},
          {'title': 'Tails'},
        ],
        'duration': 1800,
        'channel_points_voting_enabled': true,
        'channel_points_per_vote': 100,
      });
      expect(bodies.last.containsKey('channel_points_voting_enabled'), isFalse);
      expect(poll.channelPointsVoting, isTrue);
      expect(poll.channelPointsPerVote, 100);
      expect(poll.status, TwitchPollStatus.active);
    });

    test('end: PATCH TERMINATED / ARCHIVED; the answer parses with '
        'ended_at', () async {
      final bodies = <Map<String, dynamic>>[];
      final service = TwitchPollService(
        client: MockClient((request) async {
          expect(request.method, 'PATCH');
          bodies.add(json.decode(request.body) as Map<String, dynamic>);
          return http.Response(kHelixEndPollExample, 200);
        }),
      );
      final poll = await service.endPoll(
        accessToken: 't',
        broadcasterId: 'me',
        id: 'p1',
        archive: false,
      );
      await service.endPoll(
        accessToken: 't',
        broadcasterId: 'me',
        id: 'p1',
        archive: true,
      );
      expect(bodies.first, {
        'broadcaster_id': 'me',
        'id': 'p1',
        'status': 'TERMINATED',
      });
      expect(bodies.last['status'], 'ARCHIVED');
      expect(poll.status, TwitchPollStatus.terminated);
      expect(poll.endedAt, isNotNull);
      expect(poll.isOver, isTrue);
    });

    test(
      'a 200 without a poll and every failure carry status + body',
      () async {
        final service = TwitchPollService(
          client: MockClient((request) async {
            if (request.method == 'POST') return http.Response('{}', 200);
            return helixError(
              403,
              'The broadcaster is not a partner or affiliate.',
            );
          }),
        );
        await expectLater(
          service.createPoll(
            accessToken: 't',
            broadcasterId: 'me',
            title: 'Q',
            choices: ['A', 'B'],
            durationSeconds: 60,
          ),
          throwsA(isA<TwitchAuthException>()),
        );
        await expectLater(
          service.latestPoll(accessToken: 't', broadcasterId: 'me'),
          throwsA(
            isA<TwitchAuthException>().having(
              (e) => e.statusCode,
              'status',
              403,
            ),
          ),
        );
      },
    );
  });

  group('classifyTwitchVoteError (the reference\'s answers)', () {
    test('Create Poll 400s', () {
      expect(
        classify(
          400,
          'The broadcaster already has a poll that\'s running; you may not '
          'create another poll until the current poll completes.',
          create: true,
        ),
        TwitchVoteFailure.alreadyRunning,
      );
      expect(
        classify(400, 'The choice\'s title failed AutoMod checks.'),
        TwitchVoteFailure.automod,
      );
      expect(
        classify(400, 'The poll\'s title is too long.'),
        TwitchVoteFailure.tooLong,
      );
      expect(
        classify(400, 'The choice\'s title is too long.'),
        TwitchVoteFailure.tooLong,
      );
      expect(
        classify(
          400,
          'The channel_points_voting_enabled field is true, but the '
          'broadcaster doesn\'t have Channel Points enabled.',
        ),
        TwitchVoteFailure.channelPointsOff,
      );
      expect(
        classify(
          400,
          'The value in duration is outside the allowed range of values.',
        ),
        TwitchVoteFailure.refused,
      );
      expect(
        classify(
          400,
          'The number of choices in the poll may not be less than 2 or '
          'greater that 5.',
        ),
        TwitchVoteFailure.refused,
      );
    });

    test('End Poll 400 "must be ACTIVE" is a state, not a failure', () {
      final e = classifyTwitchVoteError(
        TwitchAuthException(
          'x',
          cause: json.encode({
            'message': 'To terminate the poll, its status must be ACTIVE.',
          }),
          statusCode: 400,
        ),
      );
      expect(e.kind, TwitchVoteFailure.wrongState);
      expect(e.isState, isTrue);
    });

    test('403: not Affiliate on a create, removed on an update', () {
      expect(
        classify(
          403,
          'The broadcaster is not a partner or affiliate.',
          create: true,
        ),
        TwitchVoteFailure.notEligible,
      );
      expect(
        classify(403, 'The poll in the id field was deleted.'),
        TwitchVoteFailure.removed,
      );
    });

    test('401 / 404 / 429 / 5xx / transport / a body that isn\'t JSON', () {
      expect(
        classify(
          401,
          'The user access token is missing the channel:manage:polls scope.',
        ),
        TwitchVoteFailure.signInAgain,
      );
      expect(
        classify(404, 'The poll in the id field was not found.'),
        TwitchVoteFailure.notFound,
      );
      expect(classify(429, 'Too Many Requests'), TwitchVoteFailure.rateLimited);
      expect(classify(503, 'Service Unavailable'), TwitchVoteFailure.failed);
      expect(
        classifyTwitchVoteError(const SocketException('offline')).kind,
        TwitchVoteFailure.failed,
      );
      final html = classifyTwitchVoteError(
        const TwitchAuthException('x', cause: '<html>', statusCode: 400),
      );
      expect(html.kind, TwitchVoteFailure.refused);
      expect(html.detail, isNull);
    });
  });

  group('fetchTwitchBroadcasterType', () {
    test('affiliate / partner / empty (a normal broadcaster)', () async {
      for (final (raw, type) in [
        ('affiliate', TwitchBroadcasterType.affiliate),
        ('partner', TwitchBroadcasterType.partner),
        ('', TwitchBroadcasterType.normal),
      ]) {
        late Uri seen;
        final result = await fetchTwitchBroadcasterType(
          MockClient((request) async {
            seen = request.url;
            return http.Response(
              json.encode({
                'data': [
                  {'id': 'me', 'broadcaster_type': raw},
                ],
              }),
              200,
            );
          }),
          accessToken: 't',
          userId: 'me',
        );
        expect(seen.path, '/helix/users');
        expect(seen.queryParameters, {'id': 'me'});
        expect(result, type);
      }
    });

    test('a refusal throws with the status', () async {
      await expectLater(
        fetchTwitchBroadcasterType(
          MockClient((_) async => helixError(401, 'Invalid OAuth token')),
          accessToken: 't',
          userId: 'me',
        ),
        throwsA(
          isA<TwitchAuthException>().having((e) => e.statusCode, 'status', 401),
        ),
      );
    });
  });

  group('LiveTwitchPollBackend', () {
    late Directory tempDir;
    late HiveTestHarness harness;
    late FakeTwitchAuthService authService;
    late TwitchChatStore store;
    late List<FakeTwitchEventSubService> eventSubs;
    var created = false;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('twitch_poll');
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

    List<String> preBundle() => [
      for (final scope in kTwitchChatScopes)
        if (!kTwitchStreamToolsScopes.contains(scope)) scope,
    ];

    LiveTwitchPollBackend backend(
      Future<http.Response> Function(http.Request) handler,
    ) => LiveTwitchPollBackend(
      store,
      polls: TwitchPollService(client: MockClient(handler)),
    );

    const draft = TwitchPollDraft(
      title: ' Heads or Tails? ',
      choices: ['Heads', ' ', 'Tails '],
      durationSeconds: 60,
      channelPoints: true,
      pointsPerVote: '250',
    );

    test('scope: the bundle = polls; a token from before it chats on '
        'without', () async {
      await login(scopes: preBundle());
      final old = backend((_) async => http.Response('', 500));
      expect(old.sessionKey, 'user-1');
      expect(old.hasScope, isFalse);
      expect(store.isLoggedIn, isTrue);
      expect(eventSubs.last.onPollEvent, isNull);
      await store.dispose();

      await login();
      expect(backend((_) async => http.Response('', 500)).hasScope, isTrue);
      expect(eventSubs.last.onPollEvent, isNotNull);
    });

    test('create sends the own id and the trimmed, filled draft', () async {
      await login();
      late Map<String, dynamic> body;
      await backend((request) async {
        body = json.decode(request.body) as Map<String, dynamic>;
        return http.Response(kHelixCreatePollExample, 200);
      }).create(draft);
      expect(body['broadcaster_id'], 'user-1');
      expect(body['title'], 'Heads or Tails?');
      expect(body['choices'], [
        {'title': 'Heads'},
        {'title': 'Tails'},
      ]);
      expect(body['duration'], 60);
      expect(body['channel_points_per_vote'], 250);
    });

    test('a 401 refreshes once and retries with the new token', () async {
      await login();
      authService.refreshedAccessToken = 'access-2';
      final tokens = <String?>[];
      await backend((request) async {
        tokens.add(request.headers['Authorization']);
        return tokens.length == 1
            ? helixError(401, 'Invalid OAuth token')
            : http.Response(kHelixCreatePollExample, 200);
      }).create(draft);
      expect(authService.refreshCalls, 1);
      expect(tokens.last, 'Bearer access-2');
    });

    test('a second 401 asks for a new sign-in; the session stays', () async {
      await login();
      await expectLater(
        backend(
          (_) async => helixError(
            401,
            'The user access token is missing the channel:manage:polls scope.',
          ),
        ).create(draft),
        throwsA(voteFailure(TwitchVoteFailure.signInAgain)),
      );
      expect(store.isLoggedIn, isTrue);
    });

    test('the create 403 is "not Affiliate"; a 5xx is not retried (it may '
        'have gone through)', () async {
      await login();
      await expectLater(
        backend(
          (_) async =>
              helixError(403, 'The broadcaster is not a partner or affiliate.'),
        ).create(draft),
        throwsA(voteFailure(TwitchVoteFailure.notEligible)),
      );
      var calls = 0;
      await expectLater(
        backend((_) async {
          calls++;
          return helixError(503, 'Service Unavailable');
        }).create(draft),
        throwsA(voteFailure(TwitchVoteFailure.failed)),
      );
      expect(calls, 1);
    });

    test('end / latest / broadcaster type use the own id', () async {
      await login();
      final seen = <http.Request>[];
      final b = backend((request) async {
        seen.add(request);
        if (request.url.path == '/helix/users') {
          return http.Response(
            json.encode({
              'data': [
                {'id': 'user-1', 'broadcaster_type': 'affiliate'},
              ],
            }),
            200,
          );
        }
        return http.Response(
          request.method == 'PATCH'
              ? kHelixEndPollExample
              : kHelixGetPollsExample,
          200,
        );
      });
      expect(await b.broadcasterType(), TwitchBroadcasterType.affiliate);
      expect((await b.latest())!.status, TwitchPollStatus.active);
      expect(
        (await b.end('p1', archive: true)).status,
        TwitchPollStatus.terminated,
      );
      expect(seen[0].url.queryParameters['id'], 'user-1');
      expect(seen[1].url.queryParameters['broadcaster_id'], 'user-1');
      expect(json.decode(seen[2].body), {
        'broadcaster_id': 'user-1',
        'id': 'p1',
        'status': 'ARCHIVED',
      });
    });

    test('live wiring: a sign-in again with the bundle subscribes polls and '
        'the reconnect resets an open controller to ready', () async {
      late void Function(TwitchEventSubState) onState;
      authService.tokenScopes = [
        for (final scope in kTwitchChatScopes)
          if (!kTwitchStreamToolsScopes.contains(scope)) scope,
      ];
      created = true;
      store = TwitchChatStore(
        authService: authService,
        eventSubFactory: (_, _, _, _, _, _, _, _, state, _) {
          onState = state;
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
      onState(TwitchEventSubState.connected);
      final paths = <String>[];
      final controller = TwitchPollController(
        backend((request) async {
          paths.add(request.url.path);
          return request.url.path == '/helix/users'
              ? http.Response(
                  json.encode({
                    'data': [
                      {'id': 'user-1', 'broadcaster_type': 'affiliate'},
                    ],
                  }),
                  200,
                )
              : http.Response(json.encode({'data': []}), 200);
        }),
      );
      addTearDown(controller.dispose);
      controller.syncSession();
      expect(controller.access, TwitchVoteAccess.missingScope);
      expect(eventSubs.last.onPollEvent, isNull);

      authService.tokenScopes = kTwitchChatScopes;
      await store.startLogin();
      expect(eventSubs.last.onPollEvent, isNotNull);
      onState(TwitchEventSubState.connected);
      await pumpEventQueue();
      expect(controller.access, TwitchVoteAccess.ready);
      expect(paths, ['/helix/users', '/helix/polls']);
    });

    test('the store forwards only its own channel\'s polls', () async {
      await login();
      final eventSub = eventSubs.last;
      final seen = <TwitchPoll>[];
      final sub = store.pollEvents.listen(seen.add);
      final event =
          (json.decode(kEventSubPollProgressExample) as Map)['event'] as Map;
      eventSub.onPollEvent!(
        ChannelPollEvent.tryParse('channel.poll.progress', {
          ...event,
          'broadcaster_user_id': 'someone-else',
        })!,
      );
      eventSub.onPollEvent!(
        ChannelPollEvent.tryParse('channel.poll.progress', {
          ...event,
          'broadcaster_user_id': 'user-1',
        })!,
      );
      await pumpEventQueue();
      expect(seen.single.broadcasterId, 'user-1');
      await sub.cancel();
    });
  });
}
