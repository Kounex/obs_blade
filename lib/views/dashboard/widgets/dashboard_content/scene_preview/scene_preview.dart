import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';
import 'package:mobx/mobx.dart';
import 'package:obs_blade/shared/design/design.dart';

import '../../../../../shared/general/base/icon_button.dart';
import '../../../../../shared/general/custom_expansion_tile.dart';
import '../../../../../shared/general/hive_builder.dart';
import '../../../../../shared/overlay/base_progress_indicator.dart';
import '../../../../../stores/views/canvas_view.dart';
import '../../../../../stores/views/dashboard.dart';
import '../../../../../types/enums/hive_keys.dart';
import '../../../../../types/enums/settings_keys.dart';
import '../../../../../utils/modal_handler.dart';
import '../../../../../utils/preview_transition/preview_transition_tracker.dart';
import '../../../../../utils/styling_helper.dart';
import 'preview_warning_dialog.dart';
import 'scene_preview_image.dart';
import 'studio_preview_pair.dart';

/// Hero tag shared between the inline scene preview and its fullscreen
/// route - only one [ScenePreview] is mounted at a time (regular vs.
/// streaming layout), so the tag is unique per HeroController scope
const String kScenePreviewHeroTag = 'scene-preview-hero';

/// Frames of the viewed canvas: another canvas' scene while one is viewed
/// ([CanvasViewStore]), the program scene otherwise
Uint8List? _previewBytes() {
  final canvasStore = canvasViewStoreOrNull();
  return canvasStore != null && canvasStore.isViewingOtherCanvas
      ? canvasStore.previewImageBytes
      : GetIt.instance<DashboardStore>().scenePreviewImageBytes;
}

/// The program's scene transitions - other canvases have no program to
/// transition ([CanvasViewStore])
StartPreviewTransition? _previewTransition() {
  final canvasStore = canvasViewStoreOrNull();
  if (canvasStore != null && canvasStore.isViewingOtherCanvas) return null;
  return GetIt.instance<DashboardStore>().previewTransition;
}

/// Preview and program - Studio Mode belongs to the main canvas
bool _showsStudioPair() =>
    canvasViewStoreOrNull()?.viewedCanvas == null &&
    GetIt.instance<DashboardStore>().showsStudioPair;

String _headerText() {
  final canvas = canvasViewStoreOrNull()?.viewedCanvas;
  return canvas == null
      ? _showsStudioPair()
            ? 'Preview and program'
            : 'Current OBS scene preview'
      : 'Preview · ${canvas.name} canvas';
}

/// 16:9 for the program; another canvas uses its own aspect, clamped so a
/// vertical canvas doesn't push the dashboard down by a full phone height
double _previewAspectRatio() {
  final canvas = canvasViewStoreOrNull()?.viewedCanvas;
  final aspect = canvas?.aspectRatio;
  if (aspect == null) return 16.0 / 9.0;
  return aspect.clamp(0.75, 16.0 / 9.0);
}

/// 16:9 at ~850 pt - as wide as the page on a tablet in portrait
const double _kMaxPreviewHeight = 480.0;

class ScenePreview extends StatefulWidget {
  final bool expandable;

  const ScenePreview({super.key, this.expandable = true});

  @override
  State<ScenePreview> createState() => _ScenePreviewState();
}

class _ScenePreviewState extends State<ScenePreview> {
  late bool _imageAvailable;
  bool _uiVisible = false;

  Timer? _timer;
  Timer? _startTimer;
  DashboardStore? _startedBy;

  final List<ReactionDisposer> _d = [];

  @override
  void initState() {
    super.initState();

    /// Not "false until the next change": built anew with an image already
    /// there (rotation), it would say "fetching" for good
    _imageAvailable = _previewBytes() != null;
    _d.add(
      reaction<bool>(
        (_) => _previewBytes() != null,
        (imageAvailable) => setState(() => _imageAvailable = imageAvailable),
      ),
    );

    if (!this.widget.expandable) {
      _startTimer = Timer(const Duration(milliseconds: 500), () {
        final DashboardStore store = GetIt.instance<DashboardStore>();
        if (store.shouldRequestPreviewImage) return;
        store.setShouldRequestPreviewImage(true);
        _startedBy = store;
      });
    }
  }

  /// Streaming mode shows the preview without a tile to close it - what it
  /// turned on goes off with it, or OBS would keep rendering screenshots
  /// for the closed tile of the regular dashboard
  void _stopWhatThisStarted() {
    final DashboardStore? store = _startedBy;
    if (store == null) return;
    scheduleMicrotask(() => store.setShouldRequestPreviewImage(false));
  }

