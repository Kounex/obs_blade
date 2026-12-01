import 'dart:async';

import 'package:mobx/mobx.dart';
import 'package:obs_blade/models/enums/chat_type.dart';
import 'package:obs_blade/types/classes/chat/stream_info.dart';
import 'package:obs_blade/utils/stream_info/obs_chapter_port.dart';
import 'package:obs_blade/utils/kick/kick_stream_info_service.dart'
    show kKickTagRules;
import 'package:obs_blade/utils/stream_info/stream_info_backend.dart';
import 'package:obs_blade/utils/stream_info/stream_title_history.dart';
import 'package:obs_blade/utils/twitch/twitch_stream_info_service.dart'
    show kTwitchContentLabels, kTwitchTagRules;

/// A scriptable [StreamInfoBackend]. [session] / [accessState] are MobX
/// observables like the stores' auth state, so the panel's reaction
/// follows a sign-in / sign-out the way it does in the app. Each call
/// answers from its `*Answer` (a value or a [StreamToolException] to
/// throw) - or waits on its `*Gate` first, to land late. The extra
/// fields follow the real backends (Twitch: tags, labels, branded; Kick:
/// tags; YouTube: description, tags with the 500-character budget and a
/// category list); a load answer without them shows none of their
/// sections where the platform's answer must say (labels, branded).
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

  /// YouTube's `videoCategories.list` (assignable ones)
  Object categoriesAnswer = const <StreamCategory>[
    StreamCategory(id: '20', name: 'Gaming'),
    StreamCategory(id: '22', name: 'People & Blogs'),
    StreamCategory(id: '24', name: 'Entertainment'),
  ];

  Completer<void>? loadGate;
  Completer<void>? saveGate;
  Completer<void>? searchGate;
  Completer<void>? markerGate;
  Completer<void>? categoriesGate;

  int loads = 0;
  final List<StreamInfoEdit> saves = [];
  final List<String> searches = [];
  final List<String?> markers = [];
  int categoryLists = 0;

  void signInAs(String? key, {StreamInfoAccess? access}) => runInAction(() {
    this.session.value = key;
    this.accessState.value =
        access ??
        (key == null ? StreamInfoAccess.signedOut : StreamInfoAccess.ready);
  });

  @override
  bool get supportsMarkers => this.platform == ChatType.Twitch;

  @override
  StreamCategoryInput get categoryInput => this.platform == ChatType.YouTube
      ? StreamCategoryInput.list
      : StreamCategoryInput.search;

  /// Like the real backends: YouTube refuses `<` / `>`, the others have
  /// no rule beyond the length
  @override
  String? titleRuleProblem(String title) =>
      this.platform == ChatType.YouTube &&
          (title.contains('<') || title.contains('>'))
      ? 'YouTube titles can\'t contain < or >'
      : null;

  @override
  StreamTagRules? get tagRules => switch (this.platform) {
    ChatType.Twitch => kTwitchTagRules,
    ChatType.Kick => kKickTagRules,
    ChatType.YouTube => kYouTubeTagRules,
    _ => null,
  };

  @override
  List<StreamContentLabel> get contentLabelOptions =>
      this.platform == ChatType.Twitch ? kTwitchContentLabels : const [];

  @override
  bool get supportsBrandedContent => this.platform == ChatType.Twitch;

  @override
  bool get supportsDescription => this.platform == ChatType.YouTube;

  @override
  int? get descriptionMaxBytes =>
      this.platform == ChatType.YouTube ? kYouTubeDescriptionMaxBytes : null;

  @override
  String? descriptionProblem(String description) =>
      this.platform == ChatType.YouTube
      ? youTubeDescriptionProblem(description)
      : null;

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
  Future<void> save(StreamInfoEdit edit) async {
    this.saves.add(edit);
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
  Future<List<StreamCategory>> listCategories() {
    this.categoryLists++;
    return this._answer(this.categoriesAnswer, this.categoriesGate);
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

/// A [StreamTitleHistory] that only notes what the controller records
/// (no settings box)
class RecordingTitleHistory extends StreamTitleHistory {
  final List<String> recorded = [];

  @override
  Future<void> record(String title) async => this.recorded.add(title);
}
