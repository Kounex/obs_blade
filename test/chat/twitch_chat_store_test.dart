import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:obs_blade/models/twitch_auth.dart';
import 'package:obs_blade/stores/views/chat_history.dart';
import 'package:obs_blade/stores/views/third_party_emotes.dart';
import 'package:obs_blade/stores/views/twitch_badges.dart';
import 'package:obs_blade/stores/views/twitch_chat.dart';
import 'package:obs_blade/stores/views/twitch_emotes.dart';
import 'package:obs_blade/types/classes/twitch/chat_settings.dart';
import 'package:obs_blade/types/classes/twitch/chat_system_notice.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/automod_events.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_chat_message.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_moderate_event.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/chat_lifecycle_events.dart';
import 'package:obs_blade/types/classes/twitch/twitch_channel_ref.dart';
import 'package:obs_blade/types/classes/twitch/twitch_drop_reason.dart';
import 'package:obs_blade/types/classes/twitch/twitch_pinned_message.dart';
import 'package:obs_blade/types/classes/twitch/twitch_send_result.dart';
import 'package:obs_blade/types/classes/twitch/twitch_token.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/utils/twitch/twitch_auth_service.dart';
import 'package:obs_blade/utils/twitch/twitch_eventsub_service.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/chat_tombstone.dart';

import '../persistence/support/hive_test_harness.dart';
import 'support/fake_twitch_services.dart';

ChatMessageEvent chatMessage(String id, String chatterId) => ChatMessageEvent(
  broadcasterUserId: 'b1',
  chatterUserId: chatterId,
  chatterUserLogin: 'user$chatterId',
  chatterUserName: 'User$chatterId',
  messageId: id,
  message: ChatMessageText(
    text: 'text $id',
    fragments: [ChatMessageFragment(type: 'text', text: 'text $id')],
  ),
);

