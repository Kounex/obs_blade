import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../models/enums/chat_type.dart';
import '../../types/classes/chat/stream_info.dart';
import '../general_helper.dart';
import 'obs_chapter_port.dart';
import 'stream_info_backend.dart';
import 'stream_title_history.dart';

/// A marker's note: Twitch takes a description of up to 140 characters
/// (Create Stream Marker); the same text names the OBS chapter.
const int kStreamMarkerNoteMaxLength = 140;

/// What one tap on "Add marker" did - each side reported on its own.
class StreamMarkerOutcome {
  /// The platform marker: null when the sheet didn't ask (no markers on
  /// this platform); [platformError] when it was refused or skipped
  final bool? platformOk;
  final int? positionSeconds;
  final StreamToolException? platformError;

  /// The OBS chapter: null when OBS isn't connected (nothing to say)
  final ObsChapterResult? obs;

  const StreamMarkerOutcome({
    this.platformOk,
    this.positionSeconds,
    this.platformError,
    this.obs,
  });
}

/// State of one platform's stream info panel: load, edit (title,
/// category and the extra fields the backend supports - tags, content
/// labels, branded content, description - each with its own draft; a
/// save sends only the changed ones in one request), category search and
/// the marker action. Every answer
/// that comes back after an await is checked against the session it was
/// asked for (sign-out, another account, the panel gone) and dropped when
/// stale. Never throws; failures land in the `*Error` fields and in
/// Settings → Logs.
class StreamInfoController extends ChangeNotifier {
  final StreamInfoBackend backend;
  final ObsChapterPort obs;

  /// Where a saved title is recorded (the title picker's recent titles)
  final StreamTitleHistory titleHistory;

  StreamInfoController(
    this.backend, {
    ObsChapterPort? obs,
    StreamTitleHistory? titleHistory,
  }) : obs = obs ?? const LiveObsChapterPort(),
       titleHistory = titleHistory ?? StreamTitleHistory();

  /// Bumped by [syncSession] resets and [dispose] - in-flight answers of
  /// an older epoch are dropped
  int _epoch = 0;
  int _loadGeneration = 0;
  int _searchGeneration = 0;
  bool _disposed = false;

  /// (session, access) the shown state belongs to
  String? _syncedFor;

  bool loading = false;
  StreamToolException? loadError;
  StreamInfoSnapshot? info;

  String titleDraft = '';

  /// A category picked but not saved yet (null = unchanged)
  StreamCategory? categoryDraft;

  /// The tags as edited (filled from [info]; an unknown list starts empty)
  List<String> tagsDraft = const [];

  /// The settable content labels that are on, as edited
  Set<String> contentLabelsDraft = const {};

  /// The branded-content flag as edited (null while [info] doesn't say)
  bool? brandedContentDraft;

  String descriptionDraft = '';

  bool saving = false;
  StreamToolException? saveError;

  /// The last save went through and nothing was edited since
  bool saved = false;

  String query = '';
  bool searching = false;
  List<StreamCategory> results = const [];
  StreamToolException? searchError;

  bool markerRunning = false;
  StreamMarkerOutcome? markerOutcome;

  /// The categories a [StreamCategoryInput.list] backend offers - asked
  /// once a sheet, after the first successful load (the current
  /// category's name is in it). Kept across session changes: it depends
  /// on the device's region, not the account. Null until it arrived.
  List<StreamCategory>? categoryOptions;
  bool categoryOptionsLoading = false;
  StreamToolException? categoryOptionsError;

  StreamInfoAccess get access => this.backend.access;

  bool get canEdit => this.access == StreamInfoAccess.ready;

  /// Title / category can be shown (read-only without the scopes where
  /// the platform allows it)
  bool get canRead =>
      this.canEdit ||
      (this.access == StreamInfoAccess.missingScope &&
          this.backend.readsWithoutScope);

