import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../../../../shared/design/design.dart';

/// What the stream key sheets share: OBS' main stream
/// (`StreamDestinationSheet`) and Aitum Vertical's (`CanvasStreamTargetSheet`)

/// A line of context at the top of a sheet - [important] for "this can't be
/// changed right now", quiet for everything else
class SheetNote extends StatelessWidget {
  final String text;
  final bool important;

  const SheetNote(this.text, {super.key, this.important = false});

  @override
  Widget build(BuildContext context) {
    final TextTheme textTheme = Theme.of(context).textTheme;
    final TextStyle? style = this.important
        ? textTheme.bodyMedium
        : textTheme.bodySmall;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          this.important ? CupertinoIcons.lock : CupertinoIcons.info_circle,
          size: this.important ? 20.0 : 16.0,
          color: style?.color,
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(child: Text(this.text, style: style)),
      ],
    );
  }
}

/// Show / hide the key - 44 pt wide, as tall as the field
class KeyRevealToggle extends StatelessWidget {
  final bool obscured;
  final VoidCallback onTap;

  const KeyRevealToggle({
    super.key,
    required this.obscured,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: this.obscured ? 'Show stream key' : 'Hide stream key',
    excludeSemantics: true,
    child: Pressable(
      onTap: this.onTap,
      child: SizedBox(
        width: 44.0,
        height: 32.0,
        child: Icon(
          this.obscured ? Icons.visibility_off : Icons.visibility,
          size: 20.0,
          color: Theme.of(context).textTheme.bodySmall?.color,
        ),
      ),
    ),
  );
}
