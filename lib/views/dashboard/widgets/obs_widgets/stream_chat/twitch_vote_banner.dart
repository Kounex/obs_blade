import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:mobx/mobx.dart';

import '../../../../../models/enums/chat_type.dart';
import '../../../../../shared/design/design.dart';
import '../../../../../utils/stream_info/twitch_poll_controller.dart';
import '../../../../../utils/stream_info/twitch_vote_controller.dart';
import 'chat_type_brand.dart';
import 'twitch_poll_banner.dart';

/// Vertical step between stacked chat banners (votes, pins): a collapsed
/// banner's height plus a gap - same as `CombinedPinStack.kStackStep`.
const double kChatBannerStackStep = 48.0;

/// The own channel's running poll (and later prediction) over the
/// Twitch timeline - one collapsed line each, stacked at the top, with the
/// pinned message(s) below them: [builder] gets the offset the pins start
/// at. Only on the own channel ([enabled]) - polls are the broadcaster's.
/// Attaches the app-lived controllers (GetIt) - created here, where the
/// Twitch store is already up - and follows the session.
class TwitchVoteBannerStack extends StatefulWidget {
  final bool enabled;
  final Widget Function(BuildContext context, double topOffset) builder;

  /// Replaces the app's controller (tests, widget shots)
  final TwitchPollController? polls;

  const TwitchVoteBannerStack({
    super.key,
    required this.enabled,
    required this.builder,
    this.polls,
  });

  @override
  State<TwitchVoteBannerStack> createState() => _TwitchVoteBannerStackState();
}

class _TwitchVoteBannerStackState extends State<TwitchVoteBannerStack> {
  TwitchPollController? _polls;
  ReactionDisposer? _session;

  @override
  void initState() {
    super.initState();
    this._attach();
  }

  @override
  void didUpdateWidget(covariant TwitchVoteBannerStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled != this.widget.enabled ||
        oldWidget.polls != this.widget.polls) {
      this._detach();
      this._attach();
    }
  }

  void _attach() {
    if (!this.widget.enabled) return;
    final polls =
        this.widget.polls ??
        (GetIt.instance.isRegistered<TwitchPollController>()
            ? GetIt.instance<TwitchPollController>()
            : null);
    this._polls = polls;
    if (polls == null) return;
    polls.addListener(this._changed);

    /// The session key is observable (the store's user): a sign-out or
    /// another account resets the controller; a scope upgrade arrives
    /// with the EventSub reconnect (the controller's resync)
    this._session = reaction<String?>(
      (_) => polls.backend.sessionKey,
      (_) => polls.syncSession(),
      fireImmediately: true,
    );
  }

  void _detach() {
    this._session?.call();
    this._session = null;
    this._polls?.removeListener(this._changed);
    this._polls = null;
  }

  void _changed() {
    if (this.mounted) this.setState(() {});
  }

  @override
  void dispose() {
    this._detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final polls = this._polls;
    final banners = <Widget>[
      if (polls != null && (polls.current != null || polls.result != null))
        TwitchPollBanner(
          key: const ValueKey('twitch-poll-banner'),
          controller: polls,
        ),
    ];
    final child = this.widget.builder(
      context,
      banners.length * kChatBannerStackStep,
    );
    if (banners.isEmpty) return child;
    return Stack(
      fit: StackFit.expand,
      children: [
        child,

        /// The first banner on top: an expanded one floats over the next
        for (var i = banners.length - 1; i >= 0; i--)
          Positioned(
            top: AppSpacing.xs + i * kChatBannerStackStep,
            left: AppSpacing.sm,
            right: AppSpacing.sm,
            child: banners[i],
          ),
      ],
    );
  }
}

/// The glass card of a vote banner: one line collapsed (tap toggles),
/// [details] below it expanded. [onDismiss] adds a ✕ (results only - a
/// running vote stays until it ends). A new [voteKey] starts collapsed.
class TwitchVoteBannerFrame extends StatefulWidget {
  final String voteKey;
  final IconData icon;

  /// The collapsed line (text, numbers - one line)
  final Widget line;

  /// Below the line when expanded
  final Widget details;
  final VoidCallback? onDismiss;
  final String dismissLabel;

  /// Starts expanded (tests, shots)
  final bool initiallyExpanded;

  const TwitchVoteBannerFrame({
    super.key,
    required this.voteKey,
    required this.icon,
    required this.line,
    required this.details,
    this.onDismiss,
    this.dismissLabel = 'Hide',
    this.initiallyExpanded = false,
  });

  @override
  State<TwitchVoteBannerFrame> createState() => _TwitchVoteBannerFrameState();
}

