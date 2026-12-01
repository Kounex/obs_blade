import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobx/mobx.dart' show reaction;
import 'package:obs_blade/models/kick_auth.dart';
import 'package:obs_blade/models/twitch_auth.dart';
import 'package:obs_blade/stores/views/kick_chat.dart';
import 'package:obs_blade/stores/views/twitch_badges.dart';
import 'package:obs_blade/stores/views/twitch_chat.dart';
import 'package:obs_blade/types/classes/chat/stream_info.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/utils/stream_info/stream_info_backend.dart';
import 'package:obs_blade/utils/kick/kick_auth_service.dart';
import 'package:obs_blade/utils/kick/kick_stream_info_service.dart';
import 'package:obs_blade/utils/twitch/twitch_auth_service.dart';
import 'package:obs_blade/utils/twitch/twitch_stream_info_service.dart';

import '../persistence/support/hive_test_harness.dart';
import 'support/fake_kick_services.dart';
import 'support/fake_twitch_services.dart';

/// A Helix error body as Twitch sends it.
http.Response helixError(int status, String message) => http.Response(
  json.encode({'error': 'x', 'status': status, 'message': message}),
  status,
);

const _missingScope =
    'The user access token must include the channel:manage:broadcast or '
    'user:edit:broadcast scope.';

