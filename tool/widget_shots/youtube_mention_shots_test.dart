import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:obs_blade/shared/dialogs/confirmation.dart';
import 'package:obs_blade/stores/views/chat_history.dart';
import 'package:obs_blade/stores/views/youtube_chat.dart';
import 'package:obs_blade/utils/modal_handler.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/youtube_mod_action_sheet.dart';

import '../../test/chat/support/fake_youtube_services.dart';
import '../../test/chat/youtube_chat_message_row_test.dart' show ytMessage;
import 'support/shots_harness.dart';

/// The YouTube message sheet with Mention (YouTube has no replies - a
/// plain `@handle` mention), and combined chat's "Discard draft?" ask.
void main() {
  final harness = ShotsHarness();

  setUpAll(ShotsHarness.loadFonts);
  setUp(() async {
    await harness.setUp();
    GetIt.instance
      ..registerSingleton<ChatHistoryStore>(ChatHistoryStore())
      ..registerSingleton<YouTubeChatStore>(
        YouTubeChatStore(
          authService: FakeYouTubeAuthService(),
          chatService: FakeYouTubeLiveChatService(),
          isProResolver: () => true,
        ),
      );
  });
  tearDown(() async {
    await GetIt.instance.reset();
    await harness.tearDown();
  });

  Widget sheet(String authorName) => Builder(
    builder: (context) => YouTubeModActionSheet(
      message: ytMessage(
        'm1',
        author: 'UCfan',
        authorName: authorName,
        text: 'We just witnessed someone either purchase PVE or uninstall',
      ),
      hostContext: context,
      onCopy: () {},
      onMention: authorName.startsWith('@') ? () {} : null,
      onFailure: (_) {},
    ),
  );

  testWidgets('mod sheet with Mention', (tester) async {
    await harness.shot(
      tester,
      'youtube_mention_sheet',
      ShotsHarness.inSheet(() => sheet('@Team_Snoopy_273')),
    );
    await harness.shot(
      tester,
      'youtube_mention_sheet_narrow',
      ShotsHarness.inSheet(() => sheet('@a_really_long_handle_name_30c')),
      size: const Size(320, 640),
    );
    await harness.shot(
      tester,
      'youtube_mention_sheet_tablet',
      ShotsHarness.inSheet(() => sheet('@Team_Snoopy_273')),
      size: kShotTablet,
    );
  });

  testWidgets('plain display name: no Mention row', (tester) async {
    await harness.shot(
      tester,
      'youtube_mention_sheet_plain_name',
      ShotsHarness.inSheet(() => sheet('Big Spender')),
    );
  });

  testWidgets('combined: discard draft ask', (tester) async {
    /// Same copy as mentionYouTubeInCombinedInput (a draft for Kick)
    await harness.shot(
      tester,
      'youtube_mention_discard_draft',
      Builder(
        builder: (context) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (ModalRoute.of(context)?.isCurrent ?? false) {
              ModalHandler.showBaseDialog(
                context: context,
                dialogWidget: ConfirmationDialog(
                  title: 'Discard draft?',
                  body:
                      'Mentioning @Team_Snoopy_273 switches the input to YouTube. Your message for Kick will be discarded.',
                  okText: 'Discard and switch',
                  noText: 'Cancel',
                  isYesDestructive: true,
                  onOk: (_) {},
                ),
              );
            }
          });
          return const ColoredBox(color: Color(0xFF3A3F55));
        },
      ),
    );
  });
}
