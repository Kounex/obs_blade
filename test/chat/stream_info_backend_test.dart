import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obs_blade/models/twitch_auth.dart';
import 'package:obs_blade/stores/views/twitch_badges.dart';
import 'package:obs_blade/stores/views/twitch_chat.dart';
import 'package:obs_blade/types/classes/chat/stream_info.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/utils/stream_info/stream_info_backend.dart';
import 'package:obs_blade/utils/twitch/twitch_auth_service.dart';
import 'package:obs_blade/utils/twitch/twitch_stream_info_service.dart';

import '../persistence/support/hive_test_harness.dart';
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

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('stream_info_backend');
    harness = HiveTestHarness(tempDir);
    await harness.init();
    await Hive.openBox(HiveKeys.Settings.name);
    await Hive.openBox<TwitchAuth>(HiveKeys.TwitchAuth.name);
    authService = FakeTwitchAuthService();
  });

  tearDown(() async {
    await store.dispose();
    await harness.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  Future<void> login({List<String>? scopes}) async {
    authService.tokenScopes = scopes ?? kTwitchChatScopes;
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
      await b.save(title: 'New');
      expect(authService.refreshCalls, 1);
      expect(tokens.last, 'Bearer access-2');
    });

    test('a second 401 (the grant lacks channel:manage:broadcast) asks '
        'for a new sign-in and keeps the session', () async {
      await login();
      final b = backend((_) async => helixError(401, _missingScope));
      await expectLater(
        b.save(
          category: const StreamCategory(id: '1', name: 'x'),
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
}
