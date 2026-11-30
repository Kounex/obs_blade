import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obs_blade/types/classes/chat/stream_info.dart';
import 'package:obs_blade/utils/kick/kick_channel_service.dart'
    show KickApiException;
import 'package:obs_blade/utils/kick/kick_stream_info_service.dart';
import 'package:obs_blade/utils/twitch/twitch_auth_service.dart';
import 'package:obs_blade/utils/twitch/twitch_stream_info_service.dart';

/// A Helix error body as Twitch sends it.
http.Response helixError(int status, String message) => http.Response(
  json.encode({'error': 'x', 'status': status, 'message': message}),
  status,
);

/// Kick's `httpx.Response` error body.
http.Response kickError(int status, String message) =>
    http.Response(json.encode({'data': null, 'message': message}), status);

void main() {
  group('TwitchStreamInfoService', () {
    test('reads title and category; an empty game is no category', () async {
      final client = MockClient((request) async {
        expect(request.url.path, '/helix/channels');
        expect(request.url.queryParameters['broadcaster_id'], 'b1');
        return http.Response(
          json.encode({
            'data': [
              {
                'broadcaster_id': 'b1',
                'title': 'Speedrun night',
                'game_id': '',
                'game_name': '',
              },
            ],
          }),
          200,
        );
      });
      final info = await TwitchStreamInfoService(
        client: client,
      ).getChannelInfo(accessToken: 't', broadcasterId: 'b1');
      expect(info.title, 'Speedrun night');
      expect(info.category, isNull);
    });

    test('an unknown broadcaster (empty data) is a 404', () async {
      final client = MockClient(
        (_) async => http.Response(json.encode({'data': []}), 200),
      );
      await expectLater(
        TwitchStreamInfoService(
          client: client,
        ).getChannelInfo(accessToken: 't', broadcasterId: 'b1'),
        throwsA(
          isA<TwitchAuthException>().having((e) => e.statusCode, 'status', 404),
        ),
      );
    });

    test('live = a row from /streams; offline = none', () async {
      var live = true;
      final client = MockClient((request) async {
        expect(request.url.path, '/helix/streams');
        expect(request.url.queryParameters['user_id'], 'b1');
        return http.Response(
          json.encode({
            'data': [
              if (live) {'user_id': 'b1', 'type': 'live'},
            ],
          }),
          200,
        );
      });
      final service = TwitchStreamInfoService(client: client);
      expect(await service.isLive(accessToken: 't', broadcasterId: 'b1'), true);
      live = false;
      expect(
        await service.isLive(accessToken: 't', broadcasterId: 'b1'),
        false,
      );
    });

    test('PATCH sends only the changed fields, 204 is success', () async {
      late Map<String, Object?> body;
      final client = MockClient((request) async {
        expect(request.method, 'PATCH');
        expect(request.url.queryParameters['broadcaster_id'], 'b1');
        body = (json.decode(request.body) as Map).cast<String, Object?>();
        return http.Response('', 204);
      });
      await TwitchStreamInfoService(client: client).modifyChannelInfo(
        accessToken: 't',
        broadcasterId: 'b1',
        gameId: '509658',
      );
      expect(body, {'game_id': '509658'});
    });

    test('category search parses id / name / box art', () async {
      final client = MockClient((request) async {
        expect(request.url.path, '/helix/search/categories');
        expect(request.url.queryParameters['query'], 'just chat');
        return http.Response(
          json.encode({
            'data': [
              {
                'id': '509658',
                'name': 'Just Chatting',
                'box_art_url': 'https://static-cdn.jtvnw.net/ttv-boxart/x.jpg',
              },
              {'id': 7},
            ],
            'pagination': {},
          }),
          200,
        );
      });
      final hits = await TwitchStreamInfoService(
        client: client,
      ).searchCategories(accessToken: 't', query: 'just chat');
      expect(hits.single.name, 'Just Chatting');
      expect(hits.single.imageUrl, contains('ttv-boxart'));
    });

    test('marker: 200 returns the position; no empty description', () async {
      late Map<String, Object?> body;
      final client = MockClient((request) async {
        body = (json.decode(request.body) as Map).cast<String, Object?>();
        return http.Response(
          json.encode({
            'data': [
              {
                'id': 'm1',
                'created_at': '2026-11-30T20:00:00Z',
                'position_seconds': 244,
                'description': '',
              },
            ],
          }),
          200,
        );
      });
      final position = await TwitchStreamInfoService(
        client: client,
      ).createStreamMarker(accessToken: 't', userId: 'b1', description: '');
      expect(position, 244);
      expect(body, {'user_id': 'b1'});
    });
  });

  group('classifyTwitchStreamToolError (reference answers)', () {
    StreamToolFailure kind(http.Response response) =>
        classifyTwitchStreamToolError(
          TwitchAuthException(
            'x',
            cause: response.body,
            statusCode: response.statusCode,
          ),
        ).kind;

    test('marker 404s are told apart by their message', () {
      expect(
        kind(
          helixError(
            404,
            'The user in the user_id field is not streaming live.',
          ),
        ),
        StreamToolFailure.notLive,
      );
      expect(
        kind(
          helixError(404, 'The user hasn\'t enabled video on demand (VOD).'),
        ),
        StreamToolFailure.noVod,
      );
      expect(
        kind(
          helixError(
            404,
            'Markers aren\'t available during the first few seconds of a '
            'stream. Wait a few seconds and try again.',
          ),
        ),
        StreamToolFailure.tooEarly,
      );
      expect(
        kind(helixError(404, 'The ID in the user_id field is not valid.')),
        StreamToolFailure.notFound,
      );
    });

    test('400 rerun / premiere vs any other 400 (keeps the message)', () {
      expect(
        kind(
          helixError(
            400,
            'The broadcaster is streaming a rerun or a premiere.',
          ),
        ),
        StreamToolFailure.rerunOrPremiere,
      );
      final other = classifyTwitchStreamToolError(
        TwitchAuthException(
          'x',
          cause: helixError(400, 'Title exceeds the 140 character limit.').body,
          statusCode: 400,
        ),
      );
      expect(other.kind, StreamToolFailure.invalid);
      expect(other.detail, 'Title exceeds the 140 character limit.');
    });

    test('a 401 (missing scope after refresh) and 403 need a new sign-in; '
        '429 is a rate limit; anything else failed', () {
      expect(
        kind(
          helixError(
            401,
            'The user access token must include the '
            'channel:manage:broadcast or user:edit:broadcast scope.',
          ),
        ),
        StreamToolFailure.signInAgain,
      );
      expect(kind(helixError(403, 'no')), StreamToolFailure.signInAgain);
      expect(kind(helixError(429, 'slow')), StreamToolFailure.rateLimited);
      expect(kind(http.Response('<html>', 502)), StreamToolFailure.failed);
      expect(
        classifyTwitchStreamToolError(Exception('offline')).kind,
        StreamToolFailure.failed,
      );
    });
  });

  group('KickStreamInfoService', () {
    late List<bool> tokenCalls;
    KickStreamInfoService service(MockClient client) => KickStreamInfoService(
      client: client,
      tokenProvider: ({required forceRefresh}) async {
        tokenCalls.add(forceRefresh);
        return forceRefresh ? 'fresh' : 'stale';
      },
    );

    setUp(() => tokenCalls = <bool>[]);

    test('own channel: title, category, live state', () async {
      final client = MockClient((request) async {
        expect(request.method, 'GET');
        expect(
          request.url.toString(),
          'https://api.kick.com/public/v1/channels',
        );
        return http.Response(
          json.encode({
            'data': [
              {
                'broadcaster_user_id': 9001,
                'slug': 'kicker',
                'stream_title': 'Chill',
                'category': {
                  'id': 15,
                  'name': 'Just Chatting',
                  'thumbnail': '',
                },
                'stream': {'is_live': true},
              },
            ],
            'message': 'OK',
          }),
          200,
        );
      });
      final info = await service(client).getOwnChannel();
      expect(info.title, 'Chill');
      expect(info.category?.id, '15');
      expect(info.category?.imageUrl, isNull);
      expect(info.isLive, isTrue);
    });

    test(
      'no category (missing / id 0) is null; missing stream = unknown',
      () async {
        final client = MockClient(
          (_) async => http.Response(
            json.encode({
              'data': [
                {
                  'stream_title': '',
                  'category': {'id': 0, 'name': ''},
                },
              ],
            }),
            200,
          ),
        );
        final info = await service(client).getOwnChannel();
        expect(info.category, isNull);
        expect(info.isLive, isNull);
      },
    );

    test('a 401 refreshes once and retries with the new token', () async {
      final seen = <String?>[];
      final client = MockClient((request) async {
        seen.add(request.headers['Authorization']);
        return seen.length == 1
            ? kickError(401, 'Unauthorized')
            : http.Response('', 204);
      });
      await service(client).updateChannel(title: 'New title');
      expect(seen, ['Bearer stale', 'Bearer fresh']);
      expect(tokenCalls, [false, true]);
    });

    test('PATCH body has only what changed; 403 (no channel:write) '
        'means sign in again', () async {
      late Map<String, Object?> body;
      final client = MockClient((request) async {
        body = (json.decode(request.body) as Map).cast<String, Object?>();
        return kickError(403, 'Forbidden');
      });
      final error = await service(client)
          .updateChannel(categoryId: 15)
          .then<Object?>((_) => null, onError: (Object e) => e);
      expect(body, {'category_id': 15});
      expect(error, isA<KickApiException>());
      expect(
        classifyKickStreamToolError(error!).kind,
        StreamToolFailure.signInAgain,
      );
    });

    test('429 and 400 are worded, a second 401 needs a sign-in', () {
      StreamToolFailure kind(int status) => classifyKickStreamToolError(
        KickApiException(
          'x',
          cause: kickError(status, 'm').body,
          statusCode: status,
        ),
      ).kind;
      expect(kind(429), StreamToolFailure.rateLimited);
      expect(kind(400), StreamToolFailure.invalid);
      expect(kind(401), StreamToolFailure.signInAgain);
      expect(kind(500), StreamToolFailure.failed);
    });

    test('categories: v1 search', () async {
      final client = MockClient((request) async {
        expect(request.url.path, '/public/v1/categories');
        expect(request.url.queryParameters['q'], 'rust');
        return http.Response(
          json.encode({
            'data': [
              {
                'id': 101,
                'name': 'Rust',
                'thumbnail': 'https://kick.com/r.jpeg',
              },
            ],
          }),
          200,
        );
      });
      final hits = await service(client).searchCategories('rust');
      expect(hits.single.id, '101');
    });

    test('categories: v1 removed (404) falls back to v2 by name', () async {
      final paths = <String>[];
      final client = MockClient((request) async {
        paths.add(request.url.path);
        if (request.url.path == '/public/v1/categories') {
          return kickError(404, 'Not Found');
        }
        expect(request.url.queryParameters['name'], 'rust');
        return http.Response(
          json.encode({
            'data': [
              {'id': 101, 'name': 'Rust', 'tags': [], 'thumbnail': ''},
            ],
            'message': 'OK',
            'pagination': {'next_cursor': ''},
          }),
          200,
        );
      });
      final hits = await service(client).searchCategories('rust');
      expect(paths, ['/public/v1/categories', '/public/v2/categories']);
      expect(hits.single.name, 'Rust');

      /// v2 needs 3+ characters - no call for shorter
      paths.clear();
      expect(await service(client).searchCategories('ru'), isEmpty);
      expect(paths, ['/public/v1/categories']);
    });
  });
}
