import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obs_blade/utils/kick/kick_auth_service.dart';

/// The bring-your-own Kick app path (no app-owned client compiled in).
/// The resolver tests run in every build; the build-level ones only in a
/// BYO build:
///
///   dart tool/test_gate.dart --dart-define=KICK_OAUTH_CLIENT_ID= \
///     test/chat/kick_byo_redirect_test.dart
void main() {
  const session = KickPkceSession(
    verifier: 'verifier-1',
    state: 'state-1',
    codeChallenge: 'challenge-1',
  );
  final byoSkip = kKickOAuthClientId.isEmpty
      ? false
      : 'app-owned Kick client compiled in (run with '
            '--dart-define=KICK_OAUTH_CLIENT_ID=)';

  group('kickRedirectUri', () {
    test('the app-owned client returns to the exchange host', () {
      expect(kickRedirectUri(appClientId: 'app-client'), kKickOAuthRedirectUri);
    });

    test('a bring-your-own app uses the paste redirect, which is not the '
        'exchange host', () {
      expect(kickRedirectUri(appClientId: ''), kKickPasteRedirectUri);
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
