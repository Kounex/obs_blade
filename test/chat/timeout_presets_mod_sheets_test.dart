import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';
import 'package:obs_blade/models/kick_auth.dart';
import 'package:obs_blade/models/youtube_auth.dart';
import 'package:obs_blade/stores/views/kick_chat.dart';
import 'package:obs_blade/stores/views/youtube_chat.dart';
import 'package:obs_blade/types/classes/kick/kick_chat_message.dart';
import 'package:obs_blade/types/classes/youtube/youtube_chat_message.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/utils/chat_timeout_presets.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/kick_mod_action_sheet.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/mod_action_sheet.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/youtube_mod_action_sheet.dart';

import '../persistence/support/hive_test_harness.dart';
import 'support/fake_kick_services.dart';
import 'support/fake_youtube_services.dart';

/// Records what the Kick sheet hands the store (the store's own
/// timeout path is covered in kick_chat_store_test)
class _RecordingKickStore extends KickChatStore {
  final List<(int, int)> timeouts = [];

  _RecordingKickStore()
    : super(
        channelService: FakeKickChannelService(),
        apiService: FakeKickApiService(),
        isProResolver: () => true,
        pusherFactory: ({required onEvent, required onStateChanged}) =>
            FakeKickPusherService(
              onEvent: onEvent,
              onStateChanged: onStateChanged,
            ),
      );

  @override
  Future<bool> timeoutUser(int userId, int durationMinutes) async {
    this.timeouts.add((userId, durationMinutes));
    return true;
  }
}

/// Same for YouTube (store path: youtube_chat_store_test)
class _RecordingYouTubeStore extends YouTubeChatStore {
  final List<(String, int?)> bans = [];

  _RecordingYouTubeStore()
    : super(
        authService: FakeYouTubeAuthService(),
        chatService: FakeYouTubeLiveChatService(),
        liveResolver: FakeYouTubeLiveResolver(),
        isProResolver: () => true,
      );

  @override
  Future<bool> banUser(String channelId, {int? durationSeconds}) async {
    this.bans.add((channelId, durationSeconds));
    return true;
  }
}

KickChatMessage _kickMessage() => KickChatMessage(
  id: 'k1',
  chatroomId: 42,
  content: 'hello',
  createdAt: DateTime.utc(2026, 11, 30, 12),
  sender: const KickChatSender(
    id: 7,
    username: 'Viewer7',
    slug: 'viewer7',
    identity: KickChatIdentity(color: '#FFAE76'),
  ),
);

YouTubeChatMessage _youTubeMessage() => YouTubeChatMessage(
  id: 'y1',
  snippet: YouTubeChatMessageSnippet(
    type: YouTubeChatMessageType.textMessage,
    publishedAt: DateTime.utc(2026, 11, 30),
    authorChannelId: 'UCviewer',
    displayMessage: 'hello',
    textMessageDetails: const YouTubeTextMessageDetails(messageText: 'hello'),
  ),
  authorDetails: const YouTubeChatAuthorDetails(
    channelId: 'UCviewer',
    displayName: 'Viewer Y',
  ),
);

