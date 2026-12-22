import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:obs_blade/stores/shared/network.dart';
import 'package:obs_blade/stores/views/dashboard.dart';
import 'package:obs_blade/stores/views/stream_service.dart';
import 'package:obs_blade/types/classes/api/obs_stream_service.dart';

import '../persistence/support/hive_test_harness.dart';
import 'support/fake_obs_peer.dart';

/// The main stream's destination against a peer that treats the settings
/// like obs-websocket does (`RequestHandler::SetStreamServiceSettings`):
/// merged for the same service type, replaced for another one, refused with
/// 500 while streaming.
void main() {
  late Directory tempDir;
  late HiveTestHarness harness;
  late FakeObsPeer peer;
  late NetworkStore networkStore;
  late DashboardStore dashboardStore;
  late StreamServiceStore store;

  late String type;
  late Map<String, dynamic> settings;
  late Map<String, String?> profile;
  late bool streaming;

  /// A peer that says yes and keeps its values
  late bool ignoresChanges;

  late String profileName;

  List<Map<String, dynamic>> sent() => peer.batches
      .expand((batch) => (batch['requests'] as List).cast<Map>())
      .where((request) => request['requestType'] == 'SetStreamServiceSettings')
      .map((request) => request['requestData'] as Map<String, dynamic>)
      .toList();

  Future<void> waitFor(bool Function() condition, String description) async {
    for (var i = 0; i < 300; i++) {
      if (condition()) return;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('Timed out waiting for: $description');
  }

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('stream_service');
    harness = HiveTestHarness(tempDir);
    await harness.init();
    await harness.openAllBoxes();

    type = 'rtmp_common';
    settings = {
      'service': 'Twitch',
      'server': 'auto',
      'key': 'live_old',
      'bwtest': true,
      'multitrack_video_configuration_url': 'https://twitch.example/config',
    };
    profile = {};
    streaming = false;
    ignoresChanges = false;
    profileName = 'Main';

    peer = await FakeObsPeer.start();
    peer.batchRejectionFor = (request) => streaming
        ? 500
        /// RequestFieldEmpty: a real OBS refuses `{}` as settings
        : ((request['requestData'] as Map)['streamServiceSettings'] as Map)
              .isEmpty
        ? 403
        : null;
    peer.batchResponseDataFor = (request) {
      if (ignoresChanges) return {};
      final data = request['requestData'] as Map<String, dynamic>;
      final requested = data['streamServiceSettings'] as Map<String, dynamic>;
      settings = data['streamServiceType'] == type
          ? {...settings, ...requested}
          : {...requested};
      type = data['streamServiceType'] as String;
      return {};
    };
    peer.responseDataFor = (request) {
      final data = request['requestData'] as Map<String, dynamic>? ?? {};
      switch (request['requestType']) {
        case 'GetStreamServiceSettings':
          return {
            'streamServiceType': type,
            'streamServiceSettings': {...settings},
          };
        case 'GetProfileList':
          return {
            'currentProfileName': profileName,
            'profiles': [profileName],
          };
        case 'GetProfileParameter':
          return {
            'parameterValue':
                profile['${data['parameterCategory']}/${data['parameterName']}'],
            'defaultParameterValue': null,
          };
      }
      return null;
    };

    networkStore = NetworkStore();
    dashboardStore = DashboardStore();
    GetIt.instance.registerSingleton<NetworkStore>(networkStore);
    GetIt.instance.registerSingleton<DashboardStore>(dashboardStore);
    await networkStore.setOBSWebSocket(peer.connection);
    store = StreamServiceStore()..init();
    await store.load();
  });

  tearDown(() async {
    store.dispose();
    networkStore.closeSession();
    await peer.close();
    await GetIt.instance.reset();
    await harness.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('a new key: only the key goes out, everything else stays', () async {
    expect(store.service!.description, 'Twitch');
    expect(store.service!.hasKey, isTrue);

    final result = await store.update(
      seen: store.service!,
      destination: ObsStreamDestination.twitch,
      key: 'live_new',
    );
    expect(result, StreamServiceUpdateResult.done);
    expect(sent().single['streamServiceSettings'], {'key': 'live_new'});
    expect(settings['key'], 'live_new');
    expect(settings['server'], 'auto');
  });

  test('Twitch -> YouTube: nothing of Twitch is left', () async {
    expect(
      await store.update(
        seen: store.service!,
        destination: ObsStreamDestination.youtube,
        key: 'y1',
      ),
      StreamServiceUpdateResult.done,
    );
    expect(settings.keys, {'service', 'server', 'protocol', 'key'});
    expect(store.service!.destination, ObsStreamDestination.youtube);
  });

  test('another profile with the same service: its key stays', () async {
    final seen = store.service!;
    profileName = 'Second';
    expect(
      await store.update(
        seen: seen,
        destination: ObsStreamDestination.twitch,
        key: 'x',
      ),
      StreamServiceUpdateResult.changedMeanwhile,
    );
    expect(sent(), isEmpty);
    expect(store.service!.profile, 'Second');
  });

  test('a reconnect between reading and writing: nothing is sent', () async {
    final seen = store.service!;
    peer.ackDelay = const Duration(milliseconds: 100);
    final update = store.update(
      seen: seen,
      destination: ObsStreamDestination.twitch,
      key: 'x',
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await networkStore.setOBSWebSocket(peer.connection);
    expect(await update, StreamServiceUpdateResult.failed);
    expect(sent(), isEmpty);
  });

  test('Twitch -> custom -> YouTube', () async {
    expect(
      await store.update(
        seen: store.service!,
        destination: ObsStreamDestination.custom,
        server: 'rtmp://push.example/live',
        key: 'c1',
      ),
      StreamServiceUpdateResult.done,
    );
    expect(store.service!.description, 'push.example');
    expect(settings.containsKey('service'), isFalse);

    expect(
      await store.update(
        seen: store.service!,
        destination: ObsStreamDestination.youtube,
        key: 'y1',
      ),
      StreamServiceUpdateResult.done,
    );
    expect(store.service!.description, 'YouTube');
    expect(settings['key'], 'y1');
  });

  test(
    'refused while streaming, and OBS\' answer alone isn\'t trusted',
    () async {
      streaming = true;
      expect(
        await store.update(
          seen: store.service!,
          destination: ObsStreamDestination.twitch,
          key: 'x',
        ),
        StreamServiceUpdateResult.streaming,
      );

      streaming = false;
      ignoresChanges = true;
      expect(
        await store.update(
          seen: store.service!,
          destination: ObsStreamDestination.twitch,
          key: 'x',
        ),
        StreamServiceUpdateResult.failed,
      );
      expect(settings['key'], 'live_old');
    },
  );

  test('changed on the PC since it was shown: nothing is sent, the store '
      'has the new state', () async {
    final seen = store.service!;
    settings = {'service': 'YouTube - RTMPS', 'server': 'x', 'key': 'yt'};
    expect(
      await store.update(
        seen: seen,
        destination: ObsStreamDestination.twitch,
        key: 'x',
      ),
      StreamServiceUpdateResult.changedMeanwhile,
    );
    expect(sent(), isEmpty);
    expect(store.service!.destination, ObsStreamDestination.youtube);

    /// Same for an account that was connected meanwhile
    final youtube = store.service!;
    profile['Auth/Type'] = 'YouTube - RTMPS';
    expect(
      await store.update(
        seen: youtube,
        destination: ObsStreamDestination.youtube,
        key: 'x',
      ),
      StreamServiceUpdateResult.changedMeanwhile,
    );
    expect(sent(), isEmpty);
    expect(store.service!.lock, ObsStreamServiceLock.connectedAccount);
  });

  test('an unreadable account means unknown, not "none"', () async {
    peer.rejectionFor = (request) =>
        request['requestType'] == 'GetProfileParameter' ? 600 : null;
    await store.load();
    expect(store.service, isNull);
    expect(store.loading, isFalse);
  });

  test('a profile switch reads the other profile\'s destination', () async {
    settings = {'service': 'YouTube - RTMPS', 'key': 'yt'};
    peer.event('CurrentProfileChanged', {'profileName': 'YouTube'});
    dashboardStore.currentProfileName = 'YouTube';
    await waitFor(
      () => store.service?.destination == ObsStreamDestination.youtube,
      'other profile read',
    );
  });

  test('refresh: sees a change on the PC, keeps what it knows when OBS '
      'doesn\'t answer, and leaves OBS alone while live', () async {
    int reads() => peer.requests
        .where((r) => r['requestType'] == 'GetStreamServiceSettings')
        .length;
    settings = {'service': 'YouTube - RTMPS', 'key': 'yt'};
    await store.refresh();
    expect(store.service!.destination, ObsStreamDestination.youtube);

    peer.rejections['GetProfileList'] = 207;
    await store.refresh();
    expect(store.service!.destination, ObsStreamDestination.youtube);
    peer.rejections.clear();

    dashboardStore.isLive = true;
    final before = reads();
    await store.refresh();
    expect(reads(), before);
  });

  test('the key is in nothing the store exposes', () async {
    await store.update(
      seen: store.service!,
      destination: ObsStreamDestination.twitch,
      key: 'live_secret',
    );
    final service = store.service!;
    for (final value in [
      service.type,
      service.service,
      service.server,
      service.name,
      service.description,
    ]) {
      expect(value, isNot(contains('live_secret')));
    }
  });
}
