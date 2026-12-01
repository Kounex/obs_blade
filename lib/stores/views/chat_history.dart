library;

import 'dart:collection';

import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:hive_ce/hive.dart';

import '../../types/enums/hive_keys.dart';
import '../../types/enums/settings_keys.dart';

/// Session chat history beyond the live buffers' 500-row cap: messages
/// evicted from the Twitch / YouTube / Kick buffers because of the cap
/// (and only then - not on /clear, not on logout wipes) land here as
/// full-fidelity models, so the user card can answer "what has this
/// chatter said" further back than the ~500 rows the timeline keeps.
///
/// In-memory only, never persisted (chat content never touches Hive);
/// session-scoped by design. One global FIFO cap summed across all
/// platforms — a quiet session next to a busy one lends it its room.
/// The cap is user-configurable (the native chat options' Session
/// history page) between [kChatHistoryCapMin] and [kChatHistoryCapMax],
/// defaults to [kChatHistoryCapDefault], and persists as
/// [SettingsKeys.ChatHistoryCap]; [ChatHistoryStore.cap] applies a change
/// at runtime. Read by the user-card sheets and, page by page, by chat
/// search ([ChatHistoryStore.search]); the timeline doesn't read it.
///
/// Deletes after eviction: a timeout / ban purge and a single delete
/// reach the retained rows too ([ChatHistoryStore.markDeleted] by author,
/// [ChatHistoryStore.markMessageDeleted] by message, newest first), and
/// so does a `/clear` ([ChatHistoryStore.markRoomDeleted]) - otherwise a
/// removed message would stay readable and searchable in the history as
/// if it had never been removed.
///
/// Erase semantics: the platform stores call [clearChannel] when a
/// channel leaves the user's list, [clearPlatform] on logout / invalid
/// auth / session reset (Kick signs out without wiping its buffers -
/// anonymous reads - so it wipes no history either), never on channel
/// switch / stream rollover / backgrounding. `/clear` deliberately does
/// NOT erase: the buffer's /clear UX is content-visible tombstones, so
/// the history mirrors it - rows evicted after a /clear carry that
/// tombstone into their snapshot.
///
/// Memory: ~1.0-1.4 KB per retained message (the capacity spike in
/// `test/chat/chat_history_capacity_test.dart`) — see
/// [chatHistoryEstimatedMb]: ~64 MB worst case at the 50k default,
/// ~256 MB at the 200k maximum, bounded and session-scoped either way.
const int kChatHistoryCapMin = 10000;
const int kChatHistoryCapDefault = 50000;
const int kChatHistoryCapMax = 200000;

/// Retained bytes per message used for the options page's worst-case
/// estimate: the spike's 1.0-1.4 KB range, at 1.25 KB (1280 bytes).
const int kChatHistoryBytesPerMessage = 1280;

/// Estimated worst-case memory for [cap] retained full models, rounded
/// decimal MB: ~13 MB at 10k, ~64 MB at 50k, ~128 MB at 100k, ~256 MB
/// at 200k.
int chatHistoryEstimatedMb(int cap) =>
    (cap * kChatHistoryBytesPerMessage / 1e6).round();

enum ChatHistoryPlatform { twitch, youtube, kick }

/// Deleted/tombstone state frozen when a message left its live buffer.
/// Twitch keeps that state in store-side maps that eviction forgets, so
/// it must be captured at feed time; YouTube/Kick carry `isTombstoned`
/// on the model itself (snapshotted anyway for a uniform seam).
class ChatHistoryTombstone {
  final bool isDeleted;

  /// Marker copy for the dimmed row (` —Deleted`, ` —Timed out (10m)`).
  final String marker;

  /// Display name of the deleting moderator when known (Twitch delete
  /// actions only; purges and /clear never carry one).
  final String? actor;

  const ChatHistoryTombstone({
    required this.isDeleted,
    this.marker = ' -Deleted',
    this.actor,
  });
}

/// One retained message: the full platform model (`ChatMessageEvent` /
/// `YouTubeChatMessage` / `KickChatMessage` in [message]) plus where it
/// was said and its feed-time tombstone snapshot.
class ChatHistoryEntry {
  final ChatHistoryPlatform platform;

  /// Twitch: broadcaster id. Kick: channel slug. YouTube: the channel
  /// **entry label** (survives the auto-rollover to the channel's next
  /// stream — keyed by entry, not video id).
  final String channelKey;

  /// Twitch: chatter user id. YouTube: author channel id. Kick: sender
  /// id as a string.
  final String authorKey;

  final Object message;

  /// Feed order: one more per [ChatHistoryStore.record], never reused -
  /// the search's cursor survives evictions and erases in between.
  final int seq;

