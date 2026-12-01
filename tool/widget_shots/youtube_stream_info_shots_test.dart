import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obs_blade/models/enums/chat_type.dart';
import 'package:obs_blade/shared/general/base/sheet.dart';
import 'package:obs_blade/types/classes/chat/stream_info.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/stream_info_sheet.dart';

import '../../test/chat/support/fake_stream_info.dart';
import 'support/shots_harness.dart';

/// F3 YouTube stream info: description (bytes), tags with the 500
/// budget, the category picker (closed, open, failed list, an id not in
/// the list) and the over-limit states - each at 375x667, 320 pt and
/// tablet.
void main() {
  final harness = ShotsHarness();
  late FakeStreamInfoBackend youTube;

  setUpAll(ShotsHarness.loadFonts);
  setUp(() async {
    await harness.setUp();
    youTube =
        FakeStreamInfoBackend(
            platform: ChatType.YouTube,
            session: 'UCown',
            titleMaxLength: 100,
            readsWithoutScope: false,
          )
          ..loadAnswer = const StreamInfoSnapshot(
            title: 'Celeste any% - sub 30 attempts, then viewer levels',
            isLive: true,
            description:
                'Practice for the sub 30 run.\n\n'
                'Splits: livesplit.org\nDiscord: in the About tab\n'
                '00:00 Warm-up\n12:30 Runs',
            tags: ['celeste', 'speedrun', 'any percent', 'platformer'],
            category: StreamCategory(id: '20', name: 'Category 20'),
          )
          ..categoriesAnswer = const [
            StreamCategory(id: '1', name: 'Film & Animation'),
            StreamCategory(id: '2', name: 'Autos & Vehicles'),
            StreamCategory(id: '10', name: 'Music'),
            StreamCategory(id: '15', name: 'Pets & Animals'),
            StreamCategory(id: '17', name: 'Sports'),
            StreamCategory(id: '19', name: 'Travel & Events'),
            StreamCategory(id: '20', name: 'Gaming'),
            StreamCategory(id: '22', name: 'People & Blogs'),
            StreamCategory(id: '23', name: 'Comedy'),
            StreamCategory(id: '24', name: 'Entertainment'),
            StreamCategory(id: '25', name: 'News & Politics'),
            StreamCategory(id: '26', name: 'Howto & Style'),
            StreamCategory(id: '27', name: 'Education'),
            StreamCategory(id: '28', name: 'Science & Technology'),
            StreamCategory(id: '29', name: 'Nonprofits & Activism'),
          ];
  });
  tearDown(harness.tearDown);

  Widget sheet() => ShotsHarness.inSheet(
    () => StreamInfoSheet(
      platforms: const [ChatType.YouTube],
      backends: {ChatType.YouTube: youTube},
      obs: FakeObsChapterPort(),
    ),
    height: BaseSheetHeight.tall,
  );

  Finder field(String key) => find.descendant(
    of: find.byKey(Key(key)),
    matching: find.byType(TextField),
  );

  Future<void> show(WidgetTester tester, String key) async {
    await Scrollable.ensureVisible(
      tester.element(find.byKey(Key(key))),
      alignment: 0.5,
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await show(tester, key);
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  Future<void> snap(String name) => expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('../../build/widget_shots/$name.png'),
  );

  for (final (suffix, size) in [
    ('phone', const Size(375, 667)),
    ('narrow', const Size(320, 568)),
    ('tablet', kShotTablet),
  ]) {
    testWidgets('youtube fields + picker, $suffix', (tester) async {
      await harness.shot(
        tester,
        'yt_stream_info_base_$suffix',
        sheet(),
        size: size,
      );
      await show(tester, 'stream-info-category-picker');
      await snap('yt_stream_info_category_$suffix');
      await show(tester, 'stream-tags-input');
      await snap('yt_stream_info_tags_$suffix');

      await tap(tester, 'stream-info-category-picker');
      await show(tester, 'stream-info-category-20');
      await snap('yt_stream_info_picker_open_$suffix');
      await tap(tester, 'stream-info-category-24');
      await show(tester, 'stream-info-category-picker');
      await snap('yt_stream_info_picked_$suffix');
    });

    testWidgets('youtube over the limits, $suffix', (tester) async {
      await harness.shot(
        tester,
        'yt_stream_info_limits_base_$suffix',
        sheet(),
        size: size,
      );
      await show(tester, 'stream-info-description');
      await tester.enterText(field('stream-info-description'), '🎮 ' * 1001);
      await tester.pumpAndSettle();
      await show(tester, 'stream-info-description-bytes');
      await snap('yt_stream_info_description_over_$suffix');

      await tester.enterText(field('stream-info-description'), 'Short one');
      await show(tester, 'stream-tags-input');
      await tester.enterText(field('stream-tags-input'), 'x' * 470);
      await tester.pumpAndSettle();
      await tap(tester, 'stream-tags-add');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await show(tester, 'stream-tags-problem');
      await snap('yt_stream_info_tags_over_$suffix');
    });

    testWidgets('youtube category list failed, id not listed, $suffix', (
      tester,
    ) async {
      youTube
        ..loadAnswer = const StreamInfoSnapshot(
          title: 'Morning stream',
          isLive: true,
          description: '',
          tags: [],
          category: StreamCategory(id: '30', name: 'Category 30'),
        )
        ..categoriesAnswer = const StreamToolException(
          StreamToolFailure.failed,
        );
      await harness.shot(
        tester,
        'yt_stream_info_failed_base_$suffix',
        sheet(),
        size: size,
      );
      await tap(tester, 'stream-info-category-picker');
      await show(tester, 'stream-info-category-retry');
      await snap('yt_stream_info_list_failed_$suffix');
    });
  }
}
