import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:mobx/mobx.dart';
import 'package:obs_blade/shared/design/design.dart';
import 'package:obs_blade/shared/general/hive_builder.dart';
import 'package:obs_blade/views/dashboard/screenshot_preview.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/dashboard_content.dart';
import 'package:obs_blade/views/dashboard/widgets/dashboard_content/dashboard_content_streaming.dart';

import '../../models/connection.dart';
import '../../shared/dialogs/confirmation.dart';
import '../../stores/shared/network.dart';
import '../../stores/views/canvas_view.dart';
import '../../stores/views/dashboard.dart';
import '../../stores/views/stream_service.dart';
import '../../types/enums/hive_keys.dart';
import '../../types/enums/settings_keys.dart';
import '../../utils/modal_handler.dart';
import '../../utils/routing_helper.dart';
import '../../utils/styling_helper.dart';
import 'widgets/dialogs/save_edit_connection.dart';
import 'widgets/dashboard_toasts.dart';
import 'widgets/remote_access/remote_update.dart';
import 'widgets/status_app_bar/status_app_bar.dart';

/// InheritedWidget [DashBoardScroll] is used to expose the ScrollController
/// which is being used for the main ListView in Dashboard to the descendant
/// Widgets - could be put inside the DashboardStore but I want to avoid
/// putting Flutter specific classes inside my stores
@Deprecated(
  'Don\'t necessary anymore since we expose a [ScrollController] from the Navigators used for the tabs since we want to scroll or route back if a user taps on the tab - therefore we can access the [ScrollController] from the [ModalRoute] settings argument',
)
class DashboardScroll extends InheritedWidget {
  final ScrollController scrollController = ScrollController();

  DashboardScroll({super.key, required super.child});

  static DashboardScroll of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DashboardScroll>()!;

  @override
  bool updateShouldNotify(DashboardScroll oldWidget) =>
      oldWidget.scrollController != this.scrollController;
}

class DashboardView extends StatefulWidget {
  const DashboardView({super.key});

  @override
  _DashboardViewState createState() => _DashboardViewState();
}

