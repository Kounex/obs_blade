import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:hive_ce/hive.dart';

import '../../../../models/enums/dashboard_element.dart';
import '../../../../shared/design/design.dart';
import '../../../../shared/general/responsive_widget_wrapper.dart';
import '../../../../types/enums/settings_keys.dart';
import '../obs_widgets/stats/stats.dart';
import 'canvas/canvas_output_controls.dart';
import 'canvas/canvas_picker.dart';
import 'dashboard_element_card.dart';
import 'exposed_controls/exposed_controls.dart';
import 'profile_scene_collection/profile_scene_collection.dart';
import 'scene_buttons/scene_buttons.dart';
import 'scene_content/audio_inputs/audio_inputs.dart';
import 'scene_content/media_hub/media_hub.dart';
import 'scene_content/scene_content.dart';
import 'scene_content/scene_content_mobile.dart';
import 'scene_content/scene_items/scene_items.dart';
import 'scene_preview/scene_preview.dart';
import 'studio_mode_checkbox.dart';
import 'studio_mode_transition_button.dart';
import 'transition_controls.dart';

const Set<DashboardElement> _kScenePair = {
  DashboardElement.SceneItems,
  DashboardElement.SceneItemsAudio,
};

bool _settingsFlag(Box<dynamic> settingsBox, SettingsKeys key) =>
    settingsBox.get(key.name, defaultValue: false) as bool;

/// Available width from which the default order is laid out in paired rows
/// ([_buildWideRows]). By width alone: Force Tablet Mode doesn't make room
const double kDashboardWideMinWidth = 1000.0;

/// The page stops growing here (a 13" tablet in landscape still fills it)
const double kDashboardMaxWidth = 1400.0;

/// Whether [order] is the app's own - the paired rows are only used for it.
/// Someone who arranged the elements gets exactly that order, top to
/// bottom. Scene Items and Audio swapped still count: the pair has two sides
bool isDefaultDashboardOrder(List<DashboardElement> order) {
  List<DashboardElement> normalized(Iterable<DashboardElement> elements) => [
    for (final element in elements)
      if (element != DashboardElement.StreamChat)
        /// The pair counts as one kind, whichever comes first
        element == DashboardElement.SceneItemsAudio
            ? DashboardElement.SceneItems
            : element,
  ];
  return listEquals(normalized(order), normalized(DashboardElement.values));
}

