import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import '../../../../../../models/enums/chat_type.dart';
import '../../../../../../shared/design/design.dart';
import '../../../../../../shared/dialogs/confirmation.dart';
import '../../../../../../stores/views/youtube_chat.dart';
import '../../../../../../types/classes/youtube/youtube_chat_message.dart';
import '../../../../../../utils/chat_timeout_presets.dart';
import '../../../../../../utils/icons/jam_icons.dart';
import '../../../../../../utils/modal_handler.dart';
import '../native_chat_chrome.dart';
import 'mod_action_sheet.dart';
import 'chat_user_list_actions.dart';

/// Opens the YouTube mod action sheet for [message] — shown on long-press
/// when signed in (YouTube has no cheap "am I a mod" lookup; a 403 from a
/// non-mod surfaces via the failure snackbar, plan §7).
///
/// Failures surface as a snackbar hosted by [context] (the chat view's) —
/// the sheet route is already popped by then, so its own context can't
/// host it. Same idiom as [showModActionSheet].
/// Returns when the sheet is dismissed (so callers can clear selection
/// chrome on the target message).
/// Timeout replaces the actions as a sheet of its own
/// ([showChatSheetRun]) - the returned future waits for the last one.
/// [onMention] (the author has an `@handle` and the account may write
/// here) adds a Mention row; it runs after the sheet pops.
Future<void> showYouTubeModActionSheet(
  BuildContext context,
  YouTubeChatMessage message, {
  VoidCallback? onMention,
}) => showChatSheetRun<ModActionStep>(
  context,
  first: ModActionStep.root,
  open: (step) => ModalHandler.showBaseBottomSheet<ModActionStep>(
    context: context,
    height: BaseSheetHeight.standard,
    builder: (_) => YouTubeModActionSheet(
      message: message,
      step: step,
      hostContext: context,
      onMention: onMention,
      onCopy: () => copyMessageTextAndNotify(context, message.copyText),
      onFailure: (message) => ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message))),
    ),
  ),
);

/// Mod actions for one YouTube chat message: delete it, or timeout/ban its
/// author. "Timeout…" opens a preset step, a sheet of its own ([step]). Final actions (delete /
/// timeout duration / ban) ask for confirmation first. On failure the local
/// state is untouched and [onFailure] explains via snackbar.
class YouTubeModActionSheet extends StatefulWidget {
  final YouTubeChatMessage message;

  /// Failure snackbar hook — hosted by the caller's context (see
  /// [showYouTubeModActionSheet]).
  final void Function(String message) onFailure;

  /// Copies the message text and confirms via snackbar. Always available
  /// — offered to any signed-in user, same as the moderation rows.
  final VoidCallback onCopy;

  /// Puts `@handle ` into the chat input. YouTube's API has no replies,
  /// so this is a plain mention - labelled as one, no reply strip. Null
  /// hides the row (no handle in the payload, own message, can't write).
  final VoidCallback? onMention;

  final BuildContext? hostContext;

  /// The page this sheet shows - another one pops this sheet with it
  final ModActionStep step;

  const YouTubeModActionSheet({
    super.key,
    required this.message,
    required this.onFailure,
    required this.onCopy,
    this.onMention,
    this.hostContext,
    this.step = ModActionStep.root,
  });

  @override
  State<YouTubeModActionSheet> createState() => _YouTubeModActionSheetState();
}

class _YouTubeModActionSheetState extends State<YouTubeModActionSheet> {
  bool get _timeoutStep => this.widget.step == ModActionStep.timeout;

  /// Hands [step] to [showChatSheetRun], which opens it in this sheet's
  /// place
  void _go(ModActionStep step) => Navigator.of(context).pop(step);

  /// Re-entrancy guard — a double-tap must not fire two API calls.
  bool _running = false;

  YouTubeChatStore get _store => GetIt.instance<YouTubeChatStore>();

  Future<void> _run(Future<bool> Function() action, String failureText) async {
    if (this._running) return;
    this.setState(() => this._running = true);
    final ok = await action();
    if (!this.mounted) return;
    Navigator.of(context).pop();
    if (!ok) {
      this.widget.onFailure(
        this._store.moderationForbidden
            ? chatNotModeratorText('YouTube')
            : this._store.moderationError ?? failureText,
      );
    }
  }

