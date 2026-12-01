import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../types/classes/twitch/twitch_vote.dart';
import '../general_helper.dart';
import '../twitch/twitch_vote_common.dart';
import 'twitch_vote_backend.dart';

/// What the vote sheet can offer.
enum TwitchVoteAccess {
  signedOut,

  /// The token is from before the stream tools bundle - "Sign in again"
  missingScope,

  /// Asking Twitch whether the channel is Affiliate / Partner
  checking,

  /// Not Affiliate / Partner (`broadcaster_type` empty, or Create Poll's
  /// 403) - an explanation, no form
  notEligible,
  ready,
}

/// How long past a running vote's deadline the controller waits for its
/// EventSub event before it asks Helix (a dropped socket, a missed event)
const Duration kTwitchVoteOverdueGrace = Duration(seconds: 5);

/// State of one kind of Twitch vote on the own channel (a poll, a
/// prediction): the one running now ([current]), the last one that ended
/// this session ([result], dismissible), the channel's eligibility, and
/// the writes. App-lived (GetIt) - the banner in the chat and the sheet
/// share it, and a vote outlives the sheet. Bound to one session: a
/// sign-out, another account or a scope upgrade resets it, and an answer
/// that comes back after an await is dropped when the session or the
/// flow moved on.
///
/// Snapshots arrive from the create / update answers, `GET` reads and
/// EventSub events in any order; [TwitchVote.stage] / [TwitchVote.weight]
/// order them (never back a stage, never fewer votes). A `GET` never
/// brings back a result from before this session - only what was seen
/// running here shows as a result. No timers: the time left is computed
/// from [now]; the banner ticks and calls [checkOverdue]. Never throws;
/// failures land in [error] / [loadError] and Settings → Logs.
abstract class TwitchVoteController<V extends TwitchVote>
    extends ChangeNotifier {
  final TwitchVoteBackend<V> backend;
  final DateTime Function() _now;
  StreamSubscription<V>? _events;
  StreamSubscription<void>? _resyncs;

  TwitchVoteController(this.backend, {DateTime Function()? now})
    : _now = now ?? DateTime.now {
    this._events = this.backend.events.listen(this._onEvent);
    this._resyncs = this.backend.resyncs.listen((_) => this._onResync());
  }

  /// "poll" / "prediction" - log lines
  String get kindName;

  DateTime now() => this._now();

  String? _session;
  bool _scope = false;

  /// Bumped on a session / scope change - answers of an older one are
  /// dropped
  int _epoch = 0;
  bool _disposed = false;

  /// Null until known (or when the check failed - the form shows then,
  /// and Twitch's 403 decides)
  TwitchBroadcasterType? broadcasterType;

  /// The eligibility check / the read of the newest vote is out
  bool loading = false;

  /// The last read failed (the form still works)
  TwitchVoteException? loadError;

  /// Running (stage 0) or waiting for the broadcaster (stage 1)
  V? current;

  /// Ended this session, until dismissed or the next one begins
  V? result;

  /// A write (create / end / lock ...) is out
  bool busy = false;

  /// The last write's refusal
  TwitchVoteException? error;

  /// Ids seen running this session - a `GET` may show their end
  final Set<String> _seenRunning = {};

  /// Ids seen over - never running again
  final Set<String> _ended = {};
  final Set<String> _dismissed = {};

  /// Ids whose overdue read already went out
  final Set<String> _overdueAsked = {};

  TwitchVoteAccess get access {
    if (this.backend.sessionKey == null) return TwitchVoteAccess.signedOut;
    if (!this.backend.hasScope) return TwitchVoteAccess.missingScope;
    if (this.broadcasterType == TwitchBroadcasterType.normal) {
      return TwitchVoteAccess.notEligible;
    }
    if (this.loading && this.broadcasterType == null) {
      return TwitchVoteAccess.checking;
    }
    return TwitchVoteAccess.ready;
  }

  /// Time left on [current]'s clock (zero once it ran out), null without
  /// a deadline
  Duration? get remaining {
    final deadline = this.current?.deadline;
    if (deadline == null) return null;
    final left = deadline.difference(this.now());
    return left.isNegative ? Duration.zero : left;
  }

  /// Follows the backend's session and scope: a change resets everything
  /// and reads the channel's state again. The banner calls it when the
  /// session changes (and once at start); every action calls it too.
  void syncSession() {
    if (this._syncSession()) this._notify();
  }

  bool _syncSession() {
    final session = this.backend.sessionKey;
    final scope = session != null && this.backend.hasScope;
    if (session == this._session && scope == this._scope) return false;
    this._session = session;
    this._scope = scope;
    this._epoch++;
    this
      ..broadcasterType = null
      ..loading = false
      ..loadError = null
      ..current = null
      ..result = null
      ..busy = false
      ..error = null;
    this._seenRunning.clear();
    this._ended.clear();
    this._dismissed.clear();
    this._overdueAsked.clear();
    if (scope) unawaited(this.load());
    return true;
  }

  void _notify() {
    if (!this._disposed) this.notifyListeners();
  }

  bool _current(int epoch, String? session) =>
      !this._disposed &&
      epoch == this._epoch &&
      session == this.backend.sessionKey;

  void log(String what, TwitchVoteException e) =>
      GeneralHelper.logFailure('Twitch $kindName $what', e);

  /// Reads eligibility (once per session) and the newest vote. Safe to
  /// call any time (the sheet's open, Try again, a resync); one at a time.
  Future<void> load() async {
    this._syncSession();
    if (this._disposed || !this._scope || this.loading) return;
    final epoch = this._epoch;
    final session = this.backend.sessionKey;
    this
      ..loading = true
      ..loadError = null;
    this._notify();
    try {
      if (this.broadcasterType == null) {
        final type = await this.backend.broadcasterType();
        if (!this._current(epoch, session)) return;
        this.broadcasterType = type;
      }
      if (this.broadcasterType != TwitchBroadcasterType.normal) {
        final held = this.current?.id;
        final latest = await this.backend.latest();
        if (!this._current(epoch, session)) return;
        if (latest != null) this.apply(latest, fromRead: true);

        /// Helix lists newest first and runs one at a time: when the
        /// newest is another one (or none), the one held here ended
        /// while the app didn't hear it (socket down, backgrounded) -
        /// drop it, or its banner and actions stay stuck and the form
        /// hidden. Only if it's still the one held when the read went out
        /// (a create answer / begin event meanwhile is newer than this
        /// read). Not marked ended: how it ended is unknown, and a later
        /// read or event may still bring it back.
        if (held != null && latest?.id != held && this.current?.id == held) {
          this.current = null;
        }
      }
    } on TwitchVoteException catch (e) {
      if (!this._current(epoch, session)) return;
      this.loadError = e;
      this.log('read failed', e);
    }
    this.loading = false;
    this._notify();
  }

  /// Folds [snapshot] into the state (see the class doc). [fromRead]: it
  /// came from a `GET` - an ended vote this session never saw running is
  /// history, not a result.
  @protected
  void apply(V snapshot, {bool fromRead = false}) {
    final session = this._session;
    if (session == null ||
        (snapshot.broadcasterId.isNotEmpty &&
            snapshot.broadcasterId != session)) {
      return;
    }
    final id = snapshot.id;
    final current = this.current;
    if (snapshot.isOver) {
      this._ended.add(id);
      if (current != null && current.id == id) {
        this.current = null;
        this.result = this.merge(current, snapshot);
      } else if (this.result case final result? when result.id == id) {
        this.result = this.merge(result, snapshot);
      } else if (!this._dismissed.contains(id) &&
          (!fromRead || this._seenRunning.contains(id))) {
        this.result = snapshot;
      }
      if (this._dismissed.contains(id) && this.result?.id == id) {
        this.result = null;
      }
      return;
    }
    if (this._ended.contains(id)) return;
    this._seenRunning.add(id);
    if (current != null && current.id == id) {
      this.current = this.merge(current, snapshot);
    } else {
      /// A new one began: the last result makes room
      this
        ..current = snapshot
        ..result = null;
    }
  }

  /// [older] with [newer]'s state (the model's merge)
  @protected
  V merge(V older, V newer);

  void _onEvent(V snapshot) {
    if (this._disposed) return;
    this._syncSession();
    this.apply(snapshot);
    this._notify();
  }

  /// EventSub (re)connected - also after a sign-in again, which is how a
  /// scope upgrade reaches an open controller
  void _onResync() {
    if (this._disposed) return;
    if (this._syncSession()) {
      this._notify();
    } else if (this._scope) {
      unawaited(this.load());
    }
  }

  /// The banner's tick: [current]'s clock ran out [kTwitchVoteOverdueGrace]
  /// ago and no event moved it on - ask Helix once.
  void checkOverdue() {
    final current = this.current;
    final deadline = current?.deadline;
    if (current == null ||
        deadline == null ||
        this.loading ||
        this._overdueAsked.contains(current.id) ||
        this.now().isBefore(deadline.add(kTwitchVoteOverdueGrace))) {
      return;
    }
    this._overdueAsked.add(current.id);
    unawaited(this.load());
  }

  /// Hides [result] (the banner's ✕); it doesn't come back
  void dismissResult() {
    final result = this.result;
    if (result == null) return;
    this._dismissed.add(result.id);
    this.result = null;
    this._notify();
  }

  /// Clears [error] (the form changed, the sheet closed)
  void clearError() {
    if (this.error == null) return;
    this.error = null;
    this._notify();
  }

  /// One write: busy while out, its answer folded in. A refusal that
  /// describes a state (one already running, it ended meanwhile, it's
  /// gone) re-reads instead of only showing an error. Returns whether
  /// Twitch took it.
  @protected
  Future<bool> runWrite(
    String what,
    Future<V> Function() call, {
    bool create = false,
  }) async {
    this._syncSession();
    if (this.busy || !this._scope) return false;
    final epoch = this._epoch;
    final session = this.backend.sessionKey;
    this
      ..busy = true
      ..error = null;
    this._notify();
    var ok = false;
    try {
      final answer = await call();
      if (!this._current(epoch, session)) return false;
      this.apply(answer);
      ok = true;
    } on TwitchVoteException catch (e) {
      if (!this._current(epoch, session)) return false;
      if (!e.isState) this.log('$what failed', e);
      switch (e.kind) {
        case TwitchVoteFailure.notEligible:
          this.broadcasterType = TwitchBroadcasterType.normal;
        case TwitchVoteFailure.alreadyRunning ||
            TwitchVoteFailure.wrongState ||
            TwitchVoteFailure.removed ||
            TwitchVoteFailure.notFound:
          this.error = e;
          this.busy = false;
          unawaited(this.load());
        default:
          this.error = e;
      }
    }
    this.busy = false;
    this._notify();
    return ok;
  }

  @override
  void dispose() {
    this._disposed = true;
    this._epoch++;
    unawaited(this._events?.cancel());
    unawaited(this._resyncs?.cancel());
    this.backend.dispose();
    super.dispose();
  }
}

