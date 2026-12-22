import 'package:flutter/material.dart';
import 'package:obs_blade/shared/design/design.dart';
import 'package:obs_blade/shared/general/base/card.dart';
import 'package:obs_blade/shared/general/base/divider.dart';
import 'package:obs_blade/shared/general/custom_expansion_tile.dart';
import 'package:obs_blade/shared/general/described_box.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/exposed_controls/hotkeys_control/hotkeys_control.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/exposed_controls/replay_buffer_controls.dart';

import '../../../../../shared/general/hive_builder.dart';
import '../../../../../types/enums/hive_keys.dart';
import '../../../../../types/enums/settings_keys.dart';
import 'recording_controls.dart';
import 'streaming_controls.dart';

const double kExposedControlsSpace = 12.0;

/// From this width two boxes fit next to each other, each still as wide as
/// on a narrow phone
const double _kTwoColumnsMinWidth = 500.0;

class ExposedControls extends StatelessWidget {
  const ExposedControls({super.key});

  @override
  Widget build(BuildContext context) {
    return HiveBuilder<dynamic>(
      hiveKey: HiveKeys.Settings,
      rebuildKeys: const [
        SettingsKeys.ExposeRecordingControls,
        SettingsKeys.ExposeStreamingControls,
        SettingsKeys.ExposeReplayBufferControls,
        SettingsKeys.ExposeHotkeys,
        SettingsKeys.ExposedControlsExpanded,
      ],
      builder: (context, settingsBox, child) {
        List<Widget> exposedControls = [];

        if (settingsBox.get(
          SettingsKeys.ExposeStreamingControls.name,
          defaultValue: false,
        )) {
          exposedControls.add(
            DescribedBox(
              label: 'Stream',
              borderColor: Theme.of(context).dividerColor,
              child: const Center(child: StreamingControls()),
            ),
          );
        }

        if (settingsBox.get(
          SettingsKeys.ExposeRecordingControls.name,
          defaultValue: false,
        )) {
          exposedControls.add(
            DescribedBox(
              label: 'Recording',
              borderColor: Theme.of(context).dividerColor,
              child: const RecordingControls(),
            ),
          );
        }

        if (settingsBox.get(
          SettingsKeys.ExposeReplayBufferControls.name,
          defaultValue: false,
        )) {
          exposedControls.add(
            DescribedBox(
              label: 'Replay Buffer',
              borderColor: Theme.of(context).dividerColor,
              child: const ReplayBufferControls(),
            ),
          );
        }

        if (settingsBox.get(
          SettingsKeys.ExposeHotkeys.name,
          defaultValue: false,
        )) {
          exposedControls.add(
            DescribedBox(
              label: 'Hotkeys',
              borderColor: Theme.of(context).dividerColor,
              child: const HotkeysControl(),
            ),
          );
        }

        return exposedControls.isNotEmpty
            ? BaseCard(
                constrained: false,
                topPadding: 0.0,
                rightPadding: 0.0,
                bottomPadding: 0.0,
                leftPadding: 0.0,
                paddingChild: EdgeInsets.zero,
                child: CustomExpansionTile(
                  headerText: 'Exposed Controls',
                  expanded:
                      settingsBox.get(
                            SettingsKeys.ExposedControlsExpanded.name,
                            defaultValue: false,
                          )
                          as bool,
                  onToggle: (expand) => settingsBox.put(
                    SettingsKeys.ExposedControlsExpanded.name,
                    expand,
                  ),

                  /// All of the header's room belongs to the tile: padding
                  /// around it was neither tappable nor tinted. Same inset as
                  /// the titles of the other cards
                  headerPadding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.xl,
                    vertical: AppSpacing.md,
                  ),
                  expandedBody: Column(
                    children: [
                      const BaseDivider(),
                      const SizedBox(height: AppSpacing.xl),
                      Padding(
                        padding: const EdgeInsets.only(
                          left: AppSpacing.xl,
                          right: AppSpacing.xl,
                          bottom: AppSpacing.lg,
                        ),
                        child: _ControlsGrid(controls: exposedControls),
                      ),
                    ],
                  ),
                ),
              )
            : const SizedBox();
      },
    );
  }
}

/// The boxes under each other, or in two columns where there's room
class _ControlsGrid extends StatelessWidget {
  final List<Widget> controls;

  const _ControlsGrid({required this.controls});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      Widget column(Iterable<Widget> controls) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, control) in controls.indexed) ...[
            if (index > 0) const SizedBox(height: AppSpacing.lg),
            StaleGuard(child: control),
          ],
        ],
      );
      if (this.controls.length < 2 ||
          constraints.maxWidth < _kTwoColumnsMinWidth) {
        return column(this.controls);
      }
      Iterable<Widget> every(int remainder) => this.controls.indexed
          .where((entry) => entry.$1 % 2 == remainder)
          .map((entry) => entry.$2);
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: column(every(0))),
          const SizedBox(width: AppSpacing.lg),
          Expanded(child: column(every(1))),
        ],
      );
    },
  );
}
