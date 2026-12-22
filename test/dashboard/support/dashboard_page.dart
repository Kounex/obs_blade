import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mobx/mobx.dart';
import 'package:obs_blade/models/hotkey.dart';
import 'package:obs_blade/stores/shared/network.dart';
import 'package:obs_blade/stores/views/canvas_view.dart';
import 'package:obs_blade/stores/views/dashboard.dart';
import 'package:obs_blade/stores/views/stream_service.dart';
import 'package:obs_blade/types/classes/api/aitum_vertical.dart';
import 'package:obs_blade/types/classes/api/input.dart';
import 'package:obs_blade/types/classes/api/input_channel.dart';
import 'package:obs_blade/types/classes/api/obs_canvas.dart';
import 'package:obs_blade/types/classes/api/obs_stream_service.dart';
import 'package:obs_blade/types/classes/api/scene.dart';
import 'package:obs_blade/types/classes/api/scene_item.dart';
import 'package:obs_blade/types/classes/api/stream_stats.dart';
import 'package:obs_blade/types/classes/api/transition.dart';

/// Shows a fixed destination instead of asking OBS
class FixedStreamServiceStore extends StreamServiceStore {
  FixedStreamServiceStore([ObsStreamService? service]) {
    this.service = service;
  }

  int loads = 0;
  int refreshes = 0;

  /// What [update] was asked to do, and what it answers
  final List<(ObsStreamDestination, {String key, String server})> updates = [];
  StreamServiceUpdateResult result = StreamServiceUpdateResult.done;

  /// What OBS has once [update] is through
  ObsStreamService? after;

  @override
  Future<void> load({bool fresh = false}) async => this.loads++;

  @override
  Future<void> refresh() async => this.refreshes++;

  @override
  Future<StreamServiceUpdateResult> update({
    required ObsStreamService seen,
    required ObsStreamDestination destination,
    String key = '',
    String server = '',
  }) async {
    this.updates.add((destination, key: key, server: server));
    if (this.after != null) runInAction(() => this.service = this.after);
    return this.result;
  }
}

/// The stores behind a whole dashboard page, filled like a running stream -
/// for the layout tests and `tool/widget_shots`. Needs open Hive boxes.
class DashboardPageFixture {
  final DashboardStore store = DashboardStore();
  final CanvasViewStore canvasStore = CanvasViewStore();
  final FixedStreamServiceStore streamService = FixedStreamServiceStore(
    const ObsStreamService(
      profile: 'Twitch',
      type: kObsPresetServiceType,
      service: kObsTwitchService,
      server: 'auto',
      hasKey: true,
    ),
  );

  late Uint8List? previewImage;

  void register() => GetIt.instance
    ..registerSingleton<DashboardStore>(store)
    ..registerSingleton<NetworkStore>(NetworkStore())
    ..registerSingleton<CanvasViewStore>(canvasStore)
    ..registerSingleton<StreamServiceStore>(streamService);

  Future<void> dispose() async {
    canvasStore.dispose();
    await GetIt.instance.reset();
  }

  Input audio(String name, double db, double level) => Input(
    inputKind: 'wasapi_input_capture',
    inputName: name,
    unversionedInputKind: 'wasapi_input_capture',
    inputVolumeDb: db,
    inputVolumeMul: 0.6,
    inputLevelsMul: [
      InputChannel(current: level, average: level * 0.8, potential: level),
      InputChannel(
        current: level * 0.9,
        average: level * 0.7,
        potential: level,
      ),
    ],
  );

  SceneItem item(int id, String name) => SceneItem(
    inputKind: 'image_source',
    isGroup: false,
    sceneItemBlendMode: null,
    sceneItemEnabled: id != 3,
    sceneItemId: id,
    sceneItemIndex: id,
    sceneItemLocked: id == 2,
    sceneItemTransform: null,
    sourceName: name,
    sourceType: 'OBS_SOURCE_TYPE_INPUT',
  );

