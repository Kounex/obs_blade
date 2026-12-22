import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';
import 'package:obs_blade/utils/overlay_handler.dart';

import '../../../../models/connection.dart';
import '../../../../shared/design/design.dart';
import '../../../../shared/dialogs/confirmation.dart';
import '../../../../shared/general/app_bar_actions.dart';
import '../../../../shared/general/hive_builder.dart';
import '../../../../shared/overlay/base_progress_indicator.dart';
import '../../../../stores/pro_store.dart';
import '../../../../stores/shared/network.dart';
import '../../../../stores/views/canvas_view.dart';
import '../../../../stores/views/dashboard.dart';
import '../../../../stores/views/remote_access.dart';
import '../../../../types/enums/hive_keys.dart';
import '../../../../types/enums/request_batch_type.dart';
import '../../../../types/enums/request_type.dart';
import '../../../../types/enums/settings_keys.dart';
import '../../../../utils/modal_handler.dart';
import '../../../../utils/routing_helper.dart';
import '../../../../utils/network_helper.dart';
import '../../services/record_stream.dart';
import '../dashboard_content/stream_destination/stream_destination_sheet.dart';
import '../dialogs/save_edit_connection.dart';
import '../remote_access/remote_access_sheet.dart';

class GeneralActions extends StatelessWidget {
  const GeneralActions({super.key});

  /// Tests answer the relay with a fake
  @visibleForTesting
  static RemoteAccessStore Function() createRemoteAccessStore =
      RemoteAccessStore.new;

