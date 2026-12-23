import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:get_it/get_it.dart';
import 'package:obs_blade/shared/animator/selectable_box.dart';
import 'package:obs_blade/shared/design/design.dart';

import '../../../../../shared/general/hive_builder.dart';
import '../../../../../stores/views/dashboard.dart';
import '../../../../../types/classes/api/scene.dart';
import '../../../../../types/enums/hive_keys.dart';
import '../../../../../types/enums/request_type.dart';
import '../../../../../types/enums/settings_keys.dart';

class SceneButton extends StatelessWidget {
  final Scene scene;
  final bool visible;
  final VoidCallback onVisibilityTap;

  final double height;
  final double width;

  const SceneButton({
    super.key,
    required this.scene,
    required this.visible,
    required this.onVisibilityTap,
    this.height = 100.0,
    this.width = 100.0,
  });

  @override
  Widget build(BuildContext context) {
    DashboardStore dashboardStore = GetIt.instance<DashboardStore>();
    final AppStatusColors statusColors = Theme.of(
      context,
    ).extension<AppStatusColors>()!;

    return HiveBuilder<dynamic>(
      hiveKey: HiveKeys.Settings,
      rebuildKeys: const [
        SettingsKeys.ExposeStudioControls,
        SettingsKeys.StudioDoubleTapTransition,
      ],
      builder: (context, settingsBox, child) => Observer(
        builder: (context) {
          final bool studioMode =
              settingsBox.get(
                SettingsKeys.ExposeStudioControls.name,
                defaultValue: false,
              ) &&
              dashboardStore.studioMode;
          final bool doubleTapTransition =
              studioMode &&
              !dashboardStore.editSceneVisibility &&
              settingsBox.get(
                SettingsKeys.StudioDoubleTapTransition.name,
                defaultValue: true,
              );

          /// Broadcast tally language for studio mode: the scene currently
          /// on program gets a red PGM tag, the one sitting in preview a
          /// green PVW tag. The same scene in both (how studio mode starts,
          /// and after each transition with OBS' scene swap off) gets both
          /// tags; ring and fill stay the program's.
          /// PGM references the constant [AppStatusColors.program] - never
          /// the themable accent/highlight (token-delta rule 1)
          final bool isProgram =
              dashboardStore.activeSceneName == this.scene.sceneName;
          final bool isPreview =
              studioMode &&
              dashboardStore.studioModePreviewSceneName == this.scene.sceneName;

          String? tally;
          if (studioMode) {
            if (isProgram) {
              tally = 'PGM';
            } else if (isPreview) {
              tally = 'PVW';
            }
          }
          final bool inBoth = isProgram && isPreview;

          /// Streaming mode's 64: only holds PGM and PVW next to each other
          /// as [SceneTallyChip.dense], and the name needs to make room for
          /// a tag - on all of them, or names would jump with every switch
          final bool small = this.width < kSmallSelectableBoxWidth;
          final bool dense = inBoth && small;

          /// One coherent screen-reader node per tile ("Gameplay, on
          /// program") instead of the raw name + chip text fragments;
          /// the hint says what a tap does in the current mode
          final String stateText = dashboardStore.editSceneVisibility
              ? (this.visible ? 'shown' : 'hidden')
              : inBoth
              ? 'on program and in preview'
              : isProgram
              ? 'on program'
              : isPreview
              ? 'in preview'
              : '';

          return StaleGuard(
            child: Semantics(
              button: true,
              selected: isProgram,
              label: [
                this.scene.sceneName,
                if (stateText.isNotEmpty) stateText,
              ].join(', '),
              hint: dashboardStore.editSceneVisibility
                  ? 'Toggles whether this scene is shown in the app'
                  : studioMode
                  ? 'Sends to preview'
                  : 'Switches to this scene live',
              excludeSemantics: true,

              /// A screen reader's double tap activates (= Preview), so
              /// the quick second tap is a custom action there
              customSemanticsActions: doubleTapTransition
                  ? {
                      const CustomSemanticsAction(
                        label: 'Transition to program',
                      ): () => dashboardStore.studioSceneToProgram(
                        this.scene.sceneName,
                      ),
                    }
                  : null,
              child: Pressable(
                haptic: true,
                onTap: () {
                  if (dashboardStore.editSceneVisibility) {
                    this.onVisibilityTap();
                  } else {
                    if (studioMode) {
                      /// Preview now; a quick second tap transitions
                      dashboardStore.studioSceneTapped(this.scene.sceneName);
                    } else {
                      dashboardStore.setActiveSceneName(this.scene.sceneName);
                      dashboardStore.sendMutation(
                        RequestType.SetCurrentProgramScene,
                        fields: {'sceneName': this.scene.sceneName},
                        label: 'Scene switch',
                      );
                    }
                  }
                },
                child: Stack(
                  children: [
                    SelectableBox(
                      selected: isProgram,
                      selectedStateBoxBorder: isProgram || isPreview,

                      /// Program tile: 10% program tint fill + solid program ring
                      /// (token-delta §2.2) - the fill also carries the OBS
                      /// transition progress via [SelectableBox.boxAnimation].
                      /// The fill is pre-composited onto the card fill
                      /// (opaque): AnimatedContainer's color lerp between the
                      /// raw 10% tint and the opaque card color dipped through
                      /// a semi-transparent mid-state that flashed brighter
                      /// than either end
                      colorSelected: Color.alphaBlend(
                        statusColors.program.withValues(alpha: 0.10),
                        Theme.of(context).cardColor,
                      ),
                      colorSelectedBorder: isProgram
                          ? statusColors.program
                          : Colors.white.withValues(alpha: 0.55),
                      colorUnselected: Theme.of(context).cardColor,
                      boxAnimation: Duration(
                        milliseconds:
                            dashboardStore
                                        .currentTransition
                                        ?.transitionDuration !=
                                    null &&
                                dashboardStore
                                        .currentTransition!
                                        .transitionDuration! >=
                                    0
                            ? dashboardStore
                                  .currentTransition!
                                  .transitionDuration!
                            : 0,
                      ),
                      height: this.height,
                      width: this.width,
                      text: this.scene.sceneName,
                      textBottomInset: studioMode && small ? 17.0 : 0.0,
                    ),
                    Positioned(
                      left: dense ? 4.0 : 6.0,
                      right: dense ? 4.0 : 6.0,
                      bottom: 6.0,

                      /// Shrinks both tags a little where a tile (small
                      /// phone) or a large text size leaves no room
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.bottomLeft,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _TallySwitcher(tally: tally, dense: dense),
                            _TallySwitcher(
                              tally: inBoth ? 'PVW' : null,
                              dense: dense,
                              gap: dense ? 2.0 : AppSpacing.xs,
                            ),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      top: 6.0,
                      right: 6.0,
                      child: AnimatedSwitcher(
                        duration: AppMotion.medium,
                        transitionBuilder: (child, animation) => FadeTransition(
                          opacity: animation,
                          child: ScaleTransition(
                            scale: animation,
                            child: child,
                          ),
                        ),
                        child: dashboardStore.editSceneVisibility
                            ? SceneVisibilityBadge(
                                key: const ValueKey('visibility-badge'),
                                visible: this.visible,
                              )
                            : const SizedBox(key: ValueKey('no-badge')),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// One tag slot of a scene button: tags pop in, out and into each other
class _TallySwitcher extends StatelessWidget {
  final String? tally;
  final bool dense;

  /// In front of the tag, only there while the tag is
  final double gap;

  const _TallySwitcher({
    required this.tally,
    required this.dense,
    this.gap = 0.0,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: AppMotion.fast,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: animation,
          alignment: Alignment.bottomLeft,
          child: child,
        ),
      ),
      child: this.tally != null
          ? Padding(
              key: ValueKey(this.tally),
              padding: EdgeInsets.only(left: this.gap),
              child: SceneTallyChip(
                label: this.tally!,
                isProgram: this.tally == 'PGM',
                dense: this.dense,
              ),
            )
          : const SizedBox(key: ValueKey('no-tally')),
    );
  }
}

/// Eye badge on a scene button while scene visibility is edited - shown /
/// hidden in the app (shared by the program and the canvas scene buttons)
class SceneVisibilityBadge extends StatelessWidget {
  final bool visible;

  const SceneVisibilityBadge({super.key, required this.visible});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 28.0,
      width: 28.0,
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor.withValues(alpha: 0.92),
        shape: BoxShape.circle,
        border: Border.all(
          color: Theme.of(context).dividerColor.withValues(alpha: 0.4),
        ),
      ),
      child: AnimatedSwitcher(
        duration: AppMotion.fast,
        child: Icon(
          this.visible ? Icons.visibility : Icons.visibility_off,
          key: ValueKey(this.visible),
          size: 16.0,

          /// Hidden scene = dim glyph (neutral) - red stays exclusive to
          /// recording/program (rule 7)
          color: this.visible
              ? null
              : Theme.of(context).extension<AppTextColors>()!.textTertiary,
        ),
      ),
    );
  }
}

/// Small broadcast tally tag (PGM / PVW) rendered on scene buttons while
/// studio mode is active. PGM follows the token-delta §2.2 tag contract
/// (darkened [AppStatusColors.programTagFill] + white ≥10px text); PVW is
/// live green with a dark label for AA (mock v10)
class SceneTallyChip extends StatelessWidget {
  final String label;
  final bool isProgram;

  /// Tighter, for two of them on a small tile
  final bool dense;

  const SceneTallyChip({
    super.key,
    required this.label,
    required this.isProgram,
    this.dense = false,
  });

  @override
  Widget build(BuildContext context) {
    final AppStatusColors statusColors = Theme.of(
      context,
    ).extension<AppStatusColors>()!;

    return Container(
      height: 16.0,
      padding: EdgeInsets.symmetric(
        horizontal: this.dense ? 3.0 : AppSpacing.xs + 2.0,
      ),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: this.isProgram
            ? statusColors.programTagFill
            : statusColors.live.withValues(alpha: 0.92),
        borderRadius: AppRadius.pill,
      ),
      child: Text(
        this.label,
        style: Theme.of(context).textTheme.labelSmall!.copyWith(
          fontSize: 10.0,
          fontWeight: FontWeight.w700,
          letterSpacing: this.dense ? 0.0 : null,
          color: this.isProgram
              ? Colors.white
              : Colors.black.withValues(alpha: 0.78),
        ),
      ),
    );
  }
}
