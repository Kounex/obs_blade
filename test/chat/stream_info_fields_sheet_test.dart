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
  home: Scaffold(body: child),
);

/// F2 in the panel: Tags (Twitch + Kick), Content labels and Branded
/// content (Twitch), on the stream info sheet.
void main() {
  late FakeStreamInfoBackend twitch;
  late FakeStreamInfoBackend kick;
  late FakeStreamInfoBackend youTube;

  setUp(() {
    twitch = FakeStreamInfoBackend()
      ..loadAnswer = const StreamInfoSnapshot(
        title: 'Speedrun night',
        category: StreamCategory(id: '1', name: 'Celeste'),
        isLive: true,
        tags: ['English', 'Speedrun'],
        contentLabels: {'Gambling', 'MatureGame'},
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
            title: 'Kick title',
            category: StreamCategory(id: '15', name: 'Just Chatting'),
            isLive: false,
            tags: ['english'],
          );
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
          );
  });

  Future<void> pumpSheet(
    WidgetTester tester, {
    ChatType platform = ChatType.Twitch,
  }) async {
    /// Tall enough that every section is on screen without scrolling
    tester.view
      ..physicalSize = const Size(800, 3000)
      ..devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      wrap(
        StreamInfoSheet(
          platforms: [platform],
          backends: {
            ChatType.Twitch: twitch,
            ChatType.Kick: kick,
            ChatType.YouTube: youTube,
          },
          obs: FakeObsChapterPort(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder tagInput() => find.descendant(
    of: find.byKey(const Key('stream-tags-input')),
    matching: find.byType(TextField),
  );

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  bool switchOn(WidgetTester tester, String key) =>
      tester.widget<Switch>(find.byKey(Key(key))).value;

  bool switchEnabled(WidgetTester tester, String key) =>
      tester.widget<Switch>(find.byKey(Key(key))).onChanged != null;

  testWidgets('Twitch: tags as chips; content labels collapsed to one '
      'summary row (Mature-rated game under it) that opens the six '
      'switches and closes again; branded switch', (tester) async {
    await pumpSheet(tester);
    expect(find.text('Tags'), findsOneWidget);
    expect(find.byKey(const Key('stream-tag-English')), findsOneWidget);
    expect(find.byKey(const Key('stream-tag-Speedrun')), findsOneWidget);
    expect(find.text('2 / 10'), findsOneWidget);

    expect(find.text('Content labels: Gambling'), findsOneWidget);
    expect(
      find.text('Mature-rated game · set by the category'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('stream-info-label-Gambling')), findsNothing);
    expect(find.byType(Switch), findsOneWidget, reason: 'branded only');

    await tap(tester, 'stream-info-labels-summary');
    expect(find.text('Sexual Themes'), findsOneWidget);
    expect(switchOn(tester, 'stream-info-label-Gambling'), isTrue);
    expect(switchOn(tester, 'stream-info-label-SexualThemes'), isFalse);
    expect(find.byType(Switch), findsNWidgets(7), reason: '6 labels + branded');
    expect(find.text('Mature-rated game'), findsOneWidget);
    expect(find.text('Set by the category'), findsOneWidget);

    await tap(tester, 'stream-info-labels-summary');
    expect(find.byKey(const Key('stream-info-label-Gambling')), findsNothing);

    expect(find.text('Branded content'), findsOneWidget);
    expect(find.text('This stream has branded content'), findsOneWidget);
    expect(switchOn(tester, 'stream-info-branded'), isFalse);
  });

  testWidgets('an unsaved label change shows in the summary ("not saved", '
      'what\'s on) - also collapsed; long lists read "N on"', (tester) async {
    await pumpSheet(tester);
    expect(find.text('not saved'), findsNothing);
    await tap(tester, 'stream-info-labels-summary');
    await tap(tester, 'stream-info-label-ProfanityVulgarity');
    expect(find.text('Content labels: Gambling, Profanity'), findsOneWidget);
    expect(find.text('not saved'), findsOneWidget);
    await tap(tester, 'stream-info-labels-summary');
    expect(find.text('Content labels: Gambling, Profanity'), findsOneWidget);
    expect(find.text('not saved'), findsOneWidget);

    await tap(tester, 'stream-info-labels-summary');
    await tap(tester, 'stream-info-label-ViolentGraphic');
    expect(find.text('Content labels: 3 on'), findsOneWidget);
    await tap(tester, 'stream-info-save');
    expect(find.text('not saved'), findsNothing);
    expect(find.text('Content labels: 3 on'), findsOneWidget);
  });

  testWidgets('add / refuse / remove a tag, switch a label and branded, '
      'one save with just those fields', (tester) async {
    await pumpSheet(tester);

    await tester.enterText(tagInput(), 'any percent');
    await tap(tester, 'stream-tags-add');
    expect(
      find.text(
        'Twitch tags are letters and numbers only - no spaces or symbols',
      ),
      findsOneWidget,
    );
    expect(find.text('any percent'), findsOneWidget, reason: 'kept to fix');

    await tester.enterText(tagInput(), 'english');
    await tap(tester, 'stream-tags-add');
    expect(find.text('"english" is already a tag'), findsOneWidget);

    await tester.enterText(tagInput(), 'Chill');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('stream-tags-problem')), findsNothing);
    expect(find.byKey(const Key('stream-tag-Chill')), findsOneWidget);
    expect(find.text('3 / 10'), findsOneWidget);

    await tap(tester, 'stream-tag-Speedrun');
    expect(find.byKey(const Key('stream-tag-Speedrun')), findsNothing);

    await tap(tester, 'stream-info-labels-summary');
    await tap(tester, 'stream-info-label-Gambling');
    await tap(tester, 'stream-info-label-ViolentGraphic');
    await tap(tester, 'stream-info-branded');
    expect(switchOn(tester, 'stream-info-branded'), isTrue);

    await tap(tester, 'stream-info-save');
    final edit = twitch.saves.single;
    expect(edit.title, isNull);
    expect(edit.category, isNull);
    expect(edit.tags, ['English', 'Chill']);
    expect(edit.contentLabels, {'ViolentGraphic'});
    expect(edit.brandedContent, isTrue);
    expect(find.byKey(const Key('stream-info-saved')), findsOneWidget);
    expect(find.byKey(const Key('stream-info-discard')), findsNothing);
  });

  testWidgets('a tag typed but not added goes along with Save; a refused '
      'one stops the save and says why', (tester) async {
    await pumpSheet(tester);
    await tester.enterText(tagInput(), 'LGBTQIA+');
    await tester.pump();
    await tap(tester, 'stream-info-save');
    expect(twitch.saves, isEmpty);
    expect(find.byKey(const Key('stream-tags-problem')), findsOneWidget);

    await tester.enterText(tagInput(), 'Chill');
    await tester.pump();
    await tap(tester, 'stream-info-save');
    expect(twitch.saves.single.tags, ['English', 'Speedrun', 'Chill']);
    expect(find.text('Chill'), findsOneWidget, reason: 'now a chip');
  });

  testWidgets('phone-sized: a refused typed tag scrolls the tag field '
      'back into view with the reason', (tester) async {
    tester.view
      ..physicalSize = const Size(375, 667)
      ..devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      wrap(
        StreamInfoSheet(
          platforms: const [ChatType.Twitch],
          backends: {ChatType.Twitch: twitch},
          obs: FakeObsChapterPort(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(tagInput());
    await tester.enterText(tagInput(), 'any%');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('stream-info-save')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('stream-tags-problem')).hitTestable(),
      findsNothing,
    );
    await tester.tap(find.byKey(const Key('stream-info-save')));
    await tester.pumpAndSettle();
    expect(twitch.saves, isEmpty);
    expect(
      find.byKey(const Key('stream-tags-problem')).hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets('a session change drops a typed-but-not-added tag (no stale '
      'Discard / Save)', (tester) async {
    await pumpSheet(tester);
    await tester.enterText(tagInput(), 'Chill');
    await tester.pump();
    expect(find.byKey(const Key('stream-info-discard')), findsOneWidget);
    twitch.signInAs('user-2');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('stream-tag-English')), findsOneWidget);
    expect(find.text('Chill'), findsNothing);
    expect(find.byKey(const Key('stream-info-discard')), findsNothing);
    await tap(tester, 'stream-info-save');
    expect(twitch.saves, isEmpty);
  });

  testWidgets('Discard puts tags, labels and branded back and empties the '
      'add field', (tester) async {
    await pumpSheet(tester);
    await tap(tester, 'stream-tag-English');
    await tap(tester, 'stream-info-labels-summary');
    await tap(tester, 'stream-info-label-SexualThemes');
    await tester.enterText(tagInput(), 'half typed');
    await tester.pump();
    await tap(tester, 'stream-info-discard');
    expect(find.byKey(const Key('stream-tag-English')), findsOneWidget);
    expect(switchOn(tester, 'stream-info-label-SexualThemes'), isFalse);
    expect(find.text('half typed'), findsNothing);
    expect(find.byKey(const Key('stream-info-discard')), findsNothing);
  });

  testWidgets('while saving: switches, chips and the add field are locked', (
    tester,
  ) async {
    await pumpSheet(tester);
    await tap(tester, 'stream-info-labels-summary');
    await tap(tester, 'stream-info-label-SexualThemes');
    final gate = twitch.saveGate = Completer<void>();
    await tester.tap(find.byKey(const Key('stream-info-save')));
    await tester.pump();
    expect(switchEnabled(tester, 'stream-info-label-Gambling'), isFalse);
    expect(switchEnabled(tester, 'stream-info-branded'), isFalse);
    expect(tester.widget<TextField>(tagInput()).enabled, isFalse);
    await tester.tap(find.byKey(const Key('stream-tag-English')));
    await tester.pump();
    expect(find.byKey(const Key('stream-tag-English')), findsOneWidget);
    gate.complete();
    await tester.pumpAndSettle();
    expect(twitch.saves.single.contentLabels, {'Gambling', 'SexualThemes'});
    expect(switchEnabled(tester, 'stream-info-label-Gambling'), isTrue);
  });

  testWidgets('10 tags: the add field says to remove one first', (
    tester,
  ) async {
    twitch.loadAnswer = StreamInfoSnapshot(
      title: 'T',
      tags: [for (var i = 0; i < 10; i++) 'tag$i'],
      contentLabels: const {},
      brandedContent: false,
    );
    await pumpSheet(tester);
    expect(find.text('10 / 10'), findsOneWidget);
    expect(tester.widget<TextField>(tagInput()).enabled, isFalse);
    expect(find.text('Remove a tag to add another'), findsOneWidget);
    await tap(tester, 'stream-tag-tag3');
    expect(tester.widget<TextField>(tagInput()).enabled, isTrue);
  });

  testWidgets('Twitch token from before the bundle: tags read-only (no '
      'remove, no add), switches off-limits, no Save', (tester) async {
    twitch.accessState.value = StreamInfoAccess.missingScope;
    await pumpSheet(tester);
    expect(find.byKey(const Key('stream-tag-English')), findsOneWidget);
    expect(find.bySemanticsLabel('Remove tag English'), findsNothing);
    expect(find.byKey(const Key('stream-tags-input')), findsNothing);
    expect(find.text('Content labels: Gambling'), findsOneWidget);
    await tap(tester, 'stream-info-labels-summary');
    expect(switchEnabled(tester, 'stream-info-label-Gambling'), isFalse);
    expect(switchEnabled(tester, 'stream-info-branded'), isFalse);
    expect(find.byKey(const Key('stream-info-save')), findsNothing);
    await tester.tap(find.byKey(const Key('stream-tag-English')));
    await tester.pump();
    expect(find.byKey(const Key('stream-tag-English')), findsOneWidget);
  });

  testWidgets('Twitch answer without labels / branded: neither section', (
    tester,
  ) async {
    twitch.loadAnswer = const StreamInfoSnapshot(title: 'T', tags: []);
    await pumpSheet(tester);
    expect(find.text('Tags'), findsOneWidget);
    expect(find.byKey(const Key('stream-info-labels-summary')), findsNothing);
    expect(find.byKey(const Key('stream-info-branded')), findsNothing);
  });

  testWidgets('Kick: tags only (any characters, no labels, no branded); '
      'saved with the title', (tester) async {
    await pumpSheet(tester, platform: ChatType.Kick);
    expect(find.byKey(const Key('stream-tag-english')), findsOneWidget);
    expect(find.text('1 / 10'), findsOneWidget);
    expect(find.byKey(const Key('stream-info-labels-summary')), findsNothing);
    expect(find.byType(Switch), findsNothing);

    await tester.enterText(tagInput(), 'just chatting');
    await tap(tester, 'stream-tags-add');
    expect(find.byKey(const Key('stream-tag-just chatting')), findsOneWidget);
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('stream-info-title')),
        matching: find.byType(TextField),
      ),
      'New Kick title',
    );
    await tester.pump();
    await tap(tester, 'stream-info-save');
    expect(kick.saves.single.title, 'New Kick title');
    expect(kick.saves.single.tags, ['english', 'just chatting']);
    expect(find.text('Saved on Kick'), findsOneWidget);
  });

  testWidgets('Kick without a stream object: tags unknown, the note says '
      'saving replaces them', (tester) async {
    kick.loadAnswer = const StreamInfoSnapshot(title: 'Kick title');
    await pumpSheet(tester, platform: ChatType.Kick);
    expect(
      find.textContaining('Kick didn\'t send your current tags'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('stream-tags-input')), findsOneWidget);
  });

  testWidgets('YouTube: tags (F3) but no labels or branded content', (
    tester,
  ) async {
    await pumpSheet(tester, platform: ChatType.YouTube);
    expect(find.text('Tags'), findsOneWidget);
    expect(find.byKey(const Key('stream-tags-input')), findsOneWidget);
    expect(find.byKey(const Key('stream-tags-count')), findsNothing);
    expect(find.byKey(const Key('stream-info-labels-summary')), findsNothing);
    expect(find.byType(Switch), findsNothing);
  });
}
