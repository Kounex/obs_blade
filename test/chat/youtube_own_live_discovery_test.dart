import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obs_blade/models/youtube_auth.dart';
import 'package:obs_blade/stores/views/youtube_chat.dart';
import 'package:obs_blade/types/classes/youtube/youtube_chat_message.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/utils/youtube/youtube_auth_service.dart';
import 'package:obs_blade/utils/youtube/youtube_live_broadcast.dart';
import 'package:obs_blade/utils/youtube/youtube_live_chat_service.dart';
import 'package:obs_blade/utils/youtube/youtube_quota_meter.dart';

import '../persistence/support/hive_test_harness.dart';
import 'support/fake_youtube_services.dart';

/// C1 (2026-11-30): the signed-in "You" entry finds its live stream with
/// `liveBroadcasts.list` (developers.google.com/youtube/v3/live/docs/
/// liveBroadcasts/list, checked 2026-11-30) instead of the `/live` page.

/// A Google error answer as the Data API sends it (`error.errors[0]
/// .reason`; `liveBroadcasts.list`'s documented 403 is error type
/// `insufficientPermissions` with detail `liveStreamingNotEnabled` /
/// `insufficientLivePermissions`)
http.Response googleError(int status, String reason, String message) =>
    http.Response(
      json.encode({
        'error': {
          'code': status,
          'message': message,
          'errors': [
            {
              'message': message,
              'domain': 'youtube.liveBroadcast',
              'reason': reason,
            },
          ],
          'status': status == 401 ? 'UNAUTHENTICATED' : 'PERMISSION_DENIED',
        },
      }),
      status,
    );

/// What the real service throws for that answer
YouTubeApiException errorFor(int status, String reason, String message) =>
    YouTubeLiveChatService.errorFor(
      googleError(status, reason, message),
      'Checking your live broadcasts',
    );

Map<String, Object?> broadcastJson(
  String id, {
  String status = 'live',
  String privacy = 'public',
  String? start = '2026-11-30T18:00:00Z',
  String? end,
}) => {
  'kind': 'youtube#liveBroadcast',
  'etag': 'etag-$id',
  'id': id,
  'snippet': {
    'publishedAt': '2026-11-30T17:00:00Z',
    'channelId': 'UCownchannel000000000000',
    'title': 'Stream $id',
    'scheduledStartTime': '2026-11-30T18:00:00Z',
    'actualStartTime': ?start,
    'actualEndTime': ?end,
    'isDefaultBroadcast': false,
    'liveChatId': 'chat-$id',
  },
  'status': {
    'lifeCycleStatus': status,
    'privacyStatus': privacy,
    'recordingStatus': 'recording',
  },
};

YouTubeLiveChatPage _page(List<String> ids) => YouTubeLiveChatPage(
  messages: [
    for (final id in ids)
      YouTubeChatMessage(
        id: id,
        snippet: YouTubeChatMessageSnippet(
          type: YouTubeChatMessageType.textMessage,
          publishedAt: DateTime.utc(2026, 11, 30, 18, 5),
          authorChannelId: 'chan-1',
          displayMessage: 'text $id',
          textMessageDetails: YouTubeTextMessageDetails(
            messageText: 'text $id',
          ),
        ),
        authorDetails: const YouTubeChatAuthorDetails(
          channelId: 'chan-1',
          displayName: 'User',
        ),
      ),
  ],
  nextPageToken: 't1',
  pollingIntervalMillis: 1000,
);