/// Builds the regular (non-streaming) dashboard body.
///
/// The column lives here and nowhere else: side margins, the maximum width,
/// and [AppSpacing.md] between the blocks. Cards and bare rows carry no
/// outer margin or width cap, so all of them share the same edges.
///
/// Below [kDashboardWideMinWidth], and for an order the user arranged
/// ([isDefaultDashboardOrder]): one block under the other in that order,
/// adjacent Scene Items / Audio composed into the mobile tabs / tablet row.
/// Above it: paired rows.
///
/// The layout is visibility-aware: elements the user can toggle off
/// (exposed controls, profiles, studio-mode widgets) are skipped entirely
/// when their settings/runtime predicate hides them, so a collapsed
/// element never leaves stray gaps behind. The predicates mirror the
/// widgets' own internal hide conditions.
List<Widget> buildOrderedDashboardSlivers(
  List<DashboardElement> order, {
  required Box<dynamic> settingsBox,
  required bool studioModeActive,
  bool viewingOtherCanvas = false,
}) {
  final bool exposeProfile =
      _settingsFlag(settingsBox, SettingsKeys.ExposeProfile) ||
      _settingsFlag(settingsBox, SettingsKeys.ExposeSceneCollection);
  final bool exposeControls =
      _settingsFlag(settingsBox, SettingsKeys.ExposeStreamingControls) ||
      _settingsFlag(settingsBox, SettingsKeys.ExposeRecordingControls) ||
      _settingsFlag(settingsBox, SettingsKeys.ExposeReplayBufferControls) ||
      _settingsFlag(settingsBox, SettingsKeys.ExposeHotkeys);
  final bool exposeStudioControls = _settingsFlag(
    settingsBox,
    SettingsKeys.ExposeStudioControls,
  );

  /// On by default - [_settingsFlag] defaults to false
  final bool exposeMediaHub =
      settingsBox.get(SettingsKeys.ExposeMediaHub.name, defaultValue: true)
          as bool;

  final bool exposeScenePreview =
      settingsBox.get(SettingsKeys.ExposeScenePreview.name, defaultValue: true)
          as bool;

  bool isVisible(DashboardElement element) => switch (element) {
    DashboardElement.ExposedProfile => exposeProfile,
    DashboardElement.ExposedControls => exposeControls,

    /// Transitions the main canvas' preview - hidden while another canvas'
    /// scenes are shown, a tap there would read as transitioning those
    DashboardElement.StudioModeTransition =>
      exposeStudioControls && studioModeActive && !viewingOtherCanvas,
    DashboardElement.ScenePreview => exposeScenePreview,
    _ => true,
  };

  return [
    LayoutBuilder(
      builder: (context, constraints) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kDashboardMaxWidth),
          child: Padding(
            /// Leading md so the first element never sits directly on the
            /// app bar - the same rhythm as the inter-block gaps
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.md,
              AppSpacing.md,
              0.0,
            ),
            child:
                constraints.maxWidth >= kDashboardWideMinWidth &&
                    isDefaultDashboardOrder(order)
                ? _buildWideRows(
                    order,
                    isVisible: isVisible,
                    exposeStudioControls: exposeStudioControls,
                    exposeMediaHub: exposeMediaHub,
                  )
                : _buildLinear(
                    order,
                    isVisible: isVisible,
                    exposeStudioControls: exposeStudioControls,
                    exposeMediaHub: exposeMediaHub,
                  ),
          ),
        ),
      ),
    ),
  ];
}

/// Blocks under each other, [AppSpacing.md] apart, all as wide as the column
class _BlockColumn {
  final List<Widget> _children = [];

  void add(List<Widget> block) {
    if (block.isEmpty) return;
    if (_children.isNotEmpty) {
      _children.add(const SizedBox(height: AppSpacing.md));
    }
    _children.addAll(block);
  }

  bool get isEmpty => _children.isEmpty;

  Widget build() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: _children,
  );
}

/// Large screens: what you switch on the left, what you watch and press on
/// the right, then Scene Items | Audio and Media | Stats. A side with
/// nothing on it gives its room to the other one.
Widget _buildWideRows(
  List<DashboardElement> order, {
  required bool Function(DashboardElement) isVisible,
  required bool exposeStudioControls,
  required bool exposeMediaHub,
}) {
  _BlockColumn blocks(List<DashboardElement> elements) {
    final column = _BlockColumn();
    for (final element in elements.where(isVisible)) {
      column.add(
        _buildStandalone(element, exposeStudioControls: exposeStudioControls),
      );
    }
    return column;
  }

  Widget row(_BlockColumn left, _BlockColumn right) => right.isEmpty
      ? left.build()
      : left.isEmpty
      ? right.build()
      : Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: left.build()),
            const SizedBox(width: AppSpacing.md),
            Expanded(child: right.build()),
          ],
        );

  final media = _BlockColumn();
  if (exposeMediaHub) media.add(_kMediaCard);

  return (_BlockColumn()
        ..add([
          row(
            blocks(const [
              DashboardElement.ExposedProfile,
              DashboardElement.SceneButtons,
              DashboardElement.StudioModeTransition,
              DashboardElement.StudioModeConfig,
            ]),
            blocks(const [
              DashboardElement.ExposedControls,
              DashboardElement.ScenePreview,
            ]),
          ),
        ])
        ..add([
          SceneContent(
            audioFirst:
                order.indexOf(DashboardElement.SceneItemsAudio) <
                order.indexOf(DashboardElement.SceneItems),
          ),
        ])
        ..add([
          row(media, blocks(const [DashboardElement.OBSStats])),
        ]))
      .build();
}

