import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../../../../shared/design/design.dart';
import '../../../../../shared/dialogs/confirmation.dart';
import '../../../../../types/classes/twitch/twitch_prediction.dart';
import '../../../../../types/classes/twitch/twitch_vote.dart';
import '../../../../../utils/modal_handler.dart';
import '../../../../../utils/stream_info/twitch_prediction_controller.dart';
import '../../../../../utils/stream_info/twitch_vote_controller.dart';
import 'dialogs/channel_mod_chrome.dart';
import 'twitch_vote_banner.dart';

/// Twitch's prediction colors: two outcomes are blue and pink, more are
/// all blue.
const Color kTwitchPredictionBlue = Color(0xFF387AFF);
const Color kTwitchPredictionPink = Color(0xFFF5009B);

Color twitchPredictionColor(TwitchPredictionColor color) =>
    color == TwitchPredictionColor.pink
    ? kTwitchPredictionPink
    : kTwitchPredictionBlue;

/// "1,234"
String formatTwitchPoints(int value) {
  final digits = value.abs().toString();
  final out = StringBuffer(value < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
    out.write(digits[i]);
  }
  return out.toString();
}

/// The own channel's prediction in the chat: while it runs, one line with
/// the question, the leading share and the time to lock; locked, "pick
/// the winner"; expanded, every outcome with its share and Lock / Pick
/// the winner / Cancel. After it ends, the result until the ✕ or the next
/// prediction.
class TwitchPredictionBanner extends StatefulWidget {
  final TwitchPredictionController controller;
  final bool initiallyExpanded;

  const TwitchPredictionBanner({
    super.key,
    required this.controller,
    this.initiallyExpanded = false,
  });

  @override
  State<TwitchPredictionBanner> createState() => _TwitchPredictionBannerState();
}

class _TwitchPredictionBannerState extends State<TwitchPredictionBanner> {
  final TwitchVoteTicker _ticker = TwitchVoteTicker();

  TwitchPredictionController get _controller => this.widget.controller;

  @override
  void dispose() {
    this._ticker.dispose();
    super.dispose();
  }

  void _tick() {
    if (!this.mounted) return;
    this._controller.checkOverdue();
    this.setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final current = this._controller.current;
    this._ticker.sync(active: current?.deadline != null, onTick: this._tick);
    final prediction = current ?? this._controller.result;
    if (prediction == null) return const SizedBox.shrink();
    final running = current != null;
    final theme = Theme.of(context);
    final String label;
    final String text;
    String summary = '';
    if (!running) {
      label = 'Prediction ended  ';
      text = twitchPredictionOutcomeText(prediction);
    } else {
      label = 'Prediction  ';
      text = prediction.title;
      if (prediction.status == TwitchPredictionStatus.locked) {
        summary = 'pick the winner';
      } else {
        final left = this._controller.remaining;
        summary = left == null
            ? ''
            : left == Duration.zero
            ? 'locking'
            : formatTwitchVoteClock(left);
      }
    }
    return TwitchVoteBannerFrame(
      /// Keyed on the id: locking keeps an expanded banner open (the
      /// result is a new state - running flips the key)
      voteKey: '${prediction.id}-$running',
      icon: running
          ? CupertinoIcons.sparkles
          : CupertinoIcons.checkmark_circle_fill,
      initiallyExpanded: this.widget.initiallyExpanded,
      line: Row(
        children: [
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: label,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  TextSpan(text: text),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.textTheme.bodyMedium?.color,
              ),
            ),
          ),
          if (summary.isNotEmpty) ...[
            const SizedBox(width: AppSpacing.sm),
            Text(
              summary,
              style: theme.textTheme.bodySmall?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ],
      ),
      details: TwitchPredictionDetails(
        controller: this._controller,
        prediction: prediction,
        compact: true,
      ),
      onDismiss: running ? null : this._controller.dismissResult,
      dismissLabel: 'Hide prediction result',
    );
  }
}

/// "Yes won · 5,700 points" / "Cancelled - points refunded"
String twitchPredictionOutcomeText(TwitchPrediction prediction) {
  if (prediction.status == TwitchPredictionStatus.canceled) {
    return 'Cancelled - points refunded';
  }
  final winner = prediction.winner;
  if (winner == null) return 'Ended';
  return '${winner.title} won · '
      '${formatTwitchPoints(prediction.totalPoints)} points';
}

/// A prediction's outcomes with their shares, a status line and - while
/// it runs - Lock / Pick the winner / Cancel. "Pick the winner" turns the
/// outcomes into buttons (each confirms). Shared by the banner (compact)
/// and the prediction sheet.
class TwitchPredictionDetails extends StatefulWidget {
  final TwitchPredictionController controller;
  final TwitchPrediction prediction;
  final bool compact;

  const TwitchPredictionDetails({
    super.key,
    required this.controller,
    required this.prediction,
    this.compact = false,
  });

  @override
  State<TwitchPredictionDetails> createState() =>
      _TwitchPredictionDetailsState();
}

class _TwitchPredictionDetailsState extends State<TwitchPredictionDetails> {
  /// The outcomes are buttons ("Pick the winner")
  bool _picking = false;

  TwitchPredictionController get _controller => this.widget.controller;
  TwitchPrediction get _prediction => this.widget.prediction;

  bool get _running => this._controller.current?.id == this._prediction.id;

