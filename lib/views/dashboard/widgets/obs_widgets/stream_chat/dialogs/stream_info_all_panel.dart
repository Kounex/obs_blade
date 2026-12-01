import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../../../../../models/enums/chat_type.dart';
import '../../../../../../shared/design/design.dart';
import '../../../../../../types/classes/chat/stream_info.dart';
import '../../../../../../utils/stream_info/stream_info_controller.dart';
import '../../../../../../utils/stream_info/stream_title_all.dart';
import '../../../../../../utils/styling_helper.dart';
import '../native_chat_text_field.dart';
import '../native_combined_chat_view.dart' show CombinedPlatformBadge;
import 'channel_mod_chrome.dart';
import 'stream_info_panel.dart' show StreamInfoSaveButton;
import 'stream_title_picker.dart';

/// The stream info sheet's "All" tab (several platforms): one title
/// field with the recent / starred titles, the platforms' own titles when
/// they differ (tap = fill), a row per platform saying whether it takes
/// the title (or why not - a tap opens its tab, where the fix is), Save
/// and a result line per platform. State in [controller].
class StreamInfoAllPanel extends StatefulWidget {
  final StreamTitleAllController controller;

  /// Switches the sheet to [platform]'s tab
  final ValueChanged<ChatType> onOpenTab;

  const StreamInfoAllPanel({
    super.key,
    required this.controller,
    required this.onOpenTab,
  });

  @override
  State<StreamInfoAllPanel> createState() => _StreamInfoAllPanelState();
}

class _StreamInfoAllPanelState extends State<StreamInfoAllPanel> {
  final TextEditingController _title = TextEditingController();

  StreamTitleAllController get _all => this.widget.controller;

  @override
  void initState() {
    super.initState();
    this._all.addListener(this._onController);
    this._syncField();
  }

