import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';
import 'package:mobx/mobx.dart' show runInAction;
import 'package:obs_blade/models/enums/chat_type.dart';
import 'package:obs_blade/models/youtube_auth.dart';
import 'package:obs_blade/stores/views/chat_mentions.dart';
import 'package:obs_blade/stores/views/youtube_chat.dart';
import 'package:obs_blade/types/classes/youtube/youtube_chat_message.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/native_chat_chrome.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/native_youtube_chat_view.dart';

import '../persistence/support/hive_test_harness.dart';
import 'support/fake_youtube_services.dart';

YouTubeChatMessage message(String id) => YouTubeChatMessage(
  id: id,
  snippet: YouTubeChatMessageSnippet(
    type: YouTubeChatMessageType.textMessage,
    publishedAt: DateTime.utc(2026, 11, 30),
    authorChannelId: 'chan-1',
    displayMessage: 'text $id',
    textMessageDetails: YouTubeTextMessageDetails(messageText: 'text $id'),
  ),
  authorDetails: const YouTubeChatAuthorDetails(
    channelId: 'chan-1',
    displayName: 'Viewer',
  ),
);

ChatMention mentionOf(String room, String id) => ChatMention(
  platform: ChatType.YouTube,
  room: room,
  messageId: id,
  message: message(id),
  at: null,
  mention: true,
  highlight: false,
  seq: 1,
);

/// The mentions sheet's "scroll to this message" in a timeline
/// ([ChatMessageJump]): the view consumes the request once the row shows,
/// scrolls a row far up the lazy list into view, leaves the bottom and
/// ignores requests for another room.
void main() {
  late Directory tempDir;
  late HiveTestHarness harness;
  late YouTubeChatStore store;
  late ChatMentionsStore mentions;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('chat_jump_test');
    harness = HiveTestHarness(tempDir);
    await harness.init();
    await Hive.openBox(HiveKeys.Settings.name);
    await Hive.openBox<YouTubeAuth>(HiveKeys.YouTubeAuth.name);
    store = YouTubeChatStore(
      authService: FakeYouTubeAuthService(),
      chatService: FakeYouTubeLiveChatService(),
      sleep: (duration) async {},
      isProResolver: () => false,
    );
    mentions = ChatMentionsStore(
      settingsBox: () => Hive.box(HiveKeys.Settings.name),
      chatHistory: () => null,
    );
    GetIt.instance
      ..registerSingleton<YouTubeChatStore>(store)
      ..registerSingleton<ChatMentionsStore>(mentions);
  });

  tearDown(() async {
    await GetIt.instance.reset();
    mentions.dispose();
    await store.dispose();
    await harness.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  Future<void> pumpChat(WidgetTester tester) async {
    await tester.runAsync(() => store.selectChannel('Friend'));
    runInAction(() {
      store.chatConnection = YouTubeChatConnectionState.connected;
      store.messages.addAll([for (var i = 0; i < 200; i++) message('y$i')]);
    });
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: NativeYouTubeChatView())),
    );
    await tester.pump();
    await tester.pump();
  }

  bool onScreen(WidgetTester tester, String id) {
    final finder = find.byKey(ValueKey(id));
    if (finder.evaluate().isEmpty) return false;
    final rect = tester.getRect(finder);
    final screen = tester.getRect(find.byType(NativeYouTubeChatView));
    return rect.bottom > screen.top && rect.top < screen.bottom;
  }

  testWidgets('a row far up the list scrolls into view and the request is '
      'consumed; the chat leaves the bottom', (tester) async {
    await pumpChat(tester);
    expect(onScreen(tester, 'y199'), isTrue);
    expect(onScreen(tester, 'y5'), isFalse);

    mentions.requestJump(mentionOf('Friend', 'y5'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(mentions.jumpRequest, isNull);
    expect(onScreen(tester, 'y5'), isTrue);
    expect(onScreen(tester, 'y199'), isFalse);
    expect(find.byType(NativeChatScrollPill), findsOneWidget);

    /// The next arrival doesn't pull the reader back down
    runInAction(() => store.messages.add(message('y200')));
    await tester.pump();
    await tester.pump();
    expect(onScreen(tester, 'y5'), isTrue);

    await tester.pumpAndSettle();
  });

  testWidgets('a request made before the view mounts (a tap that '
      'switched the platform) is picked up by the new view', (tester) async {
    await tester.runAsync(() => store.selectChannel('Friend'));
    runInAction(() {
      store.chatConnection = YouTubeChatConnectionState.connected;
      store.messages.addAll([for (var i = 0; i < 200; i++) message('y$i')]);
    });
    mentions.requestJump(mentionOf('Friend', 'y7'));

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: NativeYouTubeChatView())),
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(mentions.jumpRequest, isNull);
    expect(onScreen(tester, 'y7'), isTrue);
    await tester.pumpAndSettle();
  });

  testWidgets('a request for another room waits (not consumed, no '
      'scroll)', (tester) async {
    await pumpChat(tester);

    final request = mentions.requestJump(mentionOf('Other', 'y5'));
    await tester.pump();
    await tester.pump();

    expect(mentions.jumpRequest, same(request));
    expect(onScreen(tester, 'y199'), isTrue);
  });

  testWidgets('an expired request is let go without a jump', (tester) async {
    await pumpChat(tester);

    mentions.requestJump(
      mentionOf('Friend', 'y5'),
      now: DateTime.now().subtract(kChatJumpRequestTtl * 2),
    );
    await tester.pump();
    await tester.pump();

    expect(mentions.jumpRequest, isNull);
    expect(onScreen(tester, 'y199'), isTrue);
  });
}
