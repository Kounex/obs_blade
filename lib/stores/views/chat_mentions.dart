import 'dart:async';

import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';
import 'package:mobx/mobx.dart';

import '../../models/enums/chat_type.dart';
import '../../types/enums/hive_keys.dart';
import '../../utils/chat_filter_settings.dart';
import '../../utils/get_it_helper.dart';
import 'chat_history.dart';
import 'chat_mention_sources.dart';
import 'kick_chat.dart';
import 'twitch_chat.dart';
import 'youtube_chat.dart';

part 'chat_mentions.g.dart';

/// How long a [ChatJumpRequest] waits for its row to show in the timeline
/// (a Twitch switch restores the room's rows after an await) before the
/// view lets it go - the tap then just switched.
const Duration kChatJumpRequestTtl = Duration(seconds: 10);

/// One row of the mentions view: a buffered message that names the user
/// or matches a highlight rule, with the room it is buffered in.
class ChatMention {
  final ChatType platform;

  /// The platform store's room key (Twitch broadcaster id, Kick slug,
  /// YouTube channel entry label).
  final String room;
  final String messageId;

  /// The platform's own model - its latest copy (a tombstone replaces it).
  final Object message;
  final DateTime? at;

  /// It names the user (self mention).
  final bool mention;

  /// It matches a keyword or comes from a highlighted user.
  final bool highlight;

  /// Insertion order - the tie-break for rows without a time.
  final int seq;

  const ChatMention({
    required this.platform,
    required this.room,
    required this.messageId,
    required this.message,
    required this.at,
    required this.mention,
    required this.highlight,
    required this.seq,
  });

  String get key => chatMentionKey(this.platform, this.room, this.messageId);

  ChatMention copyWith({Object? message, bool? mention, bool? highlight}) =>
      ChatMention(
        platform: this.platform,
        room: this.room,
        messageId: this.messageId,
        message: message ?? this.message,
        at: this.at,
        mention: mention ?? this.mention,
        highlight: highlight ?? this.highlight,
        seq: this.seq,
      );
}

String chatMentionKey(ChatType platform, String room, String messageId) =>
    '${platform.name}|$room|$messageId';

/// "Scroll to this message": set by a tap in the mentions sheet, consumed
/// by the platform's timeline once the row shows there
/// ([ChatMentionsStore.consumeJump]).
class ChatJumpRequest {
  final ChatType platform;
  final String room;
  final String messageId;
  final DateTime requestedAt;

  /// Distinct per request - the timeline flashes each one once.
  final int id;

  const ChatJumpRequest({
    required this.platform,
    required this.room,
    required this.messageId,
    required this.requestedAt,
    required this.id,
  });

  bool isExpired(DateTime now) =>
      now.difference(this.requestedAt) > kChatJumpRequestTtl;
}

class ChatMentionsStore = _ChatMentionsStore with _$ChatMentionsStore;