  /// Remote access (Pro) for the active session's connection.
  static void openRemoteAccess(BuildContext context) {
    final NetworkStore networkStore = GetIt.instance<NetworkStore>();
    final session = networkStore.activeSession;
    if (session == null) return;
    final bool tablet = MediaQuery.sizeOf(context).shortestSide >= 600;

    /// Created once, outside the builder: the sheet re-runs its builder
    /// when a drag starts / ends - a store made in there was a fresh,
    /// never-refreshed one each time ("Checking" forever, dogfood
    /// 2026-11-09)
    final RemoteAccessStore store = createRemoteAccessStore();
    ModalHandler.showBaseBottomSheet(
      context: context,
      height: BaseSheetHeight.tall,
      builder: (sheetContext) => RemoteAccessSheet(
        connection: session.connection,
        saved: session.connection.name != null && session.connection.isInBox,
        isPro: GetIt.instance<ProStore>().isPro,
        store: store,
        deviceName: Platform.isIOS
            ? (tablet ? 'iPad' : 'iPhone')
            : Platform.isAndroid
            ? (tablet ? 'Android tablet' : 'Android phone')
            : Platform.operatingSystem,
        platform: Platform.isIOS
            ? 'ios'
            : Platform.isAndroid
            ? 'android'
            : Platform.operatingSystem,
        onGetPro: () {
          Navigator.of(sheetContext).pop();
          Navigator.of(context).pushNamed(HomeTabRoutingKeys.Pro.route);
        },

        /// Saving is a step of the setup, not a detour: once the
        /// connection is saved, the sheet comes back to set up
        onSaveConnection: () async {
          Navigator.of(sheetContext).pop();
          await ModalHandler.showBaseDialog(
            context: context,
            dialogWidget: const SaveEditConnectionDialog(newConnection: true),
          );
          final saved = networkStore.activeSession?.connection;
          if (context.mounted &&
              saved != null &&
              saved.name != null &&
              saved.isInBox) {
            GeneralActions.openRemoteAccess(context);
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    NetworkStore networkStore = GetIt.instance<NetworkStore>();
    DashboardStore dashboardStore = GetIt.instance<DashboardStore>();

    return HiveBuilder<Connection>(
      hiveKey: HiveKeys.SavedConnections,
      builder: (context, savedConnectionsBox, child) {
        bool newConnection =
            networkStore.activeSession?.connection.name == null;
        return HiveBuilder<dynamic>(
          hiveKey: HiveKeys.Settings,
          rebuildKeys: const [
            SettingsKeys.ExposeStreamingControls,
            SettingsKeys.ExposeRecordingControls,
            SettingsKeys.DontShowHidingScenesWarning,
            SettingsKeys.DontShowRecordStartMessage,
            SettingsKeys.DontShowRecordStopMessage,
            SettingsKeys.DontShowStreamStartMessage,
            SettingsKeys.DontShowStreamStopMessage,
          ],
          builder: (context, settingsBox, child) => Observer(
            builder: (context) => StaleGuard(
              child: AppBarActions(
                actions: [
                  if (!settingsBox.get(
                    SettingsKeys.ExposeStreamingControls.name,
                    defaultValue: false,
                  ))
                    AppBarActionEntry(
                      title:
                          '${dashboardStore.isLive ? 'Stop' : 'Start'} Streaming',
                      leadingIcon: CupertinoIcons.dot_radiowaves_left_right,
                      onAction: () =>
                          RecordStreamService.triggerStreamStartStop(
                            context,
                            dashboardStore.isLive,
                            settingsBox.get(
                              SettingsKeys.DontShowStreamStartMessage.name,
                              defaultValue: false,
                            ),
                            settingsBox.get(
                              SettingsKeys.DontShowStreamStopMessage.name,
                              defaultValue: false,
                            ),
                          ),
                    ),
                  AppBarActionEntry(
                    title: 'Stream Destination',
                    leadingIcon: CupertinoIcons.antenna_radiowaves_left_right,
                    onAction: () => StreamDestinationSheet.open(context),
                  ),
                  if (!settingsBox.get(
                    SettingsKeys.ExposeRecordingControls.name,
                    defaultValue: false,
                  )) ...[
                    AppBarActionEntry(
                      title:
                          '${dashboardStore.isRecording ? 'Stop' : 'Start'} Recording',
                      leadingIcon: CupertinoIcons.recordingtape,
                      onAction: () =>
                          RecordStreamService.triggerRecordStartStop(
                            context,
                            dashboardStore.isRecording,
                            settingsBox.get(
                              SettingsKeys.DontShowRecordStartMessage.name,
                              defaultValue: false,
                            ),
                            settingsBox.get(
                              SettingsKeys.DontShowRecordStopMessage.name,
                              defaultValue: false,
                            ),
                          ),
                    ),
                    AppBarActionEntry(
                      title:
                          '${dashboardStore.isRecordingPaused ? 'Resume' : 'Pause'} Recording',
                      leadingIcon: CupertinoIcons.playpause_fill,
                      onAction: dashboardStore.isRecording
                          ? () => dashboardStore.sendMutation(
                              RequestType.ToggleRecordPause,
                              label: 'Recording pause/resume',
                            )
                          : null,
                    ),
                    if (dashboardStore.supportsRequest(
                      RequestType.SplitRecordFile,
                    ))
                      AppBarActionEntry(
                        title: 'Split Recording File',
                        leadingIcon: CupertinoIcons.scissors,
                        onAction: dashboardStore.isRecording
                            ? () => dashboardStore.sendMutation(
                                RequestType.SplitRecordFile,
                                label: 'Split recording',
                              )
                            : null,
                      ),
                    if (dashboardStore.supportsRequest(
                      RequestType.CreateRecordChapter,
                    ))
                      AppBarActionEntry(
                        title: 'Add Chapter Marker',
                        leadingIcon: CupertinoIcons.bookmark_fill,
                        onAction: dashboardStore.isRecording
                            ? () => dashboardStore.sendMutation(
                                RequestType.CreateRecordChapter,
                                label: 'Chapter marker',
                              )
                            : null,
                      ),
                  ],
                  if (!settingsBox.get(
                    SettingsKeys.ExposeReplayBufferControls.name,
                    defaultValue: false,
                  )) ...[
                    AppBarActionEntry(
                      title:
                          '${dashboardStore.isReplayBufferActive ? 'Stop' : 'Start'} Replay Buffer',
                      leadingIcon: CupertinoIcons.reply_thick_solid,
                      onAction: () {
                        if (dashboardStore.isReplayBufferActive) {
                          OverlayHandler.showStatusOverlay(
                            showDuration: const Duration(seconds: 10),
                            context: context,
                            content: BaseProgressIndicator(
                              text: 'Stopping Replay Buffer...',
                            ),
                          );
                        }
                        dashboardStore.sendMutation(
                          RequestType.ToggleReplayBuffer,
                          label: 'Replay buffer start/stop',
                        );
                      },
                    ),
                    AppBarActionEntry(
                      title: 'Save Replay Buffer',
                      leadingIcon: CupertinoIcons.arrow_down_doc_fill,
                      onAction: dashboardStore.isReplayBufferActive
                          ? () => dashboardStore.sendMutation(
                              RequestType.SaveReplayBuffer,
                              label: 'Save replay buffer',
                            )
                          : null,
                    ),
                  ],
                  AppBarActionEntry(
                    title:
                        '${dashboardStore.isVirtualCamActive ? 'Stop' : 'Start'} Virtual Camera',
                    leadingIcon: CupertinoIcons.camera_on_rectangle_fill,
                    onAction: () {
                      dashboardStore.sendMutation(
                        RequestType.ToggleVirtualCam,
                        label: 'Virtual cam start/stop',
                      );
                    },
                  ),
                  AppBarActionEntry(
                    title: 'Take OBS Screenshot',
                    leadingIcon: CupertinoIcons.square_stack_3d_down_right_fill,
                    onAction: () {
                      /// Intentionally having a different file format used for
                      /// the [imageFormat] field for the request and the one
                      /// used as the extension for the file. If we can, we want
                      /// to save screenshots as pngs as OBS is doing it, but
                      /// when doing so here, transparency is used correctly
                      /// which OBS does not do... so I'm rather doing it like
                      /// OBS itself is doing it (using png but without transparency)
                      /// to deliver the same experience
                      ///
                      /// We also have to do this request in this batch format
                      /// due to API inconsistency -> check the comment of
                      /// [RequestBatchType.Screenshot]
                      ///
                      /// The scene the dashboard shows: another canvas' scene
                      /// while one is viewed (by UUID - names can repeat
                      /// across canvases), the program / studio preview one
                      /// otherwise
                      final String? canvasSceneUuid =
                          canvasViewStoreOrNull()?.isViewingOtherCanvas == true
                          ? canvasViewStoreOrNull()?.selectedSceneUuid
                          : null;
                      final Map<String, dynamic> source =
                          canvasSceneUuid != null
                          ? {'sourceUuid': canvasSceneUuid}
                          : {
                              'sourceName':
                                  Hive.box(HiveKeys.Settings.name).get(
                                        SettingsKeys.ExposeStudioControls.name,
                                        defaultValue: false,
                                      ) &&
                                      dashboardStore.studioMode
                                  ? dashboardStore.studioModePreviewSceneName
                                  : dashboardStore.activeSceneName,
                            };
                      dashboardStore.sendBatchMutation(
                        RequestBatchType.Screenshot,
                        label: 'Screenshot',
                        [
                          RequestBatchObject(RequestType.SaveSourceScreenshot, {
                            ...source,
                            'imageFilePath': dashboardStore.screenshotPath,
                            'imageFormat': dashboardStore.previewFileFormat,
                            'imageCompressionQuality': -1,
                          }),
                          RequestBatchObject(RequestType.GetSourceScreenshot, {
                            ...source,
                            'imageFormat': dashboardStore.previewFileFormat,
                            'imageCompressionQuality': -1,
                          }),
                        ],
                      );
                    },
                  ),
                  AppBarActionEntry(
                    title:
                        '${dashboardStore.editSceneVisibility ? 'Finish' : 'Edit'} Scene Visibility',
                    leadingIcon: CupertinoIcons.eyeglasses,
                    onAction: dashboardStore.editSceneVisibility
                        ? () {
                            dashboardStore.setEditSceneVisibility(false);
                            dashboardStore.setEditSceneItemVisibility(false);
                            dashboardStore.setEditAudioVisibility(false);
                          }
                        : settingsBox.get(
                            SettingsKeys.DontShowHidingScenesWarning.name,
                            defaultValue: false,
                          )
                        ? () {
                            dashboardStore.setEditSceneVisibility(true);
                            dashboardStore.setEditSceneItemVisibility(true);
                            dashboardStore.setEditAudioVisibility(true);
                          }
                        : () {
                            ModalHandler.showBaseDialog(
                              context: context,
                              dialogWidget: ConfirmationDialog(
                                // title: 'Warning on hiding scenes',
                                // body:
                                //     'Unfortunately OBS WebSocket only transmits the scene name, nothing else. Therefore I can\'t distinguish between a scene from one specific OBS instance.\n\nUsing a saved connection is advised because then I can bound the scene name to the saved connection - otherwise trying with the ip address which might cause trouble but is still better than nothing!',
                                title: 'Warning on hiding scene elements',
                                body:
                                    'Unfortunately OBS WebSocket only gives limit information about scenes and their elements for me to reliably match them with different connections etc.\n\nTo ensure maximum compatibility, please save your connections so I can bound hidden elements to a saved connection.',
                                enableDontShowAgainOption: true,
                                noText: 'Cancel',
                                okText: 'Ok',
                                onOk: (checked) {
                                  settingsBox.put(
                                    SettingsKeys
                                        .DontShowHidingScenesWarning
                                        .name,
                                    checked,
                                  );
                                  dashboardStore.setEditSceneVisibility(true);
                                  dashboardStore.setEditSceneItemVisibility(
                                    true,
                                  );
                                  dashboardStore.setEditAudioVisibility(true);
                                },
                              ),
                            );
                          },
                  ),

                  /// Remote Access lives on the globe next to this menu
                  /// (RemoteAccessButton) - not repeated here (user,
                  /// 2026-11-08)
                  AppBarActionEntry(
                    title: '${newConnection ? 'Save' : 'Edit'} Connection',
                    leadingIcon: CupertinoIcons.pencil_ellipsis_rectangle,
                    onAction: () {
                      ModalHandler.showBaseDialog(
                        context: context,
                        dialogWidget: SaveEditConnectionDialog(
                          newConnection: newConnection,
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
