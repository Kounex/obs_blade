// Live check against a REAL local OBS (macOS, docs/local-obs-e2e.md): Studio
// Mode's two pictures come from the real DashboardStore. Compares each with a
// screenshot of the scene it should show, plays the transition button, drags
// and cancels the T-bar, and measures frame rate and answer times with one
// and with two pictures.
//
// Works on two temporary scenes and removes them; restores program scene,
// transition, duration and studio mode. Refuses to run while OBS streams,
// records or is in studio mode. Not part of any suite - run by hand:
//   flutter test tool/obs_local/studio_pair_live_test.dart
// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';
import 'package:mobx/mobx.dart';
import 'package:obs_blade/models/connection.dart';
import 'package:obs_blade/stores/shared/network.dart';
import 'package:obs_blade/stores/views/dashboard.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/request_type.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/types/enums/web_socket_codes/web_socket_close_code.dart';
import 'package:obs_blade/utils/network_helper.dart';

import '../../test/persistence/support/hive_test_harness.dart';

const String _a = 'OBS Blade probe A';
const String _b = 'OBS Blade probe B';

/// Requests the app itself never sends (creating / removing scenes)
class _RawObs {
  final WebSocket _socket;
  final Map<String, Completer<bool>> _open = {};
  int _id = 0;

  _RawObs._(this._socket);

  static Future<_RawObs> connect(int port) async {
    final raw = _RawObs._(await WebSocket.connect('ws://127.0.0.1:$port'));
    final identified = Completer<void>();
    raw._socket.listen((message) {
      final data = jsonDecode(message as String) as Map<String, dynamic>;
      switch (data['op']) {
        case 0:
          raw._socket.add(
            jsonEncode({
              'op': 1,
              'd': {'rpcVersion': 1, 'eventSubscriptions': 0},
            }),
          );
        case 2:
          identified.complete();
        case 7:
          raw._open
              .remove(data['d']['requestId'])
              ?.complete(data['d']['requestStatus']['result'] as bool);
      }
    });
    await identified.future.timeout(const Duration(seconds: 5));
    return raw;
  }

  Future<bool> call(String type, Map<String, dynamic> data) {
    final id = 'raw${_id++}';
    final done = _open[id] = Completer<bool>();
    _socket.add(
      jsonEncode({
        'op': 6,
        'd': {'requestType': type, 'requestId': id, 'requestData': data},
      }),
    );
    return done.future.timeout(const Duration(seconds: 5));
  }

  Future<void> close() => _socket.close();
}

