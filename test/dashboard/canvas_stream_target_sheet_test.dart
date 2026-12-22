import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';
import 'package:mobx/mobx.dart';
import 'package:obs_blade/models/connection.dart';
import 'package:obs_blade/shared/design/design.dart';
import 'package:obs_blade/stores/shared/network.dart';
import 'package:obs_blade/stores/views/canvas_view.dart';
import 'package:obs_blade/stores/views/dashboard.dart';
import 'package:obs_blade/types/classes/api/aitum_stream_target.dart';
import 'package:obs_blade/types/classes/api/aitum_vertical.dart';
import 'package:obs_blade/types/classes/api/obs_canvas.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/types/enums/web_socket_codes/web_socket_close_code.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/canvas/canvas_stream_target_sheet.dart';

import '../persistence/support/hive_test_harness.dart';
import '../websocket/support/fake_obs_peer.dart';

/// Records what the sheet asks for, answers like Aitum (takes anything)
class _RecordingCanvasStore extends CanvasViewStore {
  final List<String> calls = [];
  bool accepts = true;
  List<String>? names;
  bool unclear = false;

  @override
  Future<AitumOutputs> loadAitumOutputs() async =>
      (names: this.names, unclear: this.unclear);

  @override
  Future<bool> updateAitumStreamTarget({
    required int output,
    String? server,
    String? key,
  }) async {
    this.calls.add('update $output $server $key');
    return this.accepts;
  }

  @override
  Future<void> setAitumStreaming(bool start) async =>
      this.calls.add('start $start');
}

