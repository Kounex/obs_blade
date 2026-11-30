import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';

import '../../../../../../models/enums/chat_type.dart';
import '../../../../../../shared/design/design.dart';
import '../../../../../../shared/dialogs/confirmation.dart';
import '../../../../../../stores/views/twitch_chat.dart';
import '../../../../../../types/classes/twitch/eventsub/channel_chat_message.dart';
import '../../../../../../utils/chat_timeout_presets.dart';
import '../../../../../../utils/icons/jam_icons.dart';
import '../../../../../../utils/modal_handler.dart';
import '../../../../../../utils/styling_helper.dart';
import '../chat_type_brand.dart';
import '../native_chat_chrome.dart';
import '../native_chat_text_field.dart';
import '../twitch_device_code_dialog.dart';
import 'chat_user_list_actions.dart';
import 'twitch_shoutout_row.dart';

/// Opens the mod action sheet for [event] (multi-chat) — shown when a live
/// message is tapped in a channel the user moderates
/// (`TwitchChatStore.canModerateSelectedChannel` gates the tap target).
///
/// [onReply] (when the account may write chat) adds a non-destructive
/// Reply row above the moderation actions.
///
/// Failures surface as a snackbar hosted by [context] (the chat view's) —
/// the sheet route is already popped by then, so its own context can't
/// host it.
/// Returns when the sheet is dismissed (so callers can clear selection
/// chrome on the target message).
/// Timeout / Warn replace the actions as sheets of their own
/// ([showChatSheetRun]) - the returned future waits for the last one.
Future<void> showModActionSheet(
  BuildContext context,
  ChatMessageEvent event, {
  VoidCallback? onReply,
}) => showChatSheetRun<ModActionStep>(
  context,
  first: ModActionStep.root,
  open: (step) => ModalHandler.showBaseBottomSheet<ModActionStep>(
    context: context,
    height: BaseSheetHeight.standard,
    builder: (_) => ModActionSheet(
      event: event,
      step: step,
      onReply: onReply,
      onCopy: () => copyMessageTextAndNotify(context, event.message.text),
      onFailure: (message) => ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message))),
    ),
  ),
);

/// A page of a message's mod sheet (Twitch / Kick / YouTube). Timeout /
/// Warn are sheets of their own that replace the actions; their back
/// chevron pops with [root], which brings the actions back.
enum ModActionStep { root, timeout, warn }

/// Opens the lightweight message sheet for non-moderators: Copy always,
/// plus Reply when the account may write chat (mod users get
/// [showModActionSheet] instead, which offers Copy too). [onReply] runs
/// after the sheet pops; a null [onReply] (fully read-only viewers, incl.
/// signed-out) just drops the Reply row — Copy still works for everyone.
/// Engine-agnostic — reused by Twitch, Kick and YouTube's read-only path.
Future<void> showMessageActionSheet(
  BuildContext context, {
  required String authorName,
  required String messageText,
  VoidCallback? onReply,
  String? userListName,
}) => ModalHandler.showBaseBottomSheet(
  context: context,
  height: BaseSheetHeight.standard,
  builder: (_) => MessageActionSheet(
    authorName: authorName,
    onReply: onReply,
    userListName: userListName ?? authorName,
    hostContext: context,
    onCopy: () => copyMessageTextAndNotify(context, messageText),
  ),
);

/// Copies [text] to the clipboard and shows a brief confirmation snackbar
/// hosted by [context] — shared by every engine's mod/message sheet. The
/// snackbar has to be hosted by the caller's context (the chat view's,
/// not the sheet's own) since the sheet route is already popped by the
/// time this runs — same idiom as `onFailure`.
void copyMessageTextAndNotify(BuildContext context, String text) {
  Clipboard.setData(ClipboardData(text: text));
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(const SnackBar(content: Text('Message copied')));
}

/// Twitch caps a warning reason at 500 chars (same as announcements).
const int kWarnReasonMaxLength = 500;

/// Mod actions for one chat message: delete it, or timeout/warn/ban its
/// author. "Timeout…" opens a preset step, "Warn…" a reason-compose step
/// (its send is the confirm) - each a sheet of its own ([step]). Final actions (delete / timeout
/// duration / ban) ask for confirmation first. The Warn row needs the
/// Wave 3 manage scope — a pre-upgrade token gets the re-login flow on
/// tap. On failure the local state is untouched and [onFailure] explains
/// via snackbar.
class ModActionSheet extends StatefulWidget {
  final ChatMessageEvent event;

