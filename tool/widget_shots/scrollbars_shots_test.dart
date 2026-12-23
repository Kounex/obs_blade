import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:mobx/mobx.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/dashboard_content.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/dashboard_content_streaming.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/scene_content/audio_inputs/audio_inputs.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/scene_content/scene_items/scene_items.dart';

import '../../test/dashboard/support/dashboard_page.dart';
import 'support/shots_harness.dart';

/// Scrollbars of the lists inside the dashboard's cards on a phone with a
/// notch: Flutter insets a scrollbar by the screen's safe area, which these
/// lists are nowhere near.
///
/// PNGs: `scrollbar_<list>_<orientation>.png`
void main() {
  final harness = ShotsHarness();
  late DashboardPageFixture page;

  setUpAll(ShotsHarness.loadFonts);
  setUp(() async {
    await harness.setUp();
    page = DashboardPageFixture()..register();
  });
  tearDown(() async {
    await page.dispose();
    await harness.tearDown();
  });

  const orientations = {
    'portrait': (Size(440, 956), EdgeInsets.only(top: 62, bottom: 34)),
    'landscape': (
      Size(956, 440),
      EdgeInsets.only(left: 62, right: 62, bottom: 21),
    ),
  };

  for (final MapEntry(key: orientation, value: (size, insets))
      in orientations.entries) {
    testWidgets('page $orientation', (tester) async {
      await tester.runAsync(
        () => Hive.box<dynamic>(
          HiveKeys.Settings.name,
        ).put(SettingsKeys.DontShowPreviewWarning.name, true),
      );
      await page.fill(tester, scenes: ['Game', 'Talk', 'Just Chatting']);
      await harness.shot(
        tester,
        'scrollbar_page_$orientation',
        Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(padding: insets),
            child: const CustomScrollView(slivers: [DashboardContent()]),
          ),
        ),
        size: Size(size.width, 1500),
        devicePixelRatio: 1,
      );
    });

    testWidgets('streaming mode $orientation', (tester) async {
      await page.fill(
        tester,
        scenes: ['Game', 'Talk', 'Just Chatting', 'Starting Soon', 'BRB'],
      );
      runInAction(() => page.store.shouldRequestPreviewImage = true);
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      await harness.shot(
        tester,
        'scrollbar_streaming_$orientation',
        Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(padding: insets),
            child: PrimaryScrollController(
              controller: scroll,
              scrollDirection: Axis.horizontal,
              automaticallyInheritForPlatforms: TargetPlatform.values.toSet(),
              child: const CustomScrollView(
                primary: false,
                slivers: [DashboardContentStreaming()],
              ),
            ),
          ),
        ),
        size: size,
        devicePixelRatio: 1,
      );
      await tester.pump(const Duration(seconds: 4));
    });

    for (final (name, list) in const [
      ('items', SceneItems()),
      ('audio', AudioInputs()),
    ]) {
      testWidgets('$name $orientation', (tester) async {
        await page.fill(tester);
        await harness.shot(
          tester,
          'scrollbar_${name}_$orientation',
          Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(padding: insets),
              child: list,
            ),
          ),
          size: Size(size.width == 440 ? 408 : 400, 250),
          devicePixelRatio: 1,
        );
      });
    }
  }
}
