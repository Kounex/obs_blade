import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:obs_blade/models/enums/chat_type.dart';
import 'package:obs_blade/types/classes/chat/stream_info.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/utils/stream_info/stream_info_backend.dart';
import 'package:obs_blade/utils/stream_info/stream_info_controller.dart';
import 'package:obs_blade/utils/stream_info/stream_title_all.dart';
import 'package:obs_blade/utils/stream_info/stream_title_history.dart';

import '../persistence/support/hive_test_harness.dart';
import 'support/fake_stream_info.dart';

/// F5: the title-only save on one platform's controller and the "All"
/// tab's controller over several.
void main() {
  late FakeStreamInfoBackend twitch;
  late FakeStreamInfoBackend kick;
  late FakeStreamInfoBackend youTube;
  late RecordingTitleHistory history;
  final controllers = <StreamInfoController>[];

  StreamInfoController make(FakeStreamInfoBackend backend) {
    final controller = StreamInfoController(
      backend,
      obs: FakeObsChapterPort(),
      titleHistory: history,
    )..syncSession();
    controllers.add(controller);
    return controller;
  }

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
  tearDown(() {
    for (final controller in controllers) {
      controller.dispose();
    }
    controllers.clear();
  });

  group('StreamInfoController.saveTitle', () {
    test('sends the title alone; the tab\'s other drafts stay drafts and '
        'go with its own next save', () async {
      final controller = make(twitch);
      await pumpEventQueue();
      controller
        ..pickCategory(const StreamCategory(id: '2', name: 'Just Dance'))
        ..setTags(const ['English', 'Speedrun'])
        ..setBrandedContent(true)
        ..setTitle('A draft on the tab');

      expect(controller.canSaveTitle('  All platforms  '), isTrue);
      final error = await controller.saveTitle('  All platforms  ');
      expect(error, isNull);
      final sent = twitch.saves.single;
      expect(sent.title, 'All platforms');
      expect(sent.category, isNull);
      expect(sent.tags, isNull);
      expect(sent.brandedContent, isNull);
      expect(sent.contentLabels, isNull);

      /// The tab shows the new title, its other edits are still pending
      expect(controller.info?.title, 'All platforms');
      expect(controller.titleDraft, 'All platforms');
      expect(controller.categoryDraft?.name, 'Just Dance');
      expect(controller.tagsDraft, ['English', 'Speedrun']);
      expect(controller.brandedContentDraft, isTrue);
      expect(controller.isDirty, isTrue);
      expect(controller.saved, isFalse);
      expect(history.recorded, ['All platforms']);

      /// The tab's own Save: only what's still changed
      await controller.save();
      final second = twitch.saves.last;
      expect(second.title, isNull);
      expect(second.category?.id, '2');
      expect(second.tags, ['English', 'Speedrun']);
      expect(second.brandedContent, isTrue);
      expect(controller.isDirty, isFalse);
    });

    test('nothing else drafted: saved shows on the tab', () async {
      final controller = make(kick);
      await pumpEventQueue();
      await controller.saveTitle('New');
      expect(controller.saved, isTrue);
      expect(controller.isDirty, isFalse);
    });

    test('a refusal comes back, stays on the tab with the draft, nothing '
        'recorded', () async {
      twitch.saveAnswer = const StreamToolException(
        StreamToolFailure.rateLimited,
      );
      final controller = make(twitch);
      await pumpEventQueue();
      final error = await controller.saveTitle('New');
      expect(error?.kind, StreamToolFailure.rateLimited);
      expect(controller.saveError?.kind, StreamToolFailure.rateLimited);
      expect(controller.info?.title, 'Speedrun night');
      expect(controller.titleDraft, 'New');
      expect(controller.saving, isFalse);
      expect(history.recorded, isEmpty);
    });

    test('sends nothing when it can\'t: same title, over the limit, a '
        'rule, not editable, saving', () async {
      final yt = make(youTube);
      await pumpEventQueue();
      expect(yt.canSaveTitle('Speedrun night'), isFalse);
      expect(yt.canSaveTitle('A' * 101), isFalse);
      expect(yt.canSaveTitle('I <3 you'), isFalse);
      expect(yt.canSaveTitle('   '), isFalse);
      expect(await yt.saveTitle('A' * 101), isNull);
      expect(youTube.saves, isEmpty);

      final gate = youTube.saveGate = Completer<void>();
      final first = yt.saveTitle('One');
      expect(yt.canSaveTitle('Two'), isFalse, reason: 'saving');
      gate.complete();
      await first;
      expect(youTube.saves, hasLength(1));

      twitch.accessState.value = StreamInfoAccess.missingScope;
      final readOnly = make(twitch);
      await pumpEventQueue();
      expect(readOnly.info, isNotNull);
      expect(readOnly.canSaveTitle('New'), isFalse);
    });

    test('the session changed mid-save: the platform took it (null, '
        'recorded), the new session\'s state is untouched', () async {
      final controller = make(twitch);
      await pumpEventQueue();
      final gate = twitch.saveGate = Completer<void>();
      final saving = controller.saveTitle('New');
      twitch.signInAs('user-2');
      controller.syncSession();
      gate.complete();
      expect(await saving, isNull);
      expect(history.recorded, ['New']);
      await pumpEventQueue();
      expect(controller.info?.title, 'Speedrun night');
    });
  });

  group('StreamTitleAllController', () {
    late StreamInfoController t;
    late StreamInfoController k;
    late StreamInfoController y;
    late StreamTitleAllController all;

    Future<void> makeAll() async {
      t = make(twitch);
      k = make(kick);
      y = make(youTube);
      all = StreamTitleAllController([t, k, y]);
      addTearDown(all.dispose);
      await pumpEventQueue();
    }

    test('prefill: the shared title while untouched; differing titles '
        'leave it empty and are listed', () async {
      kick
        ..loadGate = Completer<void>()
        ..loadAnswer = const StreamInfoSnapshot(title: 'Kick only');
      await makeAll();
      expect(all.targetFor(k).state, StreamTitleTargetState.busy);
      expect(all.titleDraft, 'Speedrun night');

      kick.loadGate!.complete();
      await pumpEventQueue();
      expect(all.sharedTitle, isNull);
      expect(all.titleDraft, '');
      expect(all.differingTitles, [
        (ChatType.Twitch, 'Speedrun night'),
        (ChatType.Kick, 'Kick only'),
        (ChatType.YouTube, 'Speedrun night'),
      ]);

      /// Typing stops the following
      all.setTitle('Mine');
      t.setTitle('ignored');
      expect(all.titleDraft, 'Mine');
      expect(all.touched, isTrue);
    });

    test('rules: the strictest of the included platforms; a platform that '
        'can\'t take the title doesn\'t limit it', () async {
      await makeAll();
      expect(all.titleMaxLength, 100);
      expect(all.titleProblemFor('A' * 101), contains('YouTube'));
      expect(all.titleProblemFor('I <3 you'), contains('< or >'));
      expect(all.titleProblemFor(' '), isNotNull);
      expect(all.titleProblemFor('Fine'), isNull);

      youTube.signInAs(null);
      y.syncSession();
      expect(all.targetFor(y).state, StreamTitleTargetState.unavailable);
      expect(all.titleMaxLength, 140);
      expect(all.titleProblemFor('A' * 101), isNull);
      expect(all.titleProblemFor('I <3 you'), isNull);
    });

    test('rows: ready, busy, and can\'t with the platform\'s reason', () async {
      twitch.accessState.value = StreamInfoAccess.missingScope;
      kick.accessState.value = StreamInfoAccess.missingScope;
      youTube.loadAnswer = const StreamToolException(StreamToolFailure.notLive);
      await makeAll();
      final targets = all.targets;
      expect(
        targets.map((t) => t.state),
        everyElement(StreamTitleTargetState.unavailable),
      );
      expect(targets[0].reason, contains('from before stream info'));
      expect(targets[1].reason, contains('allow them on the Kick tab'));
      expect(targets[2].reason, contains('Not live on YouTube'));

      kick.accessState.value = StreamInfoAccess.scopeNotGranted;
      k.syncSession();
      expect(all.targetFor(k).reason, contains('left out'));
      kick.signInAs(null);
      k.syncSession();
      expect(all.targetFor(k).reason, contains('Signed out'));

      kick.signInAs('9001');
      kick.loadAnswer = const StreamToolException(StreamToolFailure.failed);
      k.syncSession();
      await pumpEventQueue();
      expect(all.targetFor(k).reason, contains('Couldn\'t reach Kick'));
      expect(all.canSave, isFalse, reason: 'nobody can take it');
    });

    test('save: every ready platform whose title differs, at once; a '
        'result per platform; partial failure', () async {
      kick.loadAnswer = const StreamInfoSnapshot(title: 'Already new');
      youTube.saveAnswer = const StreamToolException(
        StreamToolFailure.quotaExceeded,
      );
      await makeAll();
      all.setTitle('Already new');
      expect(all.changing, [t, y]);
      expect(all.canSave, isTrue);

      final twitchGate = twitch.saveGate = Completer<void>();
      final saving = all.save();
      expect(all.saving, isTrue);
      expect(all.canSave, isFalse);
      expect(youTube.saves, hasLength(1), reason: 'not waiting on Twitch');
      expect(all.targetFor(t).reason, 'Saving…');
      twitchGate.complete();
      await saving;

      expect(twitch.saves.single.title, 'Already new');
      expect(kick.saves, isEmpty, reason: 'had the title already');
      expect(all.results?.keys, [ChatType.Twitch, ChatType.YouTube]);
      expect(all.results?[ChatType.Twitch], isNull);
      expect(
        all.results?[ChatType.YouTube]?.kind,
        StreamToolFailure.quotaExceeded,
      );
      expect(t.info?.title, 'Already new');
      expect(y.info?.title, 'Speedrun night');
      expect(all.changing, [y], reason: 'a retry goes to YouTube only');

      all.setTitle('Edited');
      expect(all.results, isNull, reason: 'an edit clears the results');
    });

    test('nothing to change, a broken rule or a tab\'s own save out: Save '
        'is off', () async {
      await makeAll();
      expect(all.canSave, isFalse, reason: 'all have the title');
      all.setTitle('A' * 120);
      expect(all.canSave, isFalse);
      all.setTitle('New');
      expect(all.canSave, isTrue);
      final gate = twitch.saveGate = Completer<void>();
      t.setTitle('Tab edit');
      final tabSave = t.save();
      expect(all.canSave, isFalse);
      gate.complete();
      await tabSave;
      expect(all.canSave, isTrue);
    });
  });

  group('history', () {
    late Directory tempDir;
    late HiveTestHarness harness;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('stream_title_all');
      harness = HiveTestHarness(tempDir);
      await harness.init();
      await Hive.openBox(HiveKeys.Settings.name);
    });
    tearDown(() async {
      await harness.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('a combined save is one entry on top (the platforms record the '
        'same title, deduped)', () async {
      final stored = StreamTitleHistory();
      await stored.record('Older');
      StreamInfoController real(FakeStreamInfoBackend backend) {
        final controller = StreamInfoController(
          backend,
          obs: FakeObsChapterPort(),
          titleHistory: stored,
        )..syncSession();
        controllers.add(controller);
        return controller;
      }

      final all = StreamTitleAllController([
        real(twitch),
        real(kick),
        real(youTube),
      ]);
      addTearDown(all.dispose);
      await pumpEventQueue();
      all.setTitle('One for all');
      await all.save();

      /// The records aren't awaited by the save - let the box writes land
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(twitch.saves, hasLength(1));
      expect(kick.saves, hasLength(1));
      expect(youTube.saves, hasLength(1));
      expect(stored.read().recent, ['One for all', 'Older']);
    });
  });
}
