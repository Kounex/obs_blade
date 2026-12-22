import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:hive_ce/hive.dart';

import '../../../../../shared/design/design.dart';
import '../../../../../shared/dialogs/confirmation.dart';
import '../../../../../stores/views/canvas_view.dart';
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
    final bool mainStream = this.canvasName == null;

    return ConfirmationDialog(
      title: '${this.isLive ? 'Stop' : 'Start'} Streaming',
      body: mainStream ? null : body,
      bodyWidget: mainStream
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!this.isLive) ...[
                  const StreamDestinationSummary(),
                  const SizedBox(height: AppSpacing.md),
                ],
                _AitumNote(isLive: this.isLive),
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

/// Aitum Vertical can start and stop its own stream with the main one ("Start
/// and stop streaming when main OBS ..." in its settings on the PC). It
/// doesn't tell anyone whether that's on, so this can only point it out
class _AitumNote extends StatelessWidget {
  final bool isLive;

  const _AitumNote({required this.isLive});

  @override
  Widget build(BuildContext context) => Observer(
    builder: (context) {
      final CanvasViewStore? store = canvasViewStoreOrNull();
      final String? name = store?.aitumCanvas?.name;
      if (store == null || name == null) return const SizedBox.shrink();

      /// Nothing left to start along, or nothing to stop
      final bool streaming = store.aitumOnAir && store.aitumStatus.streaming;
      if (streaming != this.isLive) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.md),
        child: Text(
          this.isLive
              ? '$name is live too and may stop as well, depending on its '
                    'settings in OBS.'
              : '$name has its own stream and may start too, depending on '
                    'its settings in OBS.',
        ),
      );
    },
  );
}
