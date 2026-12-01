import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:intl/intl.dart';

import '../../../../../../shared/design/design.dart';
import '../../../../../../shared/general/base/sheet.dart';
import '../../../../../../stores/views/twitch_chat.dart';
import '../../../../../../utils/modal_handler.dart';
import '../../../../../../utils/twitch/twitch_chatters_controller.dart';
import '../../../../../../utils/twitch/twitch_chatters_service.dart';
import '../native_chat_chrome.dart';
import '../native_chat_text_field.dart';
import '../twitch_device_code_dialog.dart';
import 'chat_user_card_sheet.dart';

/// Opens the chatters list of the Twitch channel on screen ([host]: the
/// chat view - the user cards open there too).
Future<void> showTwitchChattersSheet(
  BuildContext host, {
  TwitchChattersBackend? backend,
}) => ModalHandler.showBaseBottomSheet<void>(
  context: host,
  height: BaseSheetHeight.tall,
  builder: (_) => TwitchChattersSheet(
    hostContext: host,
    backend:
        backend ?? LiveTwitchChattersBackend(GetIt.instance<TwitchChatStore>()),
  ),
);

/// Who is connected to the channel's chat (Helix Get Chatters - mods and
/// the broadcaster only): the count, a name filter over the loaded rows,
/// 1,000 a page with "Load more", and each row opening the chatter's
/// card. Twitch updates the list with a delay - the sheet says so where
/// it matters (an empty list).
class TwitchChattersSheet extends StatefulWidget {
  final TwitchChattersBackend backend;

  /// The chat view - the sign-in flow starts there once this sheet is
  /// gone.
  final BuildContext? hostContext;

  const TwitchChattersSheet({
    super.key,
    required this.backend,
    this.hostContext,
  });

  @override
  State<TwitchChattersSheet> createState() => _TwitchChattersSheetState();
}

class _TwitchChattersSheetState extends State<TwitchChattersSheet> {
  late final TwitchChattersController _controller = TwitchChattersController(
    this.widget.backend,
  )..addListener(this._changed);

  final TextEditingController _filter = TextEditingController();

  @override
  void initState() {
    super.initState();
    this._controller.load();
  }

  void _changed() {
    if (this.mounted) this.setState(() {});
  }

  @override
  void dispose() {
    this._controller
      ..removeListener(this._changed)
      ..dispose();
    this._filter.dispose();
    super.dispose();
  }

  static String _count(int value) =>
      NumberFormat.decimalPattern().format(value);

