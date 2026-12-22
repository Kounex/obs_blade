import 'package:flutter_test/flutter_test.dart';
import 'package:obs_blade/types/classes/api/obs_stream_service.dart';

/// What OBS answers: the settings carry the key, `rtmp_common` the preset's
/// name (obs-studio `plugins/rtmp-services`)
Map<String, dynamic> _answer(String type, Map<String, dynamic> settings) => {
  'streamServiceType': type,
  'streamServiceSettings': settings,
};

void main() {
  ObsStreamService service(
    String type,
    Map<String, dynamic> settings, {
    String? account,
    bool enhanced = false,
  }) => ObsStreamService.parse(
    _answer(type, settings),
    connectedAccount: account,
    enhancedBroadcasting: enhanced,
  )!;

  final twitch = service('rtmp_common', {
    'service': 'Twitch',
    'server': 'auto',
    'key': 'live_1',
  });

  group('parse', () {
    test('names the destination the way the user does', () {
      expect(twitch.destination, ObsStreamDestination.twitch);
      expect(twitch.description, 'Twitch');

      /// Old names included
      for (final name in ['YouTube - RTMPS', 'YouTube / YouTube Gaming']) {
        final youtube = service('rtmp_common', {'service': name});
        expect(youtube.destination, ObsStreamDestination.youtube);
        expect(youtube.description, 'YouTube');
      }

      /// Another protocol: picking YouTube is a switch then, not a new key
      final hls = service('rtmp_common', {'service': 'YouTube - HLS'});
      expect(hls.destination, ObsStreamDestination.currentPreset);
      expect(hls.description, 'YouTube - HLS');

      final facebook = service('rtmp_common', {'service': 'Facebook Live'});
      expect(facebook.destination, ObsStreamDestination.currentPreset);
      expect(facebook.description, 'Facebook Live');

      final custom = service('rtmp_custom', {
        'server': 'rtmp://push.tiktok.example/live',
        'key': 'k',
      });
      expect(custom.destination, ObsStreamDestination.custom);
      expect(custom.name, 'Custom server');
      expect(custom.description, 'push.tiktok.example');
    });

    test('a fresh profile has no destination', () {
      final fresh = service('rtmp_common', {});
      expect(fresh.destination, isNull);
      expect(fresh.lock, isNull);
      expect(fresh.description, 'Not set up');
    });

    test('a server with a login or token isn\'t shown', () {
      String? shown(String server) =>
          service('rtmp_custom', {'server': server}).publicServer;
      expect(shown('rtmp://a.example/live'), 'rtmp://a.example/live');
      expect(shown('rtmp://me:pw@a.example/live'), isNull);
      expect(shown('rtmp://a.example/live?token=1'), isNull);
    });

    test('malformed answers', () {
      expect(ObsStreamService.parse(null), isNull);
      expect(ObsStreamService.parse({}), isNull);
      final odd = ObsStreamService.parse({
        'streamServiceType': 'rtmp_common',
        'streamServiceSettings': 'x',
      })!;
      expect(odd.hasKey, isFalse);
      expect(service('rtmp_common', {'key': 5, 'service': 1}).service, '');
    });

    test('locks: connected account, other service types', () {
      expect(twitch.lock, isNull);
      expect(
        service('rtmp_common', {}, account: ' ').lock,
        isNull,
        reason: 'OBS answers an unset parameter with null or empty',
      );
      expect(
        service('rtmp_custom', {}, account: 'Twitch').lock,
        ObsStreamServiceLock.connectedAccount,
      );
      final whip = service('whip_custom', {'server': 'https://x/whip'});
      expect(whip.lock, ObsStreamServiceLock.unsupportedType);
      expect(whip.destination, isNull);
      expect(
        service('rtmp_custom', {'server': 'srt://1.2.3.4:9000'}).lock,
        ObsStreamServiceLock.unsupportedType,
      );
      expect(service('rtmp_custom', {'server': ''}).lock, isNull);
      expect(
        service('rtmp_custom', {'server': 'rtmp://user:p#ss@host/live'}).lock,
        isNull,
        reason: 'odd, but RTMP: a new key or server still works',
      );
    });
  });

  group('update', () {
    test('same destination: only the key goes out', () {
      expect(
        obsStreamServiceUpdate(
          current: twitch,
          destination: ObsStreamDestination.twitch,
          key: ' live_2 ',
        ),
        [
          _answer('rtmp_common', {'key': 'live_2'}),
        ],
      );
      expect(
        obsStreamServiceUpdate(
          current: twitch,
          destination: ObsStreamDestination.twitch,
        ),
        isNull,
      );
    });

    group('custom server', () {
      final custom = service('rtmp_custom', {
        'server': 'rtmp://a.example/live',
        'key': 'k',
        'use_auth': true,
        'username': 'me',
      });
      List<Map<String, dynamic>>? update(String server, [String key = '']) =>
          obsStreamServiceUpdate(
            current: custom,
            destination: ObsStreamDestination.custom,
            server: server,
            key: key,
          );

      test('the same address keeps its login', () {
        expect(custom.hasLogin, isTrue);
        for (final same in [
          '',
          'rtmp://a.example/live',
          'rtmp://A.example:1935/live/',
        ]) {
          expect(update(same), isNull, reason: same);
          expect(update(same, 'k2'), [
            _answer('rtmp_custom', {'key': 'k2'}),
          ], reason: same);
        }
      });

      test('any other address needs a key and starts from nothing', () {
        for (final other in [
          'rtmp://b.example/live',
          'rtmp://a.example/other',
          'rtmp://a.example:1936/live',
          'rtmps://a.example/live',
          'rtmp://a.example/live?x=1',
        ]) {
          expect(update(other), isNull, reason: other);
          expect(update(other, 'k2'), [
            _answer('rtmp_common', {'service': ''}),
            _answer('rtmp_custom', {
              'server': other,
              'key': 'k2',
              'use_auth': false,
            }),
          ], reason: other);
        }
      });
    });

    test('a switch between presets goes through a new service', () {
      final requests = obsStreamServiceUpdate(
        current: twitch,
        destination: ObsStreamDestination.youtube,
        key: 'yt',
      )!;
      expect(requests.first, _answer('rtmp_custom', {'server': ''}));
      expect(
        requests.last,
        _answer('rtmp_common', {
          'service': 'YouTube - RTMPS',
          'server': 'rtmps://a.rtmps.youtube.com:443/live2',
          'protocol': 'RTMPS',
          'key': 'yt',
        }),
      );
    });

    test('a switch needs its own key (and server) - the old platform\'s key '
        'must never go to the new one', () {
      for (final destination in ObsStreamDestination.values) {
        if (destination == twitch.destination) continue;
        expect(
          obsStreamServiceUpdate(
            current: twitch,
            destination: destination,
            server: 'rtmp://b/live',
          ),
          isNull,
          reason: '$destination',
        );
      }
      expect(
        obsStreamServiceUpdate(
          current: twitch,
          destination: ObsStreamDestination.custom,
          key: 'k',
        ),
        isNull,
      );
    });

    test('Enhanced Broadcasting: a new key is fine, a switch is not', () {
      final enhanced = service('rtmp_common', {
        'service': 'Twitch',
        'key': 'a',
      }, enhanced: true);
      expect(
        obsStreamServiceUpdate(
          current: enhanced,
          destination: ObsStreamDestination.twitch,
          key: 'b',
        ),
        isNotNull,
      );
      expect(
        obsStreamServiceUpdate(
          current: enhanced,
          destination: ObsStreamDestination.youtube,
          key: 'b',
        ),
        isNull,
      );
      expect(
        obsStreamServiceUpdate(
          current: service('rtmp_custom', {
            'server': 'rtmp://a/live',
            'key': 'a',
          }, enhanced: true),
          destination: ObsStreamDestination.custom,
          server: 'rtmp://b/live',
          key: 'b',
        ),
        isNull,
      );
    });

    test('locked: nothing goes out', () {
      expect(
        obsStreamServiceUpdate(
          current: service('rtmp_common', {
            'service': 'Twitch',
          }, account: 'Twitch'),
          destination: ObsStreamDestination.twitch,
          key: 'b',
        ),
        isNull,
      );
    });
  });

  test('server field', () {
    expect(obsStreamServerError(''), isNull);
    expect(obsStreamServerError('srt://1.2.3.4:9000'), isNotNull);
    expect(obsStreamServerError('push.tiktok.example/live'), isNotNull);
    expect(obsStreamServerError('rtmps://host:443/app/'), isNull);

    /// Can't be taken apart, so nobody could say where the stream would go
    expect(obsStreamServerError('rtmp://host:port/live'), isNotNull);
    expect(obsStreamServerError('rtmp://user:p#ss@host/live'), isNotNull);
  });
}
