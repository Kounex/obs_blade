import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../../../../shared/design/design.dart';
import '../../../../../shared/dialogs/confirmation.dart';
import '../../../../../types/classes/twitch/twitch_poll.dart';
import '../../../../../types/classes/twitch/twitch_vote.dart';
import '../../../../../utils/modal_handler.dart';
import '../../../../../utils/stream_info/twitch_poll_controller.dart';
import '../../../../../utils/stream_info/twitch_vote_controller.dart';
import 'dialogs/channel_mod_chrome.dart';
import 'twitch_vote_banner.dart';

/// The own channel's poll in the chat: while it runs, one line with the
/// question, the leading share and the clock; expanded, every choice
/// with its share and End / Remove. After it ends, the result (winner,
/// votes) until the ✕ or the next poll.
class TwitchPollBanner extends StatefulWidget {
  final TwitchPollController controller;
  final bool initiallyExpanded;

  const TwitchPollBanner({
    super.key,
    required this.controller,
    this.initiallyExpanded = false,
  });

  @override
  State<TwitchPollBanner> createState() => _TwitchPollBannerState();
}

class _TwitchPollBannerState extends State<TwitchPollBanner> {
  final TwitchVoteTicker _ticker = TwitchVoteTicker();

  TwitchPollController get _controller => this.widget.controller;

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
    final poll = current ?? this._controller.result;
    if (poll == null) return const SizedBox.shrink();
    final running = current != null;
    return TwitchVoteBannerFrame(
      voteKey: '${poll.id}-$running',
      icon: running
          ? CupertinoIcons.chart_bar_alt_fill
          : CupertinoIcons.checkmark_circle_fill,
      initiallyExpanded: this.widget.initiallyExpanded,
      line: running
          ? this._runningLine(context, poll)
          : this._resultLine(context, poll),
      details: TwitchPollDetails(
        controller: this._controller,
        poll: poll,
        compact: true,
      ),
      onDismiss: running ? null : this._controller.dismissResult,
      dismissLabel: 'Hide poll result',
    );
  }

  Widget _runningLine(BuildContext context, TwitchPoll poll) {
    final theme = Theme.of(context);
    final leaders = poll.leaders;
    final left = this._controller.remaining;
    final summary = [
      if (leaders.length == 1) '${poll.percentOf(leaders.first)}%',
      if (left != null)
        left == Duration.zero ? 'ending' : formatTwitchVoteClock(left),
    ].join(' · ');
    return Row(
      children: [
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                const TextSpan(
                  text: 'Poll  ',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                TextSpan(text: poll.title),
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
    );
  }

  Widget _resultLine(BuildContext context, TwitchPoll poll) {
    final theme = Theme.of(context);
    return Text.rich(
      TextSpan(
        children: [
          const TextSpan(
            text: 'Poll ended  ',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          TextSpan(text: twitchPollOutcomeText(poll)),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.textTheme.bodyMedium?.color,
      ),
    );
  }
}

/// "Heads won with 54%" / "Tie: Heads, Tails" / "No votes"
String twitchPollOutcomeText(TwitchPoll poll) {
  final leaders = poll.leaders;
  if (leaders.isEmpty) return 'No votes';
  if (leaders.length > 1) {
    return 'Tie: ${leaders.map((c) => c.title).join(', ')}';
  }
  final winner = leaders.first;
  return '${winner.title} won with ${poll.percentOf(winner)}%';
}

/// A poll's choices with their shares, a status line and - while it runs
/// - End / Remove. Shared by the banner (compact) and the poll sheet.
class TwitchPollDetails extends StatelessWidget {
  final TwitchPollController controller;
  final TwitchPoll poll;

  /// The banner's version: title above the choices, small buttons
  final bool compact;

  const TwitchPollDetails({
    super.key,
    required this.controller,
    required this.poll,
    this.compact = false,
  });

  bool get _running => this.controller.current?.id == this.poll.id;

  void _confirmEnd(BuildContext context, {required bool archive}) =>
      ModalHandler.showBaseDialog(
        context: context,
        dialogWidget: ConfirmationDialog(
          title: archive ? 'Remove the poll?' : 'End the poll?',
          body: archive
              ? 'Voting closes and the poll disappears from your chat '
                    'for everyone.'
              : 'Voting closes for everyone. Twitch shows the results in '
                    'your chat for a while.',
          okText: archive ? 'Remove' : 'End',
          noText: 'Cancel',
          isYesDestructive: true,
          onOk: (_) => this.controller.end(archive: archive),
        ),
      );

  String _status() {
    final votes = this.poll.totalVotes;
    final count = votes == 1 ? '1 vote' : '$votes votes';
    final points = this.poll.channelPointsVoting
        ? ' · extra votes ${this.poll.channelPointsPerVote} points'
        : '';
    if (this._running) {
      final left = this.controller.remaining;
      if (left == null) return '$count$points';
      return left == Duration.zero
          ? '$count · ending…'
          : '$count · ${formatTwitchVoteClock(left)} left$points';
    }
    return switch (this.poll.status) {
      TwitchPollStatus.terminated => '$count · ended early',

      /// Twitch archives every poll shortly after it ends - a read after
      /// a dropped socket sees that, not why it ended
      TwitchPollStatus.archived => '$count · ended',
      TwitchPollStatus.moderated => '$count · removed by Twitch',
      _ => '$count · ran its full time',
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final total = this.poll.totalVotes;
    final leaders = {for (final c in this.poll.leaders) c.id};
    final over = !this._running;
    final error = this.controller.error;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (this.compact)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: Text(
              this.poll.title,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        for (final choice in this.poll.choices)
          TwitchVoteOptionBar(
            key: Key('twitch-poll-choice-${choice.id}'),
            label: choice.title,
            value: '${this.poll.percentOf(choice)}% · ${choice.votes}',
            fraction: total == 0 ? 0 : choice.votes / total,
            winner: over && leaders.contains(choice.id),
            dim: over && leaders.isNotEmpty && !leaders.contains(choice.id),
          ),
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.xs),
          child: Text(
            this._status(),
            key: const Key('twitch-poll-status'),
            style: theme.textTheme.bodySmall,
          ),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: Text(
              twitchVoteFailureText(error, 'poll'),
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
          if (this.compact)
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (this.controller.busy)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                    child: CupertinoActivityIndicator(),
                  ),
                ChannelModInlineButton(
                  key: const Key('twitch-poll-remove'),
                  label: 'Remove',
                  onTap: this.controller.busy
                      ? null
                      : () => this._confirmEnd(context, archive: true),
                ),
                ChannelModInlineButton(
                  key: const Key('twitch-poll-end'),
                  label: 'End poll',
                  onTap: this.controller.busy
                      ? null
                      : () => this._confirmEnd(context, archive: false),
                ),
              ],
            )
          else ...[
            ChannelModActionRow(
              key: const Key('twitch-poll-end'),
              icon: CupertinoIcons.stop_circle,
              label: 'End poll',
              destructive: true,
              trailing: this.controller.busy
                  ? const CupertinoActivityIndicator()
                  : null,
              onTap: this.controller.busy
                  ? null
                  : () => this._confirmEnd(context, archive: false),
            ),
            const SizedBox(height: AppSpacing.xs),
            ChannelModActionRow(
              key: const Key('twitch-poll-remove'),
              icon: CupertinoIcons.trash,
              label: 'Remove from chat',
              destructive: true,
              onTap: this.controller.busy
                  ? null
                  : () => this._confirmEnd(context, archive: true),
            ),
          ],
        ],
      ],
    );
  }
}
