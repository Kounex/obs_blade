import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../../shared/design/design.dart';
import '../../../../../shared/general/hive_builder.dart';
import '../../../../../types/enums/hive_keys.dart';
import '../../../../../types/enums/settings_keys.dart';
import '../../../../../utils/chat_timeout_presets.dart';
import '../../../../../utils/styling_helper.dart';
import 'dialogs/channel_mod_chrome.dart';
import 'native_chat_text_field.dart';

/// Body of native chat options → Timeout presets: the saved list (drag
/// to reorder, remove; the last one stays), then "Add a duration" (amount
/// + unit, the label it will get and where it won't show as you type).
/// Every native mod sheet reads the same list ([readChatTimeoutPresets]);
/// a row a platform can't send says so ("Not on Kick (whole minutes
/// only)"). Reset lives in the page header (it deletes the key).
class TimeoutPresetsEditor extends StatefulWidget {
  const TimeoutPresetsEditor({super.key});

  @override
  State<TimeoutPresetsEditor> createState() => _TimeoutPresetsEditorState();
}

class _TimeoutPresetsEditorState extends State<TimeoutPresetsEditor> {
  final TextEditingController _amount = TextEditingController();
  ChatTimeoutUnit _unit = ChatTimeoutUnit.minutes;

  /// Shown after a tapped Add was refused; typing clears it
  String? _error;

  @override
  void dispose() {
    this._amount.dispose();
    super.dispose();
  }

  int? get _typedSeconds {
    final amount = int.tryParse(this._amount.text.trim());
    if (amount == null || amount < 1) return null;

    /// Big enough to be over every limit, small enough not to overflow
    return amount > kChatTimeoutPresetMaxSeconds
        ? kChatTimeoutPresetMaxSeconds + 1
        : amount * this._unit.size;
  }

  void _add(List<int> presets) {
    final seconds = this._typedSeconds;
    final error = chatTimeoutPresetAddError(seconds, presets);
    if (error != null) {
      this.setState(() => this._error = error);
      return;
    }
    writeChatTimeoutPresets([...presets, seconds!]);
    this._amount.clear();
    this.setState(() => this._error = null);
  }

