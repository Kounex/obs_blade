import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';
import 'package:mobx/mobx.dart';
import 'package:obs_blade/shared/design/design.dart';
import 'package:obs_blade/stores/views/dashboard.dart';
import 'package:obs_blade/types/classes/api/scene.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/scene_buttons/scene_button.dart';

import '../persistence/support/hive_test_harness.dart';

/// PGM / PVW on the scene buttons, above all the same scene in both
void main() {
  late Directory tempDir;
  late HiveTestHarness harness;
  late DashboardStore store;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('scene_button_tally');
    harness = HiveTestHarness(tempDir);
    await harness.init();
    await harness.openAllBoxes();
    await Hive.box<dynamic>(
      HiveKeys.Settings.name,
    ).put(SettingsKeys.ExposeStudioControls.name, true);
    store = DashboardStore();
    GetIt.instance.registerSingleton<DashboardStore>(store);
  });

  tearDown(() async {
    await GetIt.instance.reset();
    await harness.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  Future<void> show(
    WidgetTester tester, {
    double size = 100,
    double textScale = 1,
    String scene = 'Game',
    String program = 'Game',
    String preview = 'Game',
    bool studioMode = true,
  }) async {
    runInAction(() {
      store.studioMode = studioMode;
      store.activeSceneName = program;
      store.studioModePreviewSceneName = preview;
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          brightness: Brightness.dark,
          cupertinoOverrideTheme: const CupertinoThemeData(),
          extensions: const [AppStatusColors.standard, AppTextColors.standard],
        ),
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: Scaffold(
            body: Center(
              child: SceneButton(
                scene: Scene(sceneName: scene, sceneIndex: 0),
                visible: true,
                onVisibilityTap: () {},
                height: size,
                width: size,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  final Finder pgm = find.widgetWithText(SceneTallyChip, 'PGM');
  final Finder pvw = find.widgetWithText(SceneTallyChip, 'PVW');

  /// 85: three in a row on a 320 pt phone, 64: streaming mode
  for (final (size, textScale) in [
    (100.0, 1.0),
    (85.0, 1.0),
    (64.0, 1.0),
    (100.0, 1.5),
  ]) {
    testWidgets('same scene in both, $size wide, text x$textScale: PVW right '
        'of PGM, inside the tile', (tester) async {
      await show(tester, size: size, textScale: textScale);

      final Rect tile = tester.getRect(find.byType(SceneButton));
      final Rect program = tester.getRect(pgm);
      final Rect preview = tester.getRect(pvw);
      expect(preview.left, greaterThan(program.right));
      expect(preview.center.dy, moreOrLessEquals(program.center.dy));
      final double margin = size == 64 ? 4 : 6;
      expect(preview.right, lessThanOrEqualTo(tile.right - margin + 0.1));
      expect(program.left, moreOrLessEquals(tile.left + margin));
      expect(program.bottom, moreOrLessEquals(tile.bottom - 6));
      expect(tester.takeException(), isNull);
    });
  }

  for (final size in [100.0, 64.0]) {
    testWidgets('one tag in the same place otherwise, $size wide', (
      tester,
    ) async {
      await show(tester, size: size, preview: 'Talk');
      final Rect tile = tester.getRect(find.byType(SceneButton));
      final Offset corner = tile.bottomLeft + const Offset(6, -6);
      expect(pvw, findsNothing);
      expect(tester.getRect(pgm).bottomLeft, corner);

      runInAction(() {
        store.activeSceneName = 'Talk';
        store.studioModePreviewSceneName = 'Game';
      });
      await tester.pumpAndSettle();
      expect(pgm, findsNothing);
      expect(tester.getRect(pvw).bottomLeft, corner);

      runInAction(() => store.studioMode = false);
      await tester.pumpAndSettle();
      expect(find.byType(SceneTallyChip), findsNothing);
    });
  }

  testWidgets('small tile: a name of two lines stays above the tag, and in '
      'place without one', (tester) async {
    await show(tester, size: 64, scene: 'Big Game', program: 'Big Game');
    final Rect name = tester.getRect(find.text('Big Game'));
    expect(name.height, greaterThan(20));
    expect(name.bottom, lessThanOrEqualTo(tester.getRect(pgm).top));

    runInAction(() => store.activeSceneName = 'Talk');
    await tester.pumpAndSettle();
    expect(find.byType(SceneTallyChip), findsNothing);
    expect(tester.getRect(find.text('Big Game')), name);
  });

  testWidgets('read out: on program and in preview', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester);
    expect(
      find.bySemanticsLabel('Game, on program and in preview'),
      findsOneWidget,
    );
    handle.dispose();
  });
}
