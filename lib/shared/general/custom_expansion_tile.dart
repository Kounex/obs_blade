import 'package:expandable/expandable.dart';
import 'package:flutter/material.dart';
import 'package:obs_blade/shared/design/design.dart';

class CustomExpansionTile extends StatefulWidget {
  final IconData? leadingIcon;
  final String? headerText;
  final Widget? trailing;
  final Widget? customHeader;
  final TextStyle? headerTextStyle;
  final EdgeInsetsGeometry headerPadding;
  final Widget expandedBody;
  final VoidCallback? onExpand;
  final void Function(VoidCallback, bool)? manualExpand;

  /// State owned by the caller: the tile follows it and a tap only asks for
  /// the other one through [onToggle]. Null: the tile keeps its own
  final bool? expanded;
  final void Function(bool expand)? onToggle;

  const CustomExpansionTile({
    super.key,
    this.leadingIcon,
    this.headerText,
    this.trailing,
    this.customHeader,
    this.headerTextStyle,
    this.headerPadding = const EdgeInsets.all(12.0),
    required this.expandedBody,
    this.onExpand,
    this.manualExpand,
    this.expanded,
    this.onToggle,
  }) : assert(headerText != null || customHeader != null),
       super();

  @override
  _CustomExpansionTileState createState() => _CustomExpansionTileState();
}

class _CustomExpansionTileState extends State<CustomExpansionTile>
    with SingleTickerProviderStateMixin {
  late final ExpandableController _expandController = ExpandableController(
    initialExpanded: this.widget.expanded ?? false,
  );

  late AnimationController _animController;

  late Animation<double> _rotation;
  late Animation<Color?> _color;

  late VoidCallback _startExpandAnimation;

  @override
  void initState() {
    _animController = AnimationController(
      vsync: this,
      duration: AppMotion.medium,
      value: (this.widget.expanded ?? false) ? 1.0 : 0.0,
    );

    _startExpandAnimation = () {
      _expandController.toggle();
      if (_animController.isDismissed) {
        _animController.forward();
      } else if (_animController.isCompleted) {
        _animController.reverse();
      }
    };
    super.initState();
  }

  @override
  void didUpdateWidget(CustomExpansionTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    final bool? expanded = this.widget.expanded;
    if (expanded == null || expanded == _expandController.expanded) return;

    /// The controller notifies its panel, which isn't allowed while the
    /// tree builds
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!this.mounted || this.widget.expanded != expanded) return;
      _expandController.expanded = expanded;
      expanded ? _animController.forward() : _animController.reverse();
    });
  }

  @override
  void didChangeDependencies() {
    _rotation = Tween<double>(begin: 0.0, end: 0.5).animate(
      CurvedAnimation(parent: _animController, curve: AppMotion.standard),
    );
    _color =
        ColorTween(
          begin: Theme.of(context).iconTheme.color,
          end: Theme.of(context).colorScheme.secondary,
        ).animate(
          CurvedAnimation(parent: _animController, curve: AppMotion.standard),
        );
    super.didChangeDependencies();
  }

  @override
  void dispose() {
    _expandController.dispose();
    _animController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Theme.of(context).cardColor,
      child: ExpandablePanel(
        controller: _expandController,
        theme: const ExpandableThemeData(
          inkWellBorderRadius: BorderRadius.zero,
          headerAlignment: ExpandablePanelHeaderAlignment.center,
          bodyAlignment: ExpandablePanelBodyAlignment.center,
          hasIcon: false,
          tapBodyToExpand: false,
          tapBodyToCollapse: false,
          tapHeaderToExpand: false,
        ),
        header: PressFlash(
          onTap: () {
            if (this.widget.expanded != null) {
              this.widget.onToggle?.call(!this.widget.expanded!);
            } else if (!_animController.isAnimating) {
              if (this.widget.manualExpand != null) {
                this.widget.manualExpand!(
                  _startExpandAnimation,
                  _expandController.expanded,
                );
              } else {
                if (!_expandController.expanded) this.widget.onExpand?.call();
                _startExpandAnimation();
              }
            }
          },
          child: Padding(
            padding: this.widget.headerPadding,
            child: Row(
              children: [
                if (this.widget.leadingIcon != null) ...[
                  Icon(this.widget.leadingIcon),
                  const SizedBox(width: 24.0),
                ],
                Expanded(
                  child:
                      this.widget.customHeader ??
                      Text(
                        this.widget.headerText!,
                        style:
                            (this.widget.headerTextStyle ??
                                    Theme.of(context).textTheme.titleMedium)!
                                .copyWith(
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                      ),
                ),
                this.widget.trailing ?? const SizedBox(),

                /// Only the chevron picks up the highlight tint while
                /// expanding (control state, token-delta rule 3)
                AnimatedBuilder(
                  animation: _animController,
                  builder: (context, _) => RotationTransition(
                    turns: _rotation,
                    child: Icon(Icons.keyboard_arrow_down, color: _color.value),
                  ),
                ),
              ],
            ),
          ),
        ),
        collapsed: const SizedBox(),
        expanded: this.widget.expandedBody,
      ),
    );
  }
}
