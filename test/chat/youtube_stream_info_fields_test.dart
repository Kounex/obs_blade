import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obs_blade/models/enums/chat_type.dart';
import 'package:obs_blade/shared/design/design.dart';
import 'package:obs_blade/types/classes/chat/stream_info.dart';
import 'package:obs_blade/utils/stream_info/stream_info_controller.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/stream_info_sheet.dart';

import 'support/fake_stream_info.dart';

Widget wrap(Widget child) => MaterialApp(
  theme: ThemeData(
    extensions: const [AppStatusColors.standard, AppTextColors.standard],
  ),
  home: Scaffold(body: child),
);

/// F3: YouTube's description, tags (500-character budget) and video
/// category (a pick from `videoCategories.list`) in the stream info
/// sheet - the panel and the controller over the fake backend; the real
/// backend's round trip is in `youtube_stream_info_test.dart`.
void main() {
  late FakeStreamInfoBackend youTube;

  const loaded = StreamInfoSnapshot(
    title: 'Morning stream',
    isLive: true,
    description: 'Links below',
    tags: ['speedrun', 'celeste'],
    category: StreamCategory(id: '20', name: 'Category 20'),
  );

  setUp(() {
    youTube = FakeStreamInfoBackend(
      platform: ChatType.YouTube,
      session: 'UCown',
      titleMaxLength: 100,
      readsWithoutScope: false,
    )..loadAnswer = loaded;
  });

  group('controller', () {
    test('the category list is asked once, after the first load - not on '
        'a reload or a live check; names come from it', () async {
      final controller = StreamInfoController(youTube)..syncSession();
      await pumpEventQueue();
      expect(youTube.categoryLists, 1);
      expect(controller.categoryName(loaded.category!), 'Gaming');
      expect(
        controller.categoryName(
          const StreamCategory(id: '30', name: 'Category 30'),
        ),
        'Category 30',
      );
      await controller.load();
      await controller.refreshLive();
      await controller.loadCategoryOptions();
      expect(youTube.categoryLists, 1);
      controller.dispose();
    });

    test('a failed list is kept (no ask on reload), the retry asks again; '
        'the rest of the panel saves meanwhile', () async {
      youTube.categoriesAnswer = const StreamToolException(
        StreamToolFailure.failed,
      );
      final controller = StreamInfoController(youTube)..syncSession();
      await pumpEventQueue();
      expect(controller.categoryOptionsError?.kind, StreamToolFailure.failed);
      expect(controller.categoryOptions, isNull);
      await controller.load();
      expect(youTube.categoryLists, 1);

      controller.setTitle('Evening stream');
      await controller.save();
      expect(youTube.saves.single.title, 'Evening stream');

      youTube.categoriesAnswer = const [
        StreamCategory(id: '20', name: 'Gaming'),
      ];
      await controller.loadCategoryOptions();
      expect(youTube.categoryLists, 2);
      expect(controller.categoryOptionsError, isNull);
      expect(controller.categoryName(loaded.category!), 'Gaming');
      controller.dispose();
    });

    test('a new session (sign-in with the sheet open) asks again after a '
        'failed list; a list that arrived is kept', () async {
      youTube.categoriesAnswer = const StreamToolException(
        StreamToolFailure.failed,
      );
      final controller = StreamInfoController(youTube)..syncSession();
      await pumpEventQueue();
      expect(controller.categoryOptionsError, isNotNull);
      youTube.categoriesAnswer = const [
        StreamCategory(id: '20', name: 'Gaming'),
      ];
      youTube.signInAs('UCother');
      controller.syncSession();
      await pumpEventQueue();
      expect(youTube.categoryLists, 2);
      expect(controller.categoryOptionsError, isNull);
      expect(controller.categoryName(loaded.category!), 'Gaming');

      youTube.signInAs('UCown');
      controller.syncSession();
      await pumpEventQueue();
      expect(youTube.categoryLists, 2);
      controller.dispose();
    });

    test('Twitch / Kick never ask for a category list', () async {
      final twitch = FakeStreamInfoBackend();
      final controller = StreamInfoController(twitch)..syncSession();
      await pumpEventQueue();
      await controller.loadCategoryOptions();
      expect(twitch.categoryLists, 0);
      controller.dispose();
    });

    test('the description gates Save only once changed: a "<" set in '
        'Studio doesn\'t block a title save, one typed here does', () async {
      youTube.loadAnswer = const StreamInfoSnapshot(
        title: 'Morning stream',
        isLive: true,
        description: 'I <3 this',
        tags: [],
      );
      final controller = StreamInfoController(youTube)..syncSession();
      await pumpEventQueue();
      expect(controller.descriptionProblem, isNull);
      controller.setTitle('Evening stream');
      expect(controller.canSave, isTrue);

      controller.setDescription('I <3 this a lot');
      expect(controller.descriptionProblem, contains('< or >'));
      expect(controller.canSave, isFalse);

      controller.setDescription('${'a' * 4999}ä');
      expect(controller.descriptionBytes, 5001);
      expect(controller.descriptionProblem, contains('5000 bytes'));
      expect(controller.canSave, isFalse);

      controller.setDescription('Line 1\nLine 2');
      expect(controller.canSave, isTrue);
      await controller.save();
      expect(youTube.saves.single.description, 'Line 1\nLine 2');
      expect(youTube.saves.single.title, 'Evening stream');
      expect(youTube.saves.single.tags, isNull);
      expect(controller.saved, isTrue);
      controller.dispose();
    });

    test('tags over the 500 budget block Save', () async {
      final controller = StreamInfoController(youTube)..syncSession();
      await pumpEventQueue();
      controller.setTags(['a' * 300, 'b' * 200]); // 501
      expect(controller.tagsProblem, contains('500'));
      expect(controller.canSave, isFalse);
      controller.setTags(['a' * 299, 'b' * 200]);
      expect(controller.canSave, isTrue);
      controller.dispose();
    });
  });

  group('panel', () {
    Future<void> pumpSheet(WidgetTester tester) async {
      tester.view
        ..physicalSize = const Size(800, 3000)
        ..devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        wrap(
          StreamInfoSheet(
            platforms: const [ChatType.YouTube],
            backends: {ChatType.YouTube: youTube},
            obs: FakeObsChapterPort(),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Finder field(String key) => find.descendant(
      of: find.byKey(Key(key)),
      matching: find.byType(TextField),
    );

    Future<void> tap(WidgetTester tester, String key) async {
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
    }

    String categoryText(WidgetTester tester) => tester
        .widget<Text>(find.byKey(const Key('stream-info-category')))
        .data!;

    testWidgets('description with its size in bytes, tags with the budget '
        'left, the category by its name from the list', (tester) async {
      await pumpSheet(tester);
      expect(find.text('Description'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(field('stream-info-description'))
            .controller!
            .text,
        'Links below',
      );
      expect(find.text('11 / 5000 bytes'), findsOneWidget);
      expect(find.byKey(const Key('stream-tag-speedrun')), findsOneWidget);
      expect(find.text('484 characters left'), findsOneWidget); // 8 + 1 + 7
      expect(categoryText(tester), 'Gaming');
      expect(youTube.categoryLists, 1);
      expect(find.byKey(const Key('stream-info-category-24')), findsNothing);
    });

    testWidgets('while the list is out the row says so - never the raw '
        'id', (tester) async {
      final gate = youTube.categoriesGate = Completer<void>();
      await pumpSheet(tester);
      expect(categoryText(tester), 'Loading category…');
      gate.complete();
      await tester.pumpAndSettle();
      expect(categoryText(tester), 'Gaming');
    });

    testWidgets('category picker: opens the list with the current one '
        'checked, a pick closes it ("not saved"), Save sends only the '
        'category', (tester) async {
      await pumpSheet(tester);
      await tap(tester, 'stream-info-category-picker');
      expect(find.byKey(const Key('stream-info-category-20')), findsOneWidget);
      expect(find.byKey(const Key('stream-info-category-24')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('stream-info-category-20')),
          matching: find.byIcon(CupertinoIcons.checkmark_alt_circle_fill),
        ),
        findsOneWidget,
      );
      await tap(tester, 'stream-info-category-24');
      expect(find.byKey(const Key('stream-info-category-24')), findsNothing);
      expect(categoryText(tester), 'Entertainment');
      expect(find.text('not saved'), findsOneWidget);

      await tap(tester, 'stream-info-save');
      final edit = youTube.saves.single;
      expect(edit.category?.id, '24');
      expect(edit.title, isNull);
      expect(edit.description, isNull);
      expect(edit.tags, isNull);
      expect(find.text('Saved on YouTube'), findsOneWidget);
      expect(find.text('not saved'), findsNothing);
      expect(categoryText(tester), 'Entertainment');
      expect(youTube.categoryLists, 1);
    });

    testWidgets('an id the list doesn\'t have reads "Category <id>"; a '
        'failed list says so in the picker with Try again, the title still '
        'saves', (tester) async {
      youTube
        ..loadAnswer = const StreamInfoSnapshot(
          title: 'Morning stream',
          isLive: true,
          description: '',
          tags: [],
          category: StreamCategory(id: '30', name: 'Category 30'),
        )
        ..categoriesAnswer = const StreamToolException(
          StreamToolFailure.quotaExceeded,
        );
      await pumpSheet(tester);
      expect(categoryText(tester), 'Category 30');

      await tap(tester, 'stream-info-category-picker');
      expect(
        find.textContaining('The category list didn\'t load'),
        findsOneWidget,
      );
      expect(find.textContaining('quota used up'), findsOneWidget);
      expect(youTube.categoryLists, 1, reason: 'opening doesn\'t re-ask');

      await tester.enterText(field('stream-info-title'), 'Evening stream');
      await tester.pump();
      await tap(tester, 'stream-info-save');
      expect(youTube.saves.single.title, 'Evening stream');

      youTube.categoriesAnswer = const [
        StreamCategory(id: '20', name: 'Gaming'),
      ];
      await tap(tester, 'stream-info-category-retry');
      expect(youTube.categoryLists, 2);
      expect(find.byKey(const Key('stream-info-category-20')), findsOneWidget);
      expect(categoryText(tester), 'Category 30');
    });

    testWidgets('description over 5000 bytes: the reason and no Save; '
        'multi-line text saves alone', (tester) async {
      await pumpSheet(tester);
      await tester.enterText(field('stream-info-description'), 'ü' * 2501);
      await tester.pump();
      expect(find.text('5002 / 5000 bytes'), findsOneWidget);
      expect(
        find.byKey(const Key('stream-info-description-problem')),
        findsOneWidget,
      );
      await tap(tester, 'stream-info-save');
      expect(youTube.saves, isEmpty);

      await tester.enterText(
        field('stream-info-description'),
        'Line 1\nLine 2',
      );
      await tester.pump();
      expect(
        find.byKey(const Key('stream-info-description-problem')),
        findsNothing,
      );
      await tap(tester, 'stream-info-save');
      expect(youTube.saves.single.description, 'Line 1\nLine 2');
      expect(youTube.saves.single.title, isNull);
    });

    testWidgets('tags: the budget counts the typed tag; one over the '
        'budget is refused; removing all saves an empty list', (tester) async {
      youTube.loadAnswer = const StreamInfoSnapshot(
        title: 'Morning stream',
        isLive: true,
        description: '',
        tags: ['long tag', 'b'],
      );
      await pumpSheet(tester);
      expect(find.text('488 characters left'), findsOneWidget); // 10 + 1 + 1
      final input = field('stream-tags-input');
      await tester.enterText(input, 'x' * 487);
      await tester.pump();
      expect(find.text('0 characters left'), findsOneWidget);
      await tester.enterText(input, 'x' * 488);
      await tester.pump();
      expect(find.text('1 character over'), findsOneWidget);
      await tap(tester, 'stream-tags-add');
      expect(find.textContaining('500 characters'), findsOneWidget);
      await tester.enterText(input, '');
      await tester.pump();

      await tap(tester, 'stream-tag-long tag');
      await tap(tester, 'stream-tag-b');
      expect(find.text('500 characters left'), findsOneWidget);
      await tap(tester, 'stream-info-save');
      expect(youTube.saves.single.tags, isEmpty);
      expect(youTube.saves.single.tags, isNotNull);
    });

    testWidgets('Discard puts the title, description and category back in '
        'their fields', (tester) async {
      await pumpSheet(tester);
      await tester.enterText(field('stream-info-title'), 'Evening stream');
      await tester.enterText(field('stream-info-description'), 'New text');
      await tester.pump();
      await tap(tester, 'stream-info-category-picker');
      await tap(tester, 'stream-info-category-22');
      expect(categoryText(tester), 'People & Blogs');

      await tap(tester, 'stream-info-discard');
      expect(
        tester.widget<TextField>(field('stream-info-title')).controller!.text,
        'Morning stream',
      );
      expect(
        tester
            .widget<TextField>(field('stream-info-description'))
            .controller!
            .text,
        'Links below',
      );
      expect(categoryText(tester), 'Gaming');
      expect(find.byKey(const Key('stream-info-discard')), findsNothing);
    });
  });
}
