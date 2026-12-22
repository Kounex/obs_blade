import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:obs_blade/shared/design/design.dart';
import 'package:obs_blade/shared/general/base/adaptive_dialog/adaptive_dialog_action.dart';
import 'package:obs_blade/utils/styling_helper.dart';

import '../checkbox.dart';

class DialogActionConfig {
  final Widget child;

  final bool isDestructiveAction;
  final bool isDefaultAction;

  final bool popOnAction;

  final void Function(bool isDontShowAgainChecked)? onPressed;

  DialogActionConfig({
    required this.child,
    this.isDestructiveAction = false,
    this.isDefaultAction = false,
    this.popOnAction = true,
    this.onPressed,
  });
}

/// Material dialogs grow with their text, up to the whole screen - on a
/// tablet that turned two sentences into a 1100 pt wide bar. Cupertino ones
/// have their own fixed width
const double kDialogMaxWidth = 440.0;

/// The one dialog the app shows. Text is centered in the Cupertino look and
/// starts at the edge in the Material one - body widgets get the full width
/// and shouldn't align their text themselves. Long content scrolls, also
/// when the keyboard takes half the screen.
class BaseAdaptiveDialog extends StatefulWidget {
  final String? title;
  final Widget? titleWidget;

  final String? body;
  final Widget? bodyWidget;

  final bool enableDontShowAgainOption;

  final List<DialogActionConfig>? actions;

  const BaseAdaptiveDialog({
    super.key,
    this.title,
    this.titleWidget,
    this.body,
    this.bodyWidget,
    this.enableDontShowAgainOption = false,
    this.actions,
  }) : assert(body != null || bodyWidget != null);

  @override
  State<BaseAdaptiveDialog> createState() => _BaseAdaptiveDialogState();
}

class _BaseAdaptiveDialogState extends State<BaseAdaptiveDialog> {
  bool _isDontShowChecked = false;

  @override
  Widget build(BuildContext context) {
    /// One-shot entrance (fade + subtle scale) on top of the route's own
    /// fade - replay-safe: [TweenAnimationBuilder] only animates when the
    /// tween changes, so the don't-show-again setState won't retrigger it
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: AppMotion.medium,
      curve: AppMotion.standard,
      builder: (context, value, child) => Opacity(
        opacity: value,
        child: Transform.scale(scale: 0.96 + 0.04 * value, child: child),
      ),
      child: AlertDialog.adaptive(
        title:
            this.widget.titleWidget ??
            (this.widget.title != null
                ? Padding(
                    padding: EdgeInsets.only(
                      bottom: StylingHelper.isApple(context) ? 8.0 : 0.0,
                    ),
                    child: Text(this.widget.title!),
                  )
                : null),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 24.0) +
            EdgeInsets.only(
              top: this.widget.title == null && this.widget.titleWidget == null
                  ? 24.0
                  : 16.0,
              bottom: 12.0,
            ),
        backgroundColor: Theme.of(context).cardColor,
        elevation: 0,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.lg)),
        ),
        constraints: const BoxConstraints(
          minWidth: 280.0,
          maxWidth: kDialogMaxWidth,
        ),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            this.widget.bodyWidget ?? Text(this.widget.body!),
            if (this.widget.enableDontShowAgainOption)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.lg),
                child: _DontShowAgain(
                  checked: _isDontShowChecked,
                  onChanged: (checked) =>
                      setState(() => _isDontShowChecked = checked),
                ),
              ),
          ],
        ),
        actions: this.widget.actions
            ?.map(
              (config) => AdaptiveDialogAction(
                onPressed: () {
                  /// One tap, every dialog in the app - heavier for a
                  /// destructive confirm (delete/ban/disconnect/etc.)
                  config.isDestructiveAction
                      ? HapticFeedback.mediumImpact()
                      : HapticFeedback.lightImpact();
                  if (config.popOnAction) {
                    Navigator.of(context).pop();
                  }
                  config.onPressed?.call(_isDontShowChecked);
                },
                isDefaultAction: config.isDefaultAction,
                isDestructiveAction: config.isDestructiveAction,
                child: config.child,
              ),
            )
            .toList(),
      ),
    );
  }
}

/// Lines up with the body above it: centered (Cupertino) or with the box
/// itself on the text's edge (Material). The text toggles as well
class _DontShowAgain extends StatelessWidget {
  final bool checked;
  final ValueChanged<bool> onChanged;

  const _DontShowAgain({required this.checked, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final bool apple = StylingHelper.isApple(context);
    return Align(
      alignment: apple ? Alignment.center : Alignment.centerLeft,
      child: Transform.translate(
        /// The space a [Checkbox] keeps around its 18 pt box
        offset: Offset(apple ? 0.0 : -11.0, 0.0),
        child: MergeSemantics(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => this.onChanged(!this.checked),
            child: Material(
              type: MaterialType.transparency,
              child: BaseCheckbox(
                value: this.checked,
                text: 'Don\'t show this again',
                smallText: true,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onChanged: (checked) => this.onChanged(checked ?? false),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
