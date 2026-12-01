import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obs_blade/models/enums/chat_type.dart';
import 'package:obs_blade/shared/general/base/sheet.dart';
import 'package:obs_blade/types/classes/chat/stream_info.dart';
import 'package:obs_blade/utils/stream_info/stream_title_history.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/stream_info_sheet.dart';

import '../../test/chat/support/fake_stream_info.dart';
import 'support/shots_harness.dart';

/// F4 title history: the stream info sheet's "Recent" list open under the
/// title (empty; starred + recent with a long title and one over the
/// platform's limit, Twitch and YouTube) - 375 x 667, 320 pt, tablet.
void main() {
  final harness = ShotsHarness();
  late FakeStreamInfoBackend twitch;
  late FakeStreamInfoBackend youTube;

  const longTitle =
      'Any% speedrun attempts until we sub 30 - !discord !merch, then '
      'community games with chat, no spoilers please';
  final overTwitch =
      '$longTitle - and a second half that takes it over the limit, '
      'which happens when a title is pasted from elsewhere';

  setUpAll(ShotsHarness.loadFonts);
  setUp(() async {
    await harness.setUp();
    twitch = FakeStreamInfoBackend()
      ..loadAnswer = const StreamInfoSnapshot(
        title: 'Chill Sunday',
        category: StreamCategory(id: '1', name: 'Celeste'),
        isLive: true,
        tags: ['English'],
        contentLabels: {},
        brandedContent: false,
      );
    youTube =
        FakeStreamInfoBackend(
            platform: ChatType.YouTube,
            session: 'UCown',
            titleMaxLength: 100,
            readsWithoutScope: false,
          )
          ..loadAnswer = const StreamInfoSnapshot(
            title: 'Chill Sunday',
            isLive: true,
            tags: [],
            description: '',
            category: StreamCategory(id: '20', name: 'Gaming'),
          );
  });
  tearDown(harness.tearDown);

  Future<void> seed(WidgetTester tester) => tester.runAsync(() async {
    final history = StreamTitleHistory();
    for (final title in [
      overTwitch,
      'Chill Sunday',
      longTitle,
      'Ranked grind',
    ]) {
      await history.record(title);
    }
    await history.star('Community game night - !discord');
    await history.star('Ranked grind');
  });

  Future<void> openPicker(WidgetTester tester, String name) async {
    await tester.tap(
      find.byKey(const Key('stream-title-picker-toggle')).hitTestable(),
    );
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../../build/widget_shots/$name.png'),
    );
  }

  Widget sheet(ChatType platform) => ShotsHarness.inSheet(
    () => StreamInfoSheet(
      platforms: [platform],
      backends: {ChatType.Twitch: twitch, ChatType.YouTube: youTube},
      obs: FakeObsChapterPort(),
    ),
    height: BaseSheetHeight.tall,
  );

  for (final (suffix, size) in [
    ('phone', const Size(375, 667)),
    ('narrow', const Size(320, 568)),
    ('tablet', kShotTablet),
  ]) {
    testWidgets('empty, $suffix', (tester) async {
      await harness.shot(
        tester,
        'title_picker_closed_$suffix',
        sheet(ChatType.Twitch),
        size: size,
      );
      await openPicker(tester, 'title_picker_empty_$suffix');
    });

    testWidgets('starred + recent, twitch, $suffix', (tester) async {
      await seed(tester);
      await harness.shot(
        tester,
        'title_picker_base_$suffix',
        sheet(ChatType.Twitch),
        size: size,
      );
      await openPicker(tester, 'title_picker_twitch_$suffix');
    });

    testWidgets('starred + recent, youtube, $suffix', (tester) async {
      await seed(tester);
      await harness.shot(
        tester,
        'title_picker_yt_base_$suffix',
        sheet(ChatType.YouTube),
        size: size,
      );
      await openPicker(tester, 'title_picker_youtube_$suffix');
    });
  }
}
