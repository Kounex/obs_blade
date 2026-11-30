import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obs_blade/models/twitch_auth.dart';
import 'package:obs_blade/stores/views/twitch_badges.dart';
import 'package:obs_blade/stores/views/twitch_chat.dart';
import 'package:obs_blade/types/classes/twitch/twitch_token.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_raid_event.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/utils/stream_info/twitch_raid_backend.dart';
import 'package:obs_blade/utils/twitch/twitch_auth_service.dart';
import 'package:obs_blade/utils/twitch/twitch_channel_service.dart';
import 'package:obs_blade/utils/twitch/twitch_raid_service.dart';

import '../persistence/support/hive_test_harness.dart';
import 'support/fake_twitch_services.dart';

/// A Helix error body as Twitch sends it.
http.Response helixError(int status, String message) => http.Response(
  json.encode({'error': 'x', 'status': status, 'message': message}),
  status,
);

/// The reference's 200 (Start a raid, fetched 2026-11-30).
http.Response raidAccepted() => http.Response(
  json.encode({
    'data': [
      {'created_at': '2022-02-18T07:20:50.52Z', 'is_mature': false},
    ],
  }),
  200,
);

Matcher raidFailure(TwitchRaidFailure kind) =>
    isA<TwitchRaidException>().having((e) => e.kind, 'kind', kind);

