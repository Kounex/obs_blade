import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_poll_event.dart';
import 'package:obs_blade/types/classes/twitch/twitch_poll.dart';
import 'package:obs_blade/utils/twitch/twitch_eventsub_service.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'support/fake_twitch_polls.dart';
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

/// A WebSocket notification carrying the reference's payload example for
/// [type] verbatim, its broadcaster swapped to [broadcaster].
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
  group('ChannelPollEvent.tryParse (the reference\'s payloads)', () {
    test('begin: choices without counts, ends_at, channel points', () {
      final event = ChannelPollEvent.tryParse(
        'channel.poll.begin',
        _event(kEventSubPollBeginExample),
      )!;
      expect(event.kind, ChannelPollEventKind.begin);
      final poll = event.poll;
      expect(poll.id, 'ed961efd-8a3f-4cf5-a9d0-e616c590cd2a');
      expect(poll.broadcasterId, '1337');
      expect(poll.title, 'Aren\'t shoes just really hard socks?');
      expect(poll.choices.map((c) => c.title), ['Yeah!', 'No!', 'Maybe!']);
      expect(poll.choices.every((c) => c.votes == 0), isTrue);
      expect(poll.hasCounts, isFalse);
      expect(poll.status, TwitchPollStatus.active);
      expect(poll.channelPointsVoting, isTrue);
      expect(poll.channelPointsPerVote, 10);
      expect(poll.deadline, DateTime.parse('2020-07-15T17:21:03.17106713Z'));
    });

    test('progress: counts (votes include channel points votes)', () {
      final poll = ChannelPollEvent.tryParse(
        'channel.poll.progress',
        _event(kEventSubPollProgressExample),
      )!.poll;
      expect(poll.hasCounts, isTrue);
      expect(poll.choices.map((c) => c.votes), [12, 14, 9]);
      expect(poll.choices.map((c) => c.channelPointsVotes), [7, 4, 7]);
      expect(poll.totalVotes, 35);
      expect(poll.leaders.single.title, 'No!');
      expect(poll.percentOf(poll.choices[1]), 40);
    });

    test('end: lower-case status, ended_at, the winner', () {
      final poll = ChannelPollEvent.tryParse(
        'channel.poll.end',
        _event(kEventSubPollEndExample),
      )!.poll;
      expect(poll.status, TwitchPollStatus.completed);
      expect(poll.isOver, isTrue);
      expect(poll.deadline, isNull);
      expect(poll.endedAt, DateTime.parse('2020-07-15T17:21:03.17106713Z'));
      expect(poll.leaders.single.title, 'Yellow');
      for (final status in ['terminated', 'archived']) {
        expect(
          ChannelPollEvent.tryParse('channel.poll.end', {
            ..._event(kEventSubPollEndExample),
            'status': status,
          })!.poll.status.name,
          status,
        );
      }
    });

    test('malformed: no id / broadcaster, unknown end status, another '
        'type - dropped', () {
      final end = _event(kEventSubPollEndExample);
      expect(
        ChannelPollEvent.tryParse('channel.poll.end', {...end, 'id': null}),
        isNull,
      );
      expect(
        ChannelPollEvent.tryParse('channel.poll.end', {
          ...end,
          'broadcaster_user_id': '',
        }),
        isNull,
      );
      expect(
        ChannelPollEvent.tryParse('channel.poll.end', {
          ...end,
          'status': 'weird',
        }),
        isNull,
      );
      expect(
        ChannelPollEvent.tryParse('channel.poll.end', {
          ...end,
          'status': 'active',
        }),
        isNull,
      );
      expect(ChannelPollEvent.tryParse('channel.raid', end), isNull);
      expect(ChannelPollEvent.tryParse('channel.poll.begin', 'x'), isNull);
    });
  });

  group('TwitchPoll.merge (snapshots in any order)', () {
    test('a begin after a progress keeps the counts', () {
      final progress = pollFromEventSubExample(
        kEventSubPollProgressExample,
        'channel.poll.progress',
      );
      final begin = pollFromEventSubExample(
        kEventSubPollBeginExample,
        'channel.poll.begin',
      );
      expect(progress.merge(begin).choices.map((c) => c.votes), [12, 14, 9]);
    });

    test('a zero-vote create answer after a progress keeps the counts', () {
      final progress = fakePoll(votes: const [5, 3]);
      final answer = fakePoll(votes: const [0, 0]);
      expect(progress.merge(answer).totalVotes, 8);
      expect(answer.merge(progress).totalVotes, 8);
    });

    test('never back from ended; archived after completed keeps why it '
        'ended', () {
      final ended = fakePoll(
        status: TwitchPollStatus.completed,
        votes: const [2, 1],
      );
      expect(ended.merge(fakePoll(votes: const [9, 9])).isOver, isTrue);
      final archived = ended.merge(
        fakePoll(status: TwitchPollStatus.archived, votes: const [2, 1]),
      );
      expect(archived.status, TwitchPollStatus.completed);
    });
  });

  group('TwitchEventSubService polls', () {
    late List<_Channel> channels;
    late List<Map<String, dynamic>> posts;
    late List<String> deletes;
    late List<ChannelPollEvent> polls;

    TwitchEventSubService build({bool pollsOn = true}) {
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
      )..onPollEvent = pollsOn ? polls.add : null;
    }

    setUp(() {
      channels = [];
      posts = [];
      deletes = [];
      polls = [];
    });

    List<Map<String, dynamic>> pollPosts() => posts
        .where((post) => (post['type'] as String).startsWith('channel.poll.'))
        .toList();

    test('subscribes begin / progress / end v1 on the own broadcaster '
        'id', () async {
      final service = build();
      await service.connect(
        accessToken: 't',
        userId: 'me',
        broadcasterId: 'me',
      );
      channels.single.incoming.add(_welcome());
      await pumpEventQueue();

      expect(pollPosts().map((p) => p['type']), [
        'channel.poll.begin',
        'channel.poll.progress',
        'channel.poll.end',
      ]);
      for (final post in pollPosts()) {
        expect(post['version'], '1');
        expect(post['condition'], {'broadcaster_user_id': 'me'});
      }
      await service.dispose();
    });

    test('no callback, no subscriptions', () async {
      final service = build(pollsOn: false);
      await service.connect(
        accessToken: 't',
        userId: 'me',
        broadcasterId: 'me',
      );
      channels.single.incoming.add(_welcome());
      await pumpEventQueue();
      expect(pollPosts(), isEmpty);
      await service.dispose();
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
        ..add(_notification('channel.poll.begin', kEventSubPollBeginExample))
        ..add(
          _notification(
            'channel.poll.progress',
            kEventSubPollProgressExample,
            broadcaster: 'someone-else',
          ),
        )
        ..add(
          _notification('channel.poll.progress', kEventSubPollProgressExample),
        )
        ..add(_notification('channel.poll.end', kEventSubPollEndExample));
      await pumpEventQueue();

      expect(polls.map((p) => p.kind), [
        ChannelPollEventKind.begin,
        ChannelPollEventKind.progress,
        ChannelPollEventKind.end,
      ]);
      expect(polls[1].poll.totalVotes, 35);
      expect(polls.last.poll.status, TwitchPollStatus.completed);
      await service.dispose();
    });

    test('a channel switch leaves the poll subs alone; dispose deletes '
        'them', () async {
      final service = build();
      await service.connect(
        accessToken: 't',
        userId: 'me',
        broadcasterId: 'me',
      );
      channels.single.incoming.add(_welcome());
      await pumpEventQueue();
      final ids = [
        for (final post in pollPosts()) 'sub-${posts.indexOf(post) + 1}',
      ];
      posts.clear();

      await service.switchChannel('friend');
      expect(deletes.where(ids.contains), isEmpty);
      expect(pollPosts(), isEmpty);

      /// Still delivered while another channel is viewed
      channels.single.incoming.add(
        _notification('channel.poll.begin', kEventSubPollBeginExample),
      );
      await pumpEventQueue();
      expect(polls, hasLength(1));

      await service.dispose();
      expect(deletes, containsAll(ids));
    });
  });
}
