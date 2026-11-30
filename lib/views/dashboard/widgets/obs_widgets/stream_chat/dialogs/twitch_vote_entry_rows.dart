import 'package:flutter/cupertino.dart';
import 'package:get_it/get_it.dart';

import '../../../../../../utils/stream_info/twitch_poll_controller.dart';
import '../../../../../../utils/stream_info/twitch_prediction_controller.dart';
import 'channel_mod_chrome.dart';
import 'twitch_poll_sheet.dart';
import 'twitch_prediction_sheet.dart';

/// "Poll…" and "Prediction…" in the channel mod sheet on the own Twitch
/// channel (the caller checks): each pops the mod sheet and opens its
/// sheet on [hostContext] (the chat view), and names the running one.
class TwitchVoteEntryRows extends StatelessWidget {
  final BuildContext? hostContext;

  const TwitchVoteEntryRows({super.key, required this.hostContext});

  @override
  Widget build(BuildContext context) {
    final getIt = GetIt.instance;
    final polls = getIt.isRegistered<TwitchPollController>()
        ? getIt<TwitchPollController>()
        : null;
    final predictions = getIt.isRegistered<TwitchPredictionController>()
        ? getIt<TwitchPredictionController>()
        : null;
    if (polls == null && predictions == null) return const SizedBox.shrink();
    void open(void Function(BuildContext host) show) {
      final host = this.hostContext ?? context;
      Navigator.of(context).pop();
      show(host);
    }

    return ListenableBuilder(
      listenable: Listenable.merge([?polls, ?predictions]),
      builder: (context, _) {
        final poll = polls?.current;
        final prediction = predictions?.current;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const ChannelModSectionHeader('Polls & predictions'),
            if (polls != null)
              ChannelModActionRow(
                key: const Key('twitch-poll-entry'),
                icon: CupertinoIcons.chart_bar_alt_fill,
                label: poll == null ? 'Poll…' : 'Poll running: ${poll.title}',
                onTap: () => open((host) => showTwitchPollSheet(host)),
              ),
            if (polls != null && predictions != null)
              const SizedBox(height: 4.0),
            if (predictions != null)
              ChannelModActionRow(
                key: const Key('twitch-prediction-entry'),
                icon: CupertinoIcons.sparkles,
                label: prediction == null
                    ? 'Prediction…'
                    : 'Prediction running: ${prediction.title}',
                onTap: () => open((host) => showTwitchPredictionSheet(host)),
              ),
          ],
        );
      },
    );
  }
}
