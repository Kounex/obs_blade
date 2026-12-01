import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../../../../../shared/design/design.dart';
import '../../../../../../types/classes/chat/stream_info.dart';
import '../native_chat_text_field.dart';
import 'channel_mod_chrome.dart';

/// A stream's tags as chips (tap one to remove it) with an add field
/// under them. Checks each tag against the platform's [rules] before it
/// joins the list and says why one is refused, and shows the count (a
/// platform's maximum) or what's left of a length budget (YouTube's 500
/// characters, the typed tag included); the list itself goes out
/// through [onChanged] - the owner keeps it. Plain values in, so any
/// stream info panel (one platform or several) can use it.
class StreamTagsEditor extends StatefulWidget {
  final List<String> tags;
  final StreamTagRules rules;

  /// Null shows the tags read-only (no remove, no add field)
  final ValueChanged<List<String>>? onChanged;

  /// False greys everything out (a save is out)
  final bool enabled;

  /// A line under the field (e.g. "Kick didn't send your tags")
  final String? note;

  /// The platform's color for the chips
  final Color? accent;

  /// The add field's text as typed (the owner's Save can offer to take a
  /// typed tag along)
  final ValueChanged<String>? onInputChanged;

  const StreamTagsEditor({
    super.key,
    required this.tags,
    required this.rules,
    this.onChanged,
    this.onInputChanged,
    this.enabled = true,
    this.note,
    this.accent,
  });

  @override
  State<StreamTagsEditor> createState() => StreamTagsEditorState();
}

class StreamTagsEditorState extends State<StreamTagsEditor> {
  final TextEditingController _input = TextEditingController();

  /// Why the last tag typed wasn't added
  String? _problem;

  bool get _editable => this.widget.onChanged != null;

  bool get _full {
    final max = this.widget.rules.maxCount;
    return max != null && this.widget.tags.length >= max;
  }

  @override
  void dispose() {
    this._input.dispose();
    super.dispose();
  }

  /// What's left of the rules' length budget with the typed tag added;
  /// null without a budget
  int? get _budgetLeft {
    final max = this.widget.rules.maxTotal;
    final totalOf = this.widget.rules.totalOf;
    if (max == null || totalOf == null) return null;
    final typed = this._input.text.trim();
    return max - totalOf([...this.widget.tags, if (typed.isNotEmpty) typed]);
  }

  /// Adds what's typed in the field. True when there was nothing to add
  /// or it was added; false (with the reason shown) when the rules refuse
  /// it - the owner's Save calls this first so a typed tag isn't lost.
  bool commitPending() {
    if (!this._editable || this._input.text.trim().isEmpty) return true;
    return this._add();
  }

  /// Empties the add field (the owner's Discard)
  void clearInput() {
    if (this._input.text.isEmpty && this._problem == null) return;
    this._input.clear();
    this.setState(() => this._problem = null);
    this.widget.onInputChanged?.call('');
  }

  bool _add() {
    final text = this._input.text;
    final problem = this.widget.rules.problemAdding(text, this.widget.tags);
    if (problem != null) {
      this.setState(() => this._problem = problem);
      return false;
    }
    this._input.clear();
    this.setState(() => this._problem = null);
    this.widget.onInputChanged?.call('');
    this.widget.onChanged!([...this.widget.tags, text.trim()]);
    return true;
  }

  void _remove(String tag) {
    this.setState(() => this._problem = null);
    this.widget.onChanged!([
      for (final other in this.widget.tags)
        if (other != tag) other,
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textColors =
        theme.extension<AppTextColors>() ?? AppTextColors.standard;
    final destructive =
        (theme.extension<AppStatusColors>() ?? AppStatusColors.standard)
            .destructive;
    final accent = this.widget.accent ?? theme.colorScheme.secondary;
    final max = this.widget.rules.maxCount;
    final enabled = this.widget.enabled;
    final tags = this.widget.tags;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (tags.isEmpty && !this._editable)
          Text(
            'No tags',
            key: const Key('stream-tags-none'),
            style: theme.textTheme.bodySmall,
          )
        else if (tags.isNotEmpty)
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              for (final tag in tags)
                _TagChip(
                  key: Key('stream-tag-$tag'),
                  tag: tag,
                  accent: accent,
                  onRemove: this._editable && enabled
                      ? () => this._remove(tag)
                      : null,
                  removable: this._editable,
                ),
            ],
          ),
        if (this._editable) ...[
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Expanded(
                child: NativeChatTextField(
                  key: const Key('stream-tags-input'),
                  controller: this._input,
                  enabled: enabled && !this._full,
                  hintText: this._full
                      ? 'Remove a tag to add another'
                      : 'Add a tag',
                  textInputAction: TextInputAction.done,
                  applyOpticalOffset: false,
                  prefixIcon: const Icon(CupertinoIcons.tag, size: 16.0),
                  onChanged: (text) {
                    if (this._problem != null ||
                        this.widget.rules.maxTotal != null) {
                      this.setState(() => this._problem = null);
                    }
                    this.widget.onInputChanged?.call(text);
                  },
                  onSubmitted: (_) {
                    if (this._input.text.trim().isNotEmpty) this._add();
                  },
                ),
              ),
              ChannelModInlineButton(
                key: const Key('stream-tags-add'),
                label: 'Add',
                onTap: enabled && !this._full ? this._add : null,
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: this._problem != null
                      ? Text(
                          this._problem!,
                          key: const Key('stream-tags-problem'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: destructive,
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                if (max != null) ...[
                  const SizedBox(width: AppSpacing.sm),
                  Text(
                    '${tags.length} / $max',
                    key: const Key('stream-tags-count'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tags.length > max
                          ? destructive
                          : textColors.textTertiary,
                    ),
                  ),
                ],
                if (this._budgetLeft case final left?) ...[
                  const SizedBox(width: AppSpacing.sm),
                  Text(
                    left >= 0
                        ? '$left ${left == 1 ? 'character' : 'characters'} left'
                        : '${-left} ${left == -1 ? 'character' : 'characters'} '
                              'over',
                    key: const Key('stream-tags-budget'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: left < 0 ? destructive : textColors.textTertiary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
        if (this.widget.note case final note?) ChannelModNote(note),
      ],
    );
  }
}

/// One tag; with [removable] it carries an x and a tap removes it.
class _TagChip extends StatelessWidget {
  final String tag;
  final Color accent;
  final VoidCallback? onRemove;
  final bool removable;

  const _TagChip({
    super.key,
    required this.tag,
    required this.accent,
    required this.onRemove,
    required this.removable,
  });

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    final chip = Container(
      constraints: const BoxConstraints(minHeight: 32.0),
      padding: EdgeInsets.only(
        left: AppSpacing.sm,
        right: this.removable ? AppSpacing.xs : AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: this.accent.withValues(alpha: 0.12),
        borderRadius: AppRadius.pill,
        border: Border.all(color: this.accent.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              this.tag,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          if (this.removable) ...[
            const SizedBox(width: 2.0),
            Icon(
              CupertinoIcons.xmark_circle_fill,
              size: 16.0,
              color: style?.color?.withValues(alpha: 0.6),
            ),
          ],
        ],
      ),
    );
    if (!this.removable) return chip;
    return Semantics(
      button: true,
      label: 'Remove tag ${this.tag}',
      excludeSemantics: true,
      child: Pressable(
        haptic: true,
        onTap: this.onRemove,
        child: Opacity(opacity: this.onRemove == null ? 0.5 : 1.0, child: chip),
      ),
    );
  }
}
