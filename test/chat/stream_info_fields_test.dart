import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obs_blade/types/classes/chat/stream_info.dart';
import 'package:obs_blade/utils/kick/kick_channel_service.dart'
    show KickApiException;
import 'package:obs_blade/utils/kick/kick_stream_info_service.dart';
import 'package:obs_blade/utils/twitch/twitch_auth_service.dart';
import 'package:obs_blade/utils/twitch/twitch_stream_info_service.dart';

/// A Helix error body as Twitch sends it.
http.Response helixError(int status, String message) => http.Response(
  json.encode({'error': 'x', 'status': status, 'message': message}),
  status,
);

/// F2 extra fields at the service level: tags, content labels and the
/// branded-content flag (Twitch), custom tags (Kick), and the tag rules.
void main() {
  group('Twitch GET /channels extra fields', () {
    Future<StreamInfoSnapshot> read(Map<String, Object?> row) =>
        TwitchStreamInfoService(
          client: MockClient(
            (_) async => http.Response(
              json.encode({
                'data': [row],
              }),
              200,
            ),
          ),
        ).getChannelInfo(accessToken: 't', broadcasterId: 'b1');

    test('the reference example: tags, labels incl. MatureGame, '
        'branded false', () async {
      final info = await read({
        'broadcaster_id': '141981764',
        'title': 'TwitchDev Monthly Update // May 6, 2021',
        'game_id': '509670',
        'game_name': 'Science & Technology',
        'delay': 0,
        'tags': ['DevsInTheKnow'],
        'content_classification_labels': [
          'Gambling',
          'DrugsIntoxication',
          'MatureGame',
        ],
        'is_branded_content': false,
      });
      expect(info.tags, ['DevsInTheKnow']);
      expect(info.contentLabels, {
        'Gambling',
        'DrugsIntoxication',
        'MatureGame',
      });
      expect(info.brandedContent, isFalse);
    });

    test(
      'empty lists are "none"; missing / null keys are "didn\'t say"',
      () async {
        final empty = await read({
          'title': 'T',
          'game_id': '',
          'tags': <String>[],
          'content_classification_labels': <String>[],
          'is_branded_content': true,
        });
        expect(empty.tags, isEmpty);
        expect(empty.contentLabels, isEmpty);
        expect(empty.brandedContent, isTrue);

        final missing = await read({'title': 'T', 'tags': null});
        expect(missing.tags, isNull);
        expect(missing.contentLabels, isNull);
        expect(missing.brandedContent, isNull);
      },
    );
  });

  group('Twitch PATCH /channels extra fields', () {
    Future<Map<String, Object?>> body(
      Future<void> Function(TwitchStreamInfoService service) call,
    ) async {
      late Map<String, Object?> sent;
      await call(
        TwitchStreamInfoService(
          client: MockClient((request) async {
            sent = (json.decode(request.body) as Map).cast<String, Object?>();
            return http.Response('', 204);
          }),
        ),
      );
      return sent;
    }

    test('tags, labels as {id, is_enabled}, branded - only what\'s '
        'given', () async {
      final sent = await body(
        (s) => s.modifyChannelInfo(
          accessToken: 't',
          broadcasterId: 'b1',
          tags: ['English', 'Speedrun'],
          contentLabels: {'Gambling': true, 'SexualThemes': false},
          isBrandedContent: true,
        ),
      );
      expect(sent, {
        'tags': ['English', 'Speedrun'],
        'content_classification_labels': [
          {'id': 'Gambling', 'is_enabled': true},
          {'id': 'SexualThemes', 'is_enabled': false},
        ],
        'is_branded_content': true,
      });
    });

    test('removing every tag sends an empty list (the reference\'s way '
        'to clear them)', () async {
      final sent = await body(
        (s) => s.modifyChannelInfo(
          accessToken: 't',
          broadcasterId: 'b1',
          tags: const [],
        ),
      );
      expect(sent, {'tags': <String>[]});
    });
  });

  group('classifyTwitchStreamToolError (extra fields)', () {
    StreamToolException classify(int status, String message) =>
        classifyTwitchStreamToolError(
          TwitchAuthException(
            'x',
            cause: helixError(status, message).body,
            statusCode: status,
          ),
        );

    test('tag / label 400s keep Twitch\'s message', () {
      for (final message in [
        'A tag in the tags field contains special characters or spaces.',
        'One or more tags in the tags field failed AutoMod review.',
        'The content_classification_labels field includes MatureGame, which '
            'you can\'t set.',
      ]) {
        final error = classify(400, message);
        expect(error.kind, StreamToolFailure.invalid);
        expect(error.detail, message);
      }
    });

    test('branded content: 409 "can\'t be changed at this time" is '
        'Twitch\'s refusal (not a connection problem); 429 slow down', () {
      final conflict = classify(
        409,
        'The is_branded_content field can\'t be changed at this time.',
      );
      expect(conflict.kind, StreamToolFailure.invalid);
      expect(conflict.detail, contains('is_branded_content'));
      expect(
        classify(429, 'is_branded_content was changed too frequently').kind,
        StreamToolFailure.rateLimited,
      );
    });
  });

  group('Kick custom tags', () {
    KickStreamInfoService service(MockClient client) => KickStreamInfoService(
      client: client,
      tokenProvider: ({required forceRefresh}) async => 't',
    );

    Future<StreamInfoSnapshot> read(Map<String, Object?> row) => service(
      MockClient(
        (_) async => http.Response(
          json.encode({
            'data': [row],
            'message': 'OK',
          }),
          200,
        ),
      ),
    ).getOwnChannel();

    test('live: stream.custom_tags', () async {
      final info = await read({
        'stream_title': 'Chill',
        'stream': {
          'is_live': true,
          'custom_tags': ['english', 'chill'],
        },
      });
      expect(info.tags, ['english', 'chill']);
    });

    test('offline with a stream object: its tags still count; an empty '
        'list offline is unknown (a zero-valued stream can\'t say), live '
        'it is none', () async {
      final kept = await read({
        'stream_title': 'Chill',
        'stream': {
          'is_live': false,
          'custom_tags': ['english'],
        },
      });
      expect(kept.isLive, isFalse);
      expect(kept.tags, ['english']);
      final offlineEmpty = await read({
        'stream_title': 'Chill',
        'stream': {
          'is_live': false,
          'start_time': '0001-01-01T00:00:00Z',
          'custom_tags': <String>[],
        },
      });
      expect(offlineEmpty.tags, isNull);
      final liveEmpty = await read({
        'stream_title': 'Chill',
        'stream': {'is_live': true, 'custom_tags': <String>[]},
      });
      expect(liveEmpty.tags, isEmpty);
    });

    test('no stream, stream null, stream without custom_tags, custom_tags '
        'null: unknown (not "no tags")', () async {
      for (final row in <Map<String, Object?>>[
        {'stream_title': 'x'},
        {'stream_title': 'x', 'stream': null},
        {
          'stream_title': 'x',
          'stream': {'is_live': false},
        },
        {
          'stream_title': 'x',
          'stream': {'is_live': false, 'custom_tags': null},
        },
      ]) {
        expect((await read(row)).tags, isNull, reason: '$row');
      }
    });

    test('PATCH sends custom_tags (an empty list to clear) next to '
        'nothing else; Kick\'s 400 keeps its message', () async {
      final bodies = <Map<String, Object?>>[];
      final client = MockClient((request) async {
        bodies.add((json.decode(request.body) as Map).cast<String, Object?>());
        return bodies.length == 1
            ? http.Response('', 204)
            : http.Response(
                json.encode({
                  'data': null,
                  'message': 'at least one field must be set',
                }),
                400,
              );
      });
      await service(client).updateChannel(customTags: ['english', 'chill']);
      final error = await service(client)
          .updateChannel(customTags: const [])
          .then<Object?>((_) => null, onError: (Object e) => e);
      expect(bodies, [
        {
          'custom_tags': ['english', 'chill'],
        },
        {'custom_tags': <String>[]},
      ]);
      expect(error, isA<KickApiException>());
      final classified = classifyKickStreamToolError(error!);
      expect(classified.kind, StreamToolFailure.invalid);
      expect(classified.detail, 'at least one field must be set');
    });
  });

  group('StreamTagRules', () {
    test('Twitch: 10 tags, 25 characters, letters and numbers of any '
        'script, no spaces or symbols, no duplicates (any case)', () {
      const rules = kTwitchTagRules;
      expect(rules.problemAdding('Speedrun', const []), isNull);
      expect(rules.problemAdding('  English  ', const []), isNull);
      expect(rules.problemAdding('日本語', const []), isNull);
      expect(rules.problemAdding('Español', const []), isNull);
      expect(rules.problemAdding('Pokemon2', const []), isNull);
      expect(rules.problemAdding('x' * 25, const []), isNull);
      expect(
        rules.problemAdding('x' * 26, const []),
        'Twitch tags are up to 25 characters',
      );
      expect(
        rules.problemAdding('any percent', const []),
        'Twitch tags are letters and numbers only - no spaces or symbols',
      );
      expect(rules.problemAdding('any%', const []), isNotNull);
      expect(rules.problemAdding('LGBTQIA+', const []), isNotNull);
      expect(rules.problemAdding('   ', const []), 'Type a tag first');
      expect(
        rules.problemAdding('speedrun', const ['Speedrun']),
        '"speedrun" is already a tag',
      );
      expect(
        rules.problemAdding('Eleventh', [for (var i = 0; i < 10; i++) 't$i']),
        'Twitch takes up to 10 tags - remove one first',
      );
      expect(rules.listProblem([for (var i = 0; i < 10; i++) 't$i']), isNull);
      expect(
        rules.listProblem([for (var i = 0; i < 11; i++) 't$i']),
        isNotNull,
      );
    });

    test('Kick: 10 tags, no documented length or characters', () {
      const rules = kKickTagRules;
      expect(rules.problemAdding('just chatting', const []), isNull);
      expect(rules.problemAdding('x' * 60, const []), isNull);
      expect(
        rules.problemAdding('more', [for (var i = 0; i < 10; i++) 't$i']),
        'Kick takes up to 10 tags - remove one first',
      );
    });

    test('a list rule (YouTube\'s total length, F3) runs on the list with '
        'the new tag', () {
      final rules = StreamTagRules(
        platform: 'Test',
        listRule: (tags) =>
            tags.join(',').length > 10 ? 'Too long together' : null,
      );
      expect(rules.problemAdding('abcde', const ['abcd']), isNull);
      expect(
        rules.problemAdding('abcdef', const ['abcd']),
        'Too long together',
      );
    });
  });

  test('contentLabelsSummary: none, short names, "N on" when long; '
      'labels Twitch sets aren\'t counted', () {
    String summary(Set<String> on) =>
        contentLabelsSummary(kTwitchContentLabels, on);
    expect(summary(const {}), 'none');
    expect(summary(const {'MatureGame'}), 'none');
    expect(
      summary(const {'Gambling', 'ProfanityVulgarity'}),
      'Gambling, Profanity',
    );
    expect(
      summary(const {'SexualThemes', 'DebatedSocialIssuesAndPolitics'}),
      'Politics, Sexual themes',
    );
    expect(
      summary(const {'Gambling', 'ViolentGraphic', 'DrugsIntoxication'}),
      '3 on',
    );
  });

  group('StreamInfoSnapshot.applying', () {
    const before = StreamInfoSnapshot(
      title: 'T',
      category: StreamCategory(id: '1', name: 'Celeste'),
      isLive: true,
      tags: ['a'],
      contentLabels: {'Gambling', 'MatureGame'},
      brandedContent: false,
    );

    test('sent fields replace, others stay; labels the user can\'t set '
        '(MatureGame) stay on', () {
      final after = before.applying(
        const StreamInfoEdit(
          tags: [],
          contentLabels: {'SexualThemes'},
          brandedContent: true,
        ),
        settableLabels: {
          for (final label in kTwitchContentLabels)
            if (label.settable) label.id,
        },
      );
      expect(after.title, 'T');
      expect(after.category?.name, 'Celeste');
      expect(after.isLive, isTrue);
      expect(after.tags, isEmpty);
      expect(after.contentLabels, {'MatureGame', 'SexualThemes'});
      expect(after.brandedContent, isTrue);
    });

    test('withLive keeps every other field', () {
      final after = before.withLive(false);
      expect(after.isLive, isFalse);
      expect(after.tags, ['a']);
      expect(after.contentLabels, {'Gambling', 'MatureGame'});
      expect(after.brandedContent, isFalse);
    });
  });
}
