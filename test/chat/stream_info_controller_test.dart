import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:obs_blade/models/enums/chat_type.dart';
import 'package:obs_blade/types/classes/chat/stream_info.dart';
import 'package:obs_blade/types/classes/obs_request_ack.dart';
import 'package:obs_blade/types/enums/request_type.dart';
import 'package:obs_blade/utils/stream_info/obs_chapter_port.dart';
import 'package:obs_blade/utils/stream_info/stream_info_backend.dart';
import 'package:obs_blade/utils/stream_info/stream_info_controller.dart';

import 'support/fake_stream_info.dart';

void main() {
  late FakeStreamInfoBackend backend;
  late StreamInfoController controller;
  var created = false;

  late FakeObsChapterPort obs;
  late RecordingTitleHistory history;

  StreamInfoController make({StreamInfoAccess? access}) {
    if (access != null) backend.accessState.value = access;
    return controller = StreamInfoController(
      backend,
      obs: obs,
      titleHistory: history,
    )..syncSession();
  }

  setUp(() {
    backend = FakeStreamInfoBackend();
    obs = FakeObsChapterPort();
    history = RecordingTitleHistory();
    created = false;
  });
  tearDown(() {
    if (created) controller.dispose();
  });

  group('load', () {
    test('fills info and the title draft', () async {
      make();
      expect(controller.loading, isTrue);
      await pumpEventQueue();
      expect(controller.info?.title, 'Speedrun night');
      expect(controller.titleDraft, 'Speedrun night');
      expect(controller.isDirty, isFalse);
      expect(controller.canSave, isFalse);
    });

    test('signed out: nothing loads; Twitch missing scope reads only; '
        'Kick missing scope / not granted read nothing', () async {
      make(access: StreamInfoAccess.signedOut);
      expect(backend.loads, 0);
      controller.dispose();

      make(access: StreamInfoAccess.missingScope);
      await pumpEventQueue();
      expect(backend.loads, 1);
      expect(controller.canRead, isTrue);
      expect(controller.canEdit, isFalse);
      expect(controller.canSave, isFalse);
      controller.dispose();

      backend = FakeStreamInfoBackend(
        platform: ChatType.Kick,
        readsWithoutScope: false,
        titleMaxLength: null,
      );
      make(access: StreamInfoAccess.missingScope);
      expect(controller.canRead, isFalse);
      controller.dispose();
      make(access: StreamInfoAccess.scopeNotGranted);
      expect(controller.canRead, isFalse);
      expect(backend.loads, 0);
    });

    test('a failure keeps the error (429 worded), retry loads again', () async {
      backend.loadAnswer = const StreamToolException(
        StreamToolFailure.rateLimited,
      );
      make();
      await pumpEventQueue();
      expect(controller.loadError?.kind, StreamToolFailure.rateLimited);
      expect(
        streamToolFailureText(ChatType.Twitch, controller.loadError!),
        contains('wait a moment'),
      );

      backend.loadAnswer = const StreamInfoSnapshot(title: 'Back');
      await controller.load();
      expect(controller.loadError, isNull);
      expect(controller.info?.title, 'Back');
    });

    test('a load answer from a signed-out session is dropped; the new '
        'session loads its own', () async {
      final gate = backend.loadGate = Completer<void>();
      make();
      await pumpEventQueue();

      backend
        ..signInAs('user-2')
        ..loadGate = null
        ..loadAnswer = const StreamInfoSnapshot(title: 'Second account');
      controller.syncSession();
      await pumpEventQueue();
      expect(controller.info?.title, 'Second account');

      /// The first session's answer lands late - ignored
      gate.complete();
      await pumpEventQueue();
      expect(controller.info?.title, 'Second account');
    });

    test('a sign-in with the scopes (scope upgrade) resets and reloads; '
        'the same state twice does nothing', () async {
      make(access: StreamInfoAccess.missingScope);
      await pumpEventQueue();
      expect(backend.loads, 1);
      controller.syncSession();
      expect(backend.loads, 1);

      backend.accessState.value = StreamInfoAccess.ready;
      controller.syncSession();
      await pumpEventQueue();
      expect(backend.loads, 2);
      expect(controller.canEdit, isTrue);
    });
  });

  group('title history', () {
    test('a save that changed the title records it (trimmed); the problem '
        'check works on any text', () async {
      make();
      await pumpEventQueue();
      controller.setTitle('  New title  ');
      await controller.save();
      expect(history.recorded, ['New title']);
      expect(controller.titleProblemFor('x' * 141), contains('140'));
      expect(controller.titleProblemFor('  '), 'The title can\'t be empty');
      expect(controller.titleProblemFor('Fine'), isNull);
    });

    test('nothing recorded: a refused save, a save without a title change, '
        'a title that only differs in outer spaces', () async {
      make();
      await pumpEventQueue();
      backend.saveAnswer = const StreamToolException(
        StreamToolFailure.rateLimited,
      );
      controller.setTitle('Refused');
      await controller.save();
      expect(controller.saveError, isNotNull);
      expect(history.recorded, isEmpty);

      backend.saveAnswer = null;
      controller
        ..setTitle('Speedrun night')
        ..pickCategory(const StreamCategory(id: '2', name: 'Just Dance'));
      await controller.save();
      expect(backend.saves.last.title, isNull);
      expect(history.recorded, isEmpty);

      controller.setTitle('  Speedrun night ');
      expect(controller.isDirty, isFalse);
      await controller.save();
      expect(history.recorded, isEmpty);
    });

    test('the sheet closed while the save was out: the platform took the '
        'title, so it is recorded', () async {
      make();
      await pumpEventQueue();
      final gate = backend.saveGate = Completer<void>();
      controller.setTitle('Closed mid-save');
      final saving = controller.save();
      controller.dispose();
      gate.complete();
      await saving;
      expect(history.recorded, ['Closed mid-save']);
    });
  });

  group('edit + save', () {
    test('only the changed fields go out; info follows; "saved"', () async {
      make();
      await pumpEventQueue();
      controller.pickCategory(
        const StreamCategory(id: '509658', name: 'Just Chatting'),
      );
      expect(controller.isDirty, isTrue);
      expect(controller.canSave, isTrue);

      final saving = controller.save();
      expect(controller.saving, isTrue);
      expect(controller.canSave, isFalse);
      await saving;

      expect(backend.saves.single.title, isNull);
      expect(backend.saves.single.category?.id, '509658');
      expect(controller.info?.category?.name, 'Just Chatting');
      expect(controller.saved, isTrue);
      expect(controller.isDirty, isFalse);
    });

    test('title rules: not empty, <= the platform max; whitespace '
        'trimmed', () async {
      make();
      await pumpEventQueue();
      controller.setTitle('   ');
      expect(controller.titleProblem, 'The title can\'t be empty');
      expect(controller.canSave, isFalse);
      controller.setTitle('x' * 141);
      expect(controller.titleProblem, contains('140'));
      expect(controller.canSave, isFalse);
      controller.setTitle('  New title  ');
      expect(controller.canSave, isTrue);
      await controller.save();
      expect(backend.saves.single.title, 'New title');
      expect(controller.titleDraft, 'New title');
    });

    test('a refusal keeps the draft and says why (400 with its '
        'message, 401 sign in again)', () async {
      make();
      await pumpEventQueue();
      backend.saveAnswer = const StreamToolException(
        StreamToolFailure.invalid,
        detail: 'Title exceeds the 140 character limit.',
      );
      controller.setTitle('Edited');
      await controller.save();
      expect(controller.saveError?.kind, StreamToolFailure.invalid);
      expect(controller.titleDraft, 'Edited');
      expect(controller.info?.title, 'Speedrun night');
      expect(
        streamToolFailureText(ChatType.Twitch, controller.saveError!),
        'Twitch didn\'t accept this: Title exceeds the 140 character limit.',
      );
      expect(
        streamToolFailureText(
          ChatType.Kick,
          const StreamToolException(StreamToolFailure.signInAgain),
        ),
        contains('sign in to Kick again'),
      );

      /// Typing clears the error
      controller.setTitle('Edited again');
      expect(controller.saveError, isNull);
    });

    test('typing during a save keeps the newer text as a draft', () async {
      make();
      await pumpEventQueue();
      final gate = backend.saveGate = Completer<void>();
      controller.setTitle('First');
      final saving = controller.save();
      controller.setTitle('First, then more');
      gate.complete();
      await saving;
      expect(controller.info?.title, 'First');
      expect(controller.titleDraft, 'First, then more');
      expect(controller.saved, isFalse);
      expect(controller.isDirty, isTrue);
    });

    test('discard puts the platform\'s values back', () async {
      make();
      await pumpEventQueue();
      controller
        ..setTitle('Edited')
        ..pickCategory(const StreamCategory(id: '2', name: 'Just Dance'))
        ..discard();
      expect(controller.titleDraft, 'Speedrun night');
      expect(controller.isDirty, isFalse);
    });
  });

  group('extra fields (tags, content labels, branded)', () {
    const full = StreamInfoSnapshot(
      title: 'Speedrun night',
      category: StreamCategory(id: '1', name: 'Celeste'),
      isLive: true,
      tags: ['English', 'Speedrun'],
      contentLabels: {'Gambling', 'MatureGame'},
      brandedContent: false,
    );

    setUp(() => backend.loadAnswer = full);

    test('drafts fill from the load; only settable labels are toggles; '
        'nothing dirty', () async {
      make();
      await pumpEventQueue();
      expect(controller.tagsDraft, ['English', 'Speedrun']);
      expect(controller.contentLabelsDraft, {'Gambling'});
      expect(controller.brandedContentDraft, isFalse);
      expect(controller.supportsTags, isTrue);
      expect(controller.supportsContentLabels, isTrue);
      expect(controller.supportsBrandedContent, isTrue);
      expect(controller.isDirty, isFalse);

      /// MatureGame can't be switched by the user
      controller.setContentLabel('MatureGame', false);
      expect(controller.isDirty, isFalse);
    });

    test('each field on its own makes the sheet dirty; back to the '
        'platform\'s value is clean again (value equality)', () async {
      make();
      await pumpEventQueue();
      controller.setTags(['English', 'Speedrun', 'Chill']);
      expect(controller.tagsChanged, isTrue);
      expect(controller.canSave, isTrue);
      controller.setTags(['English', 'Speedrun']);
      expect(controller.isDirty, isFalse);

      controller.setContentLabel('SexualThemes', true);
      expect(controller.contentLabelsChanged, isTrue);
      controller.setContentLabel('SexualThemes', false);
      expect(controller.isDirty, isFalse);

      controller.setBrandedContent(true);
      expect(controller.brandedContentChanged, isTrue);
      controller.setBrandedContent(false);
      expect(controller.isDirty, isFalse);
    });

    test('a save sends only the changed fields in one call; labels as the '
        'full set of settable ones on; MatureGame stays; "saved"', () async {
      make();
      await pumpEventQueue();
      controller
        ..setContentLabel('Gambling', false)
        ..setContentLabel('ViolentGraphic', true)
        ..setBrandedContent(true);
      await controller.save();

      final edit = backend.saves.single;
      expect(edit.title, isNull);
      expect(edit.category, isNull);
      expect(edit.tags, isNull);
      expect(edit.contentLabels, {'ViolentGraphic'});
      expect(edit.brandedContent, isTrue);
      expect(controller.info?.contentLabels, {'MatureGame', 'ViolentGraphic'});
      expect(controller.info?.brandedContent, isTrue);
      expect(controller.info?.tags, ['English', 'Speedrun']);
      expect(controller.saved, isTrue);
      expect(controller.isDirty, isFalse);
    });

    test('removing every tag sends an empty list', () async {
      make();
      await pumpEventQueue();
      controller.setTags(const []);
      await controller.save();
      expect(backend.saves.single.tags, isEmpty);
      expect(backend.saves.single.contentLabels, isNull);
      expect(controller.info?.tags, isEmpty);
    });

    test('edits made while the save is out stay as drafts; the sent ones '
        'are clean', () async {
      make();
      await pumpEventQueue();
      final gate = backend.saveGate = Completer<void>();
      controller
        ..setTitle('New title')
        ..setTags(['English']);
      final saving = controller.save();
      controller
        ..setTags(['English', 'Chill'])
        ..setBrandedContent(true);
      gate.complete();
      await saving;

      expect(backend.saves.single.tags, ['English']);
      expect(backend.saves.single.brandedContent, isNull);
      expect(controller.info?.title, 'New title');
      expect(controller.info?.tags, ['English']);
      expect(controller.tagsDraft, ['English', 'Chill']);
      expect(controller.brandedContentDraft, isTrue);
      expect(controller.saved, isFalse);
      expect(controller.isDirty, isTrue);

      /// The next save sends just what's still different
      await controller.save();
      expect(backend.saves.last.title, isNull);
      expect(backend.saves.last.tags, ['English', 'Chill']);
      expect(backend.saves.last.brandedContent, isTrue);
    });

    test('a refused save keeps every draft', () async {
      make();
      await pumpEventQueue();
      backend.saveAnswer = const StreamToolException(
        StreamToolFailure.invalid,
        detail: 'One or more tags in the tags field failed AutoMod review.',
      );
      controller
        ..setTags(['English', 'Rude'])
        ..setContentLabel('ProfanityVulgarity', true);
      await controller.save();
      expect(controller.saveError?.kind, StreamToolFailure.invalid);
      expect(controller.tagsDraft, ['English', 'Rude']);
      expect(controller.contentLabelsDraft, {'Gambling', 'ProfanityVulgarity'});
      expect(controller.info?.tags, ['English', 'Speedrun']);
    });

    test('discard puts every field back', () async {
      make();
      await pumpEventQueue();
      controller
        ..setTitle('Edited')
        ..setTags(const [])
        ..setContentLabel('Gambling', false)
        ..setBrandedContent(true)
        ..discard();
      expect(controller.isDirty, isFalse);
      expect(controller.tagsDraft, ['English', 'Speedrun']);
      expect(controller.contentLabelsDraft, {'Gambling'});
      expect(controller.brandedContentDraft, isFalse);
    });

    test('an answer without labels / branded shows neither (no "all '
        'off" sent back); unknown tags start empty and only a change '
        'is sent', () async {
      backend.loadAnswer = const StreamInfoSnapshot(title: 'T');
      make();
      await pumpEventQueue();
      expect(controller.supportsContentLabels, isFalse);
      expect(controller.supportsBrandedContent, isFalse);
      expect(controller.supportsTags, isTrue);
      expect(controller.tagsDraft, isEmpty);
      expect(controller.isDirty, isFalse);
      controller.setTags(['english']);
      await controller.save();
      expect(backend.saves.single.tags, ['english']);
      expect(backend.saves.single.contentLabels, isNull);
      expect(backend.saves.single.brandedContent, isNull);
    });

    test('Kick: tags only; YouTube: tags, no labels / branded', () async {
      backend = FakeStreamInfoBackend(
        platform: ChatType.Kick,
        titleMaxLength: null,
        readsWithoutScope: false,
      )..loadAnswer = full;
      make();
      await pumpEventQueue();
      expect(controller.supportsTags, isTrue);
      expect(controller.supportsContentLabels, isFalse);
      expect(controller.supportsBrandedContent, isFalse);
      controller.setContentLabel('SexualThemes', true);
      controller.setBrandedContent(true);
      expect(controller.isDirty, isFalse);
      controller.dispose();

      backend = FakeStreamInfoBackend(platform: ChatType.YouTube)
        ..loadAnswer = full;
      make();
      await pumpEventQueue();
      expect(controller.supportsTags, isTrue);
      expect(controller.supportsContentLabels, isFalse);
      expect(controller.supportsBrandedContent, isFalse);
      controller.setContentLabel('SexualThemes', true);
      controller.setBrandedContent(true);
      expect(controller.isDirty, isFalse);
    });

    test('a live check (raid "Check again") and a not-live marker keep '
        'the extra fields', () async {
      make();
      await pumpEventQueue();
      backend.loadAnswer = const StreamInfoSnapshot(title: 'x', isLive: false);
      await controller.refreshLive();
      expect(controller.info?.isLive, isFalse);
      expect(controller.info?.tags, ['English', 'Speedrun']);
      expect(controller.info?.contentLabels, {'Gambling', 'MatureGame'});
      expect(controller.info?.brandedContent, isFalse);
      expect(controller.info?.title, 'Speedrun night');

      backend
        ..loadAnswer = full
        ..markerAnswer = const StreamToolException(StreamToolFailure.notLive);
      await controller.load();
      await controller.addMarker('');
      expect(controller.info?.isLive, isFalse);
      expect(controller.info?.tags, ['English', 'Speedrun']);
      expect(controller.info?.contentLabels, {'Gambling', 'MatureGame'});
      expect(controller.info?.brandedContent, isFalse);
    });
  });

  group('category search', () {
    test('< 2 characters asks nothing; only the newest answer shows; '
        'picking clears the search', () async {
      make();
      await pumpEventQueue();
      await controller.search('j');
      expect(backend.searches, isEmpty);

      final slow = backend.searchGate = Completer<void>();
      final first = controller.search('ju');
      backend.searchGate = null;
      backend.searchAnswer = const <StreamCategory>[
        StreamCategory(id: '509658', name: 'Just Chatting'),
      ];
      await controller.search('just c');
      expect(controller.results.single.name, 'Just Chatting');

      /// The older query's answer (two hits) lands late - ignored
      backend.searchAnswer = const <StreamCategory>[];
      slow.complete();
      await first;
      expect(controller.results, hasLength(1));

      controller.pickCategory(controller.results.single);
      expect(controller.query, isEmpty);
      expect(controller.results, isEmpty);
    });

    test('a failed search shows its error and no stale hits', () async {
      make();
      await pumpEventQueue();
      await controller.search('ce');
      expect(controller.results, isNotEmpty);
      backend.searchAnswer = const StreamToolException(
        StreamToolFailure.failed,
      );
      await controller.search('cel');
      expect(controller.results, isEmpty);
      expect(controller.searchError?.kind, StreamToolFailure.failed);
    });
  });

  group('marker + chapter', () {
    test('live, OBS not connected: a Twitch marker with the note; no OBS '
        'line', () async {
      make();
      await pumpEventQueue();
      expect(controller.markerActionEnabled, isTrue);
      await controller.addMarker('  big play  ');
      expect(backend.markers, ['big play']);
      expect(obs.chapters, isEmpty);
      final outcome = controller.markerOutcome!;
      expect(outcome.platformOk, isTrue);
      expect(outcome.positionSeconds, 244);
      expect(outcome.obs, isNull);
      expect(formatStreamPosition(244), '4:04');
      expect(formatStreamPosition(3723), '1:02:03');
    });

    test('live + recording: both asked at once, each result kept (marker '
        'refused for no VOD, chapter added)', () async {
      obs.stateValue.value = ObsChapterState.ready;
      backend.markerAnswer = const StreamToolException(StreamToolFailure.noVod);
      make();
      await pumpEventQueue();
      final gate = obs.gate = Completer<void>();
      final running = controller.addMarker('');
      await pumpEventQueue();
      expect(controller.markerRunning, isTrue);
      expect(controller.markerActionEnabled, isFalse);
      expect(backend.markers, [null], reason: 'asked before OBS answered');
      gate.complete();
      await running;

      final outcome = controller.markerOutcome!;
      expect(outcome.platformOk, isFalse);
      expect(outcome.platformError?.kind, StreamToolFailure.noVod);
      expect(outcome.obs, ObsChapterResult.added);
      expect(obs.chapters, [null]);
      expect(
        streamToolFailureText(ChatType.Twitch, outcome.platformError!),
        contains('Store past broadcasts'),
      );
    });

    test('not live, not recording: disabled; not live but recording: only '
        'the chapter, the Twitch line says why', () async {
      backend.loadAnswer = const StreamInfoSnapshot(title: 't', isLive: false);
      make();
      await pumpEventQueue();
      expect(controller.markerActionEnabled, isFalse);
      await controller.addMarker('x');
      expect(controller.markerOutcome, isNull);

      obs.stateValue.value = ObsChapterState.ready;
      expect(controller.markerActionEnabled, isTrue);
      await controller.addMarker('x');
      expect(backend.markers, isEmpty);
      expect(
        controller.markerOutcome?.platformError?.kind,
        StreamToolFailure.notLive,
      );
      expect(controller.markerOutcome?.obs, ObsChapterResult.added);
    });

    test('a marker refused as not live marks the stream offline', () async {
      backend.markerAnswer = const StreamToolException(
        StreamToolFailure.notLive,
      );
      make();
      await pumpEventQueue();
      await controller.addMarker('');
      expect(controller.info?.isLive, isFalse);
      expect(controller.markerActionEnabled, isFalse);
    });

    test(
      'OBS connected but paused / old OBS: the chapter line says so',
      () async {
        obs
          ..stateValue.value = ObsChapterState.paused
          ..answer = ObsChapterResult.paused;
        make();
        await pumpEventQueue();
        await controller.addMarker('');
        expect(controller.markerOutcome?.platformOk, isTrue);
        expect(
          obsChapterResultText(controller.markerOutcome?.obs),
          contains('paused'),
        );
        expect(
          obsChapterResultText(ObsChapterResult.unsupportedFormat),
          'Chapter not supported by this recording format (Hybrid MP4 or '
          'Hybrid MOV only)',
        );
        expect(obsChapterResultText(ObsChapterResult.notConnected), isNull);
      },
    );

    test('a result landing after a sign-out is dropped', () async {
      make();
      await pumpEventQueue();
      final gate = backend.markerGate = Completer<void>();
      final running = controller.addMarker('');
      backend.signInAs(null);
      controller.syncSession();
      gate.complete();
      await running;
      expect(controller.markerOutcome, isNull);
      expect(controller.markerRunning, isFalse);
    });
  });

  group('obsChapterResultFor (obs-websocket RequestStatus codes)', () {
    test('success, 501 not recording, 702 unsupported output, 204 unknown '
        'request, no answer', () {
      const type = RequestType.CreateRecordChapter;
      expect(
        obsChapterResultFor(const ObsRequestAck.success(type)),
        ObsChapterResult.added,
      );
      expect(
        obsChapterResultFor(const ObsRequestAck.rejected(type, 501, null)),
        ObsChapterResult.notRecording,
      );
      expect(
        obsChapterResultFor(
          const ObsRequestAck.rejected(
            type,
            702,
            'Verify that the output being used supports chapter markers.',
          ),
        ),
        ObsChapterResult.unsupportedFormat,
      );
      expect(
        obsChapterResultFor(const ObsRequestAck.rejected(type, 204, null)),
        ObsChapterResult.unsupportedObs,
      );
      expect(
        obsChapterResultFor(const ObsRequestAck.connectionLost(type)),
        ObsChapterResult.noAnswer,
      );
    });

    test('the live port without an OBS session says not connected and '
        'sends nothing', () async {
      const port = LiveObsChapterPort();
      expect(port.state, ObsChapterState.notConnected);
      expect(await port.addChapter('x'), ObsChapterResult.notConnected);
    });
  });
}
