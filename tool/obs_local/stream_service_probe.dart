// Live probe: does a real OBS end up with exactly what the app's
// "Stream Destination" sends? Uses the app's own request builder
// (lib/types/classes/api/obs_stream_service.dart).
//
//   dart run tool/obs_local/stream_service_probe.dart [--host 127.0.0.1] [--port 4455] [--password <pw>]
//
// Works in a temporary OBS profile with made-up keys: creates it, switches
// services in it, switches back and removes it. Doesn't start while OBS
// streams, records, buffers or runs the virtual camera (a profile switch
// resets the outputs). The original profile's settings are compared before
// and after, never printed.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:obs_blade/types/classes/api/obs_stream_service.dart';
import 'package:web_socket_channel/io.dart';

const Duration kTimeout = Duration(seconds: 10);
const String kProbeProfile = 'obs-blade-probe';

Future<void> main(List<String> args) async {
  String option(String name, String fallback) {
    final i = args.indexOf('--$name');
    return i >= 0 && i + 1 < args.length ? args[i + 1] : fallback;
  }

  final channel = IOWebSocketChannel.connect(
    Uri.parse('ws://${option('host', '127.0.0.1')}:${option('port', '4455')}'),
    connectTimeout: kTimeout,
  );
  final messages = StreamController<Map<String, dynamic>>.broadcast();
  Future<Map<String, dynamic>> next(bool Function(Map<String, dynamic>) t) =>
      messages.stream.firstWhere(t).timeout(kTimeout);
  final helloFuture = next((m) => m['op'] == 0);
  channel.stream.listen(
    (m) => messages.add(jsonDecode(m as String) as Map<String, dynamic>),
  );
  await channel.ready.timeout(kTimeout);

  final hello = (await helloFuture)['d'] as Map<String, dynamic>;
  final auth = hello['authentication'] as Map<String, dynamic>?;
  String b64(String s) => base64.encode(sha256.convert(utf8.encode(s)).bytes);
  final identified = next((m) => m['op'] == 2);
  channel.sink.add(
    jsonEncode({
      'op': 1,
      'd': {
        'rpcVersion': 1,
        'eventSubscriptions': 0,
        if (auth != null)
          'authentication': b64(
            '${b64('${option('password', '')}${auth['salt']}')}'
            '${auth['challenge']}',
          ),
      },
    }),
  );
  await identified;

  var counter = 0;
  Future<Map<String, dynamic>> send(
    int op,
    Map<String, dynamic> Function(String id) data,
  ) async {
    final id = 'p${counter++}';
    final answer = next(
      (m) => (m['op'] == op + 1) && m['d']['requestId'] == id,
    );
    channel.sink.add(jsonEncode({'op': op, 'd': data(id)}));
    return (await answer)['d'] as Map<String, dynamic>;
  }

  /// Null when OBS refuses
  Future<Map<String, dynamic>?> request(
    String type, [
    Map<String, dynamic>? data,
  ]) async {
    final answer = await send(
      6,
      (id) => {'requestType': type, 'requestId': id, 'requestData': ?data},
    );
    return answer['requestStatus']['result'] == true
        ? answer['responseData'] as Map<String, dynamic>? ?? const {}
        : null;
  }

  Future<bool> batch(List<Map<String, dynamic>> settings) async {
    final answer = await send(
      8,
      (id) => {
        'requestId': id,
        'haltOnFailure': true,
        'executionType': 0,
        'requests': [
          for (final data in settings)
            {'requestType': 'SetStreamServiceSettings', 'requestData': data},
        ],
      },
    );
    return (answer['results'] as List).every(
      (result) => result['requestStatus']['result'] == true,
    );
  }

  Future<Never> stop(String why, [int code = 1]) async {
    print(why);
    await channel.sink.close();
    exit(code);
  }

  /// OBS answers a profile request before it's in the other profile
  Future<bool> inProfile(String name) async {
    for (var i = 0; i < 60; i++) {
      final list = await request('GetProfileList');
      if (list?['currentProfileName'] == name) return true;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return false;
  }

  final version = await request('GetVersion');
  print(
    'OBS ${version?['obsVersion']} / obs-websocket '
    '${version?['obsWebSocketVersion']}',
  );
  for (final output in [
    'GetStreamStatus',
    'GetRecordStatus',
    'GetReplayBufferStatus',
    'GetVirtualCamStatus',
  ]) {
    if ((await request(output))?['outputActive'] == true) {
      await stop('An output is active ($output) - not touching this OBS.');
    }
  }

  final profiles = (await request('GetProfileList'))!;
  final original = profiles['currentProfileName'] as String;
  final names = (profiles['profiles'] as List).cast<String>();
  if (names.contains(kProbeProfile)) {
    await stop('Profile "$kProbeProfile" already exists - remove it first.');
  }
  final before = jsonEncode(await request('GetStreamServiceSettings'));

  var failures = 0;
  void check(String what, bool ok, [Object? detail]) {
    if (!ok) failures++;
    print('${ok ? 'ok  ' : 'FAIL'} $what${ok ? '' : ': $detail'}');
  }

  if (await request('CreateProfile', {'profileName': kProbeProfile}) == null) {
    await stop('OBS refused to create the temporary profile.');
  }
  try {
    if (!await inProfile(kProbeProfile)) {
      throw StateError('OBS did not switch to the temporary profile');
    }

    Future<(ObsStreamService, Map<String, dynamic>)> read() async {
      final raw = (await request('GetStreamServiceSettings'))!;
      return (
        ObsStreamService.parse(raw, profile: kProbeProfile)!,
        raw['streamServiceSettings'] as Map<String, dynamic>,
      );
    }

    Future<Map<String, dynamic>> change(
      String what,
      ObsStreamDestination destination, {
      required String key,
      String server = '',
    }) async {
      final (now, _) = await read();
      final requests = obsStreamServiceUpdate(
        current: now,
        destination: destination,
        key: key,
        server: server,
      );
      if (requests == null) throw StateError('$what: nothing to send');
      final accepted = await batch(requests);
      final (after, settings) = await read();
      check('$what: accepted', accepted);
      check(
        '$what: destination',
        after.destination == destination,
        after.description,
      );
      check('$what: key', settings['key'] == key, settings);
      print('       $settings');
      return settings;
    }

    final (fresh, freshSettings) = await read();
    print('fresh profile: ${fresh.type} $freshSettings -> ${fresh.name}');

    await change(
      'fresh -> Twitch',
      ObsStreamDestination.twitch,
      key: 'probe_tw1',
    );
    await change('new Twitch key', ObsStreamDestination.twitch, key: 'probe_2');

    /// What the app doesn't do: a plain merge keeps Twitch's address
    await batch([
      {
        'streamServiceType': kObsPresetServiceType,
        'streamServiceSettings': {'service': kObsYouTubeService},
      },
    ]);
    final (_, merged) = await read();
    print('merge only, for comparison: ${merged.keys.toList()}');
    await batch([
      {
        'streamServiceType': kObsPresetServiceType,
        'streamServiceSettings': {'service': kObsTwitchService},
      },
    ]);

    final youTube = await change(
      'Twitch -> YouTube',
      ObsStreamDestination.youtube,
      key: 'probe_yt',
    );
    check(
      'nothing of Twitch is left',
      !youTube.containsKey('multitrack_video_configuration_url') &&
          youTube['service'] == kObsYouTubeService,
      youTube,
    );
    await change(
      'YouTube -> Twitch',
      ObsStreamDestination.twitch,
      key: 'probe_3',
    );
    await change(
      'Twitch -> custom',
      ObsStreamDestination.custom,
      server: 'rtmp://probe.invalid/live',
      key: 'probe_c1',
    );
    await batch([
      {
        'streamServiceType': kObsCustomServiceType,
        'streamServiceSettings': {
          'use_auth': true,
          'username': 'probe',
          'password': 'probe',
        },
      },
    ]);
    final keyOnly = await change(
      'new key, same server',
      ObsStreamDestination.custom,
      key: 'probe_c2',
    );
    check('its login stays', keyOnly['username'] == 'probe', keyOnly);
    final other = await change(
      'another server',
      ObsStreamDestination.custom,
      server: 'rtmp://other.invalid/live',
      key: 'probe_c3',
    );
    check(
      'the login is gone',
      other['use_auth'] != true && !other.containsKey('password'),
      other,
    );
  } catch (e) {
    check('probe ran through', false, e);
  } finally {
    /// A switch that came too late for the check above has to be over first
    await inProfile(kProbeProfile);
    await request('SetCurrentProfile', {'profileName': original});
    await inProfile(original);
    await request('RemoveProfile', {'profileName': kProbeProfile});
    await Future<void>.delayed(const Duration(seconds: 1));
    final after = (await request('GetProfileList'))!;
    check(
      'back in the original profile, probe profile removed',
      after['currentProfileName'] == original &&
          !(after['profiles'] as List).contains(kProbeProfile),
      after,
    );
    check(
      'the original stream settings are unchanged',
      jsonEncode(await request('GetStreamServiceSettings')) == before,
      '(not printed)',
    );
  }
  await stop(
    failures == 0 ? 'PASS' : '$failures FAILED',
    failures == 0 ? 0 : 1,
  );
}
