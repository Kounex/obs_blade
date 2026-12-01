import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:get_it/get_it.dart';

import '../../../../../../models/enums/chat_type.dart';
import '../../../../../../shared/design/design.dart';
import '../../../../../../stores/views/kick_chat.dart';
import '../../../../../../types/classes/chat/stream_info.dart';
import '../../../../../../utils/kick/kick_auth_service.dart';
import '../../../../../../utils/stream_info/obs_chapter_port.dart';
import '../../../../../../utils/styling_helper.dart';
import '../../../../../../utils/stream_info/stream_info_backend.dart';
import '../../../../../../utils/stream_info/stream_info_controller.dart';
import '../../../../../../utils/stream_info/twitch_raid_controller.dart';
import '../chat_type_brand.dart';
import '../kick_setup_sheet.dart';
import '../native_chat_chrome.dart';
import '../native_chat_text_field.dart';
import '../twitch_device_code_dialog.dart';
import '../youtube_device_code_dialog.dart';
import 'channel_mod_chrome.dart';
import 'stream_info_raid_section.dart';
import 'stream_tags_editor.dart';
import 'stream_title_picker.dart';

/// The "Stream info…" action row (channel mod panels, the sheet's own
/// entry points).
class StreamInfoActionRow extends StatelessWidget {
  final ChatType platform;
  final VoidCallback? onTap;

  const StreamInfoActionRow({super.key, required this.platform, this.onTap});

  @override
  Widget build(BuildContext context) => ChannelModActionRow(
    icon: CupertinoIcons.pencil_outline,
    label: switch (this.platform) {
      ChatType.Twitch => 'Stream info: title, category, tags, markers, raid…',
      ChatType.YouTube => 'Stream info: title, description, tags…',
      _ => 'Stream info: title, category, tags…',
    },
    onTap: this.onTap,
  );
}

/// The stream info sheet's Save pill in [accent] (a platform's brand
/// color; the "All" tab's neutral one): a spinner while [saving], dimmed
/// while [onTap] is null.
class StreamInfoSaveButton extends StatelessWidget {
  final Color accent;
  final bool saving;
  final VoidCallback? onTap;

  const StreamInfoSaveButton({
    super.key,
    required this.accent,
    required this.saving,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final onAccent =
        ThemeData.estimateBrightnessForColor(this.accent) == Brightness.dark
        ? Colors.white
        : Colors.black;
    return Pressable(
      haptic: true,
      onTap: this.onTap,
      child: Opacity(
        opacity: this.onTap != null || this.saving ? 1.0 : 0.4,
        child: Container(
          constraints: const BoxConstraints(
            minWidth: 96.0,
            minHeight: kMinInteractiveDimensionCupertino,
          ),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: this.accent,
            borderRadius: AppRadius.pill,
          ),
          child: this.saving
              ? CupertinoActivityIndicator(color: onAccent)
              : Text(
                  'Save',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: onAccent,
                  ),
                ),
        ),
      ),
    );
  }
}

/// One platform's stream info: the own channel's title, category (a
/// search, or YouTube's list picker) and the extra fields its backend
/// supports - description (YouTube), tags (all three), content labels
/// and branded content (Twitch) - edited and saved together, and on
/// Twitch the marker action. State lives in [controller], owned by the
/// sheet (it follows the platform store's sign-in state there - a
/// sign-in that lands while the sheet is open reloads it; the "All" tab
/// works on the same controller).
class StreamInfoPanel extends StatefulWidget {
  final StreamInfoController controller;

  /// The chat view - Kick's setup sheet opens there after this sheet pops
  final BuildContext? hostContext;

  /// The app-lived raid state (Twitch only); null hides the raid part
  final TwitchRaidController? raid;

  const StreamInfoPanel({
    super.key,
    required this.controller,
    this.hostContext,
    this.raid,
  });

  @override
  State<StreamInfoPanel> createState() => _StreamInfoPanelState();
}

class _StreamInfoPanelState extends State<StreamInfoPanel> {
  StreamInfoController get _controller => this.widget.controller;
  final TextEditingController _title = TextEditingController();
  final TextEditingController _description = TextEditingController();
  final TextEditingController _marker = TextEditingController();
  final TextEditingController _search = TextEditingController();
  Timer? _searchDebounce;

