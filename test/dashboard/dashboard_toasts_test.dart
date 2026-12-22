import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:obs_blade/shared/design/design.dart';
import 'package:obs_blade/stores/shared/network.dart';
import 'package:obs_blade/stores/views/dashboard.dart';
import 'package:obs_blade/types/classes/api/aitum_stream_target.dart';
import 'package:obs_blade/types/classes/command_failure_notice.dart';
import 'package:obs_blade/types/classes/obs_request_ack.dart';
import 'package:obs_blade/types/enums/request_type.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_toasts.dart';

import '../persistence/support/hive_test_harness.dart';

void main() {
  late Directory tempDir;
  late HiveTestHarness harness;
  late DashboardStore dashboardStore;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('dashboard_toasts');
    harness = HiveTestHarness(tempDir);
    await harness.init();
    await harness.openAllBoxes();
    dashboardStore = DashboardStore();
    GetIt.instance.registerSingleton<DashboardStore>(dashboardStore);
    GetIt.instance.registerSingleton<NetworkStore>(NetworkStore());
  });

  tearDown(() async {
    await GetIt.instance.reset();
    await harness.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  /// Placed like the dashboard places them. In a plain [Center] a too long
  /// message looks fine - with only `top` set it was cut off on both sides
  testWidgets('the longest failure wraps inside a narrow phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          brightness: Brightness.dark,
          cupertinoOverrideTheme: const CupertinoThemeData(),
          extensions: const [AppStatusColors.standard, AppTextColors.standard],
        ),
        home: const Scaffold(
          body: Stack(
            alignment: Alignment.topCenter,
            children: [
              SizedBox.expand(),
              Positioned(top: 100, left: 0, right: 0, child: DashboardToasts()),
            ],
          ),
        ),
      ),
    );

    for (final failure in [
      aitumStreamFailure(-2)!,
      aitumStreamFailure(-3)!,
      kAitumStreamNotStarted,
    ]) {
      final message = 'The vertical stream $failure';
      dashboardStore.commandFailureNotice = CommandFailureNotice(
        message: message,
        ack: const ObsRequestAck.rejected(
          RequestType.CallVendorRequest,
          0,
          null,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      final Rect text = tester.getRect(find.text(message));
      expect(text.left, greaterThanOrEqualTo(0), reason: message);
      expect(text.right, lessThanOrEqualTo(320), reason: message);
      expect(tester.takeException(), isNull);
    }
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });
}
