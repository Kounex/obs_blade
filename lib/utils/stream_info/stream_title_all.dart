import 'package:flutter/foundation.dart';

import '../../models/enums/chat_type.dart';
import '../../types/classes/chat/stream_info.dart';
import 'stream_info_backend.dart';
import 'stream_info_controller.dart';
import 'stream_title_history.dart';

/// Where one platform stands for the "All" tab's title
enum StreamTitleTargetState {
  /// Loaded and editable - the title is saved here
  ready,

  /// Loading, or saving on its own tab - included once it's done
  busy,

  /// Can't take a title now (signed out, missing permission, not live,
  /// load failed) - left out, [StreamTitleTarget.reason] says why
  unavailable,
}

/// One platform's row on the "All" tab
@immutable
class StreamTitleTarget {
  final ChatType platform;
  final StreamTitleTargetState state;

  /// Why it can't take the title ([StreamTitleTargetState.unavailable])
  /// or what it's busy with
  final String? reason;

  /// The title it has now (null until loaded)
  final String? title;

  const StreamTitleTarget({
    required this.platform,
    required this.state,
    this.reason,
    this.title,
  });
}

/// The "All" tab of the stream info sheet (Combined with several own
/// sources): one title for every platform. Works on the sheet's
/// per-platform [StreamInfoController]s - a save goes through each one's
/// [StreamInfoController.saveTitle], so the platform tabs show the new
/// title and keep their own unsaved edits as drafts.
///
/// - Rules: the strictest of the included platforms (ready or busy - not
///   one that can't take a title now): each one's
///   [StreamInfoController.titleProblemFor], the smallest
///   [StreamInfoBackend.titleMaxLength] for the counter.
/// - Prefill: while the field wasn't touched, it follows the ready
///   platforms' title when they all have the same one, else it's empty
///   and [differingTitles] lists each one's.
/// - Save: on every ready platform whose title differs, all at once (one
///   request each); [results] has a line per platform sent to.
class StreamTitleAllController extends ChangeNotifier {
  /// In tab order
  final List<StreamInfoController> platforms;

  StreamTitleAllController(this.platforms) {
    for (final controller in this.platforms) {
      controller.addListener(this._notify);
    }
  }

  bool _disposed = false;
  String _draft = '';

  /// Typed into or picked - the field stops following the platforms
  bool touched = false;

  bool saving = false;

  /// The last save's outcome per platform sent to (null error = saved),
  /// in tab order; cleared by the next edit
  Map<ChatType, StreamToolException?>? results;

  /// The history the title picker shows (the platforms record into it)
  StreamTitleHistory get titleHistory => this.platforms.first.titleHistory;

  void _notify() {
    if (!this._disposed) this.notifyListeners();
  }

  StreamTitleTarget targetFor(StreamInfoController controller) {
    final platform = controller.backend.platform;
    final name = platform.text;
    StreamTitleTarget unavailable(String reason) => StreamTitleTarget(
      platform: platform,
      state: StreamTitleTargetState.unavailable,
      reason: reason,
      title: controller.info?.title,
    );
    switch (controller.access) {
      case StreamInfoAccess.signedOut:
        return unavailable('Signed out - sign in on the $name tab.');
      case StreamInfoAccess.missingScope:
        return unavailable(
          platform == ChatType.Twitch
              ? 'Your Twitch sign-in is from before stream info - sign in '
                    'again on the Twitch tab.'
              : 'Stream tools aren\'t allowed for $name yet - allow them '
                    'on the $name tab.',
        );
      case StreamInfoAccess.scopeNotGranted:
        return unavailable(
          '$name left out changing your stream info - see the $name tab.',
        );
      case StreamInfoAccess.ready:
        break;
    }
    final info = controller.info;
    if (info == null) {
      if (controller.loadError case final error? when !controller.loading) {
        return unavailable(streamToolFailureText(platform, error));
      }
      return StreamTitleTarget(
        platform: platform,
        state: StreamTitleTargetState.busy,
        reason: 'Loading…',
      );
    }
    return StreamTitleTarget(
      platform: platform,
      state: controller.saving
          ? StreamTitleTargetState.busy
          : StreamTitleTargetState.ready,
      reason: controller.saving ? 'Saving…' : null,
      title: info.title,
    );
  }

  List<StreamTitleTarget> get targets => [
    for (final controller in this.platforms) this.targetFor(controller),
  ];

  Iterable<StreamInfoController> _where(
    bool Function(StreamTitleTargetState state) test,
  ) => this.platforms.where((c) => test(this.targetFor(c).state));

  Iterable<StreamInfoController> get _ready =>
      this._where((state) => state == StreamTitleTargetState.ready);

  /// The platforms whose rules apply: all but those that can't take a
  /// title now (every one when none can - the counter stays put)
  Iterable<StreamInfoController> get _ruled {
    final included = this._where(
      (state) => state != StreamTitleTargetState.unavailable,
    );
    return included.isEmpty ? this.platforms : included;
  }

  /// The ready platforms' title when they all have the same one
  String? get sharedTitle {
    final titles = {for (final c in this._ready) c.info!.title};
    return titles.length == 1 ? titles.single : null;
  }

  /// Each ready platform's title when they aren't all the same (tap one
  /// to fill the field) - empty otherwise
  List<(ChatType, String)> get differingTitles {
    final ready = this._ready.toList();
    if ({for (final c in ready) c.info!.title}.length < 2) return const [];
    return [for (final c in ready) (c.backend.platform, c.info!.title)];
  }

  /// The title as typed - the shared one while untouched
  String get titleDraft =>
      this.touched ? this._draft : (this.sharedTitle ?? '');

  void setTitle(String title) {
    if (this.touched && title == this._draft) return;
    this
      .._draft = title
      ..touched = true
      ..results = null;
    this._notify();
  }

  /// The smallest limit of the included platforms (null: none has one)
  int? get titleMaxLength {
    int? max;
    for (final controller in this._ruled) {
      final limit = controller.backend.titleMaxLength;
      if (limit != null && (max == null || limit < max)) max = limit;
    }
    return max;
  }

  /// Why [text] can't be every included platform's title - the first
  /// platform that refuses it says why; null when all take it
  String? titleProblemFor(String text) {
    for (final controller in this._ruled) {
      if (controller.titleProblemFor(text) case final problem?) return problem;
    }
    return null;
  }

  String? get titleProblem => this.titleProblemFor(this.titleDraft);

  /// The ready platforms a save would change
  List<StreamInfoController> get changing => [
    for (final controller in this._ready)
      if (controller.canSaveTitle(this.titleDraft)) controller,
  ];

  /// Something would change, the title fits every included platform and
  /// no save is out (here or on a platform's own tab)
  bool get canSave =>
      !this.saving &&
      this.titleProblem == null &&
      this.changing.isNotEmpty &&
      !this.platforms.any((c) => c.saving);

  /// Saves the title on every platform it changes, all at once
  Future<void> save() async {
    if (!this.canSave) return;
    final title = this.titleDraft.trim();
    final targets = this.changing;
    this
      ..saving = true
      ..results = null;
    this._notify();
    final outcomes = await Future.wait([
      for (final controller in targets) controller.saveTitle(title),
    ]);
    if (this._disposed) return;
    this
      .._draft = title
      ..touched = true
      ..saving = false
      ..results = {
        for (final (i, controller) in targets.indexed)
          controller.backend.platform: outcomes[i],
      };
    this._notify();
  }

  @override
  void dispose() {
    this._disposed = true;
    for (final controller in this.platforms) {
      controller.removeListener(this._notify);
    }
    super.dispose();
  }
}
