import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import '../../../../../../models/enums/chat_type.dart';
import '../../../../../../shared/design/design.dart';
import '../../../../../../types/classes/twitch/twitch_vote.dart';
import '../../../../../../utils/modal_handler.dart';
import '../../../../../../utils/stream_info/twitch_prediction_controller.dart';
import '../../../../../../utils/stream_info/twitch_prediction_draft.dart';
import '../../../../../../utils/stream_info/twitch_vote_controller.dart';
import '../../../../../../utils/twitch/twitch_prediction_service.dart';
import '../chat_type_brand.dart';
import '../native_chat_chrome.dart';
import '../native_chat_text_field.dart';
import '../twitch_device_code_dialog.dart';
import '../twitch_prediction_banner.dart';
import '../twitch_vote_banner.dart';
import 'channel_mod_chrome.dart';
import 'twitch_poll_sheet.dart' show TwitchVoteChip, TwitchVoteStartButton;

/// Opens the prediction sheet over [context] (the chat view).
/// [controller] replaces the app's (tests, widget shots).
Future<void> showTwitchPredictionSheet(
  BuildContext context, {
  TwitchPredictionController? controller,
}) => ModalHandler.showBaseBottomSheet<void>(
  context: context,
  height: BaseSheetHeight.tall,
  builder: (_) => TwitchPredictionSheet(controller: controller),
);

/// The own channel's Channel Points predictions: the running / locked one
/// (shares, Lock, Pick the winner, Cancel and refund), or the form for a
/// new one - question, 2-10 outcomes, how long viewers can predict -
/// checked against Twitch's limits as typed, with the last result above
/// it. Same access states as the poll sheet.
class TwitchPredictionSheet extends StatefulWidget {
  final TwitchPredictionController? controller;

  const TwitchPredictionSheet({super.key, this.controller});

  @override
  State<TwitchPredictionSheet> createState() => _TwitchPredictionSheetState();
}

class _TwitchPredictionSheetState extends State<TwitchPredictionSheet> {
  late final TwitchPredictionController _controller =
      this.widget.controller ?? GetIt.instance<TwitchPredictionController>();

  final TextEditingController _title = TextEditingController();
  final List<TextEditingController> _outcomes = [
    TextEditingController(),
    TextEditingController(),
  ];
  int _window = kTwitchPredictionDefaultSeconds;

