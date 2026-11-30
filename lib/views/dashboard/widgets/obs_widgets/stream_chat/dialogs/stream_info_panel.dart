import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:mobx/mobx.dart';

import '../../../../../../models/enums/chat_type.dart';
import '../../../../../../shared/design/design.dart';
import '../../../../../../shared/dialogs/confirmation.dart';
import '../../../../../../stores/views/kick_chat.dart';
import '../../../../../../types/classes/chat/stream_info.dart';
import '../../../../../../utils/kick/kick_auth_service.dart';
import '../../../../../../utils/modal_handler.dart';
import '../../../../../../utils/stream_info/stream_info_backend.dart';
import '../../../../../../utils/stream_info/stream_info_controller.dart';
import '../chat_type_brand.dart';
import '../kick_setup_sheet.dart';
import '../native_chat_chrome.dart';
import '../native_chat_text_field.dart';
import '../twitch_device_code_dialog.dart';
import 'channel_mod_chrome.dart';

/// The "Stream info…" action row (channel mod panels, the sheet's own
/// entry points).
class StreamInfoActionRow extends StatelessWidget {
  final ChatType platform;
  final VoidCallback? onTap;

  const StreamInfoActionRow({super.key, required this.platform, this.onTap});

  @override
  Widget build(BuildContext context) => ChannelModActionRow(
    icon: CupertinoIcons.pencil_outline,
    label: this.platform == ChatType.Twitch
        ? 'Stream info: title, category, markers…'
        : 'Stream info: title, category…',
    onTap: this.onTap,
  );
}

/// One platform's stream info: the own channel's title and category
/// (edit + save), and on Twitch the marker action. State lives in a
/// [StreamInfoController]; the panel follows the platform store's sign-in
/// state (a sign-in that lands while the sheet is open reloads it).
class StreamInfoPanel extends StatefulWidget {
  final StreamInfoBackend backend;

  /// The chat view - Kick's setup sheet opens there after this sheet pops
  final BuildContext? hostContext;

  const StreamInfoPanel({super.key, required this.backend, this.hostContext});

  @override
  State<StreamInfoPanel> createState() => _StreamInfoPanelState();
}

class _StreamInfoPanelState extends State<StreamInfoPanel> {
  late final StreamInfoController _controller = StreamInfoController(
    this.widget.backend,
  );
  final TextEditingController _title = TextEditingController();
  final TextEditingController _search = TextEditingController();
  ReactionDisposer? _sessionReaction;
  Timer? _searchDebounce;

  /// The draft the title field was last filled from - a reload / save
  /// refills it, the user's typing doesn't
  StreamInfoSnapshot? _filledFrom;

  ChatType get _platform => this.widget.backend.platform;

  @override
  void initState() {
    super.initState();
    this._controller.addListener(this._onController);

    /// The scope getters are plain reads of the stored token; the
    /// session key / access read the store's observable auth state, so a
    /// sign-in / sign-out / scope upgrade with the sheet open re-runs this
    this._sessionReaction = reaction<String>(
      (_) =>
          '${this.widget.backend.sessionKey}|${this.widget.backend.access.name}',
      (_) => this._controller.syncSession(),
      fireImmediately: true,
    );
  }

  void _onController() {
    final info = this._controller.info;
    if (!identical(info, this._filledFrom)) {
      this._filledFrom = info;
      if (this._title.text != this._controller.titleDraft) {
        this._title.text = this._controller.titleDraft;
      }
    }
    if (this._controller.query.isEmpty && this._search.text.isNotEmpty) {
      this._search.clear();
    }
    if (this.mounted) this.setState(() {});
  }

