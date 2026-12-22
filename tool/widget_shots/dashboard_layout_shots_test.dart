import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:mobx/mobx.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/dashboard_content.dart';
import 'package:obs_blade/views/dashboard/widgets/status_app_bar/status_app_bar.dart';

import '../../test/dashboard/support/dashboard_page.dart';
import 'support/shots_harness.dart';

/// The whole dashboard, composed the way the app does it, per device and
/// per set of optional widgets (Settings -> Customisation) - for judging
/// the layout as a page instead of a widget at a time.
///
/// `dash_<device>_<settings>.png` is what fits on the screen,
/// `..._full.png` the whole page with the end of the screen marked.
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

  const optional = [
    SettingsKeys.ExposeProfile,
    SettingsKeys.ExposeSceneCollection,
    SettingsKeys.ExposeStreamingControls,
    SettingsKeys.ExposeRecordingControls,
    SettingsKeys.ExposeReplayBufferControls,
    SettingsKeys.ExposeHotkeys,
    SettingsKeys.ExposeStudioControls,
  ];

  /// Which optional widgets are on
  final Map<String, List<SettingsKeys>> setups = {
    'default': const [],
    'typical': const [
      SettingsKeys.ExposeProfile,
      SettingsKeys.ExposeStreamingControls,
      SettingsKeys.ExposeRecordingControls,
    ],
    'all': optional,

    /// Everything that makes the scenes side tall: 12 scenes, Aitum's
    /// canvas with its outputs card, large text
    'stress': optional,
  };

  const Map<String, Size> devices = {
    'phone': Size(393, 852),
    'ipad_portrait': Size(820, 1180),
    'mini_landscape': Size(1133, 744),
    'ipad_landscape': Size(1180, 820),
    'ipad13_portrait': Size(1032, 1376),
    'ipad13_landscape': Size(1376, 1032),
  };

  Widget dashboard({double? fold, double textScale = 1.0}) => Stack(
    children: [
      MediaQuery.withClampedTextScaling(
        minScaleFactor: textScale,
        child: const CustomScrollView(
          slivers: [StatusAppBar(), DashboardContent()],
        ),
      ),
      if (fold != null)
        Positioned(
          top: fold,
          left: 0,
          right: 0,
          child: Container(height: 3, color: Colors.amber),
        ),
    ],
  );

  /// The collapsible cards start closed - open them, like someone who
  /// keeps the preview and the controls at hand
  Future<void> expand(WidgetTester tester, String header) async {
    final target = find.text(header);
    if (target.evaluate().isEmpty) return;

    /// Outside the fake clock: the controls save that they're open
    await tester.runAsync(() async {
      await tester.tap(target.first, warnIfMissed: false);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  for (final MapEntry(key: device, value: size) in devices.entries) {
    for (final MapEntry(key: setup, value: on) in setups.entries) {
      testWidgets('$device $setup', (tester) async {
        final settings = Hive.box<dynamic>(HiveKeys.Settings.name);
        await tester.runAsync(() async {
          await settings.put(SettingsKeys.DontShowPreviewWarning.name, true);
          for (final key in on) {
            await settings.put(key.name, true);
          }
        });
        final bool stress = setup == 'stress';
        if (stress && device == 'phone') return;
        await page.fill(
          tester,
          scenes: stress ? [for (var i = 1; i <= 12; i++) 'Scene $i'] : null,
        );
        if (setup == 'all' || stress) {
          page.vertical(viewed: stress);
          runInAction(() => page.store.studioMode = true);
        }
        final double textScale = stress ? 1.4 : 1.0;
        await harness.shot(
          tester,
          'dash_${device}_$setup',
          dashboard(textScale: textScale),
          size: size,
          devicePixelRatio: 1,
        );
        await harness.shot(
          tester,
          'dash_${device}_${setup}_full',
          Builder(
            builder: (_) => dashboard(fold: size.height, textScale: textScale),
          ),
          size: Size(
            size.width,
            stress
                ? 3600
                : setup == 'all'
                ? 3000
                : 2300,
          ),
          devicePixelRatio: 1,
          beforeCapture: (tester) async {
            await expand(tester, 'Current OBS scene preview');
            await expand(tester, 'Exposed Controls');

            /// Opening asks OBS for a new image - this is its answer
            runInAction(
              () => page.store.scenePreviewImageBytes = page.previewImage,
            );
            await tester.pump();
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 100)),
            );
            for (var i = 0; i < 10; i++) {
              await tester.pump(const Duration(milliseconds: 100));
            }
          },
        );
      });
    }
  }
}
