import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:mobx/mobx.dart';

import '../../../../../../models/enums/chat_type.dart';
import '../../../../../../shared/design/design.dart';
import '../../../../../../types/classes/twitch/twitch_channel_search_result.dart';
import '../../../../../../utils/stream_info/twitch_raid_controller.dart';
import '../../../../../../utils/styling_helper.dart';
import '../../../../../../utils/twitch/twitch_raid_service.dart';
import '../chat_type_brand.dart';
import '../native_chat_chrome.dart';
import '../native_chat_text_field.dart';
import 'channel_mod_chrome.dart';

/// Said wherever a raid can start or is on its way: a raid is a Twitch
/// thing only, OBS keeps streaming.
const String kRaidKeepsStreamingNote =
    'Your stream keeps running until you end it - a raid doesn\'t stop '
    'OBS.';

/// The Twitch tab's "Raid" part of the stream info sheet: search a
/// channel (live ones first), confirm, then the countdown with Cancel
/// until the raid goes out (`channel.raid`) or the countdown ends. State
/// lives in the app-lived [TwitchRaidController] - closing the sheet
/// mid-countdown keeps the raid and its Cancel.
class StreamInfoRaidSection extends StatefulWidget {
  final TwitchRaidController controller;

  /// The own channel's live state from the stream info panel (null:
  /// unknown)
  final bool? live;

  /// The panel's live re-check is out
  final bool checkingLive;

  /// Re-reads the live state ("Check again")
  final VoidCallback? onCheckLive;

  /// Starts the Twitch sign-in (token without `channel:manage:raids`)
  final VoidCallback onSignIn;

  const StreamInfoRaidSection({
    super.key,
    required this.controller,
    required this.live,
    required this.onSignIn,
    this.checkingLive = false,
    this.onCheckLive,
  });

  @override
  State<StreamInfoRaidSection> createState() => _StreamInfoRaidSectionState();
}

class _StreamInfoRaidSectionState extends State<StreamInfoRaidSection> {
  final TextEditingController _search = TextEditingController();
  ReactionDisposer? _sessionReaction;
  Timer? _searchDebounce;

  /// Redraws the countdown once a second - only while it runs and shows
  Timer? _ticker;

  TwitchRaidController get _controller => this.widget.controller;

  @override
  void initState() {
    super.initState();

    /// A sign-out / another account with the sheet open resets the raid
    /// (the backend's session key reads the store's observable auth state)
    this._sessionReaction = reaction<String?>(
      (_) => this._controller.backend.sessionKey,
      (_) => this._controller.syncSession(),
      fireImmediately: true,
    );
    this._controller.addListener(this._onController);
    this._syncSearchField();
    this._syncTicker();
  }