  @override
  Widget build(BuildContext context) {
    return HiveBuilder<dynamic>(
      hiveKey: HiveKeys.Settings,
      rebuildKeys: const [SettingsKeys.ChatTimeoutPresets],
      builder: (context, _, _) {
        final presets = readChatTimeoutPresets();
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            this._list(context, presets),
            const ChannelModSectionHeader('Add a duration'),
            this._addRow(context, presets),
            const SizedBox(height: AppSpacing.sm),
            SizedBox(
              width: double.infinity,
              child: CupertinoSlidingSegmentedControl<ChatTimeoutUnit>(
                key: const Key('timeout-presets-unit'),
                groupValue: this._unit,
                children: {
                  for (final unit in ChatTimeoutUnit.values)
                    unit: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: AppSpacing.xs,
                      ),
                      child: Text(
                        unit.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                },
                onValueChanged: (unit) {
                  if (unit == null) return;
                  this.setState(() {
                    this._unit = unit;
                    this._error = null;
                  });
                },
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            this._addStatus(context),
            const SizedBox(height: AppSpacing.md),
            Text(
              'YouTube: each timeout uses 200 units of your API key\'s '
              'daily quota (10,000 by default), the same as a ban.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        );
      },
    );
  }

  Widget _list(BuildContext context, List<int> presets) => ReorderableListView(
    shrinkWrap: true,
    physics: const NeverScrollableScrollPhysics(),
    buildDefaultDragHandles: false,
    onReorderItem: (from, to) =>
        writeChatTimeoutPresets(reorderChatTimeoutPresets(presets, from, to)),
    children: [
      for (final (index, seconds) in presets.indexed)
        Padding(
          key: ValueKey('timeout-preset-$seconds'),
          padding: const EdgeInsets.only(bottom: AppSpacing.xs),
          child: _PresetRow(
            index: index,
            seconds: seconds,
            onRemove: presets.length > 1
                ? () => writeChatTimeoutPresets([
                    for (final other in presets)
                      if (other != seconds) other,
                  ])
                : null,
          ),
        ),
    ],
  );

  Widget _addRow(BuildContext context, List<int> presets) {
    final accent =
        Theme.of(context).cupertinoOverrideTheme?.primaryColor ??
        Theme.of(context).colorScheme.primary;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: NativeChatTextField(
            fieldKey: const Key('timeout-presets-amount'),
            controller: this._amount,
            hintText: 'Amount, e.g. 15',
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(7),
            ],
            textInputAction: TextInputAction.done,
            onChanged: (_) => this.setState(() => this._error = null),
            onSubmitted: (_) => this._add(presets),
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Pressable(
          haptic: true,
          onTap: () => this._add(presets),
          child: Container(
            constraints: const BoxConstraints(
              minWidth: kMinInteractiveDimensionCupertino,
              minHeight: kMinInteractiveDimensionCupertino,
            ),
            alignment: Alignment.bottomCenter,
            child: Container(
              height: kNativeChatDockControlSize,
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
              decoration: BoxDecoration(
                color: accent,
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              alignment: Alignment.center,
              child: Text(
                'Add',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// The refused Add's reason, else what the typed amount becomes and
  /// where it won't show - the user sees "Not on Kick" before adding
  Widget _addStatus(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    if (this._error case final error?) {
      return Text(
        error,
        style: style?.copyWith(
          color:
              (Theme.of(context).extension<AppStatusColors>() ??
                      AppStatusColors.standard)
                  .destructive,
        ),
      );
    }
    final seconds = this._typedSeconds;
    if (seconds == null || seconds > kChatTimeoutPresetMaxSeconds) {
      return Text(
        'From 1 second to 2 weeks. Kick takes whole minutes up to 1 week; '
        'YouTube shows up to 24 hours here.',
        style: style,
      );
    }
    final hint = chatTimeoutPresetHint(seconds);
    return Text(
      'Adds "${formatChatTimeoutDuration(seconds)}"'
      '${hint == null ? '' : ' - ${hint[0].toLowerCase()}${hint.substring(1)}'}',
      style: style,
    );
  }
}

/// One saved preset: drag handle, label, where it's hidden, remove
class _PresetRow extends StatelessWidget {
  final int index;
  final int seconds;

  /// Null when it's the last preset (the sheets never go empty)
  final VoidCallback? onRemove;

  const _PresetRow({
    required this.index,
    required this.seconds,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final textColors =
        Theme.of(context).extension<AppTextColors>() ?? AppTextColors.standard;
    final label = formatChatTimeoutDuration(this.seconds);
    final hint = chatTimeoutPresetHint(this.seconds);
    return Container(
      constraints: const BoxConstraints(
        minHeight: kMinInteractiveDimensionCupertino,
      ),
      decoration: BoxDecoration(
        color: StylingHelper.lightenDarkenColor(Theme.of(context).cardColor),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(
          color: Theme.of(context).dividerColor.withValues(alpha: 0.4),
          width: 0.0,
        ),
      ),
      child: Row(
        children: [
          ReorderableDragStartListener(
            index: this.index,
            child: Semantics(
              label: 'Reorder $label',
              child: SizedBox(
                width: kMinInteractiveDimensionCupertino,
                height: kMinInteractiveDimensionCupertino,
                child: Icon(
                  CupertinoIcons.line_horizontal_3,
                  size: 18.0,
                  color: textColors.textTertiary,
                ),
              ),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(label, style: Theme.of(context).textTheme.bodyMedium),
                  if (hint != null)
                    Text(hint, style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
          ),
          Tooltip(
            message: 'Remove $label',
            child: Pressable(
              haptic: true,
              onTap: this.onRemove,
              child: SizedBox(
                width: kMinInteractiveDimensionCupertino,
                height: kMinInteractiveDimensionCupertino,
                child: Icon(
                  CupertinoIcons.minus_circle,
                  size: 20.0,
                  color: this.onRemove == null
                      ? textColors.textTertiary.withValues(alpha: 0.4)
                      : (Theme.of(context).extension<AppStatusColors>() ??
                                AppStatusColors.standard)
                            .destructive,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
