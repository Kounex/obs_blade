import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obs_blade/shared/design/design.dart';
import 'package:obs_blade/shared/dialogs/confirmation.dart';
import 'package:obs_blade/shared/dialogs/input.dart';
import 'package:obs_blade/shared/general/base/adaptive_dialog/adaptive_dialog.dart';
import 'package:obs_blade/utils/modal_handler.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/scene_preview/preview_warning_dialog.dart';

void main() {
  Future<void> open(
    WidgetTester tester,
    Widget dialog, {
    required Size size,
    TargetPlatform platform = TargetPlatform.android,
    double textScale = 1.0,
    double keyboard = 0.0,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          platform: platform,
          extensions: const [AppStatusColors.standard, AppTextColors.standard],
        ),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => ModalHandler.showBaseDialog(
              context: context,
              dialogWidget: MediaQuery.withClampedTextScaling(
                minScaleFactor: textScale,
                child: dialog,
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  final longText = 'A sentence that goes on for quite a while. ' * 12;

  testWidgets('a long text doesn\'t stretch it across a tablet', (
    tester,
  ) async {
    await open(
      tester,
      ConfirmationDialog(title: 'Title', body: longText, onOk: (_) {}),
      size: const Size(1180, 820),
    );
    final Size surface = tester.getSize(
      find
          .descendant(of: find.byType(Dialog), matching: find.byType(Material))
          .first,
    );
    expect(surface.width, kDialogMaxWidth);
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('small phone, large text, keyboard up: scrolls, the actions '
        'stay reachable (${platform.name})', (tester) async {
      bool confirmed = false;
      await open(
        tester,
        ConfirmationDialog(
          title: 'Title',
          body: longText,
          enableDontShowAgainOption: true,
          onOk: (_) => confirmed = true,
        ),
        size: const Size(320, 640),
        platform: platform,
        textScale: 1.6,
        keyboard: 260,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Yes'));
      await tester.pumpAndSettle();
      expect(confirmed, isTrue);
    });
  }

  testWidgets('"Don\'t show this again": its text toggles too', (tester) async {
    bool? dontShow;
    await open(
      tester,
      ConfirmationDialog(
        title: 'Title',
        body: 'Body',
        enableDontShowAgainOption: true,
        onOk: (checked) => dontShow = checked,
      ),
      size: const Size(390, 844),
    );
    await tester.tap(find.text('Don\'t show this again'));
    await tester.pump();
    await tester.tap(find.text('Yes'));
    await tester.pumpAndSettle();
    expect(dontShow, isTrue);
  });

  testWidgets('the preview dialog is text only', (tester) async {
    await open(
      tester,
      PreviewWarningDialog(onOk: (_) {}),
      size: const Size(1180, 820),
      platform: TargetPlatform.iOS,
    );
    expect(find.byType(CupertinoAlertDialog), findsOneWidget);
    expect(find.byType(Icon), findsNothing);
  });

  testWidgets('Cancel isn\'t a destructive action', (tester) async {
    await open(
      tester,
      InputDialog(title: 'Title', body: 'Body', onSave: (_) {}),
      size: const Size(390, 844),
      platform: TargetPlatform.iOS,
    );
    expect(
      tester
          .widget<CupertinoDialogAction>(
            find.widgetWithText(CupertinoDialogAction, 'Cancel'),
          )
          .isDestructiveAction,
      isFalse,
    );
  });
}
