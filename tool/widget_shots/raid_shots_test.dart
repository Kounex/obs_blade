import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obs_blade/models/enums/chat_type.dart';
import 'package:obs_blade/shared/general/base/sheet.dart';
import 'package:obs_blade/types/classes/chat/stream_info.dart';
import 'package:obs_blade/types/classes/twitch/twitch_channel_search_result.dart';
import 'package:obs_blade/utils/stream_info/obs_chapter_port.dart';
import 'package:obs_blade/utils/stream_info/twitch_raid_controller.dart';
import 'package:obs_blade/utils/twitch/twitch_raid_service.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/stream_info_sheet.dart';

import '../../test/chat/support/fake_stream_info.dart';
import '../../test/chat/support/fake_twitch_raid.dart';
import 'support/shots_harness.dart';

/// D2 raid, the stream info sheet's Twitch tab: target search, confirm
/// (and a refusal), pending with Cancel, the outcome, offline - each at
/// phone, 320 pt and tablet.
void main() {
  final harness = ShotsHarness();
  late FakeStreamInfoBackend twitch;
  late FakeTwitchRaidBackend raids;
  late FakeRaidClock clock;
  late TwitchRaidController raid;

  setUpAll(ShotsHarness.loadFonts);
  setUp(() async {
    await harness.setUp();
    twitch = FakeStreamInfoBackend()
      ..loadAnswer = const StreamInfoSnapshot(
        title: 'Speedrun night',
        category: StreamCategory(id: '1', name: 'Celeste'),
        isLive: true,
      );
    raids = FakeTwitchRaidBackend()
      ..searchAnswer = const [
        TwitchChannelSearchResult(
          id: '8',
          login: 'friend_offline',
          displayName: 'FriendOffline',
          gameName: '',
          isLive: false,
        ),
        TwitchChannelSearchResult(
          id: '7',
          login: 'friend',
          displayName: 'Friend',
          gameName: 'Celeste',
          isLive: true,
        ),
        TwitchChannelSearchResult(
          id: '9',
          login: 'averyveryverylongname_30chars',
          displayName: 'AVeryVeryVeryLongName_30Chars',
          gameName: 'Software and Game Development',
          isLive: true,
        ),
      ];
    clock = FakeRaidClock();
    raid = TwitchRaidController(raids, now: clock.now);
  });
  tearDown(() async {
    raid.dispose();
    await harness.tearDown();
  });

  Widget sheet() => ShotsHarness.inSheet(
    () => StreamInfoSheet(
      platforms: const [ChatType.Twitch],
      backends: {ChatType.Twitch: twitch},
      obs: FakeObsChapterPort(),
      raid: raid,
    ),
    height: BaseSheetHeight.tall,
  );

  Future<void> snap(WidgetTester tester, String name) => expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('../../build/widget_shots/$name.png'),
  );

  Future<void> show(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await show(tester, key);
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  Future<void> search(WidgetTester tester) async {
    final field = find.descendant(
      of: find.byKey(const Key('stream-info-raid-search')),
      matching: find.byType(TextField),
    );
    await tester.ensureVisible(field);
    await tester.enterText(field, 'fri');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
  }

  for (final (suffix, size) in [
    ('phone', kShotPhone),
    ('narrow', const Size(320, 568)),
    ('tablet', kShotTablet),
  ]) {
    testWidgets('search, confirm, refused, pending, sent, $suffix', (
      tester,
    ) async {
      await harness.shot(tester, 'raid_base_$suffix', sheet(), size: size);
      await search(tester);
      await show(tester, 'stream-info-raid-target-8');
      await snap(tester, 'raid_search_$suffix');

      await tap(tester, 'stream-info-raid-target-9');
      await show(tester, 'stream-info-raid-start');
      await snap(tester, 'raid_confirm_$suffix');

      raids.startAnswer = const TwitchRaidException(
        TwitchRaidFailure.notAccepted,
      );
      await tap(tester, 'stream-info-raid-start');
      await show(tester, 'stream-info-raid-error');
      await snap(tester, 'raid_refused_$suffix');

      raids.startAnswer = null;
      await tap(tester, 'stream-info-raid-start');
      clock.advance(const Duration(seconds: 17));
      await tester.pump(const Duration(seconds: 1));
      await show(tester, 'stream-info-raid-cancel');
      await snap(tester, 'raid_pending_$suffix');

      raids.raidWentOut(name: 'AVeryVeryVeryLongName_30Chars', viewers: 128);
      await tester.pumpAndSettle();
      await show(tester, 'stream-info-raid-done');
      await snap(tester, 'raid_sent_$suffix');
    });

    testWidgets('offline, $suffix', (tester) async {
      twitch.loadAnswer = const StreamInfoSnapshot(
        title: 'Speedrun night',
        isLive: false,
      );
      await harness.shot(
        tester,
        'raid_offline_base_$suffix',
        sheet(),
        size: size,
      );
      await show(tester, 'stream-info-raid-check-live');
      await snap(tester, 'raid_offline_$suffix');
    });
  }

  testWidgets('409: a raid already waiting, cancel out', (tester) async {
    await harness.shot(tester, 'raid_409_base', sheet());
    await search(tester);
    await tap(tester, 'stream-info-raid-target-7');
    raids.startAnswer = const TwitchRaidException(
      TwitchRaidFailure.alreadyRaiding,
    );
    await tap(tester, 'stream-info-raid-start');
    await show(tester, 'stream-info-raid-cancel');
    await snap(tester, 'raid_409');
  });
}
