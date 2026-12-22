import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:mobx/mobx.dart';
import 'package:obs_blade/app.dart';
import 'package:obs_blade/shared/design/design.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/resizeable_scene_preview.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/scene_preview/scene_preview.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/scene_preview/scene_preview_image.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/scene_preview/studio_preview_pair.dart';

import '../persistence/support/hive_test_harness.dart';
import 'support/dashboard_page.dart';

/// Studio Mode's two pictures: when they show, how they're arranged in the
/// card, in streaming mode's fixed height and in fullscreen
void main() {
  group('arrangement', () {
    ({Axis axis, double width}) layout(Size size, [Axis? axis]) =>
        studioPairLayout(
          BoxConstraints.loose(size),
          captionHeight: 26.0,
          axis: axis,
        );

    test('fullscreen: stacked on a portrait phone, side by side turned', () {
      final portrait = layout(const Size(390, 760));
      expect(portrait.axis, Axis.vertical);
      expect(portrait.width, 390, reason: 'as wide as a single picture');

      final landscape = layout(const Size(760, 390));
      expect(landscape.axis, Axis.horizontal);
      expect(landscape.width, (760 - 8) / 2);
    });

    test('in the card: as told, whatever the height', () {
      const double inf = double.infinity;
      expect(layout(const Size(366, inf), Axis.horizontal).width, 179);
      expect(layout(const Size(366, inf), Axis.vertical).width, 366);
    });

    test('never taller than the room there is', () {
      for (final size in const [
        Size(390, 75),
        Size(390, 280),
        Size(900, 480),
        Size(320, 120),
      ]) {
        for (final axis in [null, ...Axis.values]) {
          final result = layout(size, axis);
          final double height = result.width / (16 / 9) + 26;
          expect(
            result.axis == Axis.vertical ? height * 2 + 8 : height,
            lessThanOrEqualTo(size.height + 0.01),
            reason: '$size $axis',
          );
        }
      }
    });
  });

  group('in the scene preview', () {
    late Directory tempDir;
    late HiveTestHarness harness;
    late DashboardPageFixture page;

    Box<dynamic> settings() => Hive.box<dynamic>(HiveKeys.Settings.name);

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('studio_pair');
      harness = HiveTestHarness(tempDir);
      await harness.init();
      await harness.openAllBoxes();
      page = DashboardPageFixture()..register();
      await settings().put(SettingsKeys.ExposeStudioControls.name, true);
    });

    tearDown(() async {
      await page.dispose();
      await harness.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    Rect buttonRect(WidgetTester tester) => tester.getRect(
      find.ancestor(
        of: find.byIcon(CupertinoIcons.fullscreen),
        matching: find.byType(Pressable),
      ),
    );

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> show(
      WidgetTester tester, {
      Size size = const Size(390, 844),
      bool studioMode = true,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await page.fill(tester);
      runInAction(() {
        page.store.studioMode = studioMode;
        page.store.studioModePreviewSceneName = 'Just Chatting';
        page.store.shouldRequestPreviewImage = true;
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: App.buildTheme(settings()),
          home: const Scaffold(
            body: SingleChildScrollView(child: ScenePreview()),
          ),
        ),
      );
      await settle(tester);
    }

    testWidgets('the fullscreen button: bottom right of the picture, with '
        'one and with two', (tester) async {
      final List<MethodCall> haptics = [];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'HapticFeedback.vibrate') haptics.add(call);
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      Offset fromCorner() =>
          tester
              .getRect(
                find
                    .ancestor(
                      of: find.byType(ScenePreviewImage).last,
                      matching: find.byType(AspectRatio),
                    )
                    .first,
              )
              .bottomRight -
          buttonRect(tester).bottomRight;

      await show(tester, studioMode: false);
      await tester.tap(find.byType(ScenePreviewImage));
      await settle(tester);
      expect(haptics, hasLength(1), reason: 'the button came up');
      final Offset single = fromCorner();
      expect(single, const Offset(4, 4));
      await tester.tap(find.byType(ScenePreviewImage));
      await settle(tester);
      expect(haptics, hasLength(1), reason: 'nothing to find when it goes');

      runInAction(() => page.store.studioMode = true);
      await settle(tester);
      await tester.tap(find.text('PVW'));
      await settle(tester);
      expect(fromCorner(), single);

      await tester.tap(find.byIcon(CupertinoIcons.fullscreen));
      await settle(tester);
      expect(haptics, hasLength(3));
      await tester.tap(find.byIcon(CupertinoIcons.clear));
      await settle(tester);
      expect(haptics, hasLength(4));
      await tester.pump(const Duration(seconds: 4));
    });

    for (final studioMode in [false, true]) {
      for (final (size, heights) in const [
        (Size(375, 667), [53.0, 75.0, 111.0, 160.0, 200.0, 280.0]),
        (Size(320, 568), [75.0, 94.0, 180.0]),
        (Size(490, 1000), [300.0, 700.0, 900.0]),
      ]) {
        testWidgets('streaming mode (studio mode $studioMode, ${size.width} '
            'wide): in the corner of the picture, aside only where the '
            'insights button is', (tester) async {
          for (final double height in heights) {
            await show(tester, size: size, studioMode: studioMode);
            await tester.pumpWidget(
              MaterialApp(
                key: ValueKey(height),
                theme: App.buildTheme(settings()),
                home: Scaffold(
                  body: ResizeableScenePreview(
                    initialHeight: height,
                    maxHeight: height,
                  ),
                ),
              ),
            );
            await settle(tester);
            await tester.tap(find.byType(ScenePreviewImage).last);
            await settle(tester);

            final Rect button = buttonRect(tester);
            final Rect picture = tester.getRect(
              find
                  .ancestor(
                    of: find.byType(ScenePreviewImage).last,
                    matching: find.byType(AspectRatio),
                  )
                  .first,
            );
            final Rect corner =
                (picture.bottomRight - const Offset(48, 48)) &
                const Size(44, 44);

            /// `_OverlayToggleButton`: 44 pt, 8 pt from the top right
            final Rect insights = Rect.fromLTWH(size.width - 52, 8, 44, 44);
            final String reason = '$height: $button on $picture';
            expect(button.width, closeTo(44, 0.01), reason: reason);
            expect(button.height, closeTo(44, 0.01), reason: reason);
            expect(
              button.deflate(0.01).overlaps(insights),
              isFalse,
              reason: reason,
            );
            expect(
              button.center.dx,
              inInclusiveRange(picture.left, picture.right),
              reason: reason,
            );
            if (picture.height >= 48 &&
                !corner.overlaps(Rect.fromLTRB(insights.left, 0, 9999, 52))) {
              expect(button.left, closeTo(corner.left, 0.01), reason: reason);
              expect(button.top, closeTo(corner.top, 0.01), reason: reason);
            }
            await tester.pump(const Duration(seconds: 4));
          }
        });
      }
    }

    testWidgets('both, labeled like the scene buttons - only in studio '
        'mode', (tester) async {
      await show(tester);
      expect(find.text('Preview and program'), findsOneWidget);
      expect(find.text('PVW'), findsOneWidget);
      expect(find.text('PGM'), findsOneWidget);
      expect(find.text('Just Chatting'), findsOneWidget);
      expect(find.text('Gameplay'), findsOneWidget);
      expect(
        tester.getCenter(find.text('PVW')).dx,
        lessThan(tester.getCenter(find.text('PGM')).dx),
        reason: 'preview left, like OBS',
      );

      runInAction(() => page.store.studioMode = false);
      await settle(tester);
      expect(find.text('Current OBS scene preview'), findsOneWidget);
      expect(find.byType(StudioPreviewPair), findsNothing);
      expect(find.byIcon(CupertinoIcons.square_split_1x2), findsNothing);
    });

    testWidgets('another canvas has no studio mode', (tester) async {
      await show(tester);
      page.vertical(viewed: true);
      await settle(tester);
      expect(find.byType(StudioPreviewPair), findsNothing);
    });

    testWidgets('the button stacks them and is remembered', (tester) async {
      await show(tester);
      await tester.runAsync(() async {
        await tester.tap(find.byIcon(CupertinoIcons.square_split_1x2));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await settle(tester);
      expect(
        tester.getCenter(find.text('PVW')).dy,
        lessThan(tester.getCenter(find.text('PGM')).dy - 100),
      );
      expect(settings().get(SettingsKeys.StudioPreviewStacked.name), isTrue);
      expect(find.byIcon(CupertinoIcons.square_split_2x1), findsOneWidget);
      expect(
        page.store.shouldRequestPreviewImage,
        isTrue,
        reason: 'the header under the button must not close the card',
      );
    });

    testWidgets('fullscreen: both, a tap shows one, another tap both', (
      tester,
    ) async {
      await show(tester);
      await tester.tap(find.text('PVW'));
      await settle(tester);
      await tester.tap(find.byIcon(CupertinoIcons.fullscreen));
      await settle(tester);
      expect(find.text('PVW'), findsOneWidget);
      expect(find.text('PGM'), findsOneWidget);

      await tester.tap(find.text('PGM'));
      await settle(tester);
      expect(find.text('PVW'), findsNothing);
      expect(find.text('PGM'), findsOneWidget);

      await tester.tap(find.text('PGM'));
      await settle(tester);
      expect(find.text('PVW'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('streaming mode, stacked by itself: the fullscreen button '
        'stays off the names', (tester) async {
      await show(tester, size: const Size(493, 900));
      await tester.pumpWidget(
        MaterialApp(
          theme: App.buildTheme(settings()),
          home: const Scaffold(
            body: ResizeableScenePreview(initialHeight: 640, maxHeight: 640),
          ),
        ),
      );
      await settle(tester);
      final Rect preview = tester.getRect(find.text('PVW'));
      expect(
        preview.bottom,
        lessThan(tester.getRect(find.text('PGM')).top - 100),
      );
      await tester.tap(find.text('PVW'));
      await settle(tester);
      final Rect button = buttonRect(tester);
      expect(button.overlaps(preview), isFalse);
      expect(button.overlaps(tester.getRect(find.text('PGM'))), isFalse);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('a picture shown alone keeps its own state', (tester) async {
      await show(tester);
      await tester.tap(find.text('PVW'));
      await settle(tester);
      await tester.tap(find.byIcon(CupertinoIcons.fullscreen));
      await settle(tester);

      /// Taking over the preview's state would replay the last transition
      State<StatefulWidget> program() => tester.state(
        find.descendant(
          of: find.byKey(const ValueKey(StudioPane.program)),
          matching: find.byType(ScenePreviewImage),
        ),
      );
      final State<StatefulWidget> before = program();
      await tester.tap(find.text('PGM'));
      await settle(tester);
      expect(find.text('PVW'), findsNothing);
      expect(program(), same(before));
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('same scene in both: says so once that settled', (
      tester,
    ) async {
      final Finder note = find.textContaining('may show edits');
      await show(tester);
      expect(note, findsNothing);

      /// The transition button: both the same until OBS swapped them
      runInAction(() {
        page.store.activeSceneName = 'Just Chatting';
      });
      await settle(tester);
      expect(note, findsNothing);
      runInAction(() => page.store.studioModePreviewSceneName = 'Gameplay');
      await tester.pump(const Duration(seconds: 2));
      expect(note, findsNothing);

      runInAction(() => page.store.activeSceneName = 'Gameplay');
      await tester.pump(const Duration(seconds: 2));
      await settle(tester);
      expect(note, findsOneWidget);

      runInAction(() => page.store.studioMode = false);
      await settle(tester);
      expect(note, findsNothing);
      runInAction(() => page.store.studioMode = true);
      await settle(tester);
      expect(note, findsNothing);
      await tester.runAsync(() async {
        await settings().put(SettingsKeys.ExposeStudioControls.name, false);
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(seconds: 2));
      expect(note, findsNothing, reason: 'one picture, nothing to explain');
    });

    testWidgets('wide card: always side by side, on top of each other they '
        'would shrink', (tester) async {
      await tester.runAsync(
        () => settings().put(SettingsKeys.StudioPreviewStacked.name, true),
      );
      await show(tester, size: const Size(1100, 800));
      expect(find.byIcon(CupertinoIcons.square_split_2x1), findsNothing);
      expect(find.byIcon(CupertinoIcons.square_split_1x2), findsNothing);
      expect(
        tester.getCenter(find.text('PVW')).dy,
        tester.getCenter(find.text('PGM')).dy,
      );
    });

    for (final size in const [Size(320, 640), Size(844, 390)]) {
      testWidgets('no overflow: $size', (tester) async {
        await show(tester, size: size);
        expect(tester.takeException(), isNull);
        expect(find.text('PGM'), findsOneWidget);
      });
    }
  });
}
