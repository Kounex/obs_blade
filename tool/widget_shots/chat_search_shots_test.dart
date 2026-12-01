import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';
import 'package:obs_blade/models/enums/chat_engine.dart';
import 'package:obs_blade/models/enums/chat_type.dart';
import 'package:obs_blade/models/twitch_auth.dart';
import 'package:obs_blade/shared/general/base/sheet.dart';
import 'package:obs_blade/stores/views/chat_history.dart';
import 'package:obs_blade/stores/views/kick_chat.dart';
import 'package:obs_blade/stores/views/third_party_emotes.dart';
import 'package:obs_blade/stores/views/twitch_badges.dart';
import 'package:obs_blade/stores/views/twitch_chat.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_chat_message.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/utils/twitch/twitch_auth_service.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/chat_search_sheet.dart';

import '../../test/chat/support/fake_kick_services.dart';
import '../../test/chat/support/fake_twitch_services.dart';
import 'support/shots_harness.dart';

/// E3: chat search - the operator hints, chips over live + session
/// history results, no matches, and Kick's is:first-msg note - phone,
/// 320 pt and tablet.
void main() {
  final harness = ShotsHarness();
  late TwitchChatStore twitch;
  late ChatHistoryStore history;

  const sizes = [
    ('phone', kShotPhone),
    ('narrow', Size(320, 640)),
    ('tablet', kShotTablet),
  ];

  setUpAll(ShotsHarness.loadFonts);
  setUp(() async {
    await harness.setUp();
    final settings = Hive.box(HiveKeys.Settings.name);
    await settings.put(SettingsKeys.SelectedChatEngine.name, ChatEngine.native);
    await settings.put(SettingsKeys.SelectedChatType.name, ChatType.Twitch);
    await Hive.box<TwitchAuth>(HiveKeys.TwitchAuth.name).put(
      TwitchAuth.kBoxKey,
      TwitchAuth(
        accessToken: 'a',
        refreshToken: 'r',
        expiresAtMs: DateTime.now().millisecondsSinceEpoch + 3600000,
        scopes: kTwitchChatScopes,
        userId: FakeTwitchAuthService.user.id,
        userLogin: FakeTwitchAuthService.user.login,
        userDisplayName: FakeTwitchAuthService.user.displayName,
      ),
    );
    twitch =
        TwitchChatStore(
            authService: FakeTwitchAuthService(),
            isProResolver: () => true,
            eventSubFactory: (_, _, _, _, _, _, _, _, _, _) =>
                FakeTwitchEventSubService(),
            badgeStoreResolver: () =>
                TwitchBadgeStore(service: FakeTwitchBadgeService()),
            ircSidecarFactory: (_) => FakeSilentIrcSidecar(),
          )
          ..authState = TwitchAuthState.loggedIn
          ..user = FakeTwitchAuthService.user;
    history = ChatHistoryStore(cap: 50000);
    GetIt.instance
      ..registerSingleton<TwitchChatStore>(twitch)
      ..registerSingleton<ChatHistoryStore>(history)
      ..registerSingleton<TwitchBadgeStore>(
        TwitchBadgeStore(service: FakeTwitchBadgeService()),
      )
      ..registerSingleton<ThirdPartyEmoteStore>(
        ThirdPartyEmoteStore(service: FakeThirdPartyEmoteService()),
      );
  });
  tearDown(() async {
    await GetIt.instance.reset();
    await harness.tearDown();
  });

  ChatMessageEvent row(
    String id,
    String text,
    String name, {
    int minute = 14,
    bool first = false,
  }) => ChatMessageEvent(
    broadcasterUserId: FakeTwitchAuthService.user.id,
    chatterUserId: 'u-$name',
    chatterUserLogin: name.toLowerCase(),
    chatterUserName: name,
    messageId: id,
    color: '#8A5CF5',
    isFirstMessage: first,
    message: ChatMessageText(
      text: text,
      fragments: [ChatMessageFragment(type: 'text', text: text)],
    ),
    receivedAt: DateTime(2026, 12, 1, 20, minute),
  );

  void fill() {
    final own = FakeTwitchAuthService.user.id;
    void retain(ChatMessageEvent event, {bool deleted = false}) =>
        history.record(
          platform: ChatHistoryPlatform.twitch,
          channelKey: own,
          authorKey: event.chatterUserId,
          message: event,
          tombstone: ChatHistoryTombstone(
            isDeleted: deleted,
            marker: deleted ? ' -Timed out (10m)' : ' -Deleted',
          ),
        );
    retain(
      row(
        'h1',
        'first time here, giveaway link? bit.ly/free',
        'Lirik_Fan',
        minute: 2,
        first: true,
      ),
      deleted: true,
    );
    retain(row('h2', 'gg', 'Nightbot2', minute: 3));
    retain(row('h3', 'is the giveaway tonight?', 'Lirik_Fan', minute: 5));
    twitch.appendChatMessageForTest(
      row('l1', 'when does the giveaway end?', 'Lirik_Fan', minute: 20),
    );
    twitch.appendChatMessageForTest(
      row('l2', 'hello chat', 'Viewer', minute: 21),
    );
  }

  Widget sheet({ChatType type = ChatType.Twitch, String? query}) =>
      ShotsHarness.inSheet(
        () => ChatSearchSheet(chatType: type, initialQuery: query),
        height: BaseSheetHeight.tall,
      );

  for (final (suffix, size) in sizes) {
    testWidgets('hints, $suffix', (tester) async {
      fill();
      await harness.shot(tester, 'search_hints_$suffix', sheet(), size: size);
    });

    testWidgets('chips + live and history results, $suffix', (tester) async {
      fill();
      await harness.shot(
        tester,
        'search_results_$suffix',
        sheet(query: 'from:lirik_fan giveaway'),
        size: size,
      );
    });

    testWidgets('no matches, $suffix', (tester) async {
      fill();
      await harness.shot(
        tester,
        'search_empty_$suffix',
        sheet(query: 'is:deleted has:link from:nobody'),
        size: size,
      );
    });
  }

  /// A full page at 320 pt with the keyboard up: the header, chips and
  /// the list fit the sheet, "Show older matches" reachable
  for (final keyboard in [false, true]) {
    testWidgets('full page, narrow, keyboard $keyboard', (tester) async {
      fill();
      for (var i = 0; i < 130; i++) {
        history.record(
          platform: ChatHistoryPlatform.twitch,
          channelKey: FakeTwitchAuthService.user.id,
          authorKey: 'u-Lirik_Fan',
          message: row('p$i', 'giveaway question number $i?', 'Lirik_Fan'),
        );
      }
      if (keyboard) {
        tester.view.viewInsets = const FakeViewPadding(bottom: 260 * 2.0);
        addTearDown(tester.view.resetViewInsets);
      }
      await harness.shot(
        tester,
        'search_full_page_narrow${keyboard ? '_keyboard' : ''}',
        sheet(query: 'from:lirik_fan giveaway'),
        size: const Size(320, 640),
      );
    });
  }

  testWidgets('Kick is:first-msg note, narrow', (tester) async {
    final kick = KickChatStore(
      channelService: FakeKickChannelService(),
      isProResolver: () => false,
    );
    GetIt.instance.registerSingleton<KickChatStore>(kick);
    await harness.shot(
      tester,
      'search_kick_first_msg_narrow',
      sheet(type: ChatType.Kick, query: 'is:first-msg '),
      size: const Size(320, 640),
    );
  });
}
