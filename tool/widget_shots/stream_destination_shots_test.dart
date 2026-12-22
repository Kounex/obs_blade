import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobx/mobx.dart';
import 'package:obs_blade/types/classes/api/obs_stream_service.dart';
import 'package:obs_blade/utils/modal_handler.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/stream_destination/stream_destination_sheet.dart';

import '../../test/dashboard/support/dashboard_page.dart';
import 'support/shots_harness.dart';

/// The "Stream Destination" sheet in every state it can open in.
/// PNGs: `dest_<state>_<phone|small|tablet>.png`
void main() {
  final harness = ShotsHarness();
  late DashboardPageFixture page;

  setUpAll(ShotsHarness.loadFonts);
  setUp(() async {
    await harness.setUp();
    page = DashboardPageFixture()..register();
  });
  tearDown(() async {
    await page.dispose();
    await harness.tearDown();
  });

  const twitch = ObsStreamService(
    profile: 'Streaming',
    type: kObsPresetServiceType,
    service: kObsTwitchService,
    server: 'auto',
    hasKey: true,
  );
  final Map<String, ({ObsStreamService? service, bool live, bool canvas})>
  states = {
    'twitch': (service: twitch, live: false, canvas: false),
    'custom': (
      service: const ObsStreamService(
        profile: 'TikTok',
        type: kObsCustomServiceType,
        server: 'rtmp://push.tiktok.example/live/',
        hasKey: true,
      ),
      live: false,
      canvas: true,
    ),
    'account': (
      service: const ObsStreamService(
        profile: 'Streaming',
        type: kObsPresetServiceType,
        service: kObsYouTubeService,
        connectedAccount: 'YouTube - RTMPS',
      ),
      live: false,
      canvas: false,
    ),
    'enhanced': (
      service: const ObsStreamService(
        profile: 'Streaming',
        type: kObsPresetServiceType,
        service: kObsTwitchService,
        hasKey: true,
        enhancedBroadcasting: true,
      ),
      live: false,
      canvas: false,
    ),
    'live': (service: twitch, live: true, canvas: false),
    'unknown': (service: null, live: false, canvas: false),
  };

  for (final MapEntry(key: name, value: state) in states.entries) {
    testWidgets(name, (tester) async {
      await page.fill(tester);
      if (state.canvas) page.vertical(viewed: true);
      runInAction(() {
        page.store.isLive = state.live;
        page.streamService.service = state.service;
      });
      for (final MapEntry(key: device, value: size) in const {
        'phone': Size(390, 844),
        'small': Size(320, 640),
        'tablet': Size(1180, 820),
      }.entries) {
        await harness.shot(
          tester,
          'dest_${name}_$device',
          ShotsHarness.inSheet(
            () => StreamDestinationSheet(store: page.streamService),
            height: BaseSheetHeight.tall,
          ),
          size: size,
          devicePixelRatio: 1,
        );
      }
    });
  }
}
