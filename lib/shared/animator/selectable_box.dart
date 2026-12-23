import 'package:auto_size_text/auto_size_text.dart';
import 'package:flutter/material.dart';
import 'package:obs_blade/shared/design/design.dart';

/// Narrower boxes have less room around their text
const double kSmallSelectableBoxWidth = 80.0;

class SelectableBox extends StatelessWidget {
  final Duration boxAnimation;

  final double height;
  final double width;

  final bool selected;
  final bool? selectedStateBoxBorder;

  final Color? colorSelected;
  final Color? colorUnselected;

  /// Optional ring color override for the selected state - falls back to
  /// [colorSelected] (scene tiles split a tinted fill from a solid ring)
  final Color? colorSelectedBorder;

  final Widget? child;
  final String? text;

  /// Kept free of [text], for a tag at the bottom
  final double textBottomInset;

  final void Function()? onTap;

  const SelectableBox({
    super.key,
    this.boxAnimation = AppMotion.medium,
    this.height = 100,
    this.width = 100,
    required this.selected,
    this.selectedStateBoxBorder,
    this.colorSelected,
    this.colorUnselected,
    this.colorSelectedBorder,
    this.child,
    this.text,
    this.textBottomInset = 0.0,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    /// Streaming mode's 64 pt tiles: with the full inset a word like
    /// "Chatting" didn't fit and was cut, and lines sit closer
    final bool small = this.width < kSmallSelectableBoxWidth;
    return GestureDetector(
      onTap: this.onTap,
      child: Stack(
        children: [
          AnimatedContainer(
            duration: this.boxAnimation,
            alignment: Alignment.center,
            height: this.height,
            width: this.width,
            decoration: BoxDecoration(
              color: this.selected
                  ? this.colorSelected ??
                        Theme.of(context).buttonTheme.colorScheme!.secondary
                  : this.colorUnselected ?? Theme.of(context).cardColor,
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child:
                this.child ??
                Padding(
                  padding:
                      EdgeInsets.all(small ? 5.0 : 12.0) +
                      EdgeInsets.only(bottom: this.textBottomInset),
                  child: AutoSizeText(
                    this.text ?? '',
                    style: small ? const TextStyle(height: 1.15) : null,
                    minFontSize: 10.0,
                    wrapWords: false,
                    maxLines: 3,
                    textAlign: TextAlign.center,
                  ),
                ),
          ),
          AnimatedContainer(
            /// The ring rides the same duration as the fill ([boxAnimation]
            /// = the OBS transition duration on scene tiles) so program
            /// state morphs coherently instead of the ring snapping while
            /// the fill is still lerping
            duration: this.boxAnimation,
            height: this.height,
            width: this.width,
            decoration: BoxDecoration(
              border: Border.all(
                color: (this.selectedStateBoxBorder ?? this.selected)
                    ? this.colorSelectedBorder ??
                          this.colorSelected ??
                          Theme.of(context).buttonTheme.colorScheme!.secondary
                    /// Inactive state gets a visible hairline (theme
                    /// divider at low opacity, same as [BaseDivider])
                    /// instead of painting the fill color again
                    : Theme.of(context).dividerColor.withValues(alpha: 0.4),
              ),
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
          ),
        ],
      ),
    );
  }
}
