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
import 'package:obs_blade/utils/twitch/twitch_moderation_service.dart';
import 'package:obs_blade/utils/twitch/twitch_shoutout.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/twitch_shoutout_row.dart';

import '../persistence/support/hive_test_harness.dart';
import 'support/fake_twitch_services.dart';

/// Helix error answers of `POST /helix/chat/shoutouts`, worded as the
/// reference lists them (dev.twitch.tv/docs/api/reference/#send-a-shoutout,
/// 2026-11-30). The wire wording isn't documented - the classifier
/// matches loosely and falls back per status.
const _notLive = 'The broadcaster is not streaming live.';
const _self = 'The broadcaster may not give themselves a Shoutout.';
const _notMod =
    'The user in moderator_id is not one of the broadcaster\'s moderators.';
const _notAllowed =
    'The broadcaster may not send the specified broadcaster a Shoutout.';
const _cooldown =
    'The broadcaster exceeded the number of Shoutouts they may send within '
    'a given window. See the endpoint\'s Rate Limits.';
const _targetCooldown =
    'The broadcaster exceeded the number of Shoutouts they may send the '
    'same broadcaster within a given window. See the endpoint\'s Rate Limits.';
const _missingScope =
    'The user access token must include the moderator:manage:shoutouts scope.';

TwitchAuthException _err(int status, String message) =>
    FakeTwitchModerationService.shoutoutError(status, message);

