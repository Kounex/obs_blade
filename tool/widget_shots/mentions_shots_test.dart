import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';
import 'package:mobx/mobx.dart';
import 'package:obs_blade/models/enums/chat_engine.dart';
import 'package:obs_blade/models/enums/chat_type.dart';
import 'package:obs_blade/models/kick_auth.dart';
import 'package:obs_blade/models/twitch_auth.dart';
import 'package:obs_blade/models/youtube_auth.dart';
import 'package:obs_blade/shared/design/design.dart';
import 'package:obs_blade/stores/pro_store.dart';
import 'package:obs_blade/stores/views/chat_mention_sources.dart';
import 'package:obs_blade/stores/views/chat_mentions.dart';
import 'package:obs_blade/stores/views/combined_chat.dart';
import 'package:obs_blade/stores/views/dashboard.dart';
import 'package:obs_blade/stores/views/kick_chat.dart';
import 'package:obs_blade/stores/views/third_party_emotes.dart';
import 'package:obs_blade/stores/views/twitch_badges.dart';
import 'package:obs_blade/stores/views/twitch_chat.dart';
import 'package:obs_blade/stores/views/youtube_chat.dart';
import 'package:obs_blade/types/classes/kick/kick_chat_message.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_chat_message.dart';
import 'package:obs_blade/types/classes/twitch/twitch_channel_ref.dart';
import 'package:obs_blade/types/classes/youtube/youtube_chat_message.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/utils/kick/kick_auth_service.dart';
import 'package:obs_blade/utils/pro_purchase_service.dart';
import 'package:obs_blade/utils/twitch/twitch_auth_service.dart';
import 'package:obs_blade/utils/youtube/youtube_auth_service.dart';
import 'package:obs_blade/utils/youtube_target.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/chat_mentions_sheet.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/chat_username_bar.dart/chat_username_bar.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/native_chat_options_sheet.dart';

import '../../test/chat/support/fake_kick_services.dart';
import '../../test/chat/support/fake_twitch_services.dart';
import '../../test/chat/support/fake_youtube_services.dart';
import '../../test/pro/support/fake_pro_purchase_gateway.dart';
import 'support/shots_harness.dart';