  @override
  void dispose() {
    this._sessionReaction?.call();
    this._searchDebounce?.cancel();
    this._controller
      ..removeListener(this._onController)
      ..dispose();
    this._title.dispose();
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

  /// Twitch: the device flow (works while signed in). Kick: its setup
  /// sheet - after a sign-out when signed in (Kick has no re-consent while
  /// a session is stored), asked first.
  void _signIn({required bool signedIn}) {
    if (this._platform == ChatType.Twitch) {
      startTwitchLogin(this.context);
      return;
    }
    final host = this.widget.hostContext ?? this.context;
    void openSetup() {
      Navigator.of(this.context).pop();
      showKickSetupSheet(host);
    }

    if (!signedIn) {
      openSetup();
      return;
    }
    ModalHandler.showBaseDialog(
      context: this.context,
      dialogWidget: ConfirmationDialog(
        title: 'Sign in to Kick again?',
        body:
            'Kick asks for the new permission when you sign in. You\'ll be '
            'signed out first - reading chat keeps working meanwhile.',
        okText: 'Sign in again',
        noText: 'Cancel',
        onOk: (_) async {
          await GetIt.instance<KickChatStore>().logout();
          if (this.mounted) openSetup();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = this._controller;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...this._accessSection(context),
        if (controller.canRead) ...this._infoSection(context),
      ],
    );
  }

  List<Widget> _accessSection(BuildContext context) {
    final name = this._platform.text;
    return switch (this._controller.access) {
      StreamInfoAccess.ready => const [],
      StreamInfoAccess.signedOut => [
        ChannelModNote('Sign in to $name to edit your stream info here.'),
        ChannelModActionRow(
          key: const Key('stream-info-sign-in'),
          icon: CupertinoIcons.person_crop_circle,
          label: 'Sign in to $name',
          onTap: () => this._signIn(signedIn: false),
        ),
      ],
      StreamInfoAccess.missingScope => [
        ChannelModNote(
          this._platform == ChatType.Twitch
              ? 'Your Twitch sign-in is from before stream info. Sign in '
                    'again to change the title and category and set '
                    'markers.'
              : 'Your Kick sign-in is from before stream info. Sign in '
                    'again to see and change the title and category.',
        ),
        ChannelModActionRow(
          key: const Key('stream-info-sign-in-again'),
          icon: CupertinoIcons.arrow_right_circle,
          label: 'Sign in again for stream info',
          onTap: () => this._signIn(signedIn: true),
        ),
      ],
      StreamInfoAccess.scopeNotGranted => [
        ChannelModNote(
          kKickOAuthClientId.isNotEmpty && kickUsesExchangeHost()
              ? 'Kick signed you in without permission to change your '
                    'stream info (channel:read, channel:write) - OBS '
                    'Blade\'s Kick app doesn\'t have it yet. Chat works as '
                    'before; try again after an app update.'
              : 'Kick signed you in without permission to change your '
                    'stream info. Turn on channel:read and channel:write '
                    'for your app at kick.com/settings/developer, then '
                    'sign in again.',
        ),
        ChannelModActionRow(
          key: const Key('stream-info-sign-in-again'),
          icon: CupertinoIcons.arrow_right_circle,
          label: 'Sign in again',
          onTap: () => this._signIn(signedIn: true),
        ),
      ],
    };
  }

  Color _errorColor(BuildContext context) =>
      (Theme.of(context).extension<AppStatusColors>() ??
              AppStatusColors.standard)
          .destructive;

  Widget _errorNote(BuildContext context, StreamToolException error) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.xs),
    child: Text(
      streamToolFailureText(this._platform, error),
      style: Theme.of(
        context,
      ).textTheme.bodySmall?.copyWith(color: this._errorColor(context)),
    ),
  );

  Widget _spinner() => const Padding(
    padding: EdgeInsets.symmetric(vertical: AppSpacing.md),
    child: Center(child: CupertinoActivityIndicator()),
  );