  @override
  void didUpdateWidget(StreamInfoRaidSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, this.widget.controller)) {
      oldWidget.controller.removeListener(this._onController);
      this.widget.controller.addListener(this._onController);
    }
  }

  void _syncSearchField() {
    if (this._search.text != this._controller.query &&
        this._controller.query.isEmpty) {
      this._search.clear();
    } else if (this._search.text.isEmpty && this._controller.query.isNotEmpty) {
      /// Reopened sheet: the search the controller kept
      this._search.text = this._controller.query;
    }
  }

  void _syncTicker() {
    final running =
        this._controller.phase == TwitchRaidPhase.pending &&
        !this._controller.countdownOver;
    if (running && this._ticker == null) {
      this._ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!this.mounted) return;
        this.setState(() {});
        if (this._controller.countdownOver) this._stopTicker();
      });
    } else if (!running) {
      this._stopTicker();
    }
  }

  void _stopTicker() {
    this._ticker?.cancel();
    this._ticker = null;
  }

  void _onController() {
    this._syncSearchField();
    this._syncTicker();
    if (this.mounted) this.setState(() {});
  }

  @override
  void dispose() {
    this._sessionReaction?.call();
    this._searchDebounce?.cancel();
    this._stopTicker();
    this._controller.removeListener(this._onController);

    /// A raid on its way outlives the sheet; an unconfirmed pick doesn't
    /// (the stream may be offline by the next open)
    this._controller.dropConfirm();
    this._search.dispose();
    super.dispose();
  }

  void _onSearchChanged(String text) {
    this._searchDebounce?.cancel();
    this._searchDebounce = Timer(
      const Duration(milliseconds: 400),
      () => this._controller.search(text),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = this._controller;
    return Column(
      key: const Key('stream-info-raid'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ChannelModSectionHeader('Raid'),
        if (!controller.backend.canRaid) ...[
          const ChannelModNote(
            'Your Twitch sign-in is from before raids. Sign in again to '
            'send your viewers to another channel.',
          ),
          ChannelModActionRow(
            key: const Key('stream-info-raid-sign-in'),
            icon: CupertinoIcons.arrow_right_circle,
            label: 'Sign in again for raids',
            onTap: this.widget.onSignIn,
          ),
        ] else
          ...switch (controller.phase) {
            TwitchRaidPhase.idle => this._pickSection(context),
            TwitchRaidPhase.confirming ||
            TwitchRaidPhase.starting => this._confirmSection(context),
            TwitchRaidPhase.pending => this._pendingSection(context),
            TwitchRaidPhase.sent ||
            TwitchRaidPhase.cancelled ||
            TwitchRaidPhase.gone => this._outcomeSection(context),
          },
      ],
    );
  }

  Color _errorColor(BuildContext context) =>
      (Theme.of(context).extension<AppStatusColors>() ??
              AppStatusColors.standard)
          .destructive;

  Widget _errorNote(BuildContext context, String text, {Key? key}) => Padding(
    key: key,
    padding: const EdgeInsets.only(top: AppSpacing.xs),
    child: Text(
      text,
      style: Theme.of(
        context,
      ).textTheme.bodySmall?.copyWith(color: this._errorColor(context)),
    ),
  );

  Widget _spinner() => const Padding(
    padding: EdgeInsets.symmetric(vertical: AppSpacing.md),
    child: Center(child: CupertinoActivityIndicator()),
  );

  /// Search + results - only while live (Twitch documents no answer for
  /// an offline raider; the brief keeps raids to a live stream)
  List<Widget> _pickSection(BuildContext context) {
    final live = this.widget.live;
    if (live != true) {
      return [
        ChannelModNote(
          live == false
              ? 'You\'re offline - a raid starts only while you\'re live.'
              : 'Couldn\'t check whether you\'re live - raids start only '
                    'while you are.',
        ),
        if (this.widget.onCheckLive != null)
          ChannelModActionRow(
            key: const Key('stream-info-raid-check-live'),
            icon: CupertinoIcons.arrow_clockwise,
            label: 'Check again',
            trailing: this.widget.checkingLive
                ? const CupertinoActivityIndicator()
                : null,
            onTap: this.widget.checkingLive ? null : this.widget.onCheckLive,
          ),
      ];
    }
    final controller = this._controller;
    return [
      const ChannelModNote(
        'Send your viewers to another channel. Twitch counts down 90 '
        'seconds first - you can cancel until then.',
      ),
      const SizedBox(height: AppSpacing.xs),
      NativeChatTextField(
        key: const Key('stream-info-raid-search'),
        controller: this._search,
        hintText: 'Search channels to raid',
        textInputAction: TextInputAction.search,
        applyOpticalOffset: false,
        prefixIcon: const Icon(CupertinoIcons.search, size: 16.0),
        onChanged: this._onSearchChanged,
        onSubmitted: (text) {
          this._searchDebounce?.cancel();
          controller.search(text);
        },
      ),
      ...this._results(context),
    ];
  }

  List<Widget> _results(BuildContext context) {
    final controller = this._controller;
    if (controller.query.length < 2) return const [];
    if (controller.searching) return [this._spinner()];
    if (controller.searchError case final error?) {
      return [this._errorNote(context, twitchRaidFailureText(error))];
    }
    if (controller.results.isEmpty) {
      return [ChannelModNote('No channels match "${controller.query}".')];
    }
    return [
      for (final result in controller.results.take(8))
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.xs),
          child: _RaidTargetRow(
            key: Key('stream-info-raid-target-${result.id}'),
            target: result,
            onTap: () {
              FocusScope.of(context).unfocus();
              controller.pick(result);
            },
          ),
        ),
    ];
  }

  /// Text for a start refusal - an unreachable Twitch may have started it
  String _startErrorText(TwitchRaidException error) =>
      error.kind == TwitchRaidFailure.failed
      ? 'Couldn\'t reach Twitch - the raid may have started anyway. Try '
            'again: if it did, you can cancel it here.'
      : twitchRaidFailureText(error);

  List<Widget> _confirmSection(BuildContext context) {
    final controller = this._controller;
    final target = controller.target!;
    final starting = controller.phase == TwitchRaidPhase.starting;
    return [
      _RaidTargetRow(target: target, onTap: null, selected: true),
      ChannelModNote(
        'Raid ${target.displayName}? Twitch counts down 90 seconds, then '
        'sends your viewers - you can cancel until then. '
        '$kRaidKeepsStreamingNote',
      ),
      if (!target.isLive)
        ChannelModNote(
          '${target.displayName} isn\'t live right now - Twitch may refuse '
          'the raid.',
        ),
      const SizedBox(height: AppSpacing.sm),
      Row(
        children: [
          if (!starting)
            ChannelModInlineButton(
              key: const Key('stream-info-raid-back'),
              label: 'Back',
              onTap: controller.reset,
            ),
          const Spacer(),
          _PillButton(
            key: const Key('stream-info-raid-start'),
            label: 'Start raid',
            busy: starting,
            onTap: starting ? null : controller.start,
          ),
        ],
      ),
      if (controller.error case final error?)
        this._errorNote(
          context,
          this._startErrorText(error),
          key: const Key('stream-info-raid-error'),
        ),
    ];
  }

  List<Widget> _pendingSection(BuildContext context) {
    final controller = this._controller;
    final name = controller.target?.displayName;
    final left = controller.remaining ?? Duration.zero;
    if (controller.countdownOver) {
      return [
        _StatusLine(
          key: const Key('stream-info-raid-status'),
          ok: true,
          text: name != null
              ? 'The countdown is over - the raid to $name should have '
                    'gone out.'
              : 'The countdown is over - the raid should have gone out.',
        ),
        const ChannelModNote(kRaidKeepsStreamingNote),
        this._doneRow(),
      ];
    }
    return [
      _StatusLine(
        key: const Key('stream-info-raid-status'),
        ok: null,
        text: name != null
            ? 'Raiding $name - Twitch sends your viewers in about '
                  '${formatRaidCountdown(left)}.'
            : 'A raid is already waiting on Twitch - it goes out within '
                  '${formatRaidCountdown(left)}.',
      ),
      const ChannelModNote(
        'Raid Now on twitch.tv sends them at once. $kRaidKeepsStreamingNote',
      ),
      const SizedBox(height: AppSpacing.xs),
      ChannelModActionRow(
        key: const Key('stream-info-raid-cancel'),
        icon: CupertinoIcons.xmark_circle,
        label: 'Cancel raid',
        destructive: true,
        trailing: controller.cancelling
            ? const CupertinoActivityIndicator()
            : null,
        onTap: controller.canCancel ? controller.cancel : null,
      ),
      if (controller.error case final error?)
        this._errorNote(
          context,
          twitchRaidFailureText(error),
          key: const Key('stream-info-raid-error'),
        ),
    ];
  }

  List<Widget> _outcomeSection(BuildContext context) {
    final controller = this._controller;
    final event = controller.sentEvent;
    final name =
        event?.toBroadcasterName ?? controller.target?.displayName ?? '';
    final viewers = event?.viewers;
    final text = switch (controller.phase) {
      TwitchRaidPhase.sent =>
        viewers != null
            ? 'Raid sent: $viewers ${viewers == 1 ? 'viewer' : 'viewers'} '
                  'went to $name.'
            : 'Raid sent to $name.',
      TwitchRaidPhase.cancelled => 'Raid cancelled - nobody was sent.',
      _ =>
        'No raid was waiting on Twitch - it already went out (Raid Now or '
            'the countdown) or was cancelled on twitch.tv.',
    };
    return [
      _StatusLine(
        key: const Key('stream-info-raid-status'),
        ok: controller.phase == TwitchRaidPhase.sent ? true : null,
        text: text,
      ),
      const ChannelModNote(kRaidKeepsStreamingNote),
      this._doneRow(),
    ];
  }

  /// A Row, not an Align: the button's aligned container would take the
  /// whole width and center its label
  Widget _doneRow() => Row(
    children: [
      const Spacer(),
      ChannelModInlineButton(
        key: const Key('stream-info-raid-done'),
        label: 'Done',
        onTap: this._controller.reset,
      ),
    ],
  );
}

