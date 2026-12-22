import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';
import 'package:mobx/mobx.dart' show ObservableList, runInAction;
import 'package:obs_blade/models/connection.dart';
import 'package:obs_blade/shared/dialogs/confirmation.dart';
import 'package:obs_blade/shared/dialogs/info.dart';
import 'package:obs_blade/shared/dialogs/input.dart';
import 'package:obs_blade/stores/views/canvas_view.dart';
import 'package:obs_blade/stores/views/stream_service.dart';
import 'package:obs_blade/types/classes/api/aitum_vertical.dart';
import 'package:obs_blade/types/classes/api/obs_canvas.dart';
import 'package:obs_blade/types/classes/api/obs_stream_service.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/utils/modal_handler.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/dialogs/start_stop_recording_dialog.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/dialogs/start_stop_streaming_dialog.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/scene_preview/preview_warning_dialog.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/chat_username_bar.dart/dialogs/add_edit_youtube_username.dart';
import 'package:obs_blade/views/home/widgets/saved_connections/edit_dialog.dart';

import '../../test/dashboard/support/dashboard_page.dart';
import 'support/shots_harness.dart';

/// The app's dialogs, opened the way the app opens them, on a phone and a
/// tablet in both looks (Cupertino, Material). One of each body kind: plain
/// text, long text, "don't show again", text fields, no title.
///
/// PNGs: `dlg_<dialog>_<ios|android>_<phone|small|tablet|phone_large>.png`
void main() {
  final harness = ShotsHarness();
  setUpAll(ShotsHarness.loadFonts);
  setUp(() async {
    await harness.setUp();
    GetIt.instance.registerSingleton<StreamServiceStore>(
      FixedStreamServiceStore(
        const ObsStreamService(
          profile: 'Streaming',
          type: kObsPresetServiceType,
          service: kObsTwitchService,
          hasKey: true,
        ),
      ),
    );
  });
  tearDown(() async {
    await GetIt.instance.reset();
    await harness.tearDown();
  });

  void nothing() {}

  void aitum({required bool streaming}) {
    if (GetIt.instance.isRegistered<CanvasViewStore>()) return;
    final store = CanvasViewStore();
    runInAction(() {
      store.canvases = ObservableList.of(const [
        ObsCanvas(uuid: 'aitum', name: kAitumCanvasName, isMain: false),
      ]);
      store.aitumSupport = AitumSupport.available;
      store.aitumStatus = AitumOutputStatus(
        streaming: streaming,
        recording: false,
      );
    });
    GetIt.instance.registerSingleton<CanvasViewStore>(store);
  }

  final Map<String, Widget Function()> dialogs = {
    'preview': () => PreviewWarningDialog(onOk: (_) {}),
    'start_stream': () =>
        StartStopStreamingDialog(isLive: false, onStreamStartStop: nothing),
    'stop_stream': () =>
        StartStopStreamingDialog(isLive: true, onStreamStartStop: nothing),
    'start_stream_aitum': () {
      aitum(streaming: false);
      return StartStopStreamingDialog(
        isLive: false,
        onStreamStartStop: nothing,
      );
    },
    'stop_stream_aitum': () {
      aitum(streaming: true);
      return StartStopStreamingDialog(isLive: true, onStreamStartStop: nothing);
    },
    'record_canvas': () => StartStopRecordingDialog(
      isRecording: false,
      canvasName: 'Aitum Vertical',
      onRecordStartStop: nothing,
    ),
    'confirm_short': () => ConfirmationDialog(
      title: 'Delete Connection',
      body:
          'Are you sure you want to delete this connection? This action '
          'can\'t be undone!',
      isYesDestructive: true,
      onOk: (_) {},
    ),
    'info_untitled': () => const InfoDialog(
      body:
          'Your connection to OBS has been lost and the app was not able to '
          'reconnect.',
    ),
    'input': () => InputDialog(
      title: 'Save Connection',
      body:
          'Please choose a name for the connection so you can recognize it '
          'later on',
      inputPlaceholder: 'Name',
      onSave: (_) {},
    ),
    'edit_connection': () => EditConnectionDialog(
      connection: Connection('192.0.2.20', 4455, 'secret')..name = 'Gaming PC',
    ),
    'youtube_chat': () => AddEditYouTubeUsernameDialog(
      settingsBox: Hive.box(HiveKeys.Settings.name),
    ),
  };

  const sizes = {
    'phone': Size(390, 844),
    'small': Size(320, 640),
    'tablet': Size(1180, 820),
  };

  Widget opened(Widget Function() dialog, {double textScale = 1.0}) => Builder(
    builder: (context) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (ModalRoute.of(context)?.isCurrent ?? false) {
          ModalHandler.showBaseDialog(
            context: context,
            dialogWidget: MediaQuery.withClampedTextScaling(
              minScaleFactor: textScale,
              child: dialog(),
            ),
          );
        }
      });
      return const ColoredBox(
        color: Color(0xFF3A3F55),
        child: Center(child: Text('screen behind the dialog')),
      );
    },
  );

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    final String look = platform == TargetPlatform.iOS ? 'ios' : 'android';
    for (final MapEntry(key: name, value: dialog) in dialogs.entries) {
      testWidgets('$name $look', (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        for (final MapEntry(key: device, value: size) in sizes.entries) {
          await harness.shot(
            tester,
            'dlg_${name}_${look}_$device',
            opened(dialog),
            size: size,
            devicePixelRatio: 1.0,
          );
        }
        await harness.shot(
          tester,
          'dlg_${name}_${look}_phone_large',
          opened(dialog, textScale: 1.6),
          size: sizes['phone']!,
          devicePixelRatio: 1.0,
        );
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }
}