  @override
  void didUpdateWidget(covariant TwitchPredictionDetails oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!this._running) this._picking = false;
  }

  void _confirm({
    required String title,
    required String body,
    required String okText,
    required VoidCallback onOk,
  }) => ModalHandler.showBaseDialog(
    context: this.context,
    dialogWidget: ConfirmationDialog(
      title: title,
      body: body,
      okText: okText,
      noText: 'Back',
      isYesDestructive: true,
      onOk: (_) => onOk(),
    ),
  );

  void _pick(TwitchPredictionOutcome outcome) => this._confirm(
    title: '"${outcome.title}" won?',
    body:
        'Twitch pays the Channel Points out to everyone who picked '
        '"${outcome.title}". This can\'t be undone.',
    okText: 'Pay out',
    onOk: () async {
      final ok = await this._controller.resolve(outcome.id);
      if (ok && this.mounted) this.setState(() => this._picking = false);
    },
  );

  void _cancel() => this._confirm(
    title: 'Cancel the prediction?',
    body: 'Everyone gets their Channel Points back.',
    okText: 'Cancel prediction',
    onOk: this._controller.cancel,
  );

  String _status() {
    final p = this._prediction;
    final users = p.totalUsers == 1
        ? '1 predictor'
        : '${formatTwitchPoints(p.totalUsers)} predictors';
    final points = '${formatTwitchPoints(p.totalPoints)} points';
    switch (p.status) {
      case TwitchPredictionStatus.active:
        final left = this._controller.remaining;
        if (!this._running || left == null) return '$users · $points';
        return left == Duration.zero
            ? '$users · $points · locking…'
            : '$users · $points · locks in ${formatTwitchVoteClock(left)}';
      case TwitchPredictionStatus.locked:
        return '$users · $points · locked - pick the winner or cancel '
            '(Twitch refunds after 24 h)';
      case TwitchPredictionStatus.resolved:
        return '$users · $points · paid out';
      case TwitchPredictionStatus.canceled:
        return '$users · $points · cancelled, points refunded';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = this._prediction;
    final winner = p.winningOutcomeId;
    final controller = this._controller;
    final error = controller.error;
    final busy = controller.busy;
    final twoSided = p.outcomes.length == 2;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (this.widget.compact)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: Text(
              p.title,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        if (this._picking)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: Text(
              'Tap the outcome that happened:',
              style: theme.textTheme.bodySmall,
            ),
          ),
        for (final outcome in p.outcomes)
          this._picking
              ? Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                  child: ChannelModActionRow(
                    key: Key('twitch-prediction-pick-${outcome.id}'),
                    icon: CupertinoIcons.checkmark_seal,
                    label: outcome.title,
                    onTap: busy ? null : () => this._pick(outcome),
                  ),
                )
              : TwitchVoteOptionBar(
                  key: Key('twitch-prediction-outcome-${outcome.id}'),
                  label: outcome.title,
                  value:
                      '${p.percentOf(outcome)}% · '
                      '${formatTwitchPoints(outcome.channelPoints)} pts · '
                      '${outcome.users}',
                  fraction: p.percentOf(outcome) / 100,
                  color: twoSided
                      ? twitchPredictionColor(outcome.color)
                      : kTwitchPredictionBlue,
                  winner: winner == outcome.id,
                  dim: winner != null && winner != outcome.id,
                ),
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.xs),
          child: Text(
            this._status(),
            key: const Key('twitch-prediction-status'),
            style: theme.textTheme.bodySmall,
          ),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: Text(
              twitchVoteFailureText(error, 'prediction'),
              style: theme.textTheme.bodySmall?.copyWith(
                color:
                    (theme.extension<AppStatusColors>() ??
                            AppStatusColors.standard)
                        .destructive,
              ),
            ),
          ),
        if (this._running) ...[
          const SizedBox(height: AppSpacing.xs),
          if (this.widget.compact)
            Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: this._buttons(compact: true),
            )
          else
            ...this._buttons(compact: false),
        ],
      ],
    );
  }

  List<Widget> _buttons({required bool compact}) {
    final controller = this._controller;
    final busy = controller.busy;
    final actions = <(Key, IconData, String, VoidCallback?)>[
      (
        const Key('twitch-prediction-cancel'),
        CupertinoIcons.arrow_uturn_left,
        'Cancel',
        busy ? null : this._cancel,
      ),
      if (controller.canLock || (busy && this._prediction.stage == 0))
        (
          const Key('twitch-prediction-lock'),
          CupertinoIcons.lock,
          'Lock',
          controller.canLock ? controller.lock : null,
        ),
      (
        const Key('twitch-prediction-resolve'),
        this._picking
            ? CupertinoIcons.chevron_left
            : CupertinoIcons.checkmark_seal,
        this._picking ? 'Back' : 'Pick the winner',
        busy ? null : () => this.setState(() => this._picking = !this._picking),
      ),
    ];
    if (compact) {
      return [
        if (busy)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: AppSpacing.sm),
            child: CupertinoActivityIndicator(),
          ),
        for (final (key, _, label, onTap) in actions)
          IntrinsicWidth(
            child: ChannelModInlineButton(key: key, label: label, onTap: onTap),
          ),
      ];
    }
    return [
      for (final (key, icon, label, onTap) in actions.reversed)
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.xs),
          child: ChannelModActionRow(
            key: key,
            icon: icon,
            label: label == 'Cancel' ? 'Cancel and refund' : label,
            destructive: label == 'Cancel',
            trailing: busy && label != 'Cancel'
                ? const CupertinoActivityIndicator()
                : null,
            onTap: onTap,
          ),
        ),
    ];
  }
}
