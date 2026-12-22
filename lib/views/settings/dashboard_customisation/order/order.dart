import 'package:flutter/material.dart';
import 'package:hive_ce/hive.dart';
import 'package:obs_blade/shared/dialogs/confirmation.dart';
import 'package:obs_blade/shared/general/themed/cupertino_button.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/utils/modal_handler.dart';
import 'package:obs_blade/views/settings/dashboard_customisation/order/widgets/element_list.dart';

import '../../../../shared/design/design.dart';
import '../../../../shared/general/transculent_cupertino_navbar_wrapper.dart';

class DashboardCustomisationOrderView extends StatelessWidget {
  const DashboardCustomisationOrderView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: TransculentCupertinoNavBarWrapper(
        previousTitle: 'Customisation',
        title: 'Elements Order',
        actions: ThemedCupertinoButton(
          text: 'Reset',
          padding: const EdgeInsets.all(0),
          onPressed: () => ModalHandler.showBaseDialog(
            context: context,
            dialogWidget: ConfirmationDialog(
              title: 'Reset Order',
              body:
                  'Are you sure you want to reset the order of the dashboard elements?',
              isYesDestructive: true,
              onOk: (_) => Hive.box(
                HiveKeys.Settings.name,
              ).delete(SettingsKeys.DashboardElementsOrder.name),
            ),
          ),
        ),
        customBody: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.lg,
                AppSpacing.lg,
                AppSpacing.md,
              ),
              child: Text(
                'Scene Items & Audio next to each other in this list share one block with tabs on phones and sit side by side on larger screens. Separate them to stack them.\n\nOn large tablets the default order is shown in two columns. Your own order is always shown from top to bottom.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            const Expanded(child: ElementList()),
          ],
        ),
      ),
    );
  }
}
