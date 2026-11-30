import 'twitch_vote.dart';

/// A prediction's status. Helix sends them upper case (`ACTIVE`, `LOCKED`,
/// `RESOLVED`, `CANCELED`), EventSub's `channel.prediction.end` lower case
/// (`resolved`, `canceled`); begin / progress carry none (active), lock
/// none (locked).
enum TwitchPredictionStatus {
  active,

  /// No more predictions - waits for the broadcaster to resolve or cancel
  /// ("If you don't select a winning outcome within 24 hours, all points
  /// are returned")
  locked,
  resolved,

  /// Points refunded
  canceled;

  static TwitchPredictionStatus? tryParse(Object? value) => switch (value) {
    final String text => switch (text.toLowerCase()) {
      'active' => TwitchPredictionStatus.active,
      'locked' => TwitchPredictionStatus.locked,
      'resolved' => TwitchPredictionStatus.resolved,
      'canceled' || 'cancelled' => TwitchPredictionStatus.canceled,
      _ => null,
    },
    _ => null,
  };
}

/// "BLUE" / "PINK" (Helix) or "blue" / "pink" (EventSub): two outcomes
/// are blue and pink, more are all blue.
enum TwitchPredictionColor { blue, pink }

class TwitchPredictor {
  final String userName;
  final int pointsUsed;

  /// Null until it's resolved (EventSub sends null before)
  final int? pointsWon;

  const TwitchPredictor({
    required this.userName,
    required this.pointsUsed,
    this.pointsWon,
  });

  static TwitchPredictor? tryParse(Object? json) {
    if (json is! Map) return null;
    final name = twitchVoteString(json['user_name']);
    final login = twitchVoteString(json['user_login']);
    if (name.isEmpty && login.isEmpty) return null;
    return TwitchPredictor(
      userName: name.isNotEmpty ? name : login,
      pointsUsed: twitchVoteInt(json['channel_points_used']) ?? 0,
      pointsWon: twitchVoteInt(json['channel_points_won']),
    );
  }
}

class TwitchPredictionOutcome {
  final String id;
  final String title;
  final TwitchPredictionColor color;

  /// "The number of users who chose this outcome" (also those who took
  /// part without points, where points can't be used)
  final int users;
  final int channelPoints;
  final List<TwitchPredictor> topPredictors;

  const TwitchPredictionOutcome({
    required this.id,
    required this.title,
    this.color = TwitchPredictionColor.blue,
    this.users = 0,
    this.channelPoints = 0,
    this.topPredictors = const [],
  });

  static TwitchPredictionOutcome? tryParse(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    if (id is! String || id.isEmpty) return null;
    return TwitchPredictionOutcome(
      id: id,
      title: twitchVoteString(json['title']),
      color: twitchVoteString(json['color']).toLowerCase() == 'pink'
          ? TwitchPredictionColor.pink
          : TwitchPredictionColor.blue,
      users: twitchVoteInt(json['users']) ?? 0,
      channelPoints: twitchVoteInt(json['channel_points']) ?? 0,
      topPredictors: [
        if (json['top_predictors'] case final List predictors)
          for (final predictor in predictors)
            ?TwitchPredictor.tryParse(predictor),
      ],
    );
  }
}

/// A Twitch Channel Points prediction - from Helix (`GET / POST / PATCH
/// /predictions`, facts in [TwitchPredictionService]) or an EventSub
/// `channel.prediction.*` event ([ChannelPredictionEvent]). Plain class,
/// parsed defensively.
class TwitchPrediction implements TwitchVote {
  @override
  final String id;
  @override
  final String broadcasterId;
  @override
  final String title;
  final List<TwitchPredictionOutcome> outcomes;
  final TwitchPredictionStatus status;

  /// Null unless resolved (Helix null, EventSub "" on a cancel)
  final String? winningOutcomeId;
  final DateTime? startedAt;

  /// When predictions close on their own: EventSub's `locks_at`, or Helix
  /// `created_at` + `prediction_window`
  final DateTime? locksAt;
  final DateTime? lockedAt;
  final DateTime? endedAt;

