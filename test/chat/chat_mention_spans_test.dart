import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:obs_blade/models/enums/chat_type.dart';
import 'package:obs_blade/types/classes/kick/kick_chat_message.dart';
import 'package:obs_blade/types/classes/youtube/youtube_chat_message.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/chat_mention_spans.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/chat_row_context.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/kick_chat_message_row.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/youtube_chat_message_row.dart';

import '../persistence/support/hive_test_harness.dart';

KickChatMessage _kick(String content) => KickChatMessage(
  id: 'k1',
  content: content,
  sender: const KickChatSender(
    id: 1,
    username: 'Writer',
    identity: KickChatIdentity(),
  ),
);

YouTubeChatMessage _youTube(String text) => YouTubeChatMessage(
  id: 'y1',
  snippet: YouTubeChatMessageSnippet(
    type: YouTubeChatMessageType.textMessage,
    publishedAt: DateTime.utc(2026, 12, 1),
    authorChannelId: 'UCwriter',
    displayMessage: text,
    textMessageDetails: YouTubeTextMessageDetails(messageText: text),
  ),
  authorDetails: const YouTubeChatAuthorDetails(
    channelId: 'UCwriter',
    displayName: '@writer',
  ),
);

void main() {
  group('splitChatMentions', () {
    List<String> kick(String text) => [
      for (final run in splitChatMentions(text, kKickMentionPattern))
        run.isMention ? 'M(${run.name})' : 'T(${run.text})',
    ];
    List<String> youTube(String text) => [
      for (final run in splitChatMentions(text, kYouTubeMentionPattern))
        run.isMention ? 'M(${run.name})' : 'T(${run.text})',
    ];

    test('Kick: @username at the start or after a space; punctuation after '
        'it stays text', () {
      expect(kick('@Bob_Ross hi'), ['M(Bob_Ross)', 'T( hi)']);
      expect(kick('thanks @bob, see you'), [
        'T(thanks )',
        'M(bob)',
        'T(, see you)',
      ]);
      expect(kick('@a @b'), ['M(a)', 'T( )', 'M(b)']);
    });

    test('a link with /@name and an e-mail address stay plain text', () {
      expect(kick('see kick.com/@bob now'), ['T(see kick.com/@bob now)']);
      expect(kick('mail me@example.com'), ['T(mail me@example.com)']);
      expect(youTube('watch youtube.com/@some.channel please'), [
        'T(watch youtube.com/@some.channel please)',
      ]);
      expect(kick('just @ alone'), ['T(just @ alone)']);
    });

    test('YouTube: dotted, hyphenated and non-Latin handles stay whole; a '
        'sentence dot is not part of it', () {
      expect(youTube('hi @john.smith-9 ok'), [
        'T(hi )',
        'M(john.smith-9)',
        'T( ok)',
      ]);
      expect(youTube('danke @müller.'), ['T(danke )', 'M(müller)', 'T(.)']);
      expect(youTube('@名前です hi'), ['M(名前です)', 'T( hi)']);
      expect(youTube('so @x!'), ['T(so )', 'M(x)', 'T(!)']);
    });
  });

  group('rows', () {
    late Directory tempDir;
    late HiveTestHarness harness;
    Box settingsBox() => Hive.box(HiveKeys.Settings.name);

    Widget wrap(Widget child) => MaterialApp(
      home: Scaffold(body: Column(children: [child])),
    );

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('mention_rows_test');
      harness = HiveTestHarness(tempDir);
      await harness.init();
      await Hive.openBox(HiveKeys.Settings.name);
    });

    tearDown(() async {
      await harness.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    testWidgets('Kick: a mention of someone in the chat opens their card', (
      tester,
    ) async {
      String? opened;
      await tester.pumpWidget(
        wrap(
          KickChatMessageRow(
            message: _kick('nice one @Bob_Ross!'),
            settingsBox: settingsBox(),
            room: ChatRowContext(
              platform: ChatType.Kick,
              mentionUserIdFor: (name) => name == 'Bob_Ross' ? '77' : null,
              resolveMentionUserId: (_) async => null,
            ),
            onMentionTap: (id) => opened = id,
          ),
        ),
      );

      await tester.tap(find.text('@Bob_Ross'));
      await tester.pump();
      expect(opened, '77');
    });

    testWidgets('Kick: someone not in the chat is looked up on tap, then '
        'their card opens', (tester) async {
      String? opened;
      final lookup = Completer<String?>();
      await tester.pumpWidget(
        wrap(
          KickChatMessageRow(
            message: _kick('@carol hey'),
            settingsBox: settingsBox(),
            room: ChatRowContext(
              platform: ChatType.Kick,
              mentionUserIdFor: (_) => null,
              resolveMentionUserId: (name) {
                expect(name, 'carol');
                return lookup.future;
              },
            ),
            onMentionTap: (id) => opened = id,
          ),
        ),
      );

      await tester.tap(find.text('@carol'));
      await tester.pump();
      expect(opened, isNull);
      lookup.complete('88');
      await tester.pump();
      expect(opened, '88');
    });

    testWidgets('YouTube: an @handle opens that channel\'s card', (
      tester,
    ) async {
      String? opened;
      await tester.pumpWidget(
        wrap(
          YouTubeChatMessageRow(
            message: _youTube('gg @john.smith'),
            settingsBox: settingsBox(),
            room: ChatRowContext(
              platform: ChatType.YouTube,
              mentionUserIdFor: (handle) =>
                  handle == 'john.smith' ? 'UCjohn' : null,
              resolveMentionUserId: (_) async => null,
            ),
            onMentionTap: (id) => opened = id,
          ),
        ),
      );

      await tester.tap(find.text('@john.smith'));
      await tester.pump();
      expect(opened, 'UCjohn');
    });

    testWidgets('nobody found: says so instead of doing nothing; a second '
        'tap while looking up does not stack a card', (tester) async {
      var opened = 0;
      var lookups = 0;
      final lookup = Completer<String?>();
      await tester.pumpWidget(
        wrap(
          KickChatMessageRow(
            message: _kick('@ghost boo'),
            settingsBox: settingsBox(),
            room: ChatRowContext(
              platform: ChatType.Kick,
              mentionUserIdFor: (_) => null,
              resolveMentionUserId: (_) {
                lookups++;
                return lookup.future;
              },
            ),
            onMentionTap: (_) => opened++,
          ),
        ),
      );

      await tester.tap(find.text('@ghost'));
      await tester.pump();
      await tester.tap(find.text('@ghost'));
      await tester.pump();
      expect(lookups, 1);
      lookup.complete(null);
      await tester.pump();
      await tester.pump();
      expect(opened, 0);
      expect(find.text('Couldn\'t find @ghost'), findsOneWidget);
    });

    testWidgets('a /@ link in a Kick message stays one link', (tester) async {
      await tester.pumpWidget(
        wrap(
          KickChatMessageRow(
            message: _kick('clip at kick.com/@bob here'),
            settingsBox: settingsBox(),
            room: ChatRowContext(
              platform: ChatType.Kick,
              mentionUserIdFor: (_) => '1',
              resolveMentionUserId: (_) async => '1',
            ),
            onMentionTap: (_) {},
          ),
        ),
      );
      expect(find.text('@bob'), findsNothing);
      expect(find.byType(ChatMentionLink), findsNothing);
    });
  });
}
