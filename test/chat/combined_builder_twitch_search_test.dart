import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obs_blade/models/twitch_auth.dart';
import 'package:obs_blade/stores/views/twitch_chat.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/utils/general_helper.dart';
import 'package:obs_blade/utils/twitch/twitch_channel_service.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/combined_chat_builder_sheet.dart';

import '../persistence/support/hive_test_harness.dart';
import 'support/fake_twitch_services.dart';

/// The combo builder's Twitch suggestions ride the store's refreshing
/// token, never the raw stored one.
void main() {
  late Directory tempDir;
  late HiveTestHarness harness;
  late FakeTwitchAuthService authService;
  late TwitchChatStore store;
  late List<String> sentTokens;

  Box<TwitchAuth> authBox() => Hive.box<TwitchAuth>(HiveKeys.TwitchAuth.name);

  TwitchChannelService serviceAnswering(int status) => TwitchChannelService(
    client: MockClient((request) async {
      sentTokens.add(request.headers['Authorization'] ?? '');
      if (status != 200) return http.Response('{"status":$status}', status);
      return http.Response(
        json.encode({
          'data': [
            {
              'id': '1',
              'broadcaster_login': 'xqc',
              'display_name': 'xQc',
              'game_name': '',
              'is_live': false,
            },
          ],
        }),
        200,
      );
    }),
  );

  setUp(() async {
    GeneralHelper.resetFailureLog();
    sentTokens = [];
    tempDir = await Directory.systemTemp.createTemp('builder_twitch_search');
    harness = HiveTestHarness(tempDir);
    await harness.init();
    await Hive.openBox(HiveKeys.Settings.name);
    await Hive.openBox<TwitchAuth>(HiveKeys.TwitchAuth.name);
    authService = FakeTwitchAuthService();
    store = TwitchChatStore(
      authService: authService,
      ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
      eventSubFactory: (a, b, c, d, e, f, g, h, i, j) =>
          FakeTwitchEventSubService(),
      isProResolver: () => true,
    );
  });

  tearDown(() async {
    await store.dispose();
    await harness.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  Future<void> loginWithExpiringToken() async {
    await authBox().put(
      TwitchAuth.kBoxKey,
      TwitchAuth(
        accessToken: 'raw-stored',
        refreshToken: 'refresh-1',
        expiresAtMs: DateTime.now().millisecondsSinceEpoch + 3600 * 1000,
        scopes: const ['user:read:chat'],
        userId: 'user-1',
        userLogin: 'kounex',
      ),
    );
    await store.init();
    final auth = authBox().get(TwitchAuth.kBoxKey)!;
    auth.expiresAtMs = DateTime.now().millisecondsSinceEpoch + 1000;
    await auth.save();
    authService.refreshedAccessToken = 'refreshed';
  }

  test('logged out → no Twitch search at all', () {
    expect(twitchStoreSearch(store, service: serviceAnswering(200)), isNull);
    expect(twitchStoreSearch(null), isNull);
  });

  test('an expiring token is refreshed before the search', () async {
    await loginWithExpiringToken();
    final search = twitchStoreSearch(store, service: serviceAnswering(200))!;

    final results = await search('xqc');

    expect(results.single.login, 'xqc');
    expect(sentTokens, ['Bearer refreshed']);
  });

  test('a 401 is logged and yields no suggestions', () async {
    await loginWithExpiringToken();
    final search = twitchStoreSearch(store, service: serviceAnswering(401))!;
    final lines = <String>[];

    final results = await runZoned(
      () => search('xqc'),
      zoneSpecification: ZoneSpecification(
        print: (self, parent, zone, line) => lines.add(line),
      ),
    );

    expect(results, isEmpty);
    expect(
      lines.where(
        (l) =>
            l.contains('Combined chat builder: Twitch search failed') &&
            l.contains('HTTP 401'),
      ),
      hasLength(1),
    );
  });
}