  @override
  final bool hasCounts;

  const TwitchPrediction({
    required this.id,
    this.broadcasterId = '',
    required this.title,
    required this.outcomes,
    required this.status,
    this.winningOutcomeId,
    this.startedAt,
    this.locksAt,
    this.lockedAt,
    this.endedAt,
    this.hasCounts = true,
  });

  /// A Helix `data[]` entry; null without an id or a known status.
  static TwitchPrediction? fromHelix(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final status = TwitchPredictionStatus.tryParse(json['status']);
    if (id is! String || id.isEmpty || status == null) return null;
    final created = twitchVoteTime(json['created_at']);
    final window = twitchVoteInt(json['prediction_window']);
    final winner = twitchVoteString(json['winning_outcome_id']);
    return TwitchPrediction(
      id: id,
      broadcasterId: twitchVoteString(json['broadcaster_id']),
      title: twitchVoteString(json['title']),
      outcomes: outcomesFrom(json['outcomes']),
      status: status,
      winningOutcomeId: winner.isEmpty ? null : winner,
      startedAt: created,
      locksAt: created != null && window != null
          ? created.add(Duration(seconds: window))
          : null,
      lockedAt: twitchVoteTime(json['locked_at']),
      endedAt: twitchVoteTime(json['ended_at']),
    );
  }

  static List<TwitchPredictionOutcome> outcomesFrom(Object? json) => [
    if (json is List)
      for (final outcome in json) ?TwitchPredictionOutcome.tryParse(outcome),
  ];

  @override
  int get stage => switch (this.status) {
    TwitchPredictionStatus.active => 0,
    TwitchPredictionStatus.locked => 1,
    _ => 2,
  };

  @override
  bool get isOver => this.stage >= 2;

  int get totalPoints =>
      this.outcomes.fold(0, (sum, o) => sum + o.channelPoints);
  int get totalUsers => this.outcomes.fold(0, (sum, o) => sum + o.users);

  @override
  int get weight => this.totalPoints + this.totalUsers;

  @override
  DateTime? get deadline =>
      this.status == TwitchPredictionStatus.active ? this.locksAt : null;

  TwitchPredictionOutcome? get winner {
    final id = this.winningOutcomeId;
    if (id == null) return null;
    for (final outcome in this.outcomes) {
      if (outcome.id == id) return outcome;
    }
    return null;
  }

  /// [outcome]'s share of the points, 0-100 (by users while no points
  /// came in - predictions where points can't be used)
  int percentOf(TwitchPredictionOutcome outcome) {
    final points = this.totalPoints;
    if (points > 0) return (outcome.channelPoints * 100 / points).round();
    final users = this.totalUsers;
    return users == 0 ? 0 : (outcome.users * 100 / users).round();
  }

  /// This prediction with [newer]'s state - same rules as
  /// `TwitchPoll.merge`: never back a stage, never less at the same
  /// stage, a snapshot without counts keeps the known ones, fields the
  /// newer one lacks are kept.
  TwitchPrediction merge(TwitchPrediction newer) {
    if (newer.id != this.id) return newer;
    if (newer.stage < this.stage) return this;
    final keepCounts =
        !newer.hasCounts ||
        (newer.stage == this.stage && newer.weight < this.weight);
    return TwitchPrediction(
      id: this.id,
      broadcasterId: newer.broadcasterId.isNotEmpty
          ? newer.broadcasterId
          : this.broadcasterId,
      title: newer.title.isNotEmpty ? newer.title : this.title,
      outcomes: keepCounts && this.outcomes.isNotEmpty
          ? this.outcomes
          : newer.outcomes,
      status: newer.status,
      winningOutcomeId: newer.winningOutcomeId ?? this.winningOutcomeId,
      startedAt: newer.startedAt ?? this.startedAt,
      locksAt: newer.locksAt ?? this.locksAt,
      lockedAt: newer.lockedAt ?? this.lockedAt,
      endedAt: newer.endedAt ?? this.endedAt,
      hasCounts: this.hasCounts || newer.hasCounts,
    );
  }
}
