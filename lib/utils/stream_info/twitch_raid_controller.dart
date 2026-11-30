import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../types/classes/twitch/eventsub/channel_raid_event.dart';
import '../../types/classes/twitch/twitch_channel_search_result.dart';
import '../general_helper.dart';
import '../twitch/twitch_channel_service.dart' show sortChannelSearchResults;
import '../twitch/twitch_raid_service.dart';
import 'twitch_raid_backend.dart';

/// Where a raid is.
enum TwitchRaidPhase {
  /// Picking a target (search)
  idle,

  /// A target picked, waiting for "Start raid"
  confirming,

  /// `POST /raids` out
  starting,

  /// Twitch accepted it; its countdown runs until [TwitchRaidController.
  /// deadline] (or Raid Now on twitch.tv). Past the deadline without a
  /// `channel.raid` it "should have gone out".
  pending,

  /// `channel.raid` confirmed it went out
  sent,

  /// Cancelled from here (204)
  cancelled,

  /// Cancel found no pending raid (404): it already went, or was
  /// cancelled on twitch.tv
  gone,
}

/// State of a Twitch raid: target search, confirm, start, the countdown
/// with cancel, and the outcome. App-lived (GetIt), not the sheet's:
/// Helix can't list a pending raid, so closing the stream info sheet
/// mid-countdown must not lose Cancel. Bound to one session - a sign-out
/// or another account resets it, and every answer that comes back after
/// an await is dropped when the session or the flow moved on. Has no
/// timers: the countdown is computed from [now] (an iOS suspension can't
/// leave it stale), the panel ticks while it shows. Never throws;
/// failures land in [error] / [searchError] and Settings → Logs.
class TwitchRaidController extends ChangeNotifier {
  final TwitchRaidBackend backend;
  final DateTime Function() _now;
  StreamSubscription<ChannelRaidEvent>? _events;

  TwitchRaidController(this.backend, {DateTime Function()? now})
    : _now = now ?? DateTime.now {
    this._events = this.backend.outgoingRaids.listen(this._onRaidEvent);
  }

  DateTime now() => this._now();

  /// The session the state belongs to
  String? _session;

  /// Bumped on a session reset and whenever the flow moves on - in-flight
  /// answers of an older epoch are dropped
  int _epoch = 0;
  int _searchGeneration = 0;
  bool _disposed = false;

  String query = '';
  bool searching = false;
  List<TwitchChannelSearchResult> results = const [];
  TwitchRaidException? searchError;

  TwitchRaidPhase phase = TwitchRaidPhase.idle;

  /// The channel picked / raided. Null for a raid that was already waiting
  /// when this one was asked for (409 - from twitch.tv or a bot; Helix
  /// doesn't say where it goes)
  TwitchChannelSearchResult? target;

  /// When Twitch sends the viewers at the latest: the 200's arrival plus
  /// [kTwitchRaidCountdown] (a 409's raid started earlier - the same bound
  /// is the longest it can still wait)
  DateTime? deadline;

  bool cancelling = false;

  /// The last start / cancel refusal, shown in the current phase
  TwitchRaidException? error;

  /// The `channel.raid` that confirmed the raid ([TwitchRaidPhase.sent])
  ChannelRaidEvent? sentEvent;

  /// Follows the backend's session: a sign-out or another account resets
  /// everything. The panel calls it when the session changes (and once at
  /// start); every action calls it too.
  void syncSession() {
    if (this._syncSession()) this._notify();
  }

  bool _syncSession() {
    final session = this.backend.sessionKey;
    if (session == this._session) return false;
    this._session = session;
    this._epoch++;
    this._searchGeneration++;
    this
      ..query = ''
      ..searching = false
      ..results = const []
      ..searchError = null
      ..phase = TwitchRaidPhase.idle
      ..target = null
      ..deadline = null
      ..cancelling = false
      ..error = null
      ..sentEvent = null;
    return true;
  }

  void _notify() {
    if (!this._disposed) this.notifyListeners();
  }

  bool _current(int epoch, String? session) =>
      !this._disposed &&
      epoch == this._epoch &&
      session == this.backend.sessionKey;

  /// Time left in the countdown (zero once it's over), null outside
  /// [TwitchRaidPhase.pending]
  Duration? get remaining {
    final deadline = this.deadline;
    if (this.phase != TwitchRaidPhase.pending || deadline == null) return null;
    final left = deadline.difference(this.now());
    return left.isNegative ? Duration.zero : left;
  }

  /// Pending past the countdown without a `channel.raid`: it should have
  /// gone out (Twitch sends the event only for raids it alerts the target
  /// about, and the socket can drop - so no event isn't a failure)
  bool get countdownOver => this.remaining == Duration.zero;

  /// A raid in the works the user can still cancel
  bool get canCancel =>
      this.phase == TwitchRaidPhase.pending &&
      !this.countdownOver &&
      !this.cancelling;

  void _log(String what, TwitchRaidException e) {
    /// Normal states, not failures
    if (e.kind == TwitchRaidFailure.noPendingRaid ||
        e.kind == TwitchRaidFailure.alreadyRaiding) {
      return;
    }
    GeneralHelper.logFailure('Twitch $what', e);
  }