  /// Follows the session: on sign-in / sign-out / another account / a
  /// scope upgrade the panel's state is reset and reloaded. Called by the
  /// sheet (which owns the controller) whenever the platform store's auth
  /// state changes (and once at start).
  void syncSession() {
    final key = '${this.backend.sessionKey}|${this.access.name}';
    if (key == this._syncedFor) return;
    this._syncedFor = key;
    this._epoch++;
    this
      ..loading = false
      ..loadError = null
      ..info = null
      ..titleDraft = ''
      ..categoryDraft = null
      ..tagsDraft = const []
      ..contentLabelsDraft = const {}
      ..brandedContentDraft = null
      ..descriptionDraft = ''
      ..saving = false
      ..saveError = null
      ..saved = false
      ..query = ''
      ..searching = false
      ..results = const []
      ..searchError = null
      ..markerRunning = false
      ..markerOutcome = null
      ..checkingLive = false
      /// The category list stays (region, not account); a failure is
      /// asked again with the new session's first load
      ..categoryOptionsError = null;
    if (this.canRead) {
      this.load();
    } else {
      this._notify();
    }
  }

  /// Whether an answer asked at ([epoch], [session]) still belongs here
  bool _current(int epoch, String? session) =>
      !this._disposed &&
      epoch == this._epoch &&
      session == this.backend.sessionKey;

  void _notify() {
    if (!this._disposed) this.notifyListeners();
  }

  void _log(String what, StreamToolException e) {
    /// Normal states, not failures
    if (e.kind == StreamToolFailure.notLive ||
        e.kind == StreamToolFailure.tooEarly) {
      return;
    }
    GeneralHelper.logFailure('${this.backend.platform.text} $what', e);
  }

  Future<void> load() async {
    final epoch = this._epoch;
    final session = this.backend.sessionKey;
    final generation = ++this._loadGeneration;
    this
      ..loading = true
      ..loadError = null;
    this._notify();
    bool current() =>
        this._current(epoch, session) && generation == this._loadGeneration;
    try {
      final snapshot = await this.backend.load();
      if (!current()) return;
      this
        ..info = snapshot
        ..titleDraft = snapshot.title
        ..categoryDraft = null
        .._fillExtraDrafts(snapshot);
      if (this.categoryOptions == null && this.categoryOptionsError == null) {
        this.loadCategoryOptions();
      }
    } on StreamToolException catch (e) {
      if (!current()) return;
      this.loadError = e;
      this._log('stream info load failed', e);
    }
    this.loading = false;
    this._notify();
  }

  /// Asks for the category list ([StreamCategoryInput.list] backends
  /// only; once it arrived, never again). A failure is kept in
  /// [categoryOptionsError] - the picker offers this again as a retry;
  /// the rest of the panel works without it.
  Future<void> loadCategoryOptions() async {
    if (this.backend.categoryInput != StreamCategoryInput.list ||
        this.categoryOptions != null ||
        this.categoryOptionsLoading) {
      return;
    }
    this
      ..categoryOptionsLoading = true
      ..categoryOptionsError = null;
    this._notify();
    try {
      final options = await this.backend.listCategories();
      if (this._disposed) return;
      this.categoryOptions = List.unmodifiable(options);
    } on StreamToolException catch (e) {
      if (this._disposed) return;
      this.categoryOptionsError = e;
      this._log('category list failed', e);
    }
    this.categoryOptionsLoading = false;
    this._notify();
  }

  /// [category]'s name: from the category list when the id is there
  /// (YouTube's snapshot carries only the id), else the name it has
  String categoryName(StreamCategory category) {
    for (final option in this.categoryOptions ?? const <StreamCategory>[]) {
      if (option.id == category.id) return option.name;
    }
    return category.name;
  }

  /// [refreshLive] is out
  bool checkingLive = false;

  /// Re-reads the live state only (the raid's "Check again"): title /
  /// category drafts and the shown info stay. A failure leaves the old
  /// state.
  Future<void> refreshLive() async {
    if (this.info == null || this.checkingLive) return;
    final epoch = this._epoch;
    final session = this.backend.sessionKey;
    this.checkingLive = true;
    this._notify();
    try {
      final snapshot = await this.backend.load();
      if (!this._current(epoch, session)) return;
      this.info = this.info?.withLive(snapshot.isLive);
    } on StreamToolException catch (e) {
      if (!this._current(epoch, session)) return;
      this._log('live check failed', e);
    }
    this.checkingLive = false;
    this._notify();
  }

