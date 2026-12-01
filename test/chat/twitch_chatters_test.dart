import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obs_blade/models/twitch_auth.dart';
import 'package:obs_blade/stores/views/twitch_badges.dart';
import 'package:obs_blade/stores/views/twitch_chat.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/utils/twitch/twitch_auth_service.dart';
import 'package:obs_blade/utils/twitch/twitch_chatters_controller.dart';
import 'package:obs_blade/utils/twitch/twitch_chatters_service.dart';

import '../persistence/support/hive_test_harness.dart';
import 'support/fake_twitch_chatters.dart';
import 'support/fake_twitch_services.dart';

Matcher failure(TwitchChattersFailure kind) =>
    isA<TwitchChattersException>().having((e) => e.kind, 'kind', kind);

void main() {
  group('TwitchChattersService', () {
    test('GET with both ids, first=1000 and the cursor; rows, cursor and '
        'total parsed', () async {
      late Uri seen;
      final service = TwitchChattersService(
        client: MockClient((request) async {
          seen = request.url;
          return chattersPage(['smittysmithers'], cursor: 'c2', total: 8);
        }),
      );
      final page = await service.fetchChatters(
        accessToken: 't',
        broadcasterId: '123456',
        moderatorId: '654321',
        after: 'c1',
      );
      expect(seen.path, '/helix/chat/chatters');
      expect(seen.queryParameters, {
        'broadcaster_id': '123456',
        'moderator_id': '654321',
        'first': '1000',
        'after': 'c1',
      });
      expect(page.chatters.single.userId, 'id-smittysmithers');
      expect(page.chatters.single.displayName, 'SmittySmithers');
      expect(page.cursor, 'c2');
      expect(page.total, 8);
    });

    test('the last page: pagination is {} - no cursor; no after sent on '
        'the first', () async {
      late Uri seen;
      final page = await TwitchChattersService(
        client: MockClient((request) async {
          seen = request.url;
          return chattersPage(['a', 'b']);
        }),
      ).fetchChatters(accessToken: 't', broadcasterId: 'b', moderatorId: 'm');
      expect(seen.queryParameters.containsKey('after'), isFalse);
      expect(page.cursor, isNull);
      expect(page.chatters, hasLength(2));
    });

    test('an empty channel: data [] and total 0', () async {
      final page = await TwitchChattersService(
        client: MockClient((_) async => chattersPage([])),
      ).fetchChatters(accessToken: 't', broadcasterId: 'b', moderatorId: 'm');
      expect(page.chatters, isEmpty);
      expect(page.total, 0);
      expect(page.cursor, isNull);
    });

    test('a non-200 throws with the status', () async {
      final service = TwitchChattersService(
        client: MockClient(
          (_) async => chattersError(
            403,
            'The user in moderator_id is not one of the broadcaster\'s '
            'moderators.',
          ),
        ),
      );
      await expectLater(
        service.fetchChatters(
          accessToken: 't',
          broadcasterId: 'b',
          moderatorId: 'm',
        ),
        throwsA(
          isA<TwitchAuthException>().having((e) => e.statusCode, 'status', 403),
        ),
      );
    });
  });

  group('classifyTwitchChattersError', () {
    TwitchChattersException classify(int status, {bool nextPage = false}) =>
        classifyTwitchChattersError(
          TwitchAuthException(
            'x',
            cause: chattersError(status, 'msg').body,
            statusCode: status,
          ),
          nextPage: nextPage,
        );

    test('401 sign in again, 403 not a moderator, 404, 429', () {
      expect(classify(401).kind, TwitchChattersFailure.signInAgain);
      expect(classify(403).kind, TwitchChattersFailure.notModerator);
      expect(classify(404).kind, TwitchChattersFailure.channelNotFound);
      expect(classify(429).kind, TwitchChattersFailure.rateLimited);
      expect(classify(500).kind, TwitchChattersFailure.failed);
    });

    test('400 on a next page = the list changed; on the first = failed', () {
      expect(
        classify(400, nextPage: true).kind,
        TwitchChattersFailure.listChanged,
      );
      expect(classify(400).kind, TwitchChattersFailure.failed);
    });

    test('anything else is failed', () {
      expect(
        classifyTwitchChattersError(const SocketException('x')).kind,
        TwitchChattersFailure.failed,
      );
    });
  });

  group('TwitchChattersController', () {
    test('first page, then more - deduped by user id, total from the last '
        'answer', () async {
      final backend = FakeTwitchChattersBackend()
        ..answers.addAll([
          fakeChattersPage(['a', 'b'], cursor: 'c1', total: 4),
          fakeChattersPage(['b', 'c'], total: 3),
        ]);
      final c = TwitchChattersController(backend);
      await c.load();
      expect(c.loadedCount, 2);
      expect(c.total, 4);
      expect(c.hasMore, isTrue);
      await c.loadMore();
      expect(backend.calls, [null, 'c1']);
      expect([for (final x in c.visible) x.login], ['a', 'b', 'c']);
      expect(c.total, 3);
      expect(c.hasMore, isFalse);
    });

    test('the filter looks at loaded names, case-insensitively', () async {
      final backend = FakeTwitchChattersBackend()
        ..answers.add(fakeChattersPage(['Alpha', 'beta', 'alphabet']));
      final c = TwitchChattersController(backend);
      await c.load();
      c.setFilter('ALPH');
      expect([for (final x in c.visible) x.login], ['Alpha', 'alphabet']);
    });

    test('no scope or signed out: sign in again, no call', () async {
      final backend = FakeTwitchChattersBackend(canRead: false);
      final c = TwitchChattersController(backend);
      await c.load();
      expect(c.error?.kind, TwitchChattersFailure.signInAgain);
      expect(backend.calls, isEmpty);

      backend
        ..canRead = true
        ..room = null;
      await c.load();
      expect(c.error?.kind, TwitchChattersFailure.signInAgain);
    });

    test('401 / 403 / 429 on the first page land in error', () async {
      for (final kind in [
        TwitchChattersFailure.signInAgain,
        TwitchChattersFailure.notModerator,
        TwitchChattersFailure.rateLimited,
      ]) {
        final backend = FakeTwitchChattersBackend()
          ..answers.add(TwitchChattersException(kind));
        final c = TwitchChattersController(backend);
        await c.load();
        expect(c.error?.kind, kind);
        expect(c.loading, isFalse);
        expect(c.loadedCount, 0);
      }
    });

    test('a stale cursor keeps what loaded and ends the paging', () async {
      final backend = FakeTwitchChattersBackend()
        ..answers.addAll([
          fakeChattersPage(['a'], cursor: 'c1', total: 1500),
          const TwitchChattersException(TwitchChattersFailure.listChanged),
        ]);
      final c = TwitchChattersController(backend);
      await c.load();
      await c.loadMore();
      expect(c.loadedCount, 1);
      expect(c.error?.kind, TwitchChattersFailure.listChanged);
      expect(c.hasMore, isFalse);
    });

    test('an answer for a room left meanwhile is dropped', () async {
      final backend = FakeTwitchChattersBackend()
        ..answers.add(fakeChattersPage(['a']))
        ..gate = Completer<void>();
      final c = TwitchChattersController(backend);
      final load = c.load();
      backend.room = (broadcasterId: 'other', moderatorId: 'me');
      backend.gate!.complete();
      await load;
      expect(c.loadedCount, 0);
    });

    test('a reload drops the older answer', () async {
      final backend = FakeTwitchChattersBackend()
        ..answers.addAll([
          fakeChattersPage(['old']),
          fakeChattersPage(['new']),
        ])
        ..gate = Completer<void>();
      final c = TwitchChattersController(backend);
      final first = c.load();
      final second = c.load();
      backend.gate!.complete();
      await Future.wait([first, second]);
      expect([for (final x in c.visible) x.login], ['new']);
    });
  });

  group('LiveTwitchChattersBackend', () {
    late Directory tempDir;
    late HiveTestHarness harness;
    late FakeTwitchAuthService authService;
    late TwitchChatStore store;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('twitch_chatters');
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

    LiveTwitchChattersBackend backend(
      Future<http.Response> Function(http.Request) handler,
    ) => LiveTwitchChattersBackend(
      store,
      service: TwitchChattersService(client: MockClient(handler)),
    );

    test('room = the channel on screen read as the signed-in user; the '
        'scope comes from the stream tools bundle', () async {
      await login(
        scopes: [
          for (final scope in kTwitchChatScopes)
            if (scope != 'moderator:read:chatters') scope,
        ],
      );
      final b = backend((_) async => chattersPage([]));
      expect(b.room, (broadcasterId: 'user-1', moderatorId: 'user-1'));
      expect(b.canRead, isFalse);
      expect(store.isLoggedIn, isTrue, reason: 'chat keeps working');
    });

    test(
      '401 refreshes once and retries; a second 401 is the answer',
      () async {
        await login();
        authService.refreshedAccessToken = 'access-2';
        final tokens = <String?>[];
        final page = await backend((request) async {
          tokens.add(request.headers['Authorization']);
          return tokens.length == 1
              ? chattersError(401, 'Invalid OAuth token')
              : chattersPage(['a']);
        }).fetch((broadcasterId: 'user-1', moderatorId: 'user-1'));
        expect(page.chatters.single.login, 'a');
        expect(tokens.last, 'Bearer access-2');

        await expectLater(
          backend(
            (_) async => chattersError(401, 'Missing scope'),
          ).fetch((broadcasterId: 'user-1', moderatorId: 'user-1')),
          throwsA(failure(TwitchChattersFailure.signInAgain)),
        );
      },
    );

    test('403 is not a moderator (no refresh); 400 with a cursor is a '
        'changed list', () async {
      await login();
      final refreshes = authService.refreshCalls;
      await expectLater(
        backend(
          (_) async => chattersError(403, 'not a moderator'),
        ).fetch((broadcasterId: 'b', moderatorId: 'user-1')),
        throwsA(failure(TwitchChattersFailure.notModerator)),
      );
      expect(authService.refreshCalls, refreshes);
      await expectLater(
        backend(
          (_) async => chattersError(400, 'The cursor is invalid'),
        ).fetch((broadcasterId: 'b', moderatorId: 'user-1'), after: 'c9'),
        throwsA(failure(TwitchChattersFailure.listChanged)),
      );
    });

    test('429 is rate limited', () async {
      await login();
      await expectLater(
        backend(
          (_) async => chattersError(429, 'Too Many Requests'),
        ).fetch((broadcasterId: 'b', moderatorId: 'user-1')),
        throwsA(failure(TwitchChattersFailure.rateLimited)),
      );
    });
  });
}
