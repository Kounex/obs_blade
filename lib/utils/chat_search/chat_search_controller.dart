import 'package:flutter/foundation.dart';
import 'package:mobx/mobx.dart';

import '../../models/enums/chat_type.dart';
import '../../stores/views/chat_history.dart';
import '../../stores/views/chat_mention_sources.dart';
import '../chat_filter_settings.dart';
import '../chat_search_query.dart';
import 'chat_search_scope.dart';

/// Matches gathered per page (newest first) before the search stops and
/// offers "Show older matches".
const int kChatSearchPageSize = 100;

/// History entries looked at per slice. Measured 2026-12-01 over a full
/// 200k history (NAS, debug JIT): a 2,000-row slice took ~1.2 ms for
/// plain text but ~11 ms (17 ms worst) for `has:link` - the URL pattern
/// per row. So slices are small and the scan yields a frame once
/// [kChatSearchFrameBudget] is spent, whatever the query costs.
const int kChatSearchSliceSize = 500;

/// Scan time per frame before the search yields.
const Duration kChatSearchFrameBudget = Duration(milliseconds: 6);

/// One match: the platform's own model, the room it was said in and -
/// once it left its live buffer - its session-history entry (the deleted
/// state frozen at eviction, or set by a later purge).
class ChatSearchResult {
  final ChatSearchRoom room;
  final Object message;
  final String id;

  /// Null while the row is in its live buffer. Set when it is evicted
  /// with results open ([ChatSearchController] hears it): the live
  /// buffer's delete state for the row is gone then, the entry has it.
  ChatHistoryEntry? entry;

  /// Taken out of its live buffer without going to the history - Kick's
  /// `/clear` drops the buffer: drawn as deleted from then on.
  bool removed = false;

  /// The chat hides it (ignored user, muted word) - listed only with
  /// "Show hidden messages", dimmed.
  final bool hidden;

  ChatSearchResult(
    this.room,
    this.message,
    this.id, {
    this.entry,
    this.hidden = false,
  });

  ChatType get platform => this.room.platform;

  /// `platform|room|id` - stable row key.
  String get key => '${this.platform.name}|${this.room.room}|${this.id}';
}

