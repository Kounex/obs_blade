/// What a Twitch poll and a Twitch prediction share for the vote
/// controller ([TwitchVoteController]): an id, a title, where it is in its
/// life and how much has come in - the controller reconciles the Helix
/// answers and EventSub events, which arrive in any order, by these.
abstract class TwitchVote {
  String get id;

  /// The channel it runs on (empty when the source didn't say)
  String get broadcasterId;
  String get title;

  /// 0 running (poll ACTIVE, prediction ACTIVE), 1 waiting for the
  /// broadcaster (prediction LOCKED), 2 over (any end). A vote never goes
  /// back a stage.
  int get stage;

  /// Total votes / points so far - grows while it runs. Of two snapshots
  /// at the same [stage], the one with more is newer (a create answer with
  /// zero votes must not overwrite a progress event).
  int get weight;

  /// When the running stage ends on its own (poll end, prediction lock);
  /// null when unknown or not running.
  DateTime? get deadline;

  /// Whether the event / answer carried counts (`channel.poll.begin` and
  /// `channel.prediction.begin` don't): a snapshot without them keeps the
  /// counts already known.
  bool get hasCounts;

  bool get isOver => this.stage >= 2;
}

/// Reads a JSON number that may come as a string (defensive - Helix sends
/// integers) - null when it's neither.
int? twitchVoteInt(Object? value) => switch (value) {
  final num number => number.toInt(),
  final String text => int.tryParse(text),
  _ => null,
};

DateTime? twitchVoteTime(Object? value) =>
    value is String && value.isNotEmpty ? DateTime.tryParse(value) : null;

String twitchVoteString(Object? value) => value is String ? value : '';

/// A title's length as the vote forms count it: Unicode code points (an
/// emoji is one). Twitch's own counting isn't documented - its 400 "too
/// long" is worded if it counts differently.
int twitchVoteTextLength(String text) => text.runes.length;

/// "15 s" / "2 min" / "1 min 30 s" - a vote's duration or time left.
String formatTwitchVoteSeconds(int seconds) {
  if (seconds < 60) return '$seconds s';
  final minutes = seconds ~/ 60;
  final rest = seconds % 60;
  return rest == 0 ? '$minutes min' : '$minutes min $rest s';
}

/// "1:05" / "0:09" - the time left on a running vote's clock.
String formatTwitchVoteClock(Duration left) {
  final seconds = (left.inMilliseconds / 1000).ceil();
  if (seconds >= 3600) {
    final minutes = (seconds % 3600) ~/ 60;
    return '${seconds ~/ 3600}:${minutes.toString().padLeft(2, '0')}:'
        '${(seconds % 60).toString().padLeft(2, '0')}';
  }
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}
