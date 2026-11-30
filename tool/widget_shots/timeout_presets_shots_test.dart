import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:obs_blade/models/enums/chat_type.dart';
import 'package:obs_blade/stores/views/kick_chat.dart';
import 'package:obs_blade/types/classes/kick/kick_chat_message.dart';
import 'package:obs_blade/utils/chat_timeout_presets.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/kick_mod_action_sheet.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/mod_action_sheet.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/native_chat_options_sheet.dart';

import '../../test/chat/support/fake_kick_services.dart';
import 'support/shots_harness.dart';

/// Timeout presets: the editor page (custom list with per-platform hints,
/// add preview, refused add) and a mod sheet's Timeout step reading the
/// custom list (Kick: hides what it can't send; none left = the hint).
void main() {
  final harness = ShotsHarness();

  const custom = [60, 90, 600, 3600, 172800, 1209600];

  setUpAll(ShotsHarness.loadFonts);
  setUp(() async {
    await harness.setUp();
    GetIt.instance.registerSingleton<KickChatStore>(
      KickChatStore(
        channelService: FakeKickChannelService(),
        apiService: FakeKickApiService(),
        isProResolver: () => true,
        pusherFactory: ({required onEvent, required onStateChanged}) =>
            FakeKickPusherService(
              onEvent: onEvent,
              onStateChanged: onStateChanged,
            ),
      ),
    );
  });
  tearDown(() async {
    await GetIt.instance.reset();
    await harness.tearDown();
  });

  Future<void> frames(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> capture(String name) => expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('../../build/widget_shots/$name.png'),
  );

  /// Options opened the way the chat bar does, then the page tapped
  Future<void> openEditor(WidgetTester tester, String name, Size size) async {
    await harness.shot(
      tester,
      '${name}_root',
      Builder(
        builder: (context) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (ModalRoute.of(context)?.isCurrent ?? false) {
              showNativeChatOptionsSheet(context, chatType: ChatType.Kick);
            }
          });
          return const ColoredBox(color: Color(0xFF3A3F55));
        },
      ),
      size: size,
    );
    await tester.ensureVisible(find.text('Timeout presets'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Timeout presets'));
    await frames(tester);
  }

  for (final (suffix, size) in [
    ('phone', kShotPhone),
    ('narrow', const Size(320, 640)),
    ('tablet', kShotTablet),
  ]) {
    testWidgets('editor, custom list, $suffix', (tester) async {
      await tester.runAsync(() => writeChatTimeoutPresets(custom));
      await openEditor(tester, 'timeout_editor_$suffix', size);
      await capture('timeout_editor_$suffix');

      /// The add preview names where a new one won't show
      await tester.ensureVisible(find.text('Seconds'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Seconds'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('timeout-presets-amount')),
        '45',
      );
      await frames(tester);
      await tester.ensureVisible(find.text('Add'));
      await frames(tester);
      await capture('timeout_editor_${suffix}_add');
    });

    testWidgets('Kick timeout step, custom list, $suffix', (tester) async {
      await tester.runAsync(() => writeChatTimeoutPresets(custom));
      await harness.shot(
        tester,
        'timeout_kick_sheet_$suffix',
        ShotsHarness.inSheet(
          () => KickModActionSheet(
            message: KickChatMessage(
              id: 'k1',
              content: 'hello',
              createdAt: DateTime.utc(2026, 11, 30, 12),
              sender: const KickChatSender(id: 7, username: 'Viewer7'),
            ),
            step: ModActionStep.timeout,
            onFailure: (_) {},
            onCopy: () {},
          ),
        ),
        size: size,
      );
    });
  }

  testWidgets('editor, refused add', (tester) async {
    await openEditor(tester, 'timeout_editor_refused', kShotPhone);
    await tester.enterText(
      find.byKey(const Key('timeout-presets-amount')),
      '10',
    );
    await tester.ensureVisible(find.text('Add'));
    await tester.tap(find.text('Add'));
    await frames(tester);
    await capture('timeout_editor_refused');
  });

  testWidgets('Kick timeout step, nothing fits', (tester) async {
    await tester.runAsync(() => writeChatTimeoutPresets(const [30, 90]));
    await harness.shot(
      tester,
      'timeout_kick_sheet_none',
      ShotsHarness.inSheet(
        () => KickModActionSheet(
          message: KickChatMessage(
            id: 'k1',
            content: 'hello',
            createdAt: DateTime.utc(2026, 11, 30, 12),
            sender: const KickChatSender(id: 7, username: 'Viewer7'),
          ),
          step: ModActionStep.timeout,
          onFailure: (_) {},
          onCopy: () {},
        ),
      ),
    );
  });
}
