import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_prediction_event.dart';
import 'package:obs_blade/types/classes/twitch/twitch_prediction.dart';
import 'package:obs_blade/utils/twitch/twitch_eventsub_service.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'support/fake_twitch_predictions.dart';
import 'support/twitch_vote_fixtures.dart';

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
    'message_timestamp': '2026-12-01T20:00:00.000Z',
  },
  'payload': {
    'session': {'id': 'session-1', 'status': 'connected'},
  },
});

String _notification(String type, String example, {String broadcaster = 'me'}) {
  final payload = json.decode(example) as Map<String, dynamic>;
  (payload['event'] as Map)['broadcaster_user_id'] = broadcaster;
  return json.encode({
    'metadata': {
      'message_id': '$type-$broadcaster',
      'message_type': 'notification',
      'message_timestamp': '2026-12-01T20:01:00.000Z',
      'subscription_type': type,
      'subscription_version': '1',
    },
    'payload': payload,
  });
}

Map<String, Object?> _event(String example) =>
    Map<String, Object?>.from((json.decode(example) as Map)['event'] as Map);

void main() {
  group('ChannelPredictionEvent.tryParse (the reference\'s payloads)', () {
    test('begin: outcomes without counts, lower-case colors, locks_at', () {
      final p = ChannelPredictionEvent.tryParse(
        'channel.prediction.begin',
        _event(kEventSubPredictionBeginExample),
      )!.prediction;
      expect(p.status, TwitchPredictionStatus.active);
      expect(p.hasCounts, isFalse);
      expect(p.outcomes.map((o) => o.color), [
        TwitchPredictionColor.blue,
        TwitchPredictionColor.pink,
      ]);
      expect(p.deadline, DateTime.parse('2020-07-15T17:21:03.17106713Z'));
    });

    test('progress: users, points, top predictors (won still null)', () {
      final p = ChannelPredictionEvent.tryParse(
        'channel.prediction.progress',
        _event(kEventSubPredictionProgressExample),
      )!.prediction;
      expect(p.totalPoints, 5700);
      expect(p.totalUsers, 3);
      expect(p.outcomes.first.topPredictors.first.userName, 'Cool_Viewer');
      expect(p.outcomes.first.topPredictors.first.pointsWon, isNull);
      expect(p.percentOf(p.outcomes.last), 88);
    });

    test('lock: locked, locked_at, no deadline any more', () {
      final p = ChannelPredictionEvent.tryParse(
        'channel.prediction.lock',
        _event(kEventSubPredictionLockExample),
      )!.prediction;
      expect(p.status, TwitchPredictionStatus.locked);
      expect(p.stage, 1);
      expect(p.lockedAt, isNotNull);
      expect(p.deadline, isNull);
    });

    test('end: resolved with the winner; canceled\'s "" winner is none', () {
      final resolved = ChannelPredictionEvent.tryParse(
        'channel.prediction.end',
        _event(kEventSubPredictionEndExample),
      )!.prediction;
      expect(resolved.status, TwitchPredictionStatus.resolved);
      expect(resolved.winner?.title, 'Yeah!');
      expect(resolved.outcomes.first.topPredictors.first.pointsWon, 667);
      final canceled =
          ChannelPredictionEvent.tryParse('channel.prediction.end', {
            ..._event(kEventSubPredictionEndExample),
            'status': 'canceled',
            'winning_outcome_id': '',
          })!.prediction;
      expect(canceled.status, TwitchPredictionStatus.canceled);
      expect(canceled.winningOutcomeId, isNull);
    });

    test('malformed: no id, unknown / non-final end status - dropped', () {
      final end = _event(kEventSubPredictionEndExample);
      expect(
        ChannelPredictionEvent.tryParse('channel.prediction.end', {
          ...end,
          'id': '',
        }),
        isNull,
      );
      for (final status in ['weird', 'active', 'locked']) {
        expect(
          ChannelPredictionEvent.tryParse('channel.prediction.end', {
            ...end,
            'status': status,
          }),
          isNull,
          reason: status,
        );
      }
      expect(ChannelPredictionEvent.tryParse('channel.poll.end', end), isNull);
    });

    test('merge: lock after progress moves on; a late progress can\'t undo '
        'the lock; begin keeps counts', () {
      final progress = predictionFromEventSubExample(
        kEventSubPredictionProgressExample,
        'channel.prediction.progress',
      );
      final begin = predictionFromEventSubExample(
        kEventSubPredictionBeginExample,
        'channel.prediction.begin',
      );
      final lock = predictionFromEventSubExample(
        kEventSubPredictionLockExample,
        'channel.prediction.lock',
      );
      expect(progress.merge(begin).totalPoints, 5700);
      final locked = progress.merge(lock);
      expect(locked.status, TwitchPredictionStatus.locked);
      expect(locked.locksAt, isNotNull, reason: 'kept from the progress');
      expect(locked.merge(progress).status, TwitchPredictionStatus.locked);
    });
  });

  group('TwitchEventSubService predictions', () {
    late List<_Channel> channels;
    late List<Map<String, dynamic>> posts;
    late List<String> deletes;
    late List<ChannelPredictionEvent> events;

    TwitchEventSubService build({bool on = true}) {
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
      )..onPredictionEvent = on ? events.add : null;
    }

    setUp(() {
      channels = [];
      posts = [];
      deletes = [];
      events = [];
    });

    List<Map<String, dynamic>> predictionPosts() => posts
        .where(
          (post) => (post['type'] as String).startsWith('channel.prediction.'),
        )
        .toList();

    test('subscribes begin / progress / lock / end v1 on the own '
        'broadcaster id; none without the callback', () async {
      final service = build();
      await service.connect(
        accessToken: 't',
        userId: 'me',
        broadcasterId: 'me',
      );
      channels.single.incoming.add(_welcome());
      await pumpEventQueue();
      expect(predictionPosts().map((p) => p['type']), [
        'channel.prediction.begin',
        'channel.prediction.progress',
        'channel.prediction.lock',
        'channel.prediction.end',
      ]);
      for (final post in predictionPosts()) {
        expect(post['version'], '1');
        expect(post['condition'], {'broadcaster_user_id': 'me'});
      }
      final ids = [
        for (final post in predictionPosts()) 'sub-${posts.indexOf(post) + 1}',
      ];
      await service.switchChannel('friend');
      expect(deletes.where(ids.contains), isEmpty);
      await service.dispose();
      expect(deletes, containsAll(ids));

      posts.clear();
      final off = build(on: false);
      await off.connect(accessToken: 't', userId: 'me', broadcasterId: 'me');
      channels.last.incoming.add(_welcome());
      await pumpEventQueue();
      expect(predictionPosts(), isEmpty);
      await off.dispose();
    });

    test('the reference\'s payloads dispatch parsed; another channel\'s '
        'are dropped', () async {
      final service = build();
      await service.connect(
        accessToken: 't',
        userId: 'me',
        broadcasterId: 'me',
      );
      channels.single.incoming
        ..add(_welcome())
        ..add(
          _notification(
            'channel.prediction.begin',
            kEventSubPredictionBeginExample,
          ),
        )
        ..add(
          _notification(
            'channel.prediction.progress',
            kEventSubPredictionProgressExample,
            broadcaster: 'other',
          ),
        )
        ..add(
          _notification(
            'channel.prediction.progress',
            kEventSubPredictionProgressExample,
          ),
        )
        ..add(
          _notification(
            'channel.prediction.lock',
            kEventSubPredictionLockExample,
          ),
        )
        ..add(
          _notification(
            'channel.prediction.end',
            kEventSubPredictionEndExample,
          ),
        );
      await pumpEventQueue();
      expect(events.map((e) => e.kind), [
        ChannelPredictionEventKind.begin,
        ChannelPredictionEventKind.progress,
        ChannelPredictionEventKind.lock,
        ChannelPredictionEventKind.end,
      ]);
      expect(events.last.prediction.winner?.title, 'Yeah!');
      await service.dispose();
    });
  });
}
