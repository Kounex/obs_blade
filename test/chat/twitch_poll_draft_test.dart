import 'package:flutter_test/flutter_test.dart';
import 'package:obs_blade/utils/stream_info/twitch_poll_draft.dart';

/// The poll form's checks mirror Create Poll's limits (reference fetched
/// 2026-12-01): title <= 60, 2-5 choices <= 25, 15-1800 s, 1-1,000,000
/// points per extra vote.
void main() {
  const ok = TwitchPollDraft(
    title: 'Next game?',
    choices: ['Celeste', 'Hades'],
  );

  test('a question and two choices are enough', () {
    expect(ok.isValid, isTrue);
    expect(ok.missing, isNull);
  });

  test('missing question / choices: says what\'s missing, no problem '
      'text', () {
    const empty = TwitchPollDraft();
    expect(empty.isValid, isFalse);
    expect(empty.missing, 'Add a question.');
    expect(empty.titleProblem, isNull);
    final oneChoice = ok.copyWith(choices: ['Celeste', '   ']);
    expect(oneChoice.isValid, isFalse);
    expect(oneChoice.missing, 'Add at least 2 choices.');
  });

  test('blank rows are left out and everything is trimmed', () {
    final draft = ok.copyWith(
      title: '  Next game?  ',
      choices: [' Celeste ', '', 'Hades', '  '],
    );
    expect(draft.trimmedTitle, 'Next game?');
    expect(draft.filledChoices, ['Celeste', 'Hades']);
    expect(draft.isValid, isTrue);
  });

  test('title: 60 fits, 61 doesn\'t; counted in code points (an emoji is '
      'one)', () {
    expect(ok.copyWith(title: 'a' * 60).isValid, isTrue);
    final long = ok.copyWith(title: 'a' * 61);
    expect(long.isValid, isFalse);
    expect(long.titleProblem, 'Questions are up to 60 characters');
    expect(ok.copyWith(title: '🎮' * 60).isValid, isTrue);
  });

  test('choice: 25 fits, 26 doesn\'t - the row says so', () {
    expect(ok.copyWith(choices: ['a' * 25, 'b']).isValid, isTrue);
    final long = ok.copyWith(choices: ['a' * 26, 'b']);
    expect(long.isValid, isFalse);
    expect(long.choiceProblem(0), 'Up to 25 characters');
    expect(long.choiceProblem(1), isNull);
  });

  test('2-5 choice rows: add stops at 5, remove at 2', () {
    expect(ok.canRemoveChoice, isFalse);
    expect(ok.canAddChoice, isTrue);
    final five = ok.copyWith(choices: ['a', 'b', 'c', 'd', 'e']);
    expect(five.canAddChoice, isFalse);
    expect(five.canRemoveChoice, isTrue);
    expect(five.isValid, isTrue);
  });

  test('duration: 15 and 1800 fit, outside doesn\'t; every preset fits', () {
    expect(ok.copyWith(durationSeconds: 15).isValid, isTrue);
    expect(ok.copyWith(durationSeconds: 1800).isValid, isTrue);
    expect(ok.copyWith(durationSeconds: 14).durationProblem, isNotNull);
    expect(ok.copyWith(durationSeconds: 1801).isValid, isFalse);
    for (final seconds in kTwitchPollDurations) {
      expect(ok.copyWith(durationSeconds: seconds).isValid, isTrue);
    }
    expect(kTwitchPollDurations, contains(kTwitchPollDefaultSeconds));
  });

  test('points per extra vote: 1 to 1,000,000 when on, ignored when '
      'off', () {
    final on = ok.copyWith(channelPoints: true);
    expect(on.copyWith(pointsPerVote: '1').isValid, isTrue);
    expect(on.copyWith(pointsPerVote: '1000000').isValid, isTrue);
    for (final bad in ['0', '1000001', '', 'abc']) {
      final draft = on.copyWith(pointsPerVote: bad);
      expect(draft.isValid, isFalse, reason: bad);
      expect(draft.pointsProblem, 'Enter 1 to 1,000,000 points');
    }
    expect(ok.copyWith(pointsPerVote: '').isValid, isTrue);
  });
}