  /// Snackbar hook — hosted by the caller's context (see
  /// [showModActionSheet]): failures, and the shoutout's outcome.
  final void Function(String message) onFailure;

  /// When the account may write chat: Reply row above the moderation
  /// actions. Runs after the sheet pops.
  final VoidCallback? onReply;

  /// Copies the message text and confirms via snackbar. Always available
  /// — copying never needs any capability.
  final VoidCallback onCopy;

  /// The page this sheet shows - another one pops this sheet with it
  final ModActionStep step;

  const ModActionSheet({
    super.key,
    required this.event,
    required this.onFailure,
    required this.onCopy,
    this.onReply,
    this.step = ModActionStep.root,
  });

  @override
  State<ModActionSheet> createState() => _ModActionSheetState();
}

class _ModActionSheetState extends State<ModActionSheet> {
  bool get _timeoutStep => this.widget.step == ModActionStep.timeout;
  bool get _warnStep => this.widget.step == ModActionStep.warn;

  /// Hands [step] to [showChatSheetRun], which opens it in this sheet's
  /// place
  void _go(ModActionStep step) => Navigator.of(context).pop(step);

  /// Re-entrancy guard — a double-tap must not fire two Helix calls.
  bool _running = false;

  final TextEditingController _warnController = TextEditingController();

  TwitchChatStore get _store => GetIt.instance<TwitchChatStore>();

  @override
  void dispose() {
    this._warnController.dispose();
    super.dispose();
  }

  Future<void> _run(Future<bool> Function() action, String failureText) async {
    if (this._running) return;
    this.setState(() => this._running = true);
    final ok = await action();
    if (!this.mounted) return;
    Navigator.of(context).pop();
    if (!ok) this.widget.onFailure(failureText);
  }

  /// Confirm before a Helix call — cancel leaves the sheet open.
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

  /// Same scope-gate idiom as the channel mod sheet: a pre-upgrade token
  /// keeps the row, but tapping it starts the re-login device flow.
  void _requireScopeOr(bool can, VoidCallback whenAllowed) {
    if (!can) {
      startTwitchLogin(context);
      return;
    }
    whenAllowed();
  }

  @override
  Widget build(BuildContext context) {
    final event = this.widget.event;
    final name = event.chatterUserName;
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
                  : this._warnStep
                  ? this._buildWarnCompose(context)
                  : this._buildRootActions(context),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTimeoutPresets(BuildContext context) {
    final event = this.widget.event;
    final name = event.chatterUserName;
    final presets = chatTimeoutPresetsFor(
      ChatType.Twitch,
      readChatTimeoutPresets(),
    );
    if (presets.isEmpty) return const ChatTimeoutPresetsNone(ChatType.Twitch);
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
                action: () =>
                    this._store.timeoutUser(event.chatterUserId, seconds),
                failureText: 'Could not time out the user',
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildRootActions(BuildContext context) {
    final event = this.widget.event;
    final name = event.chatterUserName;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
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
        if (this.widget.onReply != null)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: chatActionRowCard(
              context,
              icon: CupertinoIcons.reply,
              label: 'Reply',
              onTap: this._running
                  ? null
                  : () {
                      Navigator.of(context).pop();
                      this.widget.onReply!();
                    },
            ),
          ),
        this._pinRow(context, event),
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
              action: () => this._store.deleteMessage(event),
              failureText: 'Could not delete the message',
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.xs),
          child: this._actionRow(
            context,
            icon: CupertinoIcons.timer,
            label: 'Timeout…',
            onTap: () => this._go(ModActionStep.timeout),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.xs),
          child: this._actionRow(
            context,
            icon: CupertinoIcons.exclamationmark_bubble,
            label: 'Warn…',
            onTap: () => this._requireScopeOr(
              this._store.canWarnUsers,
              () => this._go(ModActionStep.warn),
            ),
          ),
        ),