  void _handleImageTap([int msToHide = 3000]) {
    if (!_uiVisible) {
      setState(() => _uiVisible = true);
      _timer = Timer(
        Duration(milliseconds: msToHide),
        () => setState(() => _uiVisible = false),
      );
    } else {
      _timer?.cancel();
      setState(() => _uiVisible = false);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _startTimer?.cancel();
    _stopWhatThisStarted();
    for (final d in _d) {
      d();
    }

    super.dispose();
  }

  void _openFullscreen() {
    _handleImageTap();

    /// Root navigator so the lightbox covers the tab shell (app / tab bar)
    /// as well - costs the [Hero] flight (different [HeroController] scope),
    /// accepted tradeoff
    Navigator.of(this.context, rootNavigator: true).push(
      PageRouteBuilder<void>(
        opaque: true,
        transitionDuration: AppMotion.medium,
        reverseTransitionDuration: AppMotion.medium,
        pageBuilder: (context, animation, secondaryAnimation) =>
            const _ScenePreviewFullscreen(),
        transitionsBuilder: (context, animation, secondaryAnimation, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }

  /// Shown for a moment after a tap on the picture
  Widget _tapControls({required Widget child}) => AnimatedOpacity(
    duration: AppMotion.medium,
    opacity: _uiVisible ? 1.0 : 0.0,
    child: IgnorePointer(ignoring: !_uiVisible, child: child),
  );

  Widget _fullscreenButton() => IconButton(
    tooltip: 'Fullscreen',
    onPressed: _uiVisible ? _openFullscreen : null,
    icon: const Padding(
      padding: EdgeInsets.all(12.0),
      child: Icon(CupertinoIcons.fullscreen, color: Colors.white),
    ),
  );

  Widget _fullscreenBar() => _tapControls(
    child: Align(
      alignment: Alignment.bottomCenter,
      child: Container(
        height: 64.0,
        alignment: Alignment.bottomRight,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.transparent, Colors.black.withValues(alpha: 0.7)],
          ),
        ),
        child: _fullscreenButton(),
      ),
    ),
  );

  /// Studio Mode's pictures can be 80 pt tall - the bar would cover them.
  /// In the middle between the two, away from streaming mode's overlays in
  /// the corners; [corner] when that's where the upper one's name is
  Widget _pairFullscreenButton({required bool corner}) => _tapControls(
    child: Align(
      alignment: corner ? Alignment.bottomRight : Alignment.center,
      child: Padding(
        padding: EdgeInsets.only(
          right: corner ? AppSpacing.xs : 0.0,
          bottom:
              StudioPreviewPair.captionHeightOf(this.context) +
              (corner ? AppSpacing.xs : 0.0),
        ),
        child: SizedBox.square(
          dimension: 44.0,
          child: IconButton(
            tooltip: 'Fullscreen',
            style: IconButton.styleFrom(
              backgroundColor: Colors.black.withValues(alpha: 0.6),
            ),
            onPressed: _uiVisible ? _openFullscreen : null,
            icon: const Icon(
              CupertinoIcons.fullscreen,
              color: Colors.white,
              size: 20.0,
            ),
          ),
        ),
      ),
    ),
  );

  /// Built inside the [HiveBuilder]s below: the studio settings decide what
  /// it shows
  Widget _preview(Axis? studioAxis) {
    return GestureDetector(
      onTap: _imageAvailable
          ? () {
              _handleImageTap();
            }
          : null,
      child: Observer(
        builder: (context) => _PreviewFrame(
          pair: _showsStudioPair(),
          pairAxis: studioAxis,
          onPairTap: _imageAvailable ? _handleImageTap : null,

          /// Fixed 16:9 frame (matches the [ScenePreviewMock] stand-in shown
          /// in dashboard customisation) instead of sizing from the fetched
          /// image's own intrinsic height - that made the pane grow from the
          /// "fetching" placeholder's arbitrary 150px up to the real image's
          /// natural size once decoded, visibly ballooning open before
          /// settling. A stable aspect keeps the expand animation's target
          /// size constant from the first frame
          aspectRatio: _previewAspectRatio(),
          controls: _imageAvailable ? _fullscreenBar() : null,
          pairControls: _imageAvailable
              ? (axis) => _pairFullscreenButton(corner: axis == Axis.vertical)
              : null,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(width: double.infinity, color: Colors.black),
              AnimatedSwitcher(
                duration: AppMotion.slow,
                child: _imageAvailable
                    ? Hero(
                        tag: kScenePreviewHeroTag,
                        child: Observer(
                          builder: (context) {
                            /// This Observer reacts to the same field as the
                            /// [_imageAvailable] reaction that gates this
                            /// branch, so a re-request nulling the bytes can
                            /// be observed here a frame before that reaction's
                            /// setState swaps the branch away - null-safe
                            /// instead of force-unwrapping
                            final Uint8List? bytes = _previewBytes();
                            if (bytes == null) return const SizedBox.shrink();

                            return ScenePreviewImage(
                              bytes: bytes,
                              transition: _previewTransition(),
                            );
                          },
                        ),
                      )
                    : Center(
                        key: const ValueKey('fetching-preview'),
                        child: BaseProgressIndicator(
                          text: 'Fetching preview...',
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    DashboardStore dashboardStore = GetIt.instance<DashboardStore>();

    if (!this.widget.expandable) {
      return HiveBuilder<dynamic>(
        hiveKey: HiveKeys.Settings,
        rebuildKeys: const [SettingsKeys.ExposeStudioControls],
        builder: (context, settingsBox, child) => _preview(null),
      );
    }

    return HiveBuilder<dynamic>(
      hiveKey: HiveKeys.Settings,
      rebuildKeys: const [
        SettingsKeys.DontShowPreviewWarning,
        SettingsKeys.ExposeScenePreview,
        SettingsKeys.ExposeStudioControls,
        SettingsKeys.StudioPreviewStacked,
      ],
      builder: (context, settingsBox, child) =>
          settingsBox.get(
            SettingsKeys.ExposeScenePreview.name,
            defaultValue: true,
          )
          ? _StackingChoice(
              builder: (context, canStack) => CustomExpansionTile(
                headerText: _headerText(),

                /// The button is as tall as the whole header, so its padding
                /// goes
                headerPadding: EdgeInsets.symmetric(
                  horizontal: AppSpacing.xl,
                  vertical: canStack ? 2.0 : AppSpacing.md,
                ),
                trailing: canStack
                    ? _StackingButton(settingsBox: settingsBox)
                    : null,

                /// Open exactly while screenshots are requested - also after
                /// the layout was rebuilt (rotation, split view)
                expanded: dashboardStore.shouldRequestPreviewImage,
                onToggle: (expand) {
                  void onExpand() =>
                      dashboardStore.setShouldRequestPreviewImage(expand);
                  !settingsBox.get(
                            SettingsKeys.DontShowPreviewWarning.name,
                            defaultValue: false,
                          ) &&
                          expand
                      ? ModalHandler.showBaseDialog(
                          context: context,
                          dialogWidget: PreviewWarningDialog(
                            onOk: (checked) {
                              settingsBox.put(
                                SettingsKeys.DontShowPreviewWarning.name,
                                checked,
                              );
                              onExpand();
                            },
                          ),
                        )
                      : onExpand();
                },
                expandedBody: ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.md),

                  /// On large screens the card can be much wider than a
                  /// useful preview (and a vertical canvas much taller) -
                  /// the image stays in the middle then
                  child: ColoredBox(
                    color: Colors.black,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Center(
                          heightFactor: 1.0,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxHeight: _maxPreviewHeight(context),
                            ),
                            child: _preview(
                              canStack
                                  ? _studioAxis(settingsBox)
                                  : Axis.horizontal,
                            ),
                          ),
                        ),
                        if (_showsStudioPair()) const _SameSceneNote(),
                      ],
                    ),
                  ),
                ),
              ),
            )
          : const SizedBox(),
    );
  }
}

double _maxPreviewHeight(BuildContext context) =>
    MediaQuery.sizeOf(context).width > StylingHelper.max_width_mobile
    ? _kMaxPreviewHeight
    : double.infinity;

/// Says whether the open card's two pictures get bigger on top of each
/// other. On a wide one the height is the limit and they would shrink -
/// there they stay side by side
class _StackingChoice extends StatelessWidget {
  final Widget Function(BuildContext context, bool canStack) builder;