  ChatHistoryTombstone _tombstone;

  /// Deleted state as of eviction - or of a later purge
  /// ([ChatHistoryStore.markDeleted]).
  ChatHistoryTombstone get tombstone => this._tombstone;

  ChatHistoryEntry({
    required this.platform,
    required this.channelKey,
    required this.authorKey,
    required this.message,
    required ChatHistoryTombstone tombstone,
    this.seq = 0,
  }) // A private field can't be a named initializing formal
    // ignore: prefer_initializing_formals
    : _tombstone = tombstone;
}

/// One room of the history: a platform plus its channel key.
typedef ChatHistoryRoom = ({ChatHistoryPlatform platform, String channel});

/// One page of [ChatHistoryStore.search], newest first.
class ChatHistoryPage {
  final List<ChatHistoryEntry> entries;

  /// Where the next page starts (pass it as `before`) - null once the
  /// scan reached the oldest retained entry.
  final int? before;

  /// Entries looked at for this page.
  final int scanned;

  const ChatHistoryPage({
    required this.entries,
    required this.before,
    required this.scanned,
  });
}

/// One row of a user card's message list: the model plus its feed-time
/// tombstone snapshot. A null [tombstoneSnapshot] means the message is
/// still in the live buffer — live tombstone state applies.
class UserCardMessage<T> {
  final T message;
  final ChatHistoryTombstone? tombstoneSnapshot;

  const UserCardMessage(this.message, {this.tombstoneSnapshot});
}

/// Hears the buffers lose rows the way [ChatHistoryStore] does: a cap
/// eviction ([onBufferEvicted] - every eviction a platform store records),
/// a channel leaving the user's list ([onBufferChannelCleared]) and a
/// platform's session wipe ([onBufferPlatformCleared]). For surfaces that
/// follow the live buffers across rooms (the mentions view) - the one
/// place the stores already report what leaves a buffer, also for the
/// snapshots of rooms not on screen.
abstract interface class ChatBufferEvictionListener {
  void onBufferEvicted(
    ChatHistoryPlatform platform,
    String channelKey,
    Object message,
  );

  void onBufferChannelCleared(ChatHistoryPlatform platform, String channelKey);

  void onBufferPlatformCleared(ChatHistoryPlatform platform);
}

typedef _AuthorKey = ({
  ChatHistoryPlatform platform,
  String channel,
  String author,
});

/// The global FIFO queue plus a per-(platform, channel, author) index of
/// append-only chronological queues, so `historyFor` is an index lookup
/// instead of a full scan. Global eviction pops the queue front —
/// always the front of its author queue too (per-author order is global
/// order filtered), so both sides stay O(1).
class ChatHistoryStore {
  /// A [ListQueue]: `elementAt` is O(1), what [search] walks with.
  final ListQueue<ChatHistoryEntry> _global = ListQueue<ChatHistoryEntry>();
  final Map<_AuthorKey, Queue<ChatHistoryEntry>> _byAuthor =
      <_AuthorKey, Queue<ChatHistoryEntry>>{};

  int _cap;

  /// The next entry's [ChatHistoryEntry.seq].
  int _seq = 0;

  /// Entries dropped by the cap so far (not erases) - whether the search
  /// could have found more further back.
  int _trimmed = 0;

  final List<ChatBufferEvictionListener> _listeners = [];
  final List<VoidCallback> _tombstoneListeners = [];

  /// [listener] hears [markDeleted] changing retained rows.
  void addTombstoneListener(VoidCallback listener) {
    if (!this._tombstoneListeners.contains(listener)) {
      this._tombstoneListeners.add(listener);
    }
  }

  void removeTombstoneListener(VoidCallback listener) =>
      this._tombstoneListeners.remove(listener);

  /// [listener] hears every eviction / erase from now on.
  void addEvictionListener(ChatBufferEvictionListener listener) {
    if (!this._listeners.contains(listener)) this._listeners.add(listener);
  }

  void removeEvictionListener(ChatBufferEvictionListener listener) =>
      this._listeners.remove(listener);

  /// [cap] is the test seam: passed verbatim (NOT clamped) so tests can
  /// exercise eviction with small numbers. Production passes nothing —
  /// the persisted [SettingsKeys.ChatHistoryCap] wins (clamped), falling
  /// back to [kChatHistoryCapDefault] when no setting/box exists.
  ChatHistoryStore({int? cap})
    : _cap = cap ?? _clampCap(_persistedCap() ?? kChatHistoryCapDefault);

  /// The active global FIFO cap.
  int get cap => this._cap;

  /// Runtime change (the options sheet's Chat history page): clamps to
  /// [kChatHistoryCapMin] / [kChatHistoryCapMax]; lowering trims the
  /// oldest entries right away (author index included), raising just
  /// un-gates growth.
  set cap(int value) {
    this._cap = _clampCap(value);
    this._trimToCap();
  }

