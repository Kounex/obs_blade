import '../twitch_prediction.dart';
import '../twitch_vote.dart';

/// Which `channel.prediction.*` v1 event it was.
enum ChannelPredictionEventKind { begin, progress, lock, end }

/// `channel.prediction.begin` / `.progress` / `.lock` / `.end` v1
/// (EventSub reference, Prediction, fetched 2026-12-01). Condition
/// `broadcaster_user_id` only; a user token with
/// `channel:read:predictions` **or** `channel:manage:predictions` for that
/// user; cost 0. Wire facts:
///
/// - begin: outcomes carry `id`, `title`, `color` only - no counts.
/// - progress: "when users participate" - `users`, `channel_points`,
///   `top_predictors` (`channel_points_won` null while it runs).
/// - begin / progress have `locks_at`, lock has `locked_at` ("the totals
///   counted when the Prediction locked, and may not include predictions
///   made just before it locked. The final totals are in ... end").
/// - end: `status` lower case - `resolved` or `canceled`;
///   `winning_outcome_id` "If status is canceled, this is an empty
///   string"; `ended_at`.
/// - colors lower case (`blue` / `pink`).
class ChannelPredictionEvent {
  final ChannelPredictionEventKind kind;
  final TwitchPrediction prediction;

  const ChannelPredictionEvent(this.kind, this.prediction);

  static const Map<String, ChannelPredictionEventKind> types = {
    'channel.prediction.begin': ChannelPredictionEventKind.begin,
    'channel.prediction.progress': ChannelPredictionEventKind.progress,
    'channel.prediction.lock': ChannelPredictionEventKind.lock,
    'channel.prediction.end': ChannelPredictionEventKind.end,
  };

  /// [type]'s event payload; null for another type, a missing id /
  /// broadcaster or an end without `resolved` / `canceled`.
  static ChannelPredictionEvent? tryParse(String type, Object? json) {
    final kind = types[type];
    if (kind == null || json is! Map) return null;
    final id = json['id'];
    final broadcaster = json['broadcaster_user_id'];
    if (id is! String ||
        id.isEmpty ||
        broadcaster is! String ||
        broadcaster.isEmpty) {
      return null;
    }
    final status = switch (kind) {
      ChannelPredictionEventKind.begin ||
      ChannelPredictionEventKind.progress => TwitchPredictionStatus.active,
      ChannelPredictionEventKind.lock => TwitchPredictionStatus.locked,
      ChannelPredictionEventKind.end => TwitchPredictionStatus.tryParse(
        json['status'],
      ),
    };
    if (status == null ||
        (kind == ChannelPredictionEventKind.end &&
            status != TwitchPredictionStatus.resolved &&
            status != TwitchPredictionStatus.canceled)) {
      return null;
    }
    final winner = twitchVoteString(json['winning_outcome_id']);
    return ChannelPredictionEvent(
      kind,
      TwitchPrediction(
        id: id,
        broadcasterId: broadcaster,
        title: twitchVoteString(json['title']),
        outcomes: TwitchPrediction.outcomesFrom(json['outcomes']),
        status: status,
        winningOutcomeId:
            status == TwitchPredictionStatus.resolved && winner.isNotEmpty
            ? winner
            : null,
        startedAt: twitchVoteTime(json['started_at']),
        locksAt: twitchVoteTime(json['locks_at']),
        lockedAt: twitchVoteTime(json['locked_at']),
        endedAt: twitchVoteTime(json['ended_at']),
        hasCounts: kind != ChannelPredictionEventKind.begin,
      ),
    );
  }
}
