import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obs_blade/utils/general_helper.dart';
import 'package:obs_blade/utils/twitch/twitch_auth_service.dart';
import 'package:obs_blade/utils/twitch/twitch_user_service.dart';

/// Runs [body] and returns what it printed (the app log goes through
/// `print`).
Future<List<String>> capturePrints(Future<void> Function() body) async {
  final lines = <String>[];
  await runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      print: (self, parent, zone, line) => lines.add(line),
    ),
  );
  return lines;
}

void main() {
  const token = 'token-1';

  setUp(GeneralHelper.resetFailureLog);

  group('fetchUserByLogin', () {
    test(
      'GETs /users?login= (lowercased) and parses the first entry',
      () async {
        final client = MockClient((request) async {
          expect(
            request.url.toString(),
            'https://api.twitch.tv/helix/users?login=bob',
          );
          expect(request.headers['Authorization'], 'Bearer $token');
          return http.Response(
            json.encode({
              'data': [
                {
                  'id': 'u-bob',
                  'login': 'bob',
                  'display_name': 'Bob',
                  'profile_image_url': '',
                  'created_at': '2016-03-10T15:45:00Z',
                },
              ],
            }),
            200,
          );
        });

        final user = await TwitchUserService(
          client: client,
        ).fetchUserByLogin(accessToken: token, login: 'Bob');

        expect(user?.id, 'u-bob');
      },
    );

    test('no such login (empty data) -> null', () async {
      final client = MockClient(
        (_) async => http.Response(json.encode({'data': []}), 200),
      );
      final user = await TwitchUserService(
        client: client,
      ).fetchUserByLogin(accessToken: token, login: 'gone');
      expect(user, isNull);
    });
  });

  group('fetchUser', () {
    test('GETs /users?id= and parses the first entry', () async {
      final client = MockClient((request) async {
        expect(request.method, 'GET');
        expect(
          request.url.toString(),
          'https://api.twitch.tv/helix/users?id=user-42',
        );
        expect(request.headers['Authorization'], 'Bearer $token');
        expect(request.headers['Client-Id'], kTwitchClientId);
        return http.Response(
          json.encode({
            'data': [
              {
                'id': 'user-42',
                'login': 'viewer',
                'display_name': 'Viewer',
                'profile_image_url': 'https://example/a.png',
                'created_at': '2016-03-10T15:45:00Z',
              },
            ],
          }),
          200,
        );
      });

      final user = await TwitchUserService(
        client: client,
      ).fetchUser(accessToken: token, userId: 'user-42');

      expect(user?.id, 'user-42');
      expect(user?.login, 'viewer');
      expect(user?.displayName, 'Viewer');
      expect(user?.createdAt, DateTime.utc(2016, 3, 10, 15, 45));
    });

    test('403 returns null', () async {
      final client = MockClient((_) async => http.Response('nope', 403));

      final user = await TwitchUserService(
        client: client,
      ).fetchUser(accessToken: token, userId: 'user-42');

      expect(user, isNull);
    });

    test('401 (token rejected) returns null and reaches the app log, '
        'without the body', () async {
      final client = MockClient(
        (_) async => http.Response(
          '{"error":"Unauthorized","status":401,"message":"Invalid OAuth token"}',
          401,
        ),
      );
      Object? user = 'unset';

      final lines = await capturePrints(() async {
        user = await TwitchUserService(
          client: client,
        ).fetchUser(accessToken: token, userId: 'user-42');
      });

      expect(user, isNull);
      expect(lines, hasLength(1));
      expect(lines.single, contains('[ON]'));
      expect(lines.single, contains('Twitch user card: user lookup failed'));
      expect(lines.single, contains('HTTP 401'));
      expect(lines.single, isNot(contains('Invalid OAuth token')));
    });

    test('empty data (no such user) returns null and logs nothing', () async {
      final client = MockClient(
        (_) async => http.Response(json.encode({'data': []}), 200),
      );

      final lines = await capturePrints(() async {
        await TwitchUserService(
          client: client,
        ).fetchUser(accessToken: token, userId: 'user-42');
      });

      expect(lines, isEmpty);
    });
  });

  group('followerSince', () {
    test('maps followed_at from channels/followers', () async {
      final client = MockClient((request) async {
        expect(request.url.path, '/helix/channels/followers');
        expect(request.url.queryParameters['broadcaster_id'], 'broad-1');
        expect(request.url.queryParameters['user_id'], 'user-2');
        return http.Response(
          json.encode({
            'data': [
              {'followed_at': '2020-01-15T12:00:00Z'},
            ],
          }),
          200,
        );
      });

      final when = await TwitchUserService(client: client).followerSince(
        accessToken: token,
        broadcasterId: 'broad-1',
        userId: 'user-2',
      );

      expect(when, DateTime.utc(2020, 1, 15, 12));
    });

    test('403 returns null', () async {
      final client = MockClient((_) async => http.Response('', 403));

      final when = await TwitchUserService(client: client).followerSince(
        accessToken: token,
        broadcasterId: 'broad-1',
        userId: 'user-2',
      );

      expect(when, isNull);
    });
  });

  group('selfFollowedAt', () {
    test('maps followed_at from channels/followed', () async {
      final client = MockClient((request) async {
        expect(request.url.path, '/helix/channels/followed');
        expect(request.url.queryParameters['user_id'], 'self-1');
        expect(request.url.queryParameters['broadcaster_id'], 'broad-1');
        return http.Response(
          json.encode({
            'data': [
              {'followed_at': '2019-06-01T08:30:00Z'},
            ],
          }),
          200,
        );
      });

      final when = await TwitchUserService(client: client).selfFollowedAt(
        accessToken: token,
        userId: 'self-1',
        broadcasterId: 'broad-1',
      );

      expect(when, DateTime.utc(2019, 6, 1, 8, 30));
    });
  });

  group('selfSubscription', () {
    test('maps tier and cumulative_months', () async {
      final client = MockClient((request) async {
        expect(request.url.path, '/helix/subscriptions/user');
        expect(request.url.queryParameters['broadcaster_id'], 'broad-1');
        return http.Response(
          json.encode({
            'data': [
              {
                'broadcaster_id': 'broad-1',
                'tier': '2000',
                'cumulative_months': 14,
              },
            ],
          }),
          200,
        );
      });

      final sub = await TwitchUserService(client: client).selfSubscription(
        accessToken: token,
        userId: 'self-1',
        broadcasterId: 'broad-1',
      );

      expect(sub?.tier, '2000');
      expect(sub?.months, 14);
    });

    test('sends the required user_id', () async {
      final client = MockClient((request) async {
        expect(request.url.queryParameters['user_id'], 'self-1');
        return http.Response(json.encode({'data': []}), 200);
      });

      await TwitchUserService(client: client).selfSubscription(
        accessToken: token,
        userId: 'self-1',
        broadcasterId: 'broad-1',
      );
    });

    test('404 (not subscribed) returns null and logs nothing', () async {
      final client = MockClient((_) async => http.Response('', 404));
      TwitchSelfSubscription? sub;

      final lines = await capturePrints(() async {
        sub = await TwitchUserService(client: client).selfSubscription(
          accessToken: token,
          userId: 'self-1',
          broadcasterId: 'broad-1',
        );
      });

      expect(sub, isNull);
      expect(lines, isEmpty);
    });

    test('400 (missing user_id) is logged', () async {
      final client = MockClient((_) async => http.Response('', 400));

      final lines = await capturePrints(() async {
        await TwitchUserService(client: client).selfSubscription(
          accessToken: token,
          userId: 'self-1',
          broadcasterId: 'broad-1',
        );
      });

      expect(
        lines.single,
        contains('Twitch user card: subscription check failed'),
      );
    });
  });
}