  List<Widget> _infoSection(BuildContext context) {
    final controller = this._controller;
    final info = controller.info;
    if (info == null) {
      final error = controller.loadError;
      if (controller.loading || error == null) return [this._spinner()];
      return [
        this._errorNote(context, error),
        const SizedBox(height: AppSpacing.sm),
        if (error.kind == StreamToolFailure.signInAgain)
          ChannelModActionRow(
            key: const Key('stream-info-sign-in-again'),
            icon: CupertinoIcons.arrow_right_circle,
            label: 'Sign in again',
            onTap: () => this._signIn(signedIn: true),
          )
        else
          ChannelModActionRow(
            key: const Key('stream-info-retry'),
            icon: CupertinoIcons.arrow_clockwise,
            label: 'Try again',
            onTap: controller.load,
          ),
      ];
    }
    final editable = controller.canEdit && !controller.saving;
    final max = this.widget.backend.titleMaxLength;
    final length = controller.titleDraft.trim().length;
    final textColors =
        Theme.of(context).extension<AppTextColors>() ?? AppTextColors.standard;
    return [
      this._statusRow(context, info),
      const ChannelModSectionHeader('Title'),
      NativeChatTextField(
        key: const Key('stream-info-title'),
        controller: this._title,
        enabled: editable,
        minLines: 1,
        maxLines: 3,
        hintText: 'Stream title',
        textInputAction: TextInputAction.done,
        applyOpticalOffset: false,
        onChanged: controller.setTitle,
      ),
      Padding(
        padding: const EdgeInsets.only(top: AppSpacing.xs),
        child: Row(
          children: [
            Expanded(
              child: controller.isDirty && controller.titleProblem != null
                  ? Text(
                      controller.titleProblem!,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: this._errorColor(context),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            if (max != null)
              Text(
                '$length / $max',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: length > max
                      ? this._errorColor(context)
                      : textColors.textTertiary,
                ),
              ),
          ],
        ),
      ),
      const ChannelModSectionHeader('Category'),
      ...this._categorySection(context, info, editable: editable),
      if (controller.canEdit) ...this._saveSection(context),
    ];
  }

  /// "Your channel" + LIVE / offline - the sheet edits the own channel,
  /// whichever chat is on screen
  Widget _statusRow(BuildContext context, StreamInfoSnapshot info) => Row(
    children: [
      Expanded(
        child: Text(
          'Your ${this._platform.text} channel',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
      NativeChatLiveTag(live: info.isLive),
    ],
  );

  List<Widget> _categorySection(
    BuildContext context,
    StreamInfoSnapshot info, {
    required bool editable,
  }) {
    final controller = this._controller;
    final current = controller.categoryDraft ?? info.category;
    final pending =
        controller.categoryDraft != null &&
        controller.categoryDraft != info.category;
    return [
      Row(
        children: [
          Expanded(
            child: Text(
              current?.name ?? 'No category',
              key: const Key('stream-info-category'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          if (pending)
            Text('not saved', style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
      if (editable) ...[
        const SizedBox(height: AppSpacing.sm),
        NativeChatTextField(
          key: const Key('stream-info-category-search'),
          controller: this._search,
          hintText: 'Search categories',
          textInputAction: TextInputAction.search,
          applyOpticalOffset: false,
          prefixIcon: const Icon(CupertinoIcons.search, size: 16.0),
          onChanged: this._onSearchChanged,
          onSubmitted: (text) {
            this._searchDebounce?.cancel();
            controller.search(text);
          },
        ),
        ...this._searchResults(context, current),
      ],
    ];
  }

  List<Widget> _searchResults(BuildContext context, StreamCategory? current) {
    final controller = this._controller;
    if (controller.query.length < 2) return const [];
    if (controller.searching) return [this._spinner()];
    if (controller.searchError case final error?) {
      return [this._errorNote(context, error)];
    }
    if (controller.results.isEmpty) {
      return [ChannelModNote('No categories match "${controller.query}".')];
    }
    return [
      for (final category in controller.results.take(8))
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.xs),
          child: ChannelModActionRow(
            key: Key('stream-info-category-${category.id}'),
            icon: category == current
                ? CupertinoIcons.checkmark_alt
                : CupertinoIcons.game_controller,
            label: category.name,
            onTap: () {
              FocusScope.of(context).unfocus();
              controller.pickCategory(category);
            },
          ),
        ),
    ];
  }

  List<Widget> _saveSection(BuildContext context) {
    final controller = this._controller;
    final accent =
        this._platform.brandColor ?? Theme.of(context).colorScheme.secondary;
    return [
      const SizedBox(height: AppSpacing.lg),
      Row(
        children: [
          if (controller.isDirty && !controller.saving)
            ChannelModInlineButton(
              key: const Key('stream-info-discard'),
              label: 'Discard',
              onTap: controller.discard,
            ),
          const Spacer(),
          Pressable(
            key: const Key('stream-info-save'),
            haptic: true,
            onTap: controller.canSave
                ? () {
                    FocusScope.of(context).unfocus();
                    controller.save();
                  }
                : null,
            child: Opacity(
              opacity: controller.canSave || controller.saving ? 1.0 : 0.4,
              child: Container(
                constraints: const BoxConstraints(
                  minWidth: 96.0,
                  minHeight: kMinInteractiveDimensionCupertino,
                ),
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: AppRadius.pill,
                ),
                child: controller.saving
                    ? CupertinoActivityIndicator(
                        color:
                            ThemeData.estimateBrightnessForColor(accent) ==
                                Brightness.dark
                            ? Colors.white
                            : Colors.black,
                      )
                    : Text(
                        'Save',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color:
                              ThemeData.estimateBrightnessForColor(accent) ==
                                  Brightness.dark
                              ? Colors.white
                              : Colors.black,
                        ),
                      ),
              ),
            ),
          ),
        ],
      ),
      if (controller.saveError case final error?)
        this._errorNote(context, error)
      else if (controller.saved)
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.xs),
          child: Text(
            'Saved on ${this._platform.text}',
            key: const Key('stream-info-saved'),
            textAlign: TextAlign.end,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
    ];
  }
}
