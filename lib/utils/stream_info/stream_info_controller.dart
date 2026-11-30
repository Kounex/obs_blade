import 'package:flutter/foundation.dart';

import '../../models/enums/chat_type.dart';
import '../../types/classes/chat/stream_info.dart';
import '../general_helper.dart';
import 'stream_info_backend.dart';

/// State of one platform's stream info panel: load, edit (title +
/// category, save), category search and the marker action. Every answer
/// that comes back after an await is checked against the session it was
/// asked for (sign-out, another account, the panel gone) and dropped when
/// stale. Never throws; failures land in the `*Error` fields and in
/// Settings → Logs.
class StreamInfoController extends ChangeNotifier {
  final StreamInfoBackend backend;

  StreamInfoController(this.backend);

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

  bool saving = false;
  StreamToolException? saveError;

  /// The last save went through and nothing was edited since
  bool saved = false;

  String query = '';
  bool searching = false;
  List<StreamCategory> results = const [];
  StreamToolException? searchError;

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
  /// panel whenever the platform store's auth state changes (and once at
  /// start).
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
      ..saving = false
      ..saveError = null
      ..saved = false
      ..query = ''
      ..searching = false
      ..results = const []
      ..searchError = null;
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
        ..categoryDraft = null;
    } on StreamToolException catch (e) {
      if (!current()) return;
      this.loadError = e;
      this._log('stream info load failed', e);
    }
    this.loading = false;
    this._notify();
  }

  String get _trimmedTitle => this.titleDraft.trim();

  /// Why the title can't be saved as typed, null when it can
  String? get titleProblem {
    final title = this._trimmedTitle;
    if (title.isEmpty) return 'The title can\'t be empty';
    final max = this.backend.titleMaxLength;
    if (max != null && title.length > max) {
      return '${this.backend.platform.text} titles are up to $max characters';
    }
    return null;
  }

  bool get _titleChanged =>
      this.info != null && this._trimmedTitle != this.info!.title;

  bool get _categoryChanged =>
      this.categoryDraft != null && this.categoryDraft != this.info?.category;

  bool get isDirty => this._titleChanged || this._categoryChanged;

  bool get canSave =>
      this.canEdit &&
      this.info != null &&
      this.isDirty &&
      !this.saving &&
      (!this._titleChanged || this.titleProblem == null);

  void setTitle(String title) {
    if (title == this.titleDraft) return;
    this
      ..titleDraft = title
      ..saved = false
      ..saveError = null;
    this._notify();
  }

  void pickCategory(StreamCategory category) {
    this
      ..categoryDraft = category
      ..saved = false
      ..saveError = null
      ..query = ''
      ..results = const []
      ..searching = false
      ..searchError = null;
    this._searchGeneration++;
    this._notify();
  }

  /// Puts title and category back to what the platform has
  void discard() {
    final info = this.info;
    if (info == null) return;
    this
      ..titleDraft = info.title
      ..categoryDraft = null
      ..saveError = null;
    this._notify();
  }

  Future<void> save() async {
    final info = this.info;
    if (!this.canSave || info == null) return;
    final epoch = this._epoch;
    final session = this.backend.sessionKey;
    final title = this._titleChanged ? this._trimmedTitle : null;
    final category = this._categoryChanged ? this.categoryDraft : null;
    this
      ..saving = true
      ..saveError = null
      ..saved = false;
    this._notify();
    try {
      await this.backend.save(title: title, category: category);
      if (!this._current(epoch, session)) return;
      final updated = StreamInfoSnapshot(
        title: title ?? info.title,
        category: category ?? info.category,
        isLive: info.isLive,
      );

      /// Edits typed while the save was out stay in the draft
      this
        ..info = updated
        ..titleDraft = this._trimmedTitle == (title ?? info.title)
            ? updated.title
            : this.titleDraft
        ..categoryDraft = this.categoryDraft == category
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
      'Not live - $name sets markers only during a live stream.',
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
    StreamToolFailure.notFound => '$name couldn\'t find your channel.',
    StreamToolFailure.rateLimited =>
      '$name asks to slow down - wait a moment and try again.',
    StreamToolFailure.failed =>
      'Couldn\'t reach $name. Check the connection and try again.',
  };
}
