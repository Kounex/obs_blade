import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:get_it/get_it.dart';

import '../../../../../shared/design/design.dart';
import '../../../../../stores/views/dashboard.dart';
import '../scene_buttons/scene_button.dart';
import 'scene_preview_image.dart';

enum StudioPane {
  /// OBS' studio preview: what goes live next
  preview,

  /// What's live
  program,
}

const double _kGap = AppSpacing.sm;
const double _kPictureAspect = 16.0 / 9.0;

/// How two 16:9 pictures, each with a caption of [captionHeight], fit into
/// [constraints]: next to each other or on top of each other ([axis], or
/// whichever makes them bigger), and how wide each one gets
({Axis axis, double width}) studioPairLayout(
  BoxConstraints constraints, {
  required double captionHeight,
  Axis? axis,
}) {
  double widthFor(Axis axis) {
    final bool sideBySide = axis == Axis.horizontal;
    final double maxWidth = sideBySide
        ? (constraints.maxWidth - _kGap) / 2
        : constraints.maxWidth;
    final double maxHeight =
        (sideBySide
            ? constraints.maxHeight
            : (constraints.maxHeight - _kGap) / 2) -
        captionHeight;
    return math.max(math.min(maxWidth, maxHeight * _kPictureAspect), 0.0);
  }

  final Axis best =
      axis ??
      (widthFor(Axis.vertical) > widthFor(Axis.horizontal)
          ? Axis.vertical
          : Axis.horizontal);
  return (axis: best, width: widthFor(best));
}

/// Studio Mode: OBS' preview and program at the same time, like its own two
/// displays - preview left (or on top), program right
class StudioPreviewPair extends StatefulWidget {
  /// Null: whichever way makes the pictures bigger
  final Axis? axis;

  /// Shows just this one, as big as it gets
  final StudioPane? only;

  final void Function(StudioPane pane)? onTap;

  /// On top of both
  final Widget? overlay;

  const StudioPreviewPair({
    super.key,
    this.axis,
    this.only,
    this.onTap,
    this.overlay,
  });

  /// Room for tag and scene name under a picture
  static double captionHeightOf(BuildContext context) => math.max(
    26.0,
    MediaQuery.textScalerOf(context).scale(18.0) + AppSpacing.sm,
  );

  @override
  State<StudioPreviewPair> createState() => _StudioPreviewPairState();
}

class _StudioPreviewPairState extends State<StudioPreviewPair> {
  final DashboardStore _store = GetIt.instance<DashboardStore>();

  @override
  void dispose() {
    _store.setStudioPictureWidth(this, null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final double captionHeight = StudioPreviewPair.captionHeightOf(context);
    final double pixelRatio = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final StudioPane? only = this.widget.only;
        final ({Axis axis, double width}) layout = only == null
            ? studioPairLayout(
                constraints,
                captionHeight: captionHeight,
                axis: this.widget.axis,
              )
            : (
                axis: Axis.vertical,
                width: math.max(
                  math.min(
                    constraints.maxWidth,
                    (constraints.maxHeight - captionHeight) * _kPictureAspect,
                  ),
                  0.0,
                ),
              );
        _store.setStudioPictureWidth(this, (layout.width * pixelRatio).ceil());
        final Widget? overlay = this.widget.overlay;

        /// As big as the pictures also where there's more room (streaming
        /// mode) - [overlay] is placed on them, not on the room
        return Center(
          widthFactor: 1.0,
          heightFactor: 1.0,
          child: Stack(
            alignment: Alignment.center,
            children: [
              ColoredBox(
                color: Colors.black,
                child: Flex(
                  direction: layout.axis,
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  spacing: _kGap,
                  children: [
                    for (final pane in StudioPane.values)
                      if (only == null || only == pane)
                        SizedBox(
                          /// Or one picture takes over the other one's state when
                          /// it's shown alone, and replays the last transition
                          key: ValueKey(pane),
                          width: layout.width,
                          child: _Pane(
                            pane: pane,
                            captionHeight: captionHeight,
                            showsName: layout.width >= 100.0,
                            onTap: this.widget.onTap,
                          ),
                        ),
                  ],
                ),
              ),
              if (overlay != null) Positioned.fill(child: overlay),
            ],
          ),
        );
      },
    );
  }
}

class _Pane extends StatelessWidget {
  final StudioPane pane;
  final double captionHeight;

  /// Streaming mode's preview can be dragged so low that only the tag fits
  final bool showsName;
  final void Function(StudioPane pane)? onTap;

  const _Pane({
    required this.pane,
    required this.captionHeight,
    required this.showsName,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final DashboardStore store = GetIt.instance<DashboardStore>();
    final bool program = this.pane == StudioPane.program;

    return Observer(
      builder: (context) {
        final Uint8List? bytes = program
            ? store.scenePreviewImageBytes
            : store.studioPreviewImageBytes;
        final String scene =
            (program
                ? store.programPictureScene
                : store.studioPreviewPictureScene) ??
            '';
        final Widget tag = SceneTallyChip(
          label: program ? 'PGM' : 'PVW',
          isProgram: program,
        );
        return Semantics(
          image: true,
          label: '${program ? 'Program' : 'Preview'}: $scene',
          excludeSemantics: true,
          onTap: this.onTap == null ? null : () => this.onTap!(this.pane),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: this.onTap == null ? null : () => this.onTap!(this.pane),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AspectRatio(
                  aspectRatio: _kPictureAspect,
                  child: ColoredBox(
                    color: Colors.black,
                    child: AnimatedSwitcher(
                      duration: AppMotion.slow,
                      child: bytes == null
                          ? const Center(
                              key: ValueKey('fetching'),
                              child: SizedBox.square(
                                dimension: 20.0,
                                child: CircularProgressIndicator.adaptive(
                                  strokeWidth: 2.0,
                                ),
                              ),
                            )
                          : SizedBox.expand(
                              key: const ValueKey('picture'),
                              child: ScenePreviewImage(
                                bytes: bytes,
                                transition: program
                                    ? store.previewTransition
                                    : null,
                              ),
                            ),
                    ),
                  ),
                ),
                Container(
                  height: this.captionHeight,
                  alignment: Alignment.center,
                  padding: EdgeInsets.symmetric(
                    horizontal: this.showsName ? AppSpacing.sm : 0.0,
                  ),
                  child: this.showsName
                      ? Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            tag,
                            const SizedBox(width: AppSpacing.xs + 2.0),
                            Flexible(
                              child: Text(
                                scene,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: Colors.white),
                              ),
                            ),
                          ],
                        )
                      : FittedBox(fit: BoxFit.scaleDown, child: tag),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
