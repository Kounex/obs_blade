import 'package:flutter/material.dart';

import '../../../shared/design/design.dart';
import '../../../shared/general/base/sheet.dart';
import 'command_failure_toast.dart';
import 'reconnect_toast.dart';

/// The dashboard's toasts, one under the other. Needs a bounded width (a
/// [Positioned] with left and right): a failure's reason can be longer than
/// a phone is wide and has to wrap - unbounded it stayed on one line and
/// was cut off on both sides
class DashboardToasts extends StatelessWidget {
  const DashboardToasts({super.key});

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      const FittedBox(fit: BoxFit.scaleDown, child: ReconnectToast()),
      const SizedBox(height: AppSpacing.sm),
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: kBaseSheetMaxWidth),
        child: const CommandFailureToast(),
      ),
    ],
  );
}
