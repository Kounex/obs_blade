import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obs_blade/models/youtube_auth.dart';
import 'package:obs_blade/stores/views/youtube_chat.dart';
import 'package:obs_blade/types/classes/chat/stream_info.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/utils/stream_info/stream_info_backend.dart';
import 'package:obs_blade/utils/youtube/youtube_auth_service.dart';
import 'package:obs_blade/utils/youtube/youtube_live_broadcast.dart';
import 'package:obs_blade/utils/youtube/youtube_live_chat_service.dart';

import '../persistence/support/hive_test_harness.dart';
import 'support/fake_youtube_services.dart';

/// YouTube title edit (2026-12-01): `videos.list` reads the live video's
/// whole snippet, `videos.update` writes it back with only the title
/// changed (developers.google.com/youtube/v3/docs/videos/update, checked
/// 2026-12-01: "if your request does not specify a value for a property
/// that already has a value, the property's existing value will be
/// deleted").

http.Response googleError(int status, String reason, String message) =>
    http.Response(
      json.encode({
        'error': {
          'code': status,
          'message': message,
          'errors': [
            {'message': message, 'domain': 'youtube.video', 'reason': reason},
          ],
        },
      }),
      status,
    );

/// A video snippet as the owner gets it from `videos.list?part=snippet`
Map<String, Object?> ownerSnippet({
  String title = 'Morning stream',
  String description = 'Links below <3 not really',
}) => {
  'publishedAt': '2026-12-01T08:00:00Z',
  'channelId': 'UCownchannel000000000000',
  'title': title,
  'description': description,
  'thumbnails': {
    'default': {'url': 'https://i.ytimg.com/vi/vid-1/default_live.jpg'},
  },
  'channelTitle': 'My Channel',
  'tags': ['speedrun', 'celeste'],
  'categoryId': '20',
  'liveBroadcastContent': 'live',
  'defaultLanguage': 'en',
  'localized': {'title': title, 'description': description},
  'defaultAudioLanguage': 'en-US',
};

http.Response videosList(Map<String, Object?>? snippet) => http.Response(
  json.encode({
    'kind': 'youtube#videoListResponse',
    'items': [
      if (snippet != null)
        {'kind': 'youtube#video', 'id': 'vid-1', 'snippet': snippet},
    ],
  }),
  200,
);

http.Response broadcastsList(List<Map<String, Object?>> items) =>
    http.Response(json.encode({'items': items}), 200);

Map<String, Object?> broadcast(
  String id, {
  String status = 'live',
  String privacy = 'public',
  String? start = '2026-12-01T08:00:00Z',
  String? end,
}) => {
  'id': id,
  'snippet': {
    'channelId': 'UCownchannel000000000000',
    'title': 'Stream $id',
    'actualStartTime': ?start,
    'actualEndTime': ?end,
    'liveChatId': 'chat-$id',
  },
  'status': {'lifeCycleStatus': status, 'privacyStatus': privacy},
};