        /// Broadcaster and mods, never on your own or the broadcaster's
        /// message; a pre-upgrade token gets the sign-in-again row
        if (this._store.canOfferShoutoutTo(event.chatterUserId))
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: TwitchShoutoutRow(
              userId: event.chatterUserId,
              name: name,
              enabled: !this._running,
              onBusy: (busy) => this.setState(() => this._running = busy),
              onDone: this.widget.onFailure,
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
                'Ban $name from this channel? They won\'t be able '
                'to chat until unbanned.',
            okText: 'Ban',
            action: () => this._store.banUser(event.chatterUserId),
            failureText: 'Could not ban the user',
          ),
        ),
      ],
    );
  }

  /// Pin row between Reply and Delete: "Unpin message" when [event] is
  /// the pinned one, else "Pin message". Both directions ask for
  /// confirmation — a pin is room-visible, and replacing an active pin
  /// (Helix auto-replaces) drops someone else's pin. [pinnedMessage] is
  /// read once at build; the banner refreshes from the store afterwards.
  Widget _pinRow(BuildContext context, ChatMessageEvent event) {
    final pinned = this._store.pinnedMessage;
    if (pinned?.messageId == event.messageId) {
      return Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.xs),
        child: this._actionRow(
          context,
          icon: CupertinoIcons.pin_slash,
          label: 'Unpin message',
          onTap: () => this._confirmThenRun(
            title: 'Unpin this message?',
            body: 'Remove the pinned message from the top of chat?',
            okText: 'Unpin',
            destructive: false,
            action: () => this._store.unpinMessage(),
            failureText: 'Could not unpin the message',
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
      child: this._actionRow(
        context,
        icon: CupertinoIcons.pin,
        label: 'Pin message',
        onTap: () => this._confirmThenRun(
          title: 'Pin this message?',
          body: pinned == null
              ? 'Pin this message to the top of chat for everyone?'
              : 'Replace the currently pinned message?',
          okText: 'Pin',
          destructive: false,
          action: () => this._store.pinMessage(event),
          failureText: 'Could not pin the message',
        ),
      ),
    );
  }

  /// Same header idiom as native chat options: chevron left of the title
  /// on the timeout/warn steps (not an action-row "Back" card).
  Widget _titleRow(BuildContext context, String chatterName) {
    final title = this._timeoutStep
        ? 'Timeout $chatterName'
        : this._warnStep
        ? 'Warn $chatterName'
        : 'Moderate $chatterName';
    if (!this._timeoutStep && !this._warnStep) {
      return Text(title, style: baseSheetTitleStyle(context));
    }
    return BaseSheetBackTitle(
      title: title,
      onBack: this._running ? null : () => this._go(ModActionStep.root),
    );
  }

  /// Warn-compose step — same idiom as the channel mod sheet's announce
  /// compose (field + send chip; the send IS the confirm). The warned
  /// user must acknowledge the warning in chat before chatting again.
  Widget _buildWarnCompose(BuildContext context) {
    final text = this._warnController.text;
    final canSend =
        !this._running &&
        text.trim().isNotEmpty &&
        text.length <= kWarnReasonMaxLength;
    final accent =
        ChatType.Twitch.brandColor ??
        Theme.of(context).cupertinoOverrideTheme?.primaryColor ??
        Theme.of(context).colorScheme.primary;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: NativeChatTextField(
            controller: this._warnController,
            hintText: 'Reason for the warning…',
            minLines: 1,
            maxLines: 5,
            maxLength: kWarnReasonMaxLength,
            textInputAction: TextInputAction.send,
            focusBorderColor: accent,
            onChanged: (_) => this.setState(() {}),
            onSubmitted: canSend ? (_) => this._sendWarn() : null,
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Pressable(
          haptic: true,
          onTap: canSend ? this._sendWarn : null,
          child: Container(
            constraints: const BoxConstraints(
              minWidth: kMinInteractiveDimensionCupertino,
              minHeight: kMinInteractiveDimensionCupertino,
            ),
            alignment: Alignment.bottomCenter,
            child: Container(
              width: kNativeChatDockControlSize,
              height: kNativeChatDockControlSize,
              decoration: BoxDecoration(
                color: canSend ? accent : accent.withValues(alpha: 0.35),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: this._running
                  ? (StylingHelper.isApple(context)
                        ? const CupertinoActivityIndicator(radius: 8.0)
                        : const SizedBox(
                            width: 16.0,
                            height: 16.0,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.0,
                              color: Colors.white,
                            ),
                          ))
                  : const Icon(
                      CupertinoIcons.paperplane_fill,
                      size: 17.0,
                      color: Colors.white,
                    ),
            ),
          ),
        ),
      ],
    );
  }

  void _sendWarn() {
    final event = this.widget.event;
    this._run(
      () =>
          this._store.warnUser(event.chatterUserId, this._warnController.text),
      'Could not warn the user',
    );
  }

  /// Same idiom as the connection sheet's action rows (container card,
  /// 44pt target, destructive in the destructive-status red).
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