  String get _trimmedTitle => this.titleDraft.trim();

  /// Why the title can't be saved as typed, null when it can
  String? get titleProblem => this.titleProblemFor(this.titleDraft);

  /// Why [text] (trimmed) can't be this platform's title, null when it
  /// can - the title picker marks history entries with it
  String? titleProblemFor(String text) {
    final title = text.trim();
    if (title.isEmpty) return 'The title can\'t be empty';
    final max = this.backend.titleMaxLength;
    if (max != null && title.length > max) {
      return '${this.backend.platform.text} titles are up to $max characters';
    }
    return this.backend.titleRuleProblem(title);
  }

  /// The ids the user can switch (the platform sets the others)
  Set<String> get _settableLabels => {
    for (final label in this.backend.contentLabelOptions)
      if (label.settable) label.id,
  };

  /// The settable labels [snapshot] has on
  Set<String> _settableOn(StreamInfoSnapshot snapshot) =>
      snapshot.contentLabels?.intersection(this._settableLabels) ?? const {};

  /// Puts the extra fields' drafts back to [snapshot]
  void _fillExtraDrafts(StreamInfoSnapshot snapshot) => this
    ..tagsDraft = List.unmodifiable(snapshot.tags ?? const <String>[])
    ..contentLabelsDraft = Set.unmodifiable(this._settableOn(snapshot))
    ..brandedContentDraft = snapshot.brandedContent
    ..descriptionDraft = snapshot.description ?? '';

  bool get _titleChanged =>
      this.info != null && this._trimmedTitle != this.info!.title;

  bool get _categoryChanged =>
      this.categoryDraft != null && this.categoryDraft != this.info?.category;

  /// Tags editable here: the platform has them (an unknown list - Kick
  /// offline - can still be set; it replaces whatever is there)
  bool get supportsTags => this.backend.tagRules != null;

  bool get _tagsChanged =>
      this.supportsTags &&
      this.info != null &&
      !listEquals(this.tagsDraft, this.info!.tags ?? const <String>[]);

  /// Content labels shown: the platform has them and its answer said
  /// which are on (a missing list isn't sent back as "all off")
  bool get supportsContentLabels =>
      this.backend.contentLabelOptions.isNotEmpty &&
      this.info?.contentLabels != null;

  bool get _contentLabelsChanged =>
      this.supportsContentLabels &&
      !setEquals(this.contentLabelsDraft, this._settableOn(this.info!));

  /// The branded flag shown: the platform has it and its answer said
  bool get supportsBrandedContent =>
      this.backend.supportsBrandedContent && this.info?.brandedContent != null;

  bool get _brandedContentChanged =>
      this.supportsBrandedContent &&
      this.brandedContentDraft != this.info!.brandedContent;

  bool get supportsDescription =>
      this.backend.supportsDescription && this.info != null;

  bool get _descriptionChanged =>
      this.supportsDescription &&
      this.descriptionDraft != (this.info!.description ?? '');

  /// The description's size in UTF-8 bytes (what YouTube's limit counts)
  int get descriptionBytes => utf8.encode(this.descriptionDraft).length;

  /// Why the description can't be saved as typed - only once it was
  /// changed (a description set elsewhere goes back as it is)
  String? get descriptionProblem => this._descriptionChanged
      ? this.backend.descriptionProblem(this.descriptionDraft)
      : null;

  bool get tagsChanged => this._tagsChanged;
  bool get contentLabelsChanged => this._contentLabelsChanged;
  bool get brandedContentChanged => this._brandedContentChanged;
  bool get descriptionChanged => this._descriptionChanged;

  /// Why the tags can't be saved as they are, null when they can
  String? get tagsProblem => this.backend.tagRules?.listProblem(this.tagsDraft);

  bool get isDirty =>
      this._titleChanged ||
      this._categoryChanged ||
      this._tagsChanged ||
      this._contentLabelsChanged ||
      this._brandedContentChanged ||
      this._descriptionChanged;