/// The user-facing text for a poll / prediction refusal. [kind] is
/// "poll" / "prediction".
String twitchVoteFailureText(TwitchVoteException error, String kind) =>
    switch (error.kind) {
      TwitchVoteFailure.signInAgain =>
        'Twitch refused - sign in to Twitch again to allow ${kind}s.',
      TwitchVoteFailure.notEligible =>
        'Twitch ${kind}s are for Affiliates and Partners.',
      TwitchVoteFailure.channelPointsOff =>
        kind == 'poll'
            ? 'Channel Points are off for your channel - turn off extra '
                  'votes, or turn Channel Points on in your Twitch creator '
                  'dashboard.'
            : 'Predictions use Channel Points, which aren\'t on for your '
                  'channel - Affiliates and Partners turn them on in the '
                  'Twitch creator dashboard.',
      TwitchVoteFailure.alreadyRunning =>
        'A $kind is already running on your channel.',
      TwitchVoteFailure.automod =>
        'Twitch\'s AutoMod blocked a word in the choices - change it and '
            'try again.',
      TwitchVoteFailure.tooLong =>
        'Twitch says a title is too long - shorten it and try again.',
      TwitchVoteFailure.wrongState => 'This $kind already ended.',
      TwitchVoteFailure.refused =>
        error.detail != null
            ? 'Twitch refused the $kind: ${error.detail}'
            : 'Twitch refused the $kind.',
      TwitchVoteFailure.removed => 'Twitch removed this $kind.',
      TwitchVoteFailure.notFound => 'Twitch couldn\'t find this $kind.',
      TwitchVoteFailure.rateLimited =>
        'Twitch is getting too many requests - wait a minute and try again.',
      TwitchVoteFailure.failed =>
        'Couldn\'t reach Twitch. Check the connection and try again.',
    };
