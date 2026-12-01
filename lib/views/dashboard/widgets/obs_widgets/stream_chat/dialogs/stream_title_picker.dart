import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../../../../../shared/design/design.dart';
import '../../../../../../shared/general/base/sheet.dart';
import '../../../../../../utils/stream_info/stream_title_history.dart';
import '../../../../../../utils/styling_helper.dart';
import 'channel_mod_chrome.dart';

/// A stream title section with the title history: the section header
/// ([label]) with a "Recent" button, then [field] (the title field and
/// whatever sits under it), then - while open - the starred titles and the
/// recent ones ([StreamTitleHistory]).
///
/// A tap on a row hands the title to [onPick] (fill the draft - nothing is
/// saved) and closes the list; each row stars / unstars, a recent one can
/// be removed. A title [problemOf] refuses (over the platform's limit, a
/// character it doesn't take) is shown dimmed with that reason and can't
/// be picked; star and remove still work. A null [onPick] (read-only,
/// saving) leaves just the header and [field].
///
/// Opens inline under the field, like the category list: the sheet's
/// unsaved drafts stay on screen and nothing stacks a second sheet.
class StreamTitlePicker extends StatefulWidget {
  /// The title field and whatever belongs under it (counter, problem)
  final Widget field;

  /// The section header's text
  final String label;

  /// The title as typed - its row is marked
  final String? current;

  /// Why a title can't be used here (trimmed), null when it can
  final String? Function(String title) problemOf;

  final ValueChanged<String>? onPick;

  /// Star color (the platform's brand color; the highlight color when null)
  final Color? accent;

  /// The history to show and change (the settings box's when null)
  final StreamTitleHistory? history;

  const StreamTitlePicker({
    super.key,
    required this.field,
    required this.problemOf,
    required this.onPick,
    this.label = 'Title',
    this.current,
    this.accent,
    this.history,
  });

  @override
  State<StreamTitlePicker> createState() => _StreamTitlePickerState();
}

class _StreamTitlePickerState extends State<StreamTitlePicker> {
  bool _open = false;

  /// The last star tap was refused (the starred list is full)
  bool _starRefused = false;

  late final StreamTitleHistory _ownHistory = StreamTitleHistory();

  StreamTitleHistory get _history => this.widget.history ?? this._ownHistory;

  bool get _isOpen => this._open && this.widget.onPick != null;

  void _toggle() {
    FocusScope.of(this.context).unfocus();
    this.setState(() {
      this._open = !this._open;
      this._starRefused = false;
    });
  }

  void _pick(String title) {
    this.widget.onPick?.call(title);
    this.setState(() {
      this._open = false;
      this._starRefused = false;
    });
  }

  Future<void> _toggleStar(String title, {required bool starred}) async {
    if (starred) {
      await this._history.unstar(title);
      if (this.mounted) this.setState(() => this._starRefused = false);
      return;
    }
    final ok = await this._history.star(title);
    if (this.mounted) this.setState(() => this._starRefused = !ok);
  }

  Future<void> _remove(String title) async {
    await this._history.removeRecent(title);
    if (this.mounted) this.setState(() => this._starRefused = false);
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      this._header(context),
      this.widget.field,
      if (this._isOpen)
        ListenableBuilder(
          listenable: this._history.changes,
          builder: (context, _) => Column(
            key: const Key('stream-title-list'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: this._list(context, this._history.read()),
          ),
        ),
    ],
  );