  @override
  Widget build(BuildContext context) {
    final controller = this._controller;
    final textColors =
        Theme.of(context).extension<AppTextColors>() ?? AppTextColors.standard;
    final small = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: textColors.textTertiary);
    final total = controller.total;
    final showList = controller.loadedCount > 0;
    return BaseSheetScaffold(
      bodyIsScrollable: showList,
      header: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Chatters', style: baseSheetTitleStyle(context)),
          if (total != null && total > 0) ...[
            const SizedBox(height: AppSpacing.xs / 2),
            Text(
              total == 1 ? '1 in chat' : '${_count(total)} in chat',
              key: const Key('twitch-chatters-total'),
              style: small,
            ),
          ],
          if (showList) ...[
            const SizedBox(height: AppSpacing.sm),
            NativeChatTextField(
              key: const Key('twitch-chatters-filter'),
              controller: this._filter,
              onChanged: controller.setFilter,
              hintText: 'Filter by name',
              prefixIcon: const Icon(CupertinoIcons.search, size: 16.0),
              prefixIconConstraints: const BoxConstraints(
                minWidth: 36.0,
                minHeight: 0.0,
              ),
            ),
            if (controller.hasMore && total != null) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Showing the ${_count(controller.loadedCount)} loaded of '
                '${_count(total)} - the filter looks at loaded names only.',
                key: const Key('twitch-chatters-loaded'),
                style: small,
              ),
            ],
          ],
        ],
      ),
      body: showList ? this._list(context, small) : this._state(context),
    );
  }

  Widget _list(BuildContext context, TextStyle? small) {
    final controller = this._controller;
    final rows = controller.visible;
    final filtered = controller.filter.trim().isNotEmpty;
    return ListView.builder(
      key: const Key('twitch-chatters-list'),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        0.0,
        AppSpacing.lg,
        AppSpacing.lg,
      ),
      itemCount: rows.length + 1,
      itemBuilder: (context, index) {
        if (index < rows.length) return this._row(context, rows[index]);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (filtered && rows.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
                child: Text(
                  controller.hasMore
                      ? 'No loaded name matches - load more to look further.'
                      : 'Nobody in chat matches that name.',
                  key: const Key('twitch-chatters-no-match'),
                  textAlign: TextAlign.center,
                  style: small,
                ),
              ),
            this._footer(context, small),
          ],
        );
      },
    );
  }

  Widget _row(BuildContext context, TwitchChatter chatter) {
    final theme = Theme.of(context);
    final textColors =
        theme.extension<AppTextColors>() ?? AppTextColors.standard;
    final showLogin =
        chatter.login.isNotEmpty &&
        chatter.login.toLowerCase() != chatter.displayName.toLowerCase();
    return Semantics(
      button: true,
      onTapHint: 'open their card',
      child: Pressable(
        key: ValueKey('twitch-chatter-${chatter.userId}'),
        haptic: true,
        onTap: () => showChatUserCardSheet(context, userId: chatter.userId),
        child: Container(
          constraints: const BoxConstraints(
            minHeight: kMinInteractiveDimensionCupertino,
          ),
          alignment: Alignment.centerLeft,
          child: Row(
            children: [
              Icon(
                CupertinoIcons.person_crop_circle,
                size: 20.0,
                color: textColors.textTertiary,
              ),
              const SizedBox(width: AppSpacing.sm),
              Flexible(
                child: Text(
                  chatter.displayName.isEmpty
                      ? chatter.login
                      : chatter.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
              ),
              if (showLogin) ...[
                const SizedBox(width: AppSpacing.xs),
                Flexible(
                  child: Text(
                    chatter.login,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: textColors.textTertiary,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _footer(BuildContext context, TextStyle? small) {
    final controller = this._controller;
    final theme = Theme.of(context);
    if (controller.loadingMore) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: AppSpacing.md),
        child: CupertinoActivityIndicator(),
      );
    }
    final error = controller.error;
    if (error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        child: Column(
          children: [
            Text(
              _errorText(error.kind),
              key: const Key('twitch-chatters-more-error'),
              textAlign: TextAlign.center,
              style: small,
            ),
            this._action(
              context,
              error.kind == TwitchChattersFailure.listChanged
                  ? 'Reload the list'
                  : 'Try again',
              error.kind == TwitchChattersFailure.listChanged
                  ? controller.load
                  : controller.loadMore,
            ),
          ],
        ),
      );
    }
    if (!controller.hasMore) return const SizedBox(height: AppSpacing.sm);
    return Pressable(
      key: const Key('twitch-chatters-more'),
      haptic: true,
      onTap: controller.loadMore,
      child: Container(
        constraints: const BoxConstraints(
          minHeight: kMinInteractiveDimensionCupertino,
        ),
        alignment: Alignment.center,
        child: Text(
          'Load more',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.secondary,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  Widget _action(BuildContext context, String label, VoidCallback onTap) {
    final theme = Theme.of(context);
    return Pressable(
      haptic: true,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(
          minHeight: kMinInteractiveDimensionCupertino,
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.secondary,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  static String _errorText(TwitchChattersFailure kind) => switch (kind) {
    TwitchChattersFailure.signInAgain =>
      'Sign in to Twitch again to see who is in chat - the list needs a '
          'permission your sign-in doesn\'t have yet.',
    TwitchChattersFailure.notModerator =>
      'Only the broadcaster and moderators can see who is in chat, and '
          'Twitch says you aren\'t a moderator here.',
    TwitchChattersFailure.listChanged =>
      'People left while the list loaded - reload it to see the rest.',
    TwitchChattersFailure.channelNotFound =>
      'Twitch couldn\'t find this channel.',
    TwitchChattersFailure.rateLimited =>
      'Twitch is limiting requests right now - try again in a minute.',
    TwitchChattersFailure.failed =>
      'Couldn\'t load the chatters. Check your connection and try again.',
  };

  /// No rows: loading, a failure, or an empty chat.
  Widget _state(BuildContext context) {
    final controller = this._controller;
    final textColors =
        Theme.of(context).extension<AppTextColors>() ?? AppTextColors.standard;
    final small = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: textColors.textTertiary);
    if (controller.loading) {
      return const Padding(
        key: Key('twitch-chatters-loading'),
        padding: EdgeInsets.symmetric(vertical: AppSpacing.xl),
        child: Center(child: CupertinoActivityIndicator()),
      );
    }
    final error = controller.error;
    final IconData icon;
    final String title;
    final String body;
    Widget? action;
    if (error != null) {
      icon = switch (error.kind) {
        TwitchChattersFailure.signInAgain =>
          CupertinoIcons.person_crop_circle_badge_exclam,
        TwitchChattersFailure.notModerator => CupertinoIcons.shield_slash,
        _ => CupertinoIcons.exclamationmark_circle,
      };
      title = switch (error.kind) {
        TwitchChattersFailure.signInAgain => 'Sign in again',
        TwitchChattersFailure.notModerator => 'Not a moderator here',
        TwitchChattersFailure.rateLimited => 'Too many requests',
        _ => 'Couldn\'t load the chatters',
      };
      body = _errorText(error.kind);
      action = switch (error.kind) {
        TwitchChattersFailure.signInAgain => this._action(
          context,
          'Sign in again',
          () {
            final host = this.widget.hostContext;
            Navigator.of(context).pop();
            if (host != null && host.mounted) startTwitchLogin(host);
          },
        ),
        TwitchChattersFailure.notModerator ||
        TwitchChattersFailure.channelNotFound => null,
        _ => this._action(context, 'Try again', controller.load),
      };
    } else {
      icon = CupertinoIcons.person_2;
      title = 'Nobody in chat right now';
      body =
          'Twitch updates this list with a delay - someone who just joined '
          'may take a moment to show up.';
      action = this._action(context, 'Refresh', controller.load);
    }
    return Padding(
      key: const Key('twitch-chatters-state'),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.lg,
        AppSpacing.lg,
      ),
      child: SizedBox(
        width: double.infinity,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 32.0, color: textColors.textOrnament),
            const SizedBox(height: AppSpacing.sm),
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(body, textAlign: TextAlign.center, style: small),
            ?action,
          ],
        ),
      ),
    );
  }
}