Widget _buildLinear(
  List<DashboardElement> order, {
  required bool Function(DashboardElement) isVisible,
  required bool exposeStudioControls,
  required bool exposeMediaHub,
}) {
  final column = _BlockColumn();
  final Set<DashboardElement> consumed = {};

  for (int i = 0; i < order.length; i++) {
    final DashboardElement current = order[i];
    if (consumed.contains(current) || !isVisible(current)) {
      continue;
    }

    DashboardElement? next = i + 1 < order.length ? order[i + 1] : null;
    if (next != null && !isVisible(next)) {
      next = null;
    }

    if (next != null &&
        _kScenePair.contains(current) &&
        _kScenePair.contains(next) &&
        current != next) {
      consumed.add(next);
      final bool audioFirst = current == DashboardElement.SceneItemsAudio;
      column.add([
        ResponsiveWidgetWrapper(
          mobileWidget: DashboardElementCard(
            child: SceneContentMobile(
              audioFirst: audioFirst,
              mediaHub: exposeMediaHub,
            ),
          ),
          tabletWidget: SceneContent(
            audioFirst: audioFirst,
            mediaHub: exposeMediaHub,
          ),
        ),
      ]);
      continue;
    }

    column.add(
      _buildStandalone(current, exposeStudioControls: exposeStudioControls),
    );

    /// Scene Items and Audio split apart by the user's order: the Media hub
    /// follows the later of the two as its own card (both form factors)
    if (exposeMediaHub &&
        _kScenePair.contains(current) &&
        !order.skip(i + 1).any(_kScenePair.contains)) {
      column.add(_kMediaCard);
    }
  }

  return column.build();
}

const List<Widget> _kMediaCard = [
  DashboardElementCard(
    title: 'Media',
    child: SizedBox(height: 400.0, child: MediaHub()),
  ),
];

List<Widget> _buildStandalone(
  DashboardElement element, {
  required bool exposeStudioControls,
}) {
  switch (element) {
    case DashboardElement.ExposedProfile:
      return const [ProfileSceneCollection()];
    case DashboardElement.ExposedControls:
      return const [ExposedControls()];
    case DashboardElement.SceneButtons:
      return const [
        CanvasPicker(),
        CanvasOutputControls(),
        StaleStateBadge(),
        Padding(
          padding: EdgeInsets.only(top: AppSpacing.md, bottom: AppSpacing.sm),
          child: Center(child: SceneButtons()),
        ),
      ];
    case DashboardElement.StudioModeTransition:
      return const [StaleGuard(child: StudioModeTransitionButton())];
    case DashboardElement.StudioModeConfig:

      /// The checkbox row hides with the ExposeStudioControls flag (the
      /// widget's own condition); the transition row always renders - the
      /// gap only exists when both rows do
      return [
        if (exposeStudioControls) ...[
          const StaleGuard(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [StudioModeCheckbox()],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        const StaleGuard(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [TransitionControls()],
          ),
        ),
      ];
    case DashboardElement.ScenePreview:
      return const [DashboardElementCard(child: ScenePreview())];
    case DashboardElement.SceneItems:
      return const [
        DashboardElementCard(
          title: 'Scene Items',
          child: SizedBox(height: 400.0, child: SceneItems()),
        ),
      ];
    case DashboardElement.SceneItemsAudio:
      return const [
        DashboardElementCard(
          title: 'Audio',
          child: SizedBox(height: 400.0, child: AudioInputs()),
        ),
      ];
    case DashboardElement.StreamChat:
      // Retired — chat is a dedicated tab now; the element is filtered from
      // the order at read time. Case kept so the switch stays exhaustive.
      return const [];
    case DashboardElement.OBSStats:
      return const [
        /// No wrapping card on either form factor (the inner stat
        /// containers are cards already) and no fixed frame - the section
        /// measures its pages and takes the tallest one's height, so
        /// shorter pages leave no dead space. The dots get bottom spacing
        /// so they don't sit on the first card.
        Stats(
          autoHeight: true,
          pageIndicatorPadding: EdgeInsets.only(
            top: AppSpacing.md,
            bottom: AppSpacing.md,
          ),
        ),
      ];
  }
}
