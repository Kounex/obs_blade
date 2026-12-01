import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obs_blade/models/enums/chat_type.dart';
import 'package:obs_blade/shared/general/base/sheet.dart';
import 'package:obs_blade/types/classes/chat/stream_info.dart';
import 'package:obs_blade/utils/stream_info/stream_info_backend.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/stream_info_sheet.dart';

import '../../test/chat/support/fake_stream_info.dart';
import 'support/shots_harness.dart';

/// F2 stream info fields: Twitch tags (edited, a refused tag), content
/// labels + branded content, a pre-bundle token's read-only view; Kick
/// tags (known and unknown) - each at 375x667, 320 pt and tablet.
void main() {
  final harness = ShotsHarness();
  late FakeStreamInfoBackend twitch;
  late FakeStreamInfoBackend kick;
  late FakeObsChapterPort obs;

  setUpAll(ShotsHarness.loadFonts);
  setUp(() async {
    await harness.setUp();
    twitch = FakeStreamInfoBackend()
      ..loadAnswer = const StreamInfoSnapshot(
        title: 'Any% attempts until sub 30, then community games',
        category: StreamCategory(id: '1', name: 'Celeste'),
        isLive: true,
        tags: ['English', 'Speedrun', 'Celeste', 'NoBackseating', '日本語'],
        contentLabels: {'ProfanityVulgarity', 'MatureGame'},
        brandedContent: false,
      );
    kick =
        FakeStreamInfoBackend(
            platform: ChatType.Kick,
            session: '9001',
            titleMaxLength: null,
            readsWithoutScope: false,
          )
          ..loadAnswer = const StreamInfoSnapshot(
            title: 'Chill Sunday',
            category: StreamCategory(id: '15', name: 'Just Chatting'),
            isLive: false,
            tags: ['english', 'chill vibes', 'irl'],
          );
    obs = FakeObsChapterPort();
  });
  tearDown(harness.tearDown);

  Widget sheet(List<ChatType> platforms) => ShotsHarness.inSheet(
    () => StreamInfoSheet(
      platforms: platforms,
      backends: {ChatType.Twitch: twitch, ChatType.Kick: kick},
      obs: obs,
    ),
    height: BaseSheetHeight.tall,
  );

  Finder tagInput() => find.descendant(
    of: find.byKey(const Key('stream-tags-input')),
    matching: find.byType(TextField),
  );

  /// Scrolls [key] to the middle of the sheet (the top is under the
  /// pinned header)
  Future<void> show(WidgetTester tester, String key) async {
    await Scrollable.ensureVisible(
      tester.element(find.byKey(Key(key))),
      alignment: 0.5,
    );
    await tester.pumpAndSettle();
  }

  Future<void> snap(String name) => expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('../../build/widget_shots/$name.png'),
  );

  for (final (suffix, size) in [
    ('phone', const Size(375, 667)),
    ('narrow', const Size(320, 568)),
    ('tablet', kShotTablet),
  ]) {
    testWidgets('twitch tags edited + refused, $suffix', (tester) async {
      await harness.shot(
        tester,
        'stream_info_fields_twitch_base_$suffix',
        sheet(const [ChatType.Twitch]),
        size: size,
      );
      await show(tester, 'stream-tags-input');
      await snap('stream_info_fields_tags_$suffix');

      await show(tester, 'stream-tag-Celeste');
      await tester.tap(find.byKey(const Key('stream-tag-Celeste')));
      await tester.pumpAndSettle();
      await tester.enterText(tagInput(), 'any percent');
      await tester.tap(find.byKey(const Key('stream-tags-add')));
      await tester.pumpAndSettle();
      await show(tester, 'stream-tags-problem');
      await snap('stream_info_fields_tag_refused_$suffix');
    });

    testWidgets('twitch labels + branded, $suffix', (tester) async {
      await harness.shot(
        tester,
        'stream_info_fields_labels_base_$suffix',
        sheet(const [ChatType.Twitch]),
        size: size,
      );
      await show(tester, 'stream-info-labels-summary');
      await snap('stream_info_fields_labels_collapsed_$suffix');
      await tester.tap(find.byKey(const Key('stream-info-labels-summary')));
      await tester.pumpAndSettle();
      await show(tester, 'stream-info-label-DrugsIntoxication');
      await snap('stream_info_fields_labels_$suffix');
      await show(tester, 'stream-info-label-Gambling');
      await tester.tap(find.byKey(const Key('stream-info-label-Gambling')));
      await tester.pumpAndSettle();
      await show(tester, 'stream-info-labels-summary');
      await tester.tap(find.byKey(const Key('stream-info-labels-summary')));
      await tester.pumpAndSettle();
      await show(tester, 'stream-info-labels-summary');
      await snap('stream_info_fields_labels_not_saved_$suffix');
      await show(tester, 'stream-info-save');
      await snap('stream_info_fields_branded_save_$suffix');
    });

    testWidgets('twitch saving (locked), refused typed tag on Save, $suffix', (
      tester,
    ) async {
      await harness.shot(
        tester,
        'stream_info_fields_saving_base_$suffix',
        sheet(const [ChatType.Twitch]),
        size: size,
      );
      await show(tester, 'stream-tags-input');
      await tester.enterText(tagInput(), 'any%');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await show(tester, 'stream-info-save');
      await tester.tap(find.byKey(const Key('stream-info-save')));
      await tester.pumpAndSettle();
      await snap('stream_info_fields_pending_refused_$suffix');

      await tester.enterText(tagInput(), 'Chill');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      final gate = twitch.saveGate = Completer<void>();
      await show(tester, 'stream-info-save');
      await tester.tap(find.byKey(const Key('stream-info-save')));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      /// The spinner never settles
      unawaited(
        Scrollable.ensureVisible(
          tester.element(find.byKey(const Key('stream-info-branded'))),
          alignment: 0.5,
        ),
      );
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await snap('stream_info_fields_saving_$suffix');
      gate.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('twitch read-only (pre-bundle token), $suffix', (tester) async {
      twitch.accessState.value = StreamInfoAccess.missingScope;
      await harness.shot(
        tester,
        'stream_info_fields_readonly_base_$suffix',
        sheet(const [ChatType.Twitch]),
        size: size,
      );
      await show(tester, 'stream-tag-English');
      await snap('stream_info_fields_readonly_$suffix');
      await show(tester, 'stream-info-labels-summary');
      await tester.tap(find.byKey(const Key('stream-info-labels-summary')));
      await tester.pumpAndSettle();
      await show(tester, 'stream-info-branded');
      await snap('stream_info_fields_readonly_labels_$suffix');
    });

    testWidgets('kick tags, $suffix', (tester) async {
      await harness.shot(
        tester,
        'stream_info_fields_kick_base_$suffix',
        sheet(const [ChatType.Kick]),
        size: size,
      );
      await show(tester, 'stream-tags-input');
      await snap('stream_info_fields_kick_tags_$suffix');
    });

    testWidgets('kick tags unknown, $suffix', (tester) async {
      kick.loadAnswer = const StreamInfoSnapshot(
        title: 'Chill Sunday',
        category: StreamCategory(id: '15', name: 'Just Chatting'),
      );
      await harness.shot(
        tester,
        'stream_info_fields_kick_unknown_base_$suffix',
        sheet(const [ChatType.Kick]),
        size: size,
      );
      await show(tester, 'stream-tags-input');
      await snap('stream_info_fields_kick_unknown_$suffix');
    });
  }
}
