import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';

import '../../../../../../models/enums/chat_type.dart';
import '../../../../../../shared/design/design.dart';
import '../../../../../../types/classes/twitch/twitch_vote.dart';
import '../../../../../../utils/modal_handler.dart';
import '../../../../../../utils/stream_info/twitch_poll_controller.dart';
import '../../../../../../utils/stream_info/twitch_poll_draft.dart';
import '../../../../../../utils/stream_info/twitch_vote_controller.dart';
import '../../../../../../utils/twitch/twitch_poll_service.dart';
import '../chat_type_brand.dart';
import '../native_chat_chrome.dart';
import '../native_chat_text_field.dart';
import '../twitch_device_code_dialog.dart';
import '../twitch_poll_banner.dart';
import '../twitch_vote_banner.dart';
import 'channel_mod_chrome.dart';

/// Opens the poll sheet over [context] (the chat view). [controller]
/// replaces the app's (tests, widget shots).
Future<void> showTwitchPollSheet(
  BuildContext context, {
  TwitchPollController? controller,
}) => ModalHandler.showBaseBottomSheet<void>(
  context: context,
  height: BaseSheetHeight.tall,
  builder: (_) => TwitchPollSheet(controller: controller),
);

/// The own channel's polls: the running one (shares, End / Remove), or
/// the form for a new one - question, 2-5 choices, duration, extra votes
/// with Channel Points - checked against Twitch's limits as typed, with
/// the last result above it. A token without the stream tools scopes
/// gets the sign-in-again row; a channel that isn't Affiliate / Partner
/// an explanation and no form.
class TwitchPollSheet extends StatefulWidget {
  final TwitchPollController? controller;

  const TwitchPollSheet({super.key, this.controller});

  @override
  State<TwitchPollSheet> createState() => _TwitchPollSheetState();
}

class _TwitchPollSheetState extends State<TwitchPollSheet> {
  late final TwitchPollController _controller =
      this.widget.controller ?? GetIt.instance<TwitchPollController>();

  final TextEditingController _title = TextEditingController();
  final List<TextEditingController> _choices = [
    TextEditingController(),
    TextEditingController(),
  ];
  final TextEditingController _points = TextEditingController(
    text: '$kTwitchPollDefaultPointsPerVote',
  );
  int _duration = kTwitchPollDefaultSeconds;
  bool _channelPoints = false;

  @override
  void initState() {
    super.initState();
    this._controller.addListener(this._changed);

    /// The sheet's open re-reads (a poll started on twitch.tv meanwhile)
    this._controller.load();
  }

  void _changed() {
    if (this.mounted) this.setState(() {});
  }

  @override
  void dispose() {
    this._controller.removeListener(this._changed);
    this._title.dispose();
    for (final choice in this._choices) {
      choice.dispose();
    }
    this._points.dispose();
    super.dispose();
  }

  TwitchPollDraft get _draft => TwitchPollDraft(
    title: this._title.text,
    choices: [for (final choice in this._choices) choice.text],
    durationSeconds: this._duration,
    channelPoints: this._channelPoints,
    pointsPerVote: this._points.text,
  );

  void _edited() {
    this._controller.clearError();
    this.setState(() {});
  }

  Future<void> _start() async {
    FocusScope.of(this.context).unfocus();
    final ok = await this._controller.start(this._draft);
    if (ok && this.mounted) {
      this.setState(() {
        this._title.clear();
        for (final choice in this._choices) {
          choice.clear();
        }
      });
    }
  }

  Color _errorColor(BuildContext context) =>
      (Theme.of(context).extension<AppStatusColors>() ??
              AppStatusColors.standard)
          .destructive;