void main() {
  group('TwitchModerationService.sendShoutout', () {
    test('POSTs chat/shoutouts with from / to / moderator ids', () async {
      final client = MockClient((request) async {
        expect(request.method, 'POST');
        expect(
          request.url.toString(),
          'https://api.twitch.tv/helix/chat/shoutouts'
          '?from_broadcaster_id=chan-1&to_broadcaster_id=user-9'
          '&moderator_id=user-1',
        );
        expect(request.headers['Authorization'], 'Bearer token-1');
        expect(request.headers['Client-Id'], kTwitchClientId);
        return http.Response('', 204);
      });

      await TwitchModerationService(client: client).sendShoutout(
        accessToken: 'token-1',
        fromBroadcasterId: 'chan-1',
        toBroadcasterId: 'user-9',
        moderatorId: 'user-1',
      );
    });

    test('a refusal throws with the status and the Helix body', () async {
      const body =
          '{"error":"Too Many Requests","status":429,"message":"$_cooldown"}';
      final client = MockClient(
        (request) async => http.Response(
          body,
          429,
          headers: {'ratelimit-reset': '1764530000'},
        ),
      );

      await expectLater(
        TwitchModerationService(client: client).sendShoutout(
          accessToken: 'token-1',
          fromBroadcasterId: 'chan-1',
          toBroadcasterId: 'user-9',
          moderatorId: 'user-1',
        ),
        throwsA(
          isA<TwitchAuthException>()
              .having((e) => e.statusCode, 'statusCode', 429)
              .having((e) => e.cause, 'cause', body),
        ),
      );
    });
  });

  group('classifyTwitchShoutoutError', () {
    final cases = <String, (Object, TwitchShoutoutResult)>{
      '400 not live': (_err(400, _notLive), TwitchShoutoutResult.notLive),
      '400 self': (_err(400, _self), TwitchShoutoutResult.self),
      '400 invalid id': (
        _err(
          400,
          'The ID in the to_broadcaster_id query parameter is not '
          'valid.',
        ),
        TwitchShoutoutResult.failed,
      ),
      '400 without a body': (
        const TwitchAuthException('x', statusCode: 400),
        TwitchShoutoutResult.notLive,
      ),
      '401 missing scope': (
        _err(401, _missingScope),
        TwitchShoutoutResult.signInAgain,
      ),
      '403 not a moderator': (
        _err(403, _notMod),
        TwitchShoutoutResult.notModerator,
      ),
      '403 may not send': (
        _err(403, _notAllowed),
        TwitchShoutoutResult.notAllowed,
      ),
      '429 two minutes': (_err(429, _cooldown), TwitchShoutoutResult.cooldown),
      '429 same broadcaster': (
        _err(429, _targetCooldown),
        TwitchShoutoutResult.targetCooldown,
      ),
      '429 with only a rate-limit header (no body)': (
        const TwitchAuthException('x', statusCode: 429),
        TwitchShoutoutResult.cooldown,
      ),
      '429 with a non-JSON body': (
        const TwitchAuthException(
          'x',
          cause: '<html>slow down</html>',
          statusCode: 429,
        ),
        TwitchShoutoutResult.cooldown,
      ),
      '500': (
        const TwitchAuthException('x', statusCode: 500),
        TwitchShoutoutResult.failed,
      ),
      'offline': (
        const SocketException('Failed host lookup'),
        TwitchShoutoutResult.failed,
      ),
    };
    for (final entry in cases.entries) {
      test(entry.key, () {
        expect(classifyTwitchShoutoutError(entry.value.$1), entry.value.$2);
      });
    }
  });

  group('twitchShoutoutText', () {
    test('every outcome has words; rooms are named by login', () {
      for (final result in TwitchShoutoutResult.values) {
        expect(
          twitchShoutoutText(result, name: 'Streamer', room: 'friend'),
          isNotEmpty,
        );
      }
      expect(
        twitchShoutoutText(TwitchShoutoutResult.sent, name: 'Streamer'),
        'Shoutout sent to Streamer',
      );
      expect(
        twitchShoutoutText(TwitchShoutoutResult.notLive, name: 'Streamer'),
        'Shoutouts only work while you\'re live',
      );
      expect(
        twitchShoutoutText(
          TwitchShoutoutResult.notLive,
          name: 'Streamer',
          room: 'friend',
        ),
        'Shoutouts only work while friend is live',
      );
      expect(
        twitchShoutoutText(
          TwitchShoutoutResult.targetCooldown,
          name: 'Streamer',
        ),
        contains('60 minutes'),
      );
      expect(
        twitchShoutoutText(TwitchShoutoutResult.cooldown, name: 'Streamer'),
        contains('2 minutes'),
      );
    });
  });

  group('TwitchChatStore.sendShoutout', () {
    late Directory tempDir;
    late HiveTestHarness harness;
    late FakeTwitchAuthService authService;
    late FakeTwitchModerationService moderation;
    late TwitchChatStore store;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('twitch_shoutout_test');
      harness = HiveTestHarness(tempDir);
      await harness.init();
      await Hive.openBox(HiveKeys.Settings.name);
      await Hive.openBox<TwitchAuth>(HiveKeys.TwitchAuth.name);
      authService = FakeTwitchAuthService();
      moderation = FakeTwitchModerationService();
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
            ) => FakeTwitchEventSubService(),
        badgeStoreResolver: () =>
            TwitchBadgeStore(service: FakeTwitchBadgeService()),
        ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
        isProResolver: () => true,
        messageService: FakeTwitchMessageService(),
        channelService: FakeTwitchChannelService(),
        moderationService: moderation,
      );
      await store.startLogin();
    }

    test('offered in the own channel and a moderated one, never to '
        'yourself, the room\'s broadcaster or in a channel you only '
        'watch', () async {
      await login();
      store.moderatedChannelIds.add('chan-mod');

      expect(store.canOfferShoutoutTo('user-9'), isTrue);
      expect(store.canOfferShoutoutTo('user-1'), isFalse);

      await store.selectChannel('chan-mod');
      expect(store.canOfferShoutoutTo('user-9'), isTrue);
      expect(store.canOfferShoutoutTo('chan-mod'), isFalse);
      expect(store.canOfferShoutoutTo('user-1'), isFalse);

      await store.selectChannel('chan-other');
      expect(store.canOfferShoutoutTo('user-9'), isFalse);
    });

    test('a token from before the bundle: offered (the row is the '
        'sign-in-again CTA), but nothing is sent', () async {
      await login(
        scopes: [
          for (final scope in kTwitchChatScopes)
            if (!kTwitchStreamToolsScopes.contains(scope)) scope,
        ],
      );

      expect(store.canShoutout, isFalse);
      expect(store.canOfferShoutoutTo('user-9'), isTrue);
      expect(await store.sendShoutout('user-9'), TwitchShoutoutResult.failed);
      expect(moderation.shoutoutCalls, 0);
    });

    test('sent from the own channel with the user as moderator', () async {
      await login();

      expect(await store.sendShoutout('user-9'), TwitchShoutoutResult.sent);
      expect(moderation.lastShoutoutFrom, 'user-1');
      expect(moderation.lastShoutoutTo, 'user-9');
      expect(moderation.lastShoutoutModerator, 'user-1');
    });

    test(
      'a moderated channel sends from that channel; a channel switch '
      'while the call is out still sends to the room it was asked in',
      () async {
        await login();
        store.moderatedChannelIds.add('chan-mod');
        await store.selectChannel('chan-mod');
        moderation.shoutoutGate = Completer<void>();

        final pending = store.sendShoutout('user-9');
        await pumpEventQueue();
        await store.selectChannel(null);
        moderation.shoutoutGate!.complete();

        expect(await pending, TwitchShoutoutResult.sent);
        expect(moderation.lastShoutoutFrom, 'chan-mod');
        expect(moderation.lastShoutoutModerator, 'user-1');
      },
    );

    test('401 refreshes the token once and retries', () async {
      await login();
      authService.refreshedAccessToken = 'access-2';
      moderation.shoutoutAnswers = [
        _err(401, 'The access token is not valid.'),
      ];

      expect(await store.sendShoutout('user-9'), TwitchShoutoutResult.sent);
      expect(authService.refreshCalls, 1);
      expect(moderation.shoutoutTokens, ['access-1', 'access-2']);
      expect(store.isLoggedIn, isTrue);
    });

    test('401 again after the refresh asks for a new sign-in and keeps the '
        'session', () async {
      await login();
      moderation.shoutoutAnswers = [
        _err(401, _missingScope),
        _err(401, _missingScope),
      ];

      expect(
        await store.sendShoutout('user-9'),
        TwitchShoutoutResult.signInAgain,
      );
      expect(moderation.shoutoutCalls, 2);
      expect(store.isLoggedIn, isTrue);
    });

    test('a dead refresh after a 401 is a plain failure, not the token '
        'endpoint\'s 400 read as "not live"', () async {
      await login();
      authService.failRefreshWith = const TwitchAuthException(
        'Invalid refresh token',
        statusCode: 400,
      );
      moderation.shoutoutAnswers = [
        _err(401, 'The access token is not valid.'),
      ];

      expect(await store.sendShoutout('user-9'), TwitchShoutoutResult.failed);
      expect(moderation.shoutoutCalls, 1);
    });

    test('400 / 403 / 429 answers map to their outcomes', () async {
      await login();
      final answers = <TwitchAuthException, TwitchShoutoutResult>{
        _err(400, _notLive): TwitchShoutoutResult.notLive,
        _err(403, _notMod): TwitchShoutoutResult.notModerator,
        _err(429, _cooldown): TwitchShoutoutResult.cooldown,
        _err(429, _targetCooldown): TwitchShoutoutResult.targetCooldown,
      };
      for (final entry in answers.entries) {
        moderation.shoutoutAnswers = [entry.key];
        expect(await store.sendShoutout('user-9'), entry.value);
      }
      expect(authService.refreshCalls, 0);
    });
  });
}
