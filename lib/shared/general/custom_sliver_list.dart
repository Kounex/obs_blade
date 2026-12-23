import 'package:flutter/material.dart';
import 'package:obs_blade/shared/design/design.dart';

class CustomSliverList extends StatelessWidget {
  final List<Widget> children;

  final double? customTopPadding;
  final double? customBottomPadding;

  const CustomSliverList({
    super.key,
    required this.children,
    this.customTopPadding,
    this.customBottomPadding,
  });

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: EdgeInsets.only(
        top: this.customTopPadding ?? 0.0,
        right: MediaQuery.paddingOf(context).right,

        /// Default rest position: clear of the glass tab bar (its occupied
        /// height is already inside padding.bottom inside the tab
        /// scaffold) with a consistent gap above it
        bottom: this.customBottomPadding ?? tabBarBottomPadding(context),
        left: MediaQuery.paddingOf(context).left,
      ),

      /// The side insets are used up here (what [SafeArea] does): a
      /// [ListTile] or [Scrollbar] inside added them a second time on a
      /// phone in landscape
      sliver: MediaQuery.removePadding(
        context: context,
        removeLeft: true,
        removeRight: true,
        child: SliverList(delegate: SliverChildListDelegate(this.children)),
      ),
    );
  }
}