/// Mentions & highlights across every room the native chat stores buffer
/// (no connection of its own): the rows the timelines wash
/// ([ChatHighlightRules]) minus your own and what the chat hides
/// ([ChatFilterSettings.hides]).
///
/// Incremental: each platform store's live list is observed, so a row is
/// matched once when it arrives (a switch back re-adds the same objects -
/// [_checked] skips them). The whole buffer is matched only when the
/// rules change (highlight / filter settings, a new sign-in's names) and
/// on attach. A row leaves the list when it leaves its buffer: the cap
/// and the erasures arrive through [ChatHistoryStore]
/// ([ChatBufferEvictionListener]); anything else that takes rows out of
/// the live list (Kick `/clear`) is checked against the store's
/// [ChatMentionSource.bufferedRooms] - a switch only moves rows to the
/// room's snapshot.
///
/// Unread ([unreadCount], the chat-bar badge): matches that arrived live
/// since the sheet was last opened ([markRead]) - not backfilled history,
/// not re-matches. In memory, per session.
abstract class _ChatMentionsStore
    with Store
    implements ChatBufferEvictionListener {
  final Box Function() _settings;
  final ChatHistoryStore? Function() _history;

  _ChatMentionsStore({
    Box Function()? settingsBox,
    ChatHistoryStore? Function()? chatHistory,
  }) : _settings = settingsBox ?? (() => Hive.box(HiveKeys.Settings.name)),
       _history =
           chatHistory ??
           (() => GetIt.instance.isRegistered<ChatHistoryStore>()
               ? GetIt.instance<ChatHistoryStore>()
               : null);

  final ObservableMap<String, ChatMention> _entries =
      ObservableMap<String, ChatMention>();

  /// Keys of [_entries] counted by [unreadCount].
  final ObservableSet<String> _unread = ObservableSet<String>();

  /// `platform|messageId` -> entry keys (a message id can sit in two
  /// rooms - Twitch shared chat).
  final Map<String, Set<String>> _byMessage = {};

  final Map<ChatType, ChatMentionSource> _sources = {};
  final List<void Function()> _disposers = [];
  StreamSubscription<BoxEvent>? _settingsSub;
  bool _listening = false;

  int _seq = 0;
  int _jumpIds = 0;

  /// Rule generation a row was last matched under (identity-keyed) - a
  /// row re-added by a switch back is not matched again.
  final Expando<int> _checked = Expando<int>();
  int _generation = 0;

  late ChatHighlightRules _rules = ChatHighlightRules.of(this._settings());
  late ChatFilterSettings _filters = ChatFilterSettings.of(this._settings());

  /// Whether any highlight rule can match (self mentions on, or a keyword
  /// / highlighted user set) - the sheet's "highlighting is off" state.
  @observable
  late bool highlightingEnabled = this._rules.anyEnabled;

  /// A tap's "scroll to this message" for the platform's timeline.
  @observable
  ChatJumpRequest? jumpRequest;

  /// Newest first.
  @computed
  List<ChatMention> get mentions {
    final list = this._entries.values.toList();
    list.sort((a, b) {
      final at = a.at;
      final bt = b.at;
      if (at != null && bt != null && at != bt) return bt.compareTo(at);
      return b.seq.compareTo(a.seq);
    });
    return list;
  }

  @computed
  int get unreadCount => this._unread.length;

  /// Platforms attached so far (their stores exist).
  Iterable<ChatType> get platforms => this._sources.keys;

  /// The attached [platform]'s source, null before its store exists.
  ChatMentionSource? sourceFor(ChatType platform) => this._sources[platform];

  /// Whether any attached platform has a sign-in (self mentions need one).
  bool get anySignedIn => this._sources.values.any((s) => s.signedIn);

  /// The sheet opened: everything listed is read.
  @action
  void markRead() => this._unread.clear();

  /// Ask [mention]'s timeline to scroll to it and flash it.
  ChatJumpRequest requestJump(ChatMention mention, {DateTime? now}) =>
      this.requestJumpTo(
        platform: mention.platform,
        room: mention.room,
        messageId: mention.messageId,
        now: now,
      );

  /// Ask [platform]'s timeline showing [room] to scroll to [messageId]
  /// and flash it - the mentions sheet, and chat search for a result
  /// still in its buffer.
  @action
  ChatJumpRequest requestJumpTo({
    required ChatType platform,
    required String room,
    required String messageId,
    DateTime? now,
  }) => this.jumpRequest = ChatJumpRequest(
    platform: platform,
    room: room,
    messageId: messageId,
    requestedAt: now ?? DateTime.now(),
    id: ++this._jumpIds,
  );

  /// The timeline handled [request] (jumped, or let it go).
  @action
  void consumeJump(ChatJumpRequest request) {
    if (identical(this.jumpRequest, request)) this.jumpRequest = null;
  }

  /// A platform chat store was created (`main.dart`'s `onCreated`): read
  /// it too. Never creates one - that would start its chat.
  void chatStoreCreated() {
    final getIt = GetIt.instance;
    if (lazySingletonCreated<TwitchChatStore>()) {
      this.attach(TwitchMentionSource(getIt<TwitchChatStore>()));
    }
    if (lazySingletonCreated<KickChatStore>()) {
      this.attach(KickMentionSource(getIt<KickChatStore>()));
    }
    if (lazySingletonCreated<YouTubeChatStore>()) {
      this.attach(YouTubeMentionSource(getIt<YouTubeChatStore>()));
    }
  }

  /// Start following [source] (idempotent per platform): match what it
  /// buffers now, then every arrival.
  void attach(ChatMentionSource source) {
    if (this._sources.containsKey(source.platform)) return;
    this._startListening();
    this._sources[source.platform] = source;
    this._rescan(source);
    this._disposers.add(this._observe(source).call);

    /// A sign-in / sign-out changes the self names: re-match
    this._disposers.add(
      reaction<Object?>(
        (_) => source.identity(),
        (_) => this._rescan(source),
      ).call,
    );
  }

  void dispose() {
    for (final dispose in this._disposers) {
      dispose();
    }
    this._disposers.clear();
    unawaited(this._settingsSub?.cancel());
    this._settingsSub = null;
    if (this._listening) this._history()?.removeEvictionListener(this);
    this._listening = false;
  }

  void _startListening() {
    if (this._listening) return;
    this._listening = true;
    this._history()?.addEvictionListener(this);
    final keys = {
      for (final key in [
        ...ChatHighlightRules.keys,
        ...ChatFilterSettings.keys,
      ])
        key.name,
    };
    this._settingsSub = this._settings().watch().listen((event) {
      if (keys.contains(event.key)) this._rulesChanged();
    });
  }

  /// Highlight / filter settings changed: re-match every buffered row.
  void _rulesChanged() {
    this._rules = ChatHighlightRules.of(this._settings());
    this._filters = ChatFilterSettings.of(this._settings());
    runInAction(() => this.highlightingEnabled = this._rules.anyEnabled);
    for (final source in this._sources.values) {
      this._rescan(source);
    }
  }

  Dispose _observe<T extends Object>(ChatMentionSource<T> source) =>
      source.live.observe((change) {
        runInAction(() {
          for (final element in change.elementChanges ?? const []) {
            switch (element.type) {
              case OperationType.add:
                this._arrived(source, element.newValue);
              case OperationType.remove:
                this._left(source, element.oldValue);
              case OperationType.update:
                this._replaced(source, element.oldValue, element.newValue);
            }
          }
          for (final range in change.rangeChanges ?? const []) {
            for (final message in range.oldValues ?? <T>[]) {
              this._left(source, message);
            }
            for (final message in range.newValues ?? <T>[]) {
              this._arrived(source, message);
            }
          }
        });
      });

  /// Why [message] is listed - null when it isn't.
  ({bool mention, bool highlight})? _match<T extends Object>(
    ChatMentionSource<T> source,
    T message,
  ) {
    final content = source.contentOf(message);
    if (content == null || source.isOwn(message)) return null;
    final authors = source.authorNamesOf(message);
    if (this._filters.hides(authors, content)) return null;
    final match = this._rules.match(
      content,
      selfNames: source.selfNames,
      authorNames: authors,
    );
    if (match == null) return null;
    return (mention: match.mention, highlight: match.highlight);
  }

  void _arrived<T extends Object>(ChatMentionSource<T> source, T? message) {
    if (message == null) return;
    final room = source.roomOfLive(message);
    if (room == null) return;
    final key = chatMentionKey(source.platform, room, source.idOf(message));
    final existing = this._entries[key];
    if (existing != null) {
      /// Back in the live list (a switch back): the same row
      if (!identical(existing.message, message)) {
        this._entries[key] = existing.copyWith(message: message);
      }
      return;
    }
    if (this._checked[message] == this._generation) return;
    this._checked[message] = this._generation;
    final match = this._match(source, message);
    if (match == null) return;
    this._add(source, room, message, match);
    if (!source.isHistorical(message)) this._unread.add(key);
  }

  /// In-place copy (Twitch first-message flag, Kick / YouTube tombstone).
  void _replaced<T extends Object>(
    ChatMentionSource<T> source,
    T? previous,
    T? message,
  ) {
    if (message == null) return;
    final room = source.roomOfLive(message);
    if (room == null) return;
    final key = chatMentionKey(source.platform, room, source.idOf(message));
    final existing = this._entries[key];
    if (existing != null) {
      this._checked[message] = this._generation;
      this._entries[key] = existing.copyWith(message: message);
    } else {
      this._arrived(source, message);
    }
  }

  /// Ids that left a live list - checked against the buffers once the
  /// store's mutation is done (a switch moved them to a snapshot).
  final Map<ChatType, Set<String>> _leftIds = {};
  bool _verifyScheduled = false;

  void _left<T extends Object>(ChatMentionSource<T> source, T? message) {
    if (message == null) return;
    final id = source.idOf(message);
    if (!this._byMessage.containsKey('${source.platform.name}|$id')) return;
    this._leftIds.putIfAbsent(source.platform, () => {}).add(id);
    if (this._verifyScheduled) return;
    this._verifyScheduled = true;
    scheduleMicrotask(this._verifyLeft);
  }

  void _verifyLeft() {
    this._verifyScheduled = false;
    final pending = Map.of(this._leftIds);
    this._leftIds.clear();
    runInAction(() {
      for (final MapEntry(key: platform, value: ids) in pending.entries) {
        final source = this._sources[platform];
        if (source == null) continue;
        this._dropUnbuffered(source, ids);
      }
    });
  }

  void _dropUnbuffered<T extends Object>(
    ChatMentionSource<T> source,
    Set<String> ids,
  ) {
    final rooms = source.bufferedRooms();
    final buffered = <String, Set<String>>{};
    for (final id in ids) {
      for (final key in {...?this._byMessage['${source.platform.name}|$id']}) {
        final room = this._entries[key]?.room;
        if (room == null) continue;
        final roomIds = buffered[room] ??= {
          for (final message in rooms[room] ?? <T>[]) source.idOf(message),
        };
        if (!roomIds.contains(id)) this._remove(key);
      }
    }
  }

  /// Match every row [source] buffers under the current rules: new
  /// matches are listed (not unread), rows that no longer match leave.
  void _rescan<T extends Object>(ChatMentionSource<T> source) {
    this._generation++;
    runInAction(() {
      final seen = <String>{};
      for (final MapEntry(key: room, value: messages)
          in source.bufferedRooms().entries) {
        for (final message in messages) {
          final key = chatMentionKey(
            source.platform,
            room,
            source.idOf(message),
          );
          this._checked[message] = this._generation;
          final match = this._match(source, message);
          if (match == null) continue;
          seen.add(key);
          final existing = this._entries[key];
          if (existing == null) {
            this._add(source, room, message, match);
          } else {
            this._entries[key] = existing.copyWith(
              message: message,
              mention: match.mention,
              highlight: match.highlight,
            );
          }
        }
      }
      for (final key in [
        for (final entry in this._entries.values)
          if (entry.platform == source.platform && !seen.contains(entry.key))
            entry.key,
      ]) {
        this._remove(key);
      }
    });
  }

  void _add<T extends Object>(
    ChatMentionSource<T> source,
    String room,
    T message,
    ({bool mention, bool highlight}) match,
  ) {
    final entry = ChatMention(
      platform: source.platform,
      room: room,
      messageId: source.idOf(message),
      message: message,
      at: source.atOf(message),
      mention: match.mention,
      highlight: match.highlight,
      seq: ++this._seq,
    );
    this._entries[entry.key] = entry;
    this._byMessage
        .putIfAbsent('${source.platform.name}|${entry.messageId}', () => {})
        .add(entry.key);
  }

  void _remove(String key) {
    final entry = this._entries.remove(key);
    this._unread.remove(key);
    if (entry == null) return;
    final index = '${entry.platform.name}|${entry.messageId}';
    final keys = this._byMessage[index];
    keys?.remove(key);
    if (keys != null && keys.isEmpty) this._byMessage.remove(index);
    final jump = this.jumpRequest;
    if (jump != null &&
        jump.platform == entry.platform &&
        jump.room == entry.room &&
        jump.messageId == entry.messageId) {
      this.jumpRequest = null;
    }
  }

  void _removeWhere(bool Function(ChatMention entry) test) {
    runInAction(() {
      for (final key in [
        for (final entry in this._entries.values)
          if (test(entry)) entry.key,
      ]) {
        this._remove(key);
      }
    });
  }

  static ChatType _platformOf(ChatHistoryPlatform platform) =>
      switch (platform) {
        ChatHistoryPlatform.twitch => ChatType.Twitch,
        ChatHistoryPlatform.youtube => ChatType.YouTube,
        ChatHistoryPlatform.kick => ChatType.Kick,
      };

  @override
  void onBufferEvicted(
    ChatHistoryPlatform platform,
    String channelKey,
    Object message,
  ) {
    final type = _platformOf(platform);
    final source = this._sources[type];
    if (source == null) return;
    final id = source.idOfAny(message);
    if (id == null) return;
    final key = chatMentionKey(type, channelKey, id);
    if (!this._entries.containsKey(key)) return;
    runInAction(() => this._remove(key));
  }

  @override
  void onBufferChannelCleared(ChatHistoryPlatform platform, String channelKey) {
    final type = _platformOf(platform);
    this._removeWhere(
      (entry) => entry.platform == type && entry.room == channelKey,
    );
  }

  @override
  void onBufferPlatformCleared(ChatHistoryPlatform platform) {
    final type = _platformOf(platform);
    this._removeWhere((entry) => entry.platform == type);
  }
}