  @override
  void didUpdateWidget(StreamInfoAllPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != this.widget.controller) {
      oldWidget.controller.removeListener(this._onController);
      this.widget.controller.addListener(this._onController);
      this._syncField();
    }
  }

  /// The field follows the draft: typing makes them equal, a prefill
  /// (loads landing while untouched), a pick or a save refills it
  void _syncField() {
    if (this._title.text != this._all.titleDraft) {
      this._title.text = this._all.titleDraft;
    }
  }

  void _onController() {
    this._syncField();
    if (this.mounted) this.setState(() {});
  }

  @override
  void dispose() {
    this._all.removeListener(this._onController);
    this._title.dispose();
    super.dispose();
  }

  void _save() {
    FocusScope.of(this.context).unfocus();
    this._all.save();
  }

  Color _errorColor(BuildContext context) =>
      (Theme.of(context).extension<AppStatusColors>() ??
              AppStatusColors.standard)
          .destructive;

  @override
  Widget build(BuildContext context) {
    final all = this._all;
    final theme = Theme.of(context);
    final textColors =
        theme.extension<AppTextColors>() ?? AppTextColors.standard;
    final draft = all.titleDraft;
    final max = all.titleMaxLength;
    final length = draft.trim().length;

    /// "Can't be empty" only once the field was touched (an untouched
    /// empty field is the different-titles prefill)
    final problem = all.touched || draft.isNotEmpty ? all.titleProblem : null;

    /// Each platform's title, to start from - while the field is the
    /// prefill (untouched) or empty
    final differing = !all.touched || draft.trim().isEmpty
        ? all.differingTitles
        : const <(ChatType, String)>[];
    final results = all.results;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ChannelModNote(
          'The same title on every platform below. Category, tags and the '
          'rest are on each platform\'s tab.',
        ),
        StreamTitlePicker(
          current: draft,
          problemOf: all.titleProblemFor,
          onPick: all.saving ? null : all.setTitle,
          history: all.titleHistory,
          field: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              NativeChatTextField(
                key: const Key('stream-info-all-title'),
                controller: this._title,
                enabled: !all.saving,
                minLines: 1,
                maxLines: 3,
                hintText: differing.isEmpty
                    ? 'Stream title'
                    : 'One title for every platform',
                textInputAction: TextInputAction.done,
                applyOpticalOffset: false,
                onChanged: all.setTitle,
              ),
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: problem != null
                          ? Text(
                              problem,
                              key: const Key('stream-info-all-problem'),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: this._errorColor(context),
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                    if (max != null) ...[
                      const SizedBox(width: AppSpacing.sm),
                      Text(
                        '$length / $max',
                        key: const Key('stream-info-all-count'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: length > max
                              ? this._errorColor(context)
                              : textColors.textTertiary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        if (differing.isNotEmpty) ...[
          const ChannelModSectionHeader('Current titles'),
          const ChannelModNote(
            'Your platforms have different titles - tap one to start '
            'from it.',
          ),
          for (final (platform, title) in differing)
            this._currentTitleRow(context, platform, title),
        ],
        const ChannelModSectionHeader('Platforms'),
        for (final target in all.targets) this._targetRow(context, target),
        const SizedBox(height: AppSpacing.lg),
        Row(
          children: [
            const Spacer(),
            StreamInfoSaveButton(
              key: const Key('stream-info-all-save'),
              accent: theme.colorScheme.secondary,
              saving: all.saving,
              onTap: all.canSave ? this._save : null,
            ),
          ],
        ),
        if (results != null)
          for (final MapEntry(key: platform, value: error) in results.entries)
            this._resultLine(context, platform, error),
      ],
    );
  }

  /// A platform's own title - a tap puts it in the field
  Widget _currentTitleRow(
    BuildContext context,
    ChatType platform,
    String title,
  ) {
    final theme = Theme.of(context);
    final enabled = !this._all.saving;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Semantics(
        button: true,
        enabled: enabled,
        label: '${platform.text}: $title',
        hint: 'Puts this title in the field',
        excludeSemantics: true,
        child: Pressable(
          key: Key('stream-info-all-current-${platform.name}'),
          haptic: true,
          onTap: enabled ? () => this._all.setTitle(title) : null,
          child: Container(
            constraints: const BoxConstraints(
              minHeight: kMinInteractiveDimensionCupertino,
            ),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm,
            ),
            decoration: BoxDecoration(
              color: StylingHelper.lightenDarkenColor(theme.cardColor),
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(
                color: theme.dividerColor.withValues(alpha: 0.4),
                width: 0.0,
              ),
            ),
            child: Row(
              children: [
                CombinedPlatformBadge(platform: platform),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// One platform: takes the title (will change / has it), busy, or
  /// can't with the reason - a tap on that opens its tab
  Widget _targetRow(BuildContext context, StreamTitleTarget target) {
    final theme = Theme.of(context);
    final textColors =
        theme.extension<AppTextColors>() ?? AppTextColors.standard;
    final statusColors =
        theme.extension<AppStatusColors>() ?? AppStatusColors.standard;
    final all = this._all;
    final draft = all.titleDraft.trim();
    final valid = all.titleProblem == null;
    final (
      String status,
      IconData? icon,
      Color? color,
    ) = switch (target.state) {
      StreamTitleTargetState.ready when target.title == draft => (
        'Has this title',
        CupertinoIcons.checkmark_alt,
        textColors.textTertiary,
      ),
      StreamTitleTargetState.ready when valid => (
        'Will be saved',
        CupertinoIcons.arrow_up_circle_fill,
        statusColors.live,
      ),
      StreamTitleTargetState.ready => ('Ready', null, null),
      StreamTitleTargetState.busy => (target.reason ?? 'Loading…', null, null),
      StreamTitleTargetState.unavailable => (
        target.reason ?? 'Not available',
        CupertinoIcons.chevron_forward,
        textColors.textTertiary,
      ),
    };
    final unavailable = target.state == StreamTitleTargetState.unavailable;
    final row = Container(
      constraints: const BoxConstraints(
        minHeight: kMinInteractiveDimensionCupertino,
      ),
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Row(
        children: [
          Opacity(
            opacity: unavailable ? 0.5 : 1.0,
            child: CombinedPlatformBadge(platform: target.platform),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(target.platform.text, style: theme.textTheme.bodyMedium),
                Text(
                  status,
                  key: Key('stream-info-all-status-${target.platform.name}'),
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          if (target.state == StreamTitleTargetState.busy)
            const CupertinoActivityIndicator()
          else if (icon != null) ...[
            const SizedBox(width: AppSpacing.sm),
            Icon(icon, size: 18.0, color: color),
          ],
        ],
      ),
    );
    if (!unavailable) {
      return KeyedSubtree(
        key: Key('stream-info-all-row-${target.platform.name}'),
        child: row,
      );
    }
    return Semantics(
      button: true,
      hint: 'Opens the ${target.platform.text} tab',
      child: Pressable(
        key: Key('stream-info-all-row-${target.platform.name}'),
        haptic: true,
        onTap: () => this.widget.onOpenTab(target.platform),
        child: row,
      ),
    );
  }

  Widget _resultLine(
    BuildContext context,
    ChatType platform,
    StreamToolException? error,
  ) {
    final statusColors =
        Theme.of(context).extension<AppStatusColors>() ??
        AppStatusColors.standard;
    return Padding(
      key: Key('stream-info-all-result-${platform.name}'),
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            error == null
                ? CupertinoIcons.checkmark_circle_fill
                : CupertinoIcons.exclamationmark_circle_fill,
            size: 16.0,
            color: error == null ? statusColors.live : statusColors.destructive,
          ),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: Text(
              error == null
                  ? 'Saved on ${platform.text}'
                  : streamToolFailureText(platform, error),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}