void main() {
  late Directory tempDir;
  late HiveTestHarness harness;
  late FakeTwitchAuthService authService;
  late TwitchChatStore store;
  var twitchCreated = false;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('stream_info_backend');
    harness = HiveTestHarness(tempDir);
    await harness.init();
    await Hive.openBox(HiveKeys.Settings.name);
    await Hive.openBox<TwitchAuth>(HiveKeys.TwitchAuth.name);
    await Hive.openBox<KickAuth>(HiveKeys.KickAuth.name);
    authService = FakeTwitchAuthService();
    twitchCreated = false;
  });

  tearDown(() async {
    if (twitchCreated) await store.dispose();
    await harness.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  Future<void> login({List<String>? scopes}) async {
    authService.tokenScopes = scopes ?? kTwitchChatScopes;
    twitchCreated = true;
    store = TwitchChatStore(
      authService: authService,
      eventSubFactory: (_, _, _, _, _, _, _, _, _, _) =>
          FakeTwitchEventSubService(),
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

  TwitchStreamInfoBackend backend(
    Future<http.Response> Function(http.Request) handler,
  ) => TwitchStreamInfoBackend(
    store,
    service: TwitchStreamInfoService(client: MockClient(handler)),
  );

  group('TwitchStreamInfoBackend', () {
    test('access: signed in with the bundle = ready; a token from before '
        'it = missing scope (title still readable)', () async {
      await login(
        scopes: [
          for (final scope in kTwitchChatScopes)
            if (!kTwitchStreamToolsScopes.contains(scope)) scope,
        ],
      );
      final b = backend((_) async => http.Response('', 500));
      expect(b.access, StreamInfoAccess.missingScope);
      expect(b.readsWithoutScope, isTrue);
      expect(b.sessionKey, 'user-1');
      await store.dispose();

      await login();
      expect(
        backend((_) async => http.Response('', 500)).access,
        StreamInfoAccess.ready,
      );
    });

    test('a device-flow sign-in landing while the sheet watches turns a '
        'pre-bundle session ready (the panel\'s reaction fires)', () async {
      await login(
        scopes: [
          for (final scope in kTwitchChatScopes)
            if (!kTwitchStreamToolsScopes.contains(scope)) scope,
        ],
      );
      final b = backend((_) async => http.Response('', 500));
      final seen = <String>[];
      final dispose = reaction<String>(
        (_) => '${b.sessionKey}|${b.access.name}',
        seen.add,
        fireImmediately: true,
      );
      authService.tokenScopes = kTwitchChatScopes;
      await store.startLogin();
      dispose();
      expect(seen.first, 'user-1|missingScope');
      expect(seen.last, 'user-1|ready');
    });

    test('load reads the own channel + live state with the user id', () async {
      await login();
      final seen = <String>[];
      final b = backend((request) async {
        seen.add('${request.url.path}?${request.url.query}');
        if (request.url.path.endsWith('/channels')) {
          return http.Response(
            json.encode({
              'data': [
                {
                  'title': 'Hello',
                  'game_id': '509658',
                  'game_name': 'Just Chatting',
                },
              ],
            }),
            200,
          );
        }
        return http.Response(json.encode({'data': []}), 200);
      });
      final info = await b.load();
      expect(info.title, 'Hello');
      expect(info.category?.name, 'Just Chatting');
      expect(info.isLive, isFalse);
      expect(seen.first, contains('broadcaster_id=user-1'));
    });

    test(
      'a failed live check leaves live unknown, the info still shows',
      () async {
        await login();
        final b = backend(
          (request) async => request.url.path.endsWith('/channels')
              ? http.Response(
                  json.encode({
                    'data': [
                      {'title': 'Hello', 'game_id': '', 'game_name': ''},
                    ],
                  }),
                  200,
                )
              : http.Response('', 503),
        );
        final info = await b.load();
        expect(info.isLive, isNull);
        expect(info.category, isNull);
      },
    );

    test('save: one PATCH with only the edit\'s fields; labels go out as '
        'every settable label with its state, never MatureGame', () async {
      await login();
      final requests = <http.Request>[];
      final b = backend((request) async {
        requests.add(request);
        return http.Response('', 204);
      });
      expect(b.tagRules, same(kTwitchTagRules));
      expect(b.supportsBrandedContent, isTrue);
      expect(b.contentLabelOptions.where((l) => !l.settable).map((l) => l.id), [
        'MatureGame',
      ]);

      await b.save(
        const StreamInfoEdit(
          tags: ['English'],
          contentLabels: {'Gambling', 'ViolentGraphic'},
          brandedContent: true,
        ),
      );
      expect(requests, hasLength(1));
      expect(requests.single.method, 'PATCH');
      expect(requests.single.url.queryParameters['broadcaster_id'], 'user-1');
      final body = json.decode(requests.single.body) as Map;
      expect(body.keys.toSet(), {
        'tags',
        'content_classification_labels',
        'is_branded_content',
      });
      expect(body['tags'], ['English']);
      expect(body['is_branded_content'], isTrue);
      final labels = {
        for (final entry in body['content_classification_labels'] as List)
          (entry as Map)['id']: entry['is_enabled'],
      };
      expect(labels, {
        'DebatedSocialIssuesAndPolitics': false,
        'DrugsIntoxication': false,
        'Gambling': true,
        'ProfanityVulgarity': false,
        'SexualThemes': false,
        'ViolentGraphic': true,
      });

      await b.save(const StreamInfoEdit(title: 'Only the title'));
      expect(json.decode(requests.last.body), {'title': 'Only the title'});
    });

    test('load carries tags, labels and branded through (live state '
        'added)', () async {
      await login();
      final b = backend(
        (request) async => request.url.path.endsWith('/channels')
            ? http.Response(
                json.encode({
                  'data': [
                    {
                      'title': 'Hello',
                      'game_id': '',
                      'tags': ['English'],
                      'content_classification_labels': ['MatureGame'],
                      'is_branded_content': true,
                    },
                  ],
                }),
                200,
              )
            : http.Response(
                json.encode({
                  'data': [
                    {'type': 'live'},
                  ],
                }),
                200,
              ),
      );
      final info = await b.load();
      expect(info.isLive, isTrue);
      expect(info.tags, ['English']);
      expect(info.contentLabels, {'MatureGame'});
      expect(info.brandedContent, isTrue);
    });

    test('401 refreshes once and retries with the new token', () async {
      await login();
      authService.refreshedAccessToken = 'access-2';
      final tokens = <String?>[];
      final b = backend((request) async {
        tokens.add(request.headers['Authorization']);
        return tokens.length == 1
            ? helixError(401, 'Invalid OAuth token')
            : http.Response('', 204);
      });
      await b.save(const StreamInfoEdit(title: 'New'));
      expect(authService.refreshCalls, 1);
      expect(tokens.last, 'Bearer access-2');
    });

    test('a second 401 (the grant lacks channel:manage:broadcast) asks '
        'for a new sign-in and keeps the session', () async {
      await login();
      final b = backend((_) async => helixError(401, _missingScope));
      await expectLater(
        b.save(
          const StreamInfoEdit(
            category: StreamCategory(id: '1', name: 'x'),
          ),
        ),
        throwsA(
          isA<StreamToolException>().having(
            (e) => e.kind,
            'kind',
            StreamToolFailure.signInAgain,
          ),
        ),
      );
      expect(store.isLoggedIn, isTrue);
    });

    test('a dead refresh token reads as sign in again, not as a Helix '
        'answer', () async {
      await login();
      authService.failRefreshWith = const TwitchAuthException(
        'Token refresh failed (400)',
        statusCode: 400,
      );
      final b = backend((_) async => helixError(401, 'Invalid OAuth token'));
      await expectLater(
        b.load(),
        throwsA(
          isA<StreamToolException>().having(
            (e) => e.kind,
            'kind',
            StreamToolFailure.signInAgain,
          ),
        ),
      );
    });

    test('marker: not live / no VOD come back as their own failures', () async {
      await login();
      var answer = helixError(
        404,
        'The user in the user_id field is not streaming live.',
      );
      final b = backend((_) async => answer);
      await expectLater(
        b.createMarker('clip this'),
        throwsA(
          isA<StreamToolException>().having(
            (e) => e.kind,
            'kind',
            StreamToolFailure.notLive,
          ),
        ),
      );
      answer = helixError(
        404,
        'The user hasn\'t enabled video on demand (VOD).',
      );
      await expectLater(
        b.createMarker(null),
        throwsA(
          isA<StreamToolException>().having(
            (e) => e.kind,
            'kind',
            StreamToolFailure.noVod,
          ),
        ),
      );
    });
  });

  group('KickStreamInfoBackend (real store)', () {
    late FakeKickAuthService kickAuth;
    late KickChatStore kick;

    Box<KickAuth> box() => Hive.box<KickAuth>(HiveKeys.KickAuth.name);

    setUp(() {
      kickAuth = FakeKickAuthService();
      kick = KickChatStore(
        authService: kickAuth,
        channelService: FakeKickChannelService(),
        apiService: FakeKickApiService(),
        isProResolver: () => true,
        pusherFactory: ({required onEvent, required onStateChanged}) =>
            FakeKickPusherService(
              onEvent: onEvent,
              onStateChanged: onStateChanged,
            ),
      );
    });
    tearDown(() => kick.dispose());

    Future<void> signedIn({
      List<String> scopes = kKickSignInScopes,
      List<String>? requested = kKickSignInScopes,
      int expiresAtMs = 0,
    }) async {
      await box().put(
        KickAuth.kBoxKey,
        KickAuth(
          accessToken: 'a',
          refreshToken: 'r',
          expiresAtMs: expiresAtMs == 0
              ? DateTime.now().millisecondsSinceEpoch + 3600000
              : expiresAtMs,
          scopes: scopes,
          userId: 9001,
          requestedScopes: requested,
        ),
      );
      kick.authState = KickAuthState.signedIn;
    }

    KickStreamInfoBackend backend(
      Future<http.Response> Function(http.Request) handler,
    ) => KickStreamInfoBackend(
      kick,
      service: KickStreamInfoService(
        client: MockClient(handler),
        tokenProvider: ({required forceRefresh}) =>
            kick.accessTokenForCall(forceRefresh: forceRefresh),
      ),
    );

    test('access: signed out / older token / grant without the bundle / '
        'ready', () async {
      final b = backend((_) async => http.Response('', 500));
      expect(b.access, StreamInfoAccess.signedOut);
      expect(b.sessionKey, isNull);

      await signedIn(scopes: kKickChatScopes, requested: null);
      expect(b.access, StreamInfoAccess.missingScope);
      expect(b.readsWithoutScope, isFalse);
      await signedIn(scopes: kKickChatScopes);
      expect(b.access, StreamInfoAccess.scopeNotGranted);
      await signedIn();
      expect(b.access, StreamInfoAccess.ready);
      expect(b.sessionKey, '9001');
    });

    test('tags only (no labels, no branded); save sends custom_tags in '
        'the same PATCH as the title', () async {
      await signedIn();
      final bodies = <Object?>[];
      final b = backend((request) async {
        bodies.add(json.decode(request.body));
        return http.Response('', 204);
      });
      expect(b.tagRules, same(kKickTagRules));
      expect(b.contentLabelOptions, isEmpty);
      expect(b.supportsBrandedContent, isFalse);
      await b.save(
        const StreamInfoEdit(title: 'New', tags: ['english', 'chill']),
      );
      expect(bodies, [
        {
          'stream_title': 'New',
          'custom_tags': ['english', 'chill'],
        },
      ]);
    });

    test('a dead refresh ends the session and asks for a sign-in', () async {
      await signedIn(expiresAtMs: 1);
      kickAuth.refreshThrows = const KickAuthException(
        'Token refresh failed (400)',
        statusCode: 400,
      );
      final b = backend((_) async => http.Response('', 200));
      await expectLater(
        b.load(),
        throwsA(
          isA<StreamToolException>().having(
            (e) => e.kind,
            'kind',
            StreamToolFailure.signInAgain,
          ),
        ),
      );
      expect(box().get(KickAuth.kBoxKey), isNull);
      expect(kick.isSignedInState, isFalse);
    });

    test('a refresh of a session replaced meanwhile hands out no token and '
        'leaves the new session alone', () async {
      await signedIn(expiresAtMs: 1);
      final gate = kickAuth.refreshGate = Completer<void>();
      final b = backend((_) async => http.Response('', 204));
      final pending = b.save(const StreamInfoEdit(title: 'x'));
      await pumpEventQueue();
      final fresh = KickAuth(
        accessToken: 'new',
        refreshToken: 'r2',
        expiresAtMs: DateTime.now().millisecondsSinceEpoch + 3600000,
        scopes: kKickSignInScopes,
        userId: 9002,
      );
      await box().put(KickAuth.kBoxKey, fresh);
      gate.complete();
      await expectLater(pending, throwsA(isA<StreamToolException>()));
      expect(box().get(KickAuth.kBoxKey), same(fresh));
      expect(fresh.accessToken, 'new');
    });
  });
}