void main() {
  late Directory tempDir;
  late HiveTestHarness harness;
  late FakeTwitchAuthService authService;
  late FakeTwitchEventSubService eventSubService;
  late FakeTwitchBadgeService badgeService;
  late TwitchBadgeStore badgeStore;
  late TwitchChatStore store;
  late ChatHistoryStore history;

  Box<TwitchAuth> authBox() => Hive.box<TwitchAuth>(HiveKeys.TwitchAuth.name);

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('twitch_store_test');
    harness = HiveTestHarness(tempDir);
    await harness.init();
    await Hive.openBox<TwitchAuth>(HiveKeys.TwitchAuth.name);
    authService = FakeTwitchAuthService();
    eventSubService = FakeTwitchEventSubService();
    badgeService = FakeTwitchBadgeService();
    badgeStore = TwitchBadgeStore(service: badgeService);
    history = ChatHistoryStore();
    store = TwitchChatStore(
      authService: authService,
      eventSubFactory:
          (
            _,
            __,
            ___,
            ____,
            _____,
            ______,
            _______,
            ________,
            _________,
            __________,
          ) => eventSubService,
      badgeStoreResolver: () => badgeStore,
      ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
      isProResolver: () => true,
      chatHistoryResolver: () => history,
    );
  });

  tearDown(() async {
    await store.dispose();
    await harness.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('init', () {
    test('logged out without a stored record', () async {
      await store.init();
      expect(store.authState, TwitchAuthState.loggedOut);
    });

    test('valid stored token → logged in with the stored user', () async {
      await authBox().put(
        TwitchAuth.kBoxKey,
        TwitchAuth(
          accessToken: 'access-1',
          refreshToken: 'refresh-1',
          expiresAtMs: DateTime.now().millisecondsSinceEpoch + 3600 * 1000,
          scopes: const ['user:read:chat'],
          userId: 'user-1',
          userLogin: 'kounex',
          userDisplayName: 'Kounex',
        ),
      );

      await store.init();

      expect(store.authState, TwitchAuthState.loggedIn);
      expect(store.isLoggedIn, isTrue);
      expect(store.user?.login, 'kounex');
    });

    test('expired stored token (app closed overnight) → refreshed, '
        'logged in', () async {
      await authBox().put(
        TwitchAuth.kBoxKey,
        TwitchAuth(
          accessToken: 'expired',
          refreshToken: 'refresh-1',
          expiresAtMs: DateTime.now().millisecondsSinceEpoch - 1000,
          scopes: const ['user:read:chat'],
          userId: 'user-1',
          userLogin: 'kounex',
        ),
      );

      await store.init();

      expect(store.authState, TwitchAuthState.loggedIn);
      expect(authService.validatedTokens, ['access-1']);
      expect(authBox().get(TwitchAuth.kBoxKey)?.accessToken, 'access-1');
    });

    test('stored token rejected by validate → refreshed once, '
        'logged in', () async {
      authService.validateResults = [false, true];
      await authBox().put(
        TwitchAuth.kBoxKey,
        TwitchAuth(
          accessToken: 'stale',
          refreshToken: 'refresh-1',
          expiresAtMs: DateTime.now().millisecondsSinceEpoch + 3600 * 1000,
          scopes: const ['user:read:chat'],
          userId: 'user-1',
          userLogin: 'kounex',
        ),
      );

      await store.init();

      expect(store.authState, TwitchAuthState.loggedIn);
      expect(authService.validatedTokens, ['stale', 'access-1']);
    });

    test('expired stored token with a dead refresh token (400) → wiped + '
        'logged out', () async {
      authService.failRefreshWith = const TwitchAuthException(
        'Token refresh failed (400)',
        statusCode: 400,
      );
      await authBox().put(
        TwitchAuth.kBoxKey,
        TwitchAuth(
          accessToken: 'expired',
          refreshToken: 'dead',
          expiresAtMs: DateTime.now().millisecondsSinceEpoch - 1000,
          scopes: const ['user:read:chat'],
        ),
      );

      await store.init();

      expect(store.authState, TwitchAuthState.loggedOut);
      expect(authBox().get(TwitchAuth.kBoxKey), isNull);
    });

    test('expired stored token with a transient refresh failure keeps the '
        'record', () async {
      authService.failRefreshWith = const TwitchAuthException(
        'Token refresh failed (503)',
        statusCode: 503,
      );
      await authBox().put(
        TwitchAuth.kBoxKey,
        TwitchAuth(
          accessToken: 'expired',
          refreshToken: 'refresh-1',
          expiresAtMs: DateTime.now().millisecondsSinceEpoch - 1000,
          scopes: const ['user:read:chat'],
        ),
      );

      await store.init();

      expect(store.authState, TwitchAuthState.loggedOut);
      expect(authBox().get(TwitchAuth.kBoxKey), isNotNull);
    });

    test('concurrent refreshes share one token request', () async {
      await authBox().put(
        TwitchAuth.kBoxKey,
        TwitchAuth(
          accessToken: 'expired',
          refreshToken: 'refresh-1',
          expiresAtMs: DateTime.now().millisecondsSinceEpoch - 1000,
          scopes: const ['user:read:chat'],
          userId: 'user-1',
          userLogin: 'kounex',
        ),
      );
      authService.refreshGate = Completer<void>();

      final first = store.init();
      final second = store.init();
      await pumpEventQueue();
      authService.refreshGate!.complete();
      await Future.wait([first, second]);

      expect(authService.refreshCalls, 1);
    });

    test('invalid stored token → wiped + logged out', () async {
      authService.validateResult = false;
      await authBox().put(
        TwitchAuth.kBoxKey,
        TwitchAuth(
          accessToken: 'stale',
          refreshToken: 'stale',
          expiresAtMs: DateTime.now().millisecondsSinceEpoch + 3600 * 1000,
          scopes: const ['user:read:chat'],
        ),
      );

      await store.init();

      expect(store.authState, TwitchAuthState.loggedOut);
      expect(authBox().get(TwitchAuth.kBoxKey), isNull);
    });

    test('validate throwing (offline) keeps the session: logged in with the '
        'stored identity, chat connects', () async {
      authService.validateThrows = const SocketException('Network unreachable');
      await authBox().put(
        TwitchAuth.kBoxKey,
        TwitchAuth(
          accessToken: 'access-1',
          refreshToken: 'refresh-1',
          expiresAtMs: DateTime.now().millisecondsSinceEpoch + 3600 * 1000,
          scopes: const ['user:read:chat'],
          userId: 'user-1',
          userLogin: 'kounex',
        ),
      );

      await store.init();

      expect(store.authState, TwitchAuthState.loggedIn);
      expect(store.user?.id, 'user-1');
      expect(authBox().get(TwitchAuth.kBoxKey), isNotNull);
      expect(eventSubService.connectCalled, isTrue);
    });

    test('validate throwing a Twitch 5xx keeps the session: logged in, chat '
        'connects', () async {
      authService.validateThrows = const TwitchAuthException(
        'Token validation failed (status 500)',
      );
      await authBox().put(
        TwitchAuth.kBoxKey,
        TwitchAuth(
          accessToken: 'access-1',
          refreshToken: 'refresh-1',
          expiresAtMs: DateTime.now().millisecondsSinceEpoch + 3600 * 1000,
          scopes: const ['user:read:chat'],
          userId: 'user-1',
          userLogin: 'kounex',
        ),
      );

      await store.init();

      expect(store.authState, TwitchAuthState.loggedIn);
      expect(store.user?.id, 'user-1');
      expect(authBox().get(TwitchAuth.kBoxKey), isNotNull);
      expect(eventSubService.connectCalled, isTrue);
    });
  });

  test('init: a transient failure with a record lacking the user id '
      'stays logged out (nothing to restore blind)', () async {
    authService.validateThrows = const SocketException('Network unreachable');
    await authBox().put(
      TwitchAuth.kBoxKey,
      TwitchAuth(
        accessToken: 'access-1',
        refreshToken: 'refresh-1',
        expiresAtMs: DateTime.now().millisecondsSinceEpoch + 3600 * 1000,
        scopes: const ['user:read:chat'],
      ),
    );

    await store.init();

    expect(store.authState, TwitchAuthState.loggedOut);
    expect(authBox().get(TwitchAuth.kBoxKey), isNotNull);
    expect(eventSubService.connectCalled, isFalse);
  });

  group('startLogin', () {
    test(
      'success persists the auth, sets the user and connects chat',
      () async {
        await store.startLogin();

        expect(store.authState, TwitchAuthState.loggedIn);
        expect(store.user?.login, 'kounex');
        final stored = authBox().get(TwitchAuth.kBoxKey);
        expect(stored?.accessToken, 'access-1');
        expect(stored?.userId, 'user-1');
        expect(eventSubService.connectCalled, isTrue);
        expect(eventSubService.lastAccessToken, 'access-1');
      },
    );

    test('poll failure lands in error state without a stored record', () async {
      authService.failPollWith = const TwitchAuthException(
        'Authorization denied on Twitch',
      );

      await store.startLogin();

      expect(store.authState, TwitchAuthState.error);
      expect(store.authError, 'Authorization denied on Twitch');
      expect(authBox().get(TwitchAuth.kBoxKey), isNull);
      expect(eventSubService.connectCalled, isFalse);
    });

    test('cancelLogin returns to logged out without an error', () async {
      final login = store.startLogin();
      store.cancelLogin();
      await login;

      expect(store.authState, TwitchAuthState.loggedOut);
      expect(store.authError, isNull);
    });

    test('cancelling a re-login upgrade keeps the live session', () async {
      await store.startLogin();
      expect(store.authState, TwitchAuthState.loggedIn);
      expect(store.user?.login, 'kounex');

      // Scope-upgrade re-login while logged in, cancelled mid-flow: the
      // persisted auth + live EventSub session were never torn down.
      final relogin = store.startLogin();
      store.cancelLogin();
      await relogin;

      expect(store.authState, TwitchAuthState.loggedIn);
      expect(store.user?.login, 'kounex');
      expect(store.authError, isNull);
      expect(authBox().get(TwitchAuth.kBoxKey), isNotNull);
      expect(eventSubService.disposeCalled, isFalse);
    });

    test('a superseded login flow cannot clobber the new flow', () async {
      // Login A: the poll parks on a gate the test controls.
      final gateA = Completer<TwitchToken>();
      authService.pollGate = gateA;
      final loginA = store.startLogin();
      await pumpEventQueue();

      // The user cancels A and immediately restarts — login B succeeds.
      store.cancelLogin();
      authService.pollGate = null;
      await store.startLogin();
      expect(store.authState, TwitchAuthState.loggedIn);

      // A's stale poll now throws — it must not touch B's state.
      gateA.completeError(const TwitchAuthException('Login cancelled'));
      await loginA;
      await pumpEventQueue();

      expect(store.authState, TwitchAuthState.loggedIn);
      expect(store.user?.login, 'kounex');
      expect(authBox().get(TwitchAuth.kBoxKey), isNotNull);
    });

    test(
      'a superseded flow\'s stale poll success cannot clobber the new flow',
      () async {
        // Login A: the poll parks on a gate the test controls.
        final gateA = Completer<TwitchToken>();
        authService.pollGate = gateA;
        final loginA = store.startLogin();
        await pumpEventQueue();

        // The user restarts — login B supersedes A and succeeds.
        authService.pollGate = null;
        await store.startLogin();
        expect(store.authState, TwitchAuthState.loggedIn);

        // A's stale poll now RESOLVES successfully — its continuation must
        // bail instead of re-persisting and reconnecting (a reconnect would
        // dispose B's live EventSub session first).
        gateA.complete(FakeTwitchAuthService.token);
        await loginA;
        await pumpEventQueue();

        expect(store.authState, TwitchAuthState.loggedIn);
        expect(store.user?.login, 'kounex');
        expect(eventSubService.disposeCalled, isFalse);
      },
    );
  });

  group('logout', () {
    test('wipes the box, revokes and disconnects chat', () async {
      await store.startLogin();
      expect(store.isLoggedIn, isTrue);

      await store.logout();

      expect(store.authState, TwitchAuthState.loggedOut);
      expect(store.user, isNull);
      expect(authBox().get(TwitchAuth.kBoxKey), isNull);
      expect(authService.revokedToken, 'access-1');
      expect(eventSubService.disposeCalled, isTrue);
    });

    test('supersedes an in-flight login flow', () async {
      // Login A parks mid-poll while the user logs out from another path.
      final gateA = Completer<TwitchToken>();
      authService.pollGate = gateA;
      final loginA = store.startLogin();
      await pumpEventQueue();
      expect(store.authState, TwitchAuthState.awaitingAuthorization);

      await store.logout();
      expect(store.authState, TwitchAuthState.loggedOut);

      // A's stale poll now resolves — its continuation must not revive
      // the login after the logout.
      gateA.complete(FakeTwitchAuthService.token);
      await loginA;
      await pumpEventQueue();

      expect(store.authState, TwitchAuthState.loggedOut);
      expect(store.user, isNull);
      expect(authBox().get(TwitchAuth.kBoxKey), isNull);
      expect(eventSubService.connectCalled, isFalse);
    });
  });

  group('connectChat', () {
    TwitchAuth recordInsideRefreshWindow() => TwitchAuth(
      accessToken: 'access-1',
      refreshToken: 'refresh-1',
      // Inside the 5-minute refresh window → connectChat refreshes
      // the token before connecting.
      expiresAtMs: DateTime.now().millisecondsSinceEpoch + 60 * 1000,
      scopes: const ['user:read:chat'],
      userId: 'user-1',
      userLogin: 'kounex',
    );

    test(
      'a 5xx on token refresh keeps the session and fails the connection',
      () async {
        authService.failRefreshWith = const TwitchAuthException(
          'Token refresh failed (500)',
          statusCode: 500,
        );
        await authBox().put(TwitchAuth.kBoxKey, recordInsideRefreshWindow());

        await store.init();

        expect(store.chatConnection, TwitchChatConnectionState.failed);
        expect(store.chatError, 'Could not connect to Twitch chat');
        expect(store.authState, TwitchAuthState.loggedIn);
        expect(authBox().get(TwitchAuth.kBoxKey)?.accessToken, 'access-1');
        expect(eventSubService.connectCalled, isFalse);
      },
    );

    test('a 401 on token refresh wipes the session', () async {
      authService.failRefreshWith = const TwitchAuthException(
        'Token refresh failed (401)',
        statusCode: 401,
      );
      await authBox().put(TwitchAuth.kBoxKey, recordInsideRefreshWindow());

      await store.init();

      expect(store.authState, TwitchAuthState.loggedOut);
      expect(store.authError, 'Token refresh failed (401)');
      expect(authBox().get(TwitchAuth.kBoxKey), isNull);
      expect(store.chatConnection, TwitchChatConnectionState.disconnected);
      expect(eventSubService.connectCalled, isFalse);
    });
  });

  group('external wipe (data management)', () {
    test('deleting the box record resets to logged out', () async {
      await store.startLogin();
      expect(store.isLoggedIn, isTrue);

      await authBox().delete(TwitchAuth.kBoxKey);
      await pumpEventQueue();

      expect(store.authState, TwitchAuthState.loggedOut);
      expect(store.user, isNull);
    });
  });

  group('message buffer', () {
    ChatMessageEvent event(String id) => ChatMessageEvent(
      broadcasterUserId: 'user-1',
      chatterUserId: id,
      chatterUserLogin: 'u$id',
      chatterUserName: 'User$id',
      messageId: id,
      message: ChatMessageText(
        text: 'msg $id',
        fragments: [ChatMessageFragment(type: 'text', text: 'msg $id')],
      ),
    );

    test('liveMessages carries each appended live row', () async {
      final live = <String>[];
      final sub = store.liveMessages.listen((m) => live.add(m.messageId));
      store.appendChatMessageForTest(event('1'));
      store.appendChatMessageForTest(event('2'));
      await Future<void>.delayed(Duration.zero);
      expect(live, ['1', '2']);
      await sub.cancel();
    });

    test('appends via the exposed action and trims at 500', () {
      for (var i = 0; i < 505; i++) {
        store.appendChatMessageForTest(event('$i'));
      }

      expect(store.messages, hasLength(500));
      expect(store.messages.first.messageId, '5');
      expect(store.messages.last.messageId, '504');
    });

    test('messagesForChatter returns all buffered rows for one user, '
        'newest first', () {
      ChatMessageEvent tagged(String id, String chatterId, {String? color}) =>
          ChatMessageEvent(
            broadcasterUserId: 'b1',
            chatterUserId: chatterId,
            chatterUserLogin: 'u$chatterId',
            chatterUserName: 'User$chatterId',
            messageId: id,
            color: color,
            message: ChatMessageText(
              text: 'msg $id',
              fragments: [ChatMessageFragment(type: 'text', text: 'msg $id')],
            ),
          );

      for (var i = 0; i < 25; i++) {
        store.appendChatMessageForTest(tagged('a$i', 'target'));
        store.appendChatMessageForTest(tagged('b$i', 'other'));
      }
      store.appendChatMessageForTest(
        tagged('latest', 'target', color: '#FF0000'),
      );

      final rows = store.messagesForChatter('target');

      /// No display cap any more - the card bounds what it shows (50 +
      /// the expand button); the store hands over everything retained.
      expect(rows, hasLength(26));
      expect(rows.first.message.messageId, 'latest');
      expect(rows.last.message.messageId, 'a0');

      /// All live-buffer rows: no tombstone snapshot.
      expect(rows.every((row) => row.tombstoneSnapshot == null), isTrue);
      expect(store.newestChatterColor('target'), '#FF0000');
      expect(store.messagesForChatter('missing'), isEmpty);
    });
  });

  group('badge catalog wiring', () {
    Future<void> seedValidAuth() => authBox().put(
      TwitchAuth.kBoxKey,
      TwitchAuth(
        accessToken: 'access-1',
        refreshToken: 'refresh-1',
        expiresAtMs: DateTime.now().millisecondsSinceEpoch + 3600 * 1000,
        scopes: const ['user:read:chat'],
        userId: 'user-1',
      ),
    );

    test('connectChat fetches badges for the logged-in user', () async {
      await seedValidAuth();
      store.authState = TwitchAuthState.loggedIn;
      store.user = FakeTwitchAuthService.user;

      await store.connectChat();

      expect(badgeService.globalCalls, 1);
      expect(badgeService.channelCalls, 1);
      expect(badgeService.lastAccessToken, 'access-1');
      expect(badgeService.lastBroadcasterId, 'user-1');
    });

    test('a failing badge fetch does not affect the chat connection', () async {
      badgeService.globalThrows = const TwitchAuthException(
        'down',
        statusCode: 500,
      );
      badgeService.channelThrows = const TwitchAuthException(
        'down',
        statusCode: 500,
      );
      await seedValidAuth();
      store.authState = TwitchAuthState.loggedIn;
      store.user = FakeTwitchAuthService.user;

      await store.connectChat();

      expect(store.chatConnection, isNot(TwitchChatConnectionState.failed));
      expect(store.chatError, isNull);
    });

    test(
      'connectChat refuses to connect without the Pro entitlement',
      () async {
        store = TwitchChatStore(
          authService: authService,
          eventSubFactory:
              (
                _,
                __,
                ___,
                ____,
                _____,
                ______,
                _______,
                ________,
                _________,
                __________,
              ) => eventSubService,
          badgeStoreResolver: () => badgeStore,
          ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
          isProResolver: () => false,
        );
        await seedValidAuth();
        store.authState = TwitchAuthState.loggedIn;
        store.user = FakeTwitchAuthService.user;

        await store.connectChat();

        expect(eventSubService.connectCalled, isFalse);
        expect(store.chatConnection, TwitchChatConnectionState.disconnected);
      },
    );

    test('logout clears the badge catalog', () async {
      badgeService.globalSets = [FakeTwitchBadgeService.moderatorSet];
      await badgeStore.fetch(accessToken: 'access-1', broadcasterId: 'user-1');
      expect(badgeStore.globalBadges, isNotEmpty);

      await store.logout();

      expect(badgeStore.globalBadges, isEmpty);
      expect(badgeStore.channelBadges, isEmpty);
    });
  });

  group('chatConnectedAt', () {
    late void Function(TwitchEventSubState) emitState;
    late void Function(String) emitRevoked;

    /// A fresh store whose factory captures the callbacks the store hands
    /// to its EventSub service, so the test can drive state/revocation.
    Future<void> loginWithCapturedCallbacks() async {
      store = TwitchChatStore(
        authService: authService,
        eventSubFactory:
            (
              _,
              __,
              ___,
              ____,
              _____,
              ______,
              _______,
              ________,
              onStateChanged,
              onRevoked,
            ) {
              emitState = onStateChanged;
              emitRevoked = onRevoked;
              return eventSubService;
            },
        badgeStoreResolver: () => badgeStore,
        ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
        isProResolver: () => true,
      );
      await store.startLogin();
    }

    test(
      'stamped on live, kept on repeated live, re-stamped after reconnect',
      () async {
        await loginWithCapturedCallbacks();
        expect(store.chatConnectedAt, isNull);

        emitState(TwitchEventSubState.connected);
        final first = store.chatConnectedAt;
        expect(first, isNotNull);

        emitState(TwitchEventSubState.connected);
        expect(store.chatConnectedAt, same(first));

        emitState(TwitchEventSubState.reconnecting);
        emitState(TwitchEventSubState.connected);
        expect(store.chatConnectedAt, isNot(same(first)));
      },
    );

    test('cleared on disconnect', () async {
      await loginWithCapturedCallbacks();
      emitState(TwitchEventSubState.connected);
      expect(store.chatConnectedAt, isNotNull);

      emitState(TwitchEventSubState.disconnected);
      expect(store.chatConnectedAt, isNull);
    });

    test('cleared on subscription failure', () async {
      await loginWithCapturedCallbacks();
      emitState(TwitchEventSubState.connected);
      expect(store.chatConnectedAt, isNotNull);

      emitRevoked('subscription_failed:500');
      expect(store.chatConnection, TwitchChatConnectionState.failed);
      expect(store.chatConnectedAt, isNull);
    });

    test('revoked access wipes the chat like logout does', () async {
      await loginWithCapturedCallbacks();
      emitState(TwitchEventSubState.connected);
      store.appendChatMessageForTest(chatMessage('m1', 'u1'));
      store.applyChatClear();
      expect(store.systemNotices, isNotEmpty);

      emitRevoked('authorization_revoked');
      await pumpEventQueue();

      expect(store.authState, TwitchAuthState.loggedOut);
      expect(store.messages, isEmpty);
      expect(store.systemNotices, isEmpty);
      expect(store.isMessageDeleted('m1'), isFalse);
    });
  });

  group('sendChatMessage', () {
    late FakeTwitchMessageService messageService;

    Future<void> login({List<String>? scopes}) async {
      authService.tokenScopes =
          scopes ?? const ['user:read:chat', 'user:write:chat'];
      messageService = FakeTwitchMessageService();
      store = TwitchChatStore(
        authService: authService,
        eventSubFactory:
            (
              _,
              __,
              ___,
              ____,
              _____,
              ______,
              _______,
              ________,
              _________,
              __________,
            ) => eventSubService,
        badgeStoreResolver: () => badgeStore,
        ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
        isProResolver: () => true,
        messageService: messageService,
      );
      await store.startLogin();
    }

    test('canWriteChat reflects the persisted scopes', () async {
      await login(scopes: const ['user:read:chat']);
      expect(store.canWriteChat, isFalse);

      await login();
      expect(store.canWriteChat, isTrue);
    });

    test('a token from before the stream tools bundle still signs in and '
        'sends; every stream tools getter is off', () async {
      await login(
        scopes: [
          for (final scope in kTwitchChatScopes)
            if (!kTwitchStreamToolsScopes.contains(scope)) scope,
        ],
      );

      expect(store.isLoggedIn, isTrue);
      expect(store.canWriteChat, isTrue);
      expect(store.canModerateChats, isTrue);
      expect(await store.sendChatMessage('still here'), isTrue);
      expect(messageService.lastMessage, 'still here');
      expect(store.canShoutout, isFalse);
      expect(store.canManageBroadcast, isFalse);
      expect(store.canManageRaids, isFalse);
      expect(store.canManagePolls, isFalse);
      expect(store.canManagePredictions, isFalse);
      expect(store.canReadChatters, isFalse);
    });

    test('a token from a sign-in with today\'s scopes has every stream '
        'tools capability', () async {
      await login(scopes: kTwitchChatScopes);

      expect(store.canShoutout, isTrue);
      expect(store.canManageBroadcast, isTrue);
      expect(store.canManageRaids, isTrue);
      expect(store.canManagePolls, isTrue);
      expect(store.canManagePredictions, isTrue);
      expect(store.canReadChatters, isTrue);
    });

    test('sends trimmed text, returns true, clears state', () async {
      await login();

      expect(await store.sendChatMessage('  hello chat  '), isTrue);
      expect(messageService.lastMessage, 'hello chat');
      expect(store.sendingChat, isFalse);
      expect(store.sendChatError, isNull);
    });

    test(
      'returns false without write scope and never calls the service',
      () async {
        await login(scopes: const ['user:read:chat']);

        expect(await store.sendChatMessage('hi'), isFalse);
        expect(messageService.calls, 0);
      },
    );

    test('returns false for empty text and never calls the service', () async {
      await login();

      expect(await store.sendChatMessage('   '), isFalse);
      expect(messageService.calls, 0);
    });

    test('returns false while a send is in flight', () async {
      await login();
      messageService.sendGate = Completer<TwitchSendResult>();

      final first = store.sendChatMessage('one');
      expect(await store.sendChatMessage('two'), isFalse);
      expect(messageService.calls, 1);

      messageService.sendGate!.complete(
        const TwitchSendResult(messageId: 'msg-1', isSent: true),
      );
      expect(await first, isTrue);
      expect(store.sendingChat, isFalse);
    });

    test('dropped message maps the reason and returns false', () async {
      await login();
      messageService.result = const TwitchSendResult(
        messageId: '',
        isSent: false,
        dropReason: TwitchDropReason(code: 'automod_blocked'),
      );

      expect(await store.sendChatMessage('spam'), isFalse);
      expect(store.sendChatError, 'Message held by AutoMod');
      expect(store.sendingChat, isFalse);
    });

    test('dropped without a reason maps to the generic text', () async {
      await login();
      messageService.result = const TwitchSendResult(
        messageId: '',
        isSent: false,
      );

      expect(await store.sendChatMessage('spam'), isFalse);
      expect(store.sendChatError, 'Message not delivered');
    });

    test(
      'dropped with an unknown code surfaces Twitch\'s own message',
      () async {
        await login();
        messageService.result = const TwitchSendResult(
          messageId: '',
          isSent: false,
          dropReason: TwitchDropReason(
            code: 'channel_settings_block',
            message: 'Your message was blocked by the channel settings.',
          ),
        );

        expect(await store.sendChatMessage('spam'), isFalse);
        expect(
          store.sendChatError,
          'Your message was blocked by the channel settings.',
        );
      },
    );

    test(
      'dropped with an unknown code and no message shows the code',
      () async {
        await login();
        messageService.result = const TwitchSendResult(
          messageId: '',
          isSent: false,
          dropReason: TwitchDropReason(code: 'channel_settings_block'),
        );

        expect(await store.sendChatMessage('spam'), isFalse);
        expect(
          store.sendChatError,
          'Message not delivered (channel_settings_block)',
        );
      },
    );

    test('exception maps to the generic error and returns false', () async {
      await login();
      messageService.sendThrows = const TwitchAuthException(
        'nope',
        statusCode: 401,
      );

      expect(await store.sendChatMessage('hi'), isFalse);
      expect(store.sendChatError, 'Could not send - try again');
      expect(store.sendingChat, isFalse);
    });

    test('forwards a set reply target and clears it on success', () async {
      await login();
      store.setReplyTarget(chatMessage('parent-1', 'u7'));

      expect(await store.sendChatMessage('totally agree'), isTrue);
      expect(messageService.lastReplyParentMessageId, 'parent-1');
      expect(store.replyTarget, isNull);
    });

    test('keeps the reply target when the send fails', () async {
      await login();
      final target = chatMessage('parent-1', 'u7');
      store.setReplyTarget(target);
      messageService.sendThrows = const TwitchAuthException(
        'nope',
        statusCode: 401,
      );

      expect(await store.sendChatMessage('hi'), isFalse);
      expect(messageService.lastReplyParentMessageId, 'parent-1');
      expect(store.replyTarget, same(target));
    });

    test('clearReplyTarget cancels a pending reply', () async {
      await login();
      store.setReplyTarget(chatMessage('parent-1', 'u7'));
      store.clearReplyTarget();

      expect(await store.sendChatMessage('hi'), isTrue);
      expect(messageService.lastReplyParentMessageId, isNull);
    });

    test('sends without a reply param when no target is set', () async {
      await login();

      expect(await store.sendChatMessage('hi'), isTrue);
      expect(messageService.lastReplyParentMessageId, isNull);
    });

    test(
      'captures channel and reply before awaiting the access token',
      () async {
        await login();
        store.setReplyTarget(chatMessage('original-reply', 'u7'));
        final pending = store.sendChatMessage('For the original channel');
        store.selectedChannelId = 'other-channel';
        final nextReply = chatMessage('next-reply', 'u8');
        store.setReplyTarget(nextReply);
        expect(await pending, isTrue);
        expect(messageService.lastBroadcasterId, 'user-1');
        expect(messageService.lastReplyParentMessageId, 'original-reply');
        expect(store.replyTarget, same(nextReply));
      },
    );

    test(
      'completion does not clear a newer reply in the same channel',
      () async {
        await login();
        messageService.sendGate = Completer<TwitchSendResult>();
        store.setReplyTarget(chatMessage('original-reply', 'u7'));
        final pending = store.sendChatMessage('First reply');
        await Future<void>.delayed(Duration.zero);
        final nextReply = chatMessage('next-reply', 'u8');
        store.setReplyTarget(nextReply);
        messageService.sendGate!.complete(
          const TwitchSendResult(messageId: 'sent', isSent: true),
        );
        expect(await pending, isTrue);
        expect(store.replyTarget, same(nextReply));
      },
    );

    test('send failure does not belong to a newly selected channel', () async {
      await login();
      messageService.sendGate = Completer<TwitchSendResult>();
      final pending = store.sendChatMessage('Old channel');
      await Future<void>.delayed(Duration.zero);
      store.selectedChannelId = 'other-channel';
      messageService.sendGate!.complete(
        const TwitchSendResult(messageId: '', isSent: false),
      );
      expect(await pending, isFalse);
      expect(store.sendChatError, isNull);
      expect(store.sendingChat, isFalse);
    });

    test('disposing before token resolution prevents dispatch', () async {
      await login();
      final pending = store.sendChatMessage('Cancelled session');
      await store.dispose();
      expect(await pending, isFalse);
      expect(messageService.calls, 0);
    });
  });

  group('third-party emote wiring', () {
    late FakeThirdPartyEmoteService emoteService;
    late ThirdPartyEmoteStore emoteStore;

    setUp(() {
      emoteService = FakeThirdPartyEmoteService();
      emoteStore = ThirdPartyEmoteStore(service: emoteService);
    });

    Future<void> logIn() async {
      await Hive.openBox(HiveKeys.Settings.name);
      store = TwitchChatStore(
        authService: authService,
        eventSubFactory:
            (
              _,
              __,
              ___,
              ____,
              _____,
              ______,
              _______,
              ________,
              _________,
              __________,
            ) => eventSubService,
        badgeStoreResolver: () => badgeStore,
        ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
        isProResolver: () => true,
        emoteStoreResolver: () => emoteStore,
      );
      await store.startLogin();
    }

    test('connect fetches the emote catalogs for the logged-in user', () async {
      await logIn();

      expect(emoteService.sevenTvGlobalCalls, 1);
      expect(emoteService.sevenTvChannelCalls, 1);
      expect(emoteService.bttvGlobalCalls, 1);
      expect(emoteService.bttvChannelCalls, 1);
      expect(emoteService.lastBroadcasterId, FakeTwitchAuthService.user.id);
    });

    test('toggle off at connect skips the fetch', () async {
      await Hive.openBox(HiveKeys.Settings.name);
      await Hive.box(
        HiveKeys.Settings.name,
      ).put(SettingsKeys.TwitchChatThirdPartyEmotes.name, false);

      await logIn();

      expect(emoteService.sevenTvGlobalCalls, 0);
      expect(emoteService.sevenTvChannelCalls, 0);
      expect(emoteService.bttvGlobalCalls, 0);
      expect(emoteService.bttvChannelCalls, 0);
    });

    /// The store is shared with Kick: a Twitch sign-out used to wipe
    /// Kick's channel emotes with it - the catalogs are public data
    test('logout keeps the shared third-party catalogs', () async {
      await logIn();
      emoteStore.globalEmotes[FakeThirdPartyEmoteService.peepo.name] =
          FakeThirdPartyEmoteService.peepo;
      emoteStore.channelEmotes['kick-user'] = {
        FakeThirdPartyEmoteService.monka.name: FakeThirdPartyEmoteService.monka,
      };

      await store.logout();

      expect(emoteStore.globalEmotes, isNotEmpty);
      expect(emoteStore.channelEmotes['kick-user'], isNotEmpty);
    });
  });

  group('first-party emote wiring', () {
    late FakeTwitchEmoteService userEmoteService;
    late TwitchEmoteStore userEmoteStore;

    setUp(() {
      userEmoteService = FakeTwitchEmoteService();
      userEmoteStore = TwitchEmoteStore(service: userEmoteService);
    });

    Future<void> logIn({List<String>? scopes}) async {
      authService.tokenScopes =
          scopes ??
          const ['user:read:chat', 'user:write:chat', 'user:read:emotes'];
      store = TwitchChatStore(
        authService: authService,
        eventSubFactory:
            (
              _,
              __,
              ___,
              ____,
              _____,
              ______,
              _______,
              ________,
              _________,
              __________,
            ) => eventSubService,
        badgeStoreResolver: () => badgeStore,
        ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
        isProResolver: () => true,
        userEmoteStoreResolver: () => userEmoteStore,
      );
      await store.startLogin();
    }

    test('connect fetches the user emote catalog when scoped', () async {
      await logIn();

      expect(store.canReadEmotes, isTrue);
      expect(userEmoteService.calls, 1);
      expect(userEmoteService.lastUserId, FakeTwitchAuthService.user.id);
      expect(userEmoteService.lastBroadcasterId, FakeTwitchAuthService.user.id);
      expect(
        userEmoteService.lastAccessToken,
        FakeTwitchAuthService.token.accessToken,
      );
    });

    test('a pre-upgrade token skips the fetch', () async {
      await logIn(scopes: const ['user:read:chat', 'user:write:chat']);

      expect(store.canReadEmotes, isFalse);
      expect(userEmoteService.calls, 0);
    });

    test('logout clears the catalog', () async {
      await logIn();
      userEmoteStore.channelEmotes.add(FakeTwitchEmoteService.channelEmote);

      await store.logout();

      expect(userEmoteStore.channelEmotes, isEmpty);
      expect(userEmoteStore.globalEmotes, isEmpty);
    });
  });

  group('lifecycle', () {
    test('deleting a visible message tombstones it and bumps the version', () {
      store.appendChatMessageForTest(chatMessage('m1', 'u1'));
      final version = store.lifecycleVersion;

      store.applyMessageDelete(
        const ChatMessageDeleteEvent(
          messageId: 'm1',
          targetUserId: 'u1',
          userName: 'Cool_Mod',
        ),
      );

      expect(store.isMessageDeleted('m1'), isTrue);
      expect(store.lifecycleVersion, version + 1);
    });

    test('deleting an unknown id is a no-op', () {
      store.appendChatMessageForTest(chatMessage('m1', 'u1'));
      final version = store.lifecycleVersion;

      store.applyMessageDelete(
        const ChatMessageDeleteEvent(
          messageId: 'nope',
          targetUserId: 'u1',
          userName: 'Cool_Mod',
        ),
      );

      expect(store.isMessageDeleted('nope'), isFalse);
      expect(store.lifecycleVersion, version);
    });

    test('user purge tombstones only that user and is idempotent', () {
      store.appendChatMessageForTest(chatMessage('m1', 'u1'));
      store.appendChatMessageForTest(chatMessage('m2', 'u2'));
      store.appendChatMessageForTest(chatMessage('m3', 'u2'));

      store.applyClearUserMessages('u2');

      expect(store.isMessageDeleted('m1'), isFalse);
      expect(store.isMessageDeleted('m2'), isTrue);
      expect(store.isMessageDeleted('m3'), isTrue);
      final version = store.lifecycleVersion;

      store.applyClearUserMessages('u2');
      expect(store.lifecycleVersion, version);
    });

    test('a purge and an authored delete reach the session history', () {
      final channel = store.effectiveBroadcasterIdSafe;
      void retain(String id, String user) => history.record(
        platform: ChatHistoryPlatform.twitch,
        channelKey: channel,
        authorKey: user,
        message: chatMessage(id, user),
      );
      retain('old1', 'u2');
      retain('old2', 'u2');
      retain('old3', 'u3');
      final version = store.lifecycleVersion;

      store.applyClearUserMessages('u2');
      List<ChatHistoryEntry> rows(String user) => history.historyFor(
        platform: ChatHistoryPlatform.twitch,
        channelKey: channel,
        authorKey: user,
      );
      expect(rows('u2').every((e) => e.tombstone.isDeleted), isTrue);
      expect(rows('u3').single.tombstone.isDeleted, isFalse);
      expect(
        store.lifecycleVersion,
        greaterThan(version),
        reason: 'open search results redraw through the version',
      );

      /// A delete of a row only the history holds (Twitch names its author)
      store.applyMessageDelete(
        const ChatMessageDeleteEvent(
          messageId: 'old3',
          targetUserId: 'u3',
          userName: 'Cool_Mod',
        ),
      );
      expect(rows('u3').single.tombstone.isDeleted, isTrue);
      expect(rows('u3').single.tombstone.actor, 'Cool_Mod');
    });

    test('a channel.moderate delete of a history-only row and a /clear '
        'reach the session history', () {
      final channel = store.effectiveBroadcasterIdSafe;
      for (final id in ['old1', 'old2']) {
        history.record(
          platform: ChatHistoryPlatform.twitch,
          channelKey: channel,
          authorKey: 'u9',
          message: chatMessage(id, 'u9'),
        );
      }
      List<ChatHistoryEntry> rows() => history.historyFor(
        platform: ChatHistoryPlatform.twitch,
        channelKey: channel,
        authorKey: 'u9',
      );
      final version = store.lifecycleVersion;
      store.applyModerationDelete('old1', 'Cool_Mod');
      expect(rows()[0].tombstone.isDeleted, isTrue);
      expect(rows()[0].tombstone.actor, 'Cool_Mod');
      expect(rows()[1].tombstone.isDeleted, isFalse);
      expect(store.lifecycleVersion, greaterThan(version));

      store.appendChatMessageForTest(chatMessage('live', 'u1'));
      store.applyChatClear();
      expect(rows().every((e) => e.tombstone.isDeleted), isTrue);
    });

    test(
      'chat clear tombstones everything and banners between old and new',
      () {
        store.appendChatMessageForTest(chatMessage('m1', 'u1'));
        store.appendChatMessageForTest(chatMessage('m2', 'u2'));

        store.applyChatClear();

        expect(store.isMessageDeleted('m1'), isTrue);
        expect(store.isMessageDeleted('m2'), isTrue);
        expect(
          store.systemNotices.single.kind,
          ChatSystemNoticeKind.chatCleared,
        );

        store.appendChatMessageForTest(chatMessage('m3', 'u1'));
        final items = store.messagesWithNotices();
        expect(items, hasLength(4));
        expect(items[0], isA<ChatMessageEvent>());
        expect(items[1], isA<ChatMessageEvent>());
        expect(items[2], isA<ChatSystemNotice>());
        expect(items[3], isA<ChatMessageEvent>());
      },
    );

    test('chat clear on an empty chat is a full no-op', () {
      final version = store.lifecycleVersion;

      store.applyChatClear();

      expect(store.systemNotices, isEmpty);
      expect(store.lifecycleVersion, version);
    });

    test('two clears keep banner order in the merged list', () {
      store.appendChatMessageForTest(chatMessage('m1', 'u1'));
      store.applyChatClear();
      store.appendChatMessageForTest(chatMessage('m2', 'u1'));
      store.applyChatClear();

      // runtimeType is the freezed _ChatMessageEvent, so assert with isA.
      final items = store.messagesWithNotices();
      expect(items, hasLength(4));
      expect(items[0], isA<ChatMessageEvent>());
      expect(items[1], isA<ChatSystemNotice>());
      expect(items[2], isA<ChatMessageEvent>());
      expect(items[3], isA<ChatSystemNotice>());
    });

    test('cap eviction prunes the tombstone set', () {
      // kMaxMessages lives on the private _TwitchChatStore — statics don't
      // cross the mixin-application alias, so the cap is literal here (same
      // as the 'message buffer' group above).
      for (var i = 0; i < 500; i++) {
        store.appendChatMessageForTest(chatMessage('m$i', 'u1'));
      }
      store.applyMessageDelete(
        const ChatMessageDeleteEvent(
          messageId: 'm0',
          targetUserId: 'u1',
          userName: 'Cool_Mod',
        ),
      );
      expect(store.isMessageDeleted('m0'), isTrue);
      expect(store.deletedMessageActor('m0'), 'Cool_Mod');

      store.appendChatMessageForTest(chatMessage('m500', 'u1'));

      expect(store.messages, hasLength(500));
      expect(store.isMessageDeleted('m0'), isFalse);
      expect(store.deletedMessageActor('m0'), isNull);
    });

    test('while a reader is scrolled up, rows and their tombstones stay; '
        'release trims both', () {
      for (var i = 0; i < 500; i++) {
        store.appendChatMessageForTest(chatMessage('m$i', 'u1'));
      }
      store.applyMessageDelete(
        const ChatMessageDeleteEvent(
          messageId: 'm0',
          targetUserId: 'u1',
          userName: 'Cool_Mod',
        ),
      );
      store.holdScrollback();
      store.appendChatMessageForTest(chatMessage('m500', 'u1'));
      expect(store.messages, hasLength(501));
      expect(store.isMessageDeleted('m0'), isTrue);

      store.releaseScrollback();
      expect(store.messages, hasLength(500));
      expect(store.messages.first.messageId, 'm1');
      expect(store.isMessageDeleted('m0'), isFalse);
      expect(store.deletedMessageActor('m0'), isNull);
    });

    test('logout clears tombstones, notices and the arrival counter', () async {
      store.appendChatMessageForTest(chatMessage('m1', 'u1'));
      store.applyMessageDelete(
        const ChatMessageDeleteEvent(
          messageId: 'm1',
          targetUserId: 'u1',
          userName: 'Cool_Mod',
        ),
      );
      store.applyChatClear();
      expect(store.systemNotices, isNotEmpty);
      expect(store.deletedMessageActor('m1'), 'Cool_Mod');

      await store.logout();

      expect(store.isMessageDeleted('m1'), isFalse);
      expect(store.deletedMessageActor('m1'), isNull);
      expect(store.systemNotices, isEmpty);

      /// Arrival seq restarted — the merged list has no stale notices.
      store.appendChatMessageForTest(chatMessage('m2', 'u1'));
      expect(store.messagesWithNotices(), hasLength(1));
    });

    test('deleting records the actor; purge and /clear record none', () {
      store.appendChatMessageForTest(chatMessage('m1', 'u1'));
      store.appendChatMessageForTest(chatMessage('m2', 'u2'));
      store.appendChatMessageForTest(chatMessage('m3', 'u3'));

      store.applyMessageDelete(
        const ChatMessageDeleteEvent(
          messageId: 'm1',
          targetUserId: 'u1',
          userName: 'Cool_Mod',
        ),
      );
      store.applyClearUserMessages('u2');
      store.applyChatClear();

      expect(store.deletedMessageActor('m1'), 'Cool_Mod');
      expect(store.deletedMessageActor('m2'), isNull);
      expect(store.deletedMessageActor('m3'), isNull);
      expect(store.deletedMessageActor('nope'), isNull);
    });

    test(
      'a moderate delete tombstones with the actor and bumps the version',
      () {
        store.appendChatMessageForTest(chatMessage('m1', 'u1'));
        final version = store.lifecycleVersion;

        store.applyModerationDelete('m1', 'Cool_Mod');

        expect(store.isMessageDeleted('m1'), isTrue);
        expect(store.deletedMessageActor('m1'), 'Cool_Mod');
        expect(store.lifecycleVersion, version + 1);
      },
    );

    test('message_delete first, moderate later - actor lands with a bump', () {
      store.appendChatMessageForTest(chatMessage('m1', 'u1'));
      store.applyMessageDelete(
        const ChatMessageDeleteEvent(messageId: 'm1', targetUserId: 'u1'),
      );
      expect(store.isMessageDeleted('m1'), isTrue);
      expect(store.deletedMessageActor('m1'), isNull);
      final version = store.lifecycleVersion;

      store.applyModerationDelete('m1', 'Cool_Mod');

      expect(store.deletedMessageActor('m1'), 'Cool_Mod');
      expect(store.lifecycleVersion, version + 1);
    });

    test(
      'moderate first, message_delete later - idempotent single tombstone',
      () {
        store.appendChatMessageForTest(chatMessage('m1', 'u1'));
        store.applyModerationDelete('m1', 'Cool_Mod');
        final version = store.lifecycleVersion;

        store.applyMessageDelete(
          const ChatMessageDeleteEvent(messageId: 'm1', targetUserId: 'u1'),
        );

        expect(store.isMessageDeleted('m1'), isTrue);
        expect(store.deletedMessageActor('m1'), 'Cool_Mod');
        expect(store.lifecycleVersion, version);
      },
    );

    test('a moderate delete for an unknown id is a no-op', () {
      store.appendChatMessageForTest(chatMessage('m1', 'u1'));
      final version = store.lifecycleVersion;

      store.applyModerationDelete('nope', 'Cool_Mod');

      expect(store.isMessageDeleted('nope'), isFalse);
      expect(store.lifecycleVersion, version);
    });

    test('timeout stamps Timed out markers; ban stamps Banned', () {
      store.appendChatMessageForTest(chatMessage('m1', 'u1'));
      store.appendChatMessageForTest(chatMessage('m2', 'u1'));
      store.appendChatMessageForTest(chatMessage('m3', 'u2'));

      store.applyModerationTimeout('u1', const Duration(seconds: 600));

      expect(store.tombstoneInfo('m1')?.kind, ChatTombstoneKind.timedOut);
      expect(
        store.tombstoneInfo('m1')?.timeoutDuration,
        const Duration(seconds: 600),
      );
      expect(store.tombstoneInfo('m2')?.kind, ChatTombstoneKind.timedOut);
      expect(store.isMessageDeleted('m3'), isFalse);

      store.applyModerationBan('u2');
      expect(store.tombstoneInfo('m3')?.kind, ChatTombstoneKind.banned);
    });

    test('clear_user_messages after timeout keeps the Timed out marker', () {
      store.appendChatMessageForTest(chatMessage('m1', 'u1'));
      store.applyModerationTimeout('u1', const Duration(minutes: 10));
      store.applyClearUserMessages('u1');

      expect(store.tombstoneInfo('m1')?.kind, ChatTombstoneKind.timedOut);
    });

    test(
      'clear_user_messages before timeout upgrades Deleted to Timed out',
      () {
        store.appendChatMessageForTest(chatMessage('m1', 'u1'));
        store.applyClearUserMessages('u1');
        expect(store.tombstoneInfo('m1')?.kind, ChatTombstoneKind.deleted);

        store.applyModerationTimeout('u1', const Duration(minutes: 10));
        expect(store.tombstoneInfo('m1')?.kind, ChatTombstoneKind.timedOut);
      },
    );
  });

  group('session history (user card)', () {
    /// chatMessage() lands on broadcaster 'b1' — the logged-out store's
    /// effective id is '' though, so history tests log in / select first
    /// or query by the message's own broadcaster id.
    List<ChatHistoryEntry> historyOf(String userId, [String channel = 'b1']) =>
        history.historyFor(
          platform: ChatHistoryPlatform.twitch,
          channelKey: channel,
          authorKey: userId,
        );

    TwitchChannelRef channelRef(String id) => TwitchChannelRef(
      id: id,
      login: 'login-$id',
      displayName: 'Channel $id',
      addedAt: DateTime.utc(2026, 8, 9),
    );

    /// Rebuilds the store logged in (own channel id 'user-1') with the
    /// history seam — like the multi-channel group's login.
    Future<void> login() async {
      await Hive.openBox(HiveKeys.Settings.name);
      authService.tokenScopes = const ['user:read:chat', 'user:write:chat'];
      store = TwitchChatStore(
        authService: authService,
        eventSubFactory:
            (
              _,
              __,
              ___,
              ____,
              _____,
              ______,
              _______,
              ________,
              _________,
              __________,
            ) => eventSubService,
        badgeStoreResolver: () => badgeStore,
        ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
        isProResolver: () => true,
        chatHistoryResolver: () => history,
      );
      await store.startLogin();
    }

    test('cap eviction retains the full model in history', () {
      for (var i = 0; i < 505; i++) {
        store.appendChatMessageForTest(chatMessage('m$i', 'u${i % 3}'));
      }

      expect(store.messages, hasLength(500));
      expect(history.length, 5);
      final evicted = historyOf('u0');
      expect(evicted.map((e) => (e.message as ChatMessageEvent).messageId), [
        'm0',
        'm3',
      ]);

      /// Full fidelity: the very object the buffer dropped.
      expect(evicted.first.message, isA<ChatMessageEvent>());
      expect(evicted.first.tombstone.isDeleted, isFalse);
    });

    test('history and the live buffer never overlap', () {
      for (var i = 0; i < 505; i++) {
        store.appendChatMessageForTest(chatMessage('m$i', 'u1'));
      }
      final liveIds = store.messages.map((m) => m.messageId).toSet();
      expect(
        historyOf('u1').every(
          (e) => !liveIds.contains((e.message as ChatMessageEvent).messageId),
        ),
        isTrue,
      );
    });

    test('the tombstone snapshot freezes at eviction time', () {
      for (var i = 0; i < 500; i++) {
        store.appendChatMessageForTest(chatMessage('m$i', 'u1'));
      }
      store.applyMessageDelete(
        const ChatMessageDeleteEvent(
          messageId: 'm0',
          targetUserId: 'u1',
          userName: 'Cool_Mod',
        ),
      );

      /// m0 still buffered: nothing retained yet.
      expect(historyOf('u1'), isEmpty);

      store.appendChatMessageForTest(chatMessage('m500', 'u1'));

      /// The buffer forgot the tombstone ([_forgetEvicted]) — the
      /// snapshot kept it.
      expect(store.isMessageDeleted('m0'), isFalse);
      final entry = historyOf('u1').first;
      expect(entry.tombstone.isDeleted, isTrue);
      expect(entry.tombstone.marker, ' -Deleted');
      expect(entry.tombstone.actor, 'Cool_Mod');
    });

    test('a timeout snapshot keeps marker kind and duration', () {
      for (var i = 0; i < 500; i++) {
        store.appendChatMessageForTest(chatMessage('m$i', 'u1'));
      }
      store.applyModerationTimeout('u1', const Duration(minutes: 10));
      store.appendChatMessageForTest(chatMessage('m500', 'u2'));

      expect(historyOf('u1').first.tombstone.marker, ' -Timed out (10m)');
    });

    test('evictions while a reader is scrolled up land in history', () {
      for (var i = 0; i < 500; i++) {
        store.appendChatMessageForTest(chatMessage('m$i', 'u1'));
      }
      store.holdScrollback();
      store.appendChatMessageForTest(chatMessage('m500', 'u1'));
      expect(store.messages, hasLength(501));
      expect(historyOf('u1'), isEmpty);

      /// Release trims back to 500 — the dropped row is retained.
      store.releaseScrollback();
      expect(store.messages, hasLength(500));
      expect(
        historyOf('u1').map((e) => (e.message as ChatMessageEvent).messageId),
        ['m0'],
      );
    });

    test('/clear keeps the history; post-clear evictions carry the '
        'clear\'s tombstone', () {
      for (var i = 0; i < 505; i++) {
        store.appendChatMessageForTest(chatMessage('m$i', 'u1'));
      }
      expect(historyOf('u1'), hasLength(5));

      store.applyChatClear();

      /// The buffer tombstones in place (content-visible) - the history
      /// mirrors it: nothing erased.
      expect(historyOf('u1'), hasLength(5));

      /// A row evicted after the /clear lands in history with the
      /// clear's tombstone frozen into its snapshot (no actor - /clear
      /// never carries one).
      store.appendChatMessageForTest(chatMessage('m505', 'u1'));
      final retained = historyOf('u1');
      expect(retained, hasLength(6));
      expect((retained.last.message as ChatMessageEvent).messageId, 'm5');
      expect(retained.last.tombstone.isDeleted, isTrue);
      expect(retained.last.tombstone.marker, ' -Deleted');
      expect(retained.last.tombstone.actor, isNull);
    });

    test('logout wipes the platform\'s history', () async {
      await authBox().put(
        TwitchAuth.kBoxKey,
        TwitchAuth(
          accessToken: 'access-1',
          refreshToken: 'refresh-1',
          expiresAtMs: DateTime.now().millisecondsSinceEpoch + 3600 * 1000,
          scopes: const ['user:read:chat'],
          userId: 'user-1',
        ),
      );
      for (var i = 0; i < 505; i++) {
        store.appendChatMessageForTest(chatMessage('m$i', 'u1'));
      }
      expect(history.length, 5);

      await store.logout();
      expect(history.length, 0);
    });

    test('removing a channel wipes its history, keeps the rest', () async {
      await login();
      for (var i = 0; i < 505; i++) {
        store.appendChatMessageForTest(
          chatMessage('own$i', 'u1').copyWith(broadcasterUserId: 'user-1'),
        );
      }

      /// addChannel switches to the added channel (adding expresses
      /// intent to view) — the chan-1 appends land in its live buffer.
      await store.addChannel(channelRef('chan-1'));
      for (var i = 0; i < 505; i++) {
        store.appendChatMessageForTest(
          chatMessage('c$i', 'u2').copyWith(broadcasterUserId: 'chan-1'),
        );
      }
      expect(historyOf('u1', 'user-1'), hasLength(5));
      expect(historyOf('u2', 'chan-1'), hasLength(5));

      await store.removeChannel('chan-1');

      expect(historyOf('u2', 'chan-1'), isEmpty);
      expect(historyOf('u1', 'user-1'), hasLength(5));
    });

    test(
      'a channel switch keeps history (per-channel buffers survive)',
      () async {
        await login();
        for (var i = 0; i < 505; i++) {
          store.appendChatMessageForTest(
            chatMessage('m$i', 'u1').copyWith(broadcasterUserId: 'user-1'),
          );
        }

        /// Switch away and back (addChannel switches on its own).
        await store.addChannel(channelRef('chan-1'));
        expect(historyOf('u1', 'user-1'), hasLength(5));

        /// ...and the card query on switch-back merges history + buffer.
        await store.selectChannel(null);
        final rows = store.messagesForChatter('u1');
        expect(rows, hasLength(505));
        expect(rows.first.message.messageId, 'm504');
        expect(rows.last.message.messageId, 'm0');
        expect(
          rows.sublist(0, 500).every((row) => row.tombstoneSnapshot == null),
          isTrue,
        );

        /// The five cap-evicted rows trail the live ones, snapshot attached.
        expect(
          rows.sublist(500).every((row) => row.tombstoneSnapshot != null),
          isTrue,
        );
      },
    );

    test('mid-switch background buffer trims land in history', () async {
      await login();

      /// On chan-1 (addChannel switches), then switch back to the own
      /// channel while arrivals for it land mid-switch: they route into
      /// the own channel's background buffer, which trims at 500 and
      /// retains what it drops.
      await store.addChannel(channelRef('chan-1'));
      eventSubService.onSwitchChannel = (broadcasterId) async {
        for (var i = 0; i < 505; i++) {
          store.appendChatMessageForTest(
            chatMessage('m$i', 'u1').copyWith(broadcasterUserId: 'user-1'),
          );
        }
      };
      await store.selectChannel(null);
      eventSubService.onSwitchChannel = null;

      expect(historyOf('u1', 'user-1'), hasLength(5));
      expect(
        historyOf(
          'u1',
          'user-1',
        ).map((e) => (e.message as ChatMessageEvent).messageId),
        ['m0', 'm1', 'm2', 'm3', 'm4'],
      );
    });
  });

  group('lifecycle wiring', () {
    late void Function(ChatMessageDeleteEvent) emitDelete;
    late void Function(ChatClearUserMessagesEvent) emitPurge;
    late void Function(ChatClearEvent) emitClear;
    late void Function(ChannelModerateEvent) emitModerate;
    late void Function(AutoModMessageHoldEvent) emitAutoModHold;
    late void Function(AutoModMessageUpdateEvent) emitAutoModUpdate;

    /// A fresh store whose factory captures the lifecycle callbacks the
    /// store hands to its EventSub service (chatConnectedAt-group pattern).
    Future<void> loginWithCapturedCallbacks() async {
      store = TwitchChatStore(
        authService: authService,
        eventSubFactory:
            (
              onChatMessage,
              onChatNotification,
              onMessageDelete,
              onClearUserMessages,
              onChatClear,
              onChannelModerate,
              onAutoModMessageHold,
              onAutoModMessageUpdate,
              onStateChanged,
              onRevoked,
            ) {
              emitDelete = onMessageDelete;
              emitPurge = onClearUserMessages;
              emitClear = onChatClear;
              emitModerate = onChannelModerate;
              emitAutoModHold = onAutoModMessageHold;
              emitAutoModUpdate = onAutoModMessageUpdate;
              return eventSubService;
            },
        badgeStoreResolver: () => badgeStore,
        ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
        isProResolver: () => true,
      );
      await store.startLogin();
    }

    test('EventSub lifecycle callbacks drive the store actions', () async {
      await loginWithCapturedCallbacks();
      store.appendChatMessageForTest(chatMessage('m1', 'u1'));
      store.appendChatMessageForTest(chatMessage('m2', 'u2'));

      emitDelete(
        const ChatMessageDeleteEvent(
          messageId: 'm1',
          targetUserId: 'u1',
          userName: 'Cool_Mod',
        ),
      );
      expect(store.isMessageDeleted('m1'), isTrue);
      expect(store.deletedMessageActor('m1'), 'Cool_Mod');
      expect(store.isMessageDeleted('m2'), isFalse);

      emitPurge(const ChatClearUserMessagesEvent(targetUserId: 'u2'));
      expect(store.isMessageDeleted('m2'), isTrue);

      /// The room on screen (the own channel) - another room's clear is
      /// dropped (twitch_room_guard_test)
      emitClear(
        ChatClearEvent(broadcasterUserId: store.effectiveBroadcasterIdSafe),
      );
      expect(store.systemNotices, hasLength(1));
    });

    test('the moderate callback drives the actor reveal', () async {
      await loginWithCapturedCallbacks();
      store.appendChatMessageForTest(chatMessage('m1', 'u1'));

      emitModerate(
        const ChannelModerateEvent(
          action: 'delete',
          moderatorUserName: 'Cool_Mod',
          delete: ModerateDeleteAction(messageId: 'm1'),
        ),
      );

      expect(store.isMessageDeleted('m1'), isTrue);
      expect(store.deletedMessageActor('m1'), 'Cool_Mod');
    });
  });

  group('moderation scope gate', () {
    test(
      'connectChat passes includeModeration: false without the bundle',
      () async {
        authService.tokenScopes = const [
          'user:read:chat',
          'user:write:chat',
          'user:read:emotes',
        ];
        await store.startLogin();

        expect(eventSubService.lastIncludeModeration, isFalse);
      },
    );

    test(
      'connectChat passes includeModeration: true with the full bundle',
      () async {
        authService.tokenScopes = kTwitchModerationScopes;
        await store.startLogin();

        expect(eventSubService.lastIncludeModeration, isTrue);
      },
    );
  });

  group('multi-channel', () {
    late FakeTwitchMessageService messageService;
    late FakeTwitchChannelService channelService;
    late void Function(TwitchEventSubState) emitState;

    TwitchChannelRef ref(String id) => TwitchChannelRef(
      id: id,
      login: 'login-$id',
      displayName: 'Channel $id',
      addedAt: DateTime.utc(2026, 8, 9),
    );

    Box settingsBox() => Hive.box(HiveKeys.Settings.name);

    setUp(() {
      messageService = FakeTwitchMessageService();
      channelService = FakeTwitchChannelService();
    });

    Future<void> login({List<String>? scopes}) async {
      await Hive.openBox(HiveKeys.Settings.name);
      authService.tokenScopes =
          scopes ?? const ['user:read:chat', 'user:write:chat'];
      store = TwitchChatStore(
        authService: authService,
        eventSubFactory:
            (
              _,
              __,
              ___,
              ____,
              _____,
              ______,
              _______,
              ________,
              onStateChanged,
              __________,
            ) {
              emitState = onStateChanged;
              return eventSubService;
            },
        badgeStoreResolver: () => badgeStore,
        ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
        isProResolver: () => true,
        messageService: messageService,
        channelService: channelService,
      );
      await store.startLogin();
      emitState(TwitchEventSubState.connected);
    }

    test(
      'addChannel dedupes by id, persists and selects the channel',
      () async {
        await login();

        await store.addChannel(ref('chan-1'));
        await store.addChannel(ref('chan-1'));

        expect(store.channels.map((entry) => entry.id), ['chan-1']);
        final stored =
            settingsBox().get(SettingsKeys.NativeChatChannels.name) as List;
        expect(stored, hasLength(1));
        expect((stored.single as Map)['id'], 'chan-1');
        expect(
          settingsBox().get(SettingsKeys.SelectedNativeChatChannelId.name),
          'chan-1',
        );
        expect(store.selectedChannelId, 'chan-1');
        expect(store.effectiveBroadcasterId, 'chan-1');
        expect(eventSubService.lastSwitchBroadcasterId, 'chan-1');
      },
    );

    test(
      'channels and selection survive a store restart (settings round-trip)',
      () async {
        await login();
        await store.addChannel(ref('chan-1'));

        final restarted = TwitchChatStore(
          authService: authService,
          eventSubFactory:
              (
                _,
                __,
                ___,
                ____,
                _____,
                ______,
                _______,
                ________,
                _________,
                __________,
              ) => eventSubService,
          badgeStoreResolver: () => badgeStore,
          ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
          isProResolver: () => true,
          channelService: channelService,
        );
        await restarted.init();

        expect(restarted.channels.map((entry) => entry.id), ['chan-1']);
        expect(restarted.selectedChannelId, 'chan-1');
        expect(restarted.effectiveBroadcasterId, 'chan-1');

        /// Cold start connects straight into the persisted channel.
        expect(eventSubService.lastBroadcasterId, 'chan-1');
      },
    );

    test('garbage in the settings box degrades to empty/null', () async {
      await Hive.openBox(HiveKeys.Settings.name);
      await settingsBox().put(SettingsKeys.NativeChatChannels.name, [
        'nope',
        42,
        {'id': 1},
      ]);
      await settingsBox().put(
        SettingsKeys.SelectedNativeChatChannelId.name,
        42,
      );

      await login();

      expect(store.channels, isEmpty);
      expect(store.selectedChannelId, isNull);
      expect(store.effectiveBroadcasterId, 'user-1');
    });

    test('switching snapshots and restores per-channel buffers', () async {
      await login();
      store.appendChatMessageForTest(chatMessage('m1', 'u1'));
      store.appendChatMessageForTest(chatMessage('m2', 'u2'));
      store.applyMessageDelete(
        const ChatMessageDeleteEvent(messageId: 'm1', targetUserId: 'u1'),
      );

      await store.selectChannel('chan-1');
      expect(store.selectedChannelId, 'chan-1');
      expect(store.messages, isEmpty);
      expect(store.isMessageDeleted('m1'), isFalse);

      store.appendChatMessageForTest(chatMessage('m9', 'u9'));

      await store.selectChannel(null);
      expect(store.messages.map((message) => message.messageId), ['m1', 'm2']);
      expect(store.isMessageDeleted('m1'), isTrue);

      await store.selectChannel('chan-1');
      expect(store.messages.map((message) => message.messageId), ['m9']);
    });

    test('selectChannel clears a pending reply target', () async {
      await login();
      store.setReplyTarget(chatMessage('parent-1', 'u7'));
      expect(store.replyTarget, isNotNull);

      await store.selectChannel('chan-1');
      expect(store.replyTarget, isNull);
    });

    test('overlapping switches run one at a time and the latest pick '
        'wins - no buffer filed under the wrong channel', () async {
      await login();
      store.appendChatMessageForTest(chatMessage('own-1', 'u1'));
      final gate = Completer<void>();
      final switched = <String>[];
      eventSubService.onSwitchChannel = (broadcasterId) async {
        switched.add(broadcasterId);
        if (switched.length == 1) await gate.future;
      };

      final first = store.selectChannel('chan-1');
      final skipped = store.selectChannel('chan-2');
      final last = store.selectChannel(null);
      await pumpEventQueue();
      expect(switched, ['chan-1']);

      gate.complete();
      await Future.wait([first, skipped, last]);
      eventSubService.onSwitchChannel = null;

      expect(switched, ['chan-1', 'user-1']);
      expect(store.selectedChannelId, isNull);
      expect(store.messages.map((message) => message.messageId), ['own-1']);

      await store.selectChannel('chan-1');
      expect(store.messages, isEmpty);
    });

    test('selectChannel keeps mid-switch arrivals for both channels', () async {
      await login();
      await store.addChannel(ref('chan-1'));
      await store.selectChannel(null);
      store.appendChatMessageForTest(
        chatMessage('own-1', 'u1').copyWith(broadcasterUserId: 'user-1'),
      );

      eventSubService.onSwitchChannel = (broadcasterId) async {
        expect(broadcasterId, 'chan-1');
        store.appendChatMessageForTest(
          chatMessage('new-live', 'u2').copyWith(broadcasterUserId: 'chan-1'),
        );
        store.appendChatMessageForTest(
          chatMessage('old-late', 'u3').copyWith(broadcasterUserId: 'user-1'),
        );
      };

      await store.selectChannel('chan-1');
      eventSubService.onSwitchChannel = null;
      expect(store.messages.map((message) => message.messageId), ['new-live']);
      expect(store.chatConnection, isNot(TwitchChatConnectionState.failed));

      await store.selectChannel(null);
      expect(store.messages.map((message) => message.messageId), [
        'own-1',
        'old-late',
      ]);
    });

    test('the chat bar shows connecting during a switch, live after', () async {
      await login();
      expect(store.chatConnection, TwitchChatConnectionState.live);

      await store.selectChannel('chan-1');
      expect(store.chatConnection, TwitchChatConnectionState.connecting);

      emitState(TwitchEventSubState.connected);
      expect(store.chatConnection, TwitchChatConnectionState.live);
    });

    test('selectChannel no-ops when unchanged or logged out', () async {
      await store.selectChannel('chan-1');
      expect(eventSubService.switchChannelCalls, 0);

      await login();
      await store.selectChannel(null);
      expect(eventSubService.switchChannelCalls, 0);
    });

    test(
      'removeChannel drops the channel, its buffer and falls back to own',
      () async {
        await login();
        await store.addChannel(ref('chan-1'));
        store.appendChatMessageForTest(chatMessage('m9', 'u9'));
        expect(store.selectedChannelId, 'chan-1');

        await store.removeChannel('chan-1');

        expect(store.channels, isEmpty);
        expect(
          settingsBox().get(SettingsKeys.NativeChatChannels.name),
          isEmpty,
        );
        expect(
          settingsBox().get(SettingsKeys.SelectedNativeChatChannelId.name),
          isNull,
        );
        expect(store.selectedChannelId, isNull);
        expect(eventSubService.lastSwitchBroadcasterId, 'user-1');

        /// The buffer was dropped — re-adding starts with an empty chat.
        await store.addChannel(ref('chan-1'));
        expect(store.messages, isEmpty);
      },
    );

    test('connectChat subscribes to the selected channel', () async {
      await login();
      await store.addChannel(ref('chan-1'));

      await store.connectChat();

      expect(eventSubService.lastBroadcasterId, 'chan-1');
    });

    test(
      'live poll batches own + saved channels and syncs selection',
      () async {
        await login();
        await store.addChannel(ref('chan-1'));
        await store.addChannel(ref('chan-2'));
        channelService.liveStreams = {'user-1': 10, 'chan-2': 2500};

        await store.refreshSelectedChannelLive();

        expect(
          channelService.lastLiveBroadcasterIds,
          containsAll(['user-1', 'chan-1', 'chan-2']),
        );
        expect(store.channelLiveViewers['user-1'], 10);
        expect(store.channelLiveViewers['chan-2'], 2500);
        expect(store.channelLiveViewers.containsKey('chan-1'), isFalse);
        expect(store.isChannelLive(null), isTrue);
        expect(store.isChannelLive('chan-2'), isTrue);
        expect(store.isChannelLive('chan-1'), isFalse);

        /// Selected is chan-2 (last add) — header fields mirror the map.
        expect(store.selectedChannelIsLive, isTrue);
        expect(store.selectedChannelViewerCount, 2500);
      },
    );

    test('stream.online / offline flip the selected channel right away; '
        'the store wires the callback into EventSub', () async {
      await login();
      await store.addChannel(ref('chan-1'));
      expect(eventSubService.onStreamStatus, isNotNull);
      expect(store.selectedChannelIsLive, isFalse);

      channelService.liveStreams = {'chan-1': 777};
      eventSubService.onStreamStatus!(true);
      expect(store.selectedChannelIsLive, isTrue);
      expect(store.liveStateForChannel('chan-1'), isTrue);

      /// The follow-up poll fills in the viewers.
      for (var i = 0; i < 200 && store.selectedChannelViewerCount != 777; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      expect(store.selectedChannelViewerCount, 777);

      eventSubService.onStreamStatus!(false);
      expect(store.selectedChannelIsLive, isFalse);
      expect(store.liveStateForChannel('chan-1'), isFalse);
      expect(store.selectedChannelViewerCount, isNull);
    });

    test('sendChatMessage targets the effective broadcaster', () async {
      await login();
      await store.selectChannel('chan-9');

      expect(await store.sendChatMessage('hi'), isTrue);
      expect(messageService.lastSenderId, 'user-1');
      expect(messageService.lastBroadcasterId, 'chan-9');
    });

    test('login populates the moderated set when scoped', () async {
      channelService.moderatedChannels = [ref('chan-mod')];
      await login(
        scopes: const ['user:read:chat', 'user:read:moderated_channels'],
      );
      await pumpEventQueue();

      expect(channelService.moderatedCalls, 1);
      expect(channelService.lastModeratedUserId, 'user-1');
      expect(store.moderatedChannelIds, contains('chan-mod'));
    });

    test('a failing moderated fetch degrades to an empty set', () async {
      channelService.moderatedThrows = const TwitchAuthException(
        'down',
        statusCode: 500,
      );
      await login(
        scopes: const ['user:read:chat', 'user:read:moderated_channels'],
      );
      await pumpEventQueue();

      expect(store.moderatedChannelIds, isEmpty);
      expect(store.chatConnection, isNot(TwitchChatConnectionState.failed));
    });

    test('a pre-upgrade token skips the moderated fetch', () async {
      await login(scopes: const ['user:read:chat']);
      await pumpEventQueue();

      expect(channelService.moderatedCalls, 0);
    });

    test(
      'gating - own / moderated / other channel with manage scopes',
      () async {
        await login(
          scopes: const [
            'user:read:chat',
            'user:write:chat',
            'moderator:manage:chat_messages',
            'moderator:manage:banned_users',
          ],
        );
        store.moderatedChannelIds.add('chan-mod');

        /// Own channel counts as full-mod implicitly.
        expect(store.canModerateSelectedChannel, isTrue);

        await store.selectChannel('chan-mod');
        expect(store.canModerateSelectedChannel, isTrue);

        await store.selectChannel('chan-other');
        expect(store.canModerateSelectedChannel, isFalse);
      },
    );

    test('gating - pre-upgrade token cannot moderate anywhere', () async {
      await login(
        scopes: const ['user:read:chat', 'user:read:moderated_channels'],
      );
      store.moderatedChannelIds.add('chan-mod');

      expect(store.canModerateSelectedChannel, isFalse);

      await store.selectChannel('chan-mod');
      expect(store.canModerateSelectedChannel, isFalse);
    });

    test('repeat delete events for the same id apply once', () {
      store.appendChatMessageForTest(chatMessage('m1', 'u1'));
      store.applyMessageDelete(
        const ChatMessageDeleteEvent(messageId: 'm1', targetUserId: 'u1'),
      );
      final version = store.lifecycleVersion;

      store.applyMessageDelete(
        const ChatMessageDeleteEvent(messageId: 'm1', targetUserId: 'u1'),
      );

      expect(store.lifecycleVersion, version);
      expect(store.isMessageDeleted('m1'), isTrue);
    });

    test(
      'a duplicate /clear does not double-banner; a real second one does',
      () {
        store.appendChatMessageForTest(chatMessage('m1', 'u1'));
        store.applyChatClear();
        expect(store.systemNotices, hasLength(1));

        /// Same arrival seq = same /clear delivered twice — deduped.
        store.applyChatClear();
        expect(store.systemNotices, hasLength(1));

        /// Messages after the clear move the seq — a genuine second /clear.
        store.appendChatMessageForTest(chatMessage('m2', 'u1'));
        store.applyChatClear();
        expect(store.systemNotices, hasLength(2));
      },
    );
  });

  group('mod actions', () {
    late FakeTwitchModerationService moderationService;

    setUp(() {
      moderationService = FakeTwitchModerationService();
    });

    /// Own channel with manage scopes by default — the local user counts
    /// as a full mod there.
    Future<void> login({List<String>? scopes}) async {
      await Hive.openBox(HiveKeys.Settings.name);
      authService.tokenScopes =
          scopes ??
          const [
            'user:read:chat',
            'user:write:chat',
            'moderator:manage:chat_messages',
            'moderator:manage:banned_users',
          ];
      store = TwitchChatStore(
        authService: authService,
        eventSubFactory:
            (
              _,
              __,
              ___,
              ____,
              _____,
              ______,
              _______,
              ________,
              _________,
              __________,
            ) => eventSubService,
        badgeStoreResolver: () => badgeStore,
        ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
        isProResolver: () => true,
        moderationService: moderationService,
      );
      await store.startLogin();
    }

    test('deleteMessage hits the service and tombstones locally with self '
        'as actor', () async {
      await login();
      final event = chatMessage('m1', 'u1');
      store.appendChatMessageForTest(event);

      final ok = await store.deleteMessage(event);

      expect(ok, isTrue);
      expect(moderationService.deleteCalls, 1);
      expect(moderationService.lastDeleteBroadcasterId, 'user-1');
      expect(moderationService.lastDeleteModeratorId, 'user-1');
      expect(moderationService.lastDeleteMessageId, 'm1');
      expect(store.isMessageDeleted('m1'), isTrue);
      expect(store.deletedMessageActor('m1'), 'Kounex');
    });

    test('the EventSub echoes of a local delete do not double-apply', () async {
      await login();
      final event = chatMessage('m1', 'u1');
      store.appendChatMessageForTest(event);
      await store.deleteMessage(event);
      final version = store.lifecycleVersion;

      /// channel.chat.message_delete echo — same dedup key, skipped.
      store.applyMessageDelete(
        const ChatMessageDeleteEvent(messageId: 'm1', targetUserId: 'u1'),
      );
      expect(store.lifecycleVersion, version);

      /// channel.moderate delete echo — same actor, skipped too.
      store.applyModerationDelete('m1', 'Kounex');
      expect(store.lifecycleVersion, version);
      expect(store.deletedMessageActor('m1'), 'Kounex');
    });

    test('timeoutUser hits the service with the duration and purges '
        'locally', () async {
      await login();
      store.appendChatMessageForTest(chatMessage('m1', 'u1'));
      store.appendChatMessageForTest(chatMessage('m2', 'u2'));
      store.appendChatMessageForTest(chatMessage('m3', 'u2'));

      final ok = await store.timeoutUser('u2', 600);

      expect(ok, isTrue);
      expect(moderationService.banCalls, 1);
      expect(moderationService.lastBanBroadcasterId, 'user-1');
      expect(moderationService.lastBanModeratorId, 'user-1');
      expect(moderationService.lastBanUserId, 'u2');
      expect(moderationService.lastBanDurationSeconds, 600);
      expect(store.isMessageDeleted('m1'), isFalse);
      expect(store.isMessageDeleted('m2'), isTrue);
      expect(store.isMessageDeleted('m3'), isTrue);
    });

    test('banUser omits the duration; the purge echo is deduped', () async {
      await login();
      store.appendChatMessageForTest(chatMessage('m1', 'u2'));

      final ok = await store.banUser('u2');

      expect(ok, isTrue);
      expect(moderationService.lastBanUserId, 'u2');
      expect(moderationService.lastBanDurationSeconds, isNull);
      expect(store.isMessageDeleted('m1'), isTrue);

      /// clear_user_messages echo of the ban — same dedup key, skipped.
      final version = store.lifecycleVersion;
      store.applyClearUserMessages('u2');
      expect(store.lifecycleVersion, version);
    });

    test('failures return false and leave local state untouched', () async {
      await login();
      final event = chatMessage('m1', 'u1');
      store.appendChatMessageForTest(event);
      final version = store.lifecycleVersion;

      moderationService.deleteThrows = const TwitchAuthException('down');
      expect(await store.deleteMessage(event), isFalse);
      expect(store.isMessageDeleted('m1'), isFalse);

      moderationService.banThrows = const TwitchAuthException('down');
      expect(await store.timeoutUser('u1', 600), isFalse);
      expect(store.isMessageDeleted('m1'), isFalse);
      expect(store.lifecycleVersion, version);
    });

    test(
      'gated off without manage scopes and in non-moderated channels',
      () async {
        await login(scopes: const ['user:read:chat']);
        expect(await store.deleteMessage(chatMessage('m1', 'u1')), isFalse);

        /// Manage scopes, but the selected channel is not moderated.
        await login();
        store.selectedChannelId = 'chan-other';
        expect(store.canModerateSelectedChannel, isFalse);
        expect(await store.banUser('u1'), isFalse);
        expect(moderationService.banCalls, 0);
        expect(moderationService.deleteCalls, 0);
      },
    );
  });

  group('accessTokenForRead (user card)', () {
    Future<void> restore({required int expiresAtMs}) async {
      await authBox().put(
        TwitchAuth.kBoxKey,
        TwitchAuth(
          accessToken: 'old-token',
          refreshToken: 'refresh-1',
          expiresAtMs: expiresAtMs,
          scopes: const ['user:read:chat'],
          userId: 'user-1',
          userLogin: 'kounex',
        ),
      );
      await store.init();
      authService.refreshCalls = 0;
    }

    test('a token about to expire is refreshed, not handed out raw', () async {
      await restore(
        expiresAtMs: DateTime.now().millisecondsSinceEpoch + 3600 * 1000,
      );
      final auth = authBox().get(TwitchAuth.kBoxKey)!;
      auth.expiresAtMs = DateTime.now().millisecondsSinceEpoch + 1000;
      await auth.save();

      final token = await store.accessTokenForRead();

      expect(authService.refreshCalls, 1);
      expect(token, isNot('old-token'));
      expect(token, authBox().get(TwitchAuth.kBoxKey)!.accessToken);
    });

    test('a failed refresh returns null', () async {
      await restore(
        expiresAtMs: DateTime.now().millisecondsSinceEpoch + 3600 * 1000,
      );
      final auth = authBox().get(TwitchAuth.kBoxKey)!;
      auth.expiresAtMs = 0;
      await auth.save();
      authService.failRefreshWith = const TwitchAuthException(
        'Token refresh failed (503)',
        statusCode: 503,
      );

      expect(await store.accessTokenForRead(), isNull);
    });

    test('logged out → null, no refresh', () async {
      expect(await store.accessTokenForRead(), isNull);
      expect(authService.refreshCalls, 0);
    });
  });

  group('token refresh across sessions', () {
    Future<TwitchAuth> restoreExpiring() async {
      await authBox().put(
        TwitchAuth.kBoxKey,
        TwitchAuth(
          accessToken: 'old-token',
          refreshToken: 'refresh-old',
          expiresAtMs: DateTime.now().millisecondsSinceEpoch + 3600 * 1000,
          scopes: const ['user:read:chat'],
          userId: 'user-1',
          userLogin: 'kounex',
        ),
      );
      await store.init();
      final auth = authBox().get(TwitchAuth.kBoxKey)!;
      auth.expiresAtMs = 0;
      await auth.save();
      authService.refreshCalls = 0;
      return auth;
    }

    test('a dead refresh from a logged-out session leaves the new login '
        'alone', () async {
      await restoreExpiring();
      final gate = authService.refreshGate = Completer<void>();
      authService.failRefreshWith = const TwitchAuthException(
        'Token refresh failed (400)',
        statusCode: 400,
      );
      final stale = store.connectChat();
      await pumpEventQueue();

      authService.refreshGate = null;
      await store.logout();
      await store.startLogin();
      await pumpEventQueue();
      final fresh = authBox().get(TwitchAuth.kBoxKey);
      expect(store.authState, TwitchAuthState.loggedIn);
      expect(fresh, isNotNull);

      gate.complete();
      await stale;
      await pumpEventQueue();

      expect(store.authState, TwitchAuthState.loggedIn);
      expect(store.authError, isNull);
      expect(authBox().get(TwitchAuth.kBoxKey), same(fresh));
    });

    test('a late refresh success from a logged-out session doesn\'t '
        'overwrite the new login', () async {
      await restoreExpiring();
      authService.refreshedAccessToken = 'access-old-refreshed';
      final gate = authService.refreshGate = Completer<void>();
      final stale = store.accessTokenForRead();
      await pumpEventQueue();

      authService
        ..refreshGate = null
        ..refreshedAccessToken = null;
      await store.logout();
      await store.startLogin();
      await pumpEventQueue();
      final fresh = authBox().get(TwitchAuth.kBoxKey)!;

      gate.complete();
      expect(await stale, isNull);
      await pumpEventQueue();

      expect(authBox().get(TwitchAuth.kBoxKey), same(fresh));
      expect(fresh.accessToken, 'access-1');
    });

    test('a new session does not join the old session\'s refresh', () async {
      await restoreExpiring();
      final gate = authService.refreshGate = Completer<void>();
      final stale = store.accessTokenForRead();
      await pumpEventQueue();

      await authBox().put(
        TwitchAuth.kBoxKey,
        TwitchAuth(
          accessToken: 'new-token',
          refreshToken: 'refresh-new',
          expiresAtMs: 0,
          scopes: const ['user:read:chat'],
          userId: 'user-1',
          userLogin: 'kounex',
        ),
      );
      authService
        ..refreshGate = null
        ..refreshedAccessToken = 'new-refreshed';
      final fresh = await store.accessTokenForRead();

      expect(fresh, 'new-refreshed');
      expect(authService.refreshCalls, 2);
      expect(authService.lastRefreshToken, 'refresh-new');

      gate.complete();
      expect(await stale, isNull);
      expect(authBox().get(TwitchAuth.kBoxKey)!.accessToken, 'new-refreshed');
    });
  });

  group('pinned messages', () {
    late FakeTwitchModerationService moderationService;

    setUp(() {
      moderationService = FakeTwitchModerationService();
    });

    /// Own channel with manage scopes by default — connectChat fires the
    /// initial pin refresh, so tests start from [pinnedSample] loaded.
    Future<void> login({List<String>? scopes}) async {
      await Hive.openBox(HiveKeys.Settings.name);
      authService.tokenScopes =
          scopes ??
          const [
            'user:read:chat',
            'user:write:chat',
            'moderator:manage:chat_messages',
            'moderator:manage:banned_users',
          ];
      store = TwitchChatStore(
        authService: authService,
        eventSubFactory:
            (
              _,
              __,
              ___,
              ____,
              _____,
              ______,
              _______,
              ________,
              _________,
              __________,
            ) => eventSubService,
        badgeStoreResolver: () => badgeStore,
        ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
        isProResolver: () => true,
        moderationService: moderationService,
      );
      await store.startLogin();
      await pumpEventQueue();
    }

    test('connect fetches the pinned message for the own channel', () async {
      await login();

      expect(moderationService.getPinnedCalls, 1);
      expect(moderationService.lastPinnedBroadcasterId, 'user-1');
      expect(moderationService.lastPinnedModeratorId, 'user-1');
      expect(store.pinnedMessage?.messageId, 'msg-pinned');
    });

    test('empty data leaves pinnedMessage null', () async {
      moderationService.pinnedMessageResult = null;
      await login();

      expect(store.pinnedMessage, isNull);
    });

    test('a pre-upgrade token skips the pin fetch', () async {
      await login(scopes: const ['user:read:chat']);

      expect(moderationService.getPinnedCalls, 0);
      expect(store.pinnedMessage, isNull);
    });

    test('the moderation read bundle is enough to fetch pins', () async {
      await login(scopes: const ['user:read:chat', ...kTwitchModerationScopes]);

      expect(moderationService.getPinnedCalls, 1);
      expect(store.pinnedMessage?.messageId, 'msg-pinned');
    });

    test('a non-moderated selected channel skips the pin fetch', () async {
      await login();
      moderationService.getPinnedCalls = 0;

      store.selectedChannelId = 'chan-other';
      await store.refreshPinnedMessage();

      expect(moderationService.getPinnedCalls, 0);
    });

    test('a refresh failure keeps the previous pin', () async {
      await login();
      moderationService.getPinnedThrows = const TwitchAuthException('down');

      await store.refreshPinnedMessage();

      expect(store.pinnedMessage?.messageId, 'msg-pinned');
    });

    test('pinMessage pins and refetches the pin', () async {
      moderationService.pinnedMessageResult = null;
      await login();
      expect(store.pinnedMessage, isNull);

      final ok = await store.pinMessage(chatMessage('m1', 'u1'));

      expect(ok, isTrue);
      expect(moderationService.pinCalls, 1);
      expect(moderationService.lastPinMessageId, 'm1');
      expect(moderationService.lastPinnedBroadcasterId, 'user-1');

      /// The post-pin refresh picks up the new pin.
      expect(store.pinnedMessage?.messageId, 'm1');
    });

    test('pinMessage failure returns false and keeps the state', () async {
      moderationService.pinnedMessageResult = null;
      await login();
      moderationService.pinThrows = const TwitchAuthException('down');

      final ok = await store.pinMessage(chatMessage('m1', 'u1'));

      expect(ok, isFalse);
      expect(store.pinnedMessage, isNull);
    });

    test('pinMessage is gated off without manage scopes', () async {
      await login(scopes: const ['user:read:chat', ...kTwitchModerationScopes]);

      expect(await store.pinMessage(chatMessage('m1', 'u1')), isFalse);
      expect(moderationService.pinCalls, 0);
    });

    test('unpinMessage unpins and clears the banner state', () async {
      await login();
      expect(store.pinnedMessage, isNotNull);

      final ok = await store.unpinMessage();

      expect(ok, isTrue);
      expect(moderationService.unpinCalls, 1);
      expect(moderationService.lastUnpinMessageId, 'msg-pinned');
      expect(store.pinnedMessage, isNull);
    });

    test('unpinMessage failure keeps the pin', () async {
      await login();
      moderationService.unpinThrows = const TwitchAuthException('down');

      final ok = await store.unpinMessage();

      expect(ok, isFalse);
      expect(store.pinnedMessage?.messageId, 'msg-pinned');
    });

    test('unpinMessage without an active pin is a no-op', () async {
      moderationService.pinnedMessageResult = null;
      await login();

      expect(await store.unpinMessage(), isFalse);
      expect(moderationService.unpinCalls, 0);
    });

    test(
      'a channel switch clears the pin and refetches for the new channel',
      () async {
        await login();
        store.moderatedChannelIds.add('chan-mod');
        moderationService.getPinnedCalls = 0;

        await store.selectChannel('chan-mod');
        await pumpEventQueue();

        expect(moderationService.getPinnedCalls, 1);
        expect(moderationService.lastPinnedBroadcasterId, 'chan-mod');
        expect(store.pinnedMessage?.messageId, 'msg-pinned');
      },
    );

    TwitchPinnedMessage pinIn(String broadcasterId, String messageId) =>
        TwitchPinnedMessage(
          messageId: messageId,
          broadcasterId: broadcasterId,
          senderUserId: 'user-2',
          senderUserLogin: 'chatter',
          senderUserName: 'Chatter',
          pinnedByUserId: broadcasterId,
          pinnedByUserLogin: 'owner',
          pinnedByUserName: 'Owner',
          message: const ChatMessageText(text: 'pinned'),
        );

    test('a pin fetch that lands after a switch never shows in the new '
        'channel', () async {
      await login();
      store.moderatedChannelIds.add('chan-mod');

      /// A's refresh is out when the user switches to B (nothing pinned).
      moderationService.pinnedMessageResult = pinIn('user-1', 'pin-a');
      final gate = moderationService.getPinnedGate = Completer<void>();
      final stale = store.refreshPinnedMessage();
      await pumpEventQueue();
      moderationService
        ..getPinnedGate = null
        ..pinnedMessageResult = null;
      await store.selectChannel('chan-mod');
      await pumpEventQueue();
      expect(moderationService.lastPinnedBroadcasterId, 'chan-mod');
      expect(store.pinnedMessage, isNull);

      gate.complete();
      await stale;

      expect(store.pinnedMessage, isNull);
    });

    test('a fetch that lands after an unpin does not bring the pin '
        'back', () async {
      await login();
      expect(store.pinnedMessage?.messageId, 'msg-pinned');

      /// An older refresh still carries the pin when the unpin finishes.
      final gate = moderationService.getPinnedGate = Completer<void>();
      final stale = store.refreshPinnedMessage();
      await pumpEventQueue();
      moderationService.getPinnedGate = null;
      expect(await store.unpinMessage(), isTrue);
      expect(store.pinnedMessage, isNull);

      gate.complete();
      await stale;

      expect(store.pinnedMessage, isNull);
    });

    test('an unpin that finishes after a switch leaves the new channel\'s '
        'pin alone', () async {
      await login();
      store.moderatedChannelIds.add('chan-mod');

      final gate = moderationService.unpinGate = Completer<void>();
      final unpin = store.unpinMessage();
      await pumpEventQueue();
      expect(moderationService.lastPinnedBroadcasterId, 'user-1');
      moderationService.pinnedMessageResult = pinIn('chan-mod', 'pin-b');
      await store.selectChannel('chan-mod');
      await pumpEventQueue();
      expect(store.pinnedMessage?.messageId, 'pin-b');

      gate.complete();
      expect(await unpin, isTrue);

      expect(store.pinnedMessage?.messageId, 'pin-b');
    });

    test('a pin sent before a switch goes to the channel it was made '
        'in', () async {
      moderationService.pinnedMessageResult = null;
      await login();
      store.moderatedChannelIds.add('chan-mod');

      /// The switch lands while the pin waits for its token.
      final pin = store.pinMessage(chatMessage('m1', 'u1'));
      await store.selectChannel('chan-mod');
      expect(await pin, isTrue);
      await pumpEventQueue();

      expect(moderationService.pinCalls, 1);
      expect(moderationService.lastPinMessageId, 'm1');
      expect(moderationService.lastPinBroadcasterId, 'user-1');
    });

    test('logout clears the pinned message', () async {
      await login();
      expect(store.pinnedMessage, isNotNull);

      await store.logout();

      expect(store.pinnedMessage, isNull);
    });
  });

  group('ban inbox', () {
    late FakeTwitchModerationService moderationService;

    setUp(() {
      moderationService = FakeTwitchModerationService();
    });

    /// Own channel with manage scopes by default.
    Future<void> login({List<String>? scopes}) async {
      await Hive.openBox(HiveKeys.Settings.name);
      authService.tokenScopes =
          scopes ??
          const [
            'user:read:chat',
            'user:write:chat',
            'moderator:manage:chat_messages',
            'moderator:manage:banned_users',
            ...kTwitchModerationScopes,
          ];
      store = TwitchChatStore(
        authService: authService,
        eventSubFactory:
            (
              _,
              __,
              ___,
              ____,
              _____,
              ______,
              _______,
              ________,
              _________,
              __________,
            ) => eventSubService,
        badgeStoreResolver: () => badgeStore,
        ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
        isProResolver: () => true,
        moderationService: moderationService,
      );
      await store.startLogin();
      await pumpEventQueue();
    }

    test('refresh loads banned users and pending requests', () async {
      await login();

      await store.refreshBanInbox();

      expect(moderationService.getBansCalls, 1);
      expect(moderationService.unbanRequestsCalls, 1);
      expect(store.bannedUsers.map((user) => user.userId), ['bad-1']);
      expect(store.unbanRequests.map((request) => request.id), ['req-1']);
      expect(store.banInboxLoading, isFalse);
      expect(store.banInboxError, isNull);
    });

    test('a pre-upgrade token skips the fetch', () async {
      await login(scopes: const ['user:read:chat']);

      await store.refreshBanInbox();

      expect(moderationService.getBansCalls, 0);
      expect(moderationService.unbanRequestsCalls, 0);
      expect(store.bannedUsers, isEmpty);
      expect(store.unbanRequests, isEmpty);
    });

    test('a moderated channel loads only the requests (the ban list is '
        'own-channel-only)', () async {
      await login();
      store.moderatedChannelIds.add('chan-mod');
      await store.selectChannel('chan-mod');
      await pumpEventQueue();

      await store.refreshBanInbox();

      expect(moderationService.getBansCalls, 0);
      expect(moderationService.unbanRequestsCalls, 1);
      expect(store.bannedUsers, isEmpty);
      expect(store.unbanRequests, hasLength(1));
    });

    test('a failure sets banInboxError and keeps the lists', () async {
      await login();
      await store.refreshBanInbox();
      moderationService.getBansThrows = const TwitchAuthException('down');

      await store.refreshBanInbox();

      expect(store.banInboxError, isNotNull);
      expect(store.banInboxLoading, isFalse);
      expect(store.bannedUsers, hasLength(1));
    });

    test('unbanUser unbans and drops the user from both lists', () async {
      await login();
      await store.refreshBanInbox();

      final ok = await store.unbanUser('bad-1');

      expect(ok, isTrue);
      expect(moderationService.unbanCalls, 1);
      expect(moderationService.lastUnbanUserId, 'bad-1');
      expect(store.bannedUsers, isEmpty);
      expect(store.unbanRequests, isEmpty);
    });

    test('unbanUser failure keeps the lists', () async {
      await login();
      await store.refreshBanInbox();
      moderationService.unbanThrows = const TwitchAuthException('down');

      final ok = await store.unbanUser('bad-1');

      expect(ok, isFalse);
      expect(store.bannedUsers, hasLength(1));
      expect(store.unbanRequests, hasLength(1));
    });

    test('unbanUser is gated off without manage scopes', () async {
      await login(scopes: const ['user:read:chat', ...kTwitchModerationScopes]);

      expect(await store.unbanUser('bad-1'), isFalse);
      expect(moderationService.unbanCalls, 0);
    });

    test('logout clears the inbox', () async {
      await login();
      await store.refreshBanInbox();
      expect(store.bannedUsers, isNotEmpty);

      await store.logout();

      expect(store.bannedUsers, isEmpty);
      expect(store.unbanRequests, isEmpty);
      expect(store.banInboxError, isNull);
    });
  });

  group('wave 3 mod tooling', () {
    late FakeTwitchModerationService moderationService;
    late void Function(AutoModMessageHoldEvent) emitHold;
    late void Function(AutoModMessageUpdateEvent) emitUpdate;

    const wave3Scopes = [
      'user:read:chat',
      'user:write:chat',
      'moderator:manage:chat_messages',
      'moderator:manage:banned_users',
      'moderator:manage:warnings',
      'moderator:manage:unban_requests',
      'moderator:manage:automod',
      ...kTwitchModerationScopes,
    ];

    AutoModMessageHoldEvent holdEvent(String id) => AutoModMessageHoldEvent(
      messageId: id,
      userId: 'u-bad',
      userLogin: 'troll',
      userName: 'Troll',
      message: const AutoModMessageContent(text: 'bad message'),
      reason: 'automod',
      automod: const AutoModClassification(category: 'aggressive', level: 3),
      heldAt: DateTime.utc(2026, 8, 13, 9, 59),
    );

    setUp(() {
      moderationService = FakeTwitchModerationService();
    });

    /// Own channel with the full wave-3 bundle by default.
    Future<void> login({List<String>? scopes}) async {
      await Hive.openBox(HiveKeys.Settings.name);
      authService.tokenScopes = scopes ?? wave3Scopes;
      store = TwitchChatStore(
        authService: authService,
        eventSubFactory:
            (
              _,
              __,
              ___,
              ____,
              _____,
              ______,
              onAutoModHold,
              onAutoModUpdate,
              _________,
              __________,
            ) {
              emitHold = onAutoModHold;
              emitUpdate = onAutoModUpdate;
              return eventSubService;
            },
        badgeStoreResolver: () => badgeStore,
        ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
        isProResolver: () => true,
        moderationService: moderationService,
      );
      await store.startLogin();
      await pumpEventQueue();
    }

    test('the manage getters follow the token scopes', () async {
      await login(
        scopes: const [
          'user:read:chat',
          'user:write:chat',
          'moderator:manage:chat_messages',
          'moderator:manage:banned_users',
          ...kTwitchModerationScopes,
        ],
      );
      expect(store.canWarnUsers, isFalse);
      expect(store.canManageUnbanRequests, isFalse);
      expect(store.canManageAutoMod, isFalse);
      expect(eventSubService.lastIncludeAutoMod, isFalse);
    });

    test('connectChat passes includeAutoMod with manage:automod', () async {
      await login();

      expect(store.canWarnUsers, isTrue);
      expect(store.canManageUnbanRequests, isTrue);
      expect(store.canManageAutoMod, isTrue);
      expect(eventSubService.lastIncludeAutoMod, isTrue);
    });

    test(
      'resolveUnbanRequest approval drops the request and the ban',
      () async {
        await login();
        await store.refreshBanInbox();

        final ok = await store.resolveUnbanRequest('req-1', approved: true);

        expect(ok, isTrue);
        expect(moderationService.resolveUnbanRequestCalls, 1);
        expect(moderationService.lastResolveUnbanRequestId, 'req-1');
        expect(moderationService.lastResolveUnbanApproved, isTrue);
        expect(store.unbanRequests, isEmpty);
        expect(store.bannedUsers, isEmpty);
      },
    );

    test('resolveUnbanRequest denial keeps the ban list entry', () async {
      await login();
      await store.refreshBanInbox();

      final ok = await store.resolveUnbanRequest('req-1', approved: false);

      expect(ok, isTrue);
      expect(store.unbanRequests, isEmpty);
      expect(store.bannedUsers, hasLength(1));
    });

    test('resolveUnbanRequest failure keeps the lists', () async {
      await login();
      await store.refreshBanInbox();
      moderationService.resolveUnbanRequestThrows = const TwitchAuthException(
        'down',
      );

      final ok = await store.resolveUnbanRequest('req-1', approved: true);

      expect(ok, isFalse);
      expect(store.unbanRequests, hasLength(1));
      expect(store.bannedUsers, hasLength(1));
    });

    test('resolveUnbanRequest is gated without the manage scope', () async {
      await login(
        scopes: const [
          'user:read:chat',
          'moderator:manage:chat_messages',
          'moderator:manage:banned_users',
          ...kTwitchModerationScopes,
        ],
      );

      expect(await store.resolveUnbanRequest('req-1', approved: true), isFalse);
      expect(moderationService.resolveUnbanRequestCalls, 0);
    });

    test('warnUser warns with the trimmed reason', () async {
      await login();

      final ok = await store.warnUser('bad-1', '  spoiling movies  ');

      expect(ok, isTrue);
      expect(moderationService.warnCalls, 1);
      expect(moderationService.lastWarnUserId, 'bad-1');
      expect(moderationService.lastWarnReason, 'spoiling movies');
    });

    test('warnUser failure returns false', () async {
      await login();
      moderationService.warnThrows = const TwitchAuthException('down');

      expect(await store.warnUser('bad-1', 'spam'), isFalse);
    });

    test(
      'warnUser is gated without the manage scope or an empty reason',
      () async {
        await login(
          scopes: const [
            'user:read:chat',
            'moderator:manage:chat_messages',
            'moderator:manage:banned_users',
            ...kTwitchModerationScopes,
          ],
        );

        expect(await store.warnUser('bad-1', 'spam'), isFalse);

        await login();
        expect(await store.warnUser('bad-1', '   '), isFalse);
        expect(moderationService.warnCalls, 0);
      },
    );

    test(
      'fetchUserWarnings returns the list; gated reads return null',
      () async {
        await login();

        final warnings = await store.fetchUserWarnings('bad-1');
        expect(warnings, hasLength(1));
        expect(warnings!.single.reason, 'spoiling movies');
        expect(moderationService.lastWarningsUserId, 'bad-1');

        await login(scopes: const ['user:read:chat']);
        expect(await store.fetchUserWarnings('bad-1'), isNull);
      },
    );

    test('automod holds queue (deduped), updates remove', () async {
      await login();

      emitHold(holdEvent('msg-held-1'));
      emitHold(holdEvent('msg-held-1'));
      emitHold(holdEvent('msg-held-2'));

      expect(store.autoModQueue.map((held) => held.messageId), [
        'msg-held-1',
        'msg-held-2',
      ]);

      emitUpdate(
        const AutoModMessageUpdateEvent(
          messageId: 'msg-held-1',
          status: 'approved',
        ),
      );
      expect(store.autoModQueue.map((held) => held.messageId), ['msg-held-2']);

      /// An update for an unknown id is a no-op.
      emitUpdate(
        const AutoModMessageUpdateEvent(
          messageId: 'msg-held-9',
          status: 'expired',
        ),
      );
      expect(store.autoModQueue, hasLength(1));
    });

    test('resolveAutoModMessage removes the row on success only', () async {
      await login();
      emitHold(holdEvent('msg-held-1'));

      moderationService.autoModThrows = const TwitchAuthException('down');
      expect(
        await store.resolveAutoModMessage('msg-held-1', allow: true),
        isFalse,
      );
      expect(store.autoModQueue, hasLength(1));

      moderationService.autoModThrows = null;
      expect(
        await store.resolveAutoModMessage('msg-held-1', allow: true),
        isTrue,
      );

      /// The failed attempt above counted too — the fake records before
      /// throwing, like every fake in the support file.
      expect(moderationService.autoModCalls, 2);
      expect(moderationService.lastAutoModMessageId, 'msg-held-1');
      expect(moderationService.lastAutoModAllow, isTrue);
      expect(store.autoModQueue, isEmpty);
    });

    test('the queue dies with a channel switch and with logout', () async {
      await login();
      emitHold(holdEvent('msg-held-1'));
      store.moderatedChannelIds.add('chan-mod');

      await store.selectChannel('chan-mod');
      await pumpEventQueue();
      expect(store.autoModQueue, isEmpty);

      emitHold(holdEvent('msg-held-2'));
      expect(store.autoModQueue, hasLength(1));

      await store.logout();
      expect(store.autoModQueue, isEmpty);
    });
  });

  group('room mod actions', () {
    late FakeTwitchModerationService moderationService;

    Future<void> login({List<String>? scopes}) async {
      await Hive.openBox(HiveKeys.Settings.name);
      authService.tokenScopes =
          scopes ??
          const [
            'user:read:chat',
            'user:write:chat',
            'moderator:manage:chat_messages',
            'moderator:manage:banned_users',
            'moderator:manage:chat_settings',
            'moderator:manage:shield_mode',
            'moderator:manage:announcements',
          ];
      store = TwitchChatStore(
        authService: authService,
        eventSubFactory:
            (
              _,
              __,
              ___,
              ____,
              _____,
              ______,
              _______,
              ________,
              _________,
              __________,
            ) => eventSubService,
        badgeStoreResolver: () => badgeStore,
        ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
        isProResolver: () => true,
        moderationService: moderationService,
      );
      await store.startLogin();
    }

    setUp(() {
      moderationService = FakeTwitchModerationService();
    });

    test('a channel switch drops the previous room state; a read still '
        'out for the old channel does not land on the new one', () async {
      await login();
      moderationService.chatSettings = const TwitchChatSettings(
        emoteMode: true,
        followerMode: false,
        followerModeDurationMinutes: null,
        subscriberMode: false,
        slowMode: false,
        slowModeWaitTimeSeconds: null,
        uniqueChatMode: false,
      );
      moderationService.shieldModeActive = true;
      await store.refreshRoomModState();
      expect(store.roomChatSettings?.emoteMode, isTrue);
      expect(store.roomShieldModeActive, isTrue);

      moderationService.getSettingsGate = Completer<void>();
      final stale = store.refreshRoomModState();
      await pumpEventQueue();
      await store.selectChannel('chan-1');
      expect(store.roomChatSettings, isNull);
      expect(store.roomShieldModeActive, isNull);

      moderationService.getSettingsGate!.complete();
      await stale;
      expect(store.roomChatSettings, isNull);
      expect(store.roomShieldModeActive, isNull);
    });

    test('capability getters reflect the persisted scopes', () async {
      await login(
        scopes: const ['user:read:chat', 'moderator:manage:chat_settings'],
      );
      expect(store.canManageChatSettings, isTrue);
      expect(store.canManageShieldMode, isFalse);
      expect(store.canSendAnnouncements, isFalse);

      await login(
        scopes: const ['user:read:chat', 'moderator:manage:shield_mode'],
      );
      expect(store.canManageChatSettings, isFalse);
      expect(store.canManageShieldMode, isTrue);
      expect(store.canSendAnnouncements, isFalse);

      await login(
        scopes: const ['user:read:chat', 'moderator:manage:announcements'],
      );
      expect(store.canManageChatSettings, isFalse);
      expect(store.canManageShieldMode, isFalse);
      expect(store.canSendAnnouncements, isTrue);
    });

    test(
      'clearSelectedChannelChat clears via Helix and applies locally',
      () async {
        await login();
        store.appendChatMessageForTest(chatMessage('m1', 'u1'));
        store.appendChatMessageForTest(chatMessage('m2', 'u2'));

        final ok = await store.clearSelectedChannelChat();

        expect(ok, isTrue);
        expect(moderationService.clearCalls, 1);
        expect(moderationService.lastClearBroadcasterId, 'user-1');
        expect(moderationService.lastClearModeratorId, 'user-1');
        expect(store.isMessageDeleted('m1'), isTrue);
        expect(store.isMessageDeleted('m2'), isTrue);
        expect(
          store.systemNotices.single.kind,
          ChatSystemNoticeKind.chatCleared,
        );
      },
    );

    test('clearSelectedChannelChat returns false on service failure', () async {
      await login();
      store.appendChatMessageForTest(chatMessage('m1', 'u1'));
      moderationService.clearThrows = const TwitchAuthException('down');

      expect(await store.clearSelectedChannelChat(), isFalse);
      expect(store.isMessageDeleted('m1'), isFalse);
      expect(store.systemNotices, isEmpty);
    });

    test(
      'updateSelectedChatSettings updates the snapshot only on success',
      () async {
        await login();
        moderationService.chatSettings = const TwitchChatSettings(
          emoteMode: false,
          followerMode: false,
          followerModeDurationMinutes: null,
          subscriberMode: false,
          slowMode: false,
          slowModeWaitTimeSeconds: null,
          uniqueChatMode: false,
        );
        store.roomChatSettings = moderationService.chatSettings;

        final ok = await store.updateSelectedChatSettings(emoteMode: true);

        expect(ok, isTrue);
        expect(moderationService.updateSettingsCalls, 1);
        expect(moderationService.lastUpdateEmoteMode, isTrue);
        expect(store.roomChatSettings?.emoteMode, isTrue);
      },
    );

    test('updateSelectedChatSettings leaves the snapshot on failure', () async {
      await login();
      const before = TwitchChatSettings(
        emoteMode: false,
        followerMode: true,
        followerModeDurationMinutes: 10,
        subscriberMode: false,
        slowMode: false,
        slowModeWaitTimeSeconds: null,
        uniqueChatMode: false,
      );
      store.roomChatSettings = before;
      moderationService.updateSettingsThrows = const TwitchAuthException(
        'down',
      );

      expect(await store.updateSelectedChatSettings(emoteMode: true), isFalse);
      expect(store.roomChatSettings, before);
    });

    test('setShieldMode updates the snapshot only on success', () async {
      await login();
      store.roomShieldModeActive = false;

      expect(await store.setShieldMode(true), isTrue);
      expect(moderationService.updateShieldCalls, 1);
      expect(moderationService.lastShieldIsActive, isTrue);
      expect(store.roomShieldModeActive, isTrue);
    });

    test('setShieldMode leaves the snapshot on failure', () async {
      await login();
      store.roomShieldModeActive = false;
      moderationService.updateShieldThrows = const TwitchAuthException('down');

      expect(await store.setShieldMode(true), isFalse);
      expect(store.roomShieldModeActive, isFalse);
    });

    test('sendAnnouncement hits the service and returns true', () async {
      await login();

      final ok = await store.sendAnnouncement('hello room', 'primary');

      expect(ok, isTrue);
      expect(moderationService.announceCalls, 1);
      expect(moderationService.lastAnnounceBroadcasterId, 'user-1');
      expect(moderationService.lastAnnounceModeratorId, 'user-1');
      expect(moderationService.lastAnnounceMessage, 'hello room');
      expect(moderationService.lastAnnounceColor, 'primary');
    });

    test('sendAnnouncement returns false on service failure', () async {
      await login();
      moderationService.announceThrows = const TwitchAuthException('down');

      expect(await store.sendAnnouncement('hello room', 'primary'), isFalse);
      expect(moderationService.announceCalls, 1);
    });

    test('refreshRoomModState loads settings and shield for the effective '
        'channel', () async {
      await login();
      moderationService.chatSettings = const TwitchChatSettings(
        emoteMode: true,
        followerMode: false,
        followerModeDurationMinutes: null,
        subscriberMode: true,
        slowMode: false,
        slowModeWaitTimeSeconds: null,
        uniqueChatMode: false,
      );
      moderationService.shieldModeActive = true;

      await store.refreshRoomModState();

      expect(moderationService.getSettingsCalls, 1);
      expect(moderationService.getShieldCalls, 1);
      expect(moderationService.lastSettingsBroadcasterId, 'user-1');
      expect(moderationService.lastShieldBroadcasterId, 'user-1');
      expect(store.roomChatSettings?.emoteMode, isTrue);
      expect(store.roomChatSettings?.subscriberMode, isTrue);
      expect(store.roomShieldModeActive, isTrue);
    });

    test('refreshRoomModState targets the selected channel', () async {
      await login();
      await store.addChannel(
        TwitchChannelRef(
          id: 'chan-9',
          login: 'login-chan-9',
          displayName: 'Channel 9',
          addedAt: DateTime.utc(2026, 8, 9),
        ),
      );

      await store.refreshRoomModState();

      expect(moderationService.lastSettingsBroadcasterId, 'chan-9');
      expect(moderationService.lastShieldBroadcasterId, 'chan-9');
    });

    test(
      'room actions are gated without manage scopes or in non-mod channels',
      () async {
        await login(scopes: const ['user:read:chat']);
        store.appendChatMessageForTest(chatMessage('m1', 'u1'));

        expect(await store.clearSelectedChannelChat(), isFalse);
        expect(
          await store.updateSelectedChatSettings(emoteMode: true),
          isFalse,
        );
        expect(await store.setShieldMode(true), isFalse);
        expect(await store.sendAnnouncement('hi', 'primary'), isFalse);
        expect(moderationService.clearCalls, 0);
        expect(moderationService.updateSettingsCalls, 0);
        expect(moderationService.updateShieldCalls, 0);
        expect(moderationService.announceCalls, 0);

        await login();
        store.selectedChannelId = 'chan-other';
        expect(await store.clearSelectedChannelChat(), isFalse);
      },
    );
  });
}