  @override
  Widget build(BuildContext context) => BaseSheetScaffold(
    header: Text('Poll', style: baseSheetTitleStyle(context)),
    body: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: this._body(context),
    ),
  );

  List<Widget> _body(BuildContext context) {
    final controller = this._controller;
    final access = controller.access;
    final note = twitchVoteAccessNote(access, 'polls');
    switch (access) {
      case TwitchVoteAccess.signedOut:
        return [ChannelModNote(note!)];
      case TwitchVoteAccess.missingScope:
        return [
          ChannelModNote(note!),
          ChannelModActionRow(
            key: const Key('twitch-poll-sign-in-again'),
            icon: CupertinoIcons.arrow_right_circle,
            label: 'Sign in again for polls',
            onTap: () => startTwitchLogin(context),
          ),
        ];
      case TwitchVoteAccess.checking:
        return const [
          Padding(
            padding: EdgeInsets.symmetric(vertical: AppSpacing.lg),
            child: Center(child: CupertinoActivityIndicator()),
          ),
        ];
      case TwitchVoteAccess.notEligible:
        return [ChannelModNote(note!)];
      case TwitchVoteAccess.ready:
        break;
    }
    final current = controller.current;
    final result = controller.result;
    return [
      if (controller.loadError != null) ...[
        ChannelModNote(
          'Couldn\'t check your channel for a running poll - '
          '${twitchVoteFailureText(controller.loadError!, 'poll')}',
        ),
        Align(
          alignment: Alignment.centerRight,
          child: ChannelModInlineButton(
            key: const Key('twitch-poll-retry'),
            label: controller.loading ? 'Checking…' : 'Try again',
            onTap: controller.loading ? null : controller.load,
          ),
        ),
      ],
      if (current != null) ...[
        const ChannelModSectionHeader('Running now'),
        Text(
          current.title,
          style: Theme.of(
            context,
          ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: AppSpacing.xs),
        TwitchPollDetails(controller: controller, poll: current),
        const ChannelModNote(
          'Viewers vote in your Twitch chat. A new poll can start once '
          'this one ends.',
        ),
      ] else ...[
        if (result != null) ...[
          const ChannelModSectionHeader('Last poll'),
          Text(
            result.title,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          TwitchPollDetails(controller: controller, poll: result),
        ],
        ...this._form(context),
      ],
    ];
  }

  Widget _counter(BuildContext context, String text, int max) {
    final length = twitchVoteTextLength(text.trim());
    final textColors =
        Theme.of(context).extension<AppTextColors>() ?? AppTextColors.standard;
    return Text(
      '$length / $max',
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
        color: length > max
            ? this._errorColor(context)
            : textColors.textTertiary,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }

  Widget _problem(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.xs),
    child: Text(
      text,
      style: Theme.of(
        context,
      ).textTheme.bodySmall?.copyWith(color: this._errorColor(context)),
    ),
  );

  List<Widget> _form(BuildContext context) {
    final controller = this._controller;
    final draft = this._draft;
    final busy = controller.busy;
    final accent = ChatType.Twitch.brandColor!;
    return [
      const ChannelModSectionHeader('Question'),
      NativeChatTextField(
        key: const Key('twitch-poll-title'),
        controller: this._title,
        enabled: !busy,
        hintText: 'What should we play next?',
        maxLines: 2,
        textInputAction: TextInputAction.next,
        applyOpticalOffset: false,
        focusBorderColor: accent,
        onChanged: (_) => this._edited(),
      ),
      Padding(
        padding: const EdgeInsets.only(top: AppSpacing.xs),
        child: Row(
          children: [
            Expanded(
              child: draft.titleProblem == null
                  ? const SizedBox.shrink()
                  : Text(
                      draft.titleProblem!,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: this._errorColor(context),
                      ),
                    ),
            ),
            this._counter(context, this._title.text, kTwitchPollTitleMax),
          ],
        ),
      ),
      const ChannelModSectionHeader('Choices'),
      for (var i = 0; i < this._choices.length; i++) ...[
        if (i > 0) const SizedBox(height: AppSpacing.xs),
        Row(
          children: [
            Expanded(
              child: NativeChatTextField(
                key: Key('twitch-poll-choice-field-$i'),
                controller: this._choices[i],
                enabled: !busy,
                hintText: 'Choice ${i + 1}',
                textInputAction: TextInputAction.next,
                applyOpticalOffset: false,
                focusBorderColor: accent,
                onChanged: (_) => this._edited(),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            this._counter(context, this._choices[i].text, kTwitchPollChoiceMax),
            if (draft.canRemoveChoice)
              Semantics(
                button: true,
                label: 'Remove choice ${i + 1}',
                child: Pressable(
                  key: Key('twitch-poll-choice-remove-$i'),
                  haptic: true,
                  onTap: busy
                      ? null
                      : () => this.setState(() {
                          this._choices.removeAt(i).dispose();
                          this._controller.clearError();
                        }),
                  child: const SizedBox(
                    width: kMinInteractiveDimensionCupertino,
                    height: kMinInteractiveDimensionCupertino,
                    child: Icon(CupertinoIcons.minus_circle, size: 18.0),
                  ),
                ),
              ),
          ],
        ),
        if (draft.choiceProblem(i) case final problem?)
          this._problem(context, problem),
      ],
      if (draft.canAddChoice)
        Row(
          children: [
            ChannelModInlineButton(
              key: const Key('twitch-poll-add-choice'),
              label: 'Add choice',
              onTap: busy
                  ? null
                  : () => this.setState(
                      () => this._choices.add(TextEditingController()),
                    ),
            ),
          ],
        ),
      const ChannelModSectionHeader('Duration'),
      Wrap(
        spacing: AppSpacing.xs,
        runSpacing: AppSpacing.xs,
        children: [
          for (final seconds in kTwitchPollDurations)
            TwitchVoteChip(
              key: Key('twitch-poll-duration-$seconds'),
              label: formatTwitchVoteSeconds(seconds),
              selected: seconds == this._duration,
              onTap: busy
                  ? null
                  : () => this.setState(() => this._duration = seconds),
            ),
        ],
      ),
      const ChannelModSectionHeader('Extra votes'),
      Row(
        children: [
          Expanded(
            child: Text(
              'Viewers can buy extra votes with Channel Points',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
          Switch.adaptive(
            key: const Key('twitch-poll-channel-points'),
            value: this._channelPoints,
            activeTrackColor: accent,
            onChanged: busy
                ? null
                : (on) => this.setState(() {
                    this._channelPoints = on;
                    this._controller.clearError();
                  }),
          ),
        ],
      ),
      if (this._channelPoints) ...[
        const SizedBox(height: AppSpacing.xs),
        Row(
          children: [
            Expanded(
              child: Text(
                'Points per extra vote',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            SizedBox(
              width: 120.0,
              child: NativeChatTextField(
                key: const Key('twitch-poll-points'),
                controller: this._points,
                enabled: !busy,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                applyOpticalOffset: false,
                focusBorderColor: accent,
                onChanged: (_) => this._edited(),
              ),
            ),
          ],
        ),
        if (draft.pointsProblem case final problem?)
          this._problem(context, problem),
      ],
      const SizedBox(height: AppSpacing.lg),
      TwitchVoteStartButton(
        key: const Key('twitch-poll-start'),
        label: 'Start poll',
        busy: busy,
        onTap: draft.isValid && controller.canStart ? this._start : null,
      ),
      if (controller.error case final error?)
        this._problem(context, twitchVoteFailureText(error, 'poll'))
      else if (draft.missing case final missing?)
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.xs),
          child: Text(
            missing,
            textAlign: TextAlign.end,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
    ];
  }
}

/// A selectable chip (durations, prediction windows).
class TwitchVoteChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  const TwitchVoteChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final accent = ChatType.Twitch.brandColor!;
    final textColors =
        Theme.of(context).extension<AppTextColors>() ?? AppTextColors.standard;
    return Semantics(
      button: true,
      selected: this.selected,
      child: Pressable(
        haptic: true,
        onTap: this.onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 36.0),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: this.selected ? 0.22 : 0.08),
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(
              color: accent.withValues(alpha: this.selected ? 1.0 : 0.35),
              width: this.selected ? 1.5 : 1.0,
            ),
          ),
          child: Center(
            widthFactor: 1.0,
            heightFactor: 1.0,
            child: Text(
              this.label,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: this.selected ? textColors.highlightText : null,
                fontWeight: this.selected ? FontWeight.w700 : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The accent pill that starts a vote; a spinner while it's out.
class TwitchVoteStartButton extends StatelessWidget {
  final String label;
  final bool busy;
  final VoidCallback? onTap;

  const TwitchVoteStartButton({
    super.key,
    required this.label,
    required this.busy,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final accent = ChatType.Twitch.brandColor!;
    final onAccent =
        ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
        ? Colors.white
        : Colors.black;
    return Align(
      alignment: Alignment.centerRight,
      child: Pressable(
        haptic: true,
        onTap: this.busy ? null : this.onTap,
        child: Opacity(
          opacity: this.onTap != null || this.busy ? 1.0 : 0.4,
          child: Container(
            constraints: const BoxConstraints(
              minWidth: 120.0,
              minHeight: kMinInteractiveDimensionCupertino,
            ),
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: accent,
              borderRadius: AppRadius.pill,
            ),
            child: this.busy
                ? CupertinoActivityIndicator(color: onAccent)
                : Text(
                    this.label,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: onAccent,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// "Poll…" in the channel mod sheet on the own Twitch channel: pops the
/// mod sheet and opens the poll sheet on [hostContext] (the chat view).
/// Names the running poll when there is one.
class TwitchPollEntryRow extends StatefulWidget {
  final BuildContext? hostContext;

  const TwitchPollEntryRow({super.key, required this.hostContext});

  @override
  State<TwitchPollEntryRow> createState() => _TwitchPollEntryRowState();
}

class _TwitchPollEntryRowState extends State<TwitchPollEntryRow> {
  TwitchPollController? get _controller =>
      GetIt.instance.isRegistered<TwitchPollController>()
      ? GetIt.instance<TwitchPollController>()
      : null;

  @override
  Widget build(BuildContext context) {
    final controller = this._controller;
    if (controller == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final current = controller.current;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const ChannelModSectionHeader('Polls'),
            ChannelModActionRow(
              key: const Key('twitch-poll-entry'),
              icon: CupertinoIcons.chart_bar_alt_fill,
              label: current == null
                  ? 'Poll…'
                  : 'Poll running: ${current.title}',
              onTap: () {
                final host = this.widget.hostContext ?? context;
                Navigator.of(context).pop();
                showTwitchPollSheet(host);
              },
            ),
          ],
        );
      },
    );
  }
}