void main() {
  late Directory tempDir;
  late HiveTestHarness harness;
  late _RecordingKickStore kick;
  late _RecordingYouTubeStore youTube;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('timeout_presets_sheets');
    harness = HiveTestHarness(tempDir);
    await harness.init();
    await Hive.openBox(HiveKeys.Settings.name);
    await Hive.openBox<KickAuth>(HiveKeys.KickAuth.name);
    await Hive.openBox<YouTubeAuth>(HiveKeys.YouTubeAuth.name);
    kick = _RecordingKickStore();
    youTube = _RecordingYouTubeStore();
    GetIt.instance
      ..registerSingleton<KickChatStore>(kick)
      ..registerSingleton<YouTubeChatStore>(youTube);
  });

  tearDown(() async {
    await GetIt.instance.reset();
    await kick.dispose();
    await youTube.dispose();
    await harness.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  Future<void> pumpSheet(WidgetTester tester, Widget sheet) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: sheet)),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> confirm(WidgetTester tester, String preset) async {
    /// The preset list scrolls past half the screen height
    await tester.ensureVisible(find.text(preset));
    await tester.pumpAndSettle();
    await tester.tap(find.text(preset));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Timeout'));
    await tester.pumpAndSettle();
  }

  Widget kickSheet() => KickModActionSheet(
    message: _kickMessage(),
    step: ModActionStep.timeout,
    onFailure: (_) {},
    onCopy: () {},
  );

  Widget youTubeSheet() => YouTubeModActionSheet(
    message: _youTubeMessage(),
    step: ModActionStep.timeout,
    onFailure: (_) {},
    onCopy: () {},
  );

  testWidgets('Kick: no saved presets = the eight it always had', (
    tester,
  ) async {
    await pumpSheet(tester, kickSheet());

    for (final seconds in kChatTimeoutPresetsDefault) {
      expect(find.text(formatChatTimeoutDuration(seconds)), findsOneWidget);
    }
    await confirm(tester, '1 week');
    expect(kick.timeouts.single, (7, 10080));
  });

  testWidgets('Kick: custom presets - partial minutes and over a week hide; '
      'the rest send whole minutes', (tester) async {
    await tester.runAsync(
      () => writeChatTimeoutPresets(const [30, 90, 120, 604800, 1209600]),
    );
    await pumpSheet(tester, kickSheet());

    expect(find.text('30 seconds'), findsNothing);
    expect(find.text('90 seconds'), findsNothing);
    expect(find.text('2 weeks'), findsNothing);
    expect(find.text('2 minutes'), findsOneWidget);
    expect(find.text('1 week'), findsOneWidget);

    await tester.tap(find.text('2 minutes'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Timeout Viewer7 for 2 minutes?'),
      findsOneWidget,
    );
    await tester.tap(find.text('Timeout'));
    await tester.pumpAndSettle();
    expect(kick.timeouts.single, (7, 2));
  });

  testWidgets('Kick: none of the presets fit - says why and where to change '
      'them, no empty sheet', (tester) async {
    await tester.runAsync(() => writeChatTimeoutPresets(const [30, 90]));
    await pumpSheet(tester, kickSheet());

    expect(find.byType(ChatTimeoutPresetsNone), findsOneWidget);
    expect(
      find.textContaining('None of your timeout presets work on Kick'),
      findsOneWidget,
    );
    expect(find.textContaining('Timeout presets'), findsOneWidget);
  });

  testWidgets('YouTube: no saved presets = the defaults up to 24 hours', (
    tester,
  ) async {
    await pumpSheet(tester, youTubeSheet());

    expect(find.text('1 minute'), findsOneWidget);
    expect(find.text('30 minutes'), findsOneWidget);
    expect(find.text('12 hours'), findsOneWidget);
    expect(find.text('24 hours'), findsOneWidget);
    expect(find.text('1 week'), findsNothing);
  });

  testWidgets('YouTube: custom presets send exact seconds; over 24 hours '
      'hides', (tester) async {
    await tester.runAsync(
      () => writeChatTimeoutPresets(const [90, 172800, 60]),
    );
    await pumpSheet(tester, youTubeSheet());

    expect(find.text('2 days'), findsNothing);
    final labels = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data)
        .where((d) => d == '90 seconds' || d == '1 minute')
        .toList();
    expect(labels, ['90 seconds', '1 minute'], reason: 'saved order');

    await confirm(tester, '90 seconds');
    expect(youTube.bans.single, ('UCviewer', 90));
  });

  testWidgets('YouTube: nothing within 24 hours - the hint', (tester) async {
    await tester.runAsync(() => writeChatTimeoutPresets(const [172800]));
    await pumpSheet(tester, youTubeSheet());

    expect(
      find.textContaining(
        'None of your timeout presets work on YouTube (up to 24 hours',
      ),
      findsOneWidget,
    );
  });
}
