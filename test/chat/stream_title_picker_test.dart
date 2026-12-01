import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:obs_blade/models/enums/chat_type.dart';
import 'package:obs_blade/shared/design/design.dart';
import 'package:obs_blade/types/classes/chat/stream_info.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/utils/stream_info/stream_info_backend.dart';
import 'package:obs_blade/utils/stream_info/stream_title_history.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/stream_info_sheet.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/stream_title_picker.dart';

import '../persistence/support/hive_test_harness.dart';
import 'support/fake_stream_info.dart';

Widget wrap(Widget child) => MaterialApp(
  theme: ThemeData(
    extensions: const [AppStatusColors.standard, AppTextColors.standard],
  ),
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  late Directory tempDir;
  late HiveTestHarness harness;
  late FakeStreamInfoBackend twitch;
  late FakeStreamInfoBackend youTube;

  final long = 'A' * 141;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('stream_title_picker');
    harness = HiveTestHarness(tempDir);
    await harness.init();
    await Hive.openBox(HiveKeys.Settings.name);
    twitch = FakeStreamInfoBackend();
    youTube =
        FakeStreamInfoBackend(
            platform: ChatType.YouTube,
            session: 'UCown',
            titleMaxLength: 100,
            readsWithoutScope: false,
          )
          ..loadAnswer = const StreamInfoSnapshot(
            title: 'Morning stream',
            isLive: true,
            tags: [],
            description: '',
            category: StreamCategory(id: '20', name: 'Gaming'),
          );
  });

  tearDown(() async {
    await harness.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  /// Writes made by taps sit on the fake-async clock - close Hive inside
  /// the test zone, or the tearDown's close waits on them forever
  Future<void> closeHiveInZone(WidgetTester tester) async {
    var closed = false;
    unawaited(harness.close().then((_) => closed = true));
    for (var i = 0; i < 150 && !closed; i++) {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    await tester.pump();
    expect(closed, isTrue);
  }

  Future<void> seed(
    WidgetTester tester, {
    List<String> recent = const [],
    List<String> starred = const [],
  }) => tester.runAsync(() async {
    final history = StreamTitleHistory();
    for (final title in recent.reversed) {
      await history.record(title);
    }
    for (final title in starred.reversed) {
      await history.star(title);
    }
  });

  Future<void> pumpSheet(
    WidgetTester tester, {
    List<ChatType> platforms = const [ChatType.Twitch],
  }) async {
    tester.view.physicalSize = const Size(390, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      wrap(
        StreamInfoSheet(
          platforms: platforms,
          backends: {ChatType.Twitch: twitch, ChatType.YouTube: youTube},
          obs: FakeObsChapterPort(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder toggle() => find.byKey(const Key('stream-title-picker-toggle'));

  Future<void> open(WidgetTester tester) async {
    await tester.tap(toggle());
    await tester.pumpAndSettle();
  }

  Finder inRow(String row, String part) => find.descendant(
    of: find.byKey(Key(row)),
    matching: find.byKey(Key(part)),
  );

  String titleField(WidgetTester tester) => tester
      .widget<TextField>(
        find.descendant(
          of: find.byKey(const Key('stream-info-title')),
          matching: find.byType(TextField),
        ),
      )
      .controller!
      .text;

  testWidgets('nothing saved yet: the empty state', (tester) async {
    await pumpSheet(tester);
    expect(find.byKey(const Key('stream-title-list')), findsNothing);
    await open(tester);
    expect(find.textContaining('No titles yet'), findsOneWidget);

    await open(tester);
    expect(find.byKey(const Key('stream-title-list')), findsNothing);
    await closeHiveInZone(tester);
  });

  testWidgets('a tap fills the draft like typing (Save enables, nothing '
      'saved yet) and closes the list; Save records it on top', (tester) async {
    await seed(tester, recent: ['Old title', 'Older title']);
    await pumpSheet(tester);
    await open(tester);
    expect(find.text('Starred'), findsNothing);
    expect(find.text('Old title'), findsOneWidget);

    await tester.tap(inRow('stream-title-recent-1', 'stream-title-fill'));
    await tester.pumpAndSettle();
    expect(titleField(tester), 'Older title');
    expect(twitch.saves, isEmpty);
    expect(find.byKey(const Key('stream-title-list')), findsNothing);
    expect(find.byKey(const Key('stream-info-discard')), findsOneWidget);

    await tester.tap(find.byKey(const Key('stream-info-save')));
    await tester.pumpAndSettle();
    expect(twitch.saves.single.title, 'Older title');
    expect(StreamTitleHistory().read().recent, ['Older title', 'Old title']);

    /// The title in the field is marked
    await open(tester);
    expect(
      find.descendant(
        of: find.byKey(const Key('stream-title-recent-0')),
        matching: find.byIcon(CupertinoIcons.checkmark_alt),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('stream-title-recent-1')),
        matching: find.byIcon(CupertinoIcons.checkmark_alt),
      ),
      findsNothing,
    );
    await closeHiveInZone(tester);
  });

  testWidgets('a title over the platform\'s limit is dimmed with the '
      'reason and not filled; star and remove still work', (tester) async {
    await seed(tester, recent: [long, 'Fits']);
    await pumpSheet(tester);
    await open(tester);
    expect(
      find.descendant(
        of: find.byKey(const Key('stream-title-recent-0')),
        matching: find.text('Twitch titles are up to 140 characters'),
      ),
      findsOneWidget,
    );
    await tester.tap(
      inRow('stream-title-recent-0', 'stream-title-fill'),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();
    expect(titleField(tester), 'Speedrun night');
    expect(find.byKey(const Key('stream-title-list')), findsOneWidget);

    await tester.tap(inRow('stream-title-recent-0', 'stream-title-star'));
    await tester.pumpAndSettle();
    expect(StreamTitleHistory().read().starred, [long]);
    await tester.tap(inRow('stream-title-recent-0', 'stream-title-remove'));
    await tester.pumpAndSettle();
    expect(StreamTitleHistory().read().recent, [long]);
    expect(find.text('Fits'), findsNothing);
    await closeHiveInZone(tester);
  });

  testWidgets('YouTube: its 100-character limit decides, not Twitch\'s', (
    tester,
  ) async {
    await seed(tester, recent: ['B' * 120]);
    await pumpSheet(tester, platforms: const [ChatType.YouTube]);
    await open(tester);
    expect(
      find.text('YouTube titles are up to 100 characters'),
      findsOneWidget,
    );
    await closeHiveInZone(tester);
  });

  testWidgets('star moves a recent title to Starred (shown once); unstar '
      'brings it back; remove takes it off', (tester) async {
    await seed(tester, recent: ['One', 'Two']);
    await pumpSheet(tester);
    await open(tester);

    await tester.tap(inRow('stream-title-recent-1', 'stream-title-star'));
    await tester.pumpAndSettle();
    expect(find.text('Starred'), findsOneWidget);
    expect(find.text('Two'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('stream-title-starred-0')),
        matching: find.text('Two'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('stream-title-starred-0')),
        matching: find.byKey(const Key('stream-title-remove')),
      ),
      findsNothing,
      reason: 'a starred row unstars, it isn\'t removed',
    );

    await tester.tap(inRow('stream-title-starred-0', 'stream-title-star'));
    await tester.pumpAndSettle();
    expect(find.text('Starred'), findsNothing);
    expect(find.byKey(const Key('stream-title-recent-1')), findsOneWidget);

    await tester.tap(inRow('stream-title-recent-0', 'stream-title-remove'));
    await tester.pumpAndSettle();
    expect(find.text('One'), findsNothing);
    expect(StreamTitleHistory().read().recent, ['Two']);
    await closeHiveInZone(tester);
  });

  testWidgets('a full starred list refuses the next star and says why', (
    tester,
  ) async {
    await seed(
      tester,
      recent: ['New one'],
      starred: [for (var i = 0; i < kStreamTitleStarredMax; i++) 'S$i'],
    );
    await pumpSheet(tester);
    await open(tester);
    await tester.ensureVisible(find.byKey(const Key('stream-title-recent-0')));
    await tester.tap(inRow('stream-title-recent-0', 'stream-title-star'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Up to 20 starred titles'), findsOneWidget);
    expect(StreamTitleHistory().read().starred, isNot(contains('New one')));
    await closeHiveInZone(tester);
  });

  testWidgets('read-only (token before the bundle) and while saving: no '
      'picker', (tester) async {
    await seed(tester, recent: ['Old title']);
    twitch.accessState.value = StreamInfoAccess.missingScope;
    await pumpSheet(tester);
    expect(find.text('Title'), findsOneWidget);
    expect(toggle(), findsNothing);

    twitch.signInAs('user-1');
    await tester.pumpAndSettle();
    expect(toggle(), findsOneWidget);
    await open(tester);
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('stream-info-title')),
        matching: find.byType(TextField),
      ),
      'Typed',
    );
    await tester.pump();
    final gate = twitch.saveGate = Completer<void>();
    await tester.tap(find.byKey(const Key('stream-info-save')));
    await tester.pump();
    expect(toggle(), findsNothing);
    expect(find.byKey(const Key('stream-title-list')), findsNothing);
    gate.complete();
    await tester.pumpAndSettle();
    expect(toggle(), findsOneWidget);
    await closeHiveInZone(tester);
  });

  testWidgets('standalone (F5 drops it next to its own field): the given '
      'rule decides, the pick goes to onPick, the list follows a write '
      'made elsewhere', (tester) async {
    await seed(tester, recent: ['Has <tag>', 'Plain']);
    final picked = <String>[];
    await tester.pumpWidget(
      wrap(
        StreamTitlePicker(
          field: const TextField(key: Key('own-field')),
          current: 'Plain',
          problemOf: (title) => title.contains('<')
              ? 'YouTube titles can\'t contain < or >'
              : null,
          onPick: picked.add,
        ),
      ),
    );
    await open(tester);
    expect(find.text('YouTube titles can\'t contain < or >'), findsOneWidget);
    await tester.tap(
      inRow('stream-title-recent-0', 'stream-title-fill'),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();
    expect(picked, isEmpty);

    /// Another tab saved a title meanwhile
    StreamTitleHistory().record('From another tab');
    await tester.pumpAndSettle();
    expect(find.text('From another tab'), findsOneWidget);

    await tester.tap(inRow('stream-title-recent-2', 'stream-title-fill'));
    await tester.pumpAndSettle();
    expect(picked, ['Plain']);
    expect(find.byKey(const Key('stream-title-list')), findsNothing);
    await closeHiveInZone(tester);
  });
}
