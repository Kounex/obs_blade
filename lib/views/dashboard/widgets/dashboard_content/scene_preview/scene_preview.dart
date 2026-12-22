import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:get_it/get_it.dart';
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

String _headerText() {
  final canvas = canvasViewStoreOrNull()?.viewedCanvas;
  return canvas == null
      ? 'Current OBS scene preview'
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

  @override
  Widget build(BuildContext context) {
    DashboardStore dashboardStore = GetIt.instance<DashboardStore>();

    final Widget preview = GestureDetector(
      onTap: _imageAvailable
          ? () {
              _handleImageTap();
            }
          : null,
      child: Observer(
        builder: (context) => AspectRatio(
          /// Fixed 16:9 frame (matches the [ScenePreviewMock] stand-in shown
          /// in dashboard customisation) instead of sizing from the fetched
          /// image's own intrinsic height - that made the pane grow from the
          /// "fetching" placeholder's arbitrary 150px up to the real image's
          /// natural size once decoded, visibly ballooning open before
          /// settling. A stable aspect keeps the expand animation's target
          /// size constant from the first frame
          aspectRatio: _previewAspectRatio(),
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
              if (_imageAvailable)
                AnimatedOpacity(
                  duration: AppMotion.medium,
                  opacity: _uiVisible ? 1.0 : 0.0,
                  child: IgnorePointer(
                    ignoring: !_uiVisible,
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: Container(
                        height: 64.0,
                        alignment: Alignment.bottomRight,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.transparent,
                              Colors.black.withValues(alpha: 0.7),
                            ],
                          ),
                        ),
                        child: IconButton(
                          onPressed: _uiVisible
                              ? () {
                                  _handleImageTap();

                                  /// Root navigator so the lightbox covers the
                                  /// tab shell (app / tab bar) as well - costs
                                  /// the [Hero] flight (different
                                  /// [HeroController] scope), accepted tradeoff
                                  Navigator.of(
                                    context,
                                    rootNavigator: true,
                                  ).push(
                                    PageRouteBuilder<void>(
                                      opaque: true,
                                      transitionDuration: AppMotion.medium,
                                      reverseTransitionDuration:
                                          AppMotion.medium,
                                      pageBuilder:
                                          (
                                            context,
                                            animation,
                                            secondaryAnimation,
                                          ) => const _ScenePreviewFullscreen(),
                                      transitionsBuilder:
                                          (
                                            context,
                                            animation,
                                            secondaryAnimation,
                                            child,
                                          ) => FadeTransition(
                                            opacity: animation,
                                            child: child,
                                          ),
                                    ),
                                  );
                                }
                              : null,
                          icon: const Padding(
                            padding: EdgeInsets.all(12.0),
                            child: Icon(
                              CupertinoIcons.fullscreen,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    if (!this.widget.expandable) {
      return preview;
    }

    return HiveBuilder<dynamic>(
      hiveKey: HiveKeys.Settings,
      rebuildKeys: const [
        SettingsKeys.DontShowPreviewWarning,
        SettingsKeys.ExposeScenePreview,
      ],
      builder: (context, settingsBox, child) =>
          settingsBox.get(
            SettingsKeys.ExposeScenePreview.name,
            defaultValue: true,
          )
          ? Observer(
              builder: (context) => CustomExpansionTile(
                headerText: _headerText(),
                headerPadding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xl,
                  vertical: AppSpacing.md,
                ),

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
                    child: Center(
                      heightFactor: 1.0,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight:
                              MediaQuery.sizeOf(context).width >
                                  StylingHelper.max_width_mobile
                              ? _kMaxPreviewHeight
                              : double.infinity,
                        ),
                        child: preview,
                      ),
                    ),
                  ),
                ),
              ),
            )
          : const SizedBox(),
    );
  }
}

/// Fullscreen variant of the scene preview - pushed on the root navigator so
/// the lightbox covers the whole shell chrome (tab bar included). The [Hero]
/// flight from the inline preview does not survive the navigator switch -
/// the fade transition carries the motion instead. Mirrors the chrome of
/// [ModalHandler.showFullscreen] (black surface + close button).
class _ScenePreviewFullscreen extends StatelessWidget {
  const _ScenePreviewFullscreen();

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Hero(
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
