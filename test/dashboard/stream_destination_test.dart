import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:mobx/mobx.dart';
import 'package:obs_blade/app.dart';
import 'package:obs_blade/shared/general/base/adaptive_text_field.dart';
import 'package:obs_blade/shared/general/base/button.dart';
import 'package:obs_blade/stores/views/stream_service.dart';
import 'package:obs_blade/types/classes/api/aitum_vertical.dart';
import 'package:obs_blade/types/classes/api/obs_stream_service.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/dialogs/start_stop_streaming_dialog.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/stream_destination/stream_destination_row.dart';

import '../persistence/support/hive_test_harness.dart';
import 'support/dashboard_page.dart';

/// The way to the main stream's destination and the sheet itself: what it
/// offers, what it asks before replacing something, and when it says why
/// nothing can be changed.
void main() {
  late Directory tempDir;
  late HiveTestHarness harness;
  late DashboardPageFixture page;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('stream_destination');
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

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> show(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: App.buildTheme(Hive.box<dynamic>(HiveKeys.Settings.name)),
        home: Scaffold(body: Center(child: child)),
      ),
    );
    await settle(tester);
  }

  /// Through the row in the exposed Stream controls, like the user
  Future<void> openSheet(
    WidgetTester tester, {
    ObsStreamService? service,
    bool unknown = false,
    bool live = false,
  }) async {
    runInAction(() {
      page.store.isLive = live;
      if (unknown || service != null) page.streamService.service = service;
    });
    await show(tester, const StreamDestinationRow());
    await tester.tap(find.text('Destination'));
    await settle(tester);
    expect(find.text('Stream Destination'), findsOneWidget);
  }

  Finder field(String placeholder) => find.byWidgetPredicate(
    (widget) =>
        widget is BaseAdaptiveTextField && widget.placeholder == placeholder,
  );

  Future<void> type(
    WidgetTester tester,
    String placeholder,
    String text,
  ) async {
    await tester.enterText(field(placeholder), text);
    await tester.pump();
  }

  bool canSave(WidgetTester tester) =>
      tester
          .widget<BaseButton>(find.widgetWithText(BaseButton, 'Save in OBS'))
          .onPressed !=
      null;

  Future<void> save(WidgetTester tester) async {
    await tester.ensureVisible(find.text('Save in OBS'));
    await tester.tap(find.text('Save in OBS'));
    await settle(tester);
  }

  Future<void> pick(WidgetTester tester, String from, String to) async {
    await tester.tap(
      find.descendant(
        of: find.byType(DropdownButton<ObsStreamDestination?>),
        matching: find.text(from),
      ),
    );
    await settle(tester);
    await tester.tap(find.text(to).last);
    await settle(tester);
  }

  testWidgets('the row names the destination and asks OBS once', (
    tester,
  ) async {
    await show(tester, const StreamDestinationRow());
    expect(find.text('Twitch'), findsOneWidget);
    expect(page.streamService.loads, 1);
  });

  testWidgets('in a closed card it asks nothing, in an open one it keeps '
      'asking - OBS sends no event', (tester) async {
    Future<void> card({required bool open}) => show(
      tester,
      AnimatedCrossFade(
        firstChild: const SizedBox(),
        secondChild: const StreamDestinationRow(),
        crossFadeState: open
            ? CrossFadeState.showSecond
            : CrossFadeState.showFirst,
        duration: const Duration(milliseconds: 300),
      ),
    );
    await card(open: false);
    await tester.pump(kStreamServiceRefreshInterval * 2);
    expect(page.streamService.loads + page.streamService.refreshes, 0);

    await card(open: true);
    expect(page.streamService.loads, 1);
    await tester.pump(kStreamServiceRefreshInterval);
    expect(page.streamService.refreshes, 1);

    await card(open: false);
    final int before = page.streamService.refreshes;
    await tester.pump(kStreamServiceRefreshInterval * 2);
    expect(page.streamService.refreshes, before);

    await card(open: true);
    expect(page.streamService.loads, 2, reason: 'opened again');
  });

  testWidgets('a new key: no question asked', (tester) async {
    await openSheet(tester);
    expect(find.text('Main stream · OBS profile Twitch'), findsOneWidget);
    expect(find.text('Stream key is set'), findsOneWidget);
    expect(canSave(tester), isFalse);

    await type(tester, 'New stream key', ' live_new ');
    expect(canSave(tester), isTrue);
    await save(tester);

    expect(page.streamService.updates, [
      (ObsStreamDestination.twitch, key: ' live_new ', server: ''),
    ]);
    expect(find.text('Stream Destination'), findsNothing, reason: 'closed');
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('another service needs its key and a confirmation that names '
      'both and the profile', (tester) async {
    await openSheet(tester);
    await type(tester, 'New stream key', 'typed for twitch');
    await pick(tester, 'Twitch', 'YouTube');

    /// Must not end up at the other platform
    expect(find.text('typed for twitch'), findsNothing);
    expect(canSave(tester), isFalse);

    await type(tester, 'Key for the new destination', 'yt');
    await save(tester);
    expect(find.text('Stream to YouTube?'), findsOneWidget);
    expect(
      find.textContaining('"Twitch" streams to Twitch now'),
      findsOneWidget,
    );
    expect(page.streamService.updates, isEmpty);

    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(page.streamService.updates, isEmpty);

    page.streamService.after = const ObsStreamService(
      profile: 'Twitch',
      type: kObsPresetServiceType,
      service: kObsYouTubeService,
      hasKey: true,
    );
    await save(tester);
    await tester.tap(find.text('Replace'));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(
        find.textContaining('just changed in OBS'),
        findsNothing,
        reason: 'its own save',
      );
    }
    await settle(tester);
    expect(page.streamService.updates.single.$1, ObsStreamDestination.youtube);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the profile switched under the question: what was confirmed '
      'goes to the store, which refuses it', (tester) async {
    await openSheet(tester);
    await pick(tester, 'Twitch', 'YouTube');
    await type(tester, 'Key for the new destination', 'yt');
    await save(tester);
    runInAction(
      () => page.streamService.service = const ObsStreamService(
        profile: 'New',
        type: kObsPresetServiceType,
      ),
    );
    await tester.pump();
    page.streamService.result = StreamServiceUpdateResult.changedMeanwhile;
    await tester.tap(find.text('Replace'));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(page.streamService.updates, [
      (ObsStreamDestination.youtube, key: 'yt', server: ''),
    ]);
    expect(find.text('Saving...'), findsNothing);
    expect(find.textContaining('just changed in OBS'), findsOneWidget);
  });

  testWidgets('a custom server\'s login is announced before it goes', (
    tester,
  ) async {
    await openSheet(
      tester,
      service: const ObsStreamService(
        profile: 'Main',
        type: kObsCustomServiceType,
        server: 'rtmp://a.example/live',
        hasKey: true,
        hasLogin: true,
      ),
    );
    await type(tester, 'rtmp://...', 'rtmp://a.example/other');
    await type(tester, 'Key for the new destination', 'k');
    await save(tester);
    expect(find.textContaining('user name and password'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle(tester);

    for (final address in [
      'a.example/live',
      'rtmp://user:p#ss@a.example/live',
      'rtmp://a.example:port/live',
    ]) {
      await type(tester, 'rtmp://...', address);
      await save(tester);
      expect(tester.takeException(), isNull);
      expect(
        find.text('Needs a full address, like rtmp://...'),
        findsOneWidget,
        reason: address,
      );
    }
    expect(page.streamService.updates, isEmpty);
  });

  for (final (name, service, says) in const [
    (
      'a login',
      ObsStreamService(
        profile: 'Main',
        type: kObsCustomServiceType,
        server: 'rtmp://a.example/live',
        hasLogin: true,
      ),
      'This replaces its server in OBS, and removes the server\'s user name '
          'and password. OBS Blade can\'t bring that back.',
    ),
    (
      'the secret in its address',
      ObsStreamService(
        profile: 'Main',
        type: kObsCustomServiceType,
        server: 'rtmp://a.example/live?token=abc',
      ),
      'This replaces its server in OBS. OBS Blade can\'t bring that back.',
    ),
  ]) {
    testWidgets('a custom server without a key but with $name: asks before '
        'it goes', (tester) async {
      await openSheet(tester, service: service);
      await pick(tester, 'Custom server', 'Twitch');
      await type(tester, 'Key for the new destination', 'k');
      await save(tester);
      expect(find.text('Stream to Twitch?'), findsOneWidget);
      expect(find.textContaining(says), findsOneWidget);
      expect(find.textContaining('token=abc'), findsNothing);
      expect(page.streamService.updates, isEmpty);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(page.streamService.updates, isEmpty);
    });
  }

  testWidgets('a profile without a service: pick one, nothing to lose', (
    tester,
  ) async {
    await openSheet(
      tester,
      service: const ObsStreamService(
        profile: 'New',
        type: kObsPresetServiceType,
      ),
    );
    await pick(tester, 'Pick a service', 'Twitch');
    await type(tester, 'New stream key', 'k');
    await save(tester);
    expect(page.streamService.updates.single.$1, ObsStreamDestination.twitch);
    await tester.pump(const Duration(seconds: 5));
  });

  for (final (name, service, live, text) in [
    (
      'connected account',
      const ObsStreamService(
        type: kObsPresetServiceType,
        service: kObsTwitchService,
        connectedAccount: 'Twitch',
      ),
      false,
      'A Twitch account is connected in OBS.',
    ),
    (
      'YouTube account',
      const ObsStreamService(
        type: kObsPresetServiceType,
        service: kObsYouTubeService,
        connectedAccount: 'YouTube - RTMPS',
      ),
      false,
      'The broadcast is picked in OBS too',
    ),
    (
      'WHIP',
      const ObsStreamService(type: 'whip_custom'),
      false,
      'can only be changed in OBS',
    ),
    ('live', null, true, 'You\'re live.'),
  ]) {
    testWidgets('$name: says why, no fields', (tester) async {
      await openSheet(tester, service: service, live: live);
      expect(find.textContaining(text), findsOneWidget);
      expect(find.byType(BaseAdaptiveTextField), findsNothing);
      expect(find.text('Save in OBS'), findsNothing);
      if (name == 'WHIP') {
        expect(find.textContaining('key'), findsNothing, reason: 'has none');
      }
    });
  }

  testWidgets('OBS didn\'t answer: nothing to edit, try again', (tester) async {
    await openSheet(tester, unknown: true);
    expect(find.byType(BaseAdaptiveTextField), findsNothing);
    final int before = page.streamService.loads;
    await tester.tap(find.text('Try again'));
    expect(page.streamService.loads, before + 1);
  });

  testWidgets('Enhanced Broadcasting: only the current service', (
    tester,
  ) async {
    await openSheet(
      tester,
      service: const ObsStreamService(
        profile: 'Main',
        type: kObsPresetServiceType,
        service: kObsTwitchService,
        hasKey: true,
        enhancedBroadcasting: true,
      ),
    );
    expect(find.textContaining('Enhanced Broadcasting is on'), findsOneWidget);
    expect(
      tester
          .widget<DropdownButton<ObsStreamDestination?>>(
            find.byType(DropdownButton<ObsStreamDestination?>),
          )
          .items!
          .length,
      1,
    );
    await type(tester, 'New stream key', 'k');
    expect(canSave(tester), isTrue);
  });

  testWidgets('refused or changed on the PC: the sheet stays and says so', (
    tester,
  ) async {
    await openSheet(tester);
    page.streamService.result = StreamServiceUpdateResult.streaming;
    await type(tester, 'New stream key', 'k');
    await save(tester);
    expect(find.textContaining('OBS is streaming.'), findsOneWidget);
    expect(find.text('k'), findsOneWidget, reason: 'what was typed stays');

    runInAction(
      () => page.streamService.service = const ObsStreamService(
        profile: 'Other',
        type: kObsPresetServiceType,
        service: 'Facebook Live',
        hasKey: true,
      ),
    );
    await settle(tester);
    expect(find.text('Main stream · OBS profile Other'), findsOneWidget);
    expect(find.text('k'), findsNothing, reason: 'meant for the old profile');
    expect(find.textContaining('just changed in OBS'), findsOneWidget);
  });

  testWidgets('the start dialog says where it goes - for the main stream', (
    tester,
  ) async {
    await show(
      tester,
      StartStopStreamingDialog(isLive: false, onStreamStartStop: () {}),
    );
    expect(find.text('Streams to Twitch · Profile Twitch'), findsOneWidget);

    await show(
      tester,
      StartStopStreamingDialog(
        isLive: false,
        canvasName: 'Aitum Vertical',
        onStreamStartStop: () {},
      ),
    );
    expect(find.textContaining('Streams to'), findsNothing);
  });

  testWidgets('the start / stop dialog says that Aitum Vertical\'s stream may '
      'go along', (tester) async {
    Future<void> dialog({required bool isLive, String? canvasName}) => show(
      tester,
      StartStopStreamingDialog(
        key: UniqueKey(),
        isLive: isLive,
        canvasName: canvasName,
        onStreamStartStop: () {},
      ),
    );
    void aitum({required bool streaming}) => runInAction(
      () => page.canvasStore.aitumStatus = AitumOutputStatus(
        streaming: streaming,
        recording: false,
      ),
    );
    final note = find.textContaining('depending on its settings');

    await dialog(isLive: false);
    expect(note, findsNothing, reason: 'no Aitum Vertical');

    page.vertical();
    await dialog(isLive: false);
    expect(find.textContaining('may start too'), findsOneWidget);
    await dialog(isLive: true);
    expect(note, findsNothing, reason: 'its stream is off');

    aitum(streaming: true);
    await tester.pump();
    expect(find.textContaining('may stop as well'), findsOneWidget);
    await dialog(isLive: false);
    expect(note, findsNothing, reason: 'its stream already runs');

    await dialog(isLive: true, canvasName: 'Aitum Vertical');
    expect(note, findsNothing, reason: 'its own dialog');
  });
}