void main() {
  group('pickOwnEditableBroadcast', () {
    test('live before testing, newest start among live; ended and '
        'complete left out; private counts', () {
      expect(
        pickOwnEditableBroadcast([
          fakeBroadcast('testing', status: 'testing'),
          fakeBroadcast(
            'old',
            privacy: 'private',
            startedAt: DateTime.utc(2026, 12, 1, 7),
          ),
          fakeBroadcast(
            'new',
            privacy: 'private',
            startedAt: DateTime.utc(2026, 12, 1, 8),
          ),
          fakeBroadcast(
            'ended',
            startedAt: DateTime.utc(2026, 12, 1, 9),
            endedAt: DateTime.utc(2026, 12, 1, 10),
          ),
        ])?.id,
        'new',
      );
      expect(
        pickOwnEditableBroadcast([
          fakeBroadcast('done', status: 'complete'),
          fakeBroadcast('testing', status: 'testing'),
        ])?.id,
        'testing',
      );
      expect(pickOwnEditableBroadcast(const []), isNull);
    });
  });

  group('videos snippet (service)', () {
    test('getVideoSnippet: GET videos?part=snippet with the token, no '
        'API key; the whole snippet back', () async {
      late http.BaseRequest seen;
      final service = YouTubeLiveChatService(
        client: MockClient((request) async {
          seen = request;
          return videosList(ownerSnippet());
        }),
      );
      final snippet = await service.getVideoSnippet(
        'vid-1',
        accessToken: 'tok',
      );
      expect(seen.method, 'GET');
      expect(seen.url.path, '/youtube/v3/videos');
      expect(seen.url.queryParameters, {'part': 'snippet', 'id': 'vid-1'});
      expect(seen.headers['Authorization'], 'Bearer tok');
      expect(snippet, ownerSnippet());
    });

    test('getVideoSnippet: no item is null', () async {
      final service = YouTubeLiveChatService(
        client: MockClient((_) async => videosList(null)),
      );
      expect(await service.getVideoSnippet('vid-1', accessToken: 't'), isNull);
    });

    test(
      'updateVideoSnippet: PUT videos?part=snippet, JSON {id, snippet}',
      () async {
        late http.Request seen;
        final service = YouTubeLiveChatService(
          client: MockClient((request) async {
            seen = request;
            return http.Response('{}', 200);
          }),
        );
        await service.updateVideoSnippet('vid-1', {
          'title': 'T',
          'categoryId': '20',
        }, accessToken: 'tok');
        expect(seen.method, 'PUT');
        expect(seen.url.path, '/youtube/v3/videos');
        expect(seen.url.queryParameters, {'part': 'snippet'});
        expect(seen.headers['Authorization'], 'Bearer tok');
        expect(seen.headers['Content-Type'], startsWith('application/json'));
        expect(json.decode(seen.body), {
          'id': 'vid-1',
          'snippet': {'title': 'T', 'categoryId': '20'},
        });
      },
    );
  });

  group('YouTubeStreamInfoBackend', () {
    const ownId = 'UCownchannel000000000000';
    late Directory tempDir;
    late HiveTestHarness harness;
    late FakeYouTubeAuthService authService;
    late YouTubeChatStore store;
    var storeCreated = false;

    /// Answers by `METHOD path`, in order; every request is kept
    late Map<String, List<http.Response>> answers;
    late List<http.Request> requests;

    YouTubeStreamInfoBackend backend() => YouTubeStreamInfoBackend(
      store,
      service: YouTubeLiveChatService(
        client: MockClient((request) async {
          requests.add(request);
          final queue = answers['${request.method} ${request.url.path}'];
          if (queue == null || queue.isEmpty) {
            return http.Response('unexpected', 500);
          }
          return queue.length == 1 ? queue.first : queue.removeAt(0);
        }),
      ),
    );

    List<http.Request> calls(String method) =>
        requests.where((r) => r.method == method).toList();

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('youtube_stream_info');
      harness = HiveTestHarness(tempDir);
      await harness.init();
      await Hive.openBox<YouTubeAuth>(HiveKeys.YouTubeAuth.name);
      await Hive.openBox(HiveKeys.Settings.name);
      Hive.box(
        HiveKeys.Settings.name,
      ).put(SettingsKeys.YouTubeApiKey.name, 'api-key');
      await Hive.box<YouTubeAuth>(HiveKeys.YouTubeAuth.name).put(
        YouTubeAuth.kBoxKey,
        YouTubeAuth(
          accessToken: 'access-1',
          refreshToken: 'refresh-1',
          expiresAtMs: DateTime.now().millisecondsSinceEpoch + 3600 * 1000,
          scopes: kYouTubeChatScopes,
          channelTitle: 'My Channel',
          channelId: ownId,
        ),
      );
      authService = FakeYouTubeAuthService()..refreshedAccessToken = 'access-2';
      storeCreated = true;
      store = YouTubeChatStore(
        authService: authService,
        chatService: FakeYouTubeLiveChatService(),
        liveResolver: FakeYouTubeLiveResolver(),
        sleep: (duration) => Future<void>.delayed(Duration.zero),
        isProResolver: () => true,
        chatHistoryResolver: () => null,
      );
      await store.init();
      answers = {
        'GET /youtube/v3/liveBroadcasts': [
          broadcastsList([broadcast('vid-1', privacy: 'unlisted')]),
        ],
        'GET /youtube/v3/videos': [videosList(ownerSnippet())],
        'PUT /youtube/v3/videos': [http.Response('{}', 200)],
      };
      requests = [];
    });

    tearDown(() async {
      if (storeCreated) await store.dispose();
      await harness.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('signed in with a channel: ready, keyed by the channel, title '
        'only, YouTube\'s title rules', () {
      final b = backend();
      expect(b.access, StreamInfoAccess.ready);
      expect(b.sessionKey, ownId);
      expect(b.supportsCategory, isFalse);
      expect(b.supportsMarkers, isFalse);
      expect(b.titleMaxLength, 100);
      expect(b.titleRuleProblem('a <b> c'), isNotNull);
      expect(b.titleRuleProblem('fine'), isNull);
    });

    test('load: the current broadcast\'s video title, LIVE', () async {
      final info = await backend().load();
      expect(info.title, 'Morning stream');
      expect(info.isLive, isTrue);
      expect(info.category, isNull);
      expect(calls('GET').map((r) => r.url.path), [
        '/youtube/v3/liveBroadcasts',
        '/youtube/v3/videos',
      ]);
      expect(calls('GET').last.url.queryParameters['id'], 'vid-1');
      expect(
        calls('GET').map((r) => r.headers['Authorization']),
        everyElement('Bearer access-1'),
      );
    });

    test('load: nothing current is "not live", no videos.list', () async {
      answers['GET /youtube/v3/liveBroadcasts'] = [broadcastsList([])];
      await expectLater(
        backend().load(),
        throwsA(
          isA<StreamToolException>().having(
            (e) => e.kind,
            'kind',
            StreamToolFailure.notLive,
          ),
        ),
      );
      expect(requests, hasLength(1));
    });

    test('load: a channel that can\'t stream (403 liveStreamingNotEnabled) '
        'is "not live"', () async {
      answers['GET /youtube/v3/liveBroadcasts'] = [
        googleError(403, 'liveStreamingNotEnabled', 'not enabled'),
      ];
      await expectLater(
        backend().load(),
        throwsA(
          isA<StreamToolException>().having(
            (e) => e.kind,
            'kind',
            StreamToolFailure.notLive,
          ),
        ),
      );
    });

    test('save: reads the snippet again and writes it back whole with '
        'only the title changed - a description edited in Studio since '
        'the load stays', () async {
      final b = backend();
      await b.load();
      answers['GET /youtube/v3/videos'] = [
        videosList(ownerSnippet(description: 'Edited in Studio')),
      ];
      await b.save(const StreamInfoEdit(title: 'Evening stream'));

      final put = calls('PUT').single;
      expect(put.url.queryParameters, {'part': 'snippet'});
      final body = json.decode(put.body) as Map<String, dynamic>;
      expect(body['id'], 'vid-1');
      expect(body['snippet'], {
        ...ownerSnippet(description: 'Edited in Studio'),
        'title': 'Evening stream',
      });
      expect(calls('GET'), hasLength(3), reason: 'list + read + re-read');
    });

    test('save without a title change sends nothing; no tags, labels, '
        'branded or description offered (F3 adds YouTube\'s)', () async {
      final b = backend();
      expect(b.tagRules, isNull);
      expect(b.contentLabelOptions, isEmpty);
      expect(b.supportsBrandedContent, isFalse);
      expect(b.supportsDescription, isFalse);
      await b.load();
      await b.save(const StreamInfoEdit());
      expect(calls('PUT'), isEmpty);
    });

    test(
      'a 401 on the write refreshes the token once and asks again',
      () async {
        final b = backend();
        await b.load();
        answers['PUT /youtube/v3/videos'] = [
          googleError(401, 'authError', 'Invalid Credentials'),
          http.Response('{}', 200),
        ];
        await b.save(const StreamInfoEdit(title: 'Evening stream'));
        expect(authService.refreshCalls, 1);
        expect(calls('PUT').map((r) => r.headers['Authorization']), [
          'Bearer access-1',
          'Bearer access-2',
        ]);
      },
    );

    test('a second 401 is "sign in again"; the session stays (the '
        'refresh itself worked)', () async {
      final b = backend();
      await b.load();
      answers['PUT /youtube/v3/videos'] = [
        googleError(401, 'authError', 'Invalid Credentials'),
      ];
      await expectLater(
        b.save(const StreamInfoEdit(title: 'Evening stream')),
        throwsA(
          isA<StreamToolException>().having(
            (e) => e.kind,
            'kind',
            StreamToolFailure.signInAgain,
          ),
        ),
      );
      expect(store.isSignedInState, isTrue);
    });

    test('a dead grant on the refresh is "sign in again" and ends the '
        'session', () async {
      final b = backend();
      await b.load();
      authService.failRefreshWith = const YouTubeAuthException(
        'invalid_grant',
        statusCode: 400,
      );
      answers['PUT /youtube/v3/videos'] = [
        googleError(401, 'authError', 'Invalid Credentials'),
      ];
      await expectLater(
        b.save(const StreamInfoEdit(title: 'Evening stream')),
        throwsA(
          isA<StreamToolException>().having(
            (e) => e.kind,
            'kind',
            StreamToolFailure.signInAgain,
          ),
        ),
      );
      expect(store.isSignedInState, isFalse);
    });

    test('quota used up, YouTube\'s 400 with its message, 404', () async {
      Future<StreamToolException> saveFailing(http.Response answer) async {
        final b = backend();
        await b.load();
        answers['PUT /youtube/v3/videos'] = [answer];
        try {
          await b.save(const StreamInfoEdit(title: 'X'));
        } on StreamToolException catch (e) {
          return e;
        }
        fail('save went through');
      }

      expect(
        (await saveFailing(googleError(403, 'quotaExceeded', 'quota'))).kind,
        StreamToolFailure.quotaExceeded,
      );
      final invalid = await saveFailing(
        googleError(
          400,
          'invalidTitle',
          'The request metadata specifies an '
              'invalid or empty video title.',
        ),
      );
      expect(invalid.kind, StreamToolFailure.invalid);
      expect(invalid.detail, contains('invalid or empty video title'));
      expect(
        (await saveFailing(
          googleError(404, 'videoNotFound', 'not found'),
        )).kind,
        StreamToolFailure.notFound,
      );
    });
  });
}
