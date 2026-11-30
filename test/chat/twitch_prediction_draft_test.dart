import 'package:flutter_test/flutter_test.dart';
import 'package:obs_blade/utils/stream_info/twitch_prediction_draft.dart';

/// The prediction form's checks mirror Create Prediction's limits
/// (reference fetched 2026-12-01): title <= 45, 2-10 outcomes <= 25,
/// window 1-1800 s (the form offers 30 s and up).
void main() {
  const ok = TwitchPredictionDraft(
    title: 'First try?',
    outcomes: ['Yes', 'No'],
  );

  test('a question and two outcomes are enough; what\'s missing is said', () {
    expect(ok.isValid, isTrue);
    expect(const TwitchPredictionDraft().missing, 'Add a question.');
    expect(
      ok.copyWith(outcomes: ['Yes', ' ']).missing,
      'Add at least 2 outcomes.',
    );
  });

  test('title: 45 fits, 46 doesn\'t', () {
    expect(ok.copyWith(title: 'a' * 45).isValid, isTrue);
    final long = ok.copyWith(title: 'a' * 46);
    expect(long.isValid, isFalse);
    expect(long.titleProblem, 'Questions are up to 45 characters');
  });

  test('outcome: 25 fits, 26 doesn\'t', () {
    expect(ok.copyWith(outcomes: ['a' * 25, 'b']).isValid, isTrue);
    final long = ok.copyWith(outcomes: ['a' * 26, 'b']);
    expect(long.isValid, isFalse);
    expect(long.outcomeProblem(0), 'Up to 25 characters');
  });

  test('2-10 outcome rows', () {
    expect(ok.canRemoveOutcome, isFalse);
    final ten = ok.copyWith(outcomes: [for (var i = 0; i < 10; i++) 'o$i']);
    expect(ten.canAddOutcome, isFalse);
    expect(ten.isValid, isTrue);
  });

  test('window: Twitch\'s documented 1-1800; every preset (30 s +) fits', () {
    expect(ok.copyWith(windowSeconds: 1).isValid, isTrue);
    expect(ok.copyWith(windowSeconds: 1800).isValid, isTrue);
    expect(ok.copyWith(windowSeconds: 0).windowProblem, isNotNull);
    expect(ok.copyWith(windowSeconds: 1801).isValid, isFalse);
    for (final seconds in kTwitchPredictionWindows) {
      expect(seconds, greaterThanOrEqualTo(30));
      expect(ok.copyWith(windowSeconds: seconds).isValid, isTrue);
    }
  });
}
