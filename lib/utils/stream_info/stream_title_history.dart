import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';

import '../../types/enums/hive_keys.dart';
import '../../types/enums/settings_keys.dart';
import '../general_helper.dart';

/// The stream info sheet's title history: the last [kStreamTitleRecentMax]
/// titles saved on any platform plus up to [kStreamTitleStarredMax]
/// starred ones, kept on the device only ([SettingsKeys.StreamTitleHistory]).
/// The title picker reads it; a save that changed a title records it.

const int kStreamTitleRecentMax = 10;
const int kStreamTitleStarredMax = 20;

/// One read of the history. Both lists are trimmed, non-empty, without
/// repeats, newest first. A starred title is kept on its own: it stays
/// starred when it falls off [recent] (or is removed from it).
@immutable
class StreamTitles {
  final List<String> recent;
  final List<String> starred;

  const StreamTitles({this.recent = const [], this.starred = const []});

  static const StreamTitles empty = StreamTitles();

  bool get isEmpty => this.recent.isEmpty && this.starred.isEmpty;

  bool isStarred(String title) => this.starred.contains(title.trim());

  /// The recent titles that aren't starred - the picker shows a starred
  /// one once, in its Starred part
  List<String> get recentUnstarred => [
    for (final title in this.recent)
      if (!this.starred.contains(title)) title,
  ];

  bool get starredFull => this.starred.length >= kStreamTitleStarredMax;
}

/// [raw]'s titles: entries must be strings (trimmed, non-empty, first of
/// a repeat wins), each list cut to its cap. Anything unreadable - not a
/// string, not JSON, not the expected shape - is no history.
StreamTitles parseStreamTitleHistory(Object? raw) {
  if (raw is! String) return StreamTitles.empty;
  final Object? json;
  try {
    json = jsonDecode(raw);
  } on FormatException {
    return StreamTitles.empty;
  }
  if (json is! Map) return StreamTitles.empty;
  List<String> titles(Object? list, int max) {
    if (list is! List) return const [];
    final out = <String>[];
    for (final entry in list) {
      if (entry is! String) continue;
      final title = entry.trim();
      if (title.isEmpty || out.contains(title)) continue;
      out.add(title);
      if (out.length == max) break;
    }
    return List.unmodifiable(out);
  }

  return StreamTitles(
    recent: titles(json['recent'], kStreamTitleRecentMax),
    starred: titles(json['starred'], kStreamTitleStarredMax),
  );
}

String encodeStreamTitleHistory(StreamTitles titles) =>
    jsonEncode({'recent': titles.recent, 'starred': titles.starred});

/// No settings box (tests without Hive): nothing ever changes
class _NoChanges implements Listenable {
  const _NoChanges();

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

/// Reads and changes the history in the settings box ([box] in tests).
/// Every instance on the same box sees the same history; [changes] fires
/// on every write, so an open picker follows a save in another tab. Without
/// an open box reads are empty and writes do nothing.
class StreamTitleHistory {
  final Box<dynamic>? _fixedBox;

  StreamTitleHistory({Box<dynamic>? box}) : _fixedBox = box;

  Box<dynamic>? get _box {
    final fixed = this._fixedBox;
    if (fixed != null) return fixed.isOpen ? fixed : null;
    return Hive.isBoxOpen(HiveKeys.Settings.name)
        ? Hive.box(HiveKeys.Settings.name)
        : null;
  }

  static final String _key = SettingsKeys.StreamTitleHistory.name;

  StreamTitles read() {
    final box = this._box;
    if (box == null) return StreamTitles.empty;
    return parseStreamTitleHistory(box.get(_key));
  }

  /// Fires when the history changes (any instance on the same box)
  Listenable get changes =>
      this._box?.listenable(keys: [_key]) ?? const _NoChanges();

  Future<void> _write(StreamTitles titles) async {
    final box = this._box;
    if (box == null) return;
    try {
      await box.put(_key, encodeStreamTitleHistory(titles));
    } catch (e) {
      GeneralHelper.logFailure('Title history save failed', e);
    }
  }

  /// [title] (trimmed) was saved on a platform: it goes to the top of the
  /// recent titles (moved there when it was in the list already)
  Future<void> record(String title) {
    final trimmed = title.trim();
    if (trimmed.isEmpty || this._box == null) return Future.value();
    final now = this.read();
    return this._write(
      StreamTitles(
        recent: List.unmodifiable(
          [
            trimmed,
            ...now.recent.where((t) => t != trimmed),
          ].take(kStreamTitleRecentMax),
        ),
        starred: now.starred,
      ),
    );
  }

  /// Stars [title] (newest first). False when [kStreamTitleStarredMax] are
  /// starred already - nothing is dropped to make room.
  Future<bool> star(String title) async {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return false;
    final now = this.read();
    if (now.starred.contains(trimmed)) return true;
    if (now.starredFull) return false;
    await this._write(
      StreamTitles(
        recent: now.recent,
        starred: List.unmodifiable([trimmed, ...now.starred]),
      ),
    );
    return true;
  }

  /// Unstars [title]; it stays in the recent titles if it's there
  Future<void> unstar(String title) {
    final trimmed = title.trim();
    final now = this.read();
    if (!now.starred.contains(trimmed)) return Future.value();
    return this._write(
      StreamTitles(
        recent: now.recent,
        starred: List.unmodifiable(now.starred.where((t) => t != trimmed)),
      ),
    );
  }

  /// Takes [title] off the recent titles (a starred one stays starred)
  Future<void> removeRecent(String title) {
    final trimmed = title.trim();
    final now = this.read();
    if (!now.recent.contains(trimmed)) return Future.value();
    return this._write(
      StreamTitles(
        recent: List.unmodifiable(now.recent.where((t) => t != trimmed)),
        starred: now.starred,
      ),
    );
  }
}
