import 'package:mobx/mobx.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obs_blade/stores/views/youtube_emojis.dart';

import 'package:hive_ce/hive.dart';
import 'package:obs_blade/models/youtube_auth.dart';
import 'package:obs_blade/stores/views/chat_history.dart';
import 'package:obs_blade/stores/views/youtube_chat.dart';
import 'package:obs_blade/types/classes/youtube/youtube_chat_message.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/utils/youtube/youtube_live_resolver.dart';
import 'package:obs_blade/utils/youtube/youtube_auth_service.dart';
import 'package:obs_blade/utils/youtube/youtube_live_chat_service.dart';
import 'package:obs_blade/utils/youtube/youtube_live_chat_stream.dart';
import 'package:obs_blade/utils/youtube/youtube_quota_meter.dart';
import 'package:obs_blade/utils/youtube/youtube_stream_policy.dart';
import 'package:obs_blade/utils/youtube_target.dart';

import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/stream_chat.dart';
import '../persistence/support/hive_test_harness.dart';
import 'support/fake_youtube_services.dart';

YouTubeChatMessage ytMessage(
  String id, {
  String author = 'chan-1',
  String? text,
}) => YouTubeChatMessage(
  id: id,
  snippet: YouTubeChatMessageSnippet(
    type: YouTubeChatMessageType.textMessage,
    publishedAt: DateTime.utc(2026, 9, 3),
    authorChannelId: author,
    displayMessage: text ?? 'text $id',
    textMessageDetails: YouTubeTextMessageDetails(
      messageText: text ?? 'text $id',
    ),
  ),
  authorDetails: YouTubeChatAuthorDetails(
    channelId: author,
    displayName: 'User $author',
  ),
);

YouTubeChatMessage ytTombstone(String id) => YouTubeChatMessage(
  id: id,
  snippet: YouTubeChatMessageSnippet(
    type: YouTubeChatMessageType.tombstone,
    publishedAt: DateTime.utc(2026, 9, 3),
  ),
);

YouTubeChatMessage ytUserBanned(String bannedChannelId) => YouTubeChatMessage(
  id: 'ban-$bannedChannelId',
  snippet: YouTubeChatMessageSnippet(
    type: YouTubeChatMessageType.userBanned,
    publishedAt: DateTime.utc(2026, 9, 3),
    authorChannelId: 'mod-1',
    userBannedDetails: YouTubeUserBannedDetails(
      banType: 'permanent',
      bannedUserDetails: YouTubeBannedUserDetails(channelId: bannedChannelId),
    ),
  ),
);

YouTubeLiveChatPage page(
  List<YouTubeChatMessage> messages, {
  String? nextPageToken,
  int pollingIntervalMillis = 1000,
  DateTime? offlineAt,
}) => YouTubeLiveChatPage(
  messages: messages,
  nextPageToken: nextPageToken,
  pollingIntervalMillis: pollingIntervalMillis,
  offlineAt: offlineAt,
);

