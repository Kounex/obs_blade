import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obs_blade/utils/kick/kick_auth_service.dart';

/// The paste-flow Kick builds: a bring-your-own app (no app-owned client
/// compiled in) or an app client id with its secret compiled in. The
/// resolver tests run in every build; the build-level ones only in a
/// paste build:
///
///   dart tool/test_gate.dart --dart-define=KICK_OAUTH_CLIENT_ID= \
///     test/chat/kick_byo_redirect_test.dart
///   dart tool/test_gate.dart --dart-define=KICK_OAUTH_CLIENT_SECRET=x \
///     test/chat/kick_byo_redirect_test.dart
void main() {
  const session = KickPkceSession(
    verifier: 'verifier-1',
    state: 'state-1',
    codeChallenge: 'challenge-1',
  );

  /// Every build that pastes: BYO (empty id) or id + secret compiled in.
  final byoSkip = !kickUsesExchangeHost()
      ? false
      : 'exchange-host build (run with --dart-define=KICK_OAUTH_CLIENT_ID= '
            'or --dart-define=KICK_OAUTH_CLIENT_SECRET=<any>)';

  group('kickRedirectUri', () {
    test('an app client id + compiled-in secret pastes too - the exchange '
        'host doesn\'t know its logins', () {
      expect(
        kickUsesExchangeHost(appClientId: 'app', appClientSecret: 'secret'),
        isFalse,
      );
      expect(
        kickRedirectUri(appClientId: 'app', appClientSecret: 'secret'),
        kKickPasteRedirectUri,
      );
    });

    test('the app-owned client returns to the exchange host', () {
      expect(
        kickRedirectUri(appClientId: 'app-client', appClientSecret: ''),
        kKickOAuthRedirectUri,
      );
    });

    test('a bring-your-own app uses the paste redirect, which is not the '
        'exchange host', () {
      expect(
        kickRedirectUri(appClientId: '', appClientSecret: ''),
        kKickPasteRedirectUri,
      );
      expect(
        Uri.parse(kKickPasteRedirectUri).host,
        isNot(Uri.parse(kKickTokenProxyUrl).host),
      );
    });
  });

  group('BYO build', () {
    test('the authorize URL sends the paste redirect', () {
      final uri = KickAuthService().authorizeUrl(session);

      expect(uri.queryParameters['redirect_uri'], kKickPasteRedirectUri);
    }, skip: byoSkip);

    test('the code exchange goes to Kick with the same redirect', () async {
      final client = MockClient((request) async {
        expect(request.url.toString(), 'https://id.kick.com/oauth/token');
        expect(request.bodyFields['redirect_uri'], kKickPasteRedirectUri);
        return http.Response(
          json.encode({
            'access_token': 'access-1',
            'refresh_token': 'refresh-1',
            'expires_in': 3600,
            'scope': kKickChatScopes.join(' '),
            'token_type': 'Bearer',
          }),
          200,
        );
      });

      await KickAuthService(
        client: client,
      ).exchangeCode(code: 'code-1', session: session);
    }, skip: byoSkip);

    test('the pasted localhost address parses into the code', () {
      final code = KickAuthService().parseRedirectCode(
        '$kKickPasteRedirectUri?code=code-1&state=state-1',
        expectedState: 'state-1',
      );

      expect(code, 'code-1');
    }, skip: byoSkip);
  });
}
