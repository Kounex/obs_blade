import 'package:flutter/material.dart';
import 'package:hive_ce/hive.dart';

import '../../../../../shared/design/design.dart';
import '../../../../../shared/dialogs/confirmation.dart';
import '../../../../../types/enums/hive_keys.dart';
import '../../../../../types/enums/settings_keys.dart';
import '../stream_destination/stream_destination_row.dart';

class StartStopStreamingDialog extends StatelessWidget {
  final bool isLive;
  final VoidCallback onStreamStartStop;

  /// Name of the non-main canvas whose own output this is (e.g. Aitum
  /// Vertical) - null for the main output
  final String? canvasName;

  const StartStopStreamingDialog({
    super.key,
    required this.isLive,
    required this.onStreamStartStop,
    this.canvasName,
  });

  @override
  Widget build(BuildContext context) {
    final String body =
        (this.canvasName != null
            ? 'This is the ${this.canvasName} canvas\' own output, the main one isn\'t affected.\n\n'
            : '') +
        (this.isLive
            ? 'Are you sure you want to stop the stream? Nothing more to show or talk about? Or just tired or no time?\n\n... just to make sure it\'s intentional!'
            : 'Are you sure you are ready to start the stream? Everything done? Stream title and description updated?\n\nIf yes: let\'s go!');

    /// The main stream only: another canvas' output has its own target
    final bool showDestination = !this.isLive && this.canvasName == null;

    return ConfirmationDialog(
      title: '${this.isLive ? 'Stop' : 'Start'} Streaming',
      body: showDestination ? null : body,
      bodyWidget: showDestination
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const StreamDestinationSummary(),
                const SizedBox(height: AppSpacing.md),
                Text(body),
              ],
            )
          : null,
      isYesDestructive: this.isLive,
      enableDontShowAgainOption: true,
      onOk: (checked) {
        Hive.box(HiveKeys.Settings.name).put(
          this.isLive
              ? SettingsKeys.DontShowStreamStopMessage.name
              : SettingsKeys.DontShowStreamStartMessage.name,
          checked,
        );
        this.onStreamStartStop();
      },
    );
  }
}