  static int _clampCap(int value) =>
      value.clamp(kChatHistoryCapMin, kChatHistoryCapMax);

  static int? _persistedCap() {
    if (!Hive.isBoxOpen(HiveKeys.Settings.name)) return null;
    final value = Hive.box(
      HiveKeys.Settings.name,
    ).get(SettingsKeys.ChatHistoryCap.name);
    return value is int ? value : null;
  }

  int get length => this._global.length;

  /// The seq the next [record] gets - a search started now passes it as
  /// `before` and so never sees a row evicted after it started.
  int get nextSeq => this._seq;

  /// Entries the cap dropped this session (erases not counted).
  int get trimmedCount => this._trimmed;

  /// The newest entry - during [ChatBufferEvictionListener.onBufferEvicted]
  /// the evicted row's own entry.
  ChatHistoryEntry? get newest =>
      this._global.isEmpty ? null : this._global.last;

  /// Retain a message that left its buffer because of the cap. Hot path
  /// (runs per eviction): only O(1) work here.
  void record({
    required ChatHistoryPlatform platform,
    required String channelKey,
    required String authorKey,
    required Object message,
    ChatHistoryTombstone tombstone = const ChatHistoryTombstone(
      isDeleted: false,
    ),
  }) {
    final entry = ChatHistoryEntry(
      platform: platform,
      channelKey: channelKey,
      authorKey: authorKey,
      message: message,
      tombstone: tombstone,
      seq: this._seq++,
    );
    this._global.addLast(entry);
    final key = (platform: platform, channel: channelKey, author: authorKey);
    this._byAuthor.putIfAbsent(key, Queue<ChatHistoryEntry>.new).addLast(entry);
    this._trimToCap();
    for (final listener in List.of(this._listeners)) {
      listener.onBufferEvicted(platform, channelKey, message);
    }
  }

  /// Drops the oldest entries (global FIFO) until within [cap] — one
  /// pass after a `record`, a loop after the cap was lowered.
  void _trimToCap() {
    while (this._global.length > this._cap) {
      final evicted = this._global.removeFirst();
      this._trimmed++;
      final evictedKey = (
        platform: evicted.platform,
        channel: evicted.channelKey,
        author: evicted.authorKey,
      );
      final list = this._byAuthor[evictedKey]!;
      list.removeFirst();
      if (list.isEmpty) this._byAuthor.remove(evictedKey);
    }
  }

  /// Everything retained from [authorKey] in (platform, channelKey),
  /// oldest first.
  List<ChatHistoryEntry> historyFor({
    required ChatHistoryPlatform platform,
    required String channelKey,
    required String authorKey,
  }) {
    final list =
        this._byAuthor[(
          platform: platform,
          channel: channelKey,
          author: authorKey,
        )];
    return list == null ? const [] : list.toList(growable: false);
  }

  /// Retained count without materializing the rows (the card's "Show X
  /// older messages" button).
  int countFor({
    required ChatHistoryPlatform platform,
    required String channelKey,
    required String authorKey,
  }) =>
      this
          ._byAuthor[(
            platform: platform,
            channel: channelKey,
            author: authorKey,
          )]
          ?.length ??
      0;

  /// Entries of [rooms] that pass [where], newest first: at most [limit]
  /// of them, looking at no more than [maxScan] entries - a caller pages
  /// with [ChatHistoryPage.before] and yields between slices, so a scan
  /// over 200k rows never blocks a frame and never copies the queue.
  /// [before]: only entries older than that seq (a cursor from the last
  /// page - still valid after evictions / erases: the position is found
  /// again by seq). Rows evicted meanwhile are simply gone; rows recorded
  /// meanwhile are newer than the cursor and not part of this scan.
  ChatHistoryPage search({
    required Set<ChatHistoryRoom> rooms,
    required bool Function(ChatHistoryEntry entry) where,
    int? before,
    int limit = 100,
    int maxScan = 2000,
  }) {
    final queue = this._global;
    var index = before == null ? queue.length - 1 : this._indexBelow(before);
    final found = <ChatHistoryEntry>[];
    var scanned = 0;
    int? lastSeq;
    if (rooms.isNotEmpty) {
      while (index >= 0 && scanned < maxScan && found.length < limit) {
        final entry = queue.elementAt(index);
        index--;
        scanned++;
        lastSeq = entry.seq;
        if (!rooms.contains((
          platform: entry.platform,
          channel: entry.channelKey,
        ))) {
          continue;
        }
        if (where(entry)) found.add(entry);
      }
    } else {
      index = -1;
    }
    return ChatHistoryPage(
      entries: found,
      before: index >= 0 ? (lastSeq ?? before) : null,
      scanned: scanned,
    );
  }