/// One channel to raid: name, `@login · game`, LIVE / offline
class _RaidTargetRow extends StatelessWidget {
  final TwitchChannelSearchResult target;
  final VoidCallback? onTap;
  final bool selected;

  const _RaidTargetRow({
    super.key,
    required this.target,
    required this.onTap,
    this.selected = false,
  });

  @override
  Widget build(BuildContext context) {
    final subtitle = this.target.gameName.isEmpty
        ? '@${this.target.login}'
        : '@${this.target.login} · ${this.target.gameName}';
    final accent = ChatType.Twitch.brandColor ?? Theme.of(context).dividerColor;
    return Pressable(
      haptic: true,
      onTap: this.onTap,
      child: Container(
        constraints: const BoxConstraints(
          minHeight: kMinInteractiveDimensionCupertino,
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.xs,
        ),
        decoration: BoxDecoration(
          color: StylingHelper.lightenDarkenColor(Theme.of(context).cardColor),
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(
            color: this.selected
                ? accent
                : Theme.of(context).dividerColor.withValues(alpha: 0.4),
            width: this.selected ? 1.0 : 0.0,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    this.target.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            NativeChatLiveTag(live: this.target.isLive),
          ],
        ),
      ),
    );
  }
}

/// A raid's state line: a check (done), or an info dot (waiting / ended
/// without sending)
class _StatusLine extends StatelessWidget {
  final bool? ok;
  final String text;