/// Waits until [condition] holds (the poll loop progresses on the event
/// loop — instant injected sleep) or ~1s passes.
Future<void> until(bool Function() condition) async {
  for (var i = 0; i < 1000 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

void main() {
  late Directory tempDir;
  late HiveTestHarness harness;
  late FakeYouTubeAuthService authService;
  late FakeYouTubeLiveChatService chatService;
  late List<Duration> sleepLog;

  /// Runs on every injected sleep — lets a test end a failure streak
  /// between retries.
  void Function()? onSleep;
  late YouTubeChatStore store;
  late ChatHistoryStore history;

  Box<YouTubeAuth> authBox() =>
      Hive.box<YouTubeAuth>(HiveKeys.YouTubeAuth.name);
  Box settingsBox() => Hive.box(HiveKeys.Settings.name);

  YouTubeChatStore newStore() => YouTubeChatStore(
    authService: authService,
    chatService: chatService,
    sleep: (duration) async {
      sleepLog.add(duration);
      onSleep?.call();
    },
    isProResolver: () => true,
    chatHistoryResolver: () => history,
  );

  /// Configured state: API key + two channels ('A' → video-a-001,
  /// 'B' → video-b-002).
  void configure() {
    settingsBox().put(SettingsKeys.YouTubeApiKey.name, 'api-key');
    settingsBox().put(SettingsKeys.YouTubeUsernames.name, <String, String>{
      'A': 'video-a-001',
      'B': 'https://www.youtube.com/watch?v=video-b-002',
    });
  }

  Future<void> seedAuth({List<String>? scopes}) => authBox().put(
    YouTubeAuth.kBoxKey,
    YouTubeAuth(
      accessToken: 'access-1',
      refreshToken: 'refresh-1',
      expiresAtMs: DateTime.now().millisecondsSinceEpoch + 3600 * 1000,
      scopes: scopes ?? kYouTubeChatScopes,
      channelTitle: 'My Channel',
    ),
  );

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('youtube_store_test');
    harness = HiveTestHarness(tempDir);
    await harness.init();
    await Hive.openBox<YouTubeAuth>(HiveKeys.YouTubeAuth.name);
    await Hive.openBox(HiveKeys.Settings.name);
    authService = FakeYouTubeAuthService();
    chatService = FakeYouTubeLiveChatService();
    sleepLog = <Duration>[];
    onSleep = null;
    history = ChatHistoryStore();
    store = newStore();
  });

  tearDown(() async {
    await store.dispose();
    await harness.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('nextYouTubeQuotaReset (midnight Pacific)', () {
    for (final (name, now, reset) in [
      (
        'summer afternoon PT -> next 07:00 UTC',
        DateTime.utc(2026, 7, 1, 20),
        DateTime.utc(2026, 7, 2, 7),
      ),
      (
        'winter -> 08:00 UTC',
        DateTime.utc(2026, 1, 15, 12),
        DateTime.utc(2026, 1, 16, 8),
      ),
      (
        'just before a summer reset -> the same day',
        DateTime.utc(2026, 7, 2, 6, 59),
        DateTime.utc(2026, 7, 2, 7),
      ),
      (
        'DST starts Sun 2026-03-08: that midnight is still PST',
        DateTime.utc(2026, 3, 7, 20),
        DateTime.utc(2026, 3, 8, 8),
      ),
      (
        'the day after DST start is PDT',
        DateTime.utc(2026, 3, 8, 20),
        DateTime.utc(2026, 3, 9, 7),
      ),
      (
        'DST ends Sun 2026-11-01: that midnight is still PDT',
        DateTime.utc(2026, 10, 31, 20),
        DateTime.utc(2026, 11, 1, 7),
      ),
      (
        'the day after DST end is PST',
        DateTime.utc(2026, 11, 1, 20),
        DateTime.utc(2026, 11, 2, 8),
      ),
    ]) {
      test(name, () => expect(nextYouTubeQuotaReset(now), reset));
    }
  });

  group('init', () {
    test(
      'unconfigured without an API key — even with a stored session',
      () async {
        await seedAuth();

        await store.init();

        expect(store.authState, YouTubeAuthState.unconfigured);
        expect(store.isConfigured, isFalse);
        expect(store.canRead, isFalse);
        expect(chatService.resolveCalls, 0);
      },
    );

    test('configured without a stored session → signed out', () async {
      configure();

      await store.init();

      expect(store.authState, YouTubeAuthState.signedOut);
      expect(store.isSignedIn, isFalse);
      expect(store.canWrite, isFalse);
    });

    test('stored session → signed in, channel title exposed', () async {
      configure();
      await seedAuth();

      await store.init();

      expect(store.authState, YouTubeAuthState.signedIn);
      expect(store.isSignedIn, isTrue);
      expect(store.canWrite, isTrue);
      expect(store.selfChannelTitle, 'My Channel');
    });

    test('an access token that expired after restore still allows '
        'writes (the write refreshes it)', () async {
      configure();
      await seedAuth();
      await store.init();

      authBox().get(YouTubeAuth.kBoxKey)!
        ..expiresAtMs = DateTime.now().millisecondsSinceEpoch - 1000
        ..save();

      expect(store.canWrite, isTrue);
    });

    test('dead refresh token (400) → wiped + signed out', () async {
      configure();
      await seedAuth();
      // Force a refresh on init: expire the stored access token.
      final auth = authBox().get(YouTubeAuth.kBoxKey)!;
      auth.expiresAtMs = DateTime.now().millisecondsSinceEpoch - 1000;
      await auth.save();
      authService.failRefreshWith = const YouTubeAuthException(
        'Token refresh failed (400)',
        statusCode: 400,
      );

      await store.init();

      expect(store.authState, YouTubeAuthState.signedOut);
      expect(store.authError, isNotNull);
      expect(authBox().get(YouTubeAuth.kBoxKey), isNull);
    });

    test('Add chat subscriptions with a dead refresh token sign out '
        'instead of failing', () async {
      configure();
      await seedAuth();
      await store.init();
      final auth = authBox().get(YouTubeAuth.kBoxKey)!;
      auth.expiresAtMs = DateTime.now().millisecondsSinceEpoch - 1000;
      await auth.save();
      authService.failRefreshWith = const YouTubeAuthException(
        'Token refresh failed (400)',
        statusCode: 400,
      );
      final search = FakeChannelSearchService();

      final subscriptions = await store.loadSubscriptions(search);

      expect(subscriptions, isEmpty);
      expect(search.subscriptionCalls, 0);
      expect(store.authState, YouTubeAuthState.signedOut);
      expect(authBox().get(YouTubeAuth.kBoxKey), isNull);
    });

    test('Add chat subscriptions: a transient failure keeps the session '
        'and rethrows for the retry row', () async {
      configure();
      await seedAuth();
      await store.init();
      final search = FakeChannelSearchService()
        ..subscriptionsThrows = const YouTubeApiException(
          'boom',
          statusCode: 503,
        );

      await expectLater(
        store.loadSubscriptions(search),
        throwsA(isA<YouTubeApiException>()),
      );
      expect(store.authState, YouTubeAuthState.signedIn);
    });

    test('dead refresh token still starts reading (API key only)', () async {
      configure();
      await seedAuth();
      authBox().get(YouTubeAuth.kBoxKey)!
        ..expiresAtMs = DateTime.now().millisecondsSinceEpoch - 1000
        ..save();
      authService.failRefreshWith = const YouTubeAuthException(
        'Token refresh failed (400)',
        statusCode: 400,
      );
      chatService.liveChatIds['video-a-001'] = 'chat-a';

      await store.init();
      await until(() => chatService.listCalls >= 1);

      expect(store.selectedChannelLabel, 'A');
      expect(chatService.listCalls, 1);
    });

    for (final (name, failure) in [
      (
        '5xx',
        const YouTubeAuthException(
          'Token refresh failed (503)',
          statusCode: 503,
        ),
      ),
      ('offline', const SocketException('Network is unreachable')),
    ]) {
      test(
        '$name refresh on a cold start keeps the session and reads',
        () async {
          configure();
          await seedAuth();
          authBox().get(YouTubeAuth.kBoxKey)!
            ..expiresAtMs = DateTime.now().millisecondsSinceEpoch - 1000
            ..save();
          authService.failRefreshWith = failure;
          chatService.liveChatIds['video-a-001'] = 'chat-a';

          await store.init();
          await until(() => chatService.listCalls >= 1);

          expect(store.authState, YouTubeAuthState.signedIn);
          expect(store.canWrite, isTrue);
          expect(authBox().get(YouTubeAuth.kBoxKey), isNotNull);
          expect(chatService.listCalls, 1);
        },
      );
    }
  });

  group('token refresh (single flight per session)', () {
    Future<YouTubeAuth> expireStoredToken() async {
      final auth = authBox().get(YouTubeAuth.kBoxKey)!;
      auth.expiresAtMs = DateTime.now().millisecondsSinceEpoch - 1000;
      await auth.save();
      return auth;
    }

    test('two callers during one refresh share it', () async {
      configure();
      await seedAuth();
      await store.init();
      await expireStoredToken();
      authService
        ..refreshCalls = 0
        ..refreshedAccessToken = 'access-2';
      final gate = authService.refreshGate = Completer<void>();

      final first = store.accessTokenForRead();
      final second = store.accessTokenForRead();
      await pumpEventQueue();
      gate.complete();

      expect(await first, 'access-2');
      expect(await second, 'access-2');
      expect(authService.refreshCalls, 1);
      expect(authBox().get(YouTubeAuth.kBoxKey)!.accessToken, 'access-2');
    });

    test('a dead refresh from a signed-out session leaves the new '
        'sign-in alone', () async {
      configure();
      await seedAuth();
      await store.init();
      await expireStoredToken();

      /// The old session's refresh is out and will answer 400.
      authService.failRefreshWith = const YouTubeAuthException(
        'Token refresh failed (400)',
        statusCode: 400,
      );
      final gate = authService.refreshGate = Completer<void>();
      final stale = store.loadSubscriptions(FakeChannelSearchService());
      await pumpEventQueue();

      authService
        ..refreshGate = null
        ..failRefreshWith = null;
      await store.logout();
      await store.startLogin();
      final fresh = authBox().get(YouTubeAuth.kBoxKey);
      expect(store.authState, YouTubeAuthState.signedIn);
      expect(fresh, isNotNull);

      gate.complete();
      try {
        await stale;
      } catch (_) {
        /// Before the fix the old 400 rethrew here; either way it's moot.
      }
      await pumpEventQueue();

      expect(store.authState, YouTubeAuthState.signedIn);
      expect(store.authError, isNull);
      expect(authBox().get(YouTubeAuth.kBoxKey), same(fresh));
    });

    test('a late refresh success from a signed-out session doesn\'t '
        'overwrite the new sign-in', () async {
      configure();
      await seedAuth();
      await store.init();
      await expireStoredToken();
      authService.refreshedAccessToken = 'access-old';
      final gate = authService.refreshGate = Completer<void>();
      final stale = store.accessTokenForRead();
      await pumpEventQueue();

      authService.refreshGate = null;
      await store.logout();
      await store.startLogin();
      final fresh = authBox().get(YouTubeAuth.kBoxKey)!;

      gate.complete();
      expect(await stale, isNull);
      await pumpEventQueue();

      expect(store.authState, YouTubeAuthState.signedIn);
      expect(authBox().get(YouTubeAuth.kBoxKey), same(fresh));
      expect(fresh.accessToken, 'access-1');
    });

    test('a new session does not join the old session\'s refresh', () async {
      configure();
      await seedAuth();
      await store.init();
      await expireStoredToken();
      authService.refreshCalls = 0;
      final gate = authService.refreshGate = Completer<void>();
      final stale = store.accessTokenForRead();
      await pumpEventQueue();

      /// A new session lands (also expired) while the old refresh is out.
      await authBox().put(
        YouTubeAuth.kBoxKey,
        YouTubeAuth(
          accessToken: 'access-new',
          refreshToken: 'refresh-2',
          expiresAtMs: 0,
          scopes: kYouTubeChatScopes,
        ),
      );
      authService
        ..refreshGate = null
        ..refreshedAccessToken = 'access-new-2';
      final fresh = await store.accessTokenForRead();

      expect(fresh, 'access-new-2');
      expect(authService.refreshCalls, 2);
      expect(authService.lastRefreshToken, 'refresh-2');

      gate.complete();
      expect(await stale, isNull);
      expect(authBox().get(YouTubeAuth.kBoxKey)!.accessToken, 'access-new-2');
    });
  });

  group('channels from settings', () {
    test('parses ids out of raw values, skips unparseable entries', () async {
      configure();
      settingsBox().put(SettingsKeys.YouTubeUsernames.name, <String, String>{
        'A': 'video-a-001',
        'B': 'https://www.youtube.com/watch?v=video-b-002',
        'broken': 'not a video id at all',
      });

      await store.init();

      expect(store.channels.map((c) => c.label), ['A', 'B']);
      expect(store.channels.map((c) => c.videoId), [
        'video-a-001',
        'video-b-002',
      ]);
    });
  });

  group('youTubePollDelay (quiet chat)', () {
    for (final (interval, quiet, expected) in [
      (1000, 0, 1000),
      (1000, 1, 1500),
      (1000, 2, 2250),
      (5000, 1, 7500),
      (5000, 2, 10000),
      (5000, 9, 10000),
      (2000, 30, 10000),
      (12000, 3, 12000),
    ]) {
      test('${interval}ms after $quiet empty page(s) → ${expected}ms', () {
        expect(
          youTubePollDelay(interval, quiet),
          Duration(milliseconds: expected),
        );
      });
    }
  });

  group('stream (streamList)', () {
    late DateTime clock;

    /// A store on a hand-moved clock (call lifetimes, the poll's retry)
    Future<void> clockedStore() async {
      clock = DateTime.utc(2026, 10, 19, 18);
      await store.dispose();
      store = YouTubeChatStore(
        authService: authService,
        chatService: chatService,
        sleep: (duration) async {
          sleepLog.add(duration);
          onSleep?.call();
        },
        isProResolver: () => true,
        chatHistoryResolver: () => history,
        now: () => clock,
      );
    }

    YouTubeChatMessage at(String id, DateTime publishedAt) =>
        ytMessage(id).copyWith.snippet(publishedAt: publishedAt);

    test('reads over the stream, no poll; connected once Google accepts '
        'the call, before any row', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      final call = FakeChatStream();
      chatService.streams.add(call);

      await store.init();
      await until(() => call.listened);
      expect(store.chatConnection, YouTubeChatConnectionState.connecting);
      call.open();
      expect(store.chatConnection, YouTubeChatConnectionState.connected);

      call.add(page([ytMessage('m1')], nextPageToken: 't1'));
      call.add(page([ytMessage('m2')], nextPageToken: 't2'));
      await until(() => store.messages.length == 2);

      expect(store.messages.map((m) => m.id), ['m1', 'm2']);
      expect(chatService.listCalls, 0);
      expect(chatService.streamCalls, 1);
    });

    test('a fresh call\'s history (sent before connecting) is dimmed, '
        'rows after it are not', () async {
      await clockedStore();
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      final call = FakeChatStream();
      chatService.streams.add(call);

      await store.init();
      await until(() => call.listened);
      call.open();
      call.add(
        page([
          at('old', clock.subtract(const Duration(minutes: 5))),
          at('new', clock.add(const Duration(seconds: 2))),
        ], nextPageToken: 't1'),
      );
      await until(() => store.messages.length == 2);

      expect(store.messages.map((m) => m.isHistorical), [true, false]);
    });

    test('the server closes a long call → reconnects at once from the last '
        'token, nothing re-dimmed', () async {
      await clockedStore();
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      final first = FakeChatStream();
      final second = FakeChatStream();
      chatService.streams.addAll([first, second]);

      await store.init();
      await until(() => first.listened);
      first.open();
      first.add(page([ytMessage('m1')], nextPageToken: 't1'));
      await until(() => store.messages.length == 1);
      clock = clock.add(const Duration(minutes: 20));
      await first.end();
      await until(() => second.listened);
      second.open();
      second.add(
        page([
          at('m2', clock.subtract(const Duration(minutes: 1))),
        ], nextPageToken: 't2'),
      );
      await until(() => store.messages.length == 2);

      expect(chatService.streamPageTokens, [null, 't1']);
      expect(sleepLog, isEmpty);
      expect(store.messages.last.isHistorical, isFalse);
      expect(store.chatConnection, YouTubeChatConnectionState.connected);
      expect(chatService.listCalls, 0);
    });

    test('a quiet chat: Google closes each call after ~10 s with nothing in '
        'it - the stream carries on, no poll, no "reconnecting"', () async {
      await clockedStore();
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      final calls = [for (var i = 0; i < 6; i++) FakeChatStream()];
      final next = FakeChatStream();
      chatService.streams.addAll([...calls, next]);

      await store.init();
      for (final call in calls) {
        await until(() => call.listened);
        clock = clock.add(const Duration(milliseconds: 10300));
        await call.end();
      }
      await until(() => next.listened);

      expect(chatService.streamCalls, 7);
      expect(chatService.listCalls, 0);
      expect(sleepLog, isEmpty);
      expect(store.chatConnection, YouTubeChatConnectionState.connected);
    });

    test('the viewer count refreshes across calls - each ends before the '
        'refresh interval', () async {
      clock = DateTime.utc(2026, 10, 19, 18);
      await store.dispose();
      store = YouTubeChatStore(
        authService: authService,
        chatService: chatService,
        sleep: (duration) async => sleepLog.add(duration),
        isProResolver: () => true,
        chatHistoryResolver: () => history,
        now: () => clock,
        viewerRefreshInterval: const Duration(milliseconds: 60),
      );
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.viewerCounts['video-a-001'] = 10;
      final calls = [for (var i = 0; i < 12; i++) FakeChatStream()];
      chatService.streams.addAll([...calls, FakeChatStream()]);

      await store.init();
      chatService.viewerCounts['video-a-001'] = 99;
      for (final call in calls) {
        await until(() => call.listened);
        clock = clock.add(const Duration(milliseconds: 10300));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await call.end();
      }

      expect(store.selectedChannelViewerCount, 99);
      expect(chatService.listCalls, 0);
    });

    test('calls that close within 5s three times → polls; tries the stream '
        'again 10 min later', () async {
      await clockedStore();
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      final calls = [FakeChatStream(), FakeChatStream(), FakeChatStream()];
      chatService.streams.addAll(calls);

      await store.init();
      for (final call in calls) {
        await until(() => call.listened);
        call.open();
        clock = clock.add(const Duration(seconds: 3));
        await call.end();
      }
      await until(() => chatService.listCalls >= 1);

      expect(chatService.streamCalls, 3);
      expect(sleepLog.take(2), [
        const Duration(seconds: 1),
        const Duration(seconds: 2),
      ]);

      /// Polling now (parked waiting for an answer); 10 min on, the next
      /// answer hands back to the stream
      clock = clock.add(kYouTubeStreamRetryAfter);
      final back = FakeChatStream();
      chatService.streams.add(back);
      chatService.pushPollResponse(page([ytMessage('p1')]));
      await until(() => back.listened);

      expect(chatService.streamCalls, 4);
      expect(store.messages.map((m) => m.id), ['p1']);
    });

    test(
      'calls that never open (no network) aren\'t billed: they back off '
      'with "reconnecting", then one poll checks, then the stream again',
      () async {
        await clockedStore();
        configure();
        chatService.liveChatIds['video-a-001'] = 'chat-a';
        final failing = [FakeChatStream(), FakeChatStream(), FakeChatStream()];
        final good = FakeChatStream();
        chatService.streams.addAll([...failing, good]);
        chatService.pollResponses.add(
          page([ytMessage('p1')], nextPageToken: 't1'),
        );

        await store.init();
        for (final (i, call) in failing.indexed) {
          await until(() => call.listened);
          await call.fail(
            const YouTubeStreamDroppedException('Lost the YouTube chat stream'),
          );
          if (i < failing.length - 1) {
            await until(() => sleepLog.length > i);
            expect(store.chatConnection, YouTubeChatConnectionState.connecting);
            expect(store.chatError, contains('reconnecting'));
          }
        }
        await until(() => good.listened);
        good.open();

        /// Backoffs, then the probe page's interval before the stream:
        /// sooner, a call with the poll's token answers PERMISSION_DENIED
        expect(sleepLog, [
          const Duration(seconds: 1),
          const Duration(seconds: 2),
          const Duration(seconds: 1),
        ]);
        expect(chatService.listCalls, 1);
        expect(chatService.streamPageTokens.last, 't1');
        expect(store.chatConnection, YouTubeChatConnectionState.connected);
        expect(store.chatError, isNull);
      },
    );

    test('the stream can\'t connect while the poll works (gRPC blocked) → '
        'polls for 10 min', () async {
      await clockedStore();
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      final failing = [for (var i = 0; i < 6; i++) FakeChatStream()];
      chatService.streams.addAll(failing);
      chatService.pollResponses.addAll([
        page([ytMessage('p1')], nextPageToken: 't1'),
        page([ytMessage('p2')], nextPageToken: 't2'),
      ]);

      await store.init();
      for (final call in failing) {
        await until(() => call.listened);
        await call.fail(
          const YouTubeStreamDroppedException('Lost the YouTube chat stream'),
        );
      }
      await until(() => chatService.listCalls >= 3);

      /// Probe poll, then the 10 min of polling (parked on the third)
      expect(chatService.streamCalls, 6);
      expect(store.messages.map((m) => m.id), ['p1', 'p2']);
      expect(store.chatConnection, YouTubeChatConnectionState.connected);
    });

    test('a long call that drops reconnects at once without flashing '
        '"reconnecting"', () async {
      await clockedStore();
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      final first = FakeChatStream();
      final second = FakeChatStream();
      chatService.streams.addAll([first, second]);
      await store.init();
      await until(() => first.listened);
      first.open();
      first.add(page([ytMessage('m1')], nextPageToken: 't1'));
      await until(() => store.messages.length == 1);
      final states = <YouTubeChatConnectionState>[];
      final dispose = reaction((_) => store.chatConnection, states.add);
      addTearDown(dispose.call);
      clock = clock.add(const Duration(minutes: 30));
      await first.fail(
        const YouTubeStreamDroppedException('YouTube chat stream: UNAVAILABLE'),
      );
      await until(() => second.listened);

      /// Never left connected (a flip would have been recorded)
      expect(states, isEmpty);
      expect(store.chatError, isNull);
      expect(sleepLog, isEmpty);
    });

    test('an answer only the poll can explain → polls at once (quota '
        'used up stops the chat as before)', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      final call = FakeChatStream();
      chatService.streams.add(call);
      chatService.pollResponses.add(
        const YouTubeQuotaExceededException('Listing chat failed'),
      );

      await store.init();
      await until(() => call.listened);
      await call.fail(
        const YouTubeStreamFallbackException(
          'YouTube chat stream: RESOURCE_EXHAUSTED',
        ),
      );
      await until(() => store.chatQuotaExhausted);

      expect(chatService.listCalls, 1);
      expect(store.chatError, contains('quota'));
    });

    test('FAILED_PRECONDITION (ended or disabled) asks the poll: '
        'liveChatEnded ends the chat', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      final call = FakeChatStream();
      chatService.streams.add(call);
      chatService.pollResponses.add(
        const YouTubeChatEndedException('Listing chat failed (403)'),
      );

      await store.init();
      await until(() => call.listened);
      call.open();
      await call.fail(
        const YouTubeChatEndedException('YouTube chat stream: ended'),
      );
      await until(
        () => store.chatConnection == YouTubeChatConnectionState.offline,
      );

      expect(chatService.listCalls, 1);
      expect(store.chatError, isNull);
    });

    test('FAILED_PRECONDITION for a disabled chat: the poll\'s 403 shows '
        'an error, Retry streams again (not taken as ended)', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      final call = FakeChatStream();
      final again = FakeChatStream();
      chatService.streams.addAll([call, again]);
      chatService.pollResponses.add(
        const YouTubeForbiddenException(
          'Listing chat failed (403: liveChatDisabled)',
          statusCode: 403,
        ),
      );

      await store.init();
      await until(() => call.listened);
      call.open();
      await call.fail(
        const YouTubeChatEndedException('YouTube chat stream: disabled'),
      );
      await until(
        () => store.chatConnection == YouTubeChatConnectionState.error,
      );

      store.connectChat();
      await until(() => again.listened);
      expect(chatService.streamCalls, 2);
    });

    for (final (name, finish) in [
      (
        'a chatEnded row',
        (FakeChatStream call) async => call.add(
          page([
            YouTubeChatMessage(
              id: 'end',
              snippet: YouTubeChatMessageSnippet(
                type: YouTubeChatMessageType.chatEnded,
                publishedAt: DateTime.utc(2026, 10, 19),
              ),
            ),
          ]),
        ),
      ),
      (
        'offlineAt',
        (FakeChatStream call) async =>
            call.add(page(const [], offlineAt: DateTime.utc(2026, 10, 19, 20))),
      ),
    ]) {
      test('$name on the stream → the chat ended, no poll', () async {
        configure();
        chatService.liveChatIds['video-a-001'] = 'chat-a';
        final call = FakeChatStream();
        chatService.streams.add(call);

        await store.init();
        await until(() => call.listened);
        call.open();
        await finish(call);
        await until(
          () => store.chatConnection == YouTubeChatConnectionState.offline,
        );

        expect(store.chatConnection, YouTubeChatConnectionState.offline);
        expect(chatService.listCalls, 0);
        expect(chatService.streamCalls, 1);
      });
    }

    test('switching channels closes the open call; switching back resumes '
        'from its token', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.liveChatIds['video-b-002'] = 'chat-b';
      final a = FakeChatStream();
      final b = FakeChatStream();
      final aAgain = FakeChatStream();
      chatService.streams.addAll([a, b, aAgain]);

      await store.init();
      await until(() => a.listened);
      a.open();
      a.add(page([ytMessage('a1')], nextPageToken: 'ta'));
      await until(() => store.messages.length == 1);

      await store.selectChannel('B');
      await until(() => b.listened);
      expect(a.cancelled, isTrue);

      await store.selectChannel('A');
      await until(() => aAgain.listened);
      expect(b.cancelled, isTrue);
      expect(chatService.streamPageTokens, [null, null, 'ta']);
    });

    test('back from the background: an open call is replaced by a new one '
        'from its token (the old socket may be dead)', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      final before = FakeChatStream();
      final after = FakeChatStream();
      chatService.streams.addAll([before, after]);

      await store.init();
      await until(() => before.listened);
      before.open();
      before.add(page([ytMessage('m1')], nextPageToken: 't1'));
      await until(() => store.messages.length == 1);

      store.reconnectAfterResume();
      await until(() => after.listened);

      expect(before.cancelled, isTrue);
      expect(chatService.streamPageTokens, [null, 't1']);
      expect(chatService.resolveCalls, 1);
    });

    test('a resume after two short calls isn\'t held to them: the next '
        'short call reconnects instead of polling', () async {
      await clockedStore();
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      final calls = [for (var i = 0; i < 4; i++) FakeChatStream()];
      chatService.streams.addAll(calls);

      await store.init();
      for (final call in calls.take(2)) {
        await until(() => call.listened);
        call.open();
        clock = clock.add(const Duration(seconds: 3));
        await call.end();
      }
      await until(() => calls[2].listened);
      calls[2].open();
      store.reconnectAfterResume();
      await until(() => calls[3].listened);
      calls[3].open();
      clock = clock.add(const Duration(seconds: 3));
      chatService.streams.add(FakeChatStream());
      await calls[3].end();
      await until(() => chatService.streamCalls >= 5);

      expect(chatService.listCalls, 0);
    });

    test('a resume without a real stay in the background (Control Center, '
        'Face ID) keeps the open call', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      final call = FakeChatStream();
      chatService.streams.add(call);

      await store.init();
      await until(() => call.listened);
      call.open();
      store.reconnectAfterResume(fromBackground: false);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(call.cancelled, isFalse);
      expect(chatService.streamCalls, 1);
    });

    test('the poll refusing a stream page token (400) starts over without '
        'it, once', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      final call = FakeChatStream();
      chatService.streams.add(call);
      chatService.pollResponses.addAll([
        const YouTubeApiException(
          'Listing chat failed (400: pageTokenInvalid)',
          statusCode: 400,
        ),
        page([ytMessage('m1'), ytMessage('m2')], nextPageToken: 'p1'),
      ]);

      await store.init();
      await until(() => call.listened);
      call.open();
      call.add(page([ytMessage('m1')], nextPageToken: 's1'));
      await until(() => store.messages.length == 1);
      await call.fail(
        const YouTubeStreamFallbackException('YouTube chat stream: x'),
      );
      await until(() => store.messages.length == 2);

      expect(chatService.listPageTokens.take(2), ['s1', null]);
      expect(store.messages.map((m) => m.id), ['m1', 'm2']);
      expect(store.chatConnection, YouTubeChatConnectionState.connected);
    });

    test('pausing (combined chat elsewhere) closes the call', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      final call = FakeChatStream();
      chatService.streams.add(call);

      await store.init();
      await until(() => call.listened);
      call.open();
      store.pausePolling();

      expect(call.cancelled, isTrue);
      expect(store.chatConnection, YouTubeChatConnectionState.idle);
    });

    test('a stopped chat writes its quota line now, not with the next '
        'session\'s first call', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      final call = FakeChatStream();
      chatService.streams.add(call);
      addTearDown(YouTubeQuotaMeter.reset);

      await store.init();
      await until(() => call.listened);
      call.open();
      YouTubeQuotaMeter.record('liveChatMessages.streamList', 5);
      store.pausePolling();

      expect(YouTubeQuotaMeter.summary(), isNull);
    });

    test('the poll banner stays across streamed pages until that poll\'s '
        'own row says closed', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      final call = FakeChatStream();
      chatService.streams.add(call);
      YouTubeChatMessage poll(String status) => YouTubeChatMessage(
        id: 'poll-1',
        snippet: YouTubeChatMessageSnippet(
          type: YouTubeChatMessageType.poll,
          publishedAt: DateTime.utc(2026, 10, 19),
          pollDetails: YouTubePollDetails(
            metadata: YouTubePollMetadata(
              questionText: 'Next?',
              status: status,
            ),
          ),
        ),
      );

      await store.init();
      await until(() => call.listened);
      call.open();
      call.add(page([poll('active')], nextPageToken: 't1'));
      await until(() => store.activePoll != null);
      call.add(page([ytMessage('m1')], nextPageToken: 't2'));
      await until(() => store.messages.any((m) => m.id == 'm1'));
      expect(store.activePoll?.id, 'poll-1');

      call.add(page([poll('closed')], nextPageToken: 't3'));
      await until(() => store.activePoll == null);
      expect(store.activePoll, isNull);
    });
  });

  group('polling (stream not served)', () {
    test('a quiet chat stretches the wait up to 10s; a page with rows '
        'snaps back to Google\'s interval', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.addAll([
        page(const [], nextPageToken: 't1', pollingIntervalMillis: 5000),
        page(const [], nextPageToken: 't2', pollingIntervalMillis: 5000),
        page(const [], nextPageToken: 't3', pollingIntervalMillis: 5000),
        page(
          [ytMessage('m1')],
          nextPageToken: 't4',
          pollingIntervalMillis: 5000,
        ),
      ]);

      await store.init();
      await until(() => chatService.listCalls >= 5);

      Matcher about(int millis) => inInclusiveRange(millis - 200, millis);
      expect(sleepLog.map((d) => d.inMilliseconds).toList(), [
        about(7500),
        about(10000),
        about(10000),
        about(5000),
      ]);
    });
  });

  group('polling', () {
    test('connectChat refuses to poll without the Pro entitlement', () async {
      configure();
      store.dispose();
      store = YouTubeChatStore(
        authService: authService,
        chatService: chatService,
        sleep: (duration) async {
          sleepLog.add(duration);
        },
        isProResolver: () => false,
      );

      await store.init();
      // Give a hypothetical poll loop a beat to (not) start.
      await Future<void>.delayed(Duration.zero);

      expect(chatService.resolveCalls, 0);
      expect(chatService.listCalls, 0);
      expect(store.chatConnection, isNot(YouTubeChatConnectionState.connected));
    });

    test('buffers messages across multiple poll pages, threading the page '
        'token', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.addAll([
        page([ytMessage('m1'), ytMessage('m2')], nextPageToken: 't1'),
        page([ytMessage('m3'), ytMessage('m4')]),
      ]);

      await store.init();
      await until(() => chatService.listCalls >= 3);

      expect(store.selectedChannelLabel, 'A');
      expect(store.chatConnection, YouTubeChatConnectionState.connected);
      expect(store.messages.map((m) => m.id), ['m1', 'm2', 'm3', 'm4']);
      expect(chatService.listPageTokens, [null, 't1', null]);
    });

    test('emojis: attaching reads the chat page once; an unknown code in a '
        'message waits for the 2-minute limit', () async {
      final pages = <Uri>[];
      final emojis = YouTubeEmojiStore(
        client: MockClient((request) async {
          pages.add(request.url);
          return http.Response('<html></html>', 200);
        }),
        persistence: MemoryYouTubeEmojiPersistence(),
      );
      GetIt.instance.registerSingleton<YouTubeEmojiStore>(emojis);
      addTearDown(() async {
        emojis.dispose();
        await GetIt.instance.reset();
      });
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.addAll([
        page([ytMessage('m1', text: 'gg :zz-test-only-medal:')]),
      ]);

      await store.init();
      await until(() => pages.isNotEmpty);
      expect(pages.single.queryParameters['v'], 'video-a-001');

      /// The unknown code's read is held by the per-stream limit
      await Future<void>.delayed(
        kYouTubeEmojiUnknownDebounce + const Duration(milliseconds: 100),
      );
      expect(pages, hasLength(1));
    });

    test('liveMessages skips the first (history) page', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.addAll([
        page([ytMessage('m1'), ytMessage('m2')], nextPageToken: 't1'),
        page([ytMessage('m3')]),
      ]);
      final live = <String>[];
      final sub = store.liveMessages.listen((m) => live.add(m.id));

      await store.init();
      await until(() => chatService.listCalls >= 3);
      await Future<void>.delayed(Duration.zero);

      expect(store.messages.map((m) => m.id), ['m1', 'm2', 'm3']);
      expect(live, ['m3']);
      await sub.cancel();
    });

    test('video without an active chat → offline, no error', () async {
      configure();
      // No liveChatIds entry → resolves null (not live).

      await store.init();
      await until(() => chatService.resolveCalls >= 1);
      await until(
        () => store.chatConnection == YouTubeChatConnectionState.offline,
      );

      expect(store.chatConnection, YouTubeChatConnectionState.offline);
      expect(store.chatError, isNull);
      expect(chatService.listCalls, 0);
    });

    test('chatEnded exception → offline, loop stops', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.add(
        const YouTubeChatEndedException('Listing chat failed'),
      );

      await store.init();
      await until(
        () => store.chatConnection == YouTubeChatConnectionState.offline,
      );

      expect(store.chatConnection, YouTubeChatConnectionState.offline);
      expect(store.chatError, isNull);
      expect(chatService.listCalls, 1);
    });

    test('quota exceeded → error + quota flag, polling stops', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.add(
        const YouTubeQuotaExceededException('Listing chat failed'),
      );

      await store.init();
      await until(() => store.chatQuotaExhausted);
      // Give a stopped loop the chance to misbehave.
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }

      expect(store.chatConnection, YouTubeChatConnectionState.error);
      expect(store.chatError, contains('quota'));
      expect(chatService.listCalls, 1);
    });

    test('quota used up → restarts on its own after the midnight-PT reset '
        '(resume past the reset), not before', () async {
      /// 2026-10-03 20:00 UTC = 13:00 PDT; next reset 2026-10-04 07:00 UTC
      var clock = DateTime.utc(2026, 10, 3, 20);
      await store.dispose();
      store = YouTubeChatStore(
        authService: authService,
        chatService: chatService,
        sleep: (duration) async => sleepLog.add(duration),
        isProResolver: () => true,
        now: () => clock,
      );
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.add(
        const YouTubeQuotaExceededException('Listing chat failed'),
      );

      await store.init();
      await until(() => store.chatQuotaExhausted);
      expect(
        store.quotaResetAt,
        DateTime.utc(2026, 10, 4, 7).add(kYouTubeQuotaResetGrace),
      );
      expect(store.chatError, contains('restarts on its own'));

      /// Before the reset: a resume leaves it stopped
      clock = DateTime.utc(2026, 10, 4, 6, 59);
      store.reconnectAfterResume();
      await until(() => chatService.listCalls > 1);
      expect(chatService.listCalls, 1);
      expect(store.chatQuotaExhausted, isTrue);

      /// Past the reset: the resume restarts the chat
      clock = DateTime.utc(2026, 10, 4, 7, 2);
      chatService.pollResponses.add(page([ytMessage('m1')]));
      store.reconnectAfterResume();
      await until(() => store.messages.isNotEmpty);
      expect(store.chatQuotaExhausted, isFalse);
      expect(store.quotaResetAt, isNull);
      expect(store.chatConnection, YouTubeChatConnectionState.connected);
    });

    test('rateLimitExceeded while resolving the chat retries, no quota '
        'stop', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.resolveThrows = const YouTubeRateLimitedException(
        'Resolving live chat failed (403)',
        statusCode: 403,
      );
      onSleep = () => chatService.resolveThrows = null;
      chatService.pollResponses.add(page([ytMessage('m1')]));

      await store.init();
      await until(() => store.messages.isNotEmpty);

      expect(store.chatQuotaExhausted, isFalse);
      expect(store.chatConnection, YouTubeChatConnectionState.connected);
      expect(chatService.resolveCalls, 2);
    });

    test('switching back within the poll interval waits out the rest '
        'before polling again', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.liveChatIds['video-b-002'] = 'chat-b';
      chatService.pollResponses.add(
        page(
          [ytMessage('m1')],
          nextPageToken: 't1',
          pollingIntervalMillis: 30000,
        ),
      );

      await store.init();
      await until(() => store.messages.isNotEmpty);
      await store.selectChannel('B');
      await until(() => chatService.isParked);
      sleepLog.clear();
      chatService.pushPollResponse(page(const []));
      await store.selectChannel('A');
      await until(() => chatService.listPageTokens.contains('t1'));

      /// The resumed cursor waited (most of) A's 30 s interval first
      expect(
        sleepLog.any((d) => d.inSeconds >= 25 && d.inSeconds <= 30),
        isTrue,
        reason: 'sleeps: $sleepLog',
      );
    });

    test('rate limited → doubles the wait, then recovers', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.addAll([
        const YouTubeRateLimitedException('Listing chat failed'),
        page([ytMessage('m1')], pollingIntervalMillis: 2000),
      ]);

      await store.init();
      await until(() => chatService.listCalls >= 3);

      expect(store.chatConnection, YouTubeChatConnectionState.connected);
      expect(store.messages.map((m) => m.id), ['m1']);
      // Default interval 5s → first backoff 10s; success resets it and
      // the page's own 2s interval drives the next wait (counted from
      // the answer).
      expect(sleepLog[0], const Duration(seconds: 10));
      expect(sleepLog[1].inMilliseconds, inInclusiveRange(1, 2000));
    });

    test('repeated rate limiting caps the backoff at 60s', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.addAll([
        const YouTubeRateLimitedException('x'),
        const YouTubeRateLimitedException('x'),
        const YouTubeRateLimitedException('x'),
        const YouTubeRateLimitedException('x'),
        page([ytMessage('m1')]),
      ]);

      await store.init();
      await until(() => chatService.listCalls >= 6);

      expect(sleepLog.take(4), [
        const Duration(seconds: 10),
        const Duration(seconds: 20),
        const Duration(seconds: 40),
        const Duration(seconds: 60),
      ]);
      // The post-success wait is the page's 1s interval, counted from
      // the answer (a page with rows - an empty one stretches it).
      expect(sleepLog[4].inMilliseconds, inInclusiveRange(0, 1000));
      expect(store.chatConnection, YouTubeChatConnectionState.connected);
    });

    for (final (name, failure) in [
      ('dropped socket', const SocketException('Connection reset by peer')),
      (
        '5xx',
        const YouTubeApiException('Listing chat failed (503)', statusCode: 503),
      ),
    ]) {
      test(
        '$name mid-poll → reconnecting, resumes on the same cursor',
        () async {
          configure();
          chatService.liveChatIds['video-a-001'] = 'chat-a';
          chatService.pollResponses.addAll([
            page([ytMessage('m1')], nextPageToken: 't1'),
            failure,
          ]);

          await store.init();
          await until(() => chatService.isParked);

          // Parked on the third call — the failed one retried in place.
          expect(chatService.listCalls, 3);
          expect(chatService.listPageTokens, [null, 't1', 't1']);
          expect(chatService.resolveCalls, 1);
          expect(store.chatConnection, YouTubeChatConnectionState.connecting);
          expect(store.chatError, contains('reconnecting'));

          chatService.pushPollResponse(page([ytMessage('m2')]));
          await until(
            () => store.chatConnection == YouTubeChatConnectionState.connected,
          );
          expect(store.chatError, isNull);
          expect(store.messages.map((m) => m.id), ['m1', 'm2']);
        },
      );
    }

    test('4xx mid-poll is definitive → error, polling stops', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.add(
        const YouTubeForbiddenException(
          'Listing chat failed (403)',
          statusCode: 403,
        ),
      );

      await store.init();
      await until(
        () => store.chatConnection == YouTubeChatConnectionState.error,
      );
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }

      expect(store.chatError, 'Lost connection to YouTube chat');
      expect(chatService.listCalls, 1);
    });

    test('offline resolve retries with backoff, then attaches', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.resolveThrows = const SocketException('offline');
      onSleep = () {
        if (sleepLog.length == 3) chatService.resolveThrows = null;
      };

      await store.init();
      await until(
        () =>
            store.chatConnection == YouTubeChatConnectionState.connected ||
            chatService.isParked,
      );

      expect(sleepLog.take(3), const [
        Duration(seconds: 2),
        Duration(seconds: 4),
        Duration(seconds: 8),
      ]);
      expect(chatService.resolveCalls, 4);
      expect(chatService.listCalls, 1);
    });

    test('4xx resolve is definitive → error, no retry', () async {
      configure();
      chatService.resolveThrows = const YouTubeForbiddenException(
        'Resolving live chat failed (400: API key not valid)',
        statusCode: 400,
      );

      await store.init();
      await until(
        () => store.chatConnection == YouTubeChatConnectionState.error,
      );
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }

      expect(chatService.resolveCalls, 1);
      expect(sleepLog, isEmpty);
    });
  });

  group('reconnectAfterResume', () {
    test('restarts a failed chat', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.add(
        const YouTubeForbiddenException('403', statusCode: 403),
      );
      await store.init();
      await until(
        () => store.chatConnection == YouTubeChatConnectionState.error,
      );

      store.reconnectAfterResume();
      await until(() => chatService.isParked);

      expect(chatService.listCalls, 2);
      expect(store.chatError, isNull);
    });

    test('leaves quota exhaustion and a paused poll alone', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.add(
        const YouTubeQuotaExceededException('quota'),
      );
      await store.init();
      await until(() => store.chatQuotaExhausted);

      store.reconnectAfterResume();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(chatService.listCalls, 1);

      store.connectChat();
      await until(() => chatService.isParked);
      store.pausePolling();
      store.reconnectAfterResume();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(store.pollingPaused, isTrue);
      expect(chatService.listCalls, 2);
    });

    test('a healthy chat is not restarted', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.add(page([ytMessage('m1')]));
      await store.init();
      await until(() => chatService.isParked);

      store.reconnectAfterResume();
      await Future<void>.delayed(const Duration(milliseconds: 5));

      expect(chatService.listCalls, 2);
      expect(chatService.resolveCalls, 1);
    });
  });

  group('channel switch', () {
    test('an entry added from the channel menu is shown; a cancelled '
        'dialog keeps the selection', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      await store.init();
      expect(store.selectedChannelLabel, 'A');

      store.showAddedChannel([for (final c in store.channels) c.label]);
      expect(store.selectedChannelLabel, 'A');

      final before = [for (final c in store.channels) c.label];
      await settingsBox()
          .put(SettingsKeys.YouTubeUsernames.name, <String, String>{
            'A': 'video-a-001',
            'B': 'https://www.youtube.com/watch?v=video-b-002',
            'NASA': '@NASA',
          });
      store.showAddedChannel(before);
      expect(store.selectedChannelLabel, 'NASA');
    });

    test(
      'removed and re-added label cannot resurrect its retired history',
      () async {
        configure();
        chatService.liveChatIds['video-a-001'] = 'chat-a';
        chatService.pollResponses.add(page([ytMessage('retired')]));
        await store.init();
        await until(() => store.messages.isNotEmpty);
        await settingsBox().put(
          SettingsKeys.YouTubeUsernames.name,
          <String, String>{},
        );
        store.reloadChannels();
        expect(store.selectedChannelLabel, isNull);
        expect(store.messages, isEmpty);
        await settingsBox().put(
          SettingsKeys.YouTubeUsernames.name,
          <String, String>{'A': 'video-a-001'},
        );
        store.reloadChannels();
        await store.selectChannel('A');
        expect(store.messages, isEmpty);
        await until(() => chatService.resolveCalls == 2);
        expect(chatService.resolveCalls, 2);
      },
    );

    for (final active in [true, false]) {
      test(
        'replacing a video invalidates its ${active ? 'active' : 'inactive'} buffer',
        () async {
          configure();
          await seedAuth();
          chatService.liveChatIds['video-a-001'] = 'chat-a';
          chatService.liveChatIds['video-b-002'] = 'chat-b';
          chatService.liveChatIds['video-c-003'] = 'chat-new';
          chatService.pollResponses.add(
            page([ytMessage('old-video')], nextPageToken: 'old-token'),
          );
          await store.init();
          await until(() => chatService.listCalls >= 2);
          if (!active) {
            await store.selectChannel('B');
            await until(() => chatService.listCalls >= 3);
          }
          final resolves = chatService.resolveCalls;
          final polls = chatService.listPageTokens.length;
          await settingsBox().put(
            SettingsKeys.YouTubeUsernames.name,
            <String, String>{'A': 'video-c-003', 'B': 'video-b-002'},
          );
          chatService.pollResponses.add(page([ytMessage('new-video')]));
          store.reloadChannels();
          if (!active) await store.selectChannel('A');
          await until(() => chatService.resolveCalls > resolves);
          expect(chatService.resolveCalls, resolves + 1);
          await until(() => store.messages.any((m) => m.id == 'new-video'));
          expect(store.messages.map((m) => m.id), ['new-video']);
          expect(chatService.listPageTokens[polls], isNull);
          expect(await store.sendChatMessage('New stream'), true);
          expect(chatService.lastInsertChatId, 'chat-new');
        },
      );
    }

    test('swaps buffers, resumes the buffered page token, persists the '
        'selection', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.liveChatIds['video-b-002'] = 'chat-b';
      chatService.pollResponses.add(
        page([ytMessage('a1')], nextPageToken: 'ta'),
      );

      await store.init();
      // A consumes page 1, then parks (call 2 threads token 'ta').
      await until(() => chatService.listCalls >= 2);
      expect(store.messages.map((m) => m.id), ['a1']);
      expect(chatService.listPageTokens, [null, 'ta']);

      await store.selectChannel('B');
      expect(store.messages, isEmpty);
      // B resolves its liveChatId and parks on its first poll.
      await until(() => chatService.listCalls >= 3);
      chatService.pushPollResponse(page([ytMessage('b1')]));
      await until(() => store.messages.any((m) => m.id == 'b1'));

      expect(store.messages.map((m) => m.id), ['b1']);
      expect(
        settingsBox().get(SettingsKeys.SelectedYouTubeNativeChannelId.name),
        'B',
      );
      // B parks again after consuming the page.
      await until(() => chatService.listCalls >= 4);

      // Back to A: buffered history restored, poll resumes from 'ta'
      // without re-resolving the liveChatId.
      final resolveCallsBefore = chatService.resolveCalls;
      await store.selectChannel('A');
      expect(store.messages.map((m) => m.id), ['a1']);
      await until(() => chatService.listCalls >= 5);
      expect(chatService.listPageTokens.last, 'ta');
      chatService.pushPollResponse(page([ytMessage('a2')]));
      await until(() => store.messages.any((m) => m.id == 'a2'));

      expect(store.messages.map((m) => m.id), ['a1', 'a2']);
      expect(chatService.resolveCalls, resolveCallsBefore);
      expect(
        settingsBox().get(SettingsKeys.SelectedYouTubeNativeChannelId.name),
        'A',
      );
    });

    test('a fresh store restores the persisted selection on init', () async {
      configure();
      settingsBox().put(SettingsKeys.SelectedYouTubeNativeChannelId.name, 'B');
      chatService.liveChatIds['video-b-002'] = 'chat-b';

      await store.init();
      await until(() => chatService.resolveCalls >= 1);

      expect(store.selectedChannelLabel, 'B');
    });
  });

  group('selectedChannelViewerCount', () {
    test(
      'picks up concurrentViewers resolved alongside the live chat id',
      () async {
        configure();
        chatService.liveChatIds['video-a-001'] = 'chat-a';
        chatService.viewerCounts['video-a-001'] = 42;
        chatService.pollResponses.add(page(const []));

        await store.init();
        await until(() => store.selectedChannelViewerCount != null);

        expect(store.selectedChannelViewerCount, 42);
      },
    );

    test('null when the video has no active chat (not live)', () async {
      configure();
      // No liveChatIds entry for video-a-001 → resolves to not-live.
      chatService.viewerCounts['video-a-001'] = 999;

      await store.init();
      await until(
        () => store.chatConnection == YouTubeChatConnectionState.offline,
      );

      expect(store.selectedChannelViewerCount, isNull);
    });

    test(
      'is restored from the buffer on switch-back, not re-resolved',
      () async {
        configure();
        chatService.liveChatIds['video-a-001'] = 'chat-a';
        chatService.viewerCounts['video-a-001'] = 10;
        chatService.liveChatIds['video-b-002'] = 'chat-b';
        chatService.viewerCounts['video-b-002'] = 20;
        chatService.pollResponses.add(page(const []));

        await store.init();
        await until(() => store.selectedChannelViewerCount == 10);

        await store.selectChannel('B');
        await until(() => store.selectedChannelViewerCount == 20);

        await store.selectChannel('A');
        expect(store.selectedChannelViewerCount, 10);
      },
    );
  });

  group('sendChatMessage', () {
    test('signed out → read-only no-op', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.add(page(const []));

      await store.init();
      await until(
        () => store.chatConnection == YouTubeChatConnectionState.connected,
      );

      expect(await store.sendChatMessage('hello'), isFalse);
      expect(chatService.insertCalls, 0);
    });

    test(
      'signed in + connected → inserts and appends optimistically',
      () async {
        configure();
        await seedAuth();
        chatService.liveChatIds['video-a-001'] = 'chat-a';
        chatService.pollResponses.add(page(const []));

        await store.init();
        await until(
          () => store.chatConnection == YouTubeChatConnectionState.connected,
        );

        expect(await store.sendChatMessage('hello'), isTrue);
        expect(chatService.insertCalls, 1);
        expect(chatService.lastInsertMessage, 'hello');
        expect(store.messages.last.displayText, 'hello');
        expect(store.sendChatError, isNull);
      },
    );

    test('own message in someone else\'s chat shows our name at once; '
        'YouTube\'s copy from the poll replaces it (badges)', () async {
      configure();
      await seedAuth();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.add(page(const []));

      await store.init();
      await until(
        () => store.chatConnection == YouTubeChatConnectionState.connected,
      );

      /// The insert answer has no authorDetails (like the real API)
      expect(await store.sendChatMessage('gg'), isTrue);
      final local = store.messages.last;
      expect(local.authorName, 'My Channel');
      expect(local.isOwner, isFalse);

      chatService.pushPollResponse(
        page([
          YouTubeChatMessage(
            id: local.id,
            snippet: local.snippet,
            authorDetails: const YouTubeChatAuthorDetails(
              channelId: 'self',
              displayName: 'Kounex',
              isChatModerator: true,
            ),
          ),
        ]),
      );
      await until(() => store.messages.last.authorName == 'Kounex');
      expect(store.messages.where((m) => m.id == local.id), hasLength(1));
      expect(store.messages.last.isModerator, isTrue);
    });

    test('not attached to a live chat → the refusal says why, and clears '
        'once the chat attaches', () async {
      configure();
      await seedAuth();
      // No liveChatIds entry → resolves null (not live).

      await store.init();
      await until(
        () => store.chatConnection == YouTubeChatConnectionState.offline,
      );

      expect(await store.sendChatMessage('hello'), isFalse);
      expect(chatService.insertCalls, 0);
      expect(store.sendChatError, contains('not connected'));

      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.add(page(const []));
      store.connectChat();
      await until(
        () => store.chatConnection == YouTubeChatConnectionState.connected,
      );
      expect(store.sendChatError, isNull);
    });

    test('API failure surfaces in sendChatError', () async {
      configure();
      await seedAuth();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.add(page(const []));
      chatService.insertThrows = const YouTubeForbiddenException(
        'Sending chat message failed (403)',
      );

      await store.init();
      await until(
        () => store.chatConnection == YouTubeChatConnectionState.connected,
      );

      expect(await store.sendChatMessage('hello'), isFalse);
      expect(store.sendChatError, contains('403'));
      expect(store.messages, isEmpty);
    });

    /// Checklist: a "Testing" OAuth app's refresh token dies after 7 days
    /// (Google answers 400 invalid_grant) - mid-session, the next write
    /// must end the session, not loop on "Could not send".
    test('a dead refresh token on send ends the session', () async {
      configure();
      await seedAuth();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.add(page(const []));
      await store.init();
      await until(
        () => store.chatConnection == YouTubeChatConnectionState.connected,
      );

      /// The access token runs out while the app stays open
      final auth = authBox().get(YouTubeAuth.kBoxKey)!;
      auth.expiresAtMs = 0;
      await auth.save();
      authService.failRefreshWith = const YouTubeAuthException(
        'Token refresh failed (400)',
        cause:
            '{"error": "invalid_grant", "error_description": "Token has '
            'been expired or revoked."}',
        statusCode: 400,
      );

      expect(await store.sendChatMessage('hello'), isFalse);
      expect(store.authState, YouTubeAuthState.signedOut);
      expect(store.authError, contains('sign in again'));
      expect(authBox().get(YouTubeAuth.kBoxKey), isNull);
    });

    test('a transient refresh failure on send keeps the session', () async {
      configure();
      await seedAuth();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.add(page(const []));
      await store.init();
      await until(
        () => store.chatConnection == YouTubeChatConnectionState.connected,
      );
      final auth = authBox().get(YouTubeAuth.kBoxKey)!;
      auth.expiresAtMs = 0;
      await auth.save();
      authService.failRefreshWith = const YouTubeAuthException(
        'Token refresh failed (503)',
        statusCode: 503,
      );

      expect(await store.sendChatMessage('hello'), isFalse);
      expect(store.authState, YouTubeAuthState.signedIn);
      expect(store.sendChatError, 'Could not send - try again');
    });

    test('a Data API 401 on a mod action is no "not a moderator"; the '
        'token is expired so the next write refreshes', () async {
      configure();
      await seedAuth();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.add(page([ytMessage('m1')]));
      await store.init();
      await until(() => store.messages.isNotEmpty);
      chatService.deleteThrows = const YouTubeForbiddenException(
        'Deleting chat message failed (401)',
        statusCode: 401,
      );

      expect(await store.deleteMessage('m1'), isFalse);
      expect(store.moderationForbidden, isFalse);
      expect(authBox().get(YouTubeAuth.kBoxKey)!.isExpired, isTrue);

      chatService.deleteThrows = const YouTubeForbiddenException(
        'Deleting chat message failed (403)',
        statusCode: 403,
      );
      expect(await store.deleteMessage('m1'), isFalse);
      expect(store.moderationForbidden, isTrue);
    });

    test('a Data API 401 without a refresh token ends the session', () async {
      configure();
      await seedAuth();
      final auth = authBox().get(YouTubeAuth.kBoxKey)!;
      auth.refreshToken = '';
      await auth.save();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.add(page([ytMessage('m1')]));
      await store.init();
      await until(() => store.messages.isNotEmpty);
      chatService.deleteThrows = const YouTubeForbiddenException(
        'Deleting chat message failed (401)',
        statusCode: 401,
      );

      expect(await store.deleteMessage('m1'), isFalse);
      expect(store.authState, YouTubeAuthState.signedOut);
    });

    test('signed in without a channel: nothing to write as', () async {
      configure();
      authService.noChannel = true;
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.add(page(const []));
      await store.startLogin();
      await until(
        () => store.chatConnection == YouTubeChatConnectionState.connected,
      );

      expect(store.isSignedIn, isTrue);
      expect(store.canWrite, isFalse);
      expect(
        store.accountDescription,
        'a Google account without a YouTube channel',
      );
      expect(await store.sendChatMessage('hello'), isFalse);
      expect(chatService.insertCalls, 0);
    });

    test('completed send stays in the original channel buffer', () async {
      configure();
      await seedAuth();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.liveChatIds['video-b-002'] = 'chat-b';
      chatService.pollResponses.add(page([ytMessage('a-before')]));
      await store.init();
      await until(
        () => store.chatConnection == YouTubeChatConnectionState.connected,
      );
      chatService.insertGate = Completer<YouTubeChatMessage>();
      final pending = store.sendChatMessage('For A');
      await until(() => chatService.insertCalls == 1);
      chatService.pollResponses.add(page([ytMessage('b-before')]));
      await store.selectChannel('B');
      await until(() => store.messages.any((m) => m.id == 'b-before'));
      chatService.insertGate!.complete(ytMessage('sent-a', text: 'For A'));
      expect(await pending, isTrue);
      expect(chatService.lastInsertChatId, 'chat-a');
      expect(store.messages.map((m) => m.id), ['b-before']);
      await store.selectChannel('A');
      expect(store.messages.map((m) => m.id), ['a-before', 'sent-a']);
    });

    test('late send failure does not become the next channel error', () async {
      configure();
      await seedAuth();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.add(page(const []));
      await store.init();
      await until(
        () => store.chatConnection == YouTubeChatConnectionState.connected,
      );
      chatService.insertGate = Completer<YouTubeChatMessage>();
      final pending = store.sendChatMessage('For A');
      await until(() => chatService.insertCalls == 1);
      await store.selectChannel('B');
      chatService.insertGate!.completeError(
        const YouTubeForbiddenException('Synthetic failure'),
      );
      expect(await pending, isFalse);
      expect(store.sendChatError, isNull);
      expect(store.sendingChat, isFalse);
    });

    for (final change in ['poll echo', 'video replacement', 'logout']) {
      test(
        'pending send handles $change without stale or duplicate rows',
        () async {
          configure();
          await seedAuth();
          chatService.liveChatIds['video-a-001'] = 'chat-a';
          chatService.pollResponses.add(page(const []));
          await store.init();
          await until(
            () => store.chatConnection == YouTubeChatConnectionState.connected,
          );
          chatService.insertGate = Completer<YouTubeChatMessage>();
          final pending = store.sendChatMessage('For A');
          await until(() => chatService.insertCalls == 1);
          if (change == 'poll echo') {
            store.messages.add(ytMessage('sent-a'));
          } else if (change == 'video replacement') {
            await settingsBox().put(
              SettingsKeys.YouTubeUsernames.name,
              <String, String>{'A': 'video-c-003'},
            );
            store.reloadChannels();
            expect(store.channels.single.videoId, 'video-c-003');
          } else {
            await store.logout();
          }
          chatService.insertGate!.complete(ytMessage('sent-a'));
          expect(await pending, isTrue);
          expect(
            store.messages.map((m) => m.id),
            change == 'poll echo' ? ['sent-a'] : isEmpty,
          );
        },
      );
    }
  });

  group('lifecycle', () {
    Future<void> connectWith(YouTubeChatMessage message) async {
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.add(page([message]));
      await store.init();
      await until(() => store.messages.any((m) => m.id == message.id));
    }

    test(
      'tombstone marks a buffered message; unknown ids are dropped',
      () async {
        configure();
        await connectWith(ytMessage('m1'));

        // Positive before: present, not tombstoned.
        expect(store.messages.single.id, 'm1');
        expect(store.messages.single.isTombstoned, isFalse);

        chatService.pushPollResponse(
          page([ytTombstone('m1'), ytTombstone('ghost')]),
        );
        await until(() => store.messages.single.isTombstoned);

        // Negative after: tombstoned, still present, ghost never appended.
        expect(store.messages.single.id, 'm1');
        expect(store.messages.single.isTombstoned, isTrue);
      },
    );

    test('userBanned purges only that author’s messages', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.add(
        page([
          ytMessage('m1', author: 'chan-1'),
          ytMessage('m2', author: 'chan-2'),
          ytMessage('m3', author: 'chan-1'),
        ]),
      );
      await store.init();
      await until(() => store.messages.length == 3);

      expect(store.messages.any((m) => m.isTombstoned), isFalse);

      chatService.pushPollResponse(page([ytUserBanned('chan-1')]));
      await until(() => store.messages.any((m) => m.isTombstoned));

      expect(
        store.messages.length,
        3,
        reason: 'the ban event itself is not appended as a row',
      );
      expect(store.messages[0].isTombstoned, isTrue);
      expect(store.messages[1].isTombstoned, isFalse);
      expect(store.messages[2].isTombstoned, isTrue);
    });

    test('userBanned reaches the author\'s session history', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.add(page([ytMessage('m1', author: 'chan-2')]));
      await store.init();
      await until(() => store.messages.length == 1);
      final label = store.selectedChannelLabel!;
      history.record(
        platform: ChatHistoryPlatform.youtube,
        channelKey: label,
        authorKey: 'chan-1',
        message: ytMessage('old', author: 'chan-1'),
      );

      chatService.pushPollResponse(page([ytUserBanned('chan-1')]));
      bool purged() => history
          .historyFor(
            platform: ChatHistoryPlatform.youtube,
            channelKey: label,
            authorKey: 'chan-1',
          )
          .single
          .tombstone
          .isDeleted;
      await until(purged);
      expect(purged(), isTrue);
    });

    test('a delete of a row already in the history marks that copy - from '
        'the poll and from the mod sheet', () async {
      configure();
      await seedAuth();
      await connectWith(ytMessage('m1'));
      final label = store.selectedChannelLabel!;
      for (final id in ['old-a', 'old-b']) {
        history.record(
          platform: ChatHistoryPlatform.youtube,
          channelKey: label,
          authorKey: 'chan-9',
          message: ytMessage(id, author: 'chan-9'),
        );
      }
      bool deleted(String id) => history
          .historyFor(
            platform: ChatHistoryPlatform.youtube,
            channelKey: label,
            authorKey: 'chan-9',
          )
          .firstWhere((e) => (e.message as YouTubeChatMessage).id == id)
          .tombstone
          .isDeleted;

      chatService.pushPollResponse(page([ytTombstone('old-a')]));
      await until(() => deleted('old-a'));
      expect(deleted('old-a'), isTrue);
      expect(deleted('old-b'), isFalse);

      expect(await store.deleteMessage('old-b'), isTrue);
      expect(deleted('old-b'), isTrue);
    });

    test(
      'locally-initiated delete + echoed tombstone does not double-apply',
      () async {
        configure();
        await seedAuth();
        await connectWith(ytMessage('m1'));

        expect(await store.deleteMessage('m1'), isTrue);
        expect(chatService.deletedMessageIds, ['m1']);
        expect(store.messages.single.isTombstoned, isTrue);

        // The poll echo of our own delete must land as a no-op.
        final callsBefore = chatService.listCalls;
        chatService.pushPollResponse(page([ytTombstone('m1')]));
        await until(() => chatService.listCalls > callsBefore);

        expect(store.messages.single.id, 'm1');
        expect(store.messages.single.isTombstoned, isTrue);
      },
    );

    test(
      'locally-initiated ban + echoed userBanned does not double-apply',
      () async {
        configure();
        await seedAuth();
        await connectWith(ytMessage('m1', author: 'chan-1'));

        expect(await store.banUser('chan-1', durationSeconds: 300), isTrue);
        expect(chatService.banCalls, [
          (channelId: 'chan-1', durationSeconds: 300),
        ]);
        expect(store.messages.single.isTombstoned, isTrue);

        final callsBefore = chatService.listCalls;
        chatService.pushPollResponse(page([ytUserBanned('chan-1')]));
        await until(() => chatService.listCalls > callsBefore);

        expect(store.messages.single.isTombstoned, isTrue);
      },
    );

    test('delete failure surfaces in moderationError', () async {
      configure();
      await seedAuth();
      await connectWith(ytMessage('m1'));
      chatService.deleteThrows = const YouTubeForbiddenException(
        'Deleting chat message failed (403)',
      );

      expect(await store.deleteMessage('m1'), isFalse);
      expect(store.moderationError, contains('403'));
      expect(store.messages.single.isTombstoned, isFalse);
    });

    test('bans list: own bans keep the ban id (liftable); echoes from '
        'other mods do not; unban drops the entry', () async {
      configure();
      await seedAuth();
      await connectWith(ytMessage('m1', author: 'chan-1'));

      chatService.banId = 'ban-own';
      expect(await store.banUser('chan-1', durationSeconds: 300), isTrue);
      expect(store.recentBans.single.banId, 'ban-own');
      expect(store.recentBans.single.isTimeout, isTrue);

      final callsBefore = chatService.listCalls;
      chatService.pushPollResponse(
        page([ytUserBanned('chan-1'), ytUserBanned('chan-9')]),
      );
      await until(() => chatService.listCalls > callsBefore);
      await until(() => store.recentBans.length == 2);

      expect(store.recentBans.first.userId, 'chan-9');
      expect(store.recentBans.first.banId, isNull);
      expect(store.recentBans.last.banId, 'ban-own');

      expect(await store.unbanUser('ban-own'), isTrue);
      expect(store.recentBans.map((b) => b.userId), ['chan-9']);
    });

    test('a 403 marks the action as forbidden', () async {
      configure();
      await seedAuth();
      await connectWith(ytMessage('m1'));
      chatService.deleteThrows = const YouTubeForbiddenException('403');

      expect(await store.deleteMessage('m1'), isFalse);
      expect(store.moderationForbidden, isTrue);
    });

    test('polls start and end on the live chat', () async {
      configure();
      await seedAuth();
      await connectWith(ytMessage('m1'));

      expect(await store.createPoll('Best map?', ['A', 'B', 'C']), isTrue);
      expect(chatService.pollCalls.single.question, 'Best map?');
      expect(chatService.pollCalls.single.options, ['A', 'B', 'C']);
      expect(store.activePoll?.id, 'poll-1');

      expect(await store.closeActivePoll(), isTrue);
      expect(chatService.closePollCalls, ['poll-1']);
      expect(store.activePoll, isNull);
    });

    test('moderators load, add and remove', () async {
      configure();
      await seedAuth();
      await connectWith(ytMessage('m1'));
      chatService.moderators.add(
        const YouTubeChatModerator(
          id: 'mod-a',
          channelId: 'chan-a',
          displayName: 'A',
        ),
      );

      expect(await store.loadModerators(), isTrue);
      expect(store.moderators!.map((m) => m.id), ['mod-a']);

      expect(await store.addModerator('chan-b'), isTrue);
      expect(chatService.addModeratorCalls, ['chan-b']);
      expect(store.moderators!.map((m) => m.channelId), ['chan-a', 'chan-b']);

      expect(await store.removeModerator(store.moderators!.first), isTrue);
      expect(chatService.removeModeratorCalls, ['mod-a']);
      expect(store.moderators!.map((m) => m.channelId), ['chan-b']);
    });

    test('channel mod actions refuse without a live chat', () async {
      configure();
      await seedAuth();
      await store.init();

      expect(await store.createPoll('Q', ['A', 'B']), isFalse);
      expect(store.moderationError, contains('not live'));
      expect(chatService.pollCalls, isEmpty);
    });

    test('unban forwards the ban id', () async {
      configure();
      await seedAuth();
      await store.init();

      expect(await store.unbanUser('ban-1'), isTrue);
      expect(chatService.unbanCalls, ['ban-1']);
    });
  });

  group('startLogin', () {
    test(
      'success persists the auth (with channel title) and signs in',
      () async {
        configure();

        await store.startLogin();

        expect(store.authState, YouTubeAuthState.signedIn);
        final stored = authBox().get(YouTubeAuth.kBoxKey);
        expect(stored?.accessToken, 'access-1');
        expect(stored?.channelTitle, 'My Channel');
        expect(store.pendingUserCode, isNull);
      },
    );

    test('channel-title fetch failure does not fail the sign-in', () async {
      configure();
      authService.failChannelTitleWith = const YouTubeAuthException(
        'Fetching the YouTube channel failed (500)',
      );

      await store.startLogin();

      expect(store.authState, YouTubeAuthState.signedIn);
      expect(authBox().get(YouTubeAuth.kBoxKey)?.channelTitle, isNull);
    });

    test('an account without a channel signs in but is flagged; sign-out '
        'clears it', () async {
      configure();
      authService.noChannel = true;

      await store.startLogin();

      expect(store.authState, YouTubeAuthState.signedIn);
      expect(store.signedInWithoutChannel, isTrue);
      expect(store.ownChannel, isNull);

      /// Mirrored for readers without this store (activity status banner)
      bool? mirrored() => Hive.box(
        HiveKeys.Settings.name,
      ).get(SettingsKeys.YouTubeSignedInWithoutChannel.name);
      expect(mirrored(), isTrue);

      await store.logout();
      expect(store.signedInWithoutChannel, isFalse);
      expect(mirrored(), isFalse);
    });

    test('a failed channel lookup is not "no channel"', () async {
      configure();
      authService.failChannelTitleWith = const YouTubeAuthException(
        'Fetching the YouTube channel failed (500)',
      );

      await store.startLogin();

      expect(store.signedInWithoutChannel, isFalse);
    });

    test('a new sign-in with a channel clears the flag', () async {
      configure();
      authService.noChannel = true;
      await store.startLogin();
      expect(store.signedInWithoutChannel, isTrue);

      await store.logout();
      authService.noChannel = false;
      await store.startLogin();

      expect(store.signedInWithoutChannel, isFalse);
      expect(store.ownChannel, isNotNull);
    });

    test('cancelLogin returns to signed out without an error', () async {
      configure();
      final login = store.startLogin();
      store.cancelLogin();
      await login;

      expect(store.authState, YouTubeAuthState.signedOut);
      expect(store.authError, isNull);
      expect(authBox().get(YouTubeAuth.kBoxKey), isNull);
    });
  });

  group('logout', () {
    test('wipes the session and revokes; an added channel keeps reading '
        '(the API key is enough)', () async {
      configure();
      await seedAuth();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.add(page([ytMessage('m1')]));
      await store.init();
      await until(() => store.messages.isNotEmpty);

      chatService.pollResponses.add(page([ytMessage('m2')]));
      await store.logout();

      expect(store.authState, YouTubeAuthState.signedOut);
      expect(authBox().get(YouTubeAuth.kBoxKey), isNull);
      expect(authService.revokedToken, 'access-1');
      expect(store.selectedChannelLabel, 'A');
      await until(
        () => store.chatConnection == YouTubeChatConnectionState.connected,
      );
    });

    test('logout clears stale error state', () async {
      configure();
      await seedAuth();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.add(
        const YouTubeQuotaExceededException('Listing chat failed'),
      );
      await store.init();
      await until(() => store.chatQuotaExhausted);
      expect(store.chatError, isNotNull);

      await store.logout();

      expect(store.chatError, isNull);
      expect(store.chatQuotaExhausted, isFalse);
      expect(store.sendChatError, isNull);
      expect(store.moderationError, isNull);
    });

    test('external auth-box wipe clears stale error state', () async {
      configure();
      await seedAuth();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.add(
        const YouTubeQuotaExceededException('Listing chat failed'),
      );
      await store.init();
      await until(() => store.chatQuotaExhausted);
      expect(store.chatError, isNotNull);

      await authBox().delete(YouTubeAuth.kBoxKey);
      await until(() => store.chatError == null);

      expect(store.authState, YouTubeAuthState.signedOut);
      expect(store.chatError, isNull);
      expect(store.chatQuotaExhausted, isFalse);
      // Reading needs only the API key — the selected chat starts over.
      expect(store.chatConnection, YouTubeChatConnectionState.connecting);
    });
  });

  group('user card', () {
    test('messagesForChatter filters by author and is newest-first', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.add(
        page([
          ytMessage('m1', author: 'chan-7'),
          ytMessage('m2', author: 'chan-8'),
          ytMessage('m3', author: 'chan-7'),
        ]),
      );
      await store.init();
      await until(() => store.messages.length == 3);

      final matches = store.messagesForChatter('chan-7');
      expect(matches.map((m) => m.message.id).toList(), ['m3', 'm1']);
      expect(store.messagesForChatter('missing'), isEmpty);
    });

    test('messagesForChatter returns everything retained (no cap)', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.add(
        page([for (var i = 0; i < 25; i++) ytMessage('m$i', author: 'chan-7')]),
      );
      await store.init();
      await until(() => store.messages.length == 25);

      final matches = store.messagesForChatter('chan-7');
      expect(matches.length, 25);
      expect(matches.first.message.id, 'm24');
      expect(matches.every((m) => m.tombstoneSnapshot == null), isTrue);
    });

    test('fetchChannelInfo returns null when not configured', () async {
      expect(await store.fetchChannelInfo('chan-7'), isNull);
      expect(chatService.fetchChannelCalls, isEmpty);
    });

    test('fetchChannelInfo calls the service when configured '
        '(no sign-in required)', () async {
      configure();
      chatService.fetchChannelResult = const YouTubeChannelInfo(
        title: 'My Channel',
        publishedAt: null,
      );

      final info = await store.fetchChannelInfo('chan-7');

      expect(info!.title, 'My Channel');
      expect(chatService.fetchChannelCalls, ['chan-7']);
    });

    test('fetchChannelInfo returns null on failure', () async {
      configure();
      chatService.fetchChannelThrows = const YouTubeApiException(
        'Fetching the channel failed (500)',
      );

      expect(await store.fetchChannelInfo('chan-7'), isNull);
    });
  });

  group('session history (user card)', () {
    int retained(String author) => history.countFor(
      platform: ChatHistoryPlatform.youtube,
      channelKey: 'A',
      authorKey: author,
    );

    /// One page of 501 messages: 'old-1' (chan-7) + 500 from chan-1 —
    /// the cap trim drops 'old-1' into the history, keyed by label 'A'.
    Future<void> initWithEvicted() async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.add(
        page([
          ytMessage('old-1', author: 'chan-7'),
          for (var i = 0; i < 500; i++) ytMessage('m$i'),
        ]),
      );
      await store.init();
      await until(() => store.messages.any((m) => m.id == 'm499'));
    }

    test('cap eviction retains the dropped message in the history', () async {
      await initWithEvicted();

      expect(store.messages.length, 500);
      expect(retained('chan-7'), 1);
      expect(retained('chan-1'), 0);
      final entry = history
          .historyFor(
            platform: ChatHistoryPlatform.youtube,
            channelKey: 'A',
            authorKey: 'chan-7',
          )
          .single;
      expect((entry.message as YouTubeChatMessage).id, 'old-1');
      expect(entry.tombstone.isDeleted, isFalse);
    });

    test('releaseScrollback feeds the history too', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.pollResponses.add(
        page([for (var i = 0; i < 500; i++) ytMessage('m$i')]),
      );
      await store.init();
      await until(() => store.messages.length == 500);

      store.holdScrollback();
      chatService.pushPollResponse(page([ytMessage('overflow')]));
      await until(() => store.messages.any((m) => m.id == 'overflow'));
      expect(store.messages.length, 501);
      expect(retained('chan-1'), 0);

      store.releaseScrollback();

      expect(store.messages.length, 500);
      expect(retained('chan-1'), 1);
    });

    test(
      'messagesForChatter merges history (older) behind live rows',
      () async {
        await initWithEvicted();
        chatService.pushPollResponse(
          page([
            ytMessage('live-1', author: 'chan-7'),
            ytMessage('live-2', author: 'chan-7'),
          ]),
        );
        await until(() => store.messages.any((m) => m.id == 'live-2'));

        final matches = store.messagesForChatter('chan-7');
        expect(matches.map((m) => m.message.id).toList(), [
          'live-2',
          'live-1',
          'old-1',
        ]);
        expect(matches[0].tombstoneSnapshot, isNull);
        expect(matches[1].tombstoneSnapshot, isNull);
        expect(matches[2].tombstoneSnapshot, isNotNull);
      },
    );

    test('logout wipes the history', () async {
      await seedAuth();
      await initWithEvicted();
      expect(retained('chan-7'), 1);

      await store.logout();

      expect(retained('chan-7'), 0);
    });

    test('a 401 without a refresh token wipes the history', () async {
      await seedAuth();
      final auth = authBox().get(YouTubeAuth.kBoxKey)!;
      auth.refreshToken = '';
      await auth.save();
      await initWithEvicted();
      expect(retained('chan-7'), 1);
      chatService.deleteThrows = const YouTubeForbiddenException(
        'Deleting chat message failed (401)',
        statusCode: 401,
      );

      expect(await store.deleteMessage('m1'), isFalse);
      expect(store.authState, YouTubeAuthState.signedOut);
      expect(retained('chan-7'), 0);
    });

    test('reloadChannels retiring an entry wipes its history', () async {
      await initWithEvicted();
      expect(retained('chan-7'), 1);

      settingsBox().put(SettingsKeys.YouTubeUsernames.name, <String, String>{
        'B': 'https://www.youtube.com/watch?v=video-b-002',
      });
      store.reloadChannels();

      expect(retained('chan-7'), 0);
    });
  });

  group('own channel ("You" entry)', () {
    const ownId = 'UCownchannel000000000000';

    /// Offline own channel (the resolver finds no live stream) — keeps the
    /// poll loop idle so selection assertions don't race it.
    YouTubeChatStore storeWithResolver() => YouTubeChatStore(
      authService: authService,
      chatService: chatService,
      liveResolver: FakeYouTubeLiveResolver(),
      sleep: (duration) async {},
      isProResolver: () => true,
    );

    Future<void> seedOwnAuth({String? channelId = ownId}) => authBox().put(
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

    /// The account variants of `docs/chat-journey-checklist.md` § Accounts
    /// - each one has shipped a bug before. Same sign-in, then: the right
    /// state, and no bare `UC…` id anywhere a name is shown.
    final variants = <String, ({void Function() arrange, bool noChannel})>{
      'channel with a title': (arrange: () {}, noChannel: false),
      'channel without a title': (
        arrange: () => authService.channelTitleResult = null,
        noChannel: false,
      ),
      'Brand Account channel, personal account picked': (
        arrange: () => authService.noChannel = true,
        noChannel: true,
      ),
      'channel lookup fails': (
        arrange: () => authService.failChannelTitleWith =
            const YouTubeAuthException('lookup failed (500)', statusCode: 500),
        noChannel: false,
      ),
    };
    for (final MapEntry(key: name, value: variant) in variants.entries) {
      test('account variant: $name', () async {
        configure();
        await store.dispose();
        store = storeWithResolver();
        await store.init();
        variant.arrange();

        await store.startLogin();

        expect(store.authState, YouTubeAuthState.signedIn);
        expect(store.signedInWithoutChannel, variant.noChannel);
        for (final channel in store.nativeChannels) {
          expect(channel.displayName, isNot(startsWith('UC')));
        }
        if (store.ownChannel != null) {
          runInAction(() {
            store.selectedChannelLabel = kYouTubeOwnChannelLabel;
            store.awaitingLiveStream = true;
          });
          expect(youTubeChatOfflineNote(store), isNot(contains('UC')));
        }
      });
    }

    test(
      'sign-in stores the channel id and lists the own entry first',
      () async {
        configure();
        await store.dispose();
        store = storeWithResolver();
        await store.init();

        await store.startLogin();

        expect(authBox().get(YouTubeAuth.kBoxKey)?.channelId, ownId);
        expect(store.nativeChannels.map((c) => c.label), [
          kYouTubeOwnChannelLabel,
          'A',
          'B',
        ]);
        final own = store.nativeChannels.first;
        expect(own.isOwn, isTrue);
        expect(own.displayName, 'My Channel');
        expect(own.target, const YouTubeChannelTarget('channel/$ownId'));

        /// Native-only: the WebView list stays the user's.
        expect(
          (settingsBox().get(SettingsKeys.YouTubeUsernames.name) as Map).keys,
          ['A', 'B'],
        );
      },
    );

    test('signing in with nothing selected opens the own chat', () async {
      settingsBox().put(SettingsKeys.YouTubeApiKey.name, 'api-key');
      await store.dispose();
      store = storeWithResolver();
      await store.init();
      expect(store.selectedChannelLabel, isNull);

      await store.startLogin();

      expect(store.selectedChannelLabel, kYouTubeOwnChannelLabel);
      expect(store.isViewingOwnChannel, isTrue);
      expect(store.selectedChannel?.isOwn, isTrue);
      expect(
        settingsBox().get(SettingsKeys.SelectedYouTubeNativeChannelId.name),
        kYouTubeOwnChannelLabel,
      );
    });

    test('init restores a selected own chat', () async {
      configure();
      await seedOwnAuth();
      settingsBox().put(
        SettingsKeys.SelectedYouTubeNativeChannelId.name,
        kYouTubeOwnChannelLabel,
      );
      await store.dispose();
      store = storeWithResolver();

      await store.init();

      expect(store.selectedChannelLabel, kYouTubeOwnChannelLabel);
      expect(store.ownChannel?.displayName, 'My Channel');
    });

    test('a persisted own selection without a session falls back', () async {
      configure();
      settingsBox().put(
        SettingsKeys.SelectedYouTubeNativeChannelId.name,
        kYouTubeOwnChannelLabel,
      );
      await store.dispose();
      store = storeWithResolver();

      await store.init();
      await until(() => store.selectedChannelLabel != kYouTubeOwnChannelLabel);

      expect(store.ownChannel, isNull);
      expect(store.selectedChannelLabel, 'A');
    });

    test('a session stored before the id existed backfills it', () async {
      configure();
      await seedOwnAuth(channelId: null);
      await store.dispose();
      store = storeWithResolver();

      await store.init();
      await until(() => store.ownChannel != null);

      expect(authService.fetchOwnChannelCalls, 1);
      expect(authBox().get(YouTubeAuth.kBoxKey)?.channelId, ownId);
      expect(store.nativeChannels.first.isOwn, isTrue);
    });

    test('logout drops the entry and falls back to an added chat', () async {
      configure();
      await seedOwnAuth();
      settingsBox().put(
        SettingsKeys.SelectedYouTubeNativeChannelId.name,
        kYouTubeOwnChannelLabel,
      );
      await store.dispose();
      store = storeWithResolver();
      await store.init();

      await store.logout();
      await until(() => store.selectedChannelLabel == 'A');

      expect(store.ownChannel, isNull);
      expect(store.nativeChannels.map((c) => c.label), ['A', 'B']);
      expect(store.isViewingOwnChannel, isFalse);
    });

    test('reloadChannels keeps a selected own chat', () async {
      configure();
      await seedOwnAuth();
      settingsBox().put(
        SettingsKeys.SelectedYouTubeNativeChannelId.name,
        kYouTubeOwnChannelLabel,
      );
      await store.dispose();
      store = storeWithResolver();
      await store.init();

      settingsBox().put(SettingsKeys.YouTubeUsernames.name, <String, String>{
        'A': 'video-a-001',
      });
      store.reloadChannels();

      expect(store.selectedChannelLabel, kYouTubeOwnChannelLabel);
      expect(store.nativeChannels.map((c) => c.label), [
        kYouTubeOwnChannelLabel,
        'A',
      ]);
    });
  });

  group('viewer count refresh', () {
    test('a connected chat re-reads its viewer count on the refresh '
        'interval', () async {
      configure();
      chatService.liveChatIds['video-a-001'] = 'chat-a';
      chatService.viewerCounts['video-a-001'] = 100;
      await store.dispose();
      store = YouTubeChatStore(
        authService: authService,
        chatService: chatService,
        sleep: (duration) =>
            Future<void>.delayed(const Duration(milliseconds: 1)),
        isProResolver: () => true,
        viewerRefreshInterval: Duration.zero,
      );
      await store.init();
      await until(() => store.selectedChannelViewerCount == 100);

      /// The stream grows: the next poll round picks it up.
      chatService.viewerCounts['video-a-001'] = 2500;
      await until(() => chatService.isParked);
      chatService.pushPollResponse(page([ytMessage('m1')]));
      await until(() => store.selectedChannelViewerCount == 2500);

      expect(store.selectedChannelViewerCount, 2500);
      await store.selectChannel(null);
    });
  });

  group('channel live preview (pickers)', () {
    test('checks channel entries only; a failed lookup stays unknown; '
        'throttled to once a minute unless forced', () async {
      settingsBox().put(SettingsKeys.YouTubeUsernames.name, <String, String>{
        'Live': '@live',
        'Off': '@off',
        'Broken': '@broken',
        'Pinned': 'video-a-001',
      });
      final resolver = _ByPathResolver({
        '@live': 'video-live-01',
        '@off': null,
        '@broken': const YouTubeLiveResolveException('layout drift'),
      });
      await store.dispose();
      store = YouTubeChatStore(
        authService: authService,
        chatService: chatService,
        liveResolver: resolver,
        sleep: (duration) async {},
        isProResolver: () => true,
      );
      store.reloadChannels();

      await store.refreshChannelLivePreviews();

      expect(store.liveStateForChannel('Live'), isTrue);
      expect(store.liveStateForChannel('Off'), isFalse);
      expect(store.liveStateForChannel('Broken'), isNull);
      expect(store.liveStateForChannel('Pinned'), isNull);
      expect(resolver.calls, hasLength(3));

      await store.refreshChannelLivePreviews();
      expect(resolver.calls, hasLength(3), reason: 'throttled');

      await store.refreshChannelLivePreviews(force: true);
      expect(resolver.calls, hasLength(6));
    });
  });

  group('@mentions (plain text on YouTube)', () {
    YouTubeChatMessage byHandle(String channelId, String name) =>
        YouTubeChatMessage(
          id: 'm-$channelId',
          snippet: YouTubeChatMessageSnippet(
            type: YouTubeChatMessageType.textMessage,
            publishedAt: DateTime.utc(2026, 12, 1),
            authorChannelId: channelId,
          ),
          authorDetails: YouTubeChatAuthorDetails(
            channelId: channelId,
            displayName: name,
          ),
        );

    test(
      'a handle with a row in the open chat: its channel, no lookup',
      () async {
        store.messages.add(byHandle('UCjohn', '@John.Smith'));
        expect(store.mentionChannelIdFor('john.smith'), 'UCjohn');
        expect(await store.resolveMentionChannelId('John.Smith'), 'UCjohn');
        expect(chatService.handleCalls, isEmpty);
      },
    );

    test('signed in: one lookup with the token, then remembered (also "no '
        'such handle")', () async {
      await seedAuth();
      chatService.handleIds['carol'] = 'UCcarol';
      expect(await store.resolveMentionChannelId('Carol'), 'UCcarol');
      expect(chatService.handleCalls.single.accessToken, 'access-1');
      expect(await store.resolveMentionChannelId('carol'), 'UCcarol');
      expect(await store.resolveMentionChannelId('ghost'), isNull);
      expect(await store.resolveMentionChannelId('ghost'), isNull);
      expect(chatService.handleCalls.length, 2);
    });

    test('a failed lookup is not remembered', () async {
      await seedAuth();
      chatService.handleThrows = Exception('offline');
      expect(await store.resolveMentionChannelId('dave'), isNull);
      chatService.handleThrows = null;
      chatService.handleIds['dave'] = 'UCdave';
      expect(await store.resolveMentionChannelId('dave'), 'UCdave');
    });

    test('signed out: the API key is used', () async {
      await Hive.box(
        HiveKeys.Settings.name,
      ).put(SettingsKeys.YouTubeApiKey.name, 'user-key');
      chatService.handleIds['erin'] = 'UCerin';
      expect(await store.resolveMentionChannelId('erin'), 'UCerin');
      expect(chatService.handleCalls.single.apiKey, 'user-key');
      expect(chatService.handleCalls.single.accessToken, isNull);
    });
  });
}

/// Answers per channel path: a video id (live), null (offline) or an
/// exception to throw.
class _ByPathResolver extends YouTubeLiveResolver {
  final Map<String, Object?> answers;
  final List<String> calls = <String>[];

  _ByPathResolver(this.answers);

  @override
  Future<String?> resolveLiveVideoId(YouTubeChannelTarget channel) async {
    this.calls.add(channel.path);
    final answer = this.answers[channel.path];
    if (answer is Exception) throw answer;
    return answer as String?;
  }
}
