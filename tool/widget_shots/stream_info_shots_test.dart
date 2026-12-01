import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obs_blade/models/enums/chat_type.dart';
import 'package:obs_blade/shared/general/base/sheet.dart';
import 'package:obs_blade/types/classes/chat/stream_info.dart';
import 'package:obs_blade/utils/stream_info/obs_chapter_port.dart';
import 'package:obs_blade/utils/stream_info/stream_info_backend.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/stream_info_sheet.dart';

import '../../test/chat/support/fake_stream_info.dart';
import 'support/shots_harness.dart';

/// D1 stream info sheet: Twitch (ready, live + recording, saving, a
/// refused save, a marker's two result lines, offline, a token from before
/// the bundle), Kick (ready, not granted), Combined tabs, signed out - each
/// at phone, 320 pt and tablet.
void main() {
  final harness = ShotsHarness();
  late FakeStreamInfoBackend twitch;
  late FakeStreamInfoBackend kick;
  late FakeObsChapterPort obs;

  const longTitle =
      'Any% speedrun attempts until we sub 30 - !discord !merch, then '
      'community games with chat, no spoilers please';

  setUpAll(ShotsHarness.loadFonts);
  setUp(() async {
    await harness.setUp();
    twitch = FakeStreamInfoBackend()
      ..loadAnswer = const StreamInfoSnapshot(
        title: longTitle,
        category: StreamCategory(id: '1', name: 'Celeste'),
        isLive: true,
        tags: ['English', 'Speedrun'],
        contentLabels: {},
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
            tags: ['english'],
          );
    obs = FakeObsChapterPort(ObsChapterState.ready);
  });
  tearDown(harness.tearDown);

  Widget sheet(List<ChatType> platforms, {ChatType? initial}) =>
      ShotsHarness.inSheet(
        () => StreamInfoSheet(
          platforms: platforms,
          initial: initial,
          backends: {ChatType.Twitch: twitch, ChatType.Kick: kick},
          obs: obs,
        ),
        height: BaseSheetHeight.tall,
      );

  Future<void> scrollToEnd(WidgetTester tester) async {
    await Scrollable.ensureVisible(
      tester.element(find.byKey(const Key('stream-info-marker'))),
      alignment: 1.0,
    );
    await tester.pumpAndSettle();
  }

  for (final (suffix, size) in [
    ('phone', kShotPhone),
    ('narrow', const Size(320, 568)),
    ('tablet', kShotTablet),
  ]) {
    testWidgets('twitch ready, $suffix', (tester) async {
      await harness.shot(
        tester,
        'stream_info_twitch_$suffix',
        sheet(const [ChatType.Twitch]),
        size: size,
      );
    });

    testWidgets('twitch marker results, $suffix', (tester) async {
      obs.answer = ObsChapterResult.unsupportedFormat;
      await harness.shot(
        tester,
        'stream_info_marker_base_$suffix',
        sheet(const [ChatType.Twitch]),
        size: size,
      );
      await tester.ensureVisible(find.byKey(const Key('stream-info-marker')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('stream-info-marker')));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile(
          '../../build/widget_shots/stream_info_marker_$suffix.png',
        ),
      );
    });

    testWidgets('twitch offline, not recording, $suffix', (tester) async {
      twitch.loadAnswer = const StreamInfoSnapshot(
        title: 'Offline title',
        isLive: false,
        tags: [],
        contentLabels: {},
        brandedContent: false,
      );
      obs.stateValue.value = ObsChapterState.notConnected;
      await harness.shot(
        tester,
        'stream_info_offline_base_$suffix',
        sheet(const [ChatType.Twitch]),
        size: size,
      );
      await scrollToEnd(tester);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile(
          '../../build/widget_shots/stream_info_offline_$suffix.png',
        ),
      );
    });

    testWidgets('twitch pre-bundle token, $suffix', (tester) async {
      twitch.accessState.value = StreamInfoAccess.missingScope;
      await harness.shot(
        tester,
        'stream_info_twitch_cta_$suffix',
        sheet(const [ChatType.Twitch]),
        size: size,
      );
    });

    testWidgets('kick not granted, $suffix', (tester) async {
      kick.accessState.value = StreamInfoAccess.scopeNotGranted;
      await harness.shot(
        tester,
        'stream_info_kick_not_granted_$suffix',
        sheet(const [ChatType.Kick]),
        size: size,
      );
    });

    testWidgets('combined tabs on kick, edited + search, $suffix', (
      tester,
    ) async {
      await harness.shot(
        tester,
        'stream_info_combined_base_$suffix',
        sheet(const [ChatType.Twitch, ChatType.Kick], initial: ChatType.Kick),
        size: size,
      );
      final search = find.descendant(
        of: find.byKey(const Key('stream-info-category-search')),
        matching: find.byType(TextField),
      );
      await tester.enterText(search.hitTestable(), 'just');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile(
          '../../build/widget_shots/stream_info_combined_search_$suffix.png',
        ),
      );
    });

    testWidgets('signed out, $suffix', (tester) async {
      twitch.signInAs(null);
      await harness.shot(
        tester,
        'stream_info_signed_out_$suffix',
        sheet(const [ChatType.Twitch]),
        size: size,
      );
    });
  }

  testWidgets('saving, then refused', (tester) async {
    await harness.shot(
      tester,
      'stream_info_saving_base',
      sheet(const [ChatType.Twitch]),
    );
    final title = find.descendant(
      of: find.byKey(const Key('stream-info-title')),
      matching: find.byType(TextField),
    );
    await tester.enterText(title, 'x' * 150);
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../../build/widget_shots/stream_info_too_long.png'),
    );
    await tester.enterText(title, 'Short title');
    await tester.pump();
    final gate = twitch.saveGate = Completer<void>();
    twitch.saveAnswer = const StreamToolException(
      StreamToolFailure.invalid,
      detail: 'The title contains a word that isn\'t allowed.',
    );
    await tester.tap(find.byKey(const Key('stream-info-save')));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../../build/widget_shots/stream_info_saving.png'),
    );
    gate.complete();
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../../build/widget_shots/stream_info_refused.png'),
    );
  });
}
