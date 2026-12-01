import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obs_blade/models/enums/chat_type.dart';
import 'package:obs_blade/shared/design/design.dart';
import 'package:obs_blade/types/classes/chat/stream_info.dart';
import 'package:obs_blade/utils/stream_info/stream_info_backend.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/stream_info_sheet.dart';

import 'support/fake_stream_info.dart';

Widget wrap(Widget child) => MaterialApp(
  theme: ThemeData(
    extensions: const [AppStatusColors.standard, AppTextColors.standard],
  ),
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

/// F5: the stream info sheet's "All" tab (Combined with several own
/// sources) - one title saved on every platform that can take it.
void main() {
  late FakeStreamInfoBackend twitch;
  late FakeStreamInfoBackend kick;
  late FakeStreamInfoBackend youTube;
  late RecordingTitleHistory history;

  setUp(() {
    history = RecordingTitleHistory();
    twitch = FakeStreamInfoBackend()
      ..loadAnswer = const StreamInfoSnapshot(
        title: 'Speedrun night',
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
            title: 'Speedrun night',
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
            title: 'Speedrun night',
            isLive: true,
            tags: [],
            description: '',
            category: StreamCategory(id: '20', name: 'Gaming'),
          );
  });

  Future<void> pumpSheet(
    WidgetTester tester, {
    List<ChatType> platforms = const [
      ChatType.Twitch,
      ChatType.Kick,
      ChatType.YouTube,
    ],
    ChatType? initial,
  }) async {
    tester.view.physicalSize = const Size(390, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      wrap(
        StreamInfoSheet(
          platforms: platforms,
          initial: initial,
          backends: {
            ChatType.Twitch: twitch,
            ChatType.Kick: kick,
            ChatType.YouTube: youTube,
          },
          obs: FakeObsChapterPort(),
          titleHistory: history,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder field(String key) => find.descendant(
    of: find.byKey(Key(key)),
    matching: find.byType(TextField),
  );

  String text(WidgetTester tester, String key) =>
      tester.widget<TextField>(field(key)).controller!.text;

  String status(WidgetTester tester, ChatType platform) => tester
      .widget<Text>(find.byKey(Key('stream-info-all-status-${platform.name}')))
      .data!;

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> tab(WidgetTester tester, String name) =>
      tap(tester, find.byKey(Key('stream-info-tab-$name')));

  bool saveEnabled(WidgetTester tester) =>
      tester
          .widget<Pressable>(
            find.descendant(
              of: find.byKey(const Key('stream-info-all-save')),
              matching: find.byType(Pressable),
            ),
          )
          .onTap !=
      null;

  testWidgets('several platforms open on "All" (first tab); a platform '
      'named opens its tab; one platform has no "All"', (tester) async {
    await pumpSheet(tester);
    expect(find.byKey(const Key('stream-info-tab-Combined')), findsOneWidget);
    expect(find.text('All'), findsOneWidget);
    expect(
      tester.getTopLeft(find.byKey(const Key('stream-info-tab-Combined'))).dx,
      lessThan(
        tester.getTopLeft(find.byKey(const Key('stream-info-tab-Twitch'))).dx,
      ),
    );
    expect(find.byKey(const Key('stream-info-all-title')), findsOneWidget);
    expect(find.byKey(const Key('stream-info-title')), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await pumpSheet(tester, initial: ChatType.Kick);
    expect(find.byKey(const Key('stream-info-all-title')), findsNothing);
    expect(text(tester, 'stream-info-title'), 'Speedrun night');

    await tester.pumpWidget(const SizedBox());
    await pumpSheet(tester, platforms: const [ChatType.Twitch]);
    expect(find.byKey(const Key('stream-info-tab-Combined')), findsNothing);
    expect(find.byKey(const Key('stream-info-all-title')), findsNothing);
  });

  testWidgets('same title everywhere: prefilled, every row has it, Save '
      'off until it changes', (tester) async {
    await pumpSheet(tester);
    expect(text(tester, 'stream-info-all-title'), 'Speedrun night');
    expect(
      find.byKey(const Key('stream-info-all-current-Twitch')),
      findsNothing,
    );
    for (final platform in [ChatType.Twitch, ChatType.Kick, ChatType.YouTube]) {
      expect(status(tester, platform), 'Has this title');
    }
    expect(saveEnabled(tester), isFalse);

    await tester.enterText(field('stream-info-all-title'), 'New title');
    await tester.pump();
    expect(status(tester, ChatType.Kick), 'Will be saved');
    expect(saveEnabled(tester), isTrue);
  });

  testWidgets('different titles: empty field, each platform\'s title '
      'listed; a tap fills the field', (tester) async {
    kick.loadAnswer = const StreamInfoSnapshot(title: 'Kick title');
    await pumpSheet(tester);
    expect(text(tester, 'stream-info-all-title'), '');
    expect(find.byKey(const Key('stream-info-all-problem')), findsNothing);
    expect(saveEnabled(tester), isFalse);
    expect(find.text('Kick title'), findsOneWidget);
    expect(find.text('Speedrun night'), findsNWidgets(2));

    await tap(tester, find.byKey(const Key('stream-info-all-current-Kick')));
    expect(text(tester, 'stream-info-all-title'), 'Kick title');
    expect(status(tester, ChatType.Kick), 'Has this title');
    expect(status(tester, ChatType.Twitch), 'Will be saved');
    expect(kick.saves, isEmpty, reason: 'filled, not saved');
  });

  testWidgets('the strictest limit and rules: YouTube\'s 100 and its < >; '
      'without YouTube, Twitch\'s 140', (tester) async {
    await pumpSheet(tester);
    expect(find.text('14 / 100'), findsOneWidget);
    await tester.enterText(field('stream-info-all-title'), 'A' * 101);
    await tester.pump();
    expect(
      find.text('YouTube titles are up to 100 characters'),
      findsOneWidget,
    );
    expect(saveEnabled(tester), isFalse);

    await tester.enterText(field('stream-info-all-title'), 'I <3 chat');
    await tester.pump();
    expect(find.text('YouTube titles can\'t contain < or >'), findsOneWidget);
    expect(saveEnabled(tester), isFalse);

    await tester.pumpWidget(const SizedBox());
    await pumpSheet(tester, platforms: const [ChatType.Twitch, ChatType.Kick]);
    expect(find.text('14 / 140'), findsOneWidget);
    await tester.enterText(field('stream-info-all-title'), 'I <3 chat');
    await tester.pump();
    expect(saveEnabled(tester), isTrue);
  });

  testWidgets('save goes to the ready platforms only; a result line each; '
      'the platform tab shows the new title', (tester) async {
    youTube.loadAnswer = const StreamToolException(StreamToolFailure.notLive);
    await pumpSheet(tester);
    expect(status(tester, ChatType.YouTube), contains('Not live on YouTube'));
    expect(find.text('14 / 140'), findsOneWidget, reason: 'YouTube left out');

    await tester.enterText(field('stream-info-all-title'), 'One for all');
    await tester.pump();
    final gate = twitch.saveGate = Completer<void>();
    await tester.ensureVisible(find.byKey(const Key('stream-info-all-save')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('stream-info-all-save')));
    await tester.pump();

    /// Twitch's spinner runs, the others are back already
    expect(status(tester, ChatType.Twitch), 'Saving…');
    gate.complete();
    await tester.pumpAndSettle();

    expect(twitch.saves.single.title, 'One for all');
    expect(kick.saves.single.title, 'One for all');
    expect(youTube.saves, isEmpty);
    expect(find.text('Saved on Twitch'), findsOneWidget);
    expect(find.text('Saved on Kick'), findsOneWidget);
    expect(
      find.byKey(const Key('stream-info-all-result-YouTube')),
      findsNothing,
    );
    expect(history.recorded, ['One for all', 'One for all']);

    await tab(tester, 'Twitch');
    expect(text(tester, 'stream-info-title'), 'One for all');
    expect(find.byKey(const Key('stream-info-saved')), findsOneWidget);
    await tab(tester, 'Kick');
    expect(text(tester, 'stream-info-title'), 'One for all');
  });

  testWidgets('partial failure: the refusal on its line, the others saved', (
    tester,
  ) async {
    kick.saveAnswer = const StreamToolException(StreamToolFailure.rateLimited);
    await pumpSheet(tester);
    await tester.enterText(field('stream-info-all-title'), 'One for all');
    await tester.pump();
    await tap(tester, find.byKey(const Key('stream-info-all-save')));
    expect(find.text('Saved on Twitch'), findsOneWidget);
    expect(find.text('Saved on YouTube'), findsOneWidget);
    expect(
      find.text('Kick asks to slow down - wait a moment and try again.'),
      findsOneWidget,
    );
    expect(status(tester, ChatType.Kick), 'Will be saved');
    expect(saveEnabled(tester), isTrue, reason: 'a retry goes to Kick');
  });

  testWidgets('a platform tab\'s other unsaved edits stay drafts and '
      'aren\'t sent with the title', (tester) async {
    await pumpSheet(tester, initial: ChatType.Twitch);
    await tester.enterText(field('stream-info-category-search'), 'just');
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();
    await tap(tester, find.byKey(const Key('stream-info-category-2')));
    expect(find.text('not saved'), findsOneWidget);

    await tab(tester, 'Combined');
    await tester.enterText(field('stream-info-all-title'), 'One for all');
    await tester.pump();
    await tap(tester, find.byKey(const Key('stream-info-all-save')));
    final sent = twitch.saves.single;
    expect(sent.title, 'One for all');
    expect(sent.category, isNull);
    expect(sent.tags, isNull);

    await tab(tester, 'Twitch');
    expect(text(tester, 'stream-info-title'), 'One for all');
    expect(find.text('Just Dance'), findsOneWidget);
    expect(find.text('not saved'), findsOneWidget);
    expect(find.byKey(const Key('stream-info-saved')), findsNothing);
    await tap(tester, find.byKey(const Key('stream-info-save')));
    expect(twitch.saves.last.title, isNull);
    expect(twitch.saves.last.category?.id, '2');
  });

  testWidgets('a sign-in change while on "All" updates that row; a tap on '
      'a can\'t row opens its tab', (tester) async {
    await pumpSheet(tester);
    expect(status(tester, ChatType.Kick), 'Has this title');

    kick.signInAs(null);
    await tester.pumpAndSettle();
    expect(status(tester, ChatType.Kick), contains('Signed out'));
    expect(find.text('14 / 100'), findsOneWidget);

    await tap(tester, find.byKey(const Key('stream-info-all-row-Kick')));
    expect(find.byKey(const Key('stream-info-sign-in')), findsOneWidget);
    expect(find.byKey(const Key('stream-info-all-title')), findsNothing);

    kick.signInAs('9001');
    await tester.pumpAndSettle();
    await tab(tester, 'Combined');
    expect(status(tester, ChatType.Kick), 'Has this title');
  });

  testWidgets('pre-bundle Twitch token and Kick without stream tools: '
      'listed with the reason, left out', (tester) async {
    twitch.accessState.value = StreamInfoAccess.missingScope;
    kick.accessState.value = StreamInfoAccess.missingScope;
    await pumpSheet(tester);
    expect(
      status(tester, ChatType.Twitch),
      contains('from before stream info'),
    );
    expect(
      status(tester, ChatType.Kick),
      contains('allow them on the Kick tab'),
    );
    await tester.enterText(field('stream-info-all-title'), 'New');
    await tester.pump();
    await tap(tester, find.byKey(const Key('stream-info-all-save')));
    expect(youTube.saves.single.title, 'New');
    expect(twitch.saves, isEmpty);
    expect(kick.saves, isEmpty);
  });
}
