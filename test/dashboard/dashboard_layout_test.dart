import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:mobx/mobx.dart';
import 'package:obs_blade/app.dart';
import 'package:obs_blade/models/enums/dashboard_element.dart';
import 'package:obs_blade/shared/general/base/card.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/dashboard_content.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/dashboard_element_layout.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/exposed_controls/exposed_controls.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/profile_scene_collection/profile_scene_collection.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/scene_buttons/scene_buttons.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/scene_preview/scene_preview.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/studio_mode_transition_button.dart';

import '../persistence/support/hive_test_harness.dart';
import 'support/dashboard_page.dart';

/// The dashboard as a page: one set of edges for every card at every width,
/// paired rows where there's room, the user's own order left alone.
void main() {
  late Directory tempDir;
  late HiveTestHarness harness;
  late DashboardPageFixture page;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('dashboard_layout');
    harness = HiveTestHarness(tempDir);
    await harness.init();
    await harness.openAllBoxes();
    page = DashboardPageFixture()..register();
  });

  tearDown(() async {
    await page.dispose();
    await harness.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  Box<dynamic> settings() => Hive.box<dynamic>(HiveKeys.Settings.name);

  Future<void> put(
    WidgetTester tester,
    Map<SettingsKeys, Object> values,
  ) async {
    await tester.runAsync(() async {
      for (final MapEntry(:key, :value) in values.entries) {
        await settings().put(key.name, value);
      }
    });
  }

  void resize(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pump(
    WidgetTester tester,
    double width, {
    double height = 3000,
  }) async {
    resize(tester, Size(width, height));
    await tester.pumpWidget(
      MaterialApp(
        theme: App.buildTheme(settings()),
        onGenerateRoute: (_) => MaterialPageRoute(
          settings: RouteSettings(arguments: ScrollController()),
          builder: (_) => const Scaffold(
            body: CustomScrollView(slivers: [DashboardContent()]),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  const everything = {
    SettingsKeys.ExposeProfile: true,
    SettingsKeys.ExposeStreamingControls: true,
    SettingsKeys.ExposeRecordingControls: true,
    SettingsKeys.DontShowPreviewWarning: true,
  };

  Rect rect(WidgetTester tester, Type type) =>
      tester.getRect(find.byType(type));

  /// The visible surface of every card on the page, left to right
  List<Rect> cards(WidgetTester tester) => [
    for (final element in find.byType(BaseCard).evaluate())
      if (element.findAncestorWidgetOfExactType<PageView>() == null)
        tester.getRect(find.byWidget(element.widget)),
  ];

  for (final width in [320.0, 390.0, 820.0, 1032.0, 1376.0, 1800.0]) {
    testWidgets('every card ends at the page\'s edges or its middle: $width', (
      tester,
    ) async {
      await put(tester, everything);
      await page.fill(tester);
      await pump(tester, width);
      expect(tester.takeException(), isNull);

      final double column = width < 1400 ? width : 1400;
      final double left = (width - column) / 2 + 12;
      final double right = width - left;
      final found = cards(tester);
      expect(found.length, greaterThan(3));
      for (final card in found) {
        expect(
          (card.left - left).abs() < 0.01 ||
              (card.left - (width / 2 + 6)).abs() < 0.01,
          isTrue,
          reason: 'left edge of $card',
        );
        expect(
          (card.right - right).abs() < 0.01 ||
              (card.right - (width / 2 - 6)).abs() < 0.01,
          isTrue,
          reason: 'right edge of $card',
        );
      }
    });
  }

  testWidgets('paired rows from 1000 pt on, one column below', (tester) async {
    await put(tester, everything);
    await page.fill(tester);

    await pump(tester, 1032);
    expect(
      rect(tester, ExposedControls).left,
      greaterThan(rect(tester, ProfileSceneCollection).right),
    );
    expect(
      rect(tester, ExposedControls).top,
      rect(tester, ProfileSceneCollection).top,
    );
    expect(
      rect(tester, ScenePreview).left,
      greaterThan(rect(tester, SceneButtons).right),
    );

    await pump(tester, 990);
    expect(
      rect(tester, ExposedControls).top,
      greaterThan(rect(tester, ProfileSceneCollection).bottom),
    );
  });

  testWidgets('an order the user arranged stays one column', (tester) async {
    await put(tester, {
      ...everything,
      SettingsKeys.DashboardElementsOrder: [
        DashboardElement.ScenePreview,
        ...DashboardElement.values.where(
          (element) => element != DashboardElement.ScenePreview,
        ),
      ],
    });
    await page.fill(tester);
    await pump(tester, 1376);
    expect(
      rect(tester, SceneButtons).top,
      greaterThan(rect(tester, ScenePreview).bottom),
    );
  });

  test('which orders count as the default', () {
    const order = DashboardElement.values;
    expect(isDefaultDashboardOrder(order), isTrue);

    List<DashboardElement> swapped(DashboardElement a, DashboardElement b) => [
      for (final element in order)
        element == a
            ? b
            : element == b
            ? a
            : element,
    ];
    expect(
      isDefaultDashboardOrder(
        swapped(DashboardElement.SceneItems, DashboardElement.SceneItemsAudio),
      ),
      isTrue,
      reason: 'left and right of the same row',
    );
    expect(
      isDefaultDashboardOrder(
        swapped(DashboardElement.ScenePreview, DashboardElement.OBSStats),
      ),
      isFalse,
    );
  });

  testWidgets('nothing on the right: the scenes get the whole width', (
    tester,
  ) async {
    await put(tester, {
      SettingsKeys.ExposeProfile: true,
      SettingsKeys.ExposeScenePreview: false,
    });
    await page.fill(tester);
    await pump(tester, 1180);
    expect(find.byType(ScenePreview), findsNothing);
    expect(rect(tester, ProfileSceneCollection).width, 1180 - 24);
  });

  testWidgets('the studio-mode transition hides while another canvas is '
      'shown', (tester) async {
    await put(tester, {SettingsKeys.ExposeStudioControls: true});
    await page.fill(tester);
    page.vertical();
    runInAction(() => page.store.studioMode = true);
    await pump(tester, 1180);
    expect(find.byType(StudioModeTransitionButton), findsOneWidget);

    page.vertical(viewed: true);
    await settle(tester);
    expect(find.byType(StudioModeTransitionButton), findsNothing);
  });

  testWidgets('the preview is open exactly while OBS sends images, also '
      'after a rotation', (tester) async {
    await put(tester, everything);
    await page.fill(tester);
    await pump(tester, 1180, height: 820);
    final Finder image = find.descendant(
      of: find.byType(ScenePreview),
      matching: find.byType(AspectRatio),
    );
    double previewHeight() => rect(tester, ScenePreview).height;
    final double closed = previewHeight();

    runInAction(() => page.store.shouldRequestPreviewImage = true);
    await settle(tester);
    expect(image, findsOneWidget);
    expect(previewHeight(), greaterThan(closed + 200));

    resize(tester, const Size(820, 1180));
    await settle(tester);
    expect(previewHeight(), greaterThan(closed + 200));
    expect(page.store.shouldRequestPreviewImage, isTrue);

    await tester.tap(find.text('Current OBS scene preview'));
    await settle(tester);
    expect(page.store.shouldRequestPreviewImage, isFalse);
    expect(previewHeight(), closed);
  });

  testWidgets('Exposed Controls stay open on the next visit, two columns '
      'where they fit', (tester) async {
    await put(tester, everything);
    await page.fill(tester);
    await pump(tester, 1180);
    expect(find.text('Stop Streaming').hitTestable(), findsNothing);

    await tester.runAsync(() async {
      await tester.tap(find.text('Exposed Controls'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await settle(tester);
    expect(settings().get(SettingsKeys.ExposedControlsExpanded.name), isTrue);

    await tester.pumpWidget(const SizedBox());
    await pump(tester, 1180);
    final stream = find.text('Destination').hitTestable();
    expect(stream, findsOneWidget);
    expect(find.text('Twitch').hitTestable(), findsWidgets);

    await pump(tester, 390);
    expect(find.text('Destination').hitTestable(), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.chevron_right), findsWidgets);
  });
}
