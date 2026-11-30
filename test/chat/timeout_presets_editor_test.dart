import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:obs_blade/models/enums/chat_type.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/utils/chat_timeout_presets.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/native_chat_options_sheet.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/timeout_presets_editor.dart';

import '../persistence/support/hive_test_harness.dart';

void main() {
  late Directory tempDir;
  late HiveTestHarness harness;

  Box settingsBox() => Hive.box(HiveKeys.Settings.name);
  Object? saved() => settingsBox().get(SettingsKeys.ChatTimeoutPresets.name);

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('timeout_presets_editor');
    harness = HiveTestHarness(tempDir);
    await harness.init();
    await Hive.openBox(HiveKeys.Settings.name);
  });

  /// Writes made by taps sit on the fake-async clock - close Hive inside
  /// the test zone, or the tearDown's close waits on them forever
  Future<void> closeHiveInZone(WidgetTester tester) async {
    var closed = false;
    unawaited(harness.close().then((_) => closed = true));
    for (var i = 0; i < 150 && !closed; i++) {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    await tester.pump();
    expect(closed, isTrue);
  }

  tearDown(() async {
    await harness.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  Future<void> pumpEditor(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: TimeoutPresetsEditor()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> typeAndAdd(
    WidgetTester tester,
    String amount,
    ChatTimeoutUnit unit,
  ) async {
    await tester.tap(find.text(unit.label));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('timeout-presets-amount')),
      amount,
    );
    await tester.pump();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
  }

  List<String> rowLabels(WidgetTester tester) => [
    for (final seconds in readChatTimeoutPresets())
      formatChatTimeoutDuration(seconds),
  ];

  testWidgets('a fresh install shows the built-in list; rows a platform '
      'can\'t send say where they are hidden', (tester) async {
    await pumpEditor(tester);

    for (final seconds in kChatTimeoutPresetsDefault) {
      expect(find.text(formatChatTimeoutDuration(seconds)), findsOneWidget);
    }
    expect(find.text('Not on YouTube (over 24 hours)'), findsOneWidget);
    expect(find.textContaining('200 units'), findsOneWidget);
    expect(saved(), isNull, reason: 'looking writes nothing');
  });

  testWidgets('Add: amount + unit, label derived, hint before adding, '
      'saved at the end', (tester) async {
    await pumpEditor(tester);

    await tester.tap(find.text('Seconds'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('timeout-presets-amount')),
      '90',
    );
    await tester.pump();
    expect(
      find.text('Adds "90 seconds" - not on Kick (whole minutes only)'),
      findsOneWidget,
    );

    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();

    expect(saved(), '${kChatTimeoutPresetsDefault.join(',')},90');
    expect(find.text('90 seconds'), findsOneWidget);
    expect(find.text('Not on Kick (whole minutes only)'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('timeout-presets-amount')))
          .controller!
          .text,
      isEmpty,
    );

    await closeHiveInZone(tester);
  });

  testWidgets('Add refuses empty, repeats and over 2 weeks with a reason', (
    tester,
  ) async {
    await pumpEditor(tester);

    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a duration'), findsOneWidget);

    await typeAndAdd(tester, '10', ChatTimeoutUnit.minutes);
    expect(find.text('Already in the list'), findsOneWidget);

    await typeAndAdd(tester, '15', ChatTimeoutUnit.days);
    expect(
      find.text('Timeouts go up to 2 weeks - longer is a ban'),
      findsOneWidget,
    );

    /// A huge amount doesn't overflow into a small one
    await typeAndAdd(tester, '9999999', ChatTimeoutUnit.days);
    expect(
      find.text('Timeouts go up to 2 weeks - longer is a ban'),
      findsOneWidget,
    );
    expect(saved(), isNull);

    await typeAndAdd(tester, '14', ChatTimeoutUnit.days);
    expect(readChatTimeoutPresets().last, 1209600);
    expect(
      find.text('Not on Kick (over 1 week) or YouTube (over 24 hours)'),
      findsOneWidget,
    );

    await closeHiveInZone(tester);
  });

  testWidgets('remove drops a row; the last one can\'t go', (tester) async {
    await tester.runAsync(() => writeChatTimeoutPresets(const [60, 300]));
    await pumpEditor(tester);

    await tester.tap(find.byTooltip('Remove 1 minute'));
    await tester.pumpAndSettle();
    expect(readChatTimeoutPresets(), [300]);
    expect(find.text('1 minute'), findsNothing);

    await tester.tap(find.byTooltip('Remove 5 minutes'));
    await tester.pumpAndSettle();
    expect(readChatTimeoutPresets(), [300]);
    expect(find.text('5 minutes'), findsOneWidget);

    await closeHiveInZone(tester);
  });

  testWidgets('drag handle reorders and saves', (tester) async {
    await tester.runAsync(() => writeChatTimeoutPresets(const [60, 300, 600]));
    await pumpEditor(tester);

    final handle = find.byIcon(CupertinoIcons.line_horizontal_3).first;
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await tester.pump(const Duration(milliseconds: 50));
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(0, 15));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();

    /// Dragged past both other rows: last, nothing lost or doubled
    expect(readChatTimeoutPresets(), [300, 600, 60]);
    expect(rowLabels(tester), ['5 minutes', '10 minutes', '1 minute']);

    await closeHiveInZone(tester);
  });

  testWidgets('options → All chats → Timeout presets; Reset goes back to '
      'the built-in list', (tester) async {
    await tester.runAsync(() => writeChatTimeoutPresets(const [90]));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  showNativeChatOptionsSheet(context, chatType: ChatType.Kick),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Timeout presets'));
    await tester.pumpAndSettle();
    expect(
      find.text('Durations offered when you time someone out'),
      findsOneWidget,
    );
    await tester.tap(find.text('Timeout presets'));
    await tester.pumpAndSettle();

    expect(find.byType(TimeoutPresetsEditor), findsOneWidget);
    expect(find.text('90 seconds'), findsOneWidget);

    await tester.tap(find.text('Reset'));
    await tester.pumpAndSettle();
    expect(
      settingsBox().containsKey(SettingsKeys.ChatTimeoutPresets.name),
      isFalse,
    );
    expect(find.text('90 seconds'), findsNothing);
    expect(find.text('1 minute'), findsOneWidget);

    await closeHiveInZone(tester);
  });
}