  /// No changed field breaks a platform rule (a tag still being typed
  /// is checked when Save adds it)
  bool get draftsValid =>
      (!this._titleChanged || this.titleProblem == null) &&
      (!this._tagsChanged || this.tagsProblem == null) &&
      this.descriptionProblem == null;

  bool get canSave =>
      this.canEdit &&
      this.info != null &&
      this.isDirty &&
      !this.saving &&
      this.draftsValid;

  /// Every edit clears the last save's result
  void _edited() {
    this
      ..saved = false
      ..saveError = null;
    this._notify();
  }

  void setTitle(String title) {
    if (title == this.titleDraft) return;
    this.titleDraft = title;
    this._edited();
  }

  void pickCategory(StreamCategory category) {
    this
      ..categoryDraft = category
      ..query = ''
      ..results = const []
      ..searching = false
      ..searchError = null;
    this._searchGeneration++;
    this._edited();
  }

  /// The tags editor's list (it checks each tag against the backend's
  /// rules before it gets here)
  void setTags(List<String> tags) {
    if (listEquals(tags, this.tagsDraft)) return;
    this.tagsDraft = List.unmodifiable(tags);
    this._edited();
  }

  /// Switches the settable label [id] on or off
  void setContentLabel(String id, bool on) {
    if (!this._settableLabels.contains(id)) return;
    if (this.contentLabelsDraft.contains(id) == on) return;
    this.contentLabelsDraft = Set.unmodifiable(
      on
          ? {...this.contentLabelsDraft, id}
          : this.contentLabelsDraft.difference({id}),
    );
    this._edited();
  }

  void setBrandedContent(bool on) {
    if (this.brandedContentDraft == on) return;
    this.brandedContentDraft = on;
    this._edited();
  }

  void setDescription(String description) {
    if (description == this.descriptionDraft) return;
    this.descriptionDraft = description;
    this._edited();
  }

  /// Puts every field back to what the platform has
  void discard() {
    final info = this.info;
    if (info == null) return;
    this
      ..titleDraft = info.title
      ..categoryDraft = null
      .._fillExtraDrafts(info)
      ..saveError = null;
    this._notify();
  }

  /// The changed fields only
  StreamInfoEdit _edit() => StreamInfoEdit(
    title: this._titleChanged ? this._trimmedTitle : null,
    category: this._categoryChanged ? this.categoryDraft : null,
    tags: this._tagsChanged ? this.tagsDraft : null,
    contentLabels: this._contentLabelsChanged ? this.contentLabelsDraft : null,
    brandedContent: this._brandedContentChanged
        ? this.brandedContentDraft
        : null,
    description: this._descriptionChanged ? this.descriptionDraft : null,
  );

  Future<void> save() async {
    final info = this.info;
    if (!this.canSave || info == null) return;
    final epoch = this._epoch;
    final session = this.backend.sessionKey;
    final edit = this._edit();
    this
      ..saving = true
      ..saveError = null
      ..saved = false;
    this._notify();
    try {
      await this.backend.save(edit);

      /// The platform has the new title, whatever happened to the sheet
      /// meanwhile (closed, signed out) - it goes into the history first
      if (edit.title case final title?) {
        unawaited(this.titleHistory.record(title));
      }
      if (!this._current(epoch, session)) return;
      final updated = info.applying(edit, settableLabels: this._settableLabels);

      /// Edits made while the save was out stay in the drafts: a draft
      /// equal to what was sent is clean against [updated] by itself;
      /// the title is normalised (trimmed) only when it's still the sent
      /// one
      this
        ..info = updated
        ..titleDraft = this._trimmedTitle == updated.title
            ? updated.title
            : this.titleDraft
        ..categoryDraft = this.categoryDraft == edit.category
            ? null
            : this.categoryDraft
        ..saved = !this.isDirty;
    } on StreamToolException catch (e) {
      if (!this._current(epoch, session)) return;
      this.saveError = e;
      this._log('stream info save failed', e);
    }
    this.saving = false;
    this._notify();
  }

