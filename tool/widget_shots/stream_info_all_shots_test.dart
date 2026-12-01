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

/// F5: the stream info sheet's "All" tab (Combined with Twitch, Kick and
/// YouTube as own sources) - same title, different titles with a platform
/// still loading, platforms that can't take it, and the result lines after
/// a save one platform refused. 375 x 667, 320 pt, tablet.
void main() {
  final harness = ShotsHarness();
  late FakeStreamInfoBackend twitch;
  late FakeStreamInfoBackend kick;
  late FakeStreamInfoBackend youTube;

  setUpAll(ShotsHarness.loadFonts);
  setUp(() async {
    await harness.setUp();
    twitch = FakeStreamInfoBackend()
      ..loadAnswer = const StreamInfoSnapshot(
        title: 'Chill Sunday - !discord',
        category: StreamCategory(id: '1', name: 'Celeste'),
        isLive: true,
        tags: ['English'],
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
            title: 'Chill Sunday - !discord',
            category: StreamCategory(id: '15', name: 'Just Chatting'),
            isLive: true,
            tags: ['chill'],
          );
    youTube =
        FakeStreamInfoBackend(
            platform: ChatType.YouTube,
            session: 'UCown',
            titleMaxLength: 100,
            readsWithoutScope: false,
          )
          ..loadAnswer = const StreamInfoSnapshot(
            title: 'Chill Sunday - !discord',
            isLive: true,
            tags: [],
            description: '',
            category: StreamCategory(id: '20', name: 'Gaming'),
          );
  });
  tearDown(harness.tearDown);

  Widget sheet() => ShotsHarness.inSheet(
    () => StreamInfoSheet(
      platforms: const [ChatType.Twitch, ChatType.Kick, ChatType.YouTube],
      backends: {
        ChatType.Twitch: twitch,
        ChatType.Kick: kick,
        ChatType.YouTube: youTube,
      },
      obs: FakeObsChapterPort(),

      /// A save records the title - a box write on the fake-async clock
      /// would hang the harness's Hive close
      titleHistory: RecordingTitleHistory(),
    ),
    height: BaseSheetHeight.tall,
  );

  Finder titleField() => find.descendant(
    of: find.byKey(const Key('stream-info-all-title')),
    matching: find.byType(TextField),
  );

  Future<void> frames(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> snap(WidgetTester tester, String name, {String? show}) async {
    if (show != null) {
      await Scrollable.ensureVisible(
        tester.element(find.byKey(Key(show))),
        alignment: 0.5,
      );
      await frames(tester);
    }
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../../build/widget_shots/$name.png'),
    );
  }

  for (final (suffix, size) in [
    ('phone', const Size(375, 667)),
    ('narrow', const Size(320, 568)),
    ('tablet', kShotTablet),
  ]) {
    testWidgets('same title, $suffix', (tester) async {
      await harness.shot(tester, 'all_same_$suffix', sheet(), size: size);
      await tester.enterText(titleField(), 'Chill Sunday - ranked later');
      await frames(tester);
      await snap(
        tester,
        'all_same_typed_$suffix',
        show: 'stream-info-all-save',
      );
    });

    testWidgets('different titles, Kick loading, $suffix', (tester) async {
      twitch.loadAnswer = const StreamInfoSnapshot(
        title: 'Any% speedrun attempts until we sub 30 - !discord !merch',
        isLive: true,
      );
      kick.loadGate = Completer<void>();
      youTube.loadAnswer = const StreamInfoSnapshot(
        title: 'Morning stream',
        isLive: true,
        tags: [],
        description: '',
      );
      await harness.shot(tester, 'all_differ_$suffix', sheet(), size: size);
      await snap(
        tester,
        'all_differ_rows_$suffix',
        show: 'stream-info-all-row-YouTube',
      );
    });

    testWidgets('can\'t: pre-bundle Twitch, Kick signed out, over YouTube\'s '
        'limit, $suffix', (tester) async {
      twitch.accessState.value = StreamInfoAccess.missingScope;
      kick.signInAs(null);
      await harness.shot(tester, 'all_cant_$suffix', sheet(), size: size);
      await tester.enterText(
        titleField(),
        'Chill Sunday - ranked grind until diamond, then community games '
        'with chat and a giveaway',
      );
      await frames(tester);
      await snap(
        tester,
        'all_cant_over_$suffix',
        show: 'stream-info-all-row-Kick',
      );
    });

    testWidgets('saved, Kick refused, YouTube not live, $suffix', (
      tester,
    ) async {
      kick.saveAnswer = const StreamToolException(
        StreamToolFailure.rateLimited,
      );
      youTube.loadAnswer = const StreamToolException(StreamToolFailure.notLive);
      await harness.shot(tester, 'all_base_$suffix', sheet(), size: size);
      await tester.enterText(titleField(), 'Ranked grind - !discord');
      await frames(tester);
      await Scrollable.ensureVisible(
        tester.element(find.byKey(const Key('stream-info-all-save'))),
        alignment: 0.5,
      );
      await frames(tester);
      await tester.tap(find.byKey(const Key('stream-info-all-save')));
      await frames(tester);
      await snap(
        tester,
        'all_results_$suffix',
        show: 'stream-info-all-result-Kick',
      );
    });
  }
}
