import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obs_blade/shared/general/base/sheet.dart';
import 'package:obs_blade/utils/twitch/twitch_chatters_service.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/twitch_chatters_sheet.dart';

import '../../test/chat/support/fake_twitch_chatters.dart';
import 'support/shots_harness.dart';

/// E3: the Twitch chatters sheet - a paged list with the count and the
/// filter, an empty chat and a non-moderator - phone, 320 pt and tablet.
void main() {
  final harness = ShotsHarness();

  const sizes = [
    ('phone', kShotPhone),
    ('narrow', Size(320, 640)),
    ('tablet', kShotTablet),
  ];

  setUpAll(ShotsHarness.loadFonts);
  setUp(harness.setUp);
  tearDown(harness.tearDown);

  Widget sheet(FakeTwitchChattersBackend backend) => ShotsHarness.inSheet(
    () => TwitchChattersSheet(backend: backend),
    height: BaseSheetHeight.tall,
  );

  for (final (suffix, size) in sizes) {
    testWidgets('list, $suffix', (tester) async {
      final backend = FakeTwitchChattersBackend()
        ..answers.add(
          TwitchChattersPage(
            chatters: [
              for (final (login, name) in [
                ('smittysmithers', 'SmittySmithers'),
                ('nightbot', 'Nightbot'),
                ('lirik_fan', 'Lirik_Fan'),
                ('averyveryverylongtwitchname', 'AVeryVeryVeryLongTwitchName'),
                ('xn_1234', '日本語の名前'),
                ('streamelements', 'StreamElements'),
              ])
                TwitchChatter(userId: login, login: login, displayName: name),
            ],
            cursor: 'next',
            total: 1834,
          ),
        );
      await harness.shot(
        tester,
        'chatters_list_$suffix',
        sheet(backend),
        size: size,
      );
    });
  }

  testWidgets('empty chat, narrow', (tester) async {
    final backend = FakeTwitchChattersBackend()
      ..answers.add(fakeChattersPage([]));
    await harness.shot(
      tester,
      'chatters_empty_narrow',
      sheet(backend),
      size: const Size(320, 640),
    );
  });

  testWidgets('not a moderator, phone', (tester) async {
    final backend = FakeTwitchChattersBackend()
      ..answers.add(
        const TwitchChattersException(TwitchChattersFailure.notModerator),
      );
    await harness.shot(tester, 'chatters_not_mod_phone', sheet(backend));
  });
}