  const _StackingChoice({required this.builder});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final bool biggerStacked =
          studioPairLayout(
            BoxConstraints(
              maxWidth: constraints.maxWidth,
              maxHeight: _maxPreviewHeight(context),
            ),
            captionHeight: StudioPreviewPair.captionHeightOf(context),
          ).axis ==
          Axis.vertical;
      return Observer(
        builder: (context) => this.builder(
          context,
          biggerStacked &&
              GetIt.instance<DashboardStore>().shouldRequestPreviewImage &&
              _showsStudioPair(),
        ),
      );
    },
  );
}

/// The same scene in preview and program: a screenshot of a scene is always
/// its latest state, also where OBS still sends out the version from before
/// the edit (docs/obs-protocol-gotchas.md). Whether OBS does is a setting
/// that can't be read, hence "may".
///
/// Both have the same scene for a moment in every transition as well - only
/// counts once that settled
class _SameSceneNote extends StatefulWidget {
  const _SameSceneNote();

  @override
  State<_SameSceneNote> createState() => _SameSceneNoteState();
}

class _SameSceneNoteState extends State<_SameSceneNote> {
  late final ReactionDisposer _d;
  Timer? _settling;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    final DashboardStore store = GetIt.instance<DashboardStore>();
    _d = reaction<bool>(
      (_) =>
          _showsStudioPair() &&
          !store.sceneTransitionRunning &&
          store.activeSceneName != null &&
          store.activeSceneName == store.studioModePreviewSceneName,
      (same) {
        _settling?.cancel();
        if (same) {
          _settling = Timer(
            const Duration(seconds: 1),
            () => setState(() => _visible = true),
          );
        } else if (_visible) {
          setState(() => _visible = false);
        }
      },
      fireImmediately: true,
    );
  }

  @override
  void dispose() {
    _d();
    _settling?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedSize(
    duration: AppMotion.medium,
    child: !_visible
        ? const SizedBox(width: double.infinity)
        : Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.sm,
              0.0,
              AppSpacing.sm,
              AppSpacing.sm,
            ),
            child: Text(
              'Program may show edits before they\'re live',
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: Colors.white70),
            ),
          ),
  );
}

