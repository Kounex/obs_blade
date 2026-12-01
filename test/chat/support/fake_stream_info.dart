import 'dart:async';

import 'package:mobx/mobx.dart';
import 'package:obs_blade/models/enums/chat_type.dart';
import 'package:obs_blade/types/classes/chat/stream_info.dart';
import 'package:obs_blade/utils/stream_info/obs_chapter_port.dart';
import 'package:obs_blade/utils/stream_info/stream_info_backend.dart';

/// A scriptable [StreamInfoBackend]. [session] / [accessState] are MobX
/// observables like the stores' auth state, so the panel's reaction
/// follows a sign-in / sign-out the way it does in the app. Each call
/// answers from its `*Answer` (a value or a [StreamToolException] to
/// throw) - or waits on its `*Gate` first, to land late.
class FakeStreamInfoBackend implements StreamInfoBackend {
  @override
  final ChatType platform;

  final Observable<String?> session;
  final Observable<StreamInfoAccess> accessState;

  @override
  final int? titleMaxLength;

  @override
  final bool readsWithoutScope;

  FakeStreamInfoBackend({
    this.platform = ChatType.Twitch,
    String? session = 'user-1',
    StreamInfoAccess access = StreamInfoAccess.ready,
    this.titleMaxLength = 140,
    this.readsWithoutScope = true,
  }) : session = Observable<String?>(session),
       accessState = Observable<StreamInfoAccess>(access);

  Object loadAnswer = const StreamInfoSnapshot(
    title: 'Speedrun night',
    category: StreamCategory(id: '1', name: 'Celeste'),
    isLive: true,
  );
  Object? saveAnswer;
  Object searchAnswer = const <StreamCategory>[
    StreamCategory(id: '509658', name: 'Just Chatting'),
    StreamCategory(id: '2', name: 'Just Dance'),
  ];
  Object markerAnswer = 244;

  Completer<void>? loadGate;
  Completer<void>? saveGate;
  Completer<void>? searchGate;
  Completer<void>? markerGate;

  int loads = 0;
  final List<({String? title, StreamCategory? category})> saves = [];
  final List<String> searches = [];
  final List<String?> markers = [];

  void signInAs(String? key, {StreamInfoAccess? access}) => runInAction(() {
    this.session.value = key;
    this.accessState.value =
        access ??
        (key == null ? StreamInfoAccess.signedOut : StreamInfoAccess.ready);
  });

  @override
  bool get supportsMarkers => this.platform == ChatType.Twitch;

  @override
  bool get supportsCategory => this.platform != ChatType.YouTube;

  @override
  String? titleRuleProblem(String title) => null;

  @override
  String? get sessionKey => this.session.value;

  @override
  StreamInfoAccess get access => this.accessState.value;

  Future<T> _answer<T>(Object answer, Completer<void>? gate) async {
    if (gate != null) await gate.future;
    if (answer is StreamToolException) throw answer;
    return answer as T;
  }

  @override
  Future<StreamInfoSnapshot> load() {
    this.loads++;
    return this._answer(this.loadAnswer, this.loadGate);
  }

  @override
  Future<void> save({String? title, StreamCategory? category}) async {
    this.saves.add((title: title, category: category));
    final gate = this.saveGate;
    if (gate != null) await gate.future;
    if (this.saveAnswer case final StreamToolException error) throw error;
  }

  @override
  Future<List<StreamCategory>> searchCategories(String query) {
    this.searches.add(query);
    return this._answer(this.searchAnswer, this.searchGate);
  }

  @override
  Future<int?> createMarker(String? description) {
    this.markers.add(description);
    return this._answer(this.markerAnswer, this.markerGate);
  }
}

/// A scriptable [ObsChapterPort] - [stateValue] is observable like the
/// dashboard's recording flags.
class FakeObsChapterPort implements ObsChapterPort {
  final Observable<ObsChapterState> stateValue;

  FakeObsChapterPort([ObsChapterState state = ObsChapterState.notConnected])
    : stateValue = Observable<ObsChapterState>(state);

  ObsChapterResult answer = ObsChapterResult.added;
  Completer<void>? gate;
  final List<String?> chapters = [];

  @override
  ObsChapterState get state => this.stateValue.value;

  @override
  Future<ObsChapterResult> addChapter(String? name) async {
    this.chapters.add(name);
    final gate = this.gate;
    if (gate != null) await gate.future;
    return this.answer;
  }
}
