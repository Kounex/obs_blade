import 'package:flutter/material.dart';

import '../../../../../shared/design/design.dart';
import '../dashboard_element_card.dart';
import 'audio_inputs/audio_inputs.dart';
import 'media_hub/media_hub.dart';
import 'scene_items/scene_items.dart';

class SceneContent extends StatelessWidget {
  /// When true, the Audio card is on the left.
  final bool audioFirst;

  /// Full-width Media hub card under the pair (Customisation → Media Hub) -
  /// a wide pad grid is what a soundboard wants
  final bool mediaHub;

  const SceneContent({
    super.key,
    this.audioFirst = false,
    this.mediaHub = false,
  });

  @override
  Widget build(BuildContext context) {
    final Widget itemsCard = StaggeredEntrance(
      index: this.audioFirst ? 1 : 0,
      scaleFrom: 0.985,
      child: const DashboardElementCard(
        title: 'Scene Items',
        child: SizedBox(height: 400.0, child: SceneItems()),
      ),
    );

    final Widget audioCard = StaggeredEntrance(
      index: this.audioFirst ? 0 : 1,
      scaleFrom: 0.985,
      child: const DashboardElementCard(
        title: 'Audio',
        child: SizedBox(height: 400.0, child: AudioInputs()),
      ),
    );

    final Widget pair = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: this.audioFirst ? audioCard : itemsCard),
        const SizedBox(width: AppSpacing.md),
        Expanded(child: this.audioFirst ? itemsCard : audioCard),
      ],
    );

    if (!this.mediaHub) return pair;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        pair,
        const SizedBox(height: AppSpacing.md),
        const StaggeredEntrance(
          index: 2,
          scaleFrom: 0.985,
          child: DashboardElementCard(
            title: 'Media',
            child: SizedBox(height: 340.0, child: MediaHub()),
          ),
        ),
      ],
    );
  }
}