  Widget _header(BuildContext context) {
    final text = Text(this.widget.label, style: baseSheetSectionStyle(context));
    if (this.widget.onPick == null) {
      return Padding(
        padding: const EdgeInsets.only(
          top: AppSpacing.lg,
          bottom: AppSpacing.xs,
        ),
        child: text,
      );
    }
    final open = this._isOpen;
    final color =
        (Theme.of(context).extension<AppTextColors>() ?? AppTextColors.standard)
            .highlightText;

    /// The button is 44 pt tall; the header keeps the plain one's spacing
    /// around the text
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Row(
        children: [
          Expanded(child: text),
          Semantics(
            button: true,
            expanded: open,
            label: 'Recent and starred titles',
            excludeSemantics: true,
            child: Pressable(
              key: const Key('stream-title-picker-toggle'),
              haptic: true,
              onTap: this._toggle,
              child: Container(
                constraints: const BoxConstraints(
                  minHeight: kMinInteractiveDimensionCupertino,
                ),
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(CupertinoIcons.clock, size: 16.0, color: color),
                    const SizedBox(width: AppSpacing.xs),
                    Text(
                      'Recent',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: color,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 2.0),
                    Icon(
                      open
                          ? CupertinoIcons.chevron_up
                          : CupertinoIcons.chevron_down,
                      size: 14.0,
                      color: color,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _list(BuildContext context, StreamTitles titles) {
    final recent = titles.recentUnstarred;
    if (titles.starred.isEmpty && recent.isEmpty) {
      return const [
        ChannelModNote(
          'No titles yet - every title you save shows up here (the last '
          '$kStreamTitleRecentMax). Star one to keep it.',
        ),
      ];
    }
    return [
      if (this._starRefused)
        const ChannelModNote(
          'Up to $kStreamTitleStarredMax starred titles - unstar one to '
          'star another.',
        ),
      if (titles.starred.isNotEmpty) ...[
        this._subheader(context, 'Starred'),
        for (final (i, title) in titles.starred.indexed)
          this._row(
            context,
            key: Key('stream-title-starred-$i'),
            title: title,
            starred: true,
            removable: false,
          ),
      ],
      if (recent.isNotEmpty) ...[
        this._subheader(context, 'Recent'),
        for (final (i, title) in recent.indexed)
          this._row(
            context,
            key: Key('stream-title-recent-$i'),
            title: title,
            starred: false,
            removable: true,
          ),
      ],
    ];
  }

  Widget _subheader(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.sm, bottom: 2.0),
    child: Text(
      text,
      style: Theme.of(
        context,
      ).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w700),
    ),
  );

  Widget _row(
    BuildContext context, {
    required Key key,
    required String title,
    required bool starred,
    required bool removable,
  }) {
    final theme = Theme.of(context);
    final problem = this.widget.problemOf(title);
    final current = title == this.widget.current?.trim();
    final textColors =
        theme.extension<AppTextColors>() ?? AppTextColors.standard;
    final accent = this.widget.accent ?? textColors.highlightText;
    return Padding(
      key: key,
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Container(
        constraints: const BoxConstraints(
          minHeight: kMinInteractiveDimensionCupertino,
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
            Expanded(
              child: Semantics(
                button: problem == null,
                enabled: problem == null,
                selected: current,
                child: Pressable(
                  key: const Key('stream-title-fill'),
                  haptic: true,
                  onTap: problem == null ? () => this._pick(title) : null,
                  child: Padding(
                    padding: const EdgeInsets.only(
                      left: AppSpacing.md,
                      top: AppSpacing.sm,
                      bottom: AppSpacing.sm,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Opacity(
                                opacity: problem == null ? 1.0 : 0.5,
                                child: Text(
                                  title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ),
                              if (problem != null)
                                Text(
                                  problem,
                                  key: const Key('stream-title-problem'),
                                  style: theme.textTheme.bodySmall,
                                ),
                            ],
                          ),
                        ),
                        if (current) ...[
                          const SizedBox(width: AppSpacing.xs),
                          Icon(
                            CupertinoIcons.checkmark_alt,
                            size: 16.0,
                            color: theme.textTheme.bodySmall?.color,
                            semanticLabel: 'In the field now',
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
            this._iconButton(
              key: const Key('stream-title-star'),
              icon: starred ? CupertinoIcons.star_fill : CupertinoIcons.star,
              color: starred ? accent : theme.textTheme.bodySmall?.color,
              label: starred ? 'Unstar' : 'Star',
              onTap: () => this._toggleStar(title, starred: starred),
            ),
            if (removable)
              this._iconButton(
                key: const Key('stream-title-remove'),
                icon: CupertinoIcons.xmark,
                color: theme.textTheme.bodySmall?.color,
                label: 'Remove from recent titles',
                onTap: () => this._remove(title),
              )
            else
              const SizedBox(width: AppSpacing.xs),
          ],
        ),
      ),
    );
  }

  Widget _iconButton({
    required Key key,
    required IconData icon,
    required Color? color,
    required String label,
    required VoidCallback onTap,
  }) => Semantics(
    button: true,
    label: label,
    excludeSemantics: true,
    child: Pressable(
      key: key,
      haptic: true,
      onTap: onTap,
      child: SizedBox(
        width: 40.0,
        height: kMinInteractiveDimensionCupertino,
        child: Icon(icon, size: 18.0, color: color),
      ),
    ),
  );
}
