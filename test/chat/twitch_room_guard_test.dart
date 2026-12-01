import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:mobx/mobx.dart';
import 'package:obs_blade/models/twitch_auth.dart';
import 'package:obs_blade/stores/views/chat_history.dart';
import 'package:obs_blade/stores/views/twitch_badges.dart';
import 'package:obs_blade/stores/views/twitch_chat.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/automod_events.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_chat_message.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_moderate_event.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/chat_lifecycle_events.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/utils/twitch/twitch_auth_service.dart';

import '../persistence/support/hive_test_harness.dart';
import 'support/fake_twitch_services.dart';

/// Review 2026-12-01 (E3): a channel switch selects the new room, then
/// deletes the old channel's subscriptions one by one - until they're
/// gone, the old channel's clear / purge / delete / AutoMod events keep
/// arriving; the own-channel `channel.moderate` sub delivers the own
/// channel's actions while another channel is on screen. None of them
/// may land on the room on screen or its session history. The events are
/// parsed from Twitch's payload shape (`broadcaster_user_id` included) and
/// fed through the store's own EventSub callbacks.
void main() {
  late Directory tempDir;
  late HiveTestHarness harness;
  late ChatHistoryStore history;
  late TwitchChatStore store;

  late void Function(ChatMessageDeleteEvent) onMessageDelete;
  late void Function(ChatClearUserMessagesEvent) onClearUserMessages;
  late void Function(ChatClearEvent) onChatClear;
  late void Function(ChannelModerateEvent) onChannelModerate;
  late void Function(AutoModMessageHoldEvent) onAutoModHold;

  const own = 'user-1';
  const viewed = 'chan-b';

  ChatMessageEvent row(String id, String chatter) => ChatMessageEvent(
    broadcasterUserId: viewed,
    chatterUserId: chatter,
    chatterUserLogin: chatter,
    chatterUserName: chatter,
    messageId: id,
    message: ChatMessageText(
      text: 'text $id',
      fragments: [ChatMessageFragment(type: 'text', text: 'text $id')],
    ),
  );

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('twitch_room_guard');
    harness = HiveTestHarness(tempDir);
    await harness.init();
    await Hive.openBox(HiveKeys.Settings.name);
    await Hive.openBox<TwitchAuth>(HiveKeys.TwitchAuth.name);
    history = ChatHistoryStore(cap: 1000);
    final authService = FakeTwitchAuthService()
      ..tokenScopes = kTwitchChatScopes;
    store = TwitchChatStore(
      authService: authService,
      eventSubFactory:
          (
            chatMessage,
            notification,
            messageDelete,
            clearUserMessages,
            chatClear,
            moderate,
            autoModHold,
            autoModUpdate,
            state,
            revoked,
          ) {
            onMessageDelete = messageDelete;
            onClearUserMessages = clearUserMessages;
            onChatClear = chatClear;
            onChannelModerate = moderate;
            onAutoModHold = autoModHold;
            return FakeTwitchEventSubService();
          },
      badgeStoreResolver: () =>
          TwitchBadgeStore(service: FakeTwitchBadgeService()),
      ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
      isProResolver: () => true,
      chatHistoryResolver: () => history,
      channelService: FakeTwitchChannelService(),
      moderationService: FakeTwitchModerationService(),
      messageService: FakeTwitchMessageService(),
    );
    await store.startLogin();
    expect(store.user?.id, own);

    /// Viewing a channel the user moderates - the switch's selection
    /// already names it
    runInAction(() {
      store.moderatedChannelIds.add(viewed);
      store.selectedChannelId = viewed;
    });
    store.appendChatMessageForTest(row('live-1', 'troll'));
    for (final id in ['old-1', 'old-2']) {
      history.record(
        platform: ChatHistoryPlatform.twitch,
        channelKey: viewed,
        authorKey: 'troll',
        message: row(id, 'troll'),
      );
    }
  });

  tearDown(() async {
    await store.dispose();
    await harness.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  bool historyDeleted() => history
      .historyFor(
        platform: ChatHistoryPlatform.twitch,
        channelKey: viewed,
        authorKey: 'troll',
      )
      .any((e) => e.tombstone.isDeleted);

  Map<String, Object?> room(String broadcaster) => {
    'broadcaster_user_id': broadcaster,
    'broadcaster_user_login': broadcaster,
    'broadcaster_user_name': broadcaster,
  };

  void fireAll(String broadcaster) {
    onChatClear(ChatClearEvent.fromJson(room(broadcaster)));
    onClearUserMessages(
      ChatClearUserMessagesEvent.fromJson({
        ...room(broadcaster),
        'target_user_id': 'troll',
        'target_user_login': 'troll',
        'target_user_name': 'troll',
      }),
    );
    onMessageDelete(
      ChatMessageDeleteEvent.fromJson({
        ...room(broadcaster),
        'target_user_id': 'troll',
        'message_id': 'old-1',
      }),
    );
    onChannelModerate(
      ChannelModerateEvent.fromJson({
        ...room(broadcaster),
        'action': 'ban',
        'moderator_user_name': 'Mod',
        'ban': {
          'user_id': 'troll',
          'user_login': 'troll',
          'user_name': 'troll',
          'reason': '',
        },
      }),
    );
    onAutoModHold(
      AutoModMessageHoldEvent.fromJson({
        ...room(broadcaster),
        'user_id': 'u-bad',
        'user_login': 'bad',
        'user_name': 'Bad',
        'message_id': 'held-$broadcaster',
        'message': {'text': 'bad', 'fragments': <Object?>[]},
        'reason': 'automod',
      }),
    );
  }

  test('the old / own channel\'s events leave the room on screen and its '
      'history alone', () {
    final version = store.lifecycleVersion;
    fireAll(own);
    expect(store.isMessageDeleted('live-1'), isFalse);
    expect(historyDeleted(), isFalse);
    expect(store.autoModQueue, isEmpty);
    expect(store.lifecycleVersion, version);
  });

  test('the same events for the room on screen apply', () {
    fireAll(viewed);
    expect(store.isMessageDeleted('live-1'), isTrue);
    expect(historyDeleted(), isTrue);
    expect(store.autoModQueue.single.messageId, 'held-$viewed');
  });
}