void main() {
  group('TwitchRaidService', () {
    test('start: POST with both ids as query parameters; created_at '
        'parsed', () async {
      late http.Request seen;
      final service = TwitchRaidService(
        client: MockClient((request) async {
          seen = request;
          return raidAccepted();
        }),
      );
      final created = await service.startRaid(
        accessToken: 't',
        fromBroadcasterId: 'me',
        toBroadcasterId: 'them',
      );
      expect(seen.method, 'POST');
      expect(seen.url.path, '/helix/raids');
      expect(seen.url.queryParameters, {
        'from_broadcaster_id': 'me',
        'to_broadcaster_id': 'them',
      });
      expect(seen.headers['Authorization'], 'Bearer t');
      expect(created, DateTime.utc(2022, 2, 18, 7, 20, 50, 520));
    });

    test('start: a 200 without data is still accepted', () async {
      final service = TwitchRaidService(
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      expect(
        await service.startRaid(
          accessToken: 't',
          fromBroadcasterId: 'me',
          toBroadcasterId: 'them',
        ),
        isNull,
      );
    });

    test('cancel: DELETE with broadcaster_id; 204', () async {
      late http.Request seen;
      final service = TwitchRaidService(
        client: MockClient((request) async {
          seen = request;
          return http.Response('', 204);
        }),
      );
      await service.cancelRaid(accessToken: 't', broadcasterId: 'me');
      expect(seen.method, 'DELETE');
      expect(seen.url.queryParameters, {'broadcaster_id': 'me'});
    });

    test('failures carry the status and body', () async {
      final service = TwitchRaidService(
        client: MockClient((_) async => helixError(409, 'already raiding')),
      );
      await expectLater(
        service.startRaid(
          accessToken: 't',
          fromBroadcasterId: 'me',
          toBroadcasterId: 'them',
        ),
        throwsA(
          isA<TwitchAuthException>().having((e) => e.statusCode, 'status', 409),
        ),
      );
    });
  });

  group('classifyTwitchRaidError', () {
    TwitchRaidException classify(
      int status,
      String message, {
      bool cancel = false,
    }) => classifyTwitchRaidError(
      TwitchAuthException(
        'x',
        cause: json.encode({'status': status, 'message': message}),
        statusCode: status,
      ),
      cancel: cancel,
    );

    test('400: each documented reason (prose wording, matched loosely)', () {
      expect(
        classify(
          400,
          'The raiding broadcaster is blocked from the targeted channel.',
        ).kind,
        TwitchRaidFailure.blocked,
      );
      expect(
        classify(
          400,
          'The targeted channel doesn\'t accept raids from this broadcaster.',
        ).kind,
        TwitchRaidFailure.notAccepted,
      );
      expect(
        classify(400, 'There are too many viewers in the raiding party.').kind,
        TwitchRaidFailure.tooManyViewers,
      );
      expect(
        classify(
          400,
          'The IDs in from_broadcaster_id and to_broadcaster_id cannot be '
          'the same ID.',
        ).kind,
        TwitchRaidFailure.self,
      );
      final invalid = classify(
        400,
        'The ID in the to_broadcaster_id query parameter is not valid.',
      );
      expect(invalid.kind, TwitchRaidFailure.refused);
      expect(invalid.detail, contains('not valid'));
    });

    test('400 without a body is a plain refusal', () {
      final e = classifyTwitchRaidError(
        const TwitchAuthException('x', cause: '', statusCode: 400),
      );
      expect(e.kind, TwitchRaidFailure.refused);
      expect(e.detail, isNull);
    });

    test('404: unknown target on start, no pending raid on cancel', () {
      expect(
        classify(404, 'The targeted channel was not found.').kind,
        TwitchRaidFailure.targetNotFound,
      );
      expect(
        classify(
          404,
          'The broadcaster doesn\'t have a pending raid to cancel.',
          cancel: true,
        ).kind,
        TwitchRaidFailure.noPendingRaid,
      );
    });

    test('401 / 409 / 429 / 5xx / transport', () {
      expect(
        classify(401, 'Missing scope: channel:manage:raids').kind,
        TwitchRaidFailure.signInAgain,
      );
      expect(
        classify(
          409,
          'The broadcaster is already in the process of raiding another '
          'channel.',
        ).kind,
        TwitchRaidFailure.alreadyRaiding,
      );
      expect(
        classify(
          429,
          'The broadcaster exceeded the number of raid requests',
        ).kind,
        TwitchRaidFailure.rateLimited,
      );
      expect(classify(503, '').kind, TwitchRaidFailure.failed);
      expect(
        classifyTwitchRaidError(const SocketException('offline')).kind,
        TwitchRaidFailure.failed,
      );
    });
  });

  group('LiveTwitchRaidBackend', () {
    late Directory tempDir;
    late HiveTestHarness harness;
    late FakeTwitchAuthService authService;
    late TwitchChatStore store;
    late List<FakeTwitchEventSubService> eventSubs;
    var created = false;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('twitch_raid');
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

    LiveTwitchRaidBackend backend(
      Future<http.Response> Function(http.Request) handler,
    ) => LiveTwitchRaidBackend(
      store,
      raids: TwitchRaidService(client: MockClient(handler)),
      channels: TwitchChannelService(client: MockClient(handler)),
    );

    test('session and scope: the bundle = can raid; a token from before '
        'it chats on and can\'t', () async {
      await login(scopes: preBundle());
      final old = backend((_) async => http.Response('', 500));
      expect(old.sessionKey, 'user-1');
      expect(old.canRaid, isFalse);
      expect(store.isLoggedIn, isTrue);
      await store.dispose();

      await login();
      expect(backend((_) async => http.Response('', 500)).canRaid, isTrue);
    });

    test('a device-flow re-sign-in keeps the session key (a pending raid '
        'survives it); a sign-out clears it', () async {
      await login();
      final b = backend((_) async => http.Response('', 500));
      authService.pollGate = Completer<TwitchToken>();
      final relogin = store.startLogin();
      await pumpEventQueue();
      expect(store.isLoggedIn, isFalse);
      expect(b.sessionKey, 'user-1');
      store.cancelLogin();
      authService.pollGate!.completeError(
        const TwitchAuthException('cancelled'),
      );
      await relogin;
      await store.logout();
      expect(b.sessionKey, isNull);
    });

    test('start sends the own id as from_broadcaster_id', () async {
      await login();
      late Uri seen;
      await backend((request) async {
        seen = request.url;
        return raidAccepted();
      }).startRaid('them');
      expect(seen.queryParameters['from_broadcaster_id'], 'user-1');
      expect(seen.queryParameters['to_broadcaster_id'], 'them');
    });

    test(
      '401 refreshes once and retries the start with the new token',
      () async {
        await login();
        authService.refreshedAccessToken = 'access-2';
        final tokens = <String?>[];
        await backend((request) async {
          tokens.add(request.headers['Authorization']);
          return tokens.length == 1
              ? helixError(401, 'Invalid OAuth token')
              : raidAccepted();
        }).startRaid('them');
        expect(authService.refreshCalls, 1);
        expect(tokens, hasLength(2));
        expect(tokens.last, 'Bearer access-2');
      },
    );

    test('a second 401 asks for a new sign-in; the session stays', () async {
      await login();
      await expectLater(
        backend(
          (_) async => helixError(
            401,
            'The user access token must include the channel:manage:raids '
            'scope.',
          ),
        ).startRaid('them'),
        throwsA(raidFailure(TwitchRaidFailure.signInAgain)),
      );
      expect(store.isLoggedIn, isTrue);
    });

    test('other failures are not retried (a timed-out start may have '
        'gone through)', () async {
      await login();
      var calls = 0;
      await expectLater(
        backend((_) async {
          calls++;
          return helixError(503, 'Service Unavailable');
        }).startRaid('them'),
        throwsA(raidFailure(TwitchRaidFailure.failed)),
      );
      expect(calls, 1);
    });

    test('cancel: 204; 404 = no pending raid', () async {
      await login();
      late http.Request seen;
      await backend((request) async {
        seen = request;
        return http.Response('', 204);
      }).cancelRaid();
      expect(seen.method, 'DELETE');
      expect(seen.url.queryParameters['broadcaster_id'], 'user-1');

      await expectLater(
        backend(
          (_) async => helixError(
            404,
            'The broadcaster doesn\'t have a pending raid to cancel.',
          ),
        ).cancelRaid(),
        throwsA(raidFailure(TwitchRaidFailure.noPendingRaid)),
      );
    });

    test('channel search goes through the refreshing token', () async {
      await login();
      authService.refreshedAccessToken = 'access-2';
      var calls = 0;
      final hits = await backend((request) async {
        calls++;
        if (calls == 1) return helixError(401, 'Invalid OAuth token');
        expect(request.url.path, '/helix/search/channels');
        expect(request.headers['Authorization'], 'Bearer access-2');
        return http.Response(
          json.encode({
            'data': [
              {
                'id': '7',
                'broadcaster_login': 'friend',
                'display_name': 'Friend',
                'game_name': 'Celeste',
                'is_live': true,
              },
            ],
          }),
          200,
        );
      }).searchChannels('fri');
      expect(hits.single.displayName, 'Friend');
    });

    test('the store subscribes outgoing raids only with the raids scope '
        'and forwards only its own', () async {
      await login(scopes: preBundle());
      expect(eventSubs.last.onOutgoingRaid, isNull);
      await store.dispose();

      await login();
      final eventSub = eventSubs.last;
      expect(eventSub.onOutgoingRaid, isNotNull);
      final seen = <ChannelRaidEvent>[];
      final sub = store.outgoingRaids.listen(seen.add);
      eventSub.onOutgoingRaid!(
        const ChannelRaidEvent(
          fromBroadcasterId: 'someone-else',
          toBroadcasterId: 'x',
          toBroadcasterLogin: 'x',
          toBroadcasterName: 'X',
        ),
      );
      eventSub.onOutgoingRaid!(
        const ChannelRaidEvent(
          fromBroadcasterId: 'user-1',
          toBroadcasterId: '7',
          toBroadcasterLogin: 'friend',
          toBroadcasterName: 'Friend',
          viewers: 12,
        ),
      );
      await pumpEventQueue();
      expect(seen.single.toBroadcasterName, 'Friend');
      await sub.cancel();
    });
  });
}