  /// Whether [saveTitle] would send [title]: signed in with the scopes,
  /// loaded, not saving, [title] within this platform's rules and not
  /// the title it has already
  bool canSaveTitle(String title) =>
      this.canEdit &&
      this.info != null &&
      !this.saving &&
      this.titleProblemFor(title) == null &&
      title.trim() != this.info!.title;

  /// Saves [title] alone (the sheet's "All" tab): the title draft becomes
  /// [title] and one edit with only the title goes out - whatever else is
  /// drafted on this tab (category, tags, labels, description) stays a
  /// draft and isn't sent. Returns null when the platform took it (also
  /// when the sheet closed or the session changed meanwhile - it's
  /// recorded in the history either way), the platform's refusal
  /// otherwise (kept in [saveError] too, the draft stays). Sends nothing
  /// and returns null unless [canSaveTitle] - callers check it first.
  Future<StreamToolException?> saveTitle(String title) async {
    final info = this.info;
    if (!this.canSaveTitle(title) || info == null) return null;
    final epoch = this._epoch;
    final session = this.backend.sessionKey;
    final edit = StreamInfoEdit(title: title.trim());
    this
      ..titleDraft = edit.title!
      ..saving = true
      ..saveError = null
      ..saved = false;
    this._notify();
    try {
      await this.backend.save(edit);
      unawaited(this.titleHistory.record(edit.title!));
      if (!this._current(epoch, session)) return null;

      /// Only the title is new; the other drafts compare against the
      /// rest of [info], unchanged - still dirty when they were
      this
        ..info = (this.info ?? info).applying(edit)
        ..saved = !this.isDirty;
    } on StreamToolException catch (e) {
      if (!this._current(epoch, session)) return e;
      this.saveError = e;
      this._log('stream title save failed', e);
      this.saving = false;
      this._notify();
      return e;
    }
    this.saving = false;
    this._notify();
    return null;
  }

  /// Category search for [text] (the panel debounces). Fewer than two
  /// characters clears the results; only the newest query's answer shows.
  Future<void> search(String text) async {
    final query = text.trim();
    final generation = ++this._searchGeneration;
    this
      ..query = query
      ..searchError = null;
    if (query.length < 2) {
      this
        ..results = const []
        ..searching = false;
      this._notify();
      return;
    }
    final epoch = this._epoch;
    final session = this.backend.sessionKey;
    this.searching = true;
    this._notify();
    bool current() =>
        this._current(epoch, session) && generation == this._searchGeneration;
    try {
      final hits = await this.backend.searchCategories(query);
      if (!current()) return;
      this.results = hits;
    } on StreamToolException catch (e) {
      if (!current()) return;
      this
        ..results = const []
        ..searchError = e;
      this._log('category search failed', e);
    }
    this.searching = false;
    this._notify();
  }

  /// Whether the platform marker would be asked for now
  bool get markerAvailable =>
      this.backend.supportsMarkers &&
      this.canEdit &&
      this.info != null &&
      this.info!.isLive != false;

  /// Whether the marker action does anything at all now (a platform
  /// marker, or an OBS chapter in a running recording)
  bool get markerActionEnabled =>
      !this.markerRunning &&
      (this.markerAvailable || this.obs.state == ObsChapterState.ready);