class _TwitchVoteBannerFrameState extends State<TwitchVoteBannerFrame> {
  late bool _expanded = this.widget.initiallyExpanded;

  @override
  void didUpdateWidget(covariant TwitchVoteBannerFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.voteKey != this.widget.voteKey) this._expanded = false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.color;
    final maxDetails = MediaQuery.sizeOf(context).height * 0.45;
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: GlassBar(
        contentEdge: GlassBarEdge.bottom,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Semantics(
                      button: true,
                      expanded: this._expanded,
                      child: Pressable(
                        haptic: true,
                        onTap: () => this.setState(
                          () => this._expanded = !this._expanded,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              this.widget.icon,
                              size: 14.0,
                              color: ChatType.Twitch.brandColor,
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(child: this.widget.line),
                            const SizedBox(width: AppSpacing.sm),
                            Icon(
                              this._expanded
                                  ? CupertinoIcons.chevron_up
                                  : CupertinoIcons.chevron_down,
                              size: 12.0,
                              color: muted,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (this.widget.onDismiss != null) ...[
                    const SizedBox(width: AppSpacing.sm),
                    Semantics(
                      button: true,
                      label: this.widget.dismissLabel,
                      child: Pressable(
                        haptic: true,
                        onTap: this.widget.onDismiss,
                        child: Padding(
                          padding: const EdgeInsets.all(AppSpacing.xs),
                          child: Icon(
                            CupertinoIcons.xmark,
                            size: 14.0,
                            color: muted,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              AnimatedSize(
                duration: AppMotion.reduce(context)
                    ? Duration.zero
                    : AppMotion.medium,
                curve: AppMotion.emphasized,
                alignment: Alignment.topCenter,
                child: this._expanded
                    ? ConstrainedBox(
                        constraints: BoxConstraints(maxHeight: maxDetails),
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.only(top: AppSpacing.sm),
                          child: this.widget.details,
                        ),
                      )
                    : const SizedBox(width: double.infinity),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One choice / outcome with its share: name, "54% · 12" and a thin bar.
/// [winner] marks it (check + accent), [dim] greys a losing one.
class TwitchVoteOptionBar extends StatelessWidget {
  final String label;
  final String value;

  /// 0-1
  final double fraction;
  final Color? color;
  final bool winner;
  final bool dim;

  const TwitchVoteOptionBar({
    super.key,
    required this.label,
    required this.value,
    required this.fraction,
    this.color,
    this.winner = false,
    this.dim = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = this.color ?? ChatType.Twitch.brandColor!;
    final textStyle = theme.textTheme.bodySmall?.copyWith(
      color: this.dim ? theme.textTheme.bodySmall?.color : null,
      fontWeight: this.winner ? FontWeight.w700 : null,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs / 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (this.winner) ...[
                Icon(
                  CupertinoIcons.checkmark_seal_fill,
                  size: 13.0,
                  color: accent,
                ),
                const SizedBox(width: AppSpacing.xs),
              ],
              Expanded(
                child: Text(
                  this.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textStyle?.copyWith(
                    color: this.dim ? null : theme.textTheme.bodyMedium?.color,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                this.value,
                style: textStyle?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 3.0),
          ClipRRect(
            borderRadius: AppRadius.pill,
            child: LinearProgressIndicator(
              value: this.fraction.clamp(0.0, 1.0),
              minHeight: 4.0,
              color: this.dim ? accent.withValues(alpha: 0.4) : accent,
              backgroundColor: accent.withValues(alpha: 0.15),
            ),
          ),
        ],
      ),
    );
  }
}

/// Runs [onTick] every second while [active] - the banners' clocks.
class TwitchVoteTicker {
  Timer? _timer;

  void sync({required bool active, required VoidCallback onTick}) {
    if (!active) {
      this._timer?.cancel();
      this._timer = null;
      return;
    }
    this._timer ??= Timer.periodic(const Duration(seconds: 1), (_) => onTick());
  }

  void dispose() {
    this._timer?.cancel();
    this._timer = null;
  }
}

/// The access states every vote sheet / banner words the same way
String? twitchVoteAccessNote(TwitchVoteAccess access, String kinds) =>
    switch (access) {
      TwitchVoteAccess.signedOut => 'Sign in to Twitch to run $kinds.',
      TwitchVoteAccess.missingScope =>
        'Your Twitch sign-in is from before $kinds. Sign in again to run '
            'them from here - chat keeps working either way.',
      TwitchVoteAccess.notEligible =>
        'Twitch $kinds are for Affiliates and Partners. Once your channel '
            'is an Affiliate, you can run them here.',
      _ => null,
    };