  const _StatusLine({super.key, required this.ok, required this.text});

  @override
  Widget build(BuildContext context) {
    final statusColors =
        Theme.of(context).extension<AppStatusColors>() ??
        AppStatusColors.standard;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            this.ok == true
                ? CupertinoIcons.checkmark_circle_fill
                : CupertinoIcons.info_circle_fill,
            size: 16.0,
            color: this.ok == true
                ? statusColors.live
                : Theme.of(context).textTheme.bodySmall?.color,
          ),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: Text(
              this.text,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

/// The Twitch-purple action pill ("Start raid")
class _PillButton extends StatelessWidget {
  final String label;
  final bool busy;
  final VoidCallback? onTap;

  const _PillButton({
    super.key,
    required this.label,
    required this.onTap,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    final accent =
        ChatType.Twitch.brandColor ?? Theme.of(context).colorScheme.secondary;
    final foreground =
        ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
        ? Colors.white
        : Colors.black;
    return Pressable(
      haptic: true,
      onTap: this.onTap,
      child: Opacity(
        opacity: this.onTap != null || this.busy ? 1.0 : 0.4,
        child: Container(
          constraints: const BoxConstraints(
            minWidth: 112.0,
            minHeight: kMinInteractiveDimensionCupertino,
          ),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: accent,
            borderRadius: AppRadius.pill,
          ),
          child: this.busy
              ? CupertinoActivityIndicator(color: foreground)
              : Text(
                  this.label,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: foreground,
                  ),
                ),
        ),
      ),
    );
  }
}