class _DashboardViewState extends State<DashboardView>
    with WidgetsBindingObserver {
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;

  final ValueListenable<Box<dynamic>> _previewSettings =
      Hive.box(HiveKeys.Settings.name).listenable(
        keys: [
          SettingsKeys.ExposeScenePreview.name,
          SettingsKeys.StreamingMode.name,
        ],
      );

  /// Preview switched off in the settings while it was open (or streaming
  /// mode, which showed it regardless, left afterwards): its card is
  /// gone, so nothing else would stop OBS from rendering screenshots for
  /// it
  void _stopHiddenPreview() {
    final Box<dynamic> settings = _previewSettings.value;
    bool flag(SettingsKeys key, bool defaultValue) =>
        settings.get(key.name, defaultValue: defaultValue) as bool;
    if (!flag(SettingsKeys.ExposeScenePreview, true) &&
        !flag(SettingsKeys.StreamingMode, false)) {
      GetIt.instance<DashboardStore>().setShouldRequestPreviewImage(false);
    }
  }

  @override
  void initState() {
    super.initState();
    _previewSettings.addListener(_stopHiddenPreview);

    /// Resume / network-back fast path for the connection check - without
    /// it a socket that died in the background only gets noticed on the
    /// next periodic tick
    WidgetsBinding.instance.addObserver(this);
    _connectivitySubscription = Connectivity().onConnectivityChanged.listen((
      results,
    ) {
      if (!results.contains(ConnectivityResult.none)) {
        /// Also switches LAN <-> remote relay right away for a paired
        /// connection (Wi-Fi gone / back)
        GetIt.instance<DashboardStore>().onNetworkChanged(results);
      }
    });

    /// Since GetIt exposes stores in a global manner and I want a view
    /// store to be clean once a view is entered / inititalized, we need to
    /// reset them on every view (just in initState)
    GetIt.instance.resetLazySingleton<DashboardStore>();

    /// Initiate the [DashboardStore] object by initiating socket listeners
    /// and first calls etc.
    GetIt.instance<DashboardStore>().init();

    /// Same per-view lifetime for the canvas switch (view-only, reads the
    /// DashboardStore it was just paired with)
    GetIt.instance.resetLazySingleton<CanvasViewStore>();
    GetIt.instance<CanvasViewStore>().init();
    GetIt.instance.resetLazySingleton<StreamServiceStore>();
    GetIt.instance<StreamServiceStore>().init();

    when(
      (_) =>
          GetIt.instance<NetworkStore>().activeSession!.connection.name == null,
      () => this._afterRouteSettles(() => _saveConnectionDialog(context)),
    );

    /// A paired PC with an older OBS Blade Remote: told once per release,
    /// after the dashboard is up (an unsaved connection is never paired,
    /// so this doesn't meet the save dialog)
    final Connection connection =
        GetIt.instance<NetworkStore>().activeSession!.connection;
    if (connection.hasRemote) {
      this._afterRouteSettles(
        () => promptRemoteBridgeUpdate(context, connection),
      );
    }

    when(
      (_) => GetIt.instance<NetworkStore>().obsTerminated,
      () => SchedulerBinding.instance.addPostFrameCallback(
        (_) => Navigator.of(context).pushReplacementNamed(
          HomeTabRoutingKeys.Landing.route,
          arguments: ModalRoute.of(context)!.settings.arguments,
        ),
      ),
    );

    reaction(
      (_) =>
          GetIt.instance<DashboardStore>().manualScreenshotImageBytes != null,
      (_) => ModalHandler.showFullscreen(
        context: context,
        content: ScreenshotPreview(
          screenshotPath: GetIt.instance<DashboardStore>().screenshotPath,
          screenshot:
              GetIt.instance<DashboardStore>().manualScreenshotImageBytes!,
        ),
      ),
    );
  }

  /// Don't fire a dialog mid route transition - wait until the push
  /// animation has completed (fall back to the next frame if there is no
  /// route animation at all)
  void _afterRouteSettles(void Function() action) {
    void run() => SchedulerBinding.instance.addPostFrameCallback((_) {
      if (this.mounted) action();
    });

    final Animation<double>? routeAnimation = ModalRoute.of(
      this.context,
    )?.animation;
    if (routeAnimation == null ||
        routeAnimation.status == AnimationStatus.completed) {
      run();
    } else {
      void listener(AnimationStatus status) {
        if (status == AnimationStatus.completed) {
          routeAnimation.removeStatusListener(listener);
          run();
        }
      }

      routeAnimation.addStatusListener(listener);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      GetIt.instance<DashboardStore>().checkConnectionNow();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _connectivitySubscription?.cancel();
    GetIt.instance<DashboardStore>().disposeListeners();
    _previewSettings.removeListener(_stopHiddenPreview);
    GetIt.instance<CanvasViewStore>().dispose();
    GetIt.instance<StreamServiceStore>().dispose();
    super.dispose();
  }

  void _saveConnectionDialog(BuildContext context) {
    ModalHandler.showBaseDialog(
      context: context,
      dialogWidget: ConfirmationDialog(
        title: 'Save Connection',
        body:
            'Do you want to save this connection? You can do it later as well!\n\n(Tap the icon at the top right and select “Save / Edit Connection”)',
        onOk: (_) {
          Future.delayed(
            ModalHandler.transitionDelayDuration,
            () => ModalHandler.showBaseDialog(
              context: context,
              dialogWidget: const SaveEditConnectionDialog(),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    /// Opaque page: the Cupertino page transition slides this route over
    /// the previous one - without a background of its own the old route
    /// shows through (CupertinoScaffold painted this until 2026-11-08)
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Stack(
        alignment: Alignment.topCenter,
        children: [
          HiveBuilder<dynamic>(
            hiveKey: HiveKeys.Settings,
            rebuildKeys: const [SettingsKeys.StreamingMode],
            builder: (context, settingsBox, child) => Observer(
              builder: (context) => CustomScrollView(
                physics:
                    settingsBox.get(
                      SettingsKeys.StreamingMode.name,
                      defaultValue: false,
                    )
                    ? const NeverScrollableScrollPhysics()
                    : StylingHelper.platformAwareScrollPhysics,
                controller:
                    ModalRoute.of(context)!.settings.arguments
                        as ScrollController,
                slivers: [
                  const StatusAppBar(),
                  settingsBox.get(
                        SettingsKeys.StreamingMode.name,
                        defaultValue: false,
                      )
                      ? const DashboardContentStreaming()
                      : const DashboardContent(),
                ],
              ),
            ),
          ),
          Positioned(
            /// Anchored below the status app bar's full occupied height
            /// (55pt bar + LIVE/REC status cluster + safe-area top) so the
            /// toasts never cover the pills row
            top:
                MediaQuery.paddingOf(context).top +
                GlassBar.minContentHeight +
                kStatusClusterHeight,
            left: 0.0,
            right: 0.0,
            child: const DashboardToasts(),
          ),
        ],
      ),
    );
  }
}