Future<void> until(bool Function() condition) async {
  for (var i = 0; i < 1000 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

void main() {
  group('listActiveBroadcasts (service)', () {
    test('asks for the authorized channel\'s active broadcasts of every '
        'type, with the token, no API key, no `mine`', () async {
      late http.BaseRequest seen;
      final service = YouTubeLiveChatService(
        client: MockClient((request) async {
          seen = request;
          return http.Response(
            json.encode({
              'kind': 'youtube#liveBroadcastListResponse',
              'items': [
                broadcastJson('vid-live-001'),
                broadcastJson('vid-test-002', status: 'testing', start: null),
              ],
            }),
            200,
          );
        }),
      );

      final broadcasts = await service.listActiveBroadcasts(
        accessToken: 'token-1',
      );

      expect(seen.url.path, '/youtube/v3/liveBroadcasts');
      expect(seen.url.queryParameters, {
        'part': 'id,snippet,status',
        'broadcastStatus': 'active',
        'broadcastType': 'all',
        'maxResults': '50',
      });
      expect(seen.headers['Authorization'], 'Bearer token-1');
      expect(broadcasts.map((b) => b.id), ['vid-live-001', 'vid-test-002']);
      final live = broadcasts.first;
      expect(live.lifeCycleStatus, 'live');
      expect(live.privacyStatus, 'public');
      expect(live.liveChatId, 'chat-vid-live-001');
      expect(live.channelId, 'UCownchannel000000000000');
      expect(live.actualStartTime, DateTime.utc(2026, 11, 30, 18));
      expect(live.actualEndTime, isNull);
      expect(broadcasts[1].actualStartTime, isNull);
    });

    test(
      'nothing on air: an answer without `items` is an empty list',
      () async {
        final service = YouTubeLiveChatService(
          client: MockClient(
            (request) async => http.Response(
              json.encode({'kind': 'youtube#liveBroadcastListResponse'}),
              200,
            ),
          ),
        );

        expect(await service.listActiveBroadcasts(accessToken: 't'), isEmpty);
      },
    );

    test('items without an id are skipped', () async {
      final service = YouTubeLiveChatService(
        client: MockClient(
          (request) async => http.Response(
            json.encode({
              'items': [
                {'snippet': {}},
                broadcastJson('vid-live-001'),
              ],
            }),
            200,
          ),
        ),
      );

      final broadcasts = await service.listActiveBroadcasts(accessToken: 't');
      expect(broadcasts.map((b) => b.id), ['vid-live-001']);
    });

    final errors = <String, (http.Response, Matcher)>{
      '401 (token rejected)': (
        googleError(401, 'authError', 'Invalid Credentials'),
        isA<YouTubeForbiddenException>().having(
          (e) => e.statusCode,
          'statusCode',
          401,
        ),
      ),
      '403 quotaExceeded': (
        googleError(403, 'quotaExceeded', 'quota'),
        isA<YouTubeQuotaExceededException>(),
      ),
      '403 liveStreamingNotEnabled': (
        googleError(
          403,
          'liveStreamingNotEnabled',
          'The user is not enabled for live streaming.',
        ),
        isA<YouTubeLiveStreamingNotEnabledException>(),
      ),
      '403 insufficientLivePermissions': (
        googleError(
          403,
          'insufficientLivePermissions',
          'Request not authorized',
        ),
        isA<YouTubeForbiddenException>()
            .having((e) => e.reason, 'reason', 'insufficientLivePermissions')
            .having(
              (e) => e,
              'not "not enabled"',
              isNot(isA<YouTubeLiveStreamingNotEnabledException>()),
            ),
      ),
    };
    for (final MapEntry(key: name, value: (response, matcher))
        in errors.entries) {
      test('maps $name', () async {
        final service = YouTubeLiveChatService(
          client: MockClient((request) async => response),
        );
        await expectLater(
          service.listActiveBroadcasts(accessToken: 't'),
          throwsA(matcher),
        );
      });
    }

    test('the quota meter counts it at 1 unit', () async {
      YouTubeQuotaMeter.reset();
      addTearDown(YouTubeQuotaMeter.reset);
      final service = YouTubeLiveChatService(
        client: YouTubeMeteredClient(
          MockClient(
            (request) async => http.Response(json.encode({'items': []}), 200),
          ),
        ),
      );

      await service.listActiveBroadcasts(accessToken: 't');

      expect(YouTubeQuotaMeter.summary(), contains('liveBroadcasts.list 1×1'));
    });
  });

  group('pickOwnLiveBroadcast', () {
    test('no broadcast: nothing live', () {
      expect(pickOwnLiveBroadcast(const []), isNull);
    });

    test('one live broadcast', () {
      expect(pickOwnLiveBroadcast([fakeBroadcast('vid-a')])?.id, 'vid-a');
    });

    test('two live: the most recently started wins, whatever the order', () {
      final picked = pickOwnLiveBroadcast([
        fakeBroadcast('vid-new', startedAt: DateTime.utc(2026, 11, 30, 19)),
        fakeBroadcast('vid-old', startedAt: DateTime.utc(2026, 11, 30, 17)),
        fakeBroadcast('vid-mid', startedAt: DateTime.utc(2026, 11, 30, 18)),
      ]);
      expect(picked?.id, 'vid-new');
    });

    test('the chat that just ended is skipped - the other live one wins', () {
      final picked = pickOwnLiveBroadcast([
        fakeBroadcast('vid-new', startedAt: DateTime.utc(2026, 11, 30, 19)),
        fakeBroadcast('vid-old', startedAt: DateTime.utc(2026, 11, 30, 17)),
      ], skipVideoId: 'vid-new');
      expect(picked?.id, 'vid-old');
    });

    for (final (name, broadcast) in [
      (
        'testing (only the owner sees it)',
        fakeBroadcast('t', status: 'testing'),
      ),
      ('liveStarting', fakeBroadcast('s', status: 'liveStarting')),
      ('ready (scheduled / persistent)', fakeBroadcast('r', status: 'ready')),
      (
        'complete',
        fakeBroadcast(
          'c',
          status: 'complete',
          startedAt: DateTime.utc(2026, 11, 30, 17),
          endedAt: DateTime.utc(2026, 11, 30, 18),
        ),
      ),
      ('private', fakeBroadcast('p', privacy: 'private')),
    ]) {
      test('$name: not on air for viewers', () {
        expect(pickOwnLiveBroadcast([broadcast]), isNull);
      });
    }

    test('an unlisted live broadcast counts', () {
      expect(
        pickOwnLiveBroadcast([fakeBroadcast('u', privacy: 'unlisted')])?.id,
        'u',
      );
    });
  });

  group('the "You" entry in the store', () {
    const ownId = 'UCownchannel000000000000';
    late Directory tempDir;
    late HiveTestHarness harness;
    late FakeYouTubeAuthService authService;
    late FakeYouTubeLiveChatService chatService;
    late FakeYouTubeLiveResolver resolver;
    late DateTime now;
    late YouTubeChatStore store;
    var storeCreated = false;

    Box settingsBox() => Hive.box(HiveKeys.Settings.name);
    Box<YouTubeAuth> authBox() =>
        Hive.box<YouTubeAuth>(HiveKeys.YouTubeAuth.name);

    YouTubeChatStore newStore() {
      storeCreated = true;
      return YouTubeChatStore(
        authService: authService,
        chatService: chatService,
        liveResolver: resolver,
        sleep: (duration) => Future<void>.delayed(Duration.zero),
        isProResolver: () => true,
        chatHistoryResolver: () => null,
        now: () => now,
      );
    }

    Future<void> seedAuth({String? channelId = ownId}) => authBox().put(
      YouTubeAuth.kBoxKey,
      YouTubeAuth(
        accessToken: 'access-1',
        refreshToken: 'refresh-1',
        expiresAtMs: DateTime.now().millisecondsSinceEpoch + 3600 * 1000,
        scopes: kYouTubeChatScopes,
        channelTitle: 'My Channel',
        channelId: channelId,
      ),
    );

    /// Signed in with a channel, an added channel next to "You" (which
    /// leads the list and is selected at start)
    Future<void> startSignedIn({String? channelId = ownId}) async {
      settingsBox().put(SettingsKeys.YouTubeApiKey.name, 'api-key');
      settingsBox().put(SettingsKeys.YouTubeUsernames.name, {
        'Friend': '@Friend',
      });
      await seedAuth(channelId: channelId);
      store = newStore();
      await store.init();
    }

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('youtube_own_live_test');
      harness = HiveTestHarness(tempDir);
      await harness.init();
      await Hive.openBox<YouTubeAuth>(HiveKeys.YouTubeAuth.name);
      await Hive.openBox(HiveKeys.Settings.name);
      authService = FakeYouTubeAuthService();
      chatService = FakeYouTubeLiveChatService();
      resolver = FakeYouTubeLiveResolver();
      now = DateTime.utc(2026, 11, 30, 18, 30);
      storeCreated = false;
    });

    tearDown(() async {
      if (storeCreated) await store.dispose();
      await harness.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('no broadcast: offline, waiting for the next stream - no `/live` '
        'page read for the own channel', () async {
      await startSignedIn();
      await until(() => store.awaitingLiveStream);

      expect(store.selectedChannelLabel, kYouTubeOwnChannelLabel);
      expect(store.chatConnection, YouTubeChatConnectionState.offline);
      expect(store.chatError, isNull);
      expect(store.ownLiveStreamingNotEnabled, isFalse);
      expect(chatService.broadcastTokens.first, 'access-1');
      expect(resolver.calls, isEmpty);
      expect(chatService.resolveCalls, 0, reason: 'no videos.list unit');
    });

    test('one live: connects to it (videos.list for the active chat + '
        'viewers)', () async {
      chatService.broadcastAnswers = [
        [fakeBroadcast('vid-live-001')],
      ];
      chatService.liveChatIds['vid-live-001'] = 'chat-1';
      chatService.pollResponses.add(_page(['m1']));
      await startSignedIn();
      await until(
        () => store.chatConnection == YouTubeChatConnectionState.connected,
      );

      expect(store.selectedLiveVideoId, 'vid-live-001');
      expect(store.messages.map((m) => m.id), ['m1']);
      expect(chatService.broadcastCalls, 1);
      expect(chatService.resolveCalls, 1);
      expect(resolver.calls, isEmpty);
    });

    test('two live: the most recently started one', () async {
      chatService.broadcastAnswers = [
        [
          fakeBroadcast('vid-old', startedAt: DateTime.utc(2026, 11, 30, 17)),
          fakeBroadcast('vid-new', startedAt: DateTime.utc(2026, 11, 30, 18)),
        ],
      ];
      chatService.liveChatIds['vid-new'] = 'chat-new';
      chatService.liveChatIds['vid-old'] = 'chat-old';
      chatService.pollResponses.add(_page(['m1']));
      await startSignedIn();
      await until(
        () => store.chatConnection == YouTubeChatConnectionState.connected,
      );

      expect(store.selectedLiveVideoId, 'vid-new');
    });

    test('a testing-only broadcast: not live yet', () async {
      chatService.broadcastAnswers = [
        [fakeBroadcast('vid-test', status: 'testing')],
      ];
      chatService.liveChatIds['vid-test'] = 'chat-test';
      await startSignedIn();
      await until(() => store.awaitingLiveStream);

      expect(store.chatConnection, YouTubeChatConnectionState.offline);
      expect(chatService.resolveCalls, 0);
    });

    test('goes live while waiting: the next check attaches', () async {
      chatService.broadcastAnswers = [
        const <YouTubeLiveBroadcast>[],
        [fakeBroadcast('vid-live-001')],
      ];
      chatService.liveChatIds['vid-live-001'] = 'chat-1';
      chatService.pollResponses.add(_page(['m1']));
      await startSignedIn();
      await until(
        () => store.chatConnection == YouTubeChatConnectionState.connected,
      );

      expect(chatService.broadcastCalls, 2);
      expect(store.selectedLiveVideoId, 'vid-live-001');
    });

    test(
      '401: the token is refreshed once and the lookup asked again',
      () async {
        authService.refreshedAccessToken = 'access-2';
        chatService.broadcastAnswers = [
          errorFor(401, 'authError', 'Invalid Credentials'),
          [fakeBroadcast('vid-live-001')],
        ];
        chatService.liveChatIds['vid-live-001'] = 'chat-1';
        chatService.pollResponses.add(_page(['m1']));
        await startSignedIn();
        await until(
          () => store.chatConnection == YouTubeChatConnectionState.connected,
        );

        expect(authService.refreshCalls, 1);
        expect(chatService.broadcastTokens.take(2), ['access-1', 'access-2']);
        expect(store.authState, YouTubeAuthState.signedIn);
      },
    );

    test('401 and a dead refresh grant: the session ends, "You" goes, the '
        'added channel reads on', () async {
      authService.failRefreshWith = const YouTubeAuthException(
        'invalid_grant',
        statusCode: 400,
      );
      chatService.broadcastAnswers = [
        errorFor(401, 'authError', 'Invalid Credentials'),
      ];
      await startSignedIn();
      await until(() => store.authState == YouTubeAuthState.signedOut);
      await until(() => store.selectedChannelLabel == 'Friend');

      expect(store.ownChannel, isNull);
      expect(chatService.broadcastCalls, 1);
      await until(() => resolver.calls.isNotEmpty);
      expect(resolver.calls.first, '@Friend');
    });

    test('403 quotaExceeded: the chat stops until the daily reset', () async {
      chatService.broadcastAnswers = [errorFor(403, 'quotaExceeded', 'quota')];
      await startSignedIn();
      await until(() => store.chatQuotaExhausted);

      expect(store.chatConnection, YouTubeChatConnectionState.error);
      expect(store.chatError, contains('quota used up'));
      expect(store.quotaResetAt, isNotNull);
    });

    test('403 liveStreamingNotEnabled: "can\'t go live yet", asked again '
        'only after 10 min or on "Check now"', () async {
      chatService.broadcastAnswers = [
        errorFor(
          403,
          'liveStreamingNotEnabled',
          'The user is not enabled for live streaming.',
        ),
      ];
      await startSignedIn();
      await until(() => store.ownLiveStreamingNotEnabled);
      await until(() => store.awaitingLiveStream);

      /// Several recheck passes go by (instant sleeps) - none asks again
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(chatService.broadcastCalls, 1);
      expect(store.chatConnection, YouTubeChatConnectionState.offline);
      expect(store.chatError, isNull);

      store.recheckLiveNow();
      await until(() => chatService.broadcastCalls == 2);
      expect(chatService.broadcastCalls, 2);

      now = now.add(kYouTubeOwnLiveRefusedRecheck);
      await until(() => chatService.broadcastCalls == 3);
      expect(chatService.broadcastCalls, 3);
    });

    test(
      '403 insufficientLivePermissions: says so, held like the above',
      () async {
        chatService.broadcastAnswers = [
          errorFor(
            403,
            'insufficientLivePermissions',
            'Request not authorized',
          ),
        ];
        await startSignedIn();
        await until(() => store.chatError != null);
        await until(() => store.awaitingLiveStream);
        for (var i = 0; i < 20; i++) {
          await Future<void>.delayed(Duration.zero);
        }

        expect(store.chatError, contains('signing in again may help'));
        expect(store.ownLiveStreamingNotEnabled, isFalse);
        expect(chatService.broadcastCalls, 1);
        expect(resolver.calls, isEmpty, reason: 'no `/live` fallback');
      },
    );

    test('no answer (offline): "Couldn\'t check", retried on the recheck '
        'schedule', () async {
      chatService.broadcastAnswers = [
        const SocketException('no network'),
        const <YouTubeLiveBroadcast>[],
      ];
      await startSignedIn();
      await until(() => chatService.broadcastCalls >= 2);

      expect(resolver.calls, isEmpty);
    });

    test('no answer: the reason shows while it waits', () async {
      chatService.broadcastAnswers = [const SocketException('no network')];
      await startSignedIn();
      await until(() => store.chatError != null);

      expect(store.chatError, 'Couldn\'t check whether the channel is live');
    });

    test('Brand Account owner signed in as the personal account (no '
        'channel): no "You", no liveBroadcasts call', () async {
      authService.noChannel = true;
      await startSignedIn(channelId: null);
      await until(() => store.signedInWithoutChannel);
      await until(() => resolver.calls.isNotEmpty);

      expect(store.ownChannel, isNull);
      expect(store.selectedChannelLabel, 'Friend');
      expect(chatService.broadcastCalls, 0);
    });

    test('signed out: added channels keep the `/live` read, nothing asks '
        'liveBroadcasts', () async {
      settingsBox().put(SettingsKeys.YouTubeApiKey.name, 'api-key');
      settingsBox().put(SettingsKeys.YouTubeUsernames.name, {
        'Friend': '@Friend',
      });
      store = newStore();
      await store.init();
      await until(() => resolver.calls.isNotEmpty);

      expect(store.ownChannel, isNull);
      expect(chatService.broadcastCalls, 0);
    });

    test('the picker\'s live preview asks liveBroadcasts for "You" (when '
        'not selected) and `/live` for the others', () async {
      chatService.broadcastAnswers = [
        [fakeBroadcast('vid-live-001')],
      ];
      chatService.liveChatIds['vid-live-001'] = 'chat-1';
      chatService.pollResponses.add(_page(['m1']));
      await startSignedIn();
      await until(
        () => store.chatConnection == YouTubeChatConnectionState.connected,
      );
      await store.selectChannel('Friend');
      final before = chatService.broadcastCalls;
      final resolverBefore = resolver.calls.length;

      await store.refreshChannelLivePreviews(force: true);

      expect(chatService.broadcastCalls, before + 1);
      expect(store.channelLivePreview[kYouTubeOwnChannelLabel], isTrue);
      expect(
        resolver.calls.skip(resolverBefore).where((c) => c == '@Friend'),
        isNotEmpty,
      );
      expect(resolver.calls, isNot(contains('channel/$ownId')));
    });
  });
}