  /// A platform marker (when live) plus, with OBS connected, a chapter in
  /// the running recording - both asked at once, each result kept.
  Future<void> addMarker(String description) async {
    if (this.markerRunning) return;
    final epoch = this._epoch;
    final session = this.backend.sessionKey;
    final text = description.trim().isEmpty ? null : description.trim();
    final askPlatform = this.markerAvailable;
    final askObs = this.obs.state != ObsChapterState.notConnected;
    if (!askPlatform && !askObs) return;
    this
      ..markerRunning = true
      ..markerOutcome = null;
    this._notify();

    Future<(int?, StreamToolException?)> platform() async {
      try {
        return (await this.backend.createMarker(text), null);
      } on StreamToolException catch (e) {
        return (null, e);
      }
    }

    final platformFuture = askPlatform ? platform() : null;
    final obsFuture = askObs ? this.obs.addChapter(text) : null;
    final platformResult = await platformFuture;
    final obsResult = await obsFuture;
    if (!this._current(epoch, session)) return;

    StreamToolException? platformError = platformResult?.$2;
    if (!askPlatform && this.backend.supportsMarkers) {
      /// Said, not asked: why there is no platform marker
      platformError = StreamToolException(
        this.canEdit
            ? StreamToolFailure.notLive
            : StreamToolFailure.signInAgain,
      );
    }
    if (platformError != null) this._log('stream marker failed', platformError);
    if (platformError?.kind == StreamToolFailure.notLive) {
      this.info = this.info?.withLive(false);
    }
    if (obsResult == ObsChapterResult.failed ||
        obsResult == ObsChapterResult.noAnswer) {
      GeneralHelper.logFailure('OBS recording chapter failed', obsResult!.name);
    }
    this
      ..markerOutcome = StreamMarkerOutcome(
        platformOk: this.backend.supportsMarkers
            ? platformResult != null && platformResult.$2 == null
            : null,
        positionSeconds: platformResult?.$1,
        platformError: platformError,
        obs: obsResult == ObsChapterResult.notConnected ? null : obsResult,
      )
      ..markerRunning = false;
    this._notify();
  }

  @override
  void dispose() {
    this._disposed = true;
    this._epoch++;
    super.dispose();
  }
}

/// The user-facing text for a stream info failure on [platform].
String streamToolFailureText(ChatType platform, StreamToolException error) {
  final name = platform.text;
  return switch (error.kind) {
    StreamToolFailure.signInAgain =>
      '$name refused - sign in to $name again to allow this.',
    StreamToolFailure.notLive =>
      platform == ChatType.YouTube
          ? 'Not live on YouTube - the stream info can be changed here '
                'while your stream is on air.'
          : 'Not live - $name sets markers only during a live stream.',
    StreamToolFailure.noVod =>
      'Markers need past broadcasts: turn on "Store past broadcasts" in '
          'your $name stream settings.',
    StreamToolFailure.tooEarly =>
      'The stream just started - try again in a few seconds.',
    StreamToolFailure.rerunOrPremiere =>
      '$name sets no markers during a rerun or premiere.',
    StreamToolFailure.invalid =>
      error.detail != null
          ? '$name didn\'t accept this: ${error.detail}'
          : '$name didn\'t accept this.',
    StreamToolFailure.notFound =>
      platform == ChatType.YouTube
          ? 'YouTube couldn\'t find the live video - the stream may have '
                'just ended.'
          : '$name couldn\'t find your channel.',
    StreamToolFailure.rateLimited =>
      '$name asks to slow down - wait a moment and try again.',
    StreamToolFailure.quotaExceeded =>
      'YouTube API quota used up for today - try again after the daily '
          'reset (midnight Pacific time).',
    StreamToolFailure.failed =>
      'Couldn\'t reach $name. Check the connection and try again.',
  };
}

/// The line for an OBS chapter result (null: nothing to say).
String? obsChapterResultText(ObsChapterResult? result) => switch (result) {
  null || ObsChapterResult.notConnected => null,
  ObsChapterResult.added => 'Chapter added to the OBS recording',
  ObsChapterResult.notRecording => 'OBS isn\'t recording - no chapter',
  ObsChapterResult.paused => 'The recording is paused - no chapter',
  ObsChapterResult.unsupportedFormat =>
    'Chapter not supported by this recording format (Hybrid MP4 or '
        'Hybrid MOV only)',
  ObsChapterResult.unsupportedObs =>
    'This OBS can\'t add chapters (needs OBS 30.2 or newer)',
  ObsChapterResult.noAnswer =>
    'OBS didn\'t answer - the chapter may be missing',
  ObsChapterResult.failed => 'OBS couldn\'t add the chapter',
};

/// "1:02:03" / "4:05" - a marker's offset into the stream.
String formatStreamPosition(int seconds) {
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final s = (seconds % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
}