  @override
  void initState() {
    super.initState();
    this._controller.addListener(this._changed);

    /// The sheet's open re-reads (one started on twitch.tv meanwhile) -
    /// after the frame: the controller notifies at once, and other
    /// listeners (the chat's banners, the closing mod sheet's rows) must
    /// not be marked dirty mid-build
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (this.mounted) this._controller.load();
    });
  }

  void _changed() {
    if (this.mounted) this.setState(() {});
  }

  /// The running view's clock (the controller doesn't notify on time)
  final TwitchVoteTicker _ticker = TwitchVoteTicker();

  void _tick() {
    if (!this.mounted) return;
    this._controller.checkOverdue();
    this.setState(() {});
  }

  @override
  void dispose() {
    this._ticker.dispose();
    this._controller.removeListener(this._changed);
    this._title.dispose();
    for (final outcome in this._outcomes) {
      outcome.dispose();
    }
    super.dispose();
  }

  TwitchPredictionDraft get _draft => TwitchPredictionDraft(
    title: this._title.text,
    outcomes: [for (final outcome in this._outcomes) outcome.text],
    windowSeconds: this._window,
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
        for (final outcome in this._outcomes) {
          outcome.clear();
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
    header: Text('Prediction', style: baseSheetTitleStyle(context)),
    body: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: this._body(context),
    ),
  );

  List<Widget> _body(BuildContext context) {
    final controller = this._controller;
    final access = controller.access;
    final note = twitchVoteAccessNote(access, 'predictions');
    switch (access) {
      case TwitchVoteAccess.signedOut:
      case TwitchVoteAccess.notEligible:
        return [ChannelModNote(note!)];
      case TwitchVoteAccess.missingScope:
        return [
          ChannelModNote(note!),
          ChannelModActionRow(
            key: const Key('twitch-prediction-sign-in-again'),
            icon: CupertinoIcons.arrow_right_circle,
            label: 'Sign in again for predictions',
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
      case TwitchVoteAccess.ready:
        break;
    }
    final current = controller.current;
    final result = controller.result;
    this._ticker.sync(active: current?.deadline != null, onTick: this._tick);
    Widget title(String text) => Text(
      text,
      style: Theme.of(
        context,
      ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
    );
    return [
      if (controller.loadError != null) ...[
        ChannelModNote(
          'Couldn\'t check your channel for a running prediction - '
          '${twitchVoteFailureText(controller.loadError!, 'prediction')}',
        ),
        Align(
          alignment: Alignment.centerRight,
          child: ChannelModInlineButton(
            key: const Key('twitch-prediction-retry'),
            label: controller.loading ? 'Checking…' : 'Try again',
            onTap: controller.loading ? null : controller.load,
          ),
        ),
      ],
      if (current != null) ...[
        const ChannelModSectionHeader('Running now'),
        title(current.title),
        const SizedBox(height: AppSpacing.xs),
        TwitchPredictionDetails(controller: controller, prediction: current),
        const ChannelModNote(
          'A new prediction can start once this one is resolved or '
          'cancelled.',
        ),
      ] else ...[
        if (result != null) ...[
          const ChannelModSectionHeader('Last prediction'),
          title(result.title),
          TwitchPredictionDetails(controller: controller, prediction: result),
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
        key: const Key('twitch-prediction-title'),
        controller: this._title,
        enabled: !busy,
        hintText: 'Will we beat the boss first try?',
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
            this._counter(context, this._title.text, kTwitchPredictionTitleMax),
          ],
        ),
      ),
      const ChannelModSectionHeader('Outcomes'),
      for (var i = 0; i < this._outcomes.length; i++) ...[
        if (i > 0) const SizedBox(height: AppSpacing.xs),
        Row(
          children: [
            if (this._outcomes.length == 2) ...[
              Container(
                width: 10.0,
                height: 10.0,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: i == 0 ? kTwitchPredictionBlue : kTwitchPredictionPink,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
            ],
            Expanded(
              child: NativeChatTextField(
                key: Key('twitch-prediction-outcome-field-$i'),
                controller: this._outcomes[i],
                enabled: !busy,
                hintText: i == 0
                    ? 'Yes'
                    : i == 1
                    ? 'No'
                    : 'Outcome ${i + 1}',
                textInputAction: TextInputAction.next,
                applyOpticalOffset: false,
                focusBorderColor: accent,
                onChanged: (_) => this._edited(),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            this._counter(
              context,
              this._outcomes[i].text,
              kTwitchPredictionOutcomeMax,
            ),
            if (draft.canRemoveOutcome)
              Semantics(
                button: true,
                label: 'Remove outcome ${i + 1}',
                child: Pressable(
                  key: Key('twitch-prediction-outcome-remove-$i'),
                  haptic: true,
                  onTap: busy
                      ? null
                      : () => this.setState(() {
                          this._outcomes.removeAt(i).dispose();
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
        if (draft.outcomeProblem(i) case final problem?)
          this._problem(context, problem),
      ],
      if (draft.canAddOutcome)
        Row(
          children: [
            ChannelModInlineButton(
              key: const Key('twitch-prediction-add-outcome'),
              label: 'Add outcome',
              onTap: busy
                  ? null
                  : () => this.setState(
                      () => this._outcomes.add(TextEditingController()),
                    ),
            ),
          ],
        ),
      const ChannelModSectionHeader('Open for predictions'),
      Wrap(
        spacing: AppSpacing.xs,
        runSpacing: AppSpacing.xs,
        children: [
          for (final seconds in kTwitchPredictionWindows)
            TwitchVoteChip(
              key: Key('twitch-prediction-window-$seconds'),
              label: formatTwitchVoteSeconds(seconds),
              selected: seconds == this._window,
              onTap: busy
                  ? null
                  : () => this.setState(() => this._window = seconds),
            ),
        ],
      ),
      const ChannelModNote(
        'Viewers bet Channel Points. After the window, pick the winner - '
        'or cancel to refund everyone.',
      ),
      const SizedBox(height: AppSpacing.md),
      Align(
        alignment: Alignment.centerRight,
        child: TwitchVoteStartButton(
          key: const Key('twitch-prediction-start'),
          label: 'Start prediction',
          busy: busy,
          onTap: draft.isValid && controller.canStart ? this._start : null,
        ),
      ),
      if (controller.error case final error?)
        this._problem(context, twitchVoteFailureText(error, 'prediction'))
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