/// E1: the mentions sheet with rows from three platforms, its empty
/// states, and the chat bar's @ tile with its badge - phone, 320 pt and
/// tablet.
void main() {
  final harness = ShotsHarness();
  late TwitchChatStore twitch;
  late YouTubeChatStore youTube;
  late KickChatStore kick;
  late ChatMentionsStore mentions;

  const sizes = [
    ('phone', kShotPhone),
    ('narrow', Size(320, 640)),
    ('tablet', kShotTablet),
  ];

  setUpAll(ShotsHarness.loadFonts);
  setUp(() async {
    await harness.setUp();
    final settings = Hive.box(HiveKeys.Settings.name);
    await settings.put(SettingsKeys.BoughtPro.name, true);
    await settings.put(SettingsKeys.ProColdStartRestoreDone.name, true);
    await settings.put(SettingsKeys.SelectedChatEngine.name, ChatEngine.native);
    await settings.put(SettingsKeys.SelectedChatType.name, ChatType.Twitch);
    await settings.put(SettingsKeys.YouTubeApiKey.name, 'api-key');
    await settings.put(SettingsKeys.ChatHighlightKeywords.name, 'giveaway');
    await settings.put(SettingsKeys.KickUsernames.name, [
      'xqcow-waiting-room-x',
    ]);
    final expires = DateTime.now().millisecondsSinceEpoch + 3600000;
    await Hive.box<TwitchAuth>(HiveKeys.TwitchAuth.name).put(
      TwitchAuth.kBoxKey,
      TwitchAuth(
        accessToken: 'a',
        refreshToken: 'r',
        expiresAtMs: expires,
        scopes: kTwitchChatScopes,
        userId: FakeTwitchAuthService.user.id,
        userLogin: FakeTwitchAuthService.user.login,
        userDisplayName: FakeTwitchAuthService.user.displayName,
      ),
    );
    await Hive.box<YouTubeAuth>(HiveKeys.YouTubeAuth.name).put(
      YouTubeAuth.kBoxKey,
      YouTubeAuth(
        accessToken: 'a',
        refreshToken: 'r',
        expiresAtMs: expires,
        scopes: kYouTubeChatScopes,
        channelTitle: 'Kounex',
        channelId: 'UCownchannel000000000000',
      ),
    );
    await Hive.box<KickAuth>(HiveKeys.KickAuth.name).put(
      KickAuth.kBoxKey,
      KickAuth(
        accessToken: 'a',
        refreshToken: 'r',
        expiresAtMs: expires,
        scopes: kKickChatScopes,
        userId: 9001,
        username: 'kounex',
      ),
    );

    final pro = ProStore(
      service: ProPurchaseService(gateway: FakeProPurchaseGateway()),
    )..init();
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
    youTube = YouTubeChatStore(
      authService: FakeYouTubeAuthService(),
      chatService: FakeYouTubeLiveChatService(),
      isProResolver: () => false,
    )..authState = YouTubeAuthState.signedIn;
    kick = KickChatStore(
      channelService: FakeKickChannelService(),
      isProResolver: () => false,
    )..authState = KickAuthState.signedIn;
    mentions = ChatMentionsStore(chatHistory: () => null);
    GetIt.instance
      ..registerSingleton<ProStore>(pro)
      ..registerSingleton<TwitchChatStore>(twitch)
      ..registerSingleton<YouTubeChatStore>(youTube)
      ..registerSingleton<KickChatStore>(kick)
      ..registerSingleton<ChatMentionsStore>(mentions)
      ..registerSingleton<DashboardStore>(DashboardStore())
      ..registerSingleton<TwitchBadgeStore>(
        TwitchBadgeStore(service: FakeTwitchBadgeService()),
      )
      ..registerSingleton<ThirdPartyEmoteStore>(
        ThirdPartyEmoteStore(service: FakeThirdPartyEmoteService()),
      );
  });
  tearDown(() async {
    mentions.dispose();
    await GetIt.instance.reset();
    await harness.tearDown();
  });

  ChatMessageEvent twitchRow(String id, String text, String name) =>
      ChatMessageEvent(
        broadcasterUserId: FakeTwitchAuthService.user.id,
        chatterUserId: 'u-$name',
        chatterUserLogin: name.toLowerCase(),
        chatterUserName: name,
        messageId: id,
        color: '#8A5CF5',
        message: ChatMessageText(
          text: text,
          fragments: [ChatMessageFragment(type: 'text', text: text)],
        ),
        receivedAt: DateTime(2026, 11, 30, 20, 14),
      );

  /// Rows on all three platforms: Twitch (own channel + a friend's
  /// channel), Kick and a YouTube entry
  Future<void> fill(WidgetTester tester) async {
    await tester.runAsync(() async {
      runInAction(() {
        twitch.channels.add(
          TwitchChannelRef(
            id: '77',
            login: 'averyveryverylongtwitchname',
            displayName: 'AVeryVeryVeryLongTwitchName',
            addedAt: DateTime.utc(2026, 10, 3),
          ),
        );
        youTube.channels.add(
          const YouTubeChatChannel(
            label: 'Markiplier Clips and Highlights',
            target: YouTubeChannelTarget('@markiplierclips'),
          ),
        );
      });
      await kick.selectChannel('xqcow-waiting-room-x');
      await youTube.selectChannel('Markiplier Clips and Highlights');
    });
    mentions
      ..attach(TwitchMentionSource(twitch))
      ..attach(KickMentionSource(kick))
      ..attach(YouTubeMentionSource(youTube));
    runInAction(() {
      twitch.appendChatMessageForTest(
        twitchRow('t1', '@Kounex what scene is this? looks great', 'Lirik_Fan'),
      );
      twitch.appendChatMessageForTest(
        twitchRow('t2', 'giveaway at 100 subs?', 'Nightbot2'),
      );
      kick.messages.add(
        KickChatMessage(
          id: 'k1',
          content: 'kounex you are live on kick too?',
          createdAt: DateTime(2026, 11, 30, 20, 16),
          sender: const KickChatSender(
            id: 7,
            username: 'trainwreck_viewer',
            slug: 'trainwreck_viewer',
          ),
        ),
      );
      youTube.messages.add(
        YouTubeChatMessage(
          id: 'y1',
          snippet: YouTubeChatMessageSnippet(
            type: YouTubeChatMessageType.textMessage,
            publishedAt: DateTime(2026, 11, 30, 20, 18),
            authorChannelId: 'UCviewer',
            displayMessage: 'is the giveaway still running?',
            textMessageDetails: const YouTubeTextMessageDetails(
              messageText: 'is the giveaway still running?',
            ),
          ),
          authorDetails: const YouTubeChatAuthorDetails(
            channelId: 'UCviewer',
            displayName: 'Mark Viewer',
          ),
        ),
      );
    });
  }

  Widget sheetOverChat() => Builder(
    builder: (context) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (ModalRoute.of(context)?.isCurrent ?? false) {
          showChatMentionsSheet(context);
        }
      });
      return const ColoredBox(color: Color(0xFF3A3F55));
    },
  );

  Widget bar() => const Padding(
    padding: EdgeInsets.all(AppSpacing.lg),
    child: Align(alignment: Alignment.topCenter, child: ChatUsernameBar()),
  );

  /// Signed in, a 320 pt phone and a phone: the channel name stays
  /// readable - at 320 the @ folds into the options (count on its tile,
  /// a row at the top of its sheet)
  for (final (suffix, size) in [
    ('narrow', const Size(320, 300)),
    ('phone', const Size(390, 300)),
  ]) {
    testWidgets('signed-in bars, $suffix', (tester) async {
      await fill(tester);
      runInAction(() {
        kick.ownChannelSlug = 'kounex';
        kick.selectedChannelSlug = 'kounex';
      });
      for (final type in [ChatType.Twitch, ChatType.YouTube, ChatType.Kick]) {
        await tester.runAsync(
          () => Hive.box(
            HiveKeys.Settings.name,
          ).put(SettingsKeys.SelectedChatType.name, type),
        );
        await harness.shot(
          tester,
          'mentions_in_${type.name.toLowerCase()}_$suffix',
          bar(),
          size: size,
        );
      }
    });
  }

  testWidgets('options sheet with the folded mentions row, narrow', (
    tester,
  ) async {
    await fill(tester);
    await harness.shot(
      tester,
      'mentions_options_folded_narrow',
      Builder(
        builder: (context) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (ModalRoute.of(context)?.isCurrent ?? false) {
              showNativeChatOptionsSheet(
                context,
                chatType: ChatType.Twitch,
                mentionsFolded: true,
              );
            }
          });
          return const ColoredBox(color: Color(0xFF3A3F55));
        },
      ),
      size: const Size(320, 640),
    );
  });

  /// Combined: the type dropdown keeps its room next to the tiles
  for (final width in [320.0, 390.0, 430.0]) {
    testWidgets('Combined bar at $width', (tester) async {
      await fill(tester);
      GetIt.instance.registerSingleton<CombinedChatStore>(
        CombinedChatStore(
          twitchStore: () => twitch,
          youTubeStore: () => youTube,
          kickStore: () => kick,
        ),
      );
      await tester.runAsync(
        () => Hive.box(
          HiveKeys.Settings.name,
        ).put(SettingsKeys.SelectedChatType.name, ChatType.Combined),
      );
      await harness.shot(
        tester,
        'mentions_combined_${width.toInt()}',
        bar(),
        size: Size(width, 320),
      );
    });
  }

  /// Signed out at the common phone widths: Kick with its channel
  /// dropdown beside the cluster, Twitch without one
  for (final width in [320.0, 360.0, 375.0, 390.0]) {
    testWidgets('signed-out bars at $width', (tester) async {
      runInAction(() {
        kick.authState = KickAuthState.signedOut;
        kick.channels.add('xqcow-waiting-room-x');
        twitch.authState = TwitchAuthState.loggedOut;
        twitch.user = null;
      });
      for (final type in [ChatType.Kick, ChatType.Twitch]) {
        await tester.runAsync(
          () => Hive.box(
            HiveKeys.Settings.name,
          ).put(SettingsKeys.SelectedChatType.name, type),
        );
        await harness.shot(
          tester,
          'mentions_out_${type.name.toLowerCase()}_${width.toInt()}',
          bar(),
          size: Size(width, 300),
        );
      }
    });
  }

  for (final (suffix, size) in sizes) {
    testWidgets('sheet, mixed platforms, $suffix', (tester) async {
      await fill(tester);
      await harness.shot(
        tester,
        'mentions_sheet_$suffix',
        sheetOverChat(),
        size: size,
      );
    });

    testWidgets('empty states, $suffix', (tester) async {
      mentions
        ..attach(TwitchMentionSource(twitch))
        ..attach(KickMentionSource(kick));
      await harness.shot(
        tester,
        'mentions_empty_none_$suffix',
        sheetOverChat(),
        size: size,
      );

      runInAction(() {
        twitch.authState = TwitchAuthState.loggedOut;
        twitch.user = null;
        kick.authState = KickAuthState.signedOut;
      });
      await harness.shot(
        tester,
        'mentions_empty_signed_out_$suffix',
        sheetOverChat(),
        size: size,
      );

      await tester.runAsync(() async {
        final settings = Hive.box(HiveKeys.Settings.name);
        await settings.put(SettingsKeys.ChatHighlightSelfMention.name, false);
        await settings.put(SettingsKeys.ChatHighlightKeywords.name, '');
        await Future<void>.delayed(const Duration(milliseconds: 10));
      });
      await harness.shot(
        tester,
        'mentions_empty_off_$suffix',
        sheetOverChat(),
        size: size,
      );
    });

    testWidgets('chat bar with the badge, $suffix', (tester) async {
      await fill(tester);
      await harness.shot(
        tester,
        'mentions_bar_twitch_$suffix',
        bar(),
        size: size,
      );

      /// Signed out on Kick: the sign-in pill next to the tiles
      await tester.runAsync(
        () => Hive.box(
          HiveKeys.Settings.name,
        ).put(SettingsKeys.SelectedChatType.name, ChatType.Kick),
      );
      runInAction(() => kick.authState = KickAuthState.signedOut);
      await harness.shot(
        tester,
        'mentions_bar_kick_signed_out_$suffix',
        bar(),
        size: size,
      );
    });
  }
}
