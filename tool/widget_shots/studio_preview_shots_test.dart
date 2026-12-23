// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';
import 'package:mobx/mobx.dart' show runInAction;
import 'package:obs_blade/stores/pro_store.dart';
import 'package:obs_blade/stores/views/activity.dart';
import 'package:obs_blade/types/classes/activity/activity_event.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/utils/activity/activity_persistence.dart';
import 'package:obs_blade/utils/kick/kick_events_relay_client.dart';
import 'package:obs_blade/utils/pro_purchase_service.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/dashboard_content_streaming.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/resizeable_scene_preview.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/scene_buttons/scene_buttons.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/scene_preview/scene_preview.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/scene_preview/scene_preview_image.dart';

import '../../test/dashboard/support/dashboard_page.dart';
import '../../test/pro/support/fake_pro_purchase_gateway.dart';
import 'support/shots_harness.dart';

/// Studio Mode's two pictures in the scene preview: side by side, stacked,
/// fullscreen and in streaming mode's fixed height.
///
/// PNGs: `studio_<state>_<device>.png`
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

  const sizes = {
    'phone': Size(390, 844),
    'small': Size(320, 640),
    'landscape': Size(844, 390),
    'tablet': Size(820, 1180),
  };

  Future<Uint8List> picture(WidgetTester tester) async =>
      (await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawRect(
          const Rect.fromLTWH(0, 0, 1280, 720),
          Paint()
            ..shader = ui.Gradient.linear(
              Offset.zero,
              const Offset(1280, 720),
              const [Color(0xFF6B5A27), Color(0xFF2F6B3E)],
            ),
        );
        final image = await recorder.endRecording().toImage(1280, 720);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        return data!.buffer.asUint8List();
      }))!;

  for (final state in [
    'side',
    'stacked',
    'loading',
    'fullscreen',
    'stream',
    'same',
    'tapped',
  ]) {
    testWidgets(state, (tester) async {
      final Box<dynamic> settings = Hive.box<dynamic>(HiveKeys.Settings.name);
      await tester.runAsync(() async {
        await settings.put(SettingsKeys.ExposeStudioControls.name, true);
        await settings.put(
          SettingsKeys.StudioPreviewStacked.name,
          state == 'stacked',
        );
      });
      await page.fill(tester);
      final Uint8List next = await picture(tester);
      runInAction(() {
        page.store.studioMode = true;
        page.store.studioModePreviewSceneName = state == 'same'
            ? page.store.activeSceneName
            : 'Just Chatting with a long name';
        page.store.shouldRequestPreviewImage = true;
        if (state == 'loading') page.store.scenePreviewImageBytes = null;
      });
      if (state != 'loading') page.store.debugSetStudioPreviewImage(next);

      /// Decoded before the first shot, or that one stays black
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        for (final bytes in [next, page.previewImage!]) {
          await precacheImage(
            MemoryImage(bytes),
            tester.element(find.byType(SizedBox)),
          );
        }
      });

      for (final MapEntry(key: device, value: size) in sizes.entries) {
        await harness.shot(
          tester,
          'studio_${state}_$device',
          Align(
            alignment: Alignment.topCenter,
            child: state == 'stream'
                ? const ResizeableScenePreview()
                : const SingleChildScrollView(child: ScenePreview()),
          ),
          size: size,
          devicePixelRatio: 1.0,
          beforeCapture: state == 'same'
              ? (tester) async {
                  await tester.pump(const Duration(seconds: 1));
                  await tester.pump(const Duration(milliseconds: 500));
                }
              : state == 'tapped'
              ? (tester) async {
                  await tester.tap(find.text('PVW'));
                  await tester.pump();
                  await tester.pump(const Duration(milliseconds: 400));
                }
              : state != 'fullscreen'
              ? null
              : (tester) async {
                  await tester.tap(find.text('PVW'));
                  await tester.pump(const Duration(milliseconds: 400));
                  await tester.tap(find.byIcon(CupertinoIcons.fullscreen));
                  for (var i = 0; i < 6; i++) {
                    await tester.pump(const Duration(milliseconds: 100));
                  }
                },
        );
      }
      await tester.pump(const Duration(seconds: 4));
    });
  }

  /// PGM / PVW on the scene buttons, the same scene in both and not; the
  /// small ones are streaming mode's
  testWidgets('scene buttons', (tester) async {
    await tester.runAsync(
      () => Hive.box<dynamic>(
        HiveKeys.Settings.name,
      ).put(SettingsKeys.ExposeStudioControls.name, true),
    );
    const names = ['Game', 'Talk', 'Just Chatting', 'Starting Soon Screen'];
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await page.fill(tester, scenes: names);
    for (final (state, program, preview) in const [
      ('same', 'Game', 'Game'),
      ('same_long', 'Just Chatting', 'Just Chatting'),
      ('same_longer', 'Starting Soon Screen', 'Starting Soon Screen'),
      ('two', 'Game', 'Talk'),
    ]) {
      runInAction(() {
        page.store.studioMode = true;
        page.store.activeSceneName = program;
        page.store.studioModePreviewSceneName = preview;
      });
      for (final width in [390.0, 320.0]) {
        await harness.shot(
          tester,
          'studio_buttons_${state}_${width.round()}',
          Column(
            children: [
              const SceneButtons(),
              const SizedBox(height: 24),

              /// Its scrollbar looks for the primary controller
              PrimaryScrollController(
                controller: scroll,
                scrollDirection: Axis.horizontal,
                automaticallyInheritForPlatforms: TargetPlatform.values.toSet(),
                child: const SceneButtons(
                  size: 64,
                  mode: SceneButtonsMode.horizontalScroll,
                ),
              ),
            ],
          ),
          size: Size(width, 340),
          beforeCapture: (tester) =>
              tester.pump(const Duration(milliseconds: 600)),
        );
      }
    }
  });

  /// The fullscreen button on scenes it could get lost on
  for (final (name, color) in const [
    ('white', Color(0xFFFFFFFF)),
    ('black', Color(0xFF000000)),
    ('grey', Color(0xFF808080)),
  ]) {
    testWidgets('button on $name', (tester) async {
      await tester.runAsync(
        () => Hive.box<dynamic>(
          HiveKeys.Settings.name,
        ).put(SettingsKeys.ExposeStudioControls.name, true),
      );
      await page.fill(tester);
      final Uint8List scene = (await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawColor(color, BlendMode.src);
        final image = await recorder.endRecording().toImage(640, 360);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        return data!.buffer.asUint8List();
      }))!;
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(
        () => precacheImage(
          MemoryImage(scene),
          tester.element(find.byType(SizedBox)),
        ),
      );
      runInAction(() {
        page.store.scenePreviewImageBytes = scene;
        page.store.shouldRequestPreviewImage = true;
      });
      page.store.debugSetStudioPreviewImage(scene);
      for (final state in ['one', 'two', 'full']) {
        runInAction(() => page.store.studioMode = state == 'two');
        await harness.shot(
          tester,
          'studio_button_${name}_$state',
          const Align(
            alignment: Alignment.topCenter,
            child: SingleChildScrollView(child: ScenePreview()),
          ),
          size: state == 'full' ? const Size(500, 340) : const Size(390, 300),
          devicePixelRatio: 1.0,
          beforeCapture: (tester) async {
            await tester.tap(find.byType(ScenePreviewImage).last);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 400));
            if (state != 'full') return;
            await tester.tap(find.byIcon(CupertinoIcons.fullscreen));
            for (var i = 0; i < 6; i++) {
              await tester.pump(const Duration(milliseconds: 100));
            }
          },
        );
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpWidget(const SizedBox());
      }
    });
  }

  /// Streaming mode with its overlays: health pill, insights button and
  /// (Pro) unseen activity
  testWidgets('streaming mode', (tester) async {
    late ProStore pro;
    late ActivityStore activity;
    await tester.runAsync(() async {
      final Box<dynamic> settings = Hive.box<dynamic>(HiveKeys.Settings.name);
      await settings.put(SettingsKeys.ExposeStudioControls.name, true);
      await settings.put(SettingsKeys.BoughtPro.name, true);
      await settings.put(SettingsKeys.ProColdStartRestoreDone.name, true);
      pro = ProStore(
        service: ProPurchaseService(gateway: FakeProPurchaseGateway()),
      )..init();
      activity = ActivityStore(
        persistence: MemoryActivityPersistence(),
        isProResolver: () => true,
        relayClient: _NoRelay(),
        relayEnabledResolver: () => true,
        attachPlatformStores: false,
      );
      await activity.init();
      activity.ingest(
        ActivityEvent(
          id: '1',
          platform: ActivityPlatform.twitch,
          channelId: '1',
          kind: ActivityKind.follow,
          actor: const ActivityActor(id: 'Fan', name: 'Fan'),
          timestamp: DateTime.now().toUtc(),
          sources: const {ActivitySource.native: '1'},
          primarySource: ActivitySource.native,
        ),
      );
    });
    GetIt.instance
      ..registerSingleton<ProStore>(pro)
      ..registerSingleton<ActivityStore>(activity);
    await page.fill(tester);
    page.store.debugSetStudioPreviewImage(await picture(tester));
    runInAction(() {
      page.store.studioMode = true;
      page.store.shouldRequestPreviewImage = true;
    });
    for (final (name, size) in const [
      ('warmup', Size(390, 844)),
      ('phone', Size(390, 844)),
      ('se', Size(375, 667)),
      ('small', Size(320, 568)),
      ('low', Size(640, 320)),
      ('tablet', Size(1180, 820)),
      ('tablet_portrait', Size(820, 1180)),
    ]) {
      await harness.shot(
        tester,
        'studio_streaming_$name',
        CustomScrollView(
          controller: ScrollController(),
          slivers: const [DashboardContentStreaming()],
        ),
        size: size,
        devicePixelRatio: 1.0,
        beforeCapture: (tester) async {
          await tester.tap(find.byType(ScenePreviewImage).last);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
        },
      );
      await tester.pump(const Duration(seconds: 4));
    }
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await activity.dispose();
      pro.dispose();
    });
  });
}

class _NoRelay extends KickEventsRelayClient {
  @override
  Future<void> stop() async {}
}