  /// Channel search for [text] (the panel debounces). Fewer than two
  /// characters clears the results; only the newest query's answer
  /// shows. Live channels first (Helix order within each), the own
  /// channel left out (Twitch refuses a raid on yourself).
  Future<void> search(String text) async {
    this._syncSession();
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
      final hits = await this.backend.searchChannels(query);
      if (!current()) return;
      this.results = sortChannelSearchResults([
        for (final hit in hits)
          if (hit.id != session) hit,
      ], modIds: const {});
    } on TwitchRaidException catch (e) {
      if (!current()) return;
      this
        ..results = const []
        ..searchError = e;
      this._log('raid channel search failed', e);
    }
    this.searching = false;
    this._notify();
  }

  /// Picks [target] and asks for the confirm
  void pick(TwitchChannelSearchResult target) {
    this._syncSession();
    if (this.phase != TwitchRaidPhase.idle &&
        this.phase != TwitchRaidPhase.confirming) {
      return;
    }
    this
      ..phase = TwitchRaidPhase.confirming
      ..target = target
      ..error = null;
    this._notify();
  }

  /// Back to the search (confirm's "Back", an outcome's "Done")
  void reset() {
    this._syncSession();
    if (this.phase == TwitchRaidPhase.starting ||
        (this.phase == TwitchRaidPhase.pending && !this.countdownOver)) {
      return;
    }
    this._epoch++;
    this
      ..phase = TwitchRaidPhase.idle
      ..target = null
      ..deadline = null
      ..cancelling = false
      ..error = null
      ..sentEvent = null;
    this._notify();
  }

  /// The sheet closed on the confirm: back to the search (the live gate
  /// is checked again on the next open). Nothing else is touched.
  void dropConfirm() {
    if (this.phase != TwitchRaidPhase.confirming) return;
    this
      ..phase = TwitchRaidPhase.idle
      ..target = null
      ..error = null;
    this._notify();
  }

  /// Starts the raid on the confirmed target. Never retried on its own
  /// (a timeout may have started it - the next try's 409 shows it).
  Future<void> start() async {
    this._syncSession();
    final target = this.target;
    if (this.phase != TwitchRaidPhase.confirming || target == null) return;
    final epoch = ++this._epoch;
    final session = this.backend.sessionKey;
    this
      ..phase = TwitchRaidPhase.starting
      ..error = null;
    this._notify();
    try {
      await this.backend.startRaid(target.id);
      if (!this._current(epoch, session)) return;
      this
        ..phase = TwitchRaidPhase.pending
        ..deadline = this.now().add(kTwitchRaidCountdown);
    } on TwitchRaidException catch (e) {
      if (!this._current(epoch, session)) return;
      this._log('raid start failed', e);
      if (e.kind == TwitchRaidFailure.alreadyRaiding) {
        /// A raid is waiting already (a timed-out try that went through,
        /// twitch.tv, a bot) - Cancel works for it whoever started it
        this
          ..phase = TwitchRaidPhase.pending
          ..target = null
          ..deadline = this.now().add(kTwitchRaidCountdown);
      } else {
        this
          ..phase = TwitchRaidPhase.confirming
          ..error = e;
      }
    }
    this._notify();
  }

  /// Cancels the pending raid (`DELETE /raids`). A 404 means none was
  /// waiting any more - it went out or was cancelled on twitch.tv.
  Future<void> cancel() async {
    this._syncSession();
    if (!this.canCancel) return;
    final epoch = this._epoch;
    final session = this.backend.sessionKey;
    this
      ..cancelling = true
      ..error = null;
    this._notify();
    try {
      await this.backend.cancelRaid();
      if (!this._current(epoch, session)) return;
      this.phase = TwitchRaidPhase.cancelled;
    } on TwitchRaidException catch (e) {
      if (!this._current(epoch, session)) return;
      this._log('raid cancel failed', e);
      if (e.kind == TwitchRaidFailure.noPendingRaid) {
        this.phase = TwitchRaidPhase.gone;
      } else {
        this.error = e;
      }
    }
    this.cancelling = false;
    this._notify();
  }

  /// `channel.raid` for the own channel: confirms a pending raid (also
  /// past its countdown). A cancel still out is dropped - the raid went.
  void _onRaidEvent(ChannelRaidEvent event) {
    if (this._disposed) return;
    this._syncSession();
    if (event.fromBroadcasterId != this._session ||
        this.phase != TwitchRaidPhase.pending) {
      return;
    }
    this._epoch++;
    this
      ..phase = TwitchRaidPhase.sent
      ..sentEvent = event
      ..cancelling = false
      ..error = null;
    this._notify();
  }

  @override
  void dispose() {
    this._disposed = true;
    this._epoch++;
    unawaited(this._events?.cancel());
    super.dispose();
  }
}

/// The user-facing text for a raid failure.
String twitchRaidFailureText(TwitchRaidException error) => switch (error.kind) {
  TwitchRaidFailure.signInAgain =>
    'Twitch refused - sign in to Twitch again to allow raids.',
  TwitchRaidFailure.blocked =>
    'You can\'t raid this channel - it has blocked you.',
  TwitchRaidFailure.notAccepted =>
    'This channel doesn\'t accept raids from you (its raid settings).',
  TwitchRaidFailure.tooManyViewers =>
    'Twitch refused: too many viewers for this raid.',
  TwitchRaidFailure.self => 'You can\'t raid your own channel.',
  TwitchRaidFailure.refused =>
    error.detail != null
        ? 'Twitch refused the raid: ${error.detail}'
        : 'Twitch refused the raid.',
  TwitchRaidFailure.targetNotFound => 'Twitch couldn\'t find this channel.',
  TwitchRaidFailure.alreadyRaiding => 'A raid is already waiting.',
  TwitchRaidFailure.noPendingRaid => 'No raid is waiting on Twitch.',
  TwitchRaidFailure.rateLimited =>
    'Twitch allows 10 raid starts and cancels in 10 minutes - wait a '
        'few minutes and try again.',
  TwitchRaidFailure.failed =>
    'Couldn\'t reach Twitch. Check the connection and try again.',
};

/// "1:05" / "0:09" - the countdown left.
String formatRaidCountdown(Duration left) {
  final seconds = (left.inMilliseconds / 1000).ceil();
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}