void main() {
  test('live: preview and program pictures', () async {
    final tempDir = await Directory.systemTemp.createTemp('pair_live');
    final harness = HiveTestHarness(tempDir);
    await harness.init();
    await harness.openAllBoxes();
    final cfg =
        jsonDecode(
              File(
                '${Platform.environment['HOME']}/Library/Application Support/obs-studio/plugin_config/obs-websocket/config.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    if (cfg['auth_required'] == true) fail('needs obs-websocket without auth');
    final raw = await _RawObs.connect(cfg['server_port'] as int? ?? 4455);
    final network = NetworkStore();
    final store = DashboardStore();
    GetIt.instance.registerSingleton<NetworkStore>(network);
    GetIt.instance.registerSingleton<DashboardStore>(store);
    expect(
      await network.setOBSWebSocket(
        Connection(
          '127.0.0.1',
          cfg['server_port'] as int? ?? 4455,
          cfg['server_password'] as String?,
        ),
      ),
      WebSocketCloseCode.DontClose,
    );
    store.handleStream();
    store.initialRequests();
    final socket = network.activeSession!.socket;

    Future<Map<String, dynamic>> req(
      RequestType type, [
      Map<String, dynamic>? data,
    ]) async =>
        (await NetworkHelper.makeScopedRequest(
          socket,
          type,
          data,
        )).responseData ??
        {};
    Future<void> wait(int ms) =>
        Future<void>.delayed(Duration(milliseconds: ms));
    Future<bool> until(bool Function() done, [int ms = 4000]) async {
      final sw = Stopwatch()..start();
      while (!done() && sw.elapsedMilliseconds < ms) {
        await wait(10);
      }
      return done();
    }

    if ((await req(RequestType.GetStreamStatus))['outputActive'] == true ||
        (await req(RequestType.GetRecordStatus))['outputActive'] == true) {
      fail('OBS is live / recording - not touching it');
    }
    if ((await req(RequestType.GetStudioModeEnabled))['studioModeEnabled'] ==
        true) {
      fail('studio mode on - skipping');
    }
    final scenes = await req(RequestType.GetSceneList);
    final String orig = scenes['currentProgramSceneName'] as String;
    if ((scenes['scenes'] as List).any(
      (s) => s['sceneName'] == _a || s['sceneName'] == _b,
    )) {
      fail('probe scenes left over from another run - look at them first');
    }
    final cur = await req(RequestType.GetCurrentSceneTransition);
    final video = await req(RequestType.GetVideoSettings);

    try {
      for (final (scene, color) in const [(_a, 0xFF2040E0), (_b, 0xFF30A030)]) {
        expect(await raw.call('CreateScene', {'sceneName': scene}), isTrue);
        expect(
          await raw.call('CreateInput', {
            'sceneName': scene,
            'inputName': '$scene color',
            'inputKind': 'color_source_v3',
            'inputSettings': {
              'color': color,
              'width': video['baseWidth'],
              'height': video['baseHeight'],
            },
          }),
          isTrue,
        );
      }
      await req(RequestType.SetCurrentSceneTransition, {
        'transitionName': 'Fade',
      });
      await req(RequestType.SetCurrentSceneTransitionDuration, {
        'transitionDuration': 700,
      });
      await req(RequestType.SetCurrentProgramScene, {'sceneName': _a});
      await wait(1200);
      const int width = 540;
      final Map<String, Uint8List> look = {};
      for (final scene in [_a, _b]) {
        final data =
            (await req(RequestType.GetSourceScreenshot, {
                  'sourceName': scene,
                  'imageFormat': store.previewFileFormat,
                  'imageWidth': width,
                  'imageCompressionQuality': -1,
                }))['imageData']
                as String;
        look[scene] = base64Decode(data.split(',').last);
      }
      expect(listEquals(look[_a], look[_b]), isFalse);
      bool program(String s) =>
          listEquals(store.scenePreviewImageBytes, look[s]);
      bool preview(String s) =>
          listEquals(store.studioPreviewImageBytes, look[s]);

      Future<void> measure(String label) async {
        var programFrames = 0;
        var previewFrames = 0;
        final d1 = reaction<Object?>(
          (_) => store.scenePreviewImageBytes,
          (_) => programFrames++,
        );
        final d2 = reaction<Object?>(
          (_) => store.studioPreviewImageBytes,
          (_) => previewFrames++,
        );
        final before = await req(RequestType.GetStats);
        final sw = Stopwatch()..start();
        final List<int> answers = [];
        while (sw.elapsedMilliseconds < 3000) {
          final int at = sw.elapsedMicroseconds;
          await req(RequestType.GetVersion);
          answers.add(sw.elapsedMicroseconds - at);
          await wait(40);
        }
        final after = await req(RequestType.GetStats);
        answers.sort();
        d1();
        d2();
        print(
          '$label: program ${(programFrames / 3).toStringAsFixed(1)}/s, '
          'preview ${(previewFrames / 3).toStringAsFixed(1)}/s; other '
          'answers median ${(answers[answers.length ~/ 2] / 1000).toStringAsFixed(1)} ms, '
          '95 % ${(answers[answers.length * 95 ~/ 100] / 1000).toStringAsFixed(1)} ms; '
          'OBS CPU ${(after['cpuUsage'] as num).toStringAsFixed(1)} %, '
          'frame render ${(after['averageFrameRenderTime'] as num).toStringAsFixed(2)} ms, '
          'frames missed ${(after['renderSkippedFrames'] as num) - (before['renderSkippedFrames'] as num)}',
        );
      }

      await measure('no preview');
      store.setShouldRequestPreviewImage(true);
      await until(() => store.scenePreviewImageBytes != null);
      await measure('one picture, full width');

      await Hive.box<dynamic>(
        HiveKeys.Settings.name,
      ).put(SettingsKeys.ExposeStudioControls.name, true);
      store.setStudioPictureWidth(socket, width);
      await req(RequestType.SetStudioModeEnabled, {'studioModeEnabled': true});
      expect(
        await until(() => program(_a) && preview(_a)),
        isTrue,
        reason: 'same scene in both',
      );
      print('ok  same scene in both');
      await req(RequestType.SetCurrentPreviewScene, {'sceneName': _b});
      expect(await until(() => program(_a) && preview(_b)), isTrue);
      print('ok  preview B, program A');
      for (var i = 0; i < 2; i++) {
        await measure('two pictures, $width px each');
        store.setShouldRequestPreviewImage(false);
        await wait(300);
        await measure('studio mode, no preview');
        store.setShouldRequestPreviewImage(true);
        expect(await until(() => program(_a) && preview(_b)), isTrue);
      }

      final sw = Stopwatch()..start();
      store.transitionStudioMode();
      expect(await until(() => store.previewTransition != null), isTrue);
      final started = store.previewTransition!;
      print(
        'ok  transition button: plays after ${sw.elapsedMilliseconds} ms, '
        '${started.spec}',
      );
      expect(listEquals(started.fromBytes, look[_a]), isTrue);
      expect(listEquals(started.toBytes, look[_b]), isTrue);
      await wait(1500);
      expect(program(_b), isTrue);
      print(
        'ok  after it: program B, preview ${preview(_a)
            ? 'A (swapped)'
            : preview(_b)
            ? 'B (not swapped)'
            : '?'}, '
        'names ${store.studioPreviewPictureScene} | ${store.programPictureScene}',
      );

      await req(RequestType.SetCurrentPreviewScene, {'sceneName': _a});
      await until(() => preview(_a));
      await req(RequestType.SetTBarPosition, {
        'position': 0.5,
        'release': false,
      });
      expect(await until(() => program(_a)), isTrue);
      print('ok  T-bar at half: program picture shows the incoming scene');
      await req(RequestType.SetTBarPosition, {
        'position': 0.0,
        'release': true,
      });
      expect(await until(() => program(_b), 7000), isTrue);
      await wait(1000);
      expect(program(_b), isTrue);
      expect(
        (await req(
          RequestType.GetCurrentProgramScene,
        ))['currentProgramSceneName'],
        _b,
      );
      print('ok  T-bar cancelled: program picture back');

      await req(RequestType.SetStudioModeEnabled, {'studioModeEnabled': false});
      expect(await until(() => store.studioPreviewImageBytes == null), isTrue);
      print('ok  studio mode off: one picture');
    } finally {
      store.setShouldRequestPreviewImage(false);
      await req(RequestType.SetStudioModeEnabled, {'studioModeEnabled': false});
      await req(RequestType.SetCurrentSceneTransition, {
        'transitionName': 'Cut',
      });
      await req(RequestType.SetCurrentProgramScene, {'sceneName': orig});
      await wait(400);
      for (final scene in [_a, _b]) {
        await raw.call('RemoveInput', {'inputName': '$scene color'});
        await raw.call('RemoveScene', {'sceneName': scene});
      }
      await req(RequestType.SetCurrentSceneTransition, {
        'transitionName': cur['transitionName'],
      });
      if (cur['transitionDuration'] is int) {
        await req(RequestType.SetCurrentSceneTransitionDuration, {
          'transitionDuration': cur['transitionDuration'],
        });
      }
      await wait(400);
      final after = await req(RequestType.GetSceneList);
      final now = await req(RequestType.GetCurrentSceneTransition);
      final studio = await req(RequestType.GetStudioModeEnabled);
      print(
        'restored: program same=${after['currentProgramSceneName'] == orig}, '
        'scenes same=${listEquals([for (final s in after['scenes'] as List) s['sceneName']], [for (final s in scenes['scenes'] as List) s['sceneName']])}, '
        'transition same=${now['transitionName'] == cur['transitionName'] && now['transitionDuration'] == cur['transitionDuration']}, '
        'studio mode=${studio['studioModeEnabled']}',
      );
      store.disposeListeners();
      network.closeSession();
      await raw.close();
      await GetIt.instance.reset();
      await harness.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    }
  }, timeout: const Timeout(Duration(minutes: 1)));
}