Axis _studioAxis(Box<dynamic> settingsBox) =>
    settingsBox.get(SettingsKeys.StudioPreviewStacked.name, defaultValue: false)
        as bool
    ? Axis.vertical
    : Axis.horizontal;

/// Side by side or on top of each other (bigger, but twice as tall)
class _StackingButton extends StatelessWidget {
  final Box<dynamic> settingsBox;

  const _StackingButton({required this.settingsBox});

  @override
  Widget build(BuildContext context) {
    final bool stacked = _studioAxis(this.settingsBox) == Axis.vertical;
    return SizedBox.square(
      dimension: 44.0,
      child: IconButton(
        tooltip: stacked ? 'Show side by side' : 'Show on top of each other',
        padding: EdgeInsets.zero,
        onPressed: () => this.settingsBox.put(
          SettingsKeys.StudioPreviewStacked.name,
          !stacked,
        ),
        icon: Icon(
          stacked
              ? CupertinoIcons.square_split_2x1
              : CupertinoIcons.square_split_1x2,
          size: 20.0,
        ),
      ),
    );
  }
}

/// The picture ([child], fixed [aspectRatio]) or Studio Mode's two, with the
/// [controls] on top
class _PreviewFrame extends StatelessWidget {
  final bool pair;
  final Axis? pairAxis;
  final VoidCallback? onPairTap;
  final double aspectRatio;
  final Widget? controls;
  final Widget Function(Axis axis)? pairControls;
  final Widget child;

  const _PreviewFrame({
    required this.pair,
    required this.pairAxis,
    required this.onPairTap,
    required this.aspectRatio,
    required this.controls,
    required this.pairControls,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final Widget? controls = this.controls;
    return this.pair
        ? StudioPreviewPair(
            axis: this.pairAxis,
            onTap: this.onPairTap == null ? null : (_) => this.onPairTap!(),
            overlay: this.pairControls,
          )
        : AspectRatio(
            aspectRatio: this.aspectRatio,
            child: Stack(
              fit: StackFit.expand,
              children: [this.child, ?controls],
            ),
          );
  }
}

/// Fullscreen variant of the scene preview - pushed on the root navigator so
/// the lightbox covers the whole shell chrome (tab bar included). The [Hero]
/// flight from the inline preview does not survive the navigator switch -
/// the fade transition carries the motion instead. Mirrors the chrome of
/// [ModalHandler.showFullscreen] (black surface + close button).
class _ScenePreviewFullscreen extends StatefulWidget {
  const _ScenePreviewFullscreen();

  @override
  State<_ScenePreviewFullscreen> createState() =>
      _ScenePreviewFullscreenState();
}

class _ScenePreviewFullscreenState extends State<_ScenePreviewFullscreen> {
  /// Studio Mode: the picture that was tapped, null shows both
  StudioPane? _only;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Observer(
            builder: (context) => _showsStudioPair()
                ? SafeArea(
                    child: Center(
                      child: StudioPreviewPair(
                        only: _only,
                        onTap: (pane) =>
                            setState(() => _only = _only == null ? pane : null),
                      ),
                    ),
                  )
                : Hero(
                    tag: kScenePreviewHeroTag,
                    child: Observer(
                      builder: (context) {
                        final Uint8List? bytes = _previewBytes();
                        if (bytes == null) return const SizedBox.shrink();
                        return ScenePreviewImage(
                          bytes: bytes,
                          transition: _previewTransition(),
                        );
                      },
                    ),
                  ),
          ),
          Positioned(
            top: 12.0 + MediaQuery.paddingOf(context).top,
            right: 12.0 + MediaQuery.paddingOf(context).right,
            child: BaseIconButton(
              backgroundColor: Colors.transparent,
              onTap: () => Navigator.of(context).pop(),
              icon: CupertinoIcons.clear,
            ),
          ),
        ],
      ),
    );
  }
}
