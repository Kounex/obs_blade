import 'package:flutter/material.dart';

import '../../../../shared/general/base/card.dart';

/// The dashboard's uniform element chrome ("content = card"): the standard
/// BaseCard fill / radius / hairline, filling the width it gets.
///
/// No outer margin and no width cap of its own: the layout composer
/// (`buildOrderedDashboardSlivers`) owns the column - side margins, gaps and
/// maximum width - so every card on the page ends at the same edges. The
/// self-contained card widgets (ExposedControls, ProfileSceneCollection, the
/// canvas cards) follow the same rule on their own BaseCard
/// (`constrained: false`, no side padding).
class DashboardElementCard extends StatelessWidget {
  final Widget child;
  final String? title;

  /// Inner padding around [child] - zero by default so band-style content
  /// (tab strips, expansion tiles) spans the card edge-to-edge and picks up
  /// the rounded corners from the card's clip.
  final EdgeInsetsGeometry paddingChild;

  const DashboardElementCard({
    super.key,
    required this.child,
    this.title,
    this.paddingChild = const EdgeInsets.all(0),
  });

  @override
  Widget build(BuildContext context) {
    return BaseCard(
      constrained: false,
      title: this.title,
      topPadding: 0.0,
      rightPadding: 0.0,
      bottomPadding: 0.0,
      leftPadding: 0.0,
      paddingChild: this.paddingChild,
      child: this.child,
    );
  }
}