  /// Confirm before an API call — cancel leaves the sheet open.
  void _confirmThenRun({
    required String title,
    required String body,
    required String okText,
    required Future<bool> Function() action,
    required String failureText,
    bool destructive = true,
  }) {
    if (this._running) return;
    ModalHandler.showBaseDialog(
      context: context,
      dialogWidget: ConfirmationDialog(
        title: title,
        body: body,
        okText: okText,
        noText: 'Cancel',
        isYesDestructive: destructive,
        onOk: (_) {
          this._run(action, failureText);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final name = this.widget.message.authorName ?? 'this user';
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.lg,
        AppSpacing.lg,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          baseSheetDragHandle(context),
          this._titleRow(context, name),
          const SizedBox(height: AppSpacing.sm),

          /// The rest of the sheet's height (the sheet body is capped at
          /// 72 %), not half the screen: with Shoutout the Twitch list no
          /// longer fit half a 667 pt phone and Ban sat below the cut
          Flexible(
            child: SingleChildScrollView(
              child: this._timeoutStep
                  ? this._buildTimeoutPresets(context)
                  : this._buildRootActions(context),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTimeoutPresets(BuildContext context) {
    final name = this.widget.message.authorName ?? 'this user';
    final presets = chatTimeoutPresetsFor(
      ChatType.YouTube,
      readChatTimeoutPresets(),
    );
    if (presets.isEmpty) {
      return const ChatTimeoutPresetsNone(ChatType.YouTube);
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final seconds in presets)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: this._actionRow(
              context,
              icon: CupertinoIcons.timer,
              label: formatChatTimeoutDuration(seconds),
              onTap: () => this._confirmThenRun(
                title: 'Timeout $name?',
                body:
                    'Timeout $name for ${formatChatTimeoutDuration(seconds)}? '
                    'They can\'t chat until it expires.',
                okText: 'Timeout',
                action: () => this._store.banUser(
                  this.widget.message.authorChannelId ?? '',
                  durationSeconds: seconds,
                ),
                failureText: 'Could not time out the user',
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildRootActions(BuildContext context) {
    final name = this.widget.message.authorName ?? 'this user';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (this.widget.message.copyText.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: chatActionRowCard(
              context,
              icon: JamIcons.clipboard,
              label: 'Copy message',
              onTap: () {
                Navigator.of(context).pop();
                this.widget.onCopy();
              },
            ),
          ),
        if (this.widget.onMention case final mention?)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: chatActionRowCard(
              context,
              icon: CupertinoIcons.at,
              label: 'Mention ${this.widget.message.mentionHandle ?? name}',
              onTap: this._running
                  ? null
                  : () {
                      Navigator.of(context).pop();
                      mention();
                    },
            ),
          ),
        if (this.widget.hostContext case final host?
            when this.widget.message.authorName != null)
          ChatUserListActions(
            userName: this.widget.message.authorName!,
            hostContext: host,
          ),
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.xs),
          child: this._actionRow(
            context,
            icon: CupertinoIcons.trash,
            label: 'Delete message',
            onTap: () => this._confirmThenRun(
              title: 'Delete message?',
              body:
                  'Remove this message from $name in chat? '
                  'This can\'t be undone.',
              okText: 'Delete',
              action: () => this._store.deleteMessage(this.widget.message.id),
              failureText: 'Could not delete the message',
            ),
          ),
        ),

        /// Own channel only (moderator management is owner-only):
        /// promote the author — skipped for the owner and existing mods.
        if (this._store.isViewingOwnChannel &&
            !this.widget.message.isOwner &&
            !this.widget.message.isModerator &&
            this.widget.message.authorChannelId != null)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: this._actionRow(
              context,
              icon: CupertinoIcons.shield_lefthalf_fill,
              label: 'Make moderator',
              onTap: () => this._confirmThenRun(
                title: 'Make $name a moderator?',
                body: '$name can delete messages and ban people in your chat.',
                okText: 'Make moderator',
                destructive: false,
                action: () => this._store.addModerator(
                  this.widget.message.authorChannelId!,
                ),
                failureText: 'Could not add the moderator',
              ),
            ),
          ),

        /// Author-less rows (no channel id) have no one to time out or ban
        if (this.widget.message.authorChannelId != null) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: this._actionRow(
              context,
              icon: CupertinoIcons.timer,
              label: 'Timeout…',
              onTap: () => this._go(ModActionStep.timeout),
            ),
          ),
          this._actionRow(
            context,
            icon: CupertinoIcons.hand_raised,
            label: 'Ban',
            destructive: true,
            onTap: () => this._confirmThenRun(
              title: 'Ban $name?',
              body:
                  'Ban $name from this live chat? They won\'t be '
                  'able to chat until unbanned.',
              okText: 'Ban',
              action: () => this._store.banUser(
                this.widget.message.authorChannelId ?? '',
              ),
              failureText: 'Could not ban the user',
            ),
          ),
        ],
      ],
    );
  }

  /// Same header idiom as the Twitch mod sheet: chevron left of the title
  /// on the timeout step.
  Widget _titleRow(BuildContext context, String authorName) {
    final title = this._timeoutStep
        ? 'Timeout $authorName'
        : 'Moderate $authorName';
    if (!this._timeoutStep) {
      return Text(title, style: baseSheetTitleStyle(context));
    }
    return BaseSheetBackTitle(
      title: title,
      onBack: this._running ? null : () => this._go(ModActionStep.root),
    );
  }

  Widget _actionRow(
    BuildContext context, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool destructive = false,
  }) => chatActionRowCard(
    context,
    icon: icon,
    label: label,
    destructive: destructive,
    onTap: this._running ? null : onTap,
  );
}
