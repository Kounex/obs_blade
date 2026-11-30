import '../../types/classes/twitch/twitch_vote.dart';
import '../twitch/twitch_poll_service.dart';

/// Duration presets of the poll form (seconds) - all inside Twitch's
/// 15-1800.
const List<int> kTwitchPollDurations = [15, 30, 60, 120, 300, 600, 1800];
const int kTwitchPollDefaultSeconds = 120;
const int kTwitchPollDefaultPointsPerVote = 100;

/// The poll form as typed, with the checks Create Poll would refuse
/// (limits in [TwitchPollService]). Blank choice rows are left out (like
/// the YouTube poll form); everything is trimmed before it's counted.
class TwitchPollDraft {
  final String title;

  /// One entry per choice row, as typed
  final List<String> choices;
  final int durationSeconds;
  final bool channelPoints;

  /// The points-per-vote field, as typed
  final String pointsPerVote;

  const TwitchPollDraft({
    this.title = '',
    this.choices = const ['', ''],
    this.durationSeconds = kTwitchPollDefaultSeconds,
    this.channelPoints = false,
    this.pointsPerVote = '$kTwitchPollDefaultPointsPerVote',
  });

  TwitchPollDraft copyWith({
    String? title,
    List<String>? choices,
    int? durationSeconds,
    bool? channelPoints,
    String? pointsPerVote,
  }) => TwitchPollDraft(
    title: title ?? this.title,
    choices: choices ?? this.choices,
    durationSeconds: durationSeconds ?? this.durationSeconds,
    channelPoints: channelPoints ?? this.channelPoints,
    pointsPerVote: pointsPerVote ?? this.pointsPerVote,
  );

  String get trimmedTitle => this.title.trim();

  /// The choices that will be sent
  List<String> get filledChoices => [
    for (final choice in this.choices)
      if (choice.trim().isNotEmpty) choice.trim(),
  ];

  bool get canAddChoice => this.choices.length < kTwitchPollMaxChoices;
  bool get canRemoveChoice => this.choices.length > kTwitchPollMinChoices;

  /// Points per vote as sent, null when the field isn't a whole number
  int? get points => int.tryParse(this.pointsPerVote.trim());

  /// Why the question can't go out as typed (null: fine). Empty isn't a
  /// problem to show - the Start button just stays off.
  String? get titleProblem =>
      twitchVoteTextLength(this.trimmedTitle) > kTwitchPollTitleMax
      ? 'Questions are up to $kTwitchPollTitleMax characters'
      : null;

  String? choiceProblem(int index) =>
      index < this.choices.length &&
          twitchVoteTextLength(this.choices[index].trim()) >
              kTwitchPollChoiceMax
      ? 'Up to $kTwitchPollChoiceMax characters'
      : null;

  String? get durationProblem =>
      this.durationSeconds < kTwitchPollMinSeconds ||
          this.durationSeconds > kTwitchPollMaxSeconds
      ? 'Polls run 15 s to 30 min'
      : null;

  String? get pointsProblem {
    if (!this.channelPoints) return null;
    final points = this.points;
    if (points == null ||
        points < kTwitchPollMinPointsPerVote ||
        points > kTwitchPollMaxPointsPerVote) {
      return 'Enter 1 to 1,000,000 points';
    }
    return null;
  }

  /// What's still missing before Start works (null when ready) - shown
  /// under the button so a dim Start is never a riddle
  String? get missing {
    if (this.trimmedTitle.isEmpty) return 'Add a question.';
    if (this.filledChoices.length < kTwitchPollMinChoices) {
      return 'Add at least $kTwitchPollMinChoices choices.';
    }
    return null;
  }

  bool get isValid =>
      this.missing == null &&
      this.titleProblem == null &&
      this.filledChoices.length <= kTwitchPollMaxChoices &&
      [
        for (var i = 0; i < this.choices.length; i++) this.choiceProblem(i),
      ].every((problem) => problem == null) &&
      this.durationProblem == null &&
      this.pointsProblem == null;
}