void main() {
  group('values', () {
    test('server: empty keeps OBS\' one, otherwise a full address', () {
      for (final ok in [
        '',
        '  ',
        null,
        'rtmp://push.tiktokcdn.com/stage/',
        ' rtmps://a.b:443/app ',
        'srt://1.2.3.4:9000?mode=caller',
      ]) {
        expect(aitumServerError(ok), isNull, reason: '$ok');
      }
      for (final bad in ['push.tiktokcdn.com', 'rtmp://', 'rtmp:// a', 'key']) {
        expect(aitumServerError(bad), isNotNull, reason: bad);
      }
    });

    test('key: catches the server pasted into it', () {
      expect(aitumStreamKeyError('stream-123?expire=1&sign=a%2Fb'), isNull);
      expect(aitumStreamKeyError(''), isNull);
      expect(aitumStreamKeyError('rtmp://a/live'), contains('server'));
      expect(aitumStreamKeyError('abc def'), contains('spaces'));
    });

    test('remembered targets: per connection, malformed reads as empty', () {
      final raw = AitumStreamTargets.write(
        {
          'name:Laptop': {'output': '#3'},
        },
        'name:PC',
        AitumStreamTargets.empty
            .withUsed('#1', 'rtmp://a')
            .withUsed('#1', null),
      );
      final pc = AitumStreamTargets.read(raw, 'name:PC');
      expect(pc.output, '#1');
      expect(pc.servers, {'#1': 'rtmp://a'});
      expect(AitumStreamTargets.read(raw, 'name:Laptop').output, '#3');

      for (final bad in [
        null,
        'x',
        {'name:PC': 5},
        {
          'name:PC': {'output': 1, 'servers': 'x'},
        },
      ]) {
        final read = AitumStreamTargets.read(bad, 'name:PC');
        expect(read.output, isNull);
        expect(read.servers, isEmpty);
      }
      expect(AitumStreamTargets.read(raw, null).servers, isEmpty);
    });

    test('a server that carries a secret is never remembered, and drops the '
        'one before it', () {
      for (final secret in [
        'srt://1.2.3.4:9000?streamid=abc&passphrase=def',
        'rtmp://user:pass@host/live',
      ]) {
        final targets = AitumStreamTargets.empty
            .withUsed('#0', 'rtmp://old')
            .withUsed('#0', secret);
        expect(targets.servers, isEmpty, reason: secret);
        expect(targets.output, '#0');
      }
    });

    test('initial output: only a safe guess, else the user picks', () {
      int? initial(
        String? output,
        List<String>? names, {
        bool unclear = false,
      }) => AitumStreamTargets(
        output: output,
      ).initialOutput((names: names, unclear: unclear));

      /// Nothing used yet
      expect(initial(null, null), 0);
      expect(initial(null, ['TikTok']), 0);
      expect(initial(null, ['YouTube', 'TikTok']), isNull);

      /// Multistream is there but didn't say: probably several
      expect(initial(null, null, unclear: true), isNull);
      expect(initial('#1', null, unclear: true), 1);

      /// Found again - by name wherever it moved to
      expect(initial('name:TikTok', ['TikTok', 'YouTube']), 0);
      expect(initial('#1', ['TikTok', '']), 1);
      expect(initial('#9', null), 9);

      /// Renamed / removed, or Multistream is gone
      expect(initial('name:TikTok', ['YouTube', 'TikTok 2']), isNull);
      expect(initial('name:TikTok', null), isNull);
      expect(initial('#1', ['YouTube', 'TikTok']), isNull);
      expect(initial('#x', null), isNull);
    });
  });

  group('sheet', () {
    late Directory tempDir;
    late HiveTestHarness harness;
    late FakeObsPeer peer;
    late NetworkStore networkStore;
    late _RecordingCanvasStore canvasStore;
    bool? result;

    Box<dynamic> settings() => Hive.box<dynamic>(HiveKeys.Settings.name);

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('stream_target_sheet');
      harness = HiveTestHarness(tempDir);
      await harness.init();
      await harness.openAllBoxes();

      /// A real session: what is remembered is keyed by its connection
      peer = await FakeObsPeer.start();
      networkStore = NetworkStore();
      GetIt.instance.registerSingleton<NetworkStore>(networkStore);
      GetIt.instance.registerSingleton<DashboardStore>(DashboardStore());
      final Connection connection = peer.connection..name = 'PC';
      expect(
        await networkStore.setOBSWebSocket(connection),
        WebSocketCloseCode.DontClose,
      );

      result = null;
      canvasStore = _RecordingCanvasStore();
      runInAction(() {
        canvasStore.canvases = ObservableList.of(const [
          ObsCanvas(uuid: 'main', name: 'Main', isMain: true),
          ObsCanvas(
            uuid: 'aitum',
            name: kAitumCanvasName,
            isMain: false,
            baseWidth: 1080,
            baseHeight: 1920,
          ),
        ]);
        canvasStore.viewedCanvasUuid = 'aitum';
        canvasStore.aitumSupport = AitumSupport.available;
      });
    });

    tearDown(() async {
      canvasStore.dispose();
      networkStore.closeSession();
      await peer.close();
      await GetIt.instance.reset();
      await harness.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    Future<void> open(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            brightness: Brightness.dark,
            platform: TargetPlatform.iOS,
            cupertinoOverrideTheme: const CupertinoThemeData(),
            extensions: const [
              AppStatusColors.standard,
              AppTextColors.standard,
            ],
          ),
          home: Builder(
            builder: (context) => TextButton(
              child: const Text('open'),
              onPressed: () async =>
                  result = await Navigator.of(context).push<bool>(
                    MaterialPageRoute(
                      builder: (_) => Scaffold(
                        body: CanvasStreamTargetSheet(canvasStore: canvasStore),
                      ),
                    ),
                  ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    /// Server is the first field, the key the last (the dropdown draws a
    /// read-only field in front of them)
    Finder field(String placeholder) => find.byWidgetPredicate(
      (widget) =>
          widget is CupertinoTextField && widget.placeholder == placeholder,
    );
    final server = field('rtmp://...');
    final key = field('New stream key');

    /// The Hive write must run outside the fake-async zone
    Future<void> tapAndSettle(WidgetTester tester, String button) async {
      await tester.runAsync(() async {
        await tester.tap(find.text(button));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await settings().flush();
      });
      await tester.pumpAndSettle();
    }

    testWidgets('save & go live: values first, then the start; server and '
        'output are remembered, the key never is', (tester) async {
      await open(tester);
      await tester.enterText(server, ' rtmp://push.tiktok/live ');
      await tester.enterText(key, ' secret-key-1 ');
      await tester.pump();
      await tapAndSettle(tester, 'Save & go live');

      expect(canvasStore.calls, [
        'update 0 rtmp://push.tiktok/live secret-key-1',
        'start true',
      ]);

      /// Not "saved": no green check over a start that may still fail
      expect(result, isFalse);
      expect(find.byType(CanvasStreamTargetSheet), findsNothing);

      final targets = AitumStreamTargets.read(
        settings().get(SettingsKeys.AitumStreamTargets.name),
        'name:PC',
      );
      expect(targets.servers, {'#0': 'rtmp://push.tiktok/live'});
      expect('${settings().toMap()}', isNot(contains('secret-key')));

      /// Next stream: only the new key is left to paste. The server may
      /// have been changed in OBS since, so it's mentioned but not sent again
      await open(tester);
      expect(
        find.textContaining('Last sent from here: rtmp://push.tiktok/live'),
        findsOneWidget,
      );
      expect(
        tester.widget<CupertinoTextField>(server).controller!.text,
        isEmpty,
      );
      expect(tester.widget<CupertinoTextField>(key).controller!.text, isEmpty);
      canvasStore.calls.clear();
      await tester.enterText(key, 'secret-key-2');
      await tester.pump();
      await tapAndSettle(tester, 'Save & go live');
      expect(canvasStore.calls, ['update 0 null secret-key-2', 'start true']);
      expect(
        AitumStreamTargets.read(
          settings().get(SettingsKeys.AitumStreamTargets.name),
          'name:PC',
        ).servers,
        {'#0': 'rtmp://push.tiktok/live'},
      );
    });

    testWidgets('the key is hidden until revealed', (tester) async {
      await open(tester);
      expect(tester.widget<CupertinoTextField>(key).obscureText, isTrue);
      await tester.tap(find.byIcon(Icons.visibility_off));
      await tester.pump();
      expect(tester.widget<CupertinoTextField>(key).obscureText, isFalse);
      expect(find.byIcon(Icons.visibility), findsOneWidget);
    });

    testWidgets('going live needs a key, saving any value; mixed up values '
        'send nothing', (tester) async {
      await open(tester);
      await tester.tap(find.text('Save'), warnIfMissed: false);
      await tester.tap(find.text('Save & go live'), warnIfMissed: false);
      expect(canvasStore.calls, isEmpty);

      await tester.enterText(server, 'secret-key-1');
      await tester.enterText(key, 'rtmp://push.tiktok/live');
      await tester.pump();
      await tester.tap(find.text('Save & go live'));
      await tester.pumpAndSettle();
      expect(canvasStore.calls, isEmpty);
      expect(find.textContaining('Needs a full address'), findsOneWidget);
      expect(find.textContaining('server address, not a key'), findsOneWidget);
    });

    testWidgets('a refused update keeps the sheet and its values, never '
        'starts', (tester) async {
      canvasStore.accepts = false;
      await open(tester);
      await tester.enterText(key, 'k1');
      await tester.pump();
      await tester.tap(find.text('Save & go live'));
      await tester.pumpAndSettle();

      expect(canvasStore.calls, ['update 0 null k1']);
      expect(find.byType(CanvasStreamTargetSheet), findsOneWidget);
      expect(tester.widget<CupertinoTextField>(key).controller!.text, 'k1');
      expect(find.textContaining('Couldn\'t send this'), findsOneWidget);
      expect(settings().get(SettingsKeys.AitumStreamTargets.name), isNull);
    });

    testWidgets('while streaming: no second start, says when it applies', (
      tester,
    ) async {
      runInAction(
        () =>
            canvasStore.aitumStatus = const AitumOutputStatus(streaming: true),
      );
      await open(tester);
      expect(find.text('Save & go live'), findsNothing);
      expect(find.textContaining('streaming right now'), findsOneWidget);
      await tester.enterText(key, 'k1');
      await tester.pump();
      await tapAndSettle(tester, 'Save');
      expect(canvasStore.calls, ['update 0 null k1']);
      expect(result, isTrue);
    });

    Future<void> remember(WidgetTester tester, AitumStreamTargets targets) =>
        tester.runAsync(
          () => settings().put(
            SettingsKeys.AitumStreamTargets.name,
            AitumStreamTargets.write(null, 'name:PC', targets),
          ),
        );

    Future<void> pick(WidgetTester tester, String from, String to) async {
      await tester.tap(find.text(from));
      await tester.pumpAndSettle();
      await tester.tap(find.text(to).last);
      await tester.pumpAndSettle();
    }

    testWidgets('outputs: named by Multistream, the last server is the '
        'picked one\'s, a typed one stays', (tester) async {
      await remember(
        tester,
        const AitumStreamTargets(
          output: '#1',
          servers: {'name:YouTube': 'rtmp://youtube', '#1': 'rtmp://tiktok'},
        ),
      );
      canvasStore.names = ['YouTube', ''];
      await open(tester);

      /// Aitum's own name for an unnamed output
      expect(find.text('Output 2'), findsOneWidget);
      expect(find.textContaining('here: rtmp://tiktok'), findsOneWidget);
      expect(find.textContaining('Count from the top'), findsNothing);
      expect(find.textContaining('starts every output'), findsOneWidget);

      await pick(tester, 'Output 2', 'YouTube');
      expect(find.textContaining('here: rtmp://youtube'), findsOneWidget);

      await tester.enterText(server, 'rtmp://typed');
      await pick(tester, 'YouTube', 'Output 2');
      expect(find.text('rtmp://typed'), findsOneWidget);
    });

    testWidgets('the output used last was renamed: nothing is preselected or '
        'filled in, nothing can be sent until one is picked', (tester) async {
      await remember(
        tester,
        const AitumStreamTargets(
          output: 'name:TikTok',
          servers: {'name:TikTok': 'rtmp://tiktok'},
        ),
      );
      canvasStore.names = ['YouTube', 'TikTok 2'];
      await open(tester);
      expect(find.text('Pick an output'), findsOneWidget);
      expect(find.textContaining('rtmp://tiktok'), findsNothing);

      await tester.enterText(key, 'k1');
      await tester.pump();
      await tester.tap(find.text('Save & go live'), warnIfMissed: false);
      expect(canvasStore.calls, isEmpty);

      await pick(tester, 'Pick an output', 'TikTok 2');
      await tapAndSettle(tester, 'Save & go live');
      expect(canvasStore.calls, ['update 1 null k1', 'start true']);
      expect(
        AitumStreamTargets.read(
          settings().get(SettingsKeys.AitumStreamTargets.name),
          'name:PC',
        ).output,
        'name:TikTok 2',
      );
    });

    testWidgets('Multistream didn\'t say which outputs there are: nothing is '
        'preselected, one can be picked by number', (tester) async {
      canvasStore.unclear = true;
      await open(tester);
      expect(find.textContaining('Couldn\'t get the names'), findsOneWidget);
      await tester.enterText(key, 'k1');
      await tester.pump();
      await tester.tap(find.text('Save & go live'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(canvasStore.calls, isEmpty);

      await pick(tester, 'Pick an output', 'Output 2');
      await tapAndSettle(tester, 'Save & go live');
      expect(canvasStore.calls, ['update 1 null k1', 'start true']);
    });

    testWidgets('a single named output needs no picking and no warning', (
      tester,
    ) async {
      canvasStore.names = ['TikTok'];
      await open(tester);
      expect(find.text('TikTok'), findsOneWidget);
      expect(find.textContaining('starts every output'), findsNothing);
    });

    testWidgets('the canvas goes away under the open sheet: explained, '
        'nothing to send', (tester) async {
      await open(tester);
      await tester.enterText(key, 'k1');
      runInAction(() => canvasStore.canvases.removeLast());
      await tester.pumpAndSettle();
      expect(find.textContaining('isn\'t in OBS anymore'), findsOneWidget);
      await tester.tap(find.text('Save & go live'), warnIfMissed: false);
      expect(canvasStore.calls, isEmpty);
    });
  });
}