/// Chat search over a [ChatSearchScope]: the live buffers first (newest
/// first, synchronous - a few hundred rows), then the session history
/// ([ChatHistoryStore.search]) a slice at a time, yielding between
/// slices, until a page of [pageSize] matches is full or the history ends.
/// Never holds more than the matches it shows; "Show older matches"
/// ([loadMore]) continues from the history cursor.
///
/// While results are open the buffers move on:
/// - new rows aren't added (no reorder under the reader; [refresh] runs
///   the query again) - and the history part stops at the seq it started
///   from, so a row evicted after the start is never listed twice;
/// - a live result that gets evicted takes its history entry (the live
///   delete state is dropped with the row);
/// - a channel / platform erase drops its results;
/// - a purge that reaches retained rows redraws ([ChatHistoryStore.
///   markDeleted]); a row the cap drops from the history meanwhile stays
///   listed (it was there when found).
///
/// What the chat hides (ignored users, muted words) is counted in
/// [hiddenCount] and left out unless [showHidden].
class ChatSearchController extends ChangeNotifier
    implements ChatBufferEvictionListener {
  final ChatSearchScope scope;
  final ChatHistoryStore? history;
  final ChatFilterSettings Function() filters;
  final Future<void> Function() _yield;
  final int pageSize;
  final int sliceSize;
  final Duration frameBudget;

  ChatSearchController({
    required this.scope,
    required this.history,
    required this.filters,
    Future<void> Function()? yieldSlice,
    this.pageSize = kChatSearchPageSize,
    this.sliceSize = kChatSearchSliceSize,
    this.frameBudget = kChatSearchFrameBudget,
  }) : _yield = yieldSlice ?? (() => Future<void>.delayed(Duration.zero)) {
    this.history?.addEvictionListener(this);
    this.history?.addTombstoneListener(this._tombstonesChanged);
    for (final room in this.scope.rooms) {
      this._disposers.add(this._watchRemovals(room));
    }
  }

  final List<Dispose> _disposers = [];

  /// Rows that leave a room's live list other than by eviction (the
  /// eviction listener runs first and takes those): a `/clear` that drops
  /// the buffer (Kick). A channel switch moves the selection first, so
  /// its rows are left alone.
  Dispose _watchRemovals(ChatSearchRoom room) {
    final source = room.source;
    void gone(Object? message) {
      if (message == null || source.selectedRoom != room.room) return;
      final id = source.idOfAny(message);
      if (id == null) return;
      final key = '${room.platform.name}|$id';
      final result = this._liveResults.remove(key);
      if (result == null) {
        /// Not listed yet - a later page meets it removed, unless its
        /// eviction (heard first) left an entry for it
        if (this._unscanned.contains(key) &&
            !this._leftUnscanned.containsKey(key)) {
          this._leftUnscanned[key] = null;
        }
        return;
      }
      result.removed = true;
      this._removedChanged = true;
    }

    return source.live.observe((change) {
      for (final element in change.elementChanges ?? const []) {
        if (element.type == OperationType.remove) gone(element.oldValue);
      }
      for (final range in change.rangeChanges ?? const []) {
        for (final message in range.oldValues ?? const []) {
          gone(message);
        }
      }
      if (this._removedChanged) {
        this._removedChanged = false;
        this._notify();
      }
    });
  }

  bool _removedChanged = false;

  ChatSearchQuery query = ChatSearchQuery.empty;
  bool showHidden = false;

  final List<ChatSearchResult> results = [];

  /// Matches the chat hides, seen so far (only while [showHidden] is off).
  int hiddenCount = 0;

  /// Looking through the history for the current page.
  bool searching = false;

  /// History entries looked at for this query so far.
  int historyScanned = 0;

  int _generation = 0;
  bool _disposed = false;

  ChatFilterSettings? _filtersNow;
  List<(ChatSearchRoom, Object)> _live = const [];
  int _liveIndex = 0;

  /// History cursor: only entries below this seq; null once done.
  int? _historyBefore;
  bool _historyDone = true;

  /// Live results by `platform|id` (eviction lookups).
  final Map<String, ChatSearchResult> _liveResults = {};

  /// `platform|id` of the live snapshot's rows not scanned yet.
  final Set<String> _unscanned = {};

  /// Unscanned snapshot rows that left their buffer meanwhile: evicted
  /// (their history entry - the buffer forgot the delete state) or dropped
  /// by a `/clear` (null). A later page lists them with that state.
  final Map<String, ChatHistoryEntry?> _leftUnscanned = {};

  /// Whether the scan can go on ([loadMore]).
  bool get hasMore =>
      !this.query.isEmpty &&
      (this._liveIndex < this._live.length || !this._historyDone);

  /// The query matched nothing in the whole scope.
  bool get noMatches =>
      !this.query.isEmpty &&
      !this.searching &&
      !this.hasMore &&
      this.results.isEmpty;

  /// Whether the history was part of this search.
  bool get historySearched =>
      this.history != null && this.scope.historyRooms.isNotEmpty;

  void setQuery(String text) {
    final query = ChatSearchQuery.parse(text);
    if (query.source.trim() == this.query.source.trim()) {
      this.query = query;
      return;
    }
    this.query = query;
    this._restart();
  }

  void setShowHidden(bool value) {
    if (value == this.showHidden) return;
    this.showHidden = value;
    this._restart();
  }

  /// The same query again over what the buffers hold now.
  void refresh() => this._restart();

  /// The next page of older matches.
  Future<void> loadMore() async {
    if (this.searching || !this.hasMore) return;
    await this._fill(this._generation);
  }

  void _restart() {
    final generation = ++this._generation;
    this.results.clear();
    this._liveResults.clear();
    this._unscanned.clear();
    this._leftUnscanned.clear();
    this.hiddenCount = 0;
    this.historyScanned = 0;
    this.searching = false;
    this._liveIndex = 0;
    if (this.query.isEmpty) {
      this._live = const [];
      this._historyDone = true;
      this._historyBefore = null;
      this._notify();
      return;
    }
    this._filtersNow = this.filters();
    this._live = this.scope.liveNewestFirst();
    for (final (room, message) in this._live) {
      if (_idOf(room.source, message) case final id?) {
        this._unscanned.add('${room.platform.name}|$id');
      }
    }
    final history = this.history;
    this._historyBefore = history?.nextSeq;
    this._historyDone = history == null || this.scope.historyRooms.isEmpty;
    this._fill(generation);
  }

  Future<void> _fill(int generation) async {
    final target = this.results.length + this.pageSize;

    /// Live rows: a snapshot of the buffers, checked synchronously
    while (this._liveIndex < this._live.length &&
        this.results.length < target) {
      final (room, message) = this._live[this._liveIndex++];
      final id = _idOf(room.source, message);
      if (id == null) continue;
      final key = '${room.platform.name}|$id';
      this._unscanned.remove(key);

      /// Left the buffer since the snapshot: with its history entry
      /// (evicted) or as removed (a /clear)
      final left = this._leftUnscanned.containsKey(key);
      final entry = this._leftUnscanned.remove(key);
      final removed = left && entry == null;
      if (!this._accept(room.source, message, entry, removed: removed)) {
        continue;
      }
      final result = ChatSearchResult(
        room,
        message,
        id,
        entry: entry,
        hidden: this._acceptedHidden,
      )..removed = removed;
      this.results.add(result);
      if (!left) this._liveResults[key] = result;
    }
    if (this.results.length >= target || this._historyDone) {
      this._notify();
      return;
    }

    final history = this.history!;
    final rooms = this.scope.historyRooms;
    this.searching = true;
    this._notify();
    final clock = Stopwatch()..start();
    while (true) {
      final hiddenEntries = Set<ChatHistoryEntry>.identity();
      final page = history.search(
        rooms: rooms,
        before: this._historyBefore,
        limit: target - this.results.length,
        maxScan: this.sliceSize,
        where: (entry) {
          final room = this.scope.roomOf(entry.platform, entry.channelKey);
          final accepted =
              room != null && this._accept(room.source, entry.message, entry);
          if (accepted && this._acceptedHidden) hiddenEntries.add(entry);
          return accepted;
        },
      );
      this.historyScanned += page.scanned;
      for (final entry in page.entries) {
        final room = this.scope.roomOf(entry.platform, entry.channelKey)!;
        final id = _idOf(room.source, entry.message);
        if (id == null) continue;
        this.results.add(
          ChatSearchResult(
            room,
            entry.message,
            id,
            entry: entry,
            hidden: hiddenEntries.contains(entry),
          ),
        );
      }
      this._historyBefore = page.before;
      if (page.before == null) this._historyDone = true;
      if (this.results.length >= target || this._historyDone) break;
      if (clock.elapsed < this.frameBudget) continue;
      this._notify();
      await this._yield();
      if (this._disposed || generation != this._generation) return;
      clock.reset();
    }
    this.searching = false;
    this._notify();
  }

  /// Set by [_accept]: the accepted match is one the chat hides (listed
  /// because of [showHidden]).
  bool _acceptedHidden = false;

  /// Whether [message] matches - and isn't hidden (counted when it is,
  /// unless [showHidden]).
  bool _accept<T extends Object>(
    ChatMentionSource<T> source,
    Object message,
    ChatHistoryEntry? entry, {
    bool removed = false,
  }) {
    this._acceptedHidden = false;
    if (message is! T) return false;
    final content = source.contentOf(message);
    if (content == null) return false;
    final authors = source.authorNamesOf(message);
    final candidate = ChatSearchCandidate(
      authorNames: authors,
      content: content,
      isFirstMessage: source.isFirstMessage(message),
      isDeleted:
          removed || (entry?.tombstone.isDeleted ?? source.isDeleted(message)),
    );
    if (!this.query.matches(candidate)) return false;
    if (this._filtersNow!.hides(authors, content)) {
      if (!this.showHidden) {
        this.hiddenCount++;
        return false;
      }
      this._acceptedHidden = true;
    }
    return true;
  }

  static String? _idOf<T extends Object>(
    ChatMentionSource<T> source,
    Object message,
  ) => source.idOfAny(message);

  void _notify() {
    if (!this._disposed) this.notifyListeners();
  }

  void _tombstonesChanged() => this._notify();

  @override
  void onBufferEvicted(
    ChatHistoryPlatform platform,
    String channelKey,
    Object message,
  ) {
    if (this._liveResults.isEmpty && this._unscanned.isEmpty) return;
    final room = this.scope.roomOf(platform, channelKey);
    if (room == null) return;
    final id = _idOf(room.source, message);
    if (id == null) return;
    final key = '${room.platform.name}|$id';
    final newest = this.history?.newest;
    final entry = newest != null && identical(newest.message, message)
        ? newest
        : null;
    final result = this._liveResults.remove(key);
    if (result == null) {
      /// Not listed yet: a later page lists it with this entry
      if (entry != null && this._unscanned.contains(key)) {
        this._leftUnscanned[key] = entry;
      }
      return;
    }
    if (entry != null) result.entry = entry;
    this._notify();
  }

  @override
  void onBufferChannelCleared(ChatHistoryPlatform platform, String channelKey) {
    this._drop(
      (result) =>
          result.room.source.historyPlatform == platform &&
          result.room.room == channelKey,
    );
  }

  @override
  void onBufferPlatformCleared(ChatHistoryPlatform platform) {
    this._drop((result) => result.room.source.historyPlatform == platform);
  }

  void _drop(bool Function(ChatSearchResult result) test) {
    final before = this.results.length;
    this.results.removeWhere(test);
    this._liveResults.removeWhere((_, result) => test(result));
    if (this.results.length != before) this._notify();
  }

  @override
  void dispose() {
    for (final dispose in this._disposers) {
      dispose();
    }
    this._disposers.clear();
    this._disposed = true;
    this._generation++;
    this.history?.removeEvictionListener(this);
    this.history?.removeTombstoneListener(this._tombstonesChanged);
    super.dispose();
  }
}