  final GlobalKey<StreamTagsEditorState> _tags =
      GlobalKey<StreamTagsEditorState>();

  /// Text typed in the tags' add field, not added yet - Save takes it
  /// along
  bool _tagPending = false;

  /// The content labels' switches are shown (collapsed to one summary
  /// row by default)
  bool _labelsExpanded = false;

  /// YouTube's category list is open under the category row
  bool _categoryOpen = false;

  StreamInfoBackend get _backend => this._controller.backend;

  ChatType get _platform => this._backend.platform;

  @override
  void initState() {
    super.initState();
    this._controller.addListener(this._onController);

    /// The controller may have loaded already (it's the sheet's)
    this._syncFields();
  }

  @override
  void didUpdateWidget(StreamInfoPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != this.widget.controller) {
      oldWidget.controller.removeListener(this._onController);
      this.widget.controller.addListener(this._onController);
      this._syncFields();
    }
  }

  /// The fields follow their drafts: typing makes them equal (nothing
  /// to do), a reload, save or Discard changes the draft and refills
  /// the field
  void _syncFields() {
    if (this._title.text != this._controller.titleDraft) {
      this._title.text = this._controller.titleDraft;
    }
    if (this._description.text != this._controller.descriptionDraft) {
      this._description.text = this._controller.descriptionDraft;
    }
    if (this._controller.query.isEmpty && this._search.text.isNotEmpty) {
      this._search.clear();
    }
  }

  void _onController() {
    final info = this._controller.info;

    /// No info (a session change): what was typed for the old session's
    /// tags goes too
    if (info == null) {
      this._tags.currentState?.clearInput();
      this._tagPending = false;
    }
    this._syncFields();
    if (this.mounted) this.setState(() {});
  }

  @override
  void dispose() {
    this._searchDebounce?.cancel();

    /// The sheet disposes the controller
    this._controller.removeListener(this._onController);
    this._title.dispose();
    this._description.dispose();
    this._marker.dispose();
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
  /// sheet - signed in, as the on-demand stream tools sign-in (asks for
  /// the extra scopes; the chat session stays signed in until new tokens
  /// with the chat scopes arrive), else the plain sign-in.
  void _signIn({required bool signedIn}) {
    if (this._platform == ChatType.Twitch) {
      startTwitchLogin(this.context);
      return;
    }
    if (this._platform == ChatType.YouTube) {
      startYouTubeLogin(this.context);
      return;
    }
    final host = this.widget.hostContext ?? this.context;
    Navigator.of(this.context).pop();
    showKickSetupSheet(host, streamTools: signedIn);
  }

  /// Kick: why the last "Allow stream tools" didn't finish (the session
  /// is unchanged) - null when there's nothing to say
  String? get _kickUpgradeError {
    if (this._platform != ChatType.Kick ||
        !GetIt.instance.isRegistered<KickChatStore>()) {
      return null;
    }
    final store = GetIt.instance<KickChatStore>();
    if (store.streamToolsUpgrade.value != KickStreamToolsUpgrade.failed) {
      return null;
    }
    final reason = store.streamToolsUpgradeError.value;
    return 'Allowing stream tools didn\'t finish'
        '${reason == null ? '' : ': $reason'}. You\'re still signed in and '
        'chat works as before.';
  }

  @override
  Widget build(BuildContext context) {
    final controller = this._controller;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...this._accessSection(context),

        /// The read-only info under the sign-in-again row (Twitch)
        if (controller.canRead && !controller.canEdit)
          const SizedBox(height: AppSpacing.md),
        if (controller.canRead)
          ...this._infoSection(context)
        /// The OBS chapter needs no platform access (Kick before "Allow
        /// stream tools", a sign-out with the sheet open)
        else
          ?this._chapterOnly(context),
      ],
    );
  }

  /// The chapter section where the tab has no platform marker - also
  /// while the platform side can't load (not live on YouTube, a failed
  /// load, no stream tools on Kick)
  Widget? _chapterOnly(BuildContext context) =>
      this._backend.supportsMarkers ? null : this._chapterSection(context);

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
                    'again to change the title and category, set markers '
                    'and raid.'
              : 'Kick asks once before OBS Blade may see and change your '
                    'title and category. Your chat sign-in stays as it is.',
        ),
        if (this._kickUpgradeError case final error?) ChannelModNote(error),
        ChannelModActionRow(
          key: const Key('stream-info-sign-in-again'),
          icon: CupertinoIcons.arrow_right_circle,
          label: this._platform == ChatType.Twitch
              ? 'Sign in again for stream info'
              : 'Allow stream tools',
          onTap: () => this._signIn(signedIn: true),
        ),
      ],
      StreamInfoAccess.scopeNotGranted => [
        ChannelModNote(
          kKickOAuthClientId.isNotEmpty && kickUsesExchangeHost()
              ? 'Kick approved the sign-in but left out changing your '
                    'stream info (channel:read, channel:write) - OBS '
                    'Blade\'s Kick app doesn\'t have that permission yet '
                    '(it\'s switched on at Kick, no app update needed). '
                    'Chat works as before; try again later.'
              : 'Kick approved the sign-in but left out changing your '
                    'stream info. Turn on channel:read and channel:write '
                    'for your app at kick.com/settings/developer, then try '
                    'again. Chat works as before.',
        ),
        if (this._kickUpgradeError case final error?) ChannelModNote(error),
        ChannelModActionRow(
          key: const Key('stream-info-sign-in-again'),
          icon: CupertinoIcons.arrow_right_circle,
          label: 'Allow stream tools again',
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
      if (controller.loading || error == null) {
        return [
          this._spinner(),
          ?this._raidInFlight(),
          ?this._chapterOnly(context),
        ];
      }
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
        ?this._raidInFlight(),
        ?this._chapterOnly(context),
      ];
    }
    final editable = controller.canEdit && !controller.saving;
    final max = this._backend.titleMaxLength;
    final length = controller.titleDraft.trim().length;
    final textColors =
        Theme.of(context).extension<AppTextColors>() ?? AppTextColors.standard;
    return [
      this._statusRow(context, info),

      /// Recent and starred titles open under the field; a pick fills
      /// the draft like typing would
      StreamTitlePicker(
        current: controller.titleDraft,
        problemOf: controller.titleProblemFor,
        onPick: editable ? controller.setTitle : null,
        accent: this._platform.brandColor,
        history: controller.titleHistory,
        field: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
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
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: this._errorColor(context)),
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
          ],
        ),
      ),
      if (controller.supportsDescription)
        ...this._descriptionSection(context, editable: editable),
      if (this._backend.categoryInput != StreamCategoryInput.none) ...[
        const ChannelModSectionHeader('Category'),
        if (this._backend.categoryInput == StreamCategoryInput.list)
          ...this._categoryPicker(context, info, editable: editable)
        else
          ...this._categorySection(context, info, editable: editable),
      ],
      if (this._backend.tagRules case final rules?) ...[
        const ChannelModSectionHeader('Tags'),
        StreamTagsEditor(
          key: this._tags,
          tags: controller.tagsDraft,
          rules: rules,
          onChanged: controller.canEdit ? controller.setTags : null,
          onInputChanged: (text) {
            final pending = text.trim().isNotEmpty;
            if (pending != this._tagPending) {
              this.setState(() => this._tagPending = pending);
            }
          },
          enabled: editable,
          accent: this._platform.brandColor,
          note: info.tags != null
              ? null
              : controller.canEdit
              ? '${this._platform.text} didn\'t send your current tags - '
                    'tags saved here replace the ones on ${this._platform.text}.'
              : '${this._platform.text} didn\'t send your tags.',
        ),
      ],
      if (controller.supportsContentLabels)
        ...this._contentLabelsSection(context, info, editable: editable),
      if (controller.supportsBrandedContent)
        ...this._brandedContentSection(context, editable: editable),
      if (controller.canEdit) ...this._saveSection(context),
      if (this._backend.supportsMarkers && controller.canEdit)
        ...this._markerSection(context, info),

      /// No platform marker (Kick / YouTube): the OBS chapter on its own
      /// - it needs no platform permission
      ?this._chapterOnly(context),

      ?this._raidSection(info.isLive),
    ];
  }

  /// The raid part (Twitch). Same scope bundle as the title / marker: a
  /// token without it gets the sign-in-again row at the top, not a second
  /// one here.
  Widget? _raidSection(bool? live) {
    final raid = this.widget.raid;
    if (raid == null ||
        this._platform != ChatType.Twitch ||
        !this._controller.canEdit) {
      return null;
    }
    return StreamInfoRaidSection(
      controller: raid,
      live: live,
      checkingLive: this._controller.checkingLive,
      onCheckLive: this._controller.info == null
          ? null
          : this._controller.refreshLive,
      onSignIn: () => this._signIn(signedIn: true),
    );
  }

  /// A raid on its way (or just ended) shows even while the info loads
  /// or failed to - its Cancel can't wait on `GET /channels`
  Widget? _raidInFlight() => switch (this.widget.raid?.phase) {
    TwitchRaidPhase.starting ||
    TwitchRaidPhase.pending ||
    TwitchRaidPhase.sent ||
    TwitchRaidPhase.cancelled ||
    TwitchRaidPhase.gone => this._raidSection(null),
    _ => null,
  };

  /// What a tap on "Add marker" will do, before it's tapped
  String _markerHint(StreamInfoSnapshot info, ObsChapterState obs) {
    final name = this._platform.text;
    final recording = obs == ObsChapterState.ready;
    if (info.isLive == false) {
      return recording
          ? 'Not live - only the OBS recording gets a chapter.'
          : 'Not live - $name sets markers only during a live stream.';
    }
    return switch (obs) {
      ObsChapterState.ready =>
        'Adds a $name marker and a chapter in the OBS recording.',
      ObsChapterState.notConnected =>
        'Adds a $name marker. Connected to OBS while it records, the '
            'recording gets a chapter too.',
      _ => 'Adds a $name marker.',
    };
  }

  /// The marker action (Twitch): a platform marker while live, plus an
  /// OBS chapter while OBS records - each result on its own line
  List<Widget> _markerSection(BuildContext context, StreamInfoSnapshot info) {
    final controller = this._controller;
    final outcome = controller.markerOutcome;
    return [
      const ChannelModSectionHeader('Marker'),
      NativeChatTextField(
        key: const Key('stream-info-marker-note'),
        controller: this._marker,
        enabled: !controller.markerRunning,
        hintText: 'Note (optional)',
        maxLength: kStreamMarkerNoteMaxLength,
        textInputAction: TextInputAction.done,
        applyOpticalOffset: false,
      ),
      const SizedBox(height: AppSpacing.sm),

      /// The OBS side changes with the recording (observable dashboard
      /// state) - only this part follows it
      Observer(
        builder: (context) {
          final obs = controller.obs.state;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ChannelModActionRow(
                key: const Key('stream-info-marker'),
                icon: CupertinoIcons.bookmark,
                label: 'Add marker',
                trailing: controller.markerRunning
                    ? const CupertinoActivityIndicator()
                    : null,
                onTap: controller.markerActionEnabled
                    ? () {
                        FocusScope.of(context).unfocus();
                        controller.addMarker(this._marker.text);
                      }
                    : null,
              ),
              if (outcome == null && !controller.markerRunning)
                ChannelModNote(this._markerHint(info, obs)),
            ],
          );
        },
      ),
      if (outcome != null) ...[
        if (outcome.platformOk case final ok?)
          this._outcomeLine(
            context,
            key: const Key('stream-info-marker-platform'),
            ok: ok,
            text: ok
                ? (outcome.positionSeconds == null
                      ? '${this._platform.text} marker set'
                      : '${this._platform.text} marker set at '
                            '${formatStreamPosition(outcome.positionSeconds!)}')
                : streamToolFailureText(
                    this._platform,
                    outcome.platformError ??
                        const StreamToolException(StreamToolFailure.failed),
                  ),
          ),
        if (obsChapterResultText(outcome.obs) case final text?)
          this._outcomeLine(
            context,
            key: const Key('stream-info-marker-obs'),
            ok: outcome.obs == ObsChapterResult.added,
            text: text,
          ),
      ],
    ];
  }

  /// What a tap on "Add chapter" will do (Kick / YouTube tab)
  String _chapterHint(ObsChapterState obs) => switch (obs) {
    ObsChapterState.ready =>
      'Adds a chapter to the running OBS recording (Hybrid MP4 or Hybrid '
          'MOV).',
    ObsChapterState.notRecording =>
      'OBS isn\'t recording - start a recording to add chapters.',
    ObsChapterState.paused =>
      'The recording is paused - chapters work again once it resumes.',
    ObsChapterState.unsupportedObs =>
      'This OBS can\'t add chapters (needs OBS 30.2 or newer).',
    ObsChapterState.notConnected => '',
  };

  /// The OBS chapter without a platform marker (Kick / YouTube): shown
  /// while connected to OBS, enabled while it records
  Widget _chapterSection(BuildContext context) => Observer(
    builder: (context) {
      final controller = this._controller;
      final obs = controller.obs.state;
      if (obs == ObsChapterState.notConnected) return const SizedBox.shrink();
      final outcome = controller.markerOutcome;
      return Column(
        key: const Key('stream-info-chapter-section'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ChannelModSectionHeader('OBS chapter'),
          NativeChatTextField(
            key: const Key('stream-info-marker-note'),
            controller: this._marker,
            enabled: !controller.markerRunning,
            hintText: 'Chapter name (optional)',
            maxLength: kStreamMarkerNoteMaxLength,
            textInputAction: TextInputAction.done,
            applyOpticalOffset: false,
          ),
          const SizedBox(height: AppSpacing.sm),
          ChannelModActionRow(
            key: const Key('stream-info-chapter'),
            icon: CupertinoIcons.bookmark,
            label: 'Add chapter',
            trailing: controller.markerRunning
                ? const CupertinoActivityIndicator()
                : null,
            onTap: controller.markerActionEnabled
                ? () {
                    FocusScope.of(context).unfocus();
                    controller.addMarker(this._marker.text);
                  }
                : null,
          ),
          if (outcome == null && !controller.markerRunning)
            ChannelModNote(this._chapterHint(obs)),
          if (obsChapterResultText(outcome?.obs) case final text?)
            this._outcomeLine(
              context,
              key: const Key('stream-info-marker-obs'),
              ok: outcome?.obs == ObsChapterResult.added,
              text: text,
            ),
        ],
      );
    },
  );

  Widget _outcomeLine(
    BuildContext context, {
    required Key key,
    required bool ok,
    required String text,
  }) {
    final statusColors =
        Theme.of(context).extension<AppStatusColors>() ??
        AppStatusColors.standard;
    return Padding(
      key: key,
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            ok
                ? CupertinoIcons.checkmark_circle_fill
                : CupertinoIcons.exclamationmark_circle_fill,
            size: 16.0,
            color: ok ? statusColors.live : statusColors.destructive,
          ),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: Text(text, style: Theme.of(context).textTheme.bodySmall),
          ),
        ],
      ),
    );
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

  /// YouTube's description: a multi-line field with its size in UTF-8
  /// bytes (what the 5000 limit counts) and the rule's reason once changed
  List<Widget> _descriptionSection(
    BuildContext context, {
    required bool editable,
  }) {
    final controller = this._controller;
    final max = this._backend.descriptionMaxBytes;
    final bytes = controller.descriptionBytes;
    final problem = controller.descriptionProblem;
    final textColors =
        Theme.of(context).extension<AppTextColors>() ?? AppTextColors.standard;
    return [
      const ChannelModSectionHeader('Description'),
      NativeChatTextField(
        key: const Key('stream-info-description'),
        controller: this._description,
        enabled: editable,
        minLines: 3,
        maxLines: 8,
        hintText: 'What the stream is about, links, chapters…',
        keyboardType: TextInputType.multiline,
        textInputAction: TextInputAction.newline,
        applyOpticalOffset: false,
        onChanged: controller.setDescription,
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
                      key: const Key('stream-info-description-problem'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: this._errorColor(context),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            if (max != null) ...[
              const SizedBox(width: AppSpacing.sm),
              Text(
                '$bytes / $max bytes',
                key: const Key('stream-info-description-bytes'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: bytes > max
                      ? this._errorColor(context)
                      : textColors.textTertiary,
                ),
              ),
            ],
          ],
        ),
      ),
    ];
  }

  /// YouTube's category: one row with the current category's name that
  /// opens the list YouTube hands out (assignable categories of the
  /// device's region); a pick closes it again
  List<Widget> _categoryPicker(
    BuildContext context,
    StreamInfoSnapshot info, {
    required bool editable,
  }) {
    final controller = this._controller;
    final current = controller.categoryDraft ?? info.category;
    final pending =
        controller.categoryDraft != null &&
        controller.categoryDraft != info.category;
    final open = this._categoryOpen && editable;
    return [
      this._expandRow(
        context,
        key: const Key('stream-info-category-picker'),
        textKey: const Key('stream-info-category'),
        icon: CupertinoIcons.square_grid_2x2,
        text: switch (current) {
          null => 'No category',

          /// The name comes with the list - no raw id while it's out
          _
              when controller.categoryOptions == null &&
                  controller.categoryOptionsLoading =>
            'Loading category…',
          final category => controller.categoryName(category),
        },
        pending: pending,
        expanded: open,
        onTap: editable
            ? () {
                FocusScope.of(context).unfocus();
                if (!open && controller.categoryOptionsError == null) {
                  controller.loadCategoryOptions();
                }
                this.setState(() => this._categoryOpen = !open);
              }
            : null,
      ),
      if (open) ...this._categoryOptions(context, current),
    ];
  }

  List<Widget> _categoryOptions(BuildContext context, StreamCategory? current) {
    final controller = this._controller;
    if (controller.categoryOptionsLoading) return [this._spinner()];
    if (controller.categoryOptionsError case final error?) {
      return [
        ChannelModNote(
          'The category list didn\'t load. '
          '${streamToolFailureText(this._platform, error)}',
        ),
        ChannelModActionRow(
          key: const Key('stream-info-category-retry'),
          icon: CupertinoIcons.arrow_clockwise,
          label: 'Try again',
          onTap: controller.loadCategoryOptions,
        ),
      ];
    }
    final options = controller.categoryOptions ?? const <StreamCategory>[];
    if (options.isEmpty) {
      return [
        ChannelModNote(
          '${this._platform.text} sent no categories to pick from.',
        ),
      ];
    }
    return [
      for (final category in options)
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.xs),
          child: Semantics(
            selected: category == current,
            child: ChannelModActionRow(
              key: Key('stream-info-category-${category.id}'),
              icon: category == current
                  ? CupertinoIcons.checkmark_alt_circle_fill
                  : CupertinoIcons.circle,
              label: category.name,
              onTap: () {
                this._controller.pickCategory(category);
                this.setState(() => this._categoryOpen = false);
              },
            ),
          ),
        ),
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

  /// A label / flag with the platform's own wording and a switch
  Widget _switchRow(
    BuildContext context, {
    required Key key,
    required String title,
    required String description,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
    child: MergeSemantics(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.bodyMedium),
                const SizedBox(height: 2.0),
                Text(description, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),

          /// A switch that's on but locked (read-only, saving) would
          /// look live in the platform's color otherwise
          Opacity(
            opacity: onChanged == null ? 0.5 : 1.0,
            child: Switch.adaptive(
              key: key,
              value: value,
              activeTrackColor: this._platform.brandColor,
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    ),
  );

  /// Twitch's content classification labels: one summary row (what's
  /// on, "not saved" while the switches differ from Twitch, the label
  /// Twitch sets from the category) that opens a switch per label the
  /// streamer sets
  List<Widget> _contentLabelsSection(
    BuildContext context,
    StreamInfoSnapshot info, {
    required bool editable,
  }) {
    final controller = this._controller;
    final options = this._backend.contentLabelOptions;
    final on = info.contentLabels ?? const <String>{};
    final setByPlatform = [
      for (final label in options)
        if (!label.settable && on.contains(label.id)) label,
    ];
    return [
      const SizedBox(height: AppSpacing.lg),
      this._labelsSummary(
        context,
        summary: contentLabelsSummary(options, controller.contentLabelsDraft),
        setByPlatform: setByPlatform,
        pending: controller.contentLabelsChanged,
      ),
      if (this._labelsExpanded) ...[
        const SizedBox(height: AppSpacing.xs),
        ChannelModNote(
          'Tell viewers what your stream contains - ${this._platform.text} '
          'shows these on your channel.',
        ),
        for (final label in options)
          if (label.settable)
            this._switchRow(
              context,
              key: Key('stream-info-label-${label.id}'),
              title: label.name,
              description: label.description,
              value: controller.contentLabelsDraft.contains(label.id),
              onChanged: editable
                  ? (value) => controller.setContentLabel(label.id, value)
                  : null,
            )
          else if (on.contains(label.id))
            ChannelModStatusRow(
              key: Key('stream-info-label-${label.id}'),
              icon: CupertinoIcons.info_circle,
              label: label.name,
              status: 'Set by the category',
              active: true,
            ),
      ],
    ];
  }

  /// The labels' collapsed row - tap to show / hide the switches
  Widget _labelsSummary(
    BuildContext context, {
    required String summary,
    required List<StreamContentLabel> setByPlatform,
    required bool pending,
  }) {
    final expanded = this._labelsExpanded;
    return this._expandRow(
      context,
      key: const Key('stream-info-labels-summary'),
      textKey: const Key('stream-info-labels-summary-text'),
      icon: CupertinoIcons.exclamationmark_shield,
      text: 'Content labels: $summary',
      notes: [
        for (final label in setByPlatform)
          '${label.name} · set by the category',
      ],
      pending: pending,
      expanded: expanded,
      onTap: () => this.setState(() => this._labelsExpanded = !expanded),
    );
  }

  /// A one-line summary row that opens / closes what's under it (content
  /// labels, YouTube's category list): icon, [text] with [notes] under
  /// it, "not saved" while [pending], a chevron. Null [onTap] = locked.
  Widget _expandRow(
    BuildContext context, {
    required Key key,
    required Key textKey,
    required IconData icon,
    required String text,
    List<String> notes = const [],
    required bool pending,
    required bool expanded,
    required VoidCallback? onTap,
  }) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      expanded: expanded,
      child: Pressable(
        key: key,
        haptic: true,
        onTap: onTap,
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
              Icon(icon, size: 18.0, color: theme.textTheme.bodyMedium?.color),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(text, key: textKey, style: theme.textTheme.bodyMedium),
                    for (final note in notes)
                      Text(note, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
              if (pending) ...[
                const SizedBox(width: AppSpacing.sm),
                Text('not saved', style: theme.textTheme.bodySmall),
              ],
              if (onTap != null) ...[
                const SizedBox(width: AppSpacing.xs),
                Icon(
                  expanded
                      ? CupertinoIcons.chevron_up
                      : CupertinoIcons.chevron_down,
                  size: 16.0,
                  color: theme.textTheme.bodySmall?.color,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _brandedContentSection(
    BuildContext context, {
    required bool editable,
  }) {
    final controller = this._controller;
    return [
      const ChannelModSectionHeader('Branded content'),
      this._switchRow(
        context,
        key: const Key('stream-info-branded'),
        title: 'This stream has branded content',
        description:
            'The stream has paid product placement, an endorsement or '
            'another commercial relationship.',
        value: controller.brandedContentDraft ?? false,
        onChanged: editable ? controller.setBrandedContent : null,
      ),
    ];
  }

  /// Takes a tag typed but not added along, then saves. A tag the rules
  /// refuse stops the save (the editor says why).
  void _save() {
    FocusScope.of(this.context).unfocus();
    if (!(this._tags.currentState?.commitPending() ?? true)) {
      /// The reason shows at the tag field - on a phone that's a section
      /// or two above Save
      final editor = this._tags.currentContext;
      if (editor != null) {
        Scrollable.ensureVisible(
          editor,
          alignment: 0.3,
          duration: const Duration(milliseconds: 250),
        );
      }
      return;
    }
    this._controller.save();
  }

  void _discard() {
    this._tags.currentState?.clearInput();
    this._controller.discard();
  }

  List<Widget> _saveSection(BuildContext context) {
    final controller = this._controller;

    /// A typed tag counts as an edit - Save adds it first
    final canSave =
        controller.canSave ||
        (this._tagPending &&
            controller.canEdit &&
            controller.info != null &&
            !controller.saving &&
            controller.draftsValid);
    final accent =
        this._platform.brandColor ?? Theme.of(context).colorScheme.secondary;
    return [
      const SizedBox(height: AppSpacing.lg),
      Row(
        children: [
          if ((controller.isDirty || this._tagPending) && !controller.saving)
            ChannelModInlineButton(
              key: const Key('stream-info-discard'),
              label: 'Discard',
              onTap: this._discard,
            ),
          const Spacer(),
          StreamInfoSaveButton(
            key: const Key('stream-info-save'),
            accent: accent,
            saving: controller.saving,
            onTap: canSave ? this._save : null,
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
