import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobx/mobx.dart' show runInAction;
import 'package:obs_blade/models/enums/chat_type.dart';
import 'package:obs_blade/shared/design/design.dart';
import 'package:obs_blade/types/classes/chat/stream_info.dart';
import 'package:obs_blade/utils/stream_info/obs_chapter_port.dart';
import 'package:obs_blade/utils/stream_info/stream_info_backend.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/dialogs/stream_info_sheet.dart';

import 'support/fake_stream_info.dart';

Widget wrap(Widget child) => MaterialApp(
  theme: ThemeData(
    extensions: const [AppStatusColors.standard, AppTextColors.standard],
  ),
  home: Scaffold(body: child),
);

void main() {
  late FakeStreamInfoBackend twitch;
  late FakeStreamInfoBackend kick;
  late FakeStreamInfoBackend youTube;
  late FakeObsChapterPort obs;

  setUp(() {
    twitch = FakeStreamInfoBackend();
    obs = FakeObsChapterPort();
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
            category: StreamCategory(id: '20', name: 'Category 20'),
          );
  });

  Future<void> pumpSheet(
    WidgetTester tester, {
    List<ChatType> platforms = const [ChatType.Twitch],
    ChatType? initial,
  }) async {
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
          obs: obs,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder field(String key) => find.descendant(
    of: find.byKey(Key(key)),
    matching: find.byType(TextField),
  );

  testWidgets('Twitch: title, category, LIVE; edit + save, saved note', (
    tester,
  ) async {
    await pumpSheet(tester);
    expect(find.text('Speedrun night'), findsOneWidget);
    expect(find.text('Celeste'), findsOneWidget);
    expect(find.text('LIVE'), findsOneWidget);
    expect(find.text('14 / 140'), findsOneWidget);

    await tester.enterText(field('stream-info-title'), 'Any% attempts');
    await tester.pump();
    final gate = twitch.saveGate = Completer<void>();
    await tester.tap(find.byKey(const Key('stream-info-save')));
    await tester.pump();

    /// In flight: the field is locked, Save spins
    expect(
      tester.widget<TextField>(field('stream-info-title')).enabled,
      isFalse,
    );
    await tester.tap(find.byKey(const Key('stream-info-save')));
    await tester.pump();
    expect(twitch.saves, hasLength(1), reason: 'a second tap waits');

    gate.complete();
    await tester.pumpAndSettle();
    expect(twitch.saves.single.title, 'Any% attempts');
    expect(find.byKey(const Key('stream-info-saved')), findsOneWidget);
  });

  testWidgets('a refused save says why and keeps the edit', (tester) async {
    twitch.saveAnswer = const StreamToolException(
      StreamToolFailure.rateLimited,
    );
    await pumpSheet(tester);
    await tester.enterText(field('stream-info-title'), 'New');
    await tester.pump();
    await tester.tap(find.byKey(const Key('stream-info-save')));
    await tester.pumpAndSettle();
    expect(find.textContaining('wait a moment'), findsOneWidget);
    expect(find.text('New'), findsOneWidget);
  });

  testWidgets('category search: debounced, pick shows "not saved", save '
      'sends the category only', (tester) async {
    await pumpSheet(tester);
    await tester.enterText(field('stream-info-category-search'), 'just');
    await tester.pump(const Duration(milliseconds: 200));
    expect(twitch.searches, isEmpty);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(twitch.searches, ['just']);

    await tester.tap(find.byKey(const Key('stream-info-category-509658')));
    await tester.pumpAndSettle();
    expect(find.text('not saved'), findsOneWidget);
    expect(find.byKey(const Key('stream-info-category-509658')), findsNothing);

    await tester.tap(find.byKey(const Key('stream-info-save')));
    await tester.pumpAndSettle();
    expect(twitch.saves.single.title, isNull);
    expect(twitch.saves.single.category?.name, 'Just Chatting');
    expect(find.text('not saved'), findsNothing);
  });

  testWidgets('a token from before the bundle: read-only title + the '
      'sign-in-again row; a sign-in with the sheet open makes it '
      'editable', (tester) async {
    twitch.accessState.value = StreamInfoAccess.missingScope;
    await pumpSheet(tester);
    expect(find.byKey(const Key('stream-info-sign-in-again')), findsOneWidget);
    expect(find.text('Speedrun night'), findsOneWidget);
    expect(
      tester.widget<TextField>(field('stream-info-title')).enabled,
      isFalse,
    );
    expect(find.byKey(const Key('stream-info-save')), findsNothing);

    twitch.signInAs('user-1');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('stream-info-sign-in-again')), findsNothing);
    expect(find.byKey(const Key('stream-info-save')), findsOneWidget);
    expect(twitch.loads, 2);
  });

  testWidgets('Kick: the grant left out channel:write - explained, no '
      'title read', (tester) async {
    kick.accessState.value = StreamInfoAccess.scopeNotGranted;
    await pumpSheet(tester, platforms: const [ChatType.Kick]);
    expect(find.textContaining('left out changing your'), findsOneWidget);
    expect(find.byKey(const Key('stream-info-title')), findsNothing);
    expect(kick.loads, 0);
  });

  testWidgets('YouTube: the category is a picker, not a search; saves '
      'the title alone; not live says when it works', (tester) async {
    await tester.pumpWidget(
      wrap(
        StreamInfoSheet(
          platforms: const [ChatType.YouTube],
          backends: {ChatType.YouTube: youTube},
          obs: obs,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Morning stream'), findsOneWidget);
    expect(find.byKey(const Key('stream-info-category-search')), findsNothing);
    expect(
      find.byKey(const Key('stream-info-category-picker')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('stream-info-marker')), findsNothing);

    await tester.enterText(field('stream-info-title'), 'Evening stream');
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('stream-info-save')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('stream-info-save')));
    await tester.pumpAndSettle();
    expect(youTube.saves.single.title, 'Evening stream');
    expect(youTube.saves.single.description, isNull);
    expect(youTube.saves.single.tags, isNull);
    expect(youTube.saves.single.category, isNull);
    expect(find.text('Saved on YouTube'), findsOneWidget);

    youTube.loadAnswer = const StreamToolException(StreamToolFailure.notLive);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      wrap(
        StreamInfoSheet(
          platforms: const [ChatType.YouTube],
          backends: {ChatType.YouTube: youTube},
          obs: obs,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Not live on YouTube'), findsOneWidget);
    expect(find.byKey(const Key('stream-info-retry')), findsOneWidget);
  });

  testWidgets('signed out: the sign-in row, nothing loads', (tester) async {
    twitch.signInAs(null);
    await pumpSheet(tester);
    expect(find.byKey(const Key('stream-info-sign-in')), findsOneWidget);
    expect(twitch.loads, 0);
  });

  testWidgets('a failed load offers Try again, which loads', (tester) async {
    twitch.loadAnswer = const StreamToolException(StreamToolFailure.failed);
    await pumpSheet(tester);
    expect(find.textContaining('Couldn\'t reach Twitch'), findsOneWidget);
    twitch.loadAnswer = const StreamInfoSnapshot(title: 'Recovered');
    await tester.tap(find.byKey(const Key('stream-info-retry')));
    await tester.pumpAndSettle();
    expect(find.text('Recovered'), findsOneWidget);
  });

  testWidgets('combined: a tab per owned source; a tab switch keeps an '
      'unsaved edit', (tester) async {
    await pumpSheet(
      tester,
      platforms: const [ChatType.Twitch, ChatType.Kick, ChatType.YouTube],
      initial: ChatType.Kick,
    );
    expect(find.byKey(const Key('stream-info-tab-Twitch')), findsOneWidget);
    expect(find.byKey(const Key('stream-info-tab-Kick')), findsOneWidget);
    expect(find.byKey(const Key('stream-info-tab-YouTube')), findsOneWidget);
    expect(find.text('Kick title'), findsOneWidget);
    expect(find.text('OFFLINE'), findsOneWidget);

    await tester.enterText(field('stream-info-title').hitTestable(), 'Edit');
    await tester.tap(find.byKey(const Key('stream-info-tab-Twitch')));
    await tester.pumpAndSettle();
    expect(find.text('Speedrun night'), findsOneWidget);
    await tester.tap(find.byKey(const Key('stream-info-tab-Kick')));
    await tester.pumpAndSettle();
    expect(find.text('Edit'), findsOneWidget);
  });

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('marker while live and recording: one tap, two result '
      'lines', (tester) async {
    obs.stateValue.value = ObsChapterState.ready;
    obs.answer = ObsChapterResult.unsupportedFormat;
    await pumpSheet(tester);
    expect(
      find.text('Adds a Twitch marker and a chapter in the OBS recording.'),
      findsOneWidget,
    );
    await tester.enterText(field('stream-info-marker-note'), 'clip');
    await tapVisible(tester, find.byKey(const Key('stream-info-marker')));

    expect(twitch.markers, ['clip']);
    expect(obs.chapters, ['clip']);
    expect(find.text('Twitch marker set at 4:04'), findsOneWidget);
    expect(
      find.textContaining('Chapter not supported by this recording format'),
      findsOneWidget,
    );
  });

  testWidgets('marker offline, OBS not recording: disabled with the '
      'reason; recording starts - the chapter alone', (tester) async {
    twitch.loadAnswer = const StreamInfoSnapshot(title: 't', isLive: false);
    obs.stateValue.value = ObsChapterState.notRecording;
    await pumpSheet(tester);
    expect(
      find.text('Not live - Twitch sets markers only during a live stream.'),
      findsOneWidget,
    );
    await tapVisible(tester, find.byKey(const Key('stream-info-marker')));
    expect(twitch.markers, isEmpty);
    expect(obs.chapters, isEmpty);

    runInAction(() => obs.stateValue.value = ObsChapterState.ready);
    await tester.pumpAndSettle();
    expect(
      find.text('Not live - only the OBS recording gets a chapter.'),
      findsOneWidget,
    );
    await tapVisible(tester, find.byKey(const Key('stream-info-marker')));
    expect(obs.chapters, hasLength(1));
    expect(find.text('Chapter added to the OBS recording'), findsOneWidget);
  });

  testWidgets('Kick / YouTube: an OBS chapter on its own while OBS is '
      'connected; none when it isn\'t', (tester) async {
    await pumpSheet(tester, platforms: const [ChatType.Kick]);
    expect(
      find.byKey(const Key('stream-info-chapter-section')),
      findsNothing,
      reason: 'OBS not connected',
    );

    runInAction(() => obs.stateValue.value = ObsChapterState.notRecording);
    await tester.pumpAndSettle();
    expect(find.textContaining('OBS isn\'t recording'), findsOneWidget);
    await tapVisible(tester, find.byKey(const Key('stream-info-chapter')));
    expect(obs.chapters, isEmpty, reason: 'disabled while not recording');

    runInAction(() => obs.stateValue.value = ObsChapterState.ready);
    await tester.pumpAndSettle();
    await tester.enterText(field('stream-info-marker-note'), 'Boss fight');
    await tapVisible(tester, find.byKey(const Key('stream-info-chapter')));
    expect(obs.chapters, ['Boss fight']);
    expect(kick.markers, isEmpty, reason: 'no platform marker on Kick');
    expect(find.text('Chapter added to the OBS recording'), findsOneWidget);
    expect(find.byKey(const Key('stream-info-marker')), findsNothing);
  });

  testWidgets('the OBS chapter stays when the platform side can\'t load: '
      'YouTube not live, Kick without stream tools', (tester) async {
    runInAction(() => obs.stateValue.value = ObsChapterState.ready);
    youTube.loadAnswer = const StreamToolException(StreamToolFailure.notLive);
    await pumpSheet(tester, platforms: const [ChatType.YouTube]);
    expect(find.textContaining('Not live on YouTube'), findsOneWidget);
    await tapVisible(tester, find.byKey(const Key('stream-info-chapter')));
    expect(obs.chapters, hasLength(1));

    kick.accessState.value = StreamInfoAccess.missingScope;
    await pumpSheet(tester, platforms: const [ChatType.Kick]);
    expect(find.byKey(const Key('stream-info-sign-in-again')), findsOneWidget);
    await tapVisible(tester, find.byKey(const Key('stream-info-chapter')));
    expect(obs.chapters, hasLength(2));
    expect(kick.loads, 0, reason: 'Kick reads need the scope');
  });

  testWidgets('no marker on Kick, nor without the scope on Twitch', (
    tester,
  ) async {
    await pumpSheet(tester, platforms: const [ChatType.Kick]);
    expect(find.byKey(const Key('stream-info-marker')), findsNothing);
    twitch.accessState.value = StreamInfoAccess.missingScope;
    await pumpSheet(tester);
    expect(find.byKey(const Key('stream-info-marker')), findsNothing);
  });
}
