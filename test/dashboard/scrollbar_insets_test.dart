import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:mobx/mobx.dart';
import 'package:obs_blade/app.dart';
import 'package:obs_blade/types/classes/api/filter.dart';
import 'package:obs_blade/types/classes/api/scene_item.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/utils/modal_handler.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/dashboard_content.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/dashboard_content_streaming.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/scene_buttons/scene_button.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/scene_buttons/scene_buttons.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/scene_content/audio_inputs/audio_inputs.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/scene_content/media_hub/media_hub.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/scene_content/scene_items/filter_list/filter_list.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/scene_content/scene_items/scene_items.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/scene_preview/scene_preview_image.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/stream_health_pill.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/stream_chat.dart';

import '../persistence/support/hive_test_harness.dart';
import 'support/dashboard_page.dart';

/// Flutter keeps scrollbars (and [ListTile]s) clear of the screen's safe
/// area. Inside a card, a row or a sheet that inset is wrong: on a phone in
/// landscape the bar ran through the middle of the audio card.
void main() {
  late Directory tempDir;
  late HiveTestHarness harness;
  late DashboardPageFixture page;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('scrollbar_insets');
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

  /// iPhone in landscape
  Future<void> show(WidgetTester tester, Widget child) async {
    tester.view
      ..physicalSize = const Size(956, 440)
      ..devicePixelRatio = 1
      ..padding = const FakeViewPadding(
        left: 62,
        top: 20,
        right: 62,
        bottom: 21,
      )
      ..viewPadding = const FakeViewPadding(
        left: 62,
        top: 20,
        right: 62,
        bottom: 21,
      );
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: App.buildTheme(Hive.box<dynamic>(HiveKeys.Settings.name)),
        onGenerateRoute: (_) => MaterialPageRoute<void>(
          settings: RouteSettings(arguments: ScrollController()),
          builder: (_) => Material(child: child),
        ),
      ),
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  ScrollbarPainter bar(WidgetTester tester, Finder within) => tester
      .widgetList<CustomPaint>(
        find.descendant(
          of: find.descendant(of: within, matching: find.byType(Scrollbar)),
          matching: find.byType(CustomPaint),
        ),
      )
      .map((paint) => paint.foregroundPainter)
      .whereType<ScrollbarPainter>()
      .first;

  final platforms = TargetPlatformVariant({
    TargetPlatform.iOS,
    TargetPlatform.android,
  });

  for (final list in const [AudioInputs(), SceneItems(), MediaHub()]) {
    testWidgets('${list.runtimeType}: scrollbar on the edge of the list', (
      tester,
    ) async {
      await page.fill(tester);
      await show(
        tester,
        Center(child: SizedBox(width: 400, height: 220, child: list)),
      );
      expect(bar(tester, find.byWidget(list)).padding, EdgeInsets.zero);
    }, variant: platforms);
  }

  for (final studioMode in [false, true]) {
    testWidgets('streaming mode keeps clear of the notch'
        '${studioMode ? ', two pictures' : ''}', (tester) async {
      await tester.runAsync(
        () => Hive.box<dynamic>(
          HiveKeys.Settings.name,
        ).put(SettingsKeys.ExposeStudioControls.name, studioMode),
      );
      await page.fill(tester);
      page.store.debugSetStudioPreviewImage(page.previewImage);
      runInAction(() {
        page.store.studioMode = studioMode;
        page.store.shouldRequestPreviewImage = true;
      });
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      await show(
        tester,
        PrimaryScrollController(
          controller: scroll,
          scrollDirection: Axis.horizontal,
          automaticallyInheritForPlatforms: TargetPlatform.values.toSet(),
          child: const CustomScrollView(
            primary: false,
            slivers: [DashboardContentStreaming()],
          ),
        ),
      );
      for (final Finder finder in [
        find.byType(StreamHealthPill),
        find.byType(ScenePreviewImage).first,
        find.byType(SceneButton).first,
        find.byType(StreamChat),
        find.byIcon(Icons.tune),
      ]) {
        final Rect rect = tester.getRect(finder);
        expect(rect.left, greaterThan(61.9), reason: '$finder');
        expect(rect.right, lessThan(956 - 61.9), reason: '$finder');
      }
      expect(
        MediaQuery.paddingOf(
          tester.element(find.byType(StreamChat)),
        ).horizontal,
        0,
      );

      /// Only the buttons' bar starts there, too: its right end is in the
      /// middle of the screen
      final EdgeInsets padding = bar(
        tester,
        find.byType(SceneButtons),
      ).padding.resolve(TextDirection.ltr);
      expect(padding.left, 62);
      expect(padding.right, 0);
      expect(padding.bottom, 0);
      expect(tester.takeException(), isNull);
    }, variant: platforms);
  }

  testWidgets('the page adds the side insets once', (tester) async {
    await page.fill(tester);
    await show(tester, const CustomScrollView(slivers: [DashboardContent()]));
    await tester.scrollUntilVisible(
      find.byType(SceneItems),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    final BuildContext context = tester.element(find.byType(SceneItems));
    expect(MediaQuery.paddingOf(context).horizontal, 0);

    /// 62 safe area + the card's own margin, not twice the safe area
    expect(
      tester.getTopLeft(find.byType(SceneItems)).dx,
      inInclusiveRange(62, 90),
    );
  });

  testWidgets('in a sheet the scrollbar reaches the end of the list', (
    tester,
  ) async {
    const item = SceneItem(
      inputKind: 'dshow_input',
      isGroup: false,
      sceneItemBlendMode: null,
      sceneItemEnabled: true,
      sceneItemId: 7,
      sceneItemIndex: 0,
      sceneItemLocked: false,
      sceneItemTransform: null,
      sourceName: 'Facecam',
      sourceType: 'OBS_SOURCE_TYPE_INPUT',
      filters: [
        Filter(
          filterEnabled: true,
          filterIndex: 0,
          filterKind: 'color_filter_v2',
          filterName: 'Color Correction',
          filterSettings: {'brightness': 0.05},
        ),
      ],
    );
    await page.fill(tester);
    runInAction(() => page.store.currentSceneItems = ObservableList.of([item]));
    await show(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => ModalHandler.showBaseBottomSheet<void>(
            context: context,
            height: BaseSheetHeight.tall,
            builder: (_) => const FilterList(sceneItem: item),
          ),
          child: const Text('filters'),
        ),
      ),
    );
    await tester.tap(find.text('filters'));
    await tester.pumpAndSettle();
    expect(bar(tester, find.byType(FilterList)).padding, EdgeInsets.zero);

    /// The sheet itself still keeps clear of the home indicator
    expect(
      tester.getRect(find.byType(FilterList)).bottom,
      lessThanOrEqualTo(440 - 21),
    );
  }, variant: platforms);

  testWidgets("Android's scrollbar isn't black on the dark cards", (
    tester,
  ) async {
    await page.fill(tester);
    await show(
      tester,
      const Center(
        child: SizedBox(width: 400, height: 220, child: AudioInputs()),
      ),
    );
    expect(
      bar(tester, find.byType(AudioInputs)).color.computeLuminance(),
      greaterThan(0.5),
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
