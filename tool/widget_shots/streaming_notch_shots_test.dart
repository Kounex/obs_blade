// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:mobx/mobx.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/dashboard_content_streaming.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/scene_preview/scene_preview_image.dart';
import 'package:obs_blade/views/dashboard/widgets/status_app_bar/status_app_bar.dart';

import '../../test/dashboard/support/dashboard_page.dart';
import 'support/shots_harness.dart';

/// Streaming mode on a phone in landscape, with the Dynamic Island drawn on
/// both sides (iOS insets both, whichever way the phone is turned): nothing
/// to read or tap may be under it.
///
/// PNGs: `streaming_notch_<one|two>_<size>.png`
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

  for (final (name, size, inset) in const [
    ('max', Size(956, 440), 62.0),
    ('mini', Size(812, 375), 50.0),
  ]) {
    for (final two in [false, true]) {
      testWidgets('${two ? 'two' : 'one'} $name', (tester) async {
        await tester.runAsync(
          () => Hive.box<dynamic>(
            HiveKeys.Settings.name,
          ).put(SettingsKeys.ExposeStudioControls.name, two),
        );
        await page.fill(tester);
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(
          () => precacheImage(
            MemoryImage(page.previewImage!),
            tester.element(find.byType(SizedBox)),
          ),
        );
        page.store.debugSetStudioPreviewImage(page.previewImage);
        runInAction(() {
          page.store.studioMode = two;
          page.store.shouldRequestPreviewImage = true;
        });
        final scroll = ScrollController();
        addTearDown(scroll.dispose);
        await harness.shot(
          tester,
          'streaming_notch_${two ? 'two' : 'one'}_$name',
          Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                padding: EdgeInsets.only(left: inset, right: inset, bottom: 21),
              ),
              child: Stack(
                children: [
                  PrimaryScrollController(
                    controller: scroll,
                    scrollDirection: Axis.horizontal,
                    automaticallyInheritForPlatforms: TargetPlatform.values
                        .toSet(),
                    child: const CustomScrollView(
                      primary: false,
                      slivers: [StatusAppBar(), DashboardContentStreaming()],
                    ),
                  ),
                  for (final side in [
                    Alignment.centerLeft,
                    Alignment.centerRight,
                  ])
                    Align(
                      alignment: side,
                      child: Container(
                        width: 37,
                        height: 126,
                        margin: const EdgeInsets.symmetric(horizontal: 11),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFF2D55),
                          borderRadius: BorderRadius.circular(19),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          size: size,
          devicePixelRatio: 1,
          beforeCapture: (tester) async {
            await tester.tap(find.byType(ScenePreviewImage).last);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 400));
          },
        );
        await tester.pump(const Duration(seconds: 4));
      });
    }
  }
}
