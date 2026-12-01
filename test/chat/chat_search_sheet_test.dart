import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';
import 'package:obs_blade/models/enums/chat_engine.dart';
import 'package:obs_blade/models/enums/chat_type.dart';
import 'package:obs_blade/models/kick_auth.dart';
import 'package:obs_blade/models/twitch_auth.dart';
import 'package:obs_blade/models/youtube_auth.dart';
import 'package:obs_blade/stores/views/chat_history.dart';
import 'package:obs_blade/stores/views/chat_mentions.dart';
import 'package:mobx/mobx.dart' show runInAction;
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/kick_user_card_sheet.dart';
import 'package:obs_blade/shared/design/design.dart';
import 'package:obs_blade/stores/views/kick_chat.dart';
import 'package:obs_blade/stores/views/third_party_emotes.dart';
import 'package:obs_blade/stores/views/twitch_chat.dart';
import 'package:obs_blade/stores/views/youtube_chat.dart';
import 'package:obs_blade/types/classes/kick/kick_channel.dart';
import 'package:obs_blade/types/classes/kick/kick_chat_message.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_chat_message.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/chat_lifecycle_events.dart';
import 'package:obs_blade/types/classes/twitch/third_party_emote.dart';
import 'package:obs_blade/types/classes/youtube/youtube_chat_message.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/utils/kick/kick_auth_service.dart';
import 'package:obs_blade/utils/youtube/youtube_auth_service.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/chat_search_sheet.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/kick_chat_message_row.dart';

import '../persistence/support/hive_test_harness.dart';
import 'support/fake_twitch_services.dart';

ChatMessageEvent twitchMessage(String id, String author, String text) =>
    ChatMessageEvent(
      broadcasterUserId: 'b1',
      chatterUserId: id,
      chatterUserLogin: author.toLowerCase(),
      chatterUserName: author,
      messageId: id,
      message: ChatMessageText(
        text: text,
        fragments: [ChatMessageFragment(type: 'text', text: text)],
      ),
    );

KickChatMessage kickMessage(
  String id, {
  String author = 'Chatter',
  String? content,
  KickChatMessageType type = KickChatMessageType.message,
}) => KickChatMessage(
  id: id,
  content: content ?? 'text $id',
  type: type,
  sender: KickChatSender(id: 1, username: author),
);

YouTubeChatMessage ytMessage(String id, String author, String text) =>
    YouTubeChatMessage(
      id: id,
      snippet: YouTubeChatMessageSnippet(
        type: YouTubeChatMessageType.textMessage,
        publishedAt: DateTime.utc(2026, 9, 3),
        authorChannelId: 'chan-$id',
        displayMessage: text,
        textMessageDetails: YouTubeTextMessageDetails(messageText: text),
      ),
      authorDetails: YouTubeChatAuthorDetails(
        channelId: 'chan-$id',
        displayName: author,
      ),
    );

Widget wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

/// Plain-text of every rendered RichText — the rows build their content
/// as Text.rich, which `find.text` doesn't see for the plain-TextSpan
/// author name (same idiom as the row test files' `renderedRichText`).
String renderedRichText(WidgetTester tester) => tester
    .widgetList<RichText>(find.byType(RichText))
    .map((rich) => rich.text.toPlainText())
    .join('\n');

/// The self-mention wash a row paints (no theme extension in [wrap], so
/// the fallback constant - same as the row test files).
final Color selfMentionWash = AppStatusColors.standard.warning.withValues(
  alpha: 0.12,
);

Finder washedRows() => find.byWidgetPredicate(
  (w) => w is ColoredBox && w.color == selfMentionWash,
);

/// The style of the rendered span whose text is exactly [text].
TextStyle? spanStyle(WidgetTester tester, String text) {
  TextStyle? found;
  for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
    rich.text.visitChildren((span) {
      if (span is TextSpan && span.text == text) {
        found = span.style;
        return false;
      }
      return true;
    });
  }
  return found;
}

