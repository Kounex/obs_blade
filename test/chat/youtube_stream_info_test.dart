import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Locale;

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

  group('channelIdForHandle (service, @mentions)', () {
    test(
      'GET channels?part=id&forHandle=@handle with the token; the id',
      () async {
        late http.BaseRequest seen;
        final service = YouTubeLiveChatService(
          client: MockClient((request) async {
            seen = request;
            return http.Response(
              json.encode({
                'items': [
                  {'id': 'UCjohn'},
                ],
              }),
              200,
            );
          }),
        );
        expect(
          await service.channelIdForHandle('john.smith', accessToken: 'tok'),
          'UCjohn',
        );
        expect(seen.url.path, '/youtube/v3/channels');
        expect(seen.url.queryParameters, {
          'part': 'id',
          'forHandle': '@john.smith',
        });
        expect(seen.headers['Authorization'], 'Bearer tok');
      },
    );

    test('with an API key instead; no channel is null', () async {
      late http.BaseRequest seen;
      final service = YouTubeLiveChatService(
        client: MockClient((request) async {
          seen = request;
          return http.Response(json.encode({'items': []}), 200);
        }),
      );
      expect(await service.channelIdForHandle('@ghost', apiKey: 'k'), isNull);
      expect(seen.url.queryParameters['key'], 'k');
      expect(seen.url.queryParameters['forHandle'], '@ghost');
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

  group('videoCategories (service)', () {
    Map<String, Object?> category(
      String id,
      String title, {
      Object? assignable = true,
    }) => {
      'kind': 'youtube#videoCategory',
      'etag': 'e',
      'id': id,
      'snippet': {
        'channelId': 'UCBR8-60-B28hp2BmDPdntcQ',
        'title': title,
        'assignable': ?assignable,
      },
    };

    test('GET videoCategories?part=snippet&regionCode&hl with the token, '
        'no API key; only assignable ones, entries without id / title / '
        'snippet skipped', () async {
      late http.BaseRequest seen;
      final service = YouTubeLiveChatService(
        client: MockClient((request) async {
          seen = request;
          return http.Response(
            json.encode({
              'kind': 'youtube#videoCategoryListResponse',
              'items': [
                category('1', 'Film & Animation'),
                category('18', 'Short Movies', assignable: false),
                category('20', 'Spiele'),
                category('21', 'Videoblogging', assignable: null),
                {'id': '22'},
                category('', 'No id'),
                {
                  'id': '23',
                  'snippet': {'assignable': true},
                },
                category('24', 'Unterhaltung', assignable: 'true'),
              ],
            }),
            200,
          );
        }),
      );
      final categories = await service.listVideoCategories(
        accessToken: 'tok',
        regionCode: 'DE',
        hl: 'de',
      );
      expect(seen.method, 'GET');
      expect(seen.url.path, '/youtube/v3/videoCategories');
      expect(seen.url.queryParameters, {
        'part': 'snippet',
        'regionCode': 'DE',
        'hl': 'de',
      });
      expect(seen.headers['Authorization'], 'Bearer tok');
      expect(categories.map((c) => (c.id, c.name)), [
        ('1', 'Film & Animation'),
        ('20', 'Spiele'),
      ]);
    });

    test('no hl leaves the parameter out; no items is empty; an error '
        'is the typed exception', () async {
      late http.BaseRequest seen;
      var answer = http.Response('{"kind": "x"}', 200);
      final service = YouTubeLiveChatService(
        client: MockClient((request) async {
          seen = request;
          return answer;
        }),
      );
      expect(
        await service.listVideoCategories(accessToken: 't', regionCode: 'US'),
        isEmpty,
      );
      expect(seen.url.queryParameters.containsKey('hl'), isFalse);
      answer = googleError(403, 'quotaExceeded', 'quota');
      await expectLater(
        service.listVideoCategories(accessToken: 't', regionCode: 'US'),
        throwsA(isA<YouTubeQuotaExceededException>()),
      );
    });
  });

  group('YouTube rules', () {
    test('tags: the documented examples, commas between, quotes around a '
        'tag with a space; characters, not bytes', () {
      expect(youTubeTagsLength(const []), 0);
      expect(youTubeTagsLength(const ['Foo-Baz']), 7);
      expect(youTubeTagsLength(const ['Foo Baz']), 9);
      expect(youTubeTagsLength(const ['Foo-Baz', 'Foo Baz']), 7 + 1 + 9);
      expect(youTubeTagsLength(const ['日本語']), 3);
      expect(youTubeTagsLength(const ['🎮 run']), 7, reason: '1 + 4 + 2');
    });

    test('tags: 500 in all fits, 501 is refused (adding and saving), a '
        'comma inside a tag is refused; no count or per-tag limit', () {
      final rules = kYouTubeTagRules;
      expect(rules.maxCount, isNull);
      expect(rules.maxLength, isNull);
      expect(rules.maxTotal, 500);
      final full = ['a' * 249, 'b' * 250]; // 249 + 1 + 250
      expect(youTubeTagsLength(full), 500);
      expect(rules.listProblem(full), isNull);
      expect(rules.listProblem(['a' * 249, 'b b' * 83 + 'b']), isNotNull);
      expect(rules.problemAdding('x', ['a' * 499]), contains('500'));
      expect(rules.problemAdding('x', ['a' * 498]), isNull, reason: '500');
      expect(rules.problemAdding('a b', ['a' * 494]), isNull, reason: '500');
      expect(rules.problemAdding('a b', ['a' * 495]), isNotNull);
      expect(rules.problemAdding('one, two', const []), contains('comma'));
      expect(
        rules.problemAdding('x' * 300, List.generate(40, (i) => 't$i')),
        isNull,
        reason: '40 tags of 2-3 characters + one long one stay under 500',
      );
    });

    test('description: 5000 bytes of UTF-8 (multi-byte characters count '
        'more), no < or >', () {
      expect(youTubeDescriptionProblem('a' * 5000), isNull);
      expect(youTubeDescriptionProblem('a' * 5001), contains('5000 bytes'));
      expect(youTubeDescriptionProblem('${'a' * 4998}ä'), isNull, reason: '2');
      expect(youTubeDescriptionProblem('${'a' * 4999}ä'), isNotNull);
      expect(youTubeDescriptionProblem('🎮' * 1250), isNull, reason: '4 each');
      expect(youTubeDescriptionProblem('🎮' * 1251), isNotNull);
      expect(youTubeDescriptionProblem('ü' * 2501), isNotNull, reason: '2502');
      expect(youTubeDescriptionProblem('line 1\nline 2'), isNull);
      expect(youTubeDescriptionProblem('a <b>'), contains('< or >'));
      expect(youTubeDescriptionProblem(''), isNull);
    });

    test('category region / language from the device locale', () {
      expect(youTubeCategoryRegion(const Locale('de', 'DE')), 'DE');
      expect(youTubeCategoryRegion(const Locale('de', 'at')), 'AT');
      expect(youTubeCategoryRegion(const Locale('es', '419')), 'US');
      expect(youTubeCategoryRegion(const Locale('fr')), 'US');
      expect(youTubeCategoryLanguage(const Locale('de', 'DE')), 'de');
      expect(youTubeCategoryLanguage(const Locale('und')), isNull);
    });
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

    var locale = const Locale('de', 'DE');

    YouTubeStreamInfoBackend backend() => YouTubeStreamInfoBackend(
      store,
      deviceLocale: () => locale,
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
      locale = const Locale('de', 'DE');
    });

    tearDown(() async {
      if (storeCreated) await store.dispose();
      await harness.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('signed in with a channel: ready, keyed by the channel, '
        'category picked from a list, YouTube\'s title rules', () {
      final b = backend();
      expect(b.access, StreamInfoAccess.ready);
      expect(b.sessionKey, ownId);
      expect(b.categoryInput, StreamCategoryInput.list);
      expect(b.supportsMarkers, isFalse);
      expect(b.titleMaxLength, 100);
      expect(b.titleRuleProblem('a <b> c'), isNotNull);
      expect(b.titleRuleProblem('fine'), isNull);
    });

    test('load: the current broadcast\'s video title, description, tags '
        'and category id, LIVE', () async {
      final info = await backend().load();
      expect(info.title, 'Morning stream');
      expect(info.isLive, isTrue);
      expect(info.description, 'Links below <3 not really');
      expect(info.tags, ['speedrun', 'celeste']);
      expect(info.category?.id, '20');
      expect(info.category?.name, 'Category 20', reason: 'named by the list');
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

    test(
      'an empty save, or one with only fields YouTube doesn\'t have '
      '(labels, branded), sends nothing; description and tags offered',
      () async {
        final b = backend();
        expect(b.tagRules, same(kYouTubeTagRules));
        expect(b.contentLabelOptions, isEmpty);
        expect(b.supportsBrandedContent, isFalse);
        expect(b.supportsDescription, isTrue);
        expect(b.descriptionMaxBytes, 5000);
        await b.load();
        final before = requests.length;
        await b.save(const StreamInfoEdit());
        await b.save(
          const StreamInfoEdit(brandedContent: true, contentLabels: {'x'}),
        );
        expect(requests, hasLength(before), reason: 'no re-read either');
      },
    );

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

    test('load: a snippet without tags / description / categoryId is no '
        'tags (known, not "didn\'t send"), an empty description, no '
        'category', () async {
      answers['GET /youtube/v3/videos'] = [
        videosList(
          Map.of(ownerSnippet())
            ..remove('tags')
            ..remove('description')
            ..remove('categoryId'),
        ),
      ];
      final info = await backend().load();
      expect(info.tags, isEmpty);
      expect(info.tags, isNotNull);
      expect(info.description, '');
      expect(info.category, isNull);
    });

    test('save: description, tags and category replaced in the re-read '
        'snippet, every other field as re-read; still one PUT', () async {
      final b = backend();
      await b.load();
      answers['GET /youtube/v3/videos'] = [
        videosList(ownerSnippet(title: 'Renamed in Studio')),
      ];
      await b.save(
        const StreamInfoEdit(
          description: 'Line 1\nLine 2 – äöü 🎮',
          tags: ['speedrun', 'any percent'],
          category: StreamCategory(id: '24', name: 'Entertainment'),
        ),
      );
      final body = json.decode(calls('PUT').single.body) as Map;
      expect(body['snippet'], {
        ...ownerSnippet(title: 'Renamed in Studio'),
        'description': 'Line 1\nLine 2 – äöü 🎮',
        'tags': ['speedrun', 'any percent'],
        'categoryId': '24',
      });
    });

    test('save: a title-only save leaves description, tags and category '
        'exactly as re-read - a snippet without tags stays without the '
        'key', () async {
      final b = backend();
      await b.load();
      final reread = Map.of(ownerSnippet())..remove('tags');
      answers['GET /youtube/v3/videos'] = [videosList(reread)];
      await b.save(const StreamInfoEdit(title: 'Evening stream'));
      final snippet =
          (json.decode(calls('PUT').single.body) as Map)['snippet'] as Map;
      expect(snippet.containsKey('tags'), isFalse);
      expect(snippet, {...reread, 'title': 'Evening stream'});
    });

    test('save: removing every tag sends an explicit empty list', () async {
      final b = backend();
      await b.load();
      await b.save(const StreamInfoEdit(tags: []));
      final snippet =
          (json.decode(calls('PUT').single.body) as Map)['snippet'] as Map;
      expect(snippet['tags'], isEmpty);
      expect(snippet['tags'], isA<List>());
      expect(snippet['title'], 'Morning stream');
    });

    test('save: YouTube\'s invalidTags / invalidDescription / '
        'invalidCategoryId 400s say what YouTube said', () async {
      final b = backend();
      await b.load();
      answers['PUT /youtube/v3/videos'] = [
        googleError(
          400,
          'invalidCategoryId',
          'The snippet.categoryId property specifies an invalid category '
              'ID.',
        ),
      ];
      await expectLater(
        b.save(
          const StreamInfoEdit(
            category: StreamCategory(id: '44', name: 'Trailers'),
          ),
        ),
        throwsA(
          isA<StreamToolException>()
              .having((e) => e.kind, 'kind', StreamToolFailure.invalid)
              .having((e) => e.detail, 'detail', contains('category ID')),
        ),
      );
    });

    test('categories: the device\'s region and language, 1 call', () async {
      answers['GET /youtube/v3/videoCategories'] = [
        http.Response(
          json.encode({
            'items': [
              {
                'id': '20',
                'snippet': {'title': 'Spiele', 'assignable': true},
              },
            ],
          }),
          200,
        ),
      ];
      final categories = await backend().listCategories();
      expect(categories.single.name, 'Spiele');
      final call = requests.single;
      expect(call.url.queryParameters['regionCode'], 'DE');
      expect(call.url.queryParameters['hl'], 'de');
      expect(call.headers['Authorization'], 'Bearer access-1');
    });

    test(
      'categories: a refused region / language (400) or an empty list '
      'asks once more for the US list in YouTube\'s default language',
      () async {
        final ok = http.Response(
          json.encode({
            'items': [
              {
                'id': '20',
                'snippet': {'title': 'Gaming', 'assignable': true},
              },
            ],
          }),
          200,
        );
        answers['GET /youtube/v3/videoCategories'] = [
          googleError(400, 'invalidRegionCode', 'bad region'),
          ok,
        ];
        expect((await backend().listCategories()).single.name, 'Gaming');
        expect(requests.map((r) => r.url.queryParameters), [
          {'part': 'snippet', 'regionCode': 'DE', 'hl': 'de'},
          {'part': 'snippet', 'regionCode': 'US'},
        ]);

        requests.clear();
        answers['GET /youtube/v3/videoCategories'] = [
          http.Response('{"items": []}', 200),
          ok,
        ];
        expect((await backend().listCategories()).single.name, 'Gaming');
        expect(requests, hasLength(2));
      },
    );

    test('categories: no country on the device is US + its language; the '
        'US default list failing is the failure (no loop); quota is '
        'quota', () async {
      locale = const Locale('en');
      answers['GET /youtube/v3/videoCategories'] = [
        http.Response('{"items": []}', 200),
      ];
      expect(await backend().listCategories(), isEmpty);
      expect(requests.map((r) => r.url.queryParameters), [
        {'part': 'snippet', 'regionCode': 'US', 'hl': 'en'},
        {'part': 'snippet', 'regionCode': 'US'},
      ]);

      requests.clear();
      answers['GET /youtube/v3/videoCategories'] = [
        googleError(403, 'quotaExceeded', 'quota'),
      ];
      await expectLater(
        backend().listCategories(),
        throwsA(
          isA<StreamToolException>().having(
            (e) => e.kind,
            'kind',
            StreamToolFailure.quotaExceeded,
          ),
        ),
      );
      expect(requests, hasLength(1), reason: 'only a 400 / empty retries');
    });
  });
}
