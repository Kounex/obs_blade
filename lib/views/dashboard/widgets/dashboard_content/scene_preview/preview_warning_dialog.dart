import 'package:flutter/material.dart';

import '../../../../../shared/dialogs/confirmation.dart';

/// Before the scene preview runs for the first time: what it is and costs
class PreviewWarningDialog extends StatelessWidget {
  final void Function(bool) onOk;

  const PreviewWarningDialog({super.key, required this.onOk});

  @override
  Widget build(BuildContext context) => ConfirmationDialog(
    title: 'Show Scene Preview?',
    body:
        'OBS can\'t send a live video, so the preview is a series of '
        'screenshots. It can stutter while your stream runs fine.\n\n'
        'It needs more battery and makes OBS work harder. Close it if your PC '
        'struggles.',
    enableDontShowAgainOption: true,
    okText: 'Show',
    noText: 'Cancel',
    onOk: this.onOk,
  );
}