void main() {
  late Directory tempDir;
  late HiveTestHarness harness;
  late FakeThirdPartyEmoteService emoteService;
  late ThirdPartyEmoteStore emoteStore;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('chat_search_sheet_test');
    harness = HiveTestHarness(tempDir);
    await harness.init();
    await Hive.openBox(HiveKeys.Settings.name);

    /// The stores read their sign-in from these (open in the app)
    await Hive.openBox<TwitchAuth>(HiveKeys.TwitchAuth.name);
    await Hive.openBox<KickAuth>(HiveKeys.KickAuth.name);
    await Hive.openBox<YouTubeAuth>(HiveKeys.YouTubeAuth.name);
    emoteService = FakeThirdPartyEmoteService();
    emoteStore = ThirdPartyEmoteStore(service: emoteService);
    GetIt.instance.registerSingleton<ThirdPartyEmoteStore>(emoteStore);
  });

  tearDown(() async {
    await GetIt.instance.reset();
    await harness.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  testWidgets('typing nothing shows the empty prompt, not results', (
    tester,
  ) async {
    final store = TwitchChatStore(
      ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
    );
    store.messages.add(twitchMessage('1', 'Viewer', 'hello world'));
    GetIt.instance.registerSingleton<TwitchChatStore>(store);

    await tester.pumpWidget(
      wrap(const ChatSearchSheet(chatType: ChatType.Twitch)),
    );
    await tester.pump();

    expect(find.byKey(const Key('chat-search-prompt')), findsOneWidget);
    expect(find.byKey(const Key('chat-search-hints')), findsOneWidget);
    expect(renderedRichText(tester), isNot(contains('Viewer')));
  });

  testWidgets('Twitch: matches content and author, case-insensitively', (
    tester,
  ) async {
    final store = TwitchChatStore(
      ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
    );
    store.messages.addAll([
      twitchMessage('1', 'Viewer', 'check out my GIVEAWAY'),
      twitchMessage('2', 'Other', 'just saying hi'),
    ]);
    GetIt.instance.registerSingleton<TwitchChatStore>(store);

    await tester.pumpWidget(
      wrap(const ChatSearchSheet(chatType: ChatType.Twitch)),
    );
    await tester.enterText(
      find.byKey(const Key('chat-search-field')),
      'giveaway',
    );
    await tester.pump();

    final rendered = renderedRichText(tester);
    expect(rendered, contains('Viewer'));
    expect(rendered, isNot(contains('Other')));
  });

  testWidgets('the field types straight quotes (iOS Smart Punctuation '
      'off for search only)', (tester) async {
    GetIt.instance.registerSingleton<TwitchChatStore>(
      TwitchChatStore(ircSidecarFactory: (_) => FakeSilentIrcSidecar()),
    );
    await tester.pumpWidget(
      wrap(const ChatSearchSheet(chatType: ChatType.Twitch)),
    );
    final field = tester.widget<TextField>(
      find.descendant(
        of: find.byKey(const Key('chat-search-field')),
        matching: find.byType(TextField),
      ),
    );
    expect(field.smartQuotesType, SmartQuotesType.disabled);
  });

  testWidgets('no matches shows the empty state', (tester) async {
    final store = TwitchChatStore(
      ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
    );
    store.messages.add(twitchMessage('1', 'Viewer', 'hello world'));
    GetIt.instance.registerSingleton<TwitchChatStore>(store);

    await tester.pumpWidget(
      wrap(const ChatSearchSheet(chatType: ChatType.Twitch)),
    );
    await tester.enterText(
      find.byKey(const Key('chat-search-field')),
      'nonexistent',
    );
    await tester.pump();

    expect(find.text('No matches'), findsOneWidget);
  });

  testWidgets('Kick: matches content, excludes system rows', (tester) async {
    final store = KickChatStore();
    store.messages.addAll([
      kickMessage('1', author: 'Viewer', content: 'my giveaway is live'),
      KickChatMessage(
        id: 'system-1',
        type: KickChatMessageType.system,
        content: 'giveaway notice',
      ),
    ]);
    GetIt.instance.registerSingleton<KickChatStore>(store);

    await tester.pumpWidget(
      wrap(const ChatSearchSheet(chatType: ChatType.Kick)),
    );
    await tester.enterText(
      find.byKey(const Key('chat-search-field')),
      'giveaway',
    );
    await tester.pump();

    final rendered = renderedRichText(tester);
    expect(rendered, contains('Viewer'));
    expect(rendered, isNot(contains('notice')));
  });

  testWidgets('YouTube: matches content and author', (tester) async {
    final store = YouTubeChatStore();
    store.messages.addAll([
      ytMessage('1', 'Spammer', 'check my giveaway'),
      ytMessage('2', 'Regular', 'hello there'),
    ]);
    GetIt.instance.registerSingleton<YouTubeChatStore>(store);

    await tester.pumpWidget(
      wrap(const ChatSearchSheet(chatType: ChatType.YouTube)),
    );
    await tester.enterText(
      find.byKey(const Key('chat-search-field')),
      'giveaway',
    );
    await tester.pump();

    final rendered = renderedRichText(tester);
    expect(rendered, contains('Spammer'));
    expect(rendered, isNot(contains('Regular')));
  });

  /// 2026-11-30 (batch B2): search rows are drawn with the room the
  /// chat itself uses ([ChatRowContext]) - before, they missed Kick's
  /// broadcaster id, every platform's self names, Twitch's mention
  /// colors and Twitch's live deletes.
  group('rows carry their room', () {
    Future<void> search(WidgetTester tester, ChatType type, String q) async {
      await tester.pumpWidget(wrap(ChatSearchSheet(chatType: type)));
      await tester.enterText(find.byKey(const Key('chat-search-field')), q);
      await tester.pump();
    }

    testWidgets('Kick: a channel 7TV emote renders as an emote', (
      tester,
    ) async {
      emoteService.sevenTvKickChannel = {
        'Kappa': const ThirdPartyEmote(
          name: 'Kappa',
          imageUrl: 'https://cdn.7tv.app/emote/kappa/2x.webp',
        ),
      };
      await tester.runAsync(
        () => emoteStore.fetch(broadcasterId: '1101', isKick: true),
      );
      final store = KickChatStore();
      store.channelInfo = const KickChannelInfo(
        id: 5,
        userId: 1101,
        slug: 'streamer',
        chatroom: KickChatroom(id: 42),
      );
      store.messages.add(kickMessage('1', content: 'giveaway Kappa'));
      GetIt.instance.registerSingleton<KickChatStore>(store);

      await search(tester, ChatType.Kick, 'giveaway');

      /// flutter_test 400s image loads; the Image mounting is what proves
      /// the catalog lookup matched (unknown tokens stay text)
      expect(find.byType(Image), findsOneWidget);
    });

    testWidgets('Kick: a mention of the signed-in user is washed', (
      tester,
    ) async {
      await tester.runAsync(
        () => Hive.box<KickAuth>(HiveKeys.KickAuth.name).put(
          KickAuth.kBoxKey,
          KickAuth(
            accessToken: 'a',
            refreshToken: 'r',
            expiresAtMs: DateTime.now().millisecondsSinceEpoch + 3600000,
            scopes: kKickChatScopes,
            userId: 9001,
            username: 'kicker',
          ),
        ),
      );
      final store = KickChatStore();
      store.messages.add(kickMessage('1', content: 'giveaway for kicker'));
      GetIt.instance.registerSingleton<KickChatStore>(store);

      await search(tester, ChatType.Kick, 'giveaway');

      expect(washedRows(), findsOneWidget);
    });

    testWidgets('YouTube: a mention of the signed-in channel is washed', (
      tester,
    ) async {
      await tester.runAsync(
        () => Hive.box<YouTubeAuth>(HiveKeys.YouTubeAuth.name).put(
          YouTubeAuth.kBoxKey,
          YouTubeAuth(
            accessToken: 'a',
            refreshToken: 'r',
            expiresAtMs: DateTime.now().millisecondsSinceEpoch + 3600000,
            scopes: kYouTubeChatScopes,
            channelTitle: 'MyChannel',
            channelId: 'UCownchannel000000000000',
          ),
        ),
      );
      final store = YouTubeChatStore();
      store.messages.add(ytMessage('1', 'Viewer', 'giveaway, MyChannel?'));
      GetIt.instance.registerSingleton<YouTubeChatStore>(store);

      await search(tester, ChatType.YouTube, 'giveaway');

      expect(washedRows(), findsOneWidget);
    });

    testWidgets('Twitch: a mention of the signed-in user is washed', (
      tester,
    ) async {
      final store = TwitchChatStore(
        ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
      );
      store.user = FakeTwitchAuthService.user;
      store.messages.add(twitchMessage('1', 'Viewer', 'giveaway kounex'));
      GetIt.instance.registerSingleton<TwitchChatStore>(store);

      await search(tester, ChatType.Twitch, 'giveaway');

      expect(washedRows(), findsOneWidget);
    });

    testWidgets('Twitch: an @mention takes the chatter\'s color', (
      tester,
    ) async {
      final store = TwitchChatStore(
        ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
      );
      store.appendChatMessageForTest(
        twitchMessage('a1', 'Alice', 'hi').copyWith(color: '#00FF00'),
      );
      store.appendChatMessageForTest(
        ChatMessageEvent(
          broadcasterUserId: 'b1',
          chatterUserId: 'v1',
          chatterUserLogin: 'viewer',
          chatterUserName: 'Viewer',
          messageId: 'm1',
          message: const ChatMessageText(
            text: 'giveaway @Alice',
            fragments: [
              ChatMessageFragment(type: 'text', text: 'giveaway '),
              ChatMessageFragment(
                type: 'mention',
                text: '@Alice',
                mention: ChatFragmentMention(
                  userId: 'a1',
                  userLogin: 'alice',
                  userName: 'Alice',
                ),
              ),
            ],
          ),
        ),
      );
      GetIt.instance.registerSingleton<TwitchChatStore>(store);

      await search(tester, ChatType.Twitch, 'giveaway');

      expect(spanStyle(tester, '@Alice')?.color, const Color(0xFF00FF00));
    });

    testWidgets('an emote catalog landing while open redraws the '
        'results', (tester) async {
      final store = TwitchChatStore(
        ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
      );
      store.messages.add(twitchMessage('1', 'Viewer', 'giveaway Kappa'));
      GetIt.instance.registerSingleton<TwitchChatStore>(store);

      await search(tester, ChatType.Twitch, 'giveaway');
      expect(find.byType(Image), findsNothing);

      emoteService.sevenTvChannel = {
        'Kappa': const ThirdPartyEmote(
          name: 'Kappa',
          imageUrl: 'https://cdn.7tv.app/emote/kappa/2x.webp',
        ),
      };
      await tester.runAsync(() => emoteStore.fetch(broadcasterId: 'b1'));
      await tester.pump();

      expect(find.byType(Image), findsOneWidget);
    });

    testWidgets('Twitch: a live delete dims the open result', (tester) async {
      final store = TwitchChatStore(
        ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
      );
      store.appendChatMessageForTest(
        twitchMessage('1', 'Viewer', 'giveaway here'),
      );
      GetIt.instance.registerSingleton<TwitchChatStore>(store);

      await search(tester, ChatType.Twitch, 'giveaway');
      expect(renderedRichText(tester), isNot(contains('-Deleted')));

      /// A delete changes no list length - only [lifecycleVersion]
      store.applyMessageDelete(
        const ChatMessageDeleteEvent(messageId: '1', targetUserId: '1'),
      );
      await tester.pump();

      expect(renderedRichText(tester), contains('-Deleted'));
    });
  });

  /// E3: operators, the session history, paging and the tap.
  group('operators and history', () {
    late KickChatStore kick;
    late ChatHistoryStore history;

    void retain(String id, {String author = 'Old', String? content}) =>
        history.record(
          platform: ChatHistoryPlatform.kick,
          channelKey: 'streamer',
          authorKey: '2',
          message: KickChatMessage(
            id: id,
            content: content ?? 'giveaway $id',
            sender: KickChatSender(id: 2, username: author),
          ),
        );

    setUp(() {
      kick = KickChatStore();
      runInAction(() => kick.selectedChannelSlug = 'streamer');
      GetIt.instance.registerSingleton<KickChatStore>(kick);
      history = ChatHistoryStore(cap: 10000);
      GetIt.instance.registerSingleton<ChatHistoryStore>(history);
    });

    Future<void> open(WidgetTester tester) async {
      await tester.pumpWidget(
        wrap(
          ChatSearchSheet(
            chatType: ChatType.Kick,
            yieldSlice: () => Future<void>.value(),
          ),
        ),
      );
    }

    Future<void> type(WidgetTester tester, String text) async {
      await tester.enterText(find.byKey(const Key('chat-search-field')), text);
      await tester.pumpAndSettle();
    }

    testWidgets('a hint fills the field; its chip takes it out again', (
      tester,
    ) async {
      await open(tester);
      expect(find.byKey(const Key('chat-search-hints')), findsOneWidget);
      await tester.tap(find.byKey(const Key('chat-search-hint-is:deleted')));
      await tester.pumpAndSettle();
      expect(find.text('is:deleted '), findsOneWidget);
      expect(find.byKey(const Key('chat-search-chips')), findsOneWidget);
      expect(find.text('Deleted'), findsOneWidget);

      await tester.tap(find.text('Deleted'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('chat-search-chips')), findsNothing);
      expect(find.byKey(const Key('chat-search-hints')), findsOneWidget);
    });

    testWidgets('the from: hint waits for a name - nothing searched yet', (
      tester,
    ) async {
      retain('h0', content: 'from: the docs');
      await open(tester);
      await tester.tap(find.byKey(const Key('chat-search-hint-from:')));
      await tester.pumpAndSettle();
      expect(find.text('from:'), findsWidgets);
      expect(find.byKey(const Key('chat-search-prompt')), findsOneWidget);
      expect(find.text('No matches'), findsNothing);
    });

    testWidgets('live rows and the session history, a page at a time', (
      tester,
    ) async {
      for (var i = 0; i < 120; i++) {
        retain('h$i');
      }
      kick.messages.add(kickMessage('live', content: 'giveaway live'));
      await open(tester);
      await type(tester, 'giveaway');
      expect(find.text('100 matches so far · newest first'), findsOneWidget);
      expect(renderedRichText(tester), contains('giveaway live'));

      await tester.scrollUntilVisible(
        find.byKey(const Key('chat-search-more')),
        400,
        scrollable: find.descendant(
          of: find.byKey(const Key('chat-search-results')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(find.byKey(const Key('chat-search-more')));
      await tester.pumpAndSettle();
      expect(find.text('121 matches · newest first'), findsOneWidget);
    });

    testWidgets('from: and is:deleted read the retained rows', (tester) async {
      retain('h0', author: 'Troll', content: 'spam');
      retain('h1', author: 'Nice', content: 'hello');
      history.markDeleted(
        platform: ChatHistoryPlatform.kick,
        channelKey: 'streamer',
        authorKey: '2',
        tombstone: const ChatHistoryTombstone(isDeleted: true),
        only: (m) => (m as KickChatMessage).id == 'h0',
      );
      await open(tester);
      await type(tester, 'from:troll is:deleted');
      expect(find.text('From troll'), findsOneWidget);
      expect(find.text('1 match · newest first'), findsOneWidget);
      expect(renderedRichText(tester), contains('spam'));
      expect(renderedRichText(tester), isNot(contains('hello')));
    });

    testWidgets('is:first-msg on Kick says why nothing can match', (
      tester,
    ) async {
      await open(tester);
      await type(tester, 'is:first-msg');
      expect(
        find.byKey(const Key('chat-search-first-msg-note')),
        findsOneWidget,
      );
      expect(find.text('No matches'), findsOneWidget);
    });

    testWidgets('a Kick /clear with results open draws them deleted', (
      tester,
    ) async {
      kick.messages.add(kickMessage('live', content: 'giveaway live'));
      await open(tester);
      await type(tester, 'giveaway');
      KickChatMessage shown() => tester
          .widget<KickChatMessageRow>(
            find.descendant(
              of: find.byKey(const ValueKey('search-Kick|streamer|live')),
              matching: find.byType(KickChatMessageRow),
            ),
          )
          .message;
      expect(shown().isTombstoned, isFalse);

      runInAction(() => kick.messages.clear());
      await tester.pumpAndSettle();
      expect(shown().isTombstoned, isTrue);
    });

    testWidgets('a retained row opens the chatter\'s card', (tester) async {
      retain('h0');
      await open(tester);
      await type(tester, 'giveaway');
      await tester.tap(find.byKey(const ValueKey('search-Kick|streamer|h0')));
      await tester.pumpAndSettle();
      expect(find.byType(KickUserCardSheet), findsOneWidget);
    });

    testWidgets('a buffered row asks its timeline to jump there', (
      tester,
    ) async {
      final mentions = ChatMentionsStore(
        settingsBox: () => Hive.box(HiveKeys.Settings.name),
        chatHistory: () => history,
      );
      GetIt.instance.registerSingleton<ChatMentionsStore>(mentions);
      await tester.runAsync(() async {
        final box = Hive.box(HiveKeys.Settings.name);
        await box.put(SettingsKeys.SelectedChatType.name, ChatType.Kick);
        await box.put(SettingsKeys.SelectedChatEngine.name, ChatEngine.native);
      });
      kick.messages.add(kickMessage('live', content: 'giveaway live'));
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const Scaffold(
                      body: ChatSearchSheet(chatType: ChatType.Kick),
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await type(tester, 'giveaway');
      await tester.tap(find.byKey(const ValueKey('search-Kick|streamer|live')));
      await tester.pumpAndSettle();

      expect(find.byType(ChatSearchSheet), findsNothing);
      final jump = mentions.jumpRequest!;
      expect(jump.platform, ChatType.Kick);
      expect(jump.room, 'streamer');
      expect(jump.messageId, 'live');
      mentions.dispose();
    });
  });
}