  /// Index of the newest entry with a seq below [seq], -1 when none.
  int _indexBelow(int seq) {
    var low = 0;
    var high = this._global.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (this._global.elementAt(mid).seq < seq) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low - 1;
  }

  /// A purge (timeout / ban) or a delete that arrived after the rows left
  /// their buffer: [authorKey]'s retained rows in (platform, channelKey)
  /// take [tombstone] - all of them, or those [only] accepts (a single
  /// delete). A row already showing the same marker is left alone; the
  /// actor is kept when [tombstone] has none. Returns how many changed.
  int markDeleted({
    required ChatHistoryPlatform platform,
    required String channelKey,
    required String authorKey,
    required ChatHistoryTombstone tombstone,
    bool Function(Object message)? only,
  }) {
    final list =
        this._byAuthor[(
          platform: platform,
          channel: channelKey,
          author: authorKey,
        )];
    if (list == null) return 0;
    var changed = 0;
    for (final entry in list) {
      if (only != null && !only(entry.message)) continue;
      if (_stamp(entry, tombstone)) changed++;
    }
    if (changed > 0) this._tombstonesChanged();
    return changed;
  }

  /// A single delete the event names only by its message (Kick
  /// `MessageDeletedEvent`, YouTube `messageDeletedEvent`, Twitch
  /// `channel.moderate` delete) of a row already in the history: [room]'s
  /// rows newest first until [matches] finds it - deletes hit recent
  /// rows, so the scan stops early; a miss looks at the whole room once.
  /// Returns whether it changed.
  bool markMessageDeleted({
    required ChatHistoryRoom room,
    required bool Function(Object message) matches,
    required ChatHistoryTombstone tombstone,
  }) {
    for (var i = this._global.length - 1; i >= 0; i--) {
      final entry = this._global.elementAt(i);
      if (entry.platform != room.platform ||
          entry.channelKey != room.channel ||
          !matches(entry.message)) {
        continue;
      }
      final changed = _stamp(entry, tombstone);
      if (changed) this._tombstonesChanged();
      return changed;
    }
    return false;
  }

  /// A `/clear`: every retained row of [room] takes [tombstone] - the
  /// chat's /clear is content-visible tombstones, and older rows must not
  /// stay searchable as if they had never been cleared. (Not an erase:
  /// see the class doc.) Returns how many changed.
  int markRoomDeleted({
    required ChatHistoryRoom room,
    required ChatHistoryTombstone tombstone,
  }) {
    var changed = 0;
    for (final entry in this._global) {
      if (entry.platform == room.platform &&
          entry.channelKey == room.channel &&
          _stamp(entry, tombstone)) {
        changed++;
      }
    }
    if (changed > 0) this._tombstonesChanged();
    return changed;
  }

  /// [entry] takes [tombstone] unless it shows it already; a known actor
  /// is kept when [tombstone] has none, a newly known one is added.
  static bool _stamp(ChatHistoryEntry entry, ChatHistoryTombstone tombstone) {
    final previous = entry._tombstone;
    final actor = tombstone.actor ?? previous.actor;
    if (previous.isDeleted &&
        previous.marker == tombstone.marker &&
        previous.actor == actor) {
      return false;
    }
    entry._tombstone = ChatHistoryTombstone(
      isDeleted: true,
      marker: tombstone.marker,
      actor: actor,
    );
    return true;
  }

  void _tombstonesChanged() {
    for (final listener in List.of(this._tombstoneListeners)) {
      listener();
    }
  }

  /// A channel leaving the user's list: retaining its rows would defeat
  /// the removal. (`/clear` is NOT an erase here - see the class doc.)
  void clearChannel(ChatHistoryPlatform platform, String channelKey) {
    this._byAuthor.removeWhere(
      (key, _) => key.platform == platform && key.channel == channelKey,
    );
    this._global.removeWhere(
      (entry) => entry.platform == platform && entry.channelKey == channelKey,
    );
    for (final listener in List.of(this._listeners)) {
      listener.onBufferChannelCleared(platform, channelKey);
    }
  }

  /// Logout / invalid auth / session reset wipes the platform's buffers —
  /// the next login (maybe another account) opens no stale history.
  void clearPlatform(ChatHistoryPlatform platform) {
    this._byAuthor.removeWhere((key, _) => key.platform == platform);
    this._global.removeWhere((entry) => entry.platform == platform);
    for (final listener in List.of(this._listeners)) {
      listener.onBufferPlatformCleared(platform);
    }
  }

  void clearAll() {
    this._global.clear();
    this._byAuthor.clear();
  }
}
