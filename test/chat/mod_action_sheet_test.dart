import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';
import 'package:obs_blade/models/twitch_auth.dart';
import 'package:obs_blade/stores/views/third_party_emotes.dart';
import 'package:obs_blade/stores/views/twitch_badges.dart';
import 'package:obs_blade/stores/views/twitch_chat.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_chat_message.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/utils/chat_timeout_presets.dart';
import 'package:obs_blade/utils/twitch/twitch_auth_service.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/mod_action_sheet.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/native_chat_text_field.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/native_twitch_chat_view.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/twitch_device_code_dialog.dart';

import '../persistence/support/hive_test_harness.dart';
import 'support/fake_twitch_services.dart';

ChatMessageEvent chatMessage(String id, String chatterId) => ChatMessageEvent(
  broadcasterUserId: 'user-1',
  chatterUserId: chatterId,
  chatterUserLogin: 'user$chatterId',
  chatterUserName: 'User$chatterId',
  messageId: id,
  message: ChatMessageText(
    text: 'text $id',
    fragments: [ChatMessageFragment(type: 'text', text: 'text $id')],
  ),
);

void main() {
  late Directory tempDir;
  late HiveTestHarness harness;
  late FakeTwitchAuthService authService;
  late FakeTwitchEventSubService eventSubService;
  late FakeTwitchModerationService moderationService;
  late TwitchChatStore store;

  /// Pumps the real entry point behind a button so the sheet runs as a
  /// route (its close-on-action is exercised too).
  Future<void> openSheet(WidgetTester tester, ChatMessageEvent event) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showModActionSheet(context, event),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  /// Pumps the chat view for long-press tests. The login pin fetch leaves
  /// the sample pin banner over the first row (it overlays the timeline),
  /// so the pin is cleared once the fetch has flushed — otherwise the
  /// banner swallows the long-press and the hit-test fails.
  Future<void> pumpChatView(WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: NativeTwitchChatView())),
    );
    await tester.pumpAndSettle();
    store.pinnedMessage = null;
    await tester.pump();
  }

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('mod_action_sheet_test');
    harness = HiveTestHarness(tempDir);
    await harness.init();
    await Hive.openBox(HiveKeys.Settings.name);
    await Hive.openBox<TwitchAuth>(HiveKeys.TwitchAuth.name);
    authService = FakeTwitchAuthService();
    authService.tokenScopes = const [
      'user:read:chat',
      'user:write:chat',
      'moderator:manage:chat_messages',
      'moderator:manage:banned_users',
    ];
    eventSubService = FakeTwitchEventSubService();
    moderationService = FakeTwitchModerationService();
    store = TwitchChatStore(
      authService: authService,
      ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
      isProResolver: () => true,
      eventSubFactory:
          (
            _,
            __,
            ___,
            ____,
            _____,
            ______,
            _______,
            ________,
            _________,
            __________,
          ) => eventSubService,
      badgeStoreResolver: () =>
          TwitchBadgeStore(service: FakeTwitchBadgeService()),
      moderationService: moderationService,
    );
    await store.startLogin();
    store.chatConnection = TwitchChatConnectionState.live;
    GetIt.instance.registerSingleton<TwitchChatStore>(store);
    GetIt.instance.registerSingleton<TwitchBadgeStore>(
      TwitchBadgeStore(service: FakeTwitchBadgeService()),
    );
    GetIt.instance.registerSingleton<ThirdPartyEmoteStore>(
      ThirdPartyEmoteStore(service: FakeThirdPartyEmoteService()),
    );
  });

  tearDown(() async {
    await GetIt.instance.reset();
    await store.dispose();
    await harness.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  /// Grants extra scopes on the persisted token. No save(): the box serves
  /// this same in-memory instance on get(), and a Hive write (real I/O)
  /// would never complete inside testWidgets' fake async zone.
  void grantScopes(List<String> extra) {
    final authBox = Hive.box<TwitchAuth>(HiveKeys.TwitchAuth.name);
    final auth = authBox.get(TwitchAuth.kBoxKey)!;
    auth.scopes = [...auth.scopes, ...extra];
  }

  testWidgets('delete hits the service, tombstones and closes the sheet', (
    tester,
  ) async {
    final event = chatMessage('m1', 'u1');
    store.appendChatMessageForTest(event);

    await openSheet(tester, event);

    expect(find.text('Moderate Useru1'), findsOneWidget);
    expect(find.text('Delete message'), findsOneWidget);
    expect(find.text('Timeout…'), findsOneWidget);
    expect(find.text('Ban'), findsOneWidget);

    await tester.tap(find.text('Delete message'));
    await tester.pumpAndSettle();

    expect(find.text('Delete message?'), findsOneWidget);
    expect(moderationService.deleteCalls, 0);

    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(moderationService.deleteCalls, 1);
    expect(moderationService.lastDeleteMessageId, 'm1');
    expect(moderationService.lastDeleteBroadcasterId, 'user-1');
    expect(moderationService.lastDeleteModeratorId, 'user-1');
    expect(store.isMessageDeleted('m1'), isTrue);
    expect(find.byType(ModActionSheet), findsNothing);
  });

  testWidgets('Copy message copies the text, closes the sheet and confirms', (
    tester,
  ) async {
    final event = chatMessage('m1', 'u1');
    store.appendChatMessageForTest(event);

    await openSheet(tester, event);
    expect(find.text('Copy message'), findsOneWidget);

    await tester.tap(find.text('Copy message'));
    await tester.pumpAndSettle();

    expect(find.byType(ModActionSheet), findsNothing);
    expect(find.text('Message copied'), findsOneWidget);

    /// Drain the snackbar's dismiss timer so no timer outlives the test.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('Timeout… reveals presets; a preset times out with exact '
      'seconds', (tester) async {
    final event = chatMessage('m1', 'u1');
    store.appendChatMessageForTest(event);

    await openSheet(tester, event);
    await tester.tap(find.text('Timeout…'));
    await tester.pumpAndSettle();

    expect(find.byIcon(CupertinoIcons.chevron_back), findsOneWidget);
    expect(find.text('Back'), findsNothing);
    expect(find.text('1 minute'), findsOneWidget);
    expect(find.text('5 minutes'), findsOneWidget);
    expect(find.text('10 minutes'), findsOneWidget);
    expect(find.text('30 minutes'), findsOneWidget);
    expect(find.text('1 hour'), findsOneWidget);
    expect(find.text('12 hours'), findsOneWidget);
    expect(find.text('24 hours'), findsOneWidget);
    expect(find.text('1 week'), findsOneWidget);
    expect(moderationService.banCalls, 0);

    await tester.tap(find.text('1 minute'));
    await tester.pumpAndSettle();

    expect(find.text('Timeout Useru1?'), findsOneWidget);
    expect(moderationService.banCalls, 0);

    await tester.tap(find.text('Timeout'));
    await tester.pumpAndSettle();

    expect(moderationService.banCalls, 1);
    expect(moderationService.lastBanUserId, 'u1');
    expect(moderationService.lastBanDurationSeconds, 60);
    expect(store.isMessageDeleted('m1'), isTrue);
    expect(find.byType(ModActionSheet), findsNothing);
  });

  testWidgets('Timeout… shows the saved presets in their order; any '
      'duration up to 2 weeks goes out in seconds', (tester) async {
    await tester.runAsync(
      () => writeChatTimeoutPresets(const [1209600, 90, 45]),
    );
    final event = chatMessage('m1', 'u1');
    store.appendChatMessageForTest(event);

    await openSheet(tester, event);
    await tester.tap(find.text('Timeout…'));
    await tester.pumpAndSettle();

    expect(find.text('1 minute'), findsNothing);
    expect(find.text('1 week'), findsNothing);
    final labels = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data)
        .whereType<String>()
        .where((d) => const {'2 weeks', '90 seconds', '45 seconds'}.contains(d))
        .toList();
    expect(labels, ['2 weeks', '90 seconds', '45 seconds']);

    await tester.tap(find.text('2 weeks'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Timeout Useru1 for 2 weeks? They can\'t chat until it '
        'expires.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Timeout'));
    await tester.pumpAndSettle();
    expect(moderationService.lastBanDurationSeconds, 1209600);
  });

  testWidgets('Timeout… replaces the actions as a sheet of its own; back '
      'brings them back; the opener waits for the last sheet', (tester) async {
    final event = chatMessage('m1', 'u1');
    store.appendChatMessageForTest(event);
    var closed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  await showModActionSheet(context, event);
                  closed = true;
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Timeout…'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    /// Both on screen mid-hop: the actions slide down, the presets up
    expect(find.text('Moderate Useru1'), findsOneWidget);
    expect(find.text('Timeout Useru1'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('Moderate Useru1'), findsNothing);
    expect(find.byType(ModActionSheet), findsOneWidget);

    /// The message's selection chrome stays while a step is open
    expect(closed, isFalse);

    await tester.tap(find.byKey(const Key('chat-sheet-back')));
    await tester.pumpAndSettle();
    expect(find.text('Moderate Useru1'), findsOneWidget);
    expect(find.text('Timeout Useru1'), findsNothing);
    expect(closed, isFalse);

    await tester.tapAt(const Offset(10.0, 10.0));
    await tester.pumpAndSettle();
    expect(find.byType(ModActionSheet), findsNothing);
    expect(closed, isTrue);
  });

  testWidgets('Ban hits the service without a duration', (tester) async {
    final event = chatMessage('m1', 'u1');
    store.appendChatMessageForTest(event);

    await openSheet(tester, event);

    /// Below the fold of the 600 pt test screen since the Shoutout row
    await tester.ensureVisible(find.text('Ban').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ban').last);
    await tester.pumpAndSettle();

    expect(find.text('Ban Useru1?'), findsOneWidget);
    expect(moderationService.banCalls, 0);

    await tester.tap(find.text('Ban').last);
    await tester.pumpAndSettle();

    expect(moderationService.banCalls, 1);
    expect(moderationService.lastBanUserId, 'u1');
    expect(moderationService.lastBanDurationSeconds, isNull);
    expect(store.isMessageDeleted('m1'), isTrue);
    expect(find.byType(ModActionSheet), findsNothing);
  });

  testWidgets('canceling confirmation leaves the sheet open and does '
      'nothing', (tester) async {
    final event = chatMessage('m1', 'u1');
    store.appendChatMessageForTest(event);

    await openSheet(tester, event);
    await tester.tap(find.text('Delete message'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(moderationService.deleteCalls, 0);
    expect(store.isMessageDeleted('m1'), isFalse);
    expect(find.byType(ModActionSheet), findsOneWidget);
    expect(find.text('Delete message'), findsOneWidget);
  });

  testWidgets('a failure closes the sheet, shows a snackbar and changes '
      'nothing', (tester) async {
    final event = chatMessage('m1', 'u1');
    store.appendChatMessageForTest(event);
    moderationService.deleteThrows = Exception('boom');

    await openSheet(tester, event);
    await tester.tap(find.text('Delete message'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(moderationService.deleteCalls, 1);
    expect(store.isMessageDeleted('m1'), isFalse);
    expect(find.byType(ModActionSheet), findsNothing);
    expect(find.text('Could not delete the message'), findsOneWidget);

    /// Drain the snackbar's dismiss timer so no timer outlives the test.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('long-pressing a live message in a moderated channel opens '
      'the sheet', (tester) async {
    store.appendChatMessageForTest(chatMessage('m1', 'u1'));

    await pumpChatView(tester);

    await tester.longPress(find.textContaining('text m1'));
    await tester.pumpAndSettle();

    expect(find.text('Delete message'), findsOneWidget);
  });

  testWidgets('mod sheet offers Reply; tapping it sets the reply target', (
    tester,
  ) async {
    store.appendChatMessageForTest(chatMessage('m1', 'u1'));

    await pumpChatView(tester);

    await tester.longPress(find.textContaining('text m1'));
    await tester.pumpAndSettle();

    /// Reply sits above the moderation actions.
    expect(find.text('Reply'), findsOneWidget);
    expect(find.text('Delete message'), findsOneWidget);

    await tester.tap(find.text('Reply'));
    await tester.pumpAndSettle();

    expect(store.replyTarget?.messageId, 'm1');
    expect(find.byType(ModActionSheet), findsNothing);
  });

  testWidgets('non-mod with write scope gets a reply-only sheet', (
    tester,
  ) async {
    store.appendChatMessageForTest(chatMessage('m1', 'u1'));

    /// Selected channel the user does not moderate.
    store.selectedChannelId = 'chan-other';

    await pumpChatView(tester);

    await tester.longPress(find.textContaining('text m1'));
    await tester.pumpAndSettle();

    expect(find.text('Message from @Useru1'), findsOneWidget);
    expect(find.text('Copy message'), findsOneWidget);
    expect(find.text('Reply'), findsOneWidget);
    expect(find.text('Delete message'), findsNothing);

    await tester.tap(find.text('Reply'));
    await tester.pumpAndSettle();

    expect(store.replyTarget?.messageId, 'm1');
    expect(find.byType(MessageActionSheet), findsNothing);
  });

  testWidgets(
    'read-only non-mod gets a Copy-only sheet; tombstones stay inert',
    (tester) async {
      /// Drop the write scope from the persisted auth — `canWriteChat` reads
      /// the box live, nothing actionable for a non-mod then. No save():
      /// the box serves this same in-memory instance on get(), and a Hive
      /// write (real I/O) would never complete inside testWidgets' fake
      /// async zone.
      final authBox = Hive.box<TwitchAuth>(HiveKeys.TwitchAuth.name);
      final auth = authBox.get(TwitchAuth.kBoxKey)!;
      auth.scopes = auth.scopes
          .where((scope) => scope != 'user:write:chat')
          .toList();

      store.appendChatMessageForTest(chatMessage('m1', 'u1'));
      store.selectedChannelId = 'chan-other';

      await pumpChatView(tester);

      await tester.longPress(find.textContaining('text m1'));
      await tester.pumpAndSettle();
      expect(find.text('Copy message'), findsOneWidget);
      expect(find.text('Reply'), findsNothing);
      expect(find.text('Delete message'), findsNothing);

      await tester.tap(find.text('Copy message'));
      await tester.pumpAndSettle();
      expect(find.byType(MessageActionSheet), findsNothing);
      expect(find.text('Message copied'), findsOneWidget);

      /// Drain the snackbar's dismiss timer before continuing.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      /// Back in a moderated channel but tombstoned — the tap keeps its
      /// actor-reveal meaning instead of opening the sheet.
      store.selectedChannelId = null;
      store.applyModerationDelete('m1', 'Cool_Mod');
      await tester.pump();

      await tester.tap(find.textContaining('text m1'));
      await tester.pumpAndSettle();
      expect(find.text('Delete message'), findsNothing);
      expect(find.text("Cool_Mod deleted Useru1's message"), findsOneWidget);
    },
  );

  testWidgets('Pin message asks before pinning when nothing is pinned yet', (
    tester,
  ) async {
    final event = chatMessage('m1', 'u1');
    store.appendChatMessageForTest(event);
    store.pinnedMessage = null;

    await openSheet(tester, event);

    expect(find.text('Pin message'), findsOneWidget);
    expect(find.text('Unpin message'), findsNothing);

    await tester.tap(find.text('Pin message'));
    await tester.pumpAndSettle();

    /// Even a fresh pin confirms — it is room-visible.
    expect(find.text('Pin this message?'), findsOneWidget);
    expect(moderationService.pinCalls, 0);

    await tester.tap(find.text('Pin').last);
    await tester.pumpAndSettle();

    expect(moderationService.pinCalls, 1);
    expect(moderationService.lastPinMessageId, 'm1');
    expect(store.pinnedMessage?.messageId, 'm1');
    expect(find.byType(ModActionSheet), findsNothing);
  });

  testWidgets('Pin message asks before replacing the active pin', (
    tester,
  ) async {
    final event = chatMessage('m1', 'u1');
    store.appendChatMessageForTest(event);

    /// Flush the login connect's pin fetch — the sample pin is active.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    expect(store.pinnedMessage?.messageId, 'msg-pinned');

    await openSheet(tester, event);
    await tester.tap(find.text('Pin message'));
    await tester.pumpAndSettle();

    expect(find.text('Pin this message?'), findsOneWidget);
    expect(moderationService.pinCalls, 0);

    await tester.tap(find.text('Pin').last);
    await tester.pumpAndSettle();

    expect(moderationService.pinCalls, 1);
    expect(moderationService.lastPinMessageId, 'm1');
    expect(store.pinnedMessage?.messageId, 'm1');
    expect(find.byType(ModActionSheet), findsNothing);
  });

  testWidgets(
    'the pinned message offers Unpin message and unpins after confirmation',
    (tester) async {
      final event = chatMessage('msg-pinned', 'u1');
      store.appendChatMessageForTest(event);

      /// Flush the login connect's pin fetch — the sample pin is active.
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(store.pinnedMessage?.messageId, 'msg-pinned');

      await openSheet(tester, event);

      expect(find.text('Unpin message'), findsOneWidget);
      expect(find.text('Pin message'), findsNothing);

      await tester.tap(find.text('Unpin message'));
      await tester.pumpAndSettle();

      /// Unpin confirms too — it drops a room-visible pin.
      expect(find.text('Unpin this message?'), findsOneWidget);
      expect(moderationService.unpinCalls, 0);

      await tester.tap(find.text('Unpin').last);
      await tester.pumpAndSettle();

      expect(moderationService.unpinCalls, 1);
      expect(moderationService.lastUnpinMessageId, 'msg-pinned');
      expect(store.pinnedMessage, isNull);
      expect(find.byType(ModActionSheet), findsNothing);
    },
  );

  testWidgets('Warn… composes a reason; the send is the confirm', (
    tester,
  ) async {
    grantScopes(const ['moderator:manage:warnings']);
    final event = chatMessage('m1', 'u1');
    store.appendChatMessageForTest(event);

    await openSheet(tester, event);

    expect(find.text('Warn…'), findsOneWidget);

    await tester.tap(find.text('Warn…'));
    await tester.pumpAndSettle();

    /// Compose step: chevron back in the title, no confirm dialog.
    expect(find.byIcon(CupertinoIcons.chevron_back), findsOneWidget);
    expect(find.text('Warn Useru1'), findsOneWidget);

    /// Empty reason → send disabled.
    await tester.tap(find.byIcon(CupertinoIcons.paperplane_fill));
    await tester.pumpAndSettle();
    expect(moderationService.warnCalls, 0);
    expect(find.byType(ModActionSheet), findsOneWidget);

    /// The chevron returns to the action list without warning.
    await tester.tap(find.byIcon(CupertinoIcons.chevron_back));
    await tester.pumpAndSettle();
    expect(find.text('Moderate Useru1'), findsOneWidget);
    expect(moderationService.warnCalls, 0);

    await tester.tap(find.text('Warn…'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(NativeChatTextField),
        matching: find.byType(TextField),
      ),
      '  spoiling movies  ',
    );
    await tester.pump();
    await tester.tap(find.byIcon(CupertinoIcons.paperplane_fill));
    await tester.pumpAndSettle();

    expect(moderationService.warnCalls, 1);
    expect(moderationService.lastWarnUserId, 'u1');
    expect(moderationService.lastWarnBroadcasterId, 'user-1');

    /// The store trims the reason before posting.
    expect(moderationService.lastWarnReason, 'spoiling movies');
    expect(find.byType(ModActionSheet), findsNothing);
  });

  testWidgets('a failed warn closes the sheet and shows a snackbar', (
    tester,
  ) async {
    grantScopes(const ['moderator:manage:warnings']);
    moderationService.warnThrows = Exception('boom');
    final event = chatMessage('m1', 'u1');
    store.appendChatMessageForTest(event);

    await openSheet(tester, event);
    await tester.tap(find.text('Warn…'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(NativeChatTextField),
        matching: find.byType(TextField),
      ),
      'spam',
    );
    await tester.pump();
    await tester.tap(find.byIcon(CupertinoIcons.paperplane_fill));
    await tester.pumpAndSettle();

    expect(moderationService.warnCalls, 1);
    expect(find.byType(ModActionSheet), findsNothing);
    expect(find.text('Could not warn the user'), findsOneWidget);

    /// Drain the snackbar's dismiss timer so no timer outlives the test.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('Warn… without the manage scope starts the re-login flow', (
    tester,
  ) async {
    /// Next device-code poll fails so the re-login dialog stays open.
    authService.failPollWith = const TwitchAuthException('denied');
    final event = chatMessage('m1', 'u1');
    store.appendChatMessageForTest(event);

    await openSheet(tester, event);
    await tester.tap(find.text('Warn…'));

    /// Bounded pumps, not pumpAndSettle — the device-code dialog keeps a
    /// poll/timer alive and never lets the frame scheduler settle.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(moderationService.warnCalls, 0);

    /// Still the action list — no compose step without the scope.
    expect(find.text('Moderate Useru1'), findsOneWidget);
    expect(find.byType(TwitchDeviceCodeDialog), findsOneWidget);

    Navigator.of(tester.element(find.byType(TwitchDeviceCodeDialog))).pop();
    store.cancelLogin();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  });

  group('Shoutout', () {
    testWidgets('a tap sends it to the message author from the room, '
        'closes the sheet and confirms', (tester) async {
      grantScopes(const ['moderator:manage:shoutouts']);
      final event = chatMessage('m1', 'u1');
      store.appendChatMessageForTest(event);

      await openSheet(tester, event);
      expect(find.text('Shoutout Useru1'), findsOneWidget);

      await tester.tap(find.text('Shoutout Useru1'));
      await tester.pumpAndSettle();

      expect(moderationService.shoutoutCalls, 1);
      expect(moderationService.lastShoutoutTo, 'u1');
      expect(moderationService.lastShoutoutFrom, 'user-1');
      expect(moderationService.lastShoutoutModerator, 'user-1');
      expect(find.byType(ModActionSheet), findsNothing);
      expect(find.text('Shoutout sent to Useru1'), findsOneWidget);

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });

    testWidgets('in flight: the row spins, a second tap and the other '
        'actions are ignored until Twitch answers', (tester) async {
      grantScopes(const ['moderator:manage:shoutouts']);
      moderationService.shoutoutGate = Completer<void>();
      final event = chatMessage('m1', 'u1');
      store.appendChatMessageForTest(event);

      await openSheet(tester, event);
      await tester.tap(find.text('Shoutout Useru1'));
      await tester.pump();

      expect(find.text('Sending shoutout…'), findsOneWidget);
      await tester.tap(find.text('Sending shoutout…'));
      await tester.ensureVisible(find.text('Ban'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Ban'));
      await tester.pump();
      expect(find.text('Ban Useru1?'), findsNothing);
      expect(moderationService.shoutoutCalls, 1);

      moderationService.shoutoutGate!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(ModActionSheet), findsNothing);
      expect(find.text('Shoutout sent to Useru1'), findsOneWidget);

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });

    testWidgets('Twitch\'s per-channel cooldown (429) is worded for the '
        'user', (tester) async {
      grantScopes(const ['moderator:manage:shoutouts']);
      moderationService.shoutoutAnswers = [
        FakeTwitchModerationService.shoutoutError(
          429,
          'The broadcaster exceeded the number of Shoutouts they may send '
          'the same broadcaster within a given window. See the endpoint\'s '
          'Rate Limits.',
        ),
      ];
      final event = chatMessage('m1', 'u1');
      store.appendChatMessageForTest(event);

      await openSheet(tester, event);
      await tester.tap(find.text('Shoutout Useru1'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Useru1 already got a shoutout in the last hour. Twitch allows '
          'one per channel every 60 minutes.',
        ),
        findsOneWidget,
      );

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });

    testWidgets('a token from before the stream tools scopes shows the '
        'sign-in-again row, which starts the re-login flow', (tester) async {
      authService.failPollWith = const TwitchAuthException('denied');
      final event = chatMessage('m1', 'u1');
      store.appendChatMessageForTest(event);

      await openSheet(tester, event);
      expect(find.text('Shoutout Useru1'), findsNothing);
      expect(find.text('Sign in again for shoutouts'), findsOneWidget);

      await tester.tap(find.text('Sign in again for shoutouts'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      expect(moderationService.shoutoutCalls, 0);
      expect(find.byType(TwitchDeviceCodeDialog), findsOneWidget);

      Navigator.of(tester.element(find.byType(TwitchDeviceCodeDialog))).pop();
      store.cancelLogin();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    });

    testWidgets('a session from before the bundle (today\'s scopes minus '
        'it): the CTA; once a sign-in lands while the sheet stays open the '
        'row turns into Shoutout and a tap sends', (tester) async {
      final auth = Hive.box<TwitchAuth>(
        HiveKeys.TwitchAuth.name,
      ).get(TwitchAuth.kBoxKey)!;
      auth.scopes = [
        for (final scope in kTwitchChatScopes)
          if (!kTwitchStreamToolsScopes.contains(scope)) scope,
      ];
      final event = chatMessage('m1', 'u1');
      store.appendChatMessageForTest(event);

      await openSheet(tester, event);
      expect(find.text('Sign in again for shoutouts'), findsOneWidget);

      /// The device flow's end: new scopes stored, auth state cycles
      grantScopes(const ['moderator:manage:shoutouts']);
      store.authState = TwitchAuthState.loggingIn;
      store.authState = TwitchAuthState.loggedIn;
      await tester.pump();
      expect(find.text('Shoutout Useru1'), findsOneWidget);

      await tester.tap(find.text('Shoutout Useru1'));
      await tester.pumpAndSettle();
      expect(moderationService.shoutoutCalls, 1);

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });

    testWidgets('the CTA re-checks on tap: scopes granted meanwhile send '
        'instead of a second sign-in', (tester) async {
      final event = chatMessage('m1', 'u1');
      store.appendChatMessageForTest(event);

      await openSheet(tester, event);
      grantScopes(const ['moderator:manage:shoutouts']);
      await tester.tap(find.text('Sign in again for shoutouts'));
      await tester.pumpAndSettle();

      expect(moderationService.shoutoutCalls, 1);
      expect(find.byType(TwitchDeviceCodeDialog), findsNothing);

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });

    testWidgets('375 x 667 phone (iPhone SE / 8): every row of a mod\'s '
        'sheet incl. Reply, Shoutout and Ban shows without scrolling', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(375, 667) * 2.0;
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      grantScopes(const ['moderator:manage:shoutouts']);
      final event = chatMessage('m1', 'u1');
      store.appendChatMessageForTest(event);

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () =>
                      showModActionSheet(context, event, onReply: () {}),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('Reply'), findsOneWidget);
      expect(find.text('Shoutout Useru1'), findsOneWidget);
      final scroll = tester.getRect(
        find.descendant(
          of: find.byType(ModActionSheet),
          matching: find.byType(SingleChildScrollView),
        ),
      );
      final ban = tester.getRect(find.text('Ban'));
      expect(ban.bottom, lessThanOrEqualTo(scroll.bottom));
      expect(ban.bottom, lessThanOrEqualTo(667.0));

      /// Tappable where it is - no scroll first
      await tester.tap(find.text('Ban'));
      await tester.pumpAndSettle();
      expect(find.text('Ban Useru1?'), findsOneWidget);
    });

    testWidgets('no row on your own message', (tester) async {
      grantScopes(const ['moderator:manage:shoutouts']);
      final event = chatMessage('m1', 'user-1');
      store.appendChatMessageForTest(event);

      await openSheet(tester, event);

      expect(find.text('Moderate Useruser-1'), findsOneWidget);
      expect(find.textContaining('Shoutout'), findsNothing);
      expect(find.textContaining('shoutouts'), findsNothing);
    });
  });
}