  /// Live and recording, seven scenes (or [scenes]), a few items and inputs
  Future<void> fill(WidgetTester tester, {List<String>? scenes}) async {
    previewImage = await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      const rect = Rect.fromLTWH(0, 0, 1280, 720);
      canvas.drawRect(
        rect,
        Paint()
          ..shader = ui.Gradient.linear(rect.topLeft, rect.bottomRight, const [
            Color(0xFF27506B),
            Color(0xFF7A3E6B),
          ]),
      );
      final image = await recorder.endRecording().toImage(1280, 720);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data!.buffer.asUint8List();
    });
    runInAction(() {
      store.isLive = true;
      store.latestStreamTimeDurationMS = 3725000;
      store.isRecording = true;
      store.latestRecordTimeDurationMS = 1805000;
      store.scenes = ObservableList.of([
        for (final (i, name)
            in (scenes ??
                    const [
                      'Starting Soon',
                      'Gameplay',
                      'Gameplay + Cam',
                      'Just Chatting',
                      'Be Right Back',
                      'Ending',
                      'Interview',
                    ])
                .indexed)
          Scene(sceneName: name, sceneIndex: i),
      ]);
      store.activeSceneName = 'Gameplay';
      store.studioModePreviewSceneName = 'Just Chatting';
      store.sceneItemsSceneName = 'Gameplay';
      store.currentSceneItems = ObservableList.of([
        item(1, 'Game Capture'),
        item(2, 'Camera'),
        item(3, 'Alert box'),
        item(4, 'Chat overlay'),
        item(5, 'Webcam frame'),
      ]);
      store.allInputs = ObservableList.of([
        audio('Mic/Aux', -6.2, 0.35),
        audio('Desktop Audio', -12.0, 0.2),
        audio('Spotify', -20.4, 0.08),
      ]);
      store.globalInputNames = ObservableList.of(['Mic/Aux', 'Desktop Audio']);
      store.profiles = ObservableList.of(['Twitch', 'YouTube']);
      store.currentProfileName = 'Twitch';
      store.sceneCollections = ObservableList.of(['Main', 'IRL']);
      store.currentSceneCollectionName = 'Main';
      store.hotkeys = ObservableSet.of({Hotkey('Mute'), Hotkey('Replay')});
      const fade = Transition(
        transitionName: 'Fade',
        transitionKind: 'fade_transition',
        transitionFixed: false,
        transitionDuration: 300,
        transitionConfigurable: false,
        transitionSettings: null,
      );
      store.availableTransitions = [fade];
      store.currentTransition = fade;
      store.scenePreviewImageBytes = previewImage;
      store.latestStreamStats = StreamStats(
        kbitsPerSec: 6120,
        totalTime: 3725,
        fps: 60,
        renderTotalFrames: 223500,
        renderSkippedFrames: 12,
        outputTotalFrames: 223400,
        outputSkippedFrames: 3,
        averageFrameTime: 2.4,
        cpuUsage: 7.8,
        memoryUsage: 812,
        freeDiskSpace: 412000,
      );
    });
  }

  /// Aitum's vertical canvas next to the main one - [viewed]: the dashboard
  /// shows its scenes and its outputs card
  void vertical({bool viewed = false}) => runInAction(() {
    canvasStore.canvases = ObservableList.of(const [
      ObsCanvas(
        uuid: 'main',
        name: 'Main',
        isMain: true,
        baseWidth: 1920,
        baseHeight: 1080,
      ),
      ObsCanvas(
        uuid: 'aitum',
        name: kAitumCanvasName,
        isMain: false,
        baseWidth: 1080,
        baseHeight: 1920,
      ),
    ]);
    canvasStore.aitumSupport = AitumSupport.available;
    if (!viewed) return;
    canvasStore.viewedCanvasUuid = 'aitum';
    canvasStore.scenes = ObservableList.of([
      for (final scene in store.scenes ?? const <Scene>[])
        CanvasScene(uuid: scene.sceneName, name: 'V ${scene.sceneName}'),
    ]);
    canvasStore.selectedSceneUuid = 'Gameplay';
    canvasStore.aitumLiveSceneName = 'V Gameplay';
    canvasStore.aitumStatus = const AitumOutputStatus(
      streaming: true,
      recording: true,
    );
  });
}
