import 'package:flutter/material.dart';

import 'scene_preview/scene_preview.dart';

class ResizeableScenePreview extends StatefulWidget {
  /// Rendered height of the drag handle (incl. its border) - layouts placing
  /// the preview in a fixed-height column need the exact number to do their
  /// height math
  static const double dragHandleHeight = 18.0;

  final bool resizeable;

  final double minHeight;
  final double? maxHeight;

  final double? initialHeight;

  const ResizeableScenePreview({
    super.key,
    this.resizeable = true,
    this.minHeight = 75,
    this.maxHeight,
    this.initialHeight,
  });

  @override
  State<ResizeableScenePreview> createState() => _ResizeableScenePreviewState();
}

class _ResizeableScenePreviewState extends State<ResizeableScenePreview> {
  late double _minHeight;
  late double _maxHeight;
  late double _currentHeight;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    _minHeight = this.widget.minHeight;
    _currentHeight =
        this.widget.initialHeight ?? MediaQuery.sizeOf(context).height / 6;
    _maxHeight = this.widget.maxHeight ?? MediaQuery.sizeOf(context).height / 3;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        /// The pictures keep clear of a notch at the side, the strip below
        /// goes to the edge
        SafeArea(
          top: false,
          bottom: false,
          child: SizedBox(
            height: _currentHeight,
            child: const ScenePreview(expandable: false),
          ),
        ),
        if (this.widget.resizeable)
          Container(
            height: ResizeableScenePreview.dragHandleHeight,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Theme.of(context).cardColor,
              border: Border.symmetric(
                horizontal: BorderSide(
                  color: Theme.of(context).dividerColor.withValues(alpha: 0.4),
                ),
              ),
            ),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragUpdate: (dragUpdate) {
                double update = _currentHeight + dragUpdate.delta.dy;
                if (update >= _minHeight && update <= _maxHeight) {
                  setState((() => _currentHeight = update));
                }
              },

              /// Full-strip hit area (was: the centered 64px icon only) -
              /// the 18pt visual band is layout-critical
              /// ([dragHandleHeight]), so the hit grows across the strip,
              /// not its height
              child: const SizedBox(
                width: double.infinity,
                height: double.infinity,
                child: Center(
                  child: RotatedBox(
                    quarterTurns: 1,
                    child: Icon(Icons.drag_indicator, size: 14.0),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
