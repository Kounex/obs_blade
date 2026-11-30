import '../../types/classes/twitch/twitch_vote.dart';
import '../twitch/twitch_prediction_service.dart';

/// Window presets of the prediction form (seconds) - 30 s and up, inside
/// Twitch's documented 1-1800.
const List<int> kTwitchPredictionWindows = [30, 60, 120, 300, 600, 1800];
const int kTwitchPredictionDefaultSeconds = 120;

/// The prediction form as typed, with the checks Create Prediction would
/// refuse (limits in [TwitchPredictionService]). Blank outcome rows are
/// left out; everything is trimmed before it's counted.
class TwitchPredictionDraft {
  final String title;
  final List<String> outcomes;
  final int windowSeconds;

  const TwitchPredictionDraft({
    this.title = '',
    this.outcomes = const ['', ''],
    this.windowSeconds = kTwitchPredictionDefaultSeconds,
  });

  TwitchPredictionDraft copyWith({
    String? title,
    List<String>? outcomes,
    int? windowSeconds,
  }) => TwitchPredictionDraft(
    title: title ?? this.title,
    outcomes: outcomes ?? this.outcomes,
    windowSeconds: windowSeconds ?? this.windowSeconds,
  );

  String get trimmedTitle => this.title.trim();

  List<String> get filledOutcomes => [
    for (final outcome in this.outcomes)
      if (outcome.trim().isNotEmpty) outcome.trim(),
  ];

  bool get canAddOutcome => this.outcomes.length < kTwitchPredictionMaxOutcomes;
  bool get canRemoveOutcome =>
      this.outcomes.length > kTwitchPredictionMinOutcomes;

  String? get titleProblem =>
      twitchVoteTextLength(this.trimmedTitle) > kTwitchPredictionTitleMax
      ? 'Questions are up to $kTwitchPredictionTitleMax characters'
      : null;

  String? outcomeProblem(int index) =>
      index < this.outcomes.length &&
          twitchVoteTextLength(this.outcomes[index].trim()) >
              kTwitchPredictionOutcomeMax
      ? 'Up to $kTwitchPredictionOutcomeMax characters'
      : null;

  String? get windowProblem =>
      this.windowSeconds < kTwitchPredictionMinSeconds ||
          this.windowSeconds > kTwitchPredictionMaxSeconds
      ? 'Predictions stay open up to 30 min'
      : null;

  String? get missing {
    if (this.trimmedTitle.isEmpty) return 'Add a question.';
    if (this.filledOutcomes.length < kTwitchPredictionMinOutcomes) {
      return 'Add at least $kTwitchPredictionMinOutcomes outcomes.';
    }
    return null;
  }

  bool get isValid =>
      this.missing == null &&
      this.titleProblem == null &&
      this.filledOutcomes.length <= kTwitchPredictionMaxOutcomes &&
      [
        for (var i = 0; i < this.outcomes.length; i++) this.outcomeProblem(i),
      ].every((problem) => problem == null) &&
      this.windowProblem == null;
}
