import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_raid_event.dart';
import 'package:obs_blade/utils/twitch/twitch_eventsub_service.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class _Channel extends Fake implements WebSocketChannel {
  final StreamController<dynamic> incoming = StreamController<dynamic>();

  @override
  Stream<dynamic> get stream => this.incoming.stream;

  @override
  WebSocketSink get sink => _Sink(this);
}

class _Sink extends Fake implements WebSocketSink {
  final _Channel channel;

  _Sink(this.channel);

  @override
  Future<void> close([int? closeCode, String? closeReason]) async {
    await this.channel.incoming.close();
  }
}

String _welcome() => json.encode({
  'metadata': {
    'message_id': 'w1',
    'message_type': 'session_welcome',
    'message_timestamp': '2026-11-30T20:00:00.000Z',
  },
  'payload': {
    'session': {'id': 'session-1', 'status': 'connected'},
  },
});

/// The reference's `channel.raid` payload (EventSub Channel Raid, fetched
/// 2026-11-30), subscribed with `from_broadcaster_user_id`.
String _raid(String from, {Object? viewers = 9001}) => json.encode({
  'metadata': {
    'message_id': 'raid-$from',
    'message_type': 'notification',
    'message_timestamp': '2026-11-30T20:01:30.000Z',
    'subscription_type': 'channel.raid',
    'subscription_version': '1',
  },
  'payload': {
    'subscription': {
      'type': 'channel.raid',
      'version': '1',
      'condition': {
        'from_broadcaster_user_id': from,
        'to_broadcaster_user_id': '',
      },
    },
    'event': {
      'from_broadcaster_user_id': from,
      'from_broadcaster_user_login': 'me_login',
      'from_broadcaster_user_name': 'Me',
      'to_broadcaster_user_id': '1337',
      'to_broadcaster_user_login': 'cooler_user',
      'to_broadcaster_user_name': 'Cooler_User',
      'viewers': viewers,
    },
  },
});

void main() {
  late List<_Channel> channels;
  late List<Map<String, dynamic>> posts;
  late List<String> deletes;
  late List<ChannelRaidEvent> raids;

  TwitchEventSubService build({bool raidsOn = true}) {
    final client = MockClient((request) async {
      if (request.method == 'DELETE') {
        deletes.add(request.url.queryParameters['id']!);
        return http.Response('', 204);
      }
      posts.add(json.decode(request.body) as Map<String, dynamic>);
      return http.Response(
        json.encode({
          'data': [
            {'id': 'sub-${posts.length}'},
          ],
        }),
        202,
      );
    });
    return TwitchEventSubService(
      onChatMessage: (_) {},
      onStateChanged: (_) {},
      onRevoked: (_) {},
      client: client,
      channelFactory: (uri) {
        final channel = _Channel();
        channels.add(channel);
        return channel;
      },
      sleep: (_) async {},
    )..onOutgoingRaid = raidsOn ? raids.add : null;
  }

  setUp(() {
    channels = [];
    posts = [];
    deletes = [];
    raids = [];
  });

  List<Map<String, dynamic>> postsOf(String type) =>
      posts.where((post) => post['type'] == type).toList();

  test('subscribes channel.raid v1 with from_broadcaster_user_id only '
      '(both slots fail the request)', () async {
    final service = build();
    await service.connect(accessToken: 't', userId: 'me', broadcasterId: 'me');
    channels.single.incoming.add(_welcome());
    await pumpEventQueue();

    final raid = postsOf('channel.raid').single;
    expect(raid['version'], '1');
    expect(raid['condition'], {'from_broadcaster_user_id': 'me'});
    expect(raid['transport'], {
      'method': 'websocket',
      'session_id': 'session-1',
    });
    await service.dispose();
  });

  test('no callback, no subscription', () async {
    final service = build(raidsOn: false);
    await service.connect(accessToken: 't', userId: 'me', broadcasterId: 'me');
    channels.single.incoming.add(_welcome());
    await pumpEventQueue();
    expect(postsOf('channel.raid'), isEmpty);
    await service.dispose();
  });

  test('own outgoing raids dispatch parsed; others are dropped', () async {
    final service = build();
    await service.connect(accessToken: 't', userId: 'me', broadcasterId: 'me');
    channels.single.incoming
      ..add(_welcome())
      ..add(_raid('someone-else'))
      ..add(_raid('me'))
      ..add(_raid('me', viewers: null));
    await pumpEventQueue();

    expect(raids, hasLength(2));
    expect(raids.first.fromBroadcasterId, 'me');
    expect(raids.first.toBroadcasterId, '1337');
    expect(raids.first.toBroadcasterName, 'Cooler_User');
    expect(raids.first.viewers, 9001);
    expect(raids.last.viewers, isNull);
    await service.dispose();
  });

  test('a channel switch leaves the raid sub alone; dispose deletes '
      'it', () async {
    final service = build();
    await service.connect(accessToken: 't', userId: 'me', broadcasterId: 'me');
    channels.single.incoming.add(_welcome());
    await pumpEventQueue();
    final raidId = 'sub-${posts.indexOf(postsOf('channel.raid').single) + 1}';
    posts.clear();

    await service.switchChannel('friend');
    expect(deletes, isNot(contains(raidId)));
    expect(postsOf('channel.raid'), isEmpty);

    /// Still delivered while another channel is viewed
    channels.single.incoming.add(_raid('me'));
    await pumpEventQueue();
    expect(raids, hasLength(1));

    await service.dispose();
    expect(deletes, contains(raidId));
  });

  test('a malformed event is dropped', () {
    expect(ChannelRaidEvent.tryParse({'viewers': 3}), isNull);
    final parsed = ChannelRaidEvent.tryParse({
      'from_broadcaster_user_id': 'me',
      'to_broadcaster_user_id': '7',
      'to_broadcaster_user_login': 'friend',
      'to_broadcaster_user_name': '',
    });
    expect(parsed!.toBroadcasterName, 'friend');
    expect(parsed.viewers, isNull);
  });
}