/// Shared action-row card idiom (connection sheet / mod sheet): container
/// card, 44pt target, destructive in the destructive-status red. Null
/// [onTap] renders it disabled. [leading] replaces the icon (a busy
/// row's spinner).
Widget chatActionRowCard(
  BuildContext context, {
  required IconData icon,
  required String label,
  required VoidCallback? onTap,
  bool destructive = false,
  Widget? leading,
}) {
  final Color color = destructive
      ? (Theme.of(context).extension<AppStatusColors>() ??
                AppStatusColors.standard)
            .destructive
      : Theme.of(context).textTheme.bodyMedium?.color ?? CupertinoColors.label;
  return Pressable(
    haptic: true,
    onTap: onTap,
    child: Container(
      constraints: const BoxConstraints(
        minHeight: kMinInteractiveDimensionCupertino,
      ),
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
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
          SizedBox(
            width: 18.0,
            height: 18.0,
            child: Center(
              child: leading ?? Icon(icon, size: 18.0, color: color),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),

          /// Labels carry names (`Mention @handle`, `Ignore @handle`) -
          /// up to 30 chars on YouTube, which overflow a 320 pt phone
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: color),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Lightweight message sheet for non-moderators — Copy always, plus
/// Reply when [onReply] is set (mod users get [ModActionSheet] with both
/// on top instead). A null [onReply] (fully read-only viewers, incl.
/// signed-out) just drops that row — Copy still works for everyone. Same
/// card idiom via [chatActionRowCard].
class MessageActionSheet extends StatelessWidget {
  final String authorName;

  /// Copies the message text and confirms via snackbar. Always available.
  final VoidCallback onCopy;

  /// Runs after the sheet pops (set reply target + focus the input). Null
  /// when the account can't write chat — the Reply row is dropped then.
  final VoidCallback? onReply;

  /// Name for the highlight / ignore lists (e.g. the Twitch login) —
  /// defaults to [authorName].
  final String? userListName;

  /// Chat view context — when set, "Highlight / Ignore user" rows appear
  /// under Copy (their snackbar is hosted here).
  final BuildContext? hostContext;

  const MessageActionSheet({
    super.key,
    required this.authorName,
    required this.onCopy,
    this.onReply,
    this.userListName,
    this.hostContext,
  });

  @override
  Widget build(BuildContext context) {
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
          Text(
            'Message from @${this.authorName}',
            style: baseSheetTitleStyle(context),
          ),
          const SizedBox(height: AppSpacing.sm),
          Padding(
            padding: EdgeInsets.only(
              bottom: this.onReply == null ? 0.0 : AppSpacing.xs,
            ),
            child: chatActionRowCard(
              context,
              icon: JamIcons.clipboard,
              label: 'Copy message',
              onTap: () {
                Navigator.of(context).pop();
                this.onCopy();
              },
            ),
          ),
          if (this.hostContext case final host?)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: ChatUserListActions(
                userName: this.userListName ?? this.authorName,
                hostContext: host,
              ),
            ),
          if (this.onReply != null)
            chatActionRowCard(
              context,
              icon: CupertinoIcons.reply,
              label: 'Reply',
              onTap: () {
                Navigator.of(context).pop();
                this.onReply!();
              },
            ),
        ],
      ),
    );
  }
}

/// The Timeout step when none of the presets work on [platform] (Kick
/// takes whole minutes up to a week, YouTube up to 24 hours here):
/// names the limit and where to change the presets, never an empty sheet.
class ChatTimeoutPresetsNone extends StatelessWidget {
  final ChatType platform;

  const ChatTimeoutPresetsNone(this.platform, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
    child: Text(
      'None of your timeout presets work on ${this.platform.text} '
      '(${chatTimeoutLimitText(this.platform)}). Change them in the chat '
      'options under Timeout presets.',
      style: Theme.of(context).textTheme.bodySmall,
    ),
  );
}
