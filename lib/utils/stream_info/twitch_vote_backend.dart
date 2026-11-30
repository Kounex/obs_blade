import 'dart:async';

import 'package:mobx/mobx.dart';

import '../../stores/views/twitch_chat.dart';
import '../../types/classes/twitch/twitch_vote.dart';
import '../twitch/twitch_auth_service.dart';
import '../twitch/twitch_vote_common.dart';

/// What a [TwitchVoteController] needs from Twitch for one kind of vote
/// (polls, predictions): the session, the scope, the own channel's
/// EventSub snapshots, a signal to re-read, and the reads every kind
/// shares. The kinds add their own writes. Every failure comes out as
/// [TwitchVoteException].
abstract class TwitchVoteBackend<V extends TwitchVote> {
  /// The signed-in user's id (the broadcaster), null signed out. Reactive
  /// (reads the store's observable user), like the raid backend's.
  String? get sessionKey;

  /// Whether the token carries the kind's manage scope (a plain read of
  /// the stored grant)
  bool get hasScope;

  /// The own channel's EventSub snapshots of this kind, as they arrive
  Stream<V> get events;

  /// EventSub (re)connected - events may have been missed: re-read
  Stream<void> get resyncs;

  Future<TwitchBroadcasterType> broadcasterType();

  /// The newest one in Twitch's list (null without any)
  Future<V?> latest();

  void dispose();
}

/// The [TwitchChatStore] side every live vote backend shares: session,
/// refreshing token with one retry after a 401, and the resync signal
/// (the store's `chatConnectedAt` - set on every connect and every
/// reconnect after a drop).
mixin TwitchStoreVoteAccess {
  TwitchChatStore get store;

  String? get sessionKey => this.store.user?.id;

  StreamController<void>? _resyncs;
  ReactionDisposer? _resyncReaction;

  Stream<void> get resyncs {
    final controller = this._resyncs ??= StreamController<void>.broadcast();
    this._resyncReaction ??= reaction<DateTime?>(
      (_) => this.store.chatConnectedAt,
      (connected) {
        if (connected != null && !controller.isClosed) controller.add(null);
      },
    );
    return controller.stream;
  }

  void disposeVoteAccess() {
    this._resyncReaction?.call();
    this._resyncReaction = null;
    unawaited(this._resyncs?.close());
    this._resyncs = null;
  }

  String get broadcasterId {
    final id = this.store.user?.id;
    if (id == null || id.isEmpty) {
      throw const TwitchVoteException(TwitchVoteFailure.signInAgain);
    }
    return id;
  }

  /// [call] with the store's token; a 401 refreshes once and retries (a
  /// 401 means Twitch refused, so nothing was created - the only retry a
  /// create ever gets), a second 401 is the answer.
  Future<T> withVoteToken<T>(
    Future<T> Function(String token) call, {
    bool create = false,
  }) async {
    /// The token endpoint's own failure must not read as a Helix answer
    Future<String> token({bool forceRefresh = false}) async {
      try {
        return await this.store.accessTokenForCall(forceRefresh: forceRefresh);
      } on TwitchAuthException catch (e) {
        throw TwitchVoteException(
          e.statusCode == 400 || e.statusCode == 401 || e.statusCode == 403
              ? TwitchVoteFailure.signInAgain
              : TwitchVoteFailure.failed,
        );
      }
    }

    try {
      try {
        return await call(await token());
      } on TwitchAuthException catch (e) {
        if (e.statusCode != 401) rethrow;
        return await call(await token(forceRefresh: true));
      }
    } catch (e) {
      throw classifyTwitchVoteError(e, create: create);
    }
  }
}
