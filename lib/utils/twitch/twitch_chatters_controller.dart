import 'package:flutter/foundation.dart';

import '../../stores/views/twitch_chat.dart';
import '../general_helper.dart';
import 'twitch_auth_service.dart';
import 'twitch_chatters_service.dart';

/// The room a chatters list is for: the channel on screen and the
/// signed-in user reading it as its moderator (or broadcaster).
typedef TwitchChattersRoom = ({String broadcasterId, String moderatorId});

/// What [TwitchChattersController] needs from Twitch. Every failure
/// comes out as [TwitchChattersException].
abstract class TwitchChattersBackend {
  /// The room on screen now; null signed out.
  TwitchChattersRoom? get room;

  /// Whether the token carries `moderator:read:chatters` (a plain read of
  /// the stored grant, like the store's scope getters).
  bool get canRead;

  Future<TwitchChattersPage> fetch(TwitchChattersRoom room, {String? after});
}

/// The live [TwitchChattersBackend]: the [TwitchChatStore]'s selected
/// channel and refreshing token, Helix through [TwitchChattersService].
class LiveTwitchChattersBackend implements TwitchChattersBackend {
  final TwitchChatStore store;
  final TwitchChattersService service;

  LiveTwitchChattersBackend(this.store, {TwitchChattersService? service})
    : service = service ?? TwitchChattersService();

  @override
  TwitchChattersRoom? get room {
    final user = this.store.user;
    if (user == null) return null;
    return (
      broadcasterId: this.store.effectiveBroadcasterId,
      moderatorId: user.id,
    );
  }

  @override
  bool get canRead => this.store.canReadChatters;

  /// The store's token; a 401 refreshes once and retries, a second 401
  /// is the answer. A token-endpoint refusal is a sign-in-again.
  @override
  Future<TwitchChattersPage> fetch(
    TwitchChattersRoom room, {
    String? after,
  }) async {
    Future<String> token({bool forceRefresh = false}) async {
      try {
        return await this.store.accessTokenForCall(forceRefresh: forceRefresh);
      } on TwitchAuthException catch (e) {
        throw TwitchChattersException(
          e.statusCode == 400 || e.statusCode == 401 || e.statusCode == 403
              ? TwitchChattersFailure.signInAgain
              : TwitchChattersFailure.failed,
        );
      }
    }

    Future<TwitchChattersPage> call(String token) => this.service.fetchChatters(
      accessToken: token,
      broadcasterId: room.broadcasterId,
      moderatorId: room.moderatorId,
      after: after,
    );

    try {
      try {
        return await call(await token());
      } on TwitchAuthException catch (e) {
        if (e.statusCode != 401) rethrow;
        return await call(await token(forceRefresh: true));
      }
    } catch (e) {
      throw classifyTwitchChattersError(e, nextPage: after != null);
    }
  }
}

/// The chatters list of the Twitch channel on screen: the first page on
/// [load], more with [loadMore] (1,000 a page), deduped by user id (the
/// list moves while it is paged), filtered by name on the device - Helix
/// has no search here, so [filter] covers what is loaded. Every answer
/// is checked against the room and the request it was asked for (a
/// channel switch, a sign-out or a reload meanwhile drops it). Never
/// throws; failures land in [error] and Settings → Logs.
class TwitchChattersController extends ChangeNotifier {
  final TwitchChattersBackend backend;

  TwitchChattersController(this.backend);

  final List<TwitchChatter> _chatters = [];
  final Set<String> _ids = {};

  TwitchChattersRoom? _room;
  String? _cursor;
  int _generation = 0;
  bool _disposed = false;

  /// Everyone connected, as Twitch counted on the last page (moves while
  /// paging); null before the first answer.
  int? total;

  /// The first page is loading.
  bool loading = false;

  /// A next page is loading.
  bool loadingMore = false;

  /// The last failure - for a next page it sits under the loaded rows.
  TwitchChattersException? error;

  String filter = '';

  int get loadedCount => this._chatters.length;

  bool get hasMore => this._cursor != null;

  /// Loaded chatters whose name contains [filter] (case-insensitive), in
  /// Twitch's order.
  List<TwitchChatter> get visible {
    final needle = this.filter.trim().toLowerCase();
    if (needle.isEmpty) return List.unmodifiable(this._chatters);
    return [
      for (final chatter in this._chatters)
        if (chatter.login.toLowerCase().contains(needle) ||
            chatter.displayName.toLowerCase().contains(needle))
          chatter,
    ];
  }

  void setFilter(String value) {
    this.filter = value;
    this._notify();
  }

  /// The first page (again): everything loaded so far is dropped.
  Future<void> load() async {
    final generation = ++this._generation;
    this._chatters.clear();
    this._ids.clear();
    this._cursor = null;
    this.total = null;
    this.error = null;
    this.loadingMore = false;
    final room = this._room = this.backend.room;
    if (room == null || !this.backend.canRead) {
      this.loading = false;
      this.error = const TwitchChattersException(
        TwitchChattersFailure.signInAgain,
      );
      this._notify();
      return;
    }
    this.loading = true;
    this._notify();
    await this._fetch(generation, room, null);
  }

  Future<void> loadMore() async {
    final room = this._room;
    final cursor = this._cursor;
    if (room == null || cursor == null || this.loading || this.loadingMore) {
      return;
    }
    final generation = this._generation;
    this.loadingMore = true;
    this.error = null;
    this._notify();
    await this._fetch(generation, room, cursor);
  }

  Future<void> _fetch(
    int generation,
    TwitchChattersRoom room,
    String? after,
  ) async {
    bool current() =>
        !this._disposed &&
        generation == this._generation &&
        this.backend.room == room;
    try {
      final page = await this.backend.fetch(room, after: after);
      if (!current()) return;
      for (final chatter in page.chatters) {
        if (this._ids.add(chatter.userId)) this._chatters.add(chatter);
      }
      this._cursor = page.cursor;
      this.total = page.total;
    } on TwitchChattersException catch (e) {
      if (!current()) return;
      this.error = e;

      /// The list moved on under the cursor: what's loaded stays, the
      /// rest needs a reload
      if (e.kind == TwitchChattersFailure.listChanged) this._cursor = null;
      if (e.kind != TwitchChattersFailure.listChanged) {
        GeneralHelper.logFailure('Twitch chatters list failed', e);
      }
    }
    this.loading = false;
    this.loadingMore = false;
    this._notify();
  }

  void _notify() {
    if (!this._disposed) this.notifyListeners();
  }

  @override
  void dispose() {
    this._disposed = true;
    this._generation++;
    super.dispose();
  }
}
