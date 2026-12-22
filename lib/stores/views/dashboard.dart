import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io' show Socket;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';
import 'package:mobx/mobx.dart';
import 'package:obs_blade/models/hotkey.dart';
import 'package:obs_blade/types/classes/api/input.dart';
import 'package:obs_blade/types/classes/api/transition.dart';
import 'package:obs_blade/types/classes/stream/batch_responses/base.dart';
import 'package:obs_blade/types/classes/stream/batch_responses/filter_default_settings.dart';
import 'package:obs_blade/types/classes/stream/batch_responses/filter_list.dart';
import 'package:obs_blade/types/classes/stream/batch_responses/inputs.dart';
import 'package:obs_blade/types/classes/stream/batch_responses/scene_item_private_settings.dart';
import 'package:obs_blade/types/classes/stream/batch_responses/screenshot.dart';
import 'package:obs_blade/types/classes/stream/batch_responses/stats.dart';
import 'package:obs_blade/types/classes/stream/events/current_profile_changed.dart';
import 'package:obs_blade/types/classes/stream/events/input_mute_state_changed.dart';
import 'package:obs_blade/types/classes/stream/events/profile_list_changed.dart';
import 'package:obs_blade/types/classes/stream/events/replay_buffer_state_changed.dart';
import 'package:obs_blade/types/classes/stream/events/transition_duration_changed.dart';
import 'package:obs_blade/types/classes/stream/responses/get_input_audio_sync_offset.dart';
import 'package:obs_blade/types/classes/stream/responses/get_profile_list.dart';
import 'package:obs_blade/types/classes/stream/responses/get_record_directory.dart';
import 'package:obs_blade/types/classes/stream/responses/get_replay_buffer_status.dart';
import 'package:obs_blade/types/classes/stream/responses/get_scene_collection_list.dart';
import 'package:obs_blade/types/classes/stream/responses/get_source_filter_list.dart';
import 'package:obs_blade/types/classes/stream/responses/get_special_inputs.dart';
import 'package:obs_blade/types/classes/stream/responses/get_video_settings.dart';
import 'package:obs_blade/types/enums/request_batch_type.dart';
import 'package:obs_blade/types/enums/web_socket_codes/web_socket_close_code.dart';
import 'package:obs_blade/types/extensions/int.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../models/connection.dart';
import '../../models/enums/log_level.dart';
import '../../types/classes/session.dart';
import '../../utils/remote/remote_pacing.dart';
import '../../utils/build_flavor.dart';
import '../../utils/connectivity_state.dart';
import '../../utils/remote/remote_connect.dart';
import '../pro_store.dart';
import '../../models/past_record_data.dart';
import '../../models/past_stream_data.dart';
import '../../types/classes/api/filter.dart';
import '../../types/classes/api/record_stats.dart';
import '../../types/classes/api/scene.dart';
import '../../types/classes/api/scene_item.dart';
import '../../types/classes/api/stream_stats.dart';
import '../../types/classes/command_failure_notice.dart';
import '../../types/classes/media/media_status.dart';
import '../../types/classes/default_filter.dart';
import '../../types/classes/obs_request_ack.dart';
import '../../types/classes/stream/events/base.dart';
import '../../types/classes/stream/events/current_preview_scene_changed.dart';
import '../../types/classes/stream/events/current_program_scene_changed.dart';
import '../../types/classes/stream/events/current_scene_collection_changed.dart';
import '../../types/classes/stream/events/input_audio_sync_offset_changed.dart';
import '../../types/classes/stream/events/input_volume_changed.dart';
import '../../types/classes/stream/events/input_volume_meters.dart';
import '../../types/classes/stream/events/scene_collection_list_changed.dart';
import '../../types/classes/stream/events/scene_item_enable_state_changed.dart';
import '../../types/classes/stream/events/scene_item_lock_state_changed.dart';
import '../../types/classes/stream/events/input_audio_balance_changed.dart';
import '../../types/classes/stream/events/input_audio_monitor_type_changed.dart';
import '../../types/classes/stream/responses/get_input_audio_balance.dart';
import '../../types/classes/stream/responses/get_source_active.dart';
import '../../types/classes/stream/responses/get_input_audio_monitor_type.dart';
import '../../types/classes/stream/responses/get_media_input_status.dart';
import '../../types/classes/stream/events/source_filter_enable_state_changed.dart';
import '../../types/classes/stream/events/studio_mode_switched.dart';
import '../../types/classes/stream/events/virtual_cam_state_changed.dart';
import '../../types/classes/stream/responses/base.dart';
import '../../types/classes/stream/responses/get_current_scene_transition.dart';
import '../../types/classes/stream/responses/get_group_scene_item_list.dart';
import '../../types/classes/stream/responses/get_hotkey_list.dart';
import '../../types/classes/stream/responses/get_input_list.dart';
import '../../types/classes/stream/responses/get_input_mute.dart';
import '../../types/classes/stream/responses/get_input_volume.dart';
import '../../types/classes/stream/responses/get_scene_item_list.dart';
import '../../types/classes/stream/responses/get_scene_list.dart';
import '../../types/classes/stream/responses/get_scene_transition_list.dart';
import '../../types/classes/stream/events/scene_transition_event.dart';
import '../../types/classes/stream/responses/get_source_screenshot.dart';
import '../../types/classes/stream/responses/get_stats.dart';
import '../../types/classes/stream/responses/get_studio_mode_enabled.dart';
import '../../types/classes/stream/responses/get_version.dart';
import '../../types/classes/stream/responses/get_virtual_cam_status.dart';
import '../../types/enums/event_type.dart';
import '../../types/enums/hive_keys.dart';
import '../../types/enums/request_type.dart';
import '../../types/enums/settings_keys.dart';
import '../../utils/event_read_ordering.dart';
import '../../utils/general_helper.dart';
import '../../utils/network_helper.dart';
import '../../utils/overlay_handler.dart';
import '../../utils/preview_transition/preview_transition_spec.dart';
import '../../utils/preview_transition/preview_transition_tracker.dart';
import '../../utils/scene_item_color.dart';
import '../shared/network.dart';

part 'dashboard.g.dart';

int kMinimumTotalTimeForStatisticInS = 10;

/// Tag captured by [EventOrdering.capture] when a read is sent
typedef _ReadTag = ({int epoch, int seq});

/// Scenes-domain fields journaled by [EventOrdering] - an event for one
/// field blocks only that field's half of a stale read, not the others
enum _SceneField { program, preview, studioMode }

/// Audio-domain pendant of [_SceneField] - an InputVolumeChanged event
/// blocks only stale volume reads, an InputMuteStateChanged event only
/// stale mute reads
enum _AudioField { volume, mute }

/// Quick retries after a relay drop ([DashboardStore.relayQuickRetryDelay])
const int kRelayQuickRetries = 3;

class DashboardStore = _DashboardStore with _$DashboardStore;

/// How quickly a second tap on a Studio Mode scene tile has to follow the
/// first to transition it ([DashboardStore.studioSceneTapped])
const Duration kStudioDoubleTapWindow = Duration(milliseconds: 400);

abstract class _DashboardStore with Store {
  @observable
  bool isLive = false;
  @observable
  bool isRecording = false;
  @observable
  bool isRecordingPaused = false;
  @observable
  bool isReplayBufferActive = false;
  @observable
  bool isVirtualCamActive = false;
  @observable
  int? latestStreamTimeDurationMS;
  @observable
  int? latestRecordTimeDurationMS;
  @observable
  PastStreamData? streamData;
  @observable
  StreamStats? latestStreamStats;
  @observable
  PastRecordData? recordData;
  @observable
  RecordStats? latestRecordStats;
  @observable
  GetStatsResponse? latestOBSStats;

  @observable
  String? currentSceneCollectionName;
  @observable
  ObservableList<String>? sceneCollections;
  @observable
  String? currentProfileName;
  @observable
  ObservableList<String>? profiles;
  @observable
  String? activeSceneName;
  @observable
  ObservableList<Scene>? scenes;
  @observable
  ObservableSet<Hotkey>? hotkeys;

  /// WebSocket API will return all top level scene items for
  /// the current scene and elements of groups have to be requested
  /// separately. To better maintain and work with scene items, I
  /// flatten these so all scene items, even the children of groups
  /// are on top level and a custom [SceneItem.displayGroup] propertry
  /// toggles whether they will be displayed or not, but this makes
  /// searching and updating scene items easier
  @observable
  ObservableList<SceneItem> currentSceneItems = ObservableList();

  /// Scene the [currentSceneItems] were read for - set together with them
  /// by the GetSceneItemList response. The item list keys its entrance on
  /// it, so a scene switch fades the new items in even when the item count
  /// stays the same
  @observable
  String? sceneItemsSceneName;

  /// Source colors assigned in OBS 32+ (Sources dock -> Set Color), keyed
  /// by [sceneItemColorKey] - group children by their parent group's
  /// source name, like every group-child lookup. Read-only; OBS fires no
  /// event when a color changes, so they are re-fetched alongside the
  /// scene-item list reads (GetSceneItemPrivateSettings, obs-websocket
  /// 5.6+). Stays empty against older OBS - rows then render untinted.
  /// No `@observable`: the map self-notifies per key, and codegen is not
  /// run for this field
  final ObservableMap<String, Color> sceneItemColors =
      ObservableMap<String, Color>();

  @computed
  ObservableList<SceneItem> get mediaSceneItems => ObservableList.of(
    this.currentSceneItems.where(
      (sceneItem) =>
          (sceneItem.inputKind?.toLowerCase().contains('ffmpeg') ?? false) &&
          (sceneItem.sceneItemEnabled ?? false),
    ),
  );

  /// Latest known OBS media state (OBS_MEDIA_STATE_*) per media input name
  /// - filled on demand by the media controls and kept live by the
  /// MediaInput* events
  @observable
  ObservableMap<String, String> mediaStates = ObservableMap();

  /// Full GetMediaInputStatus snapshot (state + duration + cursor) per media
  /// input name - the Media hub's source for progress / time labels.
  /// Filled alongside [mediaStates]
  @observable
  ObservableMap<String, MediaStatus> mediaStatus = ObservableMap();

  /// Whether a media input is currently in program (GetSourceActive's
  /// `videoActive`). OBS only starts a media source while it is: a play
  /// request outside the live scene is accepted but the clip ends or
  /// waits for the scene - so the Media hub locks starting those.
  /// Re-read on program scene / transition / scene item visibility changes
  @observable
  ObservableMap<String, bool> mediaInProgram = ObservableMap();

  /// What OBS does with each media input outside the live scene (keeps
  /// playing unheard / restarts when live / holds), from GetInputSettings.
  /// Read with the rest of the hub state - OBS has no settings event
  @observable
  ObservableMap<String, MediaLiveBehavior> mediaLiveBehavior = ObservableMap();

  /// Every media (ffmpeg / VLC) input of the scene collection, in OBS order.
  /// Only notifies when the media inputs themselves change (name / kind):
  /// the audio meters replace [allInputs] ~20x a second, and a plain
  /// computed re-ran every hub Observer - the whole pad grid - on each tick
  late final Computed<List<Input>> _mediaInputs = Computed(
    () => this.allInputs
        .where((input) => isMediaInputKind(input.inputKind))
        .toList(),
    equals: (previous, next) {
      if (previous == null || next == null) return previous == next;
      if (previous.length != next.length) return false;
      for (var i = 0; i < previous.length; i++) {
        if (previous[i].inputName != next[i].inputName ||
            previous[i].inputKind != next[i].inputKind) {
          return false;
        }
      }
      return true;
    },
  );

  List<Input> get mediaInputs => _mediaInputs.value;

  /// Will contain all inputs returned by [GetInputList] which will even contian
  /// special inputs etc.
  @observable
  ObservableList<Input> allInputs = ObservableList();

  /// Names of the global inputs - used for filtering
  @observable
  ObservableList<String> globalInputNames = ObservableList();

  /// Inputs which are present due to scene item elements - therefore bound to
  /// individual scenes
  @computed
  ObservableList<Input> get currentInputs => ObservableList.of(
    this.allInputs.where(
      (input) => this.globalInputNames.every(
        (globalInputName) => globalInputName != input.inputName,
      ),
    ),
  );

  /// "Special" audio inputs produced by global entities like Desktop or Mic
  @computed
  ObservableList<Input> get globalInputs => ObservableList.of(
    this.allInputs.where(
      (input) => this.globalInputNames.any(
        (globalInputName) => globalInputName == input.inputName,
      ),
    ),
  );

  @observable
  Transition? currentTransition;

  @observable
  List<Transition>? availableTransitions;

  /// Indicates whether the the [requestPreviewImage] method should be called.
  /// Will do so as long as it stays true and stops once its false again
  @observable
  bool shouldRequestPreviewImage = false;

  /// Will hold the current image (screenshot) for the active scene - will be
  /// set and updated as fast as possible with new screenshots while [shouldRequestPreviewImage]
  /// is true and will therefore be used as the workaround of a live preview of the
  /// active scene
  @observable
  Uint8List? scenePreviewImageBytes;

  /// The scene transition the preview plays right now (OBS' own transition
  /// can't be screenshotted - [PreviewTransitionTracker] decides when to
  /// play which look, the preview widget paints it). A new instance per
  /// transition; null when none was started or the state was reset
  final Observable<StartPreviewTransition?> _previewTransition = Observable(
    null,
  );

  StartPreviewTransition? get previewTransition => _previewTransition.value;

  /// OBS' studio preview, next to the program in [scenePreviewImageBytes]
  /// while [showsStudioPair]
  final Observable<Uint8List?> _studioPreviewImage = Observable(null);

  Uint8List? get studioPreviewImageBytes => _studioPreviewImage.value;

  /// The scenes the two pictures really show - the names in
  /// [activeSceneName] and [studioModePreviewSceneName] change a moment
  /// before (preview) or after (a transition into the program) them
  final Observable<String?> _programPictureScene = Observable(null);
  final Observable<String?> _studioPreviewPictureScene = Observable(null);

  String? get programPictureScene =>
      _programPictureScene.value ?? this.activeSceneName;
  String? get studioPreviewPictureScene =>
      _studioPreviewPictureScene.value ?? this.studioModePreviewSceneName;

  /// Between OBS' `SceneTransitionStarted` and `SceneTransitionEnded`
  final Observable<bool> _sceneTransitionRunning = Observable(false);

  bool get sceneTransitionRunning => _sceneTransitionRunning.value;

  @visibleForTesting
  void debugSetStudioPreviewImage(Uint8List? bytes) =>
      runInAction(() => _studioPreviewImage.value = bytes);

  /// Studio Mode with its controls shown: the scene preview has two
  /// pictures, preview and program
  bool get showsStudioPair =>
      Hive.box(
        HiveKeys.Settings.name,
      ).get(SettingsKeys.ExposeStudioControls.name, defaultValue: false) &&
      this.studioMode;

  /// Scene of the frame the preview shows (tests / live checks)
  String? get debugPreviewSceneShown => _previewTransitions.shownScene;

  /// Users can take screenshots of their current OBS scene manually. If they
  /// do, the screenshot will be saved on their system where OBS is running and
  /// we will get the taken screenshot as a response
  @observable
  Uint8List? manualScreenshotImageBytes;

  /// Indicator (which is used in [_checkOBSConnection]) whether we attempt a
  /// reconnect since the WebSocket connection closed. Can and is currently listened
  /// to in [ReconnectToast] to show the user that a reconnect attempt is ongoing
  @observable
  bool reconnecting = false;

  /// Set by a reconnect that changed the route (LAN <-> remote relay), for
  /// the reconnect toast to say so; cleared when the next reconnect starts
  @observable
  RouteSwitch? routeSwitch;

  /// Displayed OBS values may not reflect OBS's actual state and mutations
  /// cannot be delivered - the confirmation channel (the socket) is down.
  /// Single driver today: reconnect loop active. Future drivers (collection-
  /// changing window, terminated-but-still-mounted) plug in here without
  /// touching widgets. Deliberately a plain getter, NOT @computed: reactions
  /// track the `reconnecting` read through it identically, no codegen needed
  bool get obsStateStale => this.reconnecting;

  /// Latest definitively failed OBS command (command-ack layer) - consumed by
  /// the command failure toast in the dashboard. A new instance is set for
  /// every surfaced failure (deduped, see [_surfaceCommandFailure]) so
  /// reactions fire even for repeated identical failures
  @observable
  CommandFailureNotice? commandFailureNotice;

  /// Toggles the visibility of the hide/show sliding pane of the scene items
  @observable
  bool editSceneItemVisibility = false;

  /// Toggles the visibility of the hide/show sliding pane of the audios
  @observable
  bool editAudioVisibility = false;

  /// Whether studio mode is active
  @observable
  bool studioMode = false;

  /// Currently selected preview scene (only in studio mode)
  @observable
  String? studioModePreviewSceneName;

  @observable
  bool editSceneVisibility = false;

  @computed
  String get screenshotPath =>
      '${this.recordDirectory}/Screenshot ${DateTime.now().millisecondsSinceEpoch.millisecondsToFileNameDate(separator: "-", withTime: true)}.${this.screenshotFileFormat}';

  /// Requests the connected OBS offers (GetVersion `availableRequests`) -
  /// gates controls that need a newer OBS than the app's minimum (e.g.
  /// split file / chapters, OBS 30.2+) so they never show as dead buttons
  @observable
  ObservableSet<String> availableRequests = ObservableSet<String>();

  bool supportsRequest(RequestType request) =>
      this.availableRequests.contains(request.name);

  /// OBS Studio version from GetVersion (`33.0.1`, `33.1.0-beta1`) - gates
  /// behavior that changed in OBS itself while the request stayed the same
  @observable
  String? obsVersion;

  /// OBS 33+ turned audio monitoring into on / off (obs-studio #13599):
  /// MONITOR_ONLY is saved as MONITOR_AND_OUTPUT and never reported back,
  /// so the sheet offers Off / On there instead of Off / Monitor / Both.
  /// Unknown version (GetVersion not answered yet) keeps the old control
  @computed
  bool get monitoringIsOnOff {
    final int? major = int.tryParse(
      this.obsVersion?.split('.').first.trim() ?? '',
    );
    return major != null && major >= 33;
  }

  String previewFileFormat = 'jpeg';

  /// OBS base (canvas) width from GetVideoSettings - caps the preview width
  int? _canvasWidth;

  /// OBS output frame rate from GetVideoSettings - times stingers whose
  /// transition point is set in frames
  double? _obsFps;

  /// See [previewTransition]
  final PreviewTransitionTracker _previewTransitions =
      PreviewTransitionTracker();

  /// Scene of the screenshot in flight - tags its frame (one in flight, see
  /// [_previewInFlight])
  String? _previewInFlightScene;

  /// Its request - an answer to an earlier one that was given up (scene
  /// collection switch) must not start a second loop
  String? _previewRequestId;

  /// Which picture(s) the screenshot in flight is for - both when the same
  /// scene sits in preview and program
  ({bool program, bool studioPreview}) _previewInFlightFor = (
    program: true,
    studioPreview: false,
  );

  /// Studio preview scene that was requested last, and whether that was the
  /// latest request - the two pictures take turns ([_studioPreviewIsNext])
  String? _studioPreviewRequested;
  bool _studioPreviewHadTurn = false;

  /// How wide (physical pixels) each place showing the two pictures draws
  /// them - the dashboard card stays mounted under the fullscreen view
  final Map<Object, int> _studioPictureWidths = {};

  /// [width] null: [owner] is gone
  void setStudioPictureWidth(Object owner, int? width) => width == null
      ? _studioPictureWidths.remove(owner)
      : _studioPictureWidths[owner] = width;

  /// Fires when a held preview frame has to go out at the latest
  Timer? _previewHoldTimer;

  /// Studio mode: the scene a running transition goes to - the preview
  /// shows it while the dashboard waits for OBS' program event (see
  /// [_onSceneTransitionStarted]). Cleared when the transition ends, on
  /// the program event, or by [_previewSceneOverrideTimer]
  String? _previewSceneOverride;
  Timer? _previewSceneOverrideTimer;

  /// Counts [_clearPreviewSceneOverride] - a program read from before one
  /// must not set the override again
  int _previewSceneOverrideClears = 0;

  /// Settings of each transition last seen as the current one - OBS only
  /// reads the current transition's settings (`GetCurrentSceneTransition`),
  /// so an override's look comes from here or its kind's defaults
  final Map<String, Map<String, dynamic>> _transitionSettings = {};
  String screenshotFileFormat = 'png';
  String? recordDirectory;

  Timer? _checkConnectionTimer;
  Timer? _getStatsTimer;

  /// Relay session while on Wi-Fi: OBS may answer on the LAN later than
  /// the Wi-Fi-back event (PC still waking, Wi-Fi up before the LAN
  /// routes) - checked again every [lanRetryInterval]
  Timer? _lanRetryTimer;
  bool _lanRetryInFlight = false;

  /// A switch reached OBS on the LAN and it refused the session (wrong
  /// saved password, OBS stalled): no more tries until the network changes
  /// - each one pauses the dashboard for the handshake, and OBS logs every
  /// failed login
  bool _lanRetryBlocked = false;

  @visibleForTesting
  Duration lanRetryInterval = const Duration(seconds: 30);

  /// Between reconnect attempts
  @visibleForTesting
  Duration reconnectDelay = const Duration(seconds: 3);

  /// A relay session that dropped the way a relay restart drops it: the
  /// relay is back after ~1.5 s and holds the connect until the bridge is
  /// back too (tool/remote_relay `BRIDGE_GRACE_SECONDS`) - try again every
  /// [relayQuickRetryDelay], up to [kRelayQuickRetries] times, before the
  /// usual [reconnectDelay]. These don't count towards the 5 tries.
  @visibleForTesting
  Duration relayQuickRetryDelay = const Duration(seconds: 1);

  /// 1001 relay restarting (tool/remote_relay `_stop`), 1006 a line that
  /// dropped (Cloudflare tunnel), 4908 the bridge dropped mid-session
  static final Set<int> _relayMayBeBackSoon = {
    1001,
    1006,
    WebSocketCloseCode.RemoteBridgeGone.identifier,
  };

  /// The network right now (injectable for tests)
  @visibleForTesting
  Future<List<ConnectivityResult>> Function() networkNow = settledConnectivity;

  /// Will be used internally while switching scene collections.
  /// Since this operation takes time and "random" events are coming
  /// in while we dont even have all the new information from the
  /// new scene collection, we need to stop handling those events /requests
  /// while waiting until we actually changed the scene collection
  /// (getting the response from [SetCurrentSceneCollection]) and then
  /// call [sceneCollectionRequests]
  bool _handleRequestsEvents = true;

  /// Bytes output of the stream - emitted by GetStreamStatus and will
  /// be used as the previous temp value to calculate kbit/s
  int _streamBytes = 0;

  /// Bytes output of the record - emitted by GetRecordStatus and will
  /// be used as the previous temp value to calculate kbit/s
  int _recordBytes = 0;

  /// The amount of render frames (in total and skipped) are part of the
  /// general OBS stats and not bound to stream / record. To know the amount
  /// of these in our stream / recording session, we will persist the latest
  /// amount as received by the general OBS stats and subtract this for all
  /// new values so we have only the new amounts which came in while streaming
  /// recording
  int _streamStartedRenderFramesTotal = 0;
  int _streamStartedRenderFramesSkipped = 0;

  int _recordingStartedRenderFramesTotal = 0;
  int _recordingStartedRenderFramesSkipped = 0;

  StreamSubscription? _obsStreamSubscription;

  final List<DefaultFilter> _defaultFilters = [];

  /// Scenes-domain ordering journal ("events beat stale reads"): a scene
  /// value event beats a GetSceneList / GetStudioModeEnabled response whose
  /// request was sent before the event arrived. Tags are captured at send
  /// time (FIFO per read type) and checked when the response is applied.
  final EventOrdering<_SceneField> _sceneOrdering = EventOrdering();
  final Queue<_ReadTag> _sceneListTags = Queue();
  final Queue<_ReadTag> _studioModeTags = Queue();

  /// Scene-item-visibility pendant of the scenes-domain journal, keyed by
  /// (scene name, scene item id) since item ids are only unique per scene.
  /// Tag queues are FIFO per requested (group) scene - the GetSceneItemList /
  /// GetGroupSceneItemList responses carry no scene name of their own
  final EventOrdering<(String, int)> _sceneItemOrdering = EventOrdering();
  final Map<String, Queue<_ReadTag>> _sceneItemListTags = {};
  final Map<String, Queue<_ReadTag>> _groupSceneItemListTags = {};

  /// Audio-domain pendant of the scenes-domain journal, keyed by
  /// (input name, field). One tag queue for the Input batch that follows
  /// GetInputList (the batch response carries no per-input identity beyond
  /// the request bodies) and one FIFO queue per single
  /// GetInputVolume / GetInputMute read
  final EventOrdering<(String, _AudioField)> _audioOrdering = EventOrdering();
  final Queue<_ReadTag> _inputBatchTags = Queue();
  final Map<(String, _AudioField), Queue<_ReadTag>> _inputReadTags = {};

  /// Invalidate every in-flight read tag and all journaled events - the
  /// state base changed wholesale (session (re-)attach, scene-collection
  /// change), so reads sent before this point must not apply. The tag queues
  /// are deliberately NOT cleared: on a live socket each in-flight response
  /// still pops its own send's tag (FIFO) and fails the epoch check, while
  /// clearing would let a stale response pop a fresh send's tag and apply
  /// ungated. See [_wipeOrderingQueues] for the dead-transport complement.
  void _resetOrdering() {
    _sceneOrdering.newEpoch();
    _sceneItemOrdering.newEpoch();
    _audioOrdering.newEpoch();
  }

  /// Drop every queued read tag. Only safe at a provably dead-transport seam
  /// (fresh socket attach: first connect or the reconnect-success branch of
  /// [_checkOBSConnection]) - the old socket's responses can never arrive to
  /// pop its tags, and keeping them would epoch-gate the fresh burst's
  /// responses so the post-reconnect state lands one read late (or never,
  /// without an event driving a re-read). NEVER call on a live socket: see
  /// [_resetOrdering] for why in-flight FIFO tags must survive there.
  void _wipeOrderingQueues() {
    _sceneListTags.clear();
    _studioModeTags.clear();
    _sceneItemListTags.clear();
    _groupSceneItemListTags.clear();
    _inputBatchTags.clear();
    _inputReadTags.clear();
  }

  /// Set of initial requests to call in order to get all the basic
  /// information / configuration for the OBS session
  void initialRequests() {
    /// Session (re-)attach: reads sent before this burst belong to the old
    /// session/state base and must not apply. initialRequests only ever runs
    /// on a fresh socket (init / reconnect success), so the old transport's
    /// leftover tags are dead weight - wipe them (see [_wipeOrderingQueues])
    _resetOrdering();
    _wipeOrderingQueues();
    NetworkHelper.sendRequest(
      GetIt.instance<NetworkStore>().activeSession!.socket,
      RequestType.GetVersion,
    );
    NetworkHelper.sendRequest(
      GetIt.instance<NetworkStore>().activeSession!.socket,
      RequestType.GetRecordDirectory,
    );
    NetworkHelper.sendRequest(
      GetIt.instance<NetworkStore>().activeSession!.socket,
      RequestType.GetVideoSettings,
    );
    NetworkHelper.sendRequest(
      GetIt.instance<NetworkStore>().activeSession!.socket,
      RequestType.GetSceneCollectionList,
    );
    NetworkHelper.sendRequest(
      GetIt.instance<NetworkStore>().activeSession!.socket,
      RequestType.GetProfileList,
    );
    _sendGetStudioModeEnabled();
    NetworkHelper.sendRequest(
      GetIt.instance<NetworkStore>().activeSession!.socket,
      RequestType.GetReplayBufferStatus,
    );
    NetworkHelper.sendRequest(
      GetIt.instance<NetworkStore>().activeSession!.socket,
      RequestType.GetVirtualCamStatus,
    );

    NetworkHelper.sendRequest(
      GetIt.instance<NetworkStore>().activeSession!.socket,
      RequestType.GetHotkeyList,
    );

    _sceneCollectionRequests();
  }

  /// Requests dedicated to get all the information from the current
  /// scene collection (can be called independently after switching the
  /// scene collection or if we want to refresh the information for the
  /// current scene collection)
  void _sceneCollectionRequests() {
    _sendGetSceneList();
    NetworkHelper.sendRequest(
      GetIt.instance<NetworkStore>().activeSession!.socket,
      RequestType.GetInputList,
    );
    NetworkHelper.sendRequest(
      GetIt.instance<NetworkStore>().activeSession!.socket,
      RequestType.GetSpecialInputs,
    );
    NetworkHelper.sendRequest(
      GetIt.instance<NetworkStore>().activeSession!.socket,
      RequestType.GetSceneTransitionList,
    );
  }

  /// Scene name whose items the dashboard is currently showing (preview in
  /// studio mode when exposed, otherwise program).
  String? get _displayedSceneName {
    final exposeStudio = Hive.box(
      HiveKeys.Settings.name,
    ).get(SettingsKeys.ExposeStudioControls.name, defaultValue: false);
    if (exposeStudio && this.studioMode) {
      return this.studioModePreviewSceneName ?? this.activeSceneName;
    }
    return this.activeSceneName;
  }

  /// Whether a scene-item event belongs to the displayed (main canvas)
  /// scene. The name alone isn't enough: a scene of another canvas (OBS
  /// 32.1+) can have the same name - its UUID tells them apart. Falls back
  /// to the name when either side has no UUID (older obs-websocket)
  bool _isDisplayedScene(String sceneName, String? sceneUuid) {
    final displayed = _displayedSceneName;
    if (sceneName != displayed) return false;
    if (sceneUuid == null) return true;
    final String? displayedUuid = this.scenes
        ?.where((scene) => scene.sceneName == displayed)
        .firstOrNull
        ?.sceneUuid;
    return displayedUuid == null || displayedUuid == sceneUuid;
  }

  /// Which shown items an item event of [sceneName] is about. A group is
  /// a scene of its own: obs-websocket names a grouped item's change by
  /// its group (`EventHandler_SceneItems.cpp`: the item's `obs_scene_t`),
  /// so those events are for that group's children ([SceneItem
  /// .parentGroupName]); the displayed scene's own events are for its top
  /// level only - item ids are unique per scene, not across a scene and
  /// its groups. Null: the event is about a scene not shown.
  ({String? group})? _itemEventScope(String sceneName, String? sceneUuid) {
    if (_isDisplayedScene(sceneName, sceneUuid)) return (group: null);
    final shownGroup = this.currentSceneItems.any(
      (item) => (item.isGroup ?? false) && item.sourceName == sceneName,
    );
    return shownGroup ? (group: sceneName) : null;
  }

  /// Refresh only scene items for the displayed scene (not full collection).
  void _requestDisplayedSceneItems() {
    final sceneName = _displayedSceneName;
    if (sceneName == null) return;

    _sendGetSceneItemList(sceneName);
  }

  /// Every GetSceneList send goes through here so its response can be
  /// matched against scene events that arrived while it was in flight
  void _sendGetSceneList() {
    _sceneListTags.add(_sceneOrdering.capture());
    NetworkHelper.sendRequest(
      GetIt.instance<NetworkStore>().activeSession!.socket,
      RequestType.GetSceneList,
    );
  }

  /// GetStudioModeEnabled pendant of [_sendGetSceneList]
  void _sendGetStudioModeEnabled() {
    _studioModeTags.add(_sceneOrdering.capture());
    NetworkHelper.sendRequest(
      GetIt.instance<NetworkStore>().activeSession!.socket,
      RequestType.GetStudioModeEnabled,
    );
  }

  /// GetSceneItemList pendant of [_sendGetSceneList] - the tag is kept per
  /// requested scene since the response carries no scene name of its own
  void _sendGetSceneItemList(String sceneName) {
    (_sceneItemListTags[sceneName] ??= Queue()).add(
      _sceneItemOrdering.capture(),
    );
    NetworkHelper.sendRequest(
      GetIt.instance<NetworkStore>().activeSession!.socket,
      RequestType.GetSceneItemList,
      {'sceneName': sceneName},
    );
  }

  /// GetGroupSceneItemList pendant of [_sendGetSceneItemList], keyed by the
  /// group source name
  void _sendGetGroupSceneItemList(String sourceName) {
    (_groupSceneItemListTags[sourceName] ??= Queue()).add(
      _sceneItemOrdering.capture(),
    );
    NetworkHelper.sendRequest(
      GetIt.instance<NetworkStore>().activeSession!.socket,
      RequestType.GetGroupSceneItemList,
      {'sceneName': sourceName},
    );
  }

  /// GetInputVolume pendant of [_sendGetSceneList] - the tag is kept per
  /// (input name, field) since one read must never gate another input's
  void _sendGetInputVolume(String inputName) {
    (_inputReadTags[(inputName, _AudioField.volume)] ??= Queue()).add(
      _audioOrdering.capture(),
    );
    NetworkHelper.sendRequest(
      GetIt.instance<NetworkStore>().activeSession!.socket,
      RequestType.GetInputVolume,
      {'inputName': inputName},
    );
  }

  /// GetInputMute pendant of [_sendGetInputVolume]
  void _sendGetInputMute(String inputName) {
    (_inputReadTags[(inputName, _AudioField.mute)] ??= Queue()).add(
      _audioOrdering.capture(),
    );
    NetworkHelper.sendRequest(
      GetIt.instance<NetworkStore>().activeSession!.socket,
      RequestType.GetInputMute,
      {'inputName': inputName},
    );
  }

  void _pauseStatsPolling() {
    _getStatsTimer?.cancel();
    _getStatsTimer = null;
  }

  /// Toast dedup for [_surfaceCommandFailure]: the same failure kind in a
  /// short window (and any connection-loss storm) surfaces once
  static const Duration _commandFailureToastDedupWindow = Duration(seconds: 4);
  String? _lastCommandFailureToastKey;
  DateTime _lastCommandFailureToastAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Sends a mutation ([request]) through the command-ack layer and awaits
  /// OBS' answer. On **definitive** failure (explicit rejection or hard
  /// timeout on a live socket) this:
  ///
  /// 1. re-reads the confirmed state from OBS via the matching `Get*`
  ///    request - the existing response handlers apply it (self-healing;
  ///    optimistic writes are never trusted as confirmed state)
  /// 2. surfaces a deduped toast via [commandFailureNotice] (respects the
  ///    [SettingsKeys.CommandFailureToasts] kill-switch - off = log-only)
  /// 3. writes the failure to the logs
  ///
  /// A connection loss is no failure verdict: the request may well have
  /// been applied (OBS just couldn't answer on the dropped socket). It is
  /// logged only - the reconnect burst re-reads the confirmed state and the
  /// reconnect toast already tells the user what is going on.
  ///
  /// The returned [Future] exists for tests / interested callers - call
  /// sites can keep ignoring it.
  Future<ObsRequestAck> sendMutation(
    RequestType request, {
    Map<String, dynamic>? fields,
    String? label,
  }) async {
    /// Stale-state honesty: while the confirmation channel is down the
    /// mutation could never be confirmed - refuse the send instead of
    /// losing the intent silently. No resync read, no failure surface (the
    /// controls are disabled and the reconnect burst re-reads everything)
    if (this.obsStateStale) {
      return ObsRequestAck.notSent(request);
    }

    final session = GetIt.instance<NetworkStore>().activeSession;
    final ack = session == null
        ? ObsRequestAck.notSent(request)
        : await NetworkHelper.makeRequest(session.socket, request, fields);

    if (!ack.success) {
      _handleFailedMutation(ack, fields, label: label);
    }

    return ack;
  }

  /// [sendMutation] for batches (e.g. the save + fetch screenshot pair):
  /// same stale-state refusal and failure surfacing, keyed on the first
  /// failed entry. Batches here have no confirmed state to re-read, so no
  /// resync.
  Future<ObsBatchAck> sendBatchMutation(
    RequestBatchType batchRequest,
    List<RequestBatchObject> batch, {
    String? label,
  }) async {
    if (this.obsStateStale) {
      return const ObsBatchAck(failureKind: ObsRequestFailureKind.notSent);
    }

    final session = GetIt.instance<NetworkStore>().activeSession;
    final ack = session == null
        ? const ObsBatchAck(failureKind: ObsRequestFailureKind.notSent)
        : await NetworkHelper.makeBatchRequest(
            session.socket,
            batchRequest,
            batch,
          );

    if (!ack.success) {
      _surfaceCommandFailure(
        ack.failures.isNotEmpty
            ? ack.failures.first
            : ack.failureKind == ObsRequestFailureKind.timeout
            ? ObsRequestAck.timeout(batch.first.type)
            : ack.failureKind == ObsRequestFailureKind.notSent
            ? ObsRequestAck.notSent(batch.first.type)
            : ObsRequestAck.connectionLost(batch.first.type),
        label: label,
      );
    }

    return ack;
  }

  @action
  void _handleFailedMutation(
    ObsRequestAck ack,
    Map<String, dynamic>? fields, {
    String? label,
  }) {
    /// A dead session has nothing to re-read - the post-reconnect init
    /// burst re-reads everything anyway
    if (ack.failureKind != ObsRequestFailureKind.connectionLost &&
        ack.failureKind != ObsRequestFailureKind.notSent) {
      _resyncAfterFailedMutation(ack.requestType, fields);
    }
    _surfaceCommandFailure(ack, fields: fields, label: label);
  }

  /// Re-reads the confirmed state for a failed mutation via the matching
  /// `Get*` request(s) - the existing response handlers apply it, so the UI
  /// converges back to what OBS actually has
  void _resyncAfterFailedMutation(
    RequestType? requestType,
    Map<String, dynamic>? fields,
  ) {
    final session = GetIt.instance<NetworkStore>().activeSession;
    if (session == null) return;

    switch (requestType) {
      case RequestType.SetCurrentProgramScene:
      case RequestType.SetCurrentPreviewScene:
      case RequestType.TriggerStudioModeTransition:
        _sendGetSceneList();
        break;
      case RequestType.SetSceneItemEnabled:
      case RequestType.SetSceneItemLocked:
        _requestDisplayedSceneItems();
        break;
      case RequestType.SetInputMute:
        if (fields?['inputName'] != null) {
          _sendGetInputMute(fields!['inputName'] as String);
        }
        break;
      case RequestType.SetInputVolume:
        if (fields?['inputName'] != null) {
          _sendGetInputVolume(fields!['inputName'] as String);
        }
        break;
      case RequestType.SetInputAudioSyncOffset:
        if (fields?['inputName'] != null) {
          NetworkHelper.sendRequest(
            session.socket,
            RequestType.GetInputAudioSyncOffset,
            {'inputName': fields!['inputName']},
          );
        }
        break;
      case RequestType.TriggerMediaInputAction:
      case RequestType.SetMediaInputCursor:
        if (fields?['inputName'] != null) {
          requestMediaStatus(fields!['inputName'] as String);
        }
        break;
      case RequestType.SetInputAudioBalance:
      case RequestType.SetInputAudioMonitorType:
        if (fields?['inputName'] != null) {
          requestInputAudioSettings(fields!['inputName'] as String);
        }
        break;
      case RequestType.ToggleStream:
      case RequestType.StartStream:
      case RequestType.StopStream:
      case RequestType.ToggleRecord:
      case RequestType.StartRecord:
      case RequestType.StopRecord:
      case RequestType.ToggleRecordPause:
        _requestStatsBatch();
        break;
      case RequestType.ToggleReplayBuffer:
        NetworkHelper.sendRequest(
          session.socket,
          RequestType.GetReplayBufferStatus,
        );
        break;
      case RequestType.ToggleVirtualCam:
        NetworkHelper.sendRequest(
          session.socket,
          RequestType.GetVirtualCamStatus,
        );
        break;
      case RequestType.SetStudioModeEnabled:
        _sendGetStudioModeEnabled();
        break;
      case RequestType.SetCurrentSceneTransition:
      case RequestType.SetCurrentSceneTransitionDuration:
        NetworkHelper.sendRequest(
          session.socket,
          RequestType.GetCurrentSceneTransition,
        );
        break;
      case RequestType.SetCurrentProfile:
        NetworkHelper.sendRequest(session.socket, RequestType.GetProfileList);
        break;
      case RequestType.SetCurrentSceneCollection:
        NetworkHelper.sendRequest(
          session.socket,
          RequestType.GetSceneCollectionList,
        );
        break;
      case RequestType.SetSourceFilterEnabled:
      case RequestType.SetSourceFilterSettings:
        fetchSceneItemsFilters();
        break;
      default:

        /// No persisted state to re-read (TriggerHotkeyByName,
        /// SaveReplayBuffer, SplitRecordFile, CreateRecordChapter, ...) -
        /// the toast alone surfaces the failure
        break;
    }
  }

  /// Surfaces a failed command sent outside [sendMutation] (e.g. the canvas
  /// view's scoped requests) through the same toast / log path - no resync,
  /// the caller owns that state. [message] replaces the toast's generic
  /// "[label] failed - ..." when the caller knows the reason
  @action
  void reportCommandFailure(
    ObsRequestAck ack, {
    String? label,
    String? message,
  }) => _surfaceCommandFailure(ack, label: label, message: message);

  void _surfaceCommandFailure(
    ObsRequestAck ack, {
    Map<String, dynamic>? fields,
    String? label,
    String? message,
  }) {
    final what = label ?? ack.requestType?.name ?? 'Command';

    GeneralHelper.advLog(
      'OBS command failed ($what): ${ack.describe()}',
      level: LogLevel.Warning,
      includeInLogs: true,
    );

    /// Unconfirmed, not failed (connection dropped with the request in
    /// flight) or never sent - the reconnect UI owns this state, a toast
    /// would claim a failure OBS may never have had
    if (ack.failureKind == ObsRequestFailureKind.connectionLost ||
        ack.failureKind == ObsRequestFailureKind.notSent) {
      return;
    }

    final toastsEnabled =
        Hive.box(
              HiveKeys.Settings.name,
            ).get(SettingsKeys.CommandFailureToasts.name, defaultValue: true)
            as bool;
    if (!toastsEnabled) return;

    final now = DateTime.now();

    /// Dedup identity: the same command failing on the SAME target is one
    /// failure (retries); different targets (two inputs, two scenes) are
    /// distinct failures and each surfaces
    final target =
        fields?['inputName'] ?? fields?['sceneName'] ?? fields?['sceneItemId'];
    final dedupKey =
        '${ack.failureKind}:${ack.requestType}:$target:${message ?? ''}';
    if (dedupKey == _lastCommandFailureToastKey &&
        now.difference(_lastCommandFailureToastAt) <
            _commandFailureToastDedupWindow) {
      return;
    }
    _lastCommandFailureToastKey = dedupKey;
    _lastCommandFailureToastAt = now;

    this.commandFailureNotice = CommandFailureNotice(
      message:
          message ??
          switch (ack.failureKind) {
            ObsRequestFailureKind.rejected =>
              '$what failed - OBS rejected the command',
            ObsRequestFailureKind.timeout =>
              '$what failed - OBS did not answer in time',

            /// Unreachable: returned early above - kept for exhaustiveness
            ObsRequestFailureKind.connectionLost =>
              '$what failed - connection to OBS was lost',
            ObsRequestFailureKind.notSent =>
              '$what was not sent - no connection to OBS',
            null => '$what failed',
          },
      ack: ack,
    );
  }

  void handleStream() {
    /// A new stream means a screenshot still "in flight" died with the
    /// old one - don't let it block the preview loop
    _previewRetry?.cancel();
    _previewInFlight = false;
    _previewInFlightScene = null;
    _resetPreviewTransitions();
    _transitionSettings.clear();
    _previewTransitions.clearMeasurements();

    /// A new session may be another OBS (older, another collection) - the
    /// cached source colors describe the previous one until the re-reads
    this.sceneItemColors.clear();

    _obsStreamSubscription?.cancel();
    _obsStreamSubscription = GetIt.instance<NetworkStore>()
        .watchOBSStream()
        .listen((message) {
          try {
            if (_handleRequestsEvents ||
                (message is BaseEvent &&
                    message.eventType ==
                        EventType.CurrentSceneCollectionChanged)) {
              if (message is BaseEvent) {
                _handleEvent(message);
              } else if (message is BaseResponse) {
                _handleResponse(message);
              } else if (message is BaseBatchResponse) {
                _handleBatchResponse(message);
              }
            }
          } catch (e) {
            GeneralHelper.advLog(e);
          }
        }, onDone: checkConnectionNow);
  }

  /// Cancel timers and the OBS message subscription (e.g. when leaving
  /// dashboard / resetting the store).
  void disposeListeners() {
    stopTimers();
    _obsStreamSubscription?.cancel();
    _obsStreamSubscription = null;
  }

  /// The preview loop is response-driven with ONE screenshot in flight.
  /// A second start while one is out (a preview widget re-created,
  /// streaming mode toggled, a layout switch) used to add a parallel loop
  /// that never ended - large frames then queued up on the socket and
  /// delayed every other response by seconds (e.g. scene items after a
  /// scene switch).
  bool _previewInFlight = false;

  /// Short pause before retrying after a failed screenshot - and, over
  /// the relay, the pause before the next one ([previewPause])
  Timer? _previewRetry;

  /// When the screenshot in flight was requested (relay pacing)
  DateTime? _previewRequestedAt;

  /// Set while the dashboard shows a non-main OBS canvas
  /// ([CanvasViewStore]) - that canvas runs its own preview loop, the
  /// program-scene one pauses meanwhile instead of fetching unseen frames
  bool _previewSuspended = false;

  /// Pause / resume the program-scene preview loop (see [_previewSuspended])
  void setPreviewSuspended(bool suspended) {
    if (_previewSuspended == suspended) return;
    _previewSuspended = suspended;
    _resetPreviewTransitions();
    if (!suspended && this.shouldRequestPreviewImage) _requestPreviewImage();
  }

  void _requestPreviewImage() {
    if (_previewInFlight || _previewSuspended) return;
    final session = GetIt.instance<NetworkStore>().activeSession;
    if (session == null) return;
    _previewInFlight = true;
    _previewRequestedAt = DateTime.now();
    _sendPreviewImageRequest(session.socket);
  }

  /// A screenshot answered (or failed): free the slot; a failure retries
  /// after a moment instead of silently ending the loop
  /// (OBS answers every request; a dropped connection resets the slot in
  /// [handleStream])
  void _previewAnswered({required bool succeeded}) {
    _previewRetry?.cancel();
    _previewInFlight = false;
    if (!this.shouldRequestPreviewImage) return;
    if (succeeded) {
      final Duration pause = previewPause(
        viaRemote:
            GetIt.instance<NetworkStore>().activeSession?.viaRemote ?? false,
        requestedAt: _previewRequestedAt,
        twoPictures: this.showsStudioPair,
      );
      if (pause == Duration.zero) {
        _requestPreviewImage();
      } else {
        _previewRetry = Timer(pause, _requestPreviewImage);
      }
    } else {
      _previewRetry = Timer(const Duration(seconds: 1), _requestPreviewImage);
    }
  }

  /// Two pictures, still one screenshot in flight: they take turns. A
  /// newly picked preview scene goes first, and so does the program while a
  /// transition waits for its new scene. Goes by what was requested, not by
  /// what arrived - a scene that fails can't starve the other picture
  bool _studioPreviewIsNext(String studioPreview, String? program) {
    if (_animatePreviewTransitions &&
        _previewTransitions.awaitsFrameOf(program, DateTime.now())) {
      return false;
    }
    return studioPreview != _studioPreviewRequested || !_studioPreviewHadTurn;
  }

  void _sendPreviewImageRequest(WebSocketChannel socket) {
    final String? program = _previewSceneOverride ?? this.activeSceneName;
    final String? studioPreview = this.showsStudioPair
        ? this.studioModePreviewSceneName
        : null;
    if (studioPreview == null && this.studioPreviewImageBytes != null) {
      runInAction(() {
        _studioPreviewImage.value = null;
        _studioPreviewPictureScene.value = null;
      });
    }

    final bool same = studioPreview != null && studioPreview == program;
    final bool studioPreviewTurn =
        studioPreview != null &&
        (same ||
            program == null ||
            _studioPreviewIsNext(studioPreview, program));
    if (studioPreviewTurn) _studioPreviewRequested = studioPreview;
    _studioPreviewHadTurn = studioPreviewTurn;
    _previewInFlightFor = (
      program: same || !studioPreviewTurn,
      studioPreview: studioPreviewTurn,
    );

    final String? sceneName = studioPreviewTurn ? studioPreview : program;
    _previewInFlightScene = sceneName;
    _previewRequestId =
        NetworkHelper.sendRequest(socket, RequestType.GetSourceScreenshot, {
          'sourceName': sceneName,
          'imageFormat': this.previewFileFormat,
          'imageWidth': _previewImageWidth,
          'imageCompressionQuality': -1,
        });
  }

  bool get _animatePreviewTransitions => Hive.box(
    HiveKeys.Settings.name,
  ).get(SettingsKeys.AnimatePreviewTransitions.name, defaultValue: true);

  /// A preview frame of [sceneName] arrived - shown, held for a starting
  /// transition, or the start of one ([PreviewTransitionTracker])
  ///
  /// The studio preview's frames go past the tracker: OBS cuts its preview,
  /// also when the transition button swaps the two
  void _applyPreviewFrame(String? sceneName, Uint8List bytes) {
    if (_previewInFlightFor.studioPreview) {
      runInAction(() {
        _studioPreviewImage.value = bytes;
        _studioPreviewPictureScene.value = sceneName;
      });
    }
    if (!_previewInFlightFor.program) return;

    /// Requested for a transition that was cancelled meanwhile
    if (this.studioMode &&
        sceneName != (_previewSceneOverride ?? this.activeSceneName)) {
      return;
    }
    if (sceneName == null) {
      this.scenePreviewImageBytes = bytes;
      _programPictureScene.value = null;
      return;
    }
    _applyPreviewOutcome(
      _previewTransitions.frameArrived(
        sceneName,
        bytes,
        DateTime.now(),
        animate: _animatePreviewTransitions,
      ),
    );
  }

  void _applyPreviewOutcome(PreviewFrameOutcome? outcome) {
    runInAction(() {
      switch (outcome) {
        case ShowPreviewFrame(:final bytes):
          this.scenePreviewImageBytes = bytes;
        case StartPreviewTransition():
          _previewTransition.value = outcome;
          this.scenePreviewImageBytes = outcome.toBytes;
        case HoldPreviewFrame():
        case null:
          return;
      }
      _programPictureScene.value = _previewTransitions.shownScene;
    });

    final DateTime? deadline = _previewTransitions.holdDeadline;
    if (deadline == null) {
      _previewHoldTimer?.cancel();
      _previewHoldTimer = null;
    } else if (_previewHoldTimer == null || !_previewHoldTimer!.isActive) {
      _previewHoldTimer = Timer(deadline.difference(DateTime.now()), () {
        _previewHoldTimer = null;
        _applyPreviewOutcome(_previewTransitions.holdExpired(DateTime.now()));
      });
    }
  }

  /// The preview's base changed wholesale (new socket, collection switch,
  /// preview restarted / suspended) - no transition may bridge it
  void _resetPreviewTransitions() {
    _previewTransitions.reset();
    _clearPreviewSceneOverride();
    _previewHoldTimer?.cancel();
    _previewHoldTimer = null;
    runInAction(() {
      _previewTransition.value = null;
      _sceneTransitionRunning.value = false;
    });
  }

  @visibleForTesting
  Duration previewSceneOverrideLimit = const Duration(seconds: 5);

  /// In case its end is never heard of - a slow transition (or a T-bar held
  /// in the middle) goes on for as long as it takes
  void _limitPreviewSceneOverride() {
    _previewSceneOverrideTimer?.cancel();
    _previewSceneOverrideTimer = Timer(
      previewSceneOverrideLimit,
      () => this.sceneTransitionRunning
          ? _limitPreviewSceneOverride()
          : _clearPreviewSceneOverride(),
    );
  }

  void _clearPreviewSceneOverride() {
    _previewSceneOverrideTimer?.cancel();
    _previewSceneOverrideTimer = null;
    _previewSceneOverride = null;
    _previewSceneOverrideClears++;
  }

  /// OBS transition kind of the transition called [name]
  String? _transitionKind(String name) => this.availableTransitions
      ?.where((transition) => transition.transitionName == name)
      .firstOrNull
      ?.transitionKind;

  /// `SceneTransitionStarted`: names the transition, not the scenes. The
  /// program scene read right now already names the incoming one (the
  /// event `CurrentProgramSceneChanged` only comes once the transition
  /// ended) - it moves the dashboard over at the start, like an app tap
  /// does, and lets the preview play the transition into it.
  ///
  /// Studio mode is the exception: a T-bar drag starts a transition too,
  /// and a cancelled drag puts the program back WITHOUT any event
  /// (`OBSBasic::TBarReleased` only resets `programScene`). There the
  /// dashboard keeps following the program event; only the preview shows
  /// the incoming scene meanwhile ([_previewSceneOverride])
  void _onSceneTransitionStarted(SceneTransitionEvent event) {
    final String? name = event.transitionName;
    final session = GetIt.instance<NetworkStore>().activeSession;
    if (name == null || session == null) return;
    final DateTime now = DateTime.now();
    final Object transition = _previewTransitions.transitionStarted(name, now);

    /// Nothing to play it on (no preview, turned off, another canvas
    /// shown) - spare OBS the reads
    final bool resolve =
        this.shouldRequestPreviewImage &&
        _animatePreviewTransitions &&
        !_previewSuspended;
    Future<ObsRequestAck>? currentRead;
    String? resolvingFor;
    if (resolve) {
      if (_transitionKind(name) == 'cut_transition') {
        _applyPreviewOutcome(
          _previewTransitions.specResolved(
            name,
            null,
            PreviewTransitionSpec.none,
            now,
          ),
        );
      } else {
        currentRead = NetworkHelper.makeScopedRequest(
          session.socket,
          RequestType.GetCurrentSceneTransition,
        );

        /// An app switch knows its target - resolve alongside the program
        /// read instead of after it (one round trip less on slow WLANs)
        resolvingFor = _previewTransitions.pendingTarget(now);
        if (resolvingFor != null) {
          _resolvePreviewTransition(name, resolvingFor, currentRead);
        }
      }
    }

    final tag = _sceneOrdering.capture();
    final int clears = _previewSceneOverrideClears;
    NetworkHelper.makeScopedRequest(
      session.socket,
      RequestType.GetCurrentProgramScene,
    ).then((ack) {
      final Object? sceneName = ack.responseData?['sceneName'];
      if (!ack.success || sceneName is! String) return;
      if (this.studioMode) {
        if (sceneName != this.activeSceneName &&
            clears == _previewSceneOverrideClears) {
          _previewSceneOverride = sceneName;
          _limitPreviewSceneOverride();
        }
      } else {
        runInAction(() {
          if (_sceneOrdering.shouldApplyRead(_SceneField.program, tag) &&
              this.activeSceneName != sceneName) {
            this.activeSceneName = sceneName;
            _requestDisplayedSceneItems();
          }
        });
      }
      _applyPreviewOutcome(
        _previewTransitions.targetResolved(
          sceneName,
          DateTime.now(),
          of: transition,
        ),
      );
      if (currentRead != null && sceneName != resolvingFor) {
        _resolvePreviewTransition(name, sceneName, currentRead);
      }
    });
  }

  /// Studio mode: did the transition that just ended go through? A T-bar
  /// drag can be cancelled, and no event says so. The order of events
  /// doesn't tell either (a cut's `SceneTransitionEnded` comes before
  /// `CurrentProgramSceneChanged`, a fade's after it - live check
  /// 2026-12-22), the program scene does
  void _checkStudioTransitionOver() {
    final session = GetIt.instance<NetworkStore>().activeSession;
    if (session == null ||
        !this.shouldRequestPreviewImage ||
        !_animatePreviewTransitions) {
      return;
    }
    NetworkHelper.makeScopedRequest(
      session.socket,
      RequestType.GetCurrentProgramScene,
    ).then((ack) {
      final Object? sceneName = ack.responseData?['sceneName'];
      if (!ack.success || sceneName is! String) return;
      _previewTransitions.transitionOver(sceneName);
      _applyPreviewOutcome(null);
    });
  }

  /// Works out how transition [name] into [target] looks: its kind, its
  /// settings (fresh when it is the current one, [currentRead]) and its
  /// duration - a per-scene override has its own, a quick transition only
  /// the one measured last time
  Future<void> _resolvePreviewTransition(
    String name,
    String target,
    Future<ObsRequestAck> currentRead,
  ) async {
    final session = GetIt.instance<NetworkStore>().activeSession;
    if (session == null) return;
    final acks = await Future.wait([
      NetworkHelper.makeScopedRequest(
        session.socket,
        RequestType.GetSceneSceneTransitionOverride,
        {'sceneName': target},
      ),
      currentRead,
    ]);
    final Map<String, dynamic>? override = acks[0].success
        ? acks[0].responseData
        : null;
    final Map<String, dynamic>? current = acks[1].success
        ? acks[1].responseData
        : null;

    final Object? currentName = current?['transitionName'];
    final Object? currentSettings = current?['transitionSettings'];
    if (currentName is String && currentSettings is Map) {
      _transitionSettings[currentName] = Map<String, dynamic>.from(
        currentSettings,
      );
    }

    final String? kind =
        _transitionKind(name) ??
        (currentName == name ? current!['transitionKind'] as String? : null);

    Duration? duration;
    if (override?['transitionName'] == name) {
      final Object? overrideDuration = override!['transitionDuration'];
      duration = overrideDuration is num
          ? Duration(milliseconds: overrideDuration.toInt())
          : kDefaultTransitionDuration;
    } else if (currentName == name && current!['transitionDuration'] is num) {
      duration = Duration(
        milliseconds: (current['transitionDuration'] as num).toInt(),
      );
    } else {
      final int? currentDuration = this.currentTransition?.transitionDuration;
      duration =
          _previewTransitions.measuredDuration(name) ??
          (currentDuration != null
              ? Duration(milliseconds: currentDuration)
              : null);
    }

    final Map<String, dynamic>? settings = _transitionSettings[name];
    PreviewTransitionSpec spec = resolvePreviewTransitionSpec(
      kind: kind,
      settings: settings,
      duration: duration,
      fps: _obsFps,
    );

    /// A stinger that never was the current one (e.g. a per-scene
    /// override): its transition point can't be read. Guess the middle of
    /// its video (measured Started -> VideoEnded) rather than cutting at
    /// the start
    final Duration? measured = _previewTransitions.measuredDuration(name);
    if (kind == 'obs_stinger_transition' &&
        settings == null &&
        measured != null) {
      final Duration half = measured ~/ 2;
      spec = PreviewTransitionSpec(
        kind: PreviewTransitionKind.cutAtEnd,
        duration: half,
        stingerPoint: half,
      );
    }

    _applyPreviewOutcome(
      _previewTransitions.specResolved(name, target, spec, DateTime.now()),
    );
  }

  /// Preview screenshot width: the device's physical screen width (short
  /// side), capped at the OBS canvas width - OBS otherwise sends every frame
  /// at canvas resolution (e.g. 3440px), several times more than the phone
  /// can show. Smaller frames also back up less during WLAN stalls.
  /// Studio Mode's two pictures say how wide they are
  int get _previewImageWidth {
    final view = PlatformDispatcher.instance.implicitView;
    int width = view != null
        ? view.physicalSize.shortestSide.round().clamp(320, 1920)
        : 1280;
    if (_canvasWidth != null && _canvasWidth! < width) width = _canvasWidth!;
    if (this.showsStudioPair && _studioPictureWidths.isNotEmpty) {
      final int widest = _studioPictureWidths.values.reduce(math.max);
      width = math.min(width, math.max(widest, 320));
    }
    return width;
  }

  /// Periodically polls the OBS, stream and record stats by making use
  /// of the batch request capabilities every second since we don't receive
  /// a status event every 2 seconds (as it was prior OBS WebSocket 4.9.1 and
  /// below)
  void _periodicStatsRequest() {
    _getStatsTimer?.cancel();
    _getStatsTimer = Timer.periodic(
      const Duration(milliseconds: 1000),
      (_) => _requestStatsBatch(),
    );
  }

  /// One-off stats batch (stream / record / OBS status) - the periodic poll
  /// and the re-read after failed stream / record mutations both use this
  void _requestStatsBatch() => NetworkHelper.sendBatchRequest(
    GetIt.instance<NetworkStore>().activeSession!.socket,
    RequestBatchType.Stats,
    [
      RequestBatchObject(RequestType.GetStreamStatus),
      RequestBatchObject(RequestType.GetRecordStatus),
      RequestBatchObject(RequestType.GetStats),
    ],
  );

  /// If we are live and have no [PastStreamData]
  /// instance (null) we need to check if we create a completely new
  /// instance (indicating new stream) or we use the last one since it
  /// seems as this is the same stream we already were connected to
  Future<void> _manageStreamDataInit() async {
    Box<PastStreamData> pastStreamDataBox = Hive.box<PastStreamData>(
      HiveKeys.PastStreamData.name,
    );
    List<PastStreamData> tmp = pastStreamDataBox.values.toList();

    /// Sort ascending so the last entry is the latest stream
    tmp.sort((a, b) => a.listEntryDateMS.last - b.listEntryDateMS.last);

    /// Check if the latest stream has its last entry (based on [listEntryDateMS]
    /// set later than current time - [totalTime] which means that we
    /// connected to an OBS session we already were connected to
    if (tmp.isNotEmpty &&
        DateTime.now().millisecondsSinceEpoch -
                this.latestStreamStats!.totalTime * 1000 <=
            tmp.last.listEntryDateMS.last) {
      this.streamData = tmp.last;
    } else {
      this.streamData = PastStreamData();
      await pastStreamDataBox.add(this.streamData!);
    }
  }

  /// If we are recording and have no [PastRecordData]
  /// instance (null) we need to check if we create a completely new
  /// instance (indicating new recording) or we use the last one since it
  /// seems as this is the same recording we already were connected to
  Future<void> _manageRecordDataInit() async {
    Box<PastRecordData> pastRecordDataBox = Hive.box<PastRecordData>(
      HiveKeys.PastRecordData.name,
    );
    List<PastRecordData> tmp = pastRecordDataBox.values.toList();

    /// Sort ascending so the last entry is the latest stream
    tmp.sort((a, b) => a.listEntryDateMS.last - b.listEntryDateMS.last);

    /// Check if the latest recording has its last entry (based on [listEntryDateMS]
    /// set later than current time - [totalTime] which means that we
    /// connected to an OBS session we already were connected to
    if (tmp.isNotEmpty &&
        DateTime.now().millisecondsSinceEpoch -
                this.latestRecordStats!.totalTime * 1000 <=
            tmp.last.listEntryDateMS.last) {
      this.recordData = tmp.last;
    } else {
      this.recordData = PastRecordData();
      await pastRecordDataBox.add(this.recordData!);
    }
  }

  /// Check if we have ongoing statistics (!= null) and set it
  /// to null to indicate that we are done with this one and can start
  /// a new one
  Future<void> _finishPastStreamData() async {
    if (this.streamData != null) {
      /// Check if [streamData] is even "legit" - if [totalTime]
      /// is not greater than [kMinimumTotalTimeForStatisticInS], it's not worth
      /// the statistic entry and will probably cause problems anyway. We will
      /// delete it therefore
      if (this.streamData!.isInBox &&
          (this.streamData!.totalTime == null ||
              this.streamData!.totalTime! < kMinimumTotalTimeForStatisticInS)) {
        await this.streamData!.delete();
      }
      this.streamData = null;
      this.latestStreamStats = null;
    }
  }

  /// Check if we have ongoing statistics (!= null) and set it
  /// to null to indicate that we are done with this one and can start
  /// a new one
  Future<void> _finishPastRecordData() async {
    if (this.recordData != null) {
      /// Check if [recordData] is even "legit" - if [totalTime]
      /// is not greater than [kMinimumTotalTimeForStatisticInS], it's not worth
      /// the statistic entry and will probably cause problems anyway. We will
      /// delete it therefore
      if (this.recordData!.isInBox &&
          (this.recordData!.totalTime == null ||
              this.recordData!.totalTime! < kMinimumTotalTimeForStatisticInS)) {
        await this.recordData!.delete();
      }
      this.recordData = null;
      this.latestRecordStats = null;
    }
  }

  int? _timecodeToMS(String? timecode) {
    if (timecode != null) {
      List<String> recTimeFragments = timecode.split(':');

      return Duration(
        hours: int.parse(recTimeFragments[0]),
        minutes: int.parse(recTimeFragments[1]),
        seconds: int.parse(recTimeFragments[2].split('.')[0]),
      ).inMilliseconds;
    }
    return null;
  }

  /// Here we need to drill down to every single FilterSetting of every [Filter]
  /// a [SceneItem] can have and check if the values in those have been updated
  /// (which means the corresponding FilterSetting in [filterObjects] has a
  /// different value)
  bool _filterSettingsUnchanged(List<Map<String, dynamic>> filterObjects) =>
      this.currentSceneItems.every((sceneItem) {
        final filterObject = filterObjects.firstWhere(
          (filterObject) => filterObject['sourceName'] == sceneItem.sourceName,
        );

        if (sceneItem.filters.length !=
            (filterObject['response'] as GetSourceFilterListResponse)
                .filters
                .length) {
          return false;
        }

        return sceneItem.filters.every((filter) {
          final responseFilter =
              (filterObject['response'] as GetSourceFilterListResponse).filters
                  .firstWhere(
                    (responseFilter) =>
                        responseFilter.filterName == filter.filterName,
                  );

          if (filter.filterSettings.length !=
              responseFilter.filterSettings.length) {
            return false;
          }

          return filter.filterSettings.entries.every((filterSetting) {
            return filterSetting.value ==
                responseFilter.filterSettings.entries
                    .firstWhere(
                      (responseFilterSetting) =>
                          responseFilterSetting.key == filterSetting.key,
                    )
                    .value;
          });
        });
      });

  /// Currently (hopefully fixed someday) not all [Filter]s have default
  /// FilterSettings... some are just empty. To have a consistent experience
  /// with this circumstance, we need to remove FilterSettings which have
  /// been set back to a default value and we just don't have that default
  /// value
  void _removeEmptyDefaultFilterSettings(
    Map<String, dynamic> filterSettings,
    Map<String, dynamic> responseFilterSettings,
    Filter filter,
  ) {
    final defaultFilter = _defaultFilters.firstWhere(
      (defaultFilter) => defaultFilter.filterKind == filter.filterKind,
    );

    filterSettings.removeWhere(
      (key, value) =>
          (!responseFilterSettings.containsKey(key) &&
          !defaultFilter.filterSettings.containsKey(key)),
    );
  }

  Filter _populateFiltersWithDefaults(Filter filter) {
    try {
      final defaultFilterSettings = _defaultFilters
          .firstWhere(
            (defaultFilter) => defaultFilter.filterKind == filter.filterKind,
          )
          .filterSettings;

      final filterSettings = <String, dynamic>{}..addAll(filter.filterSettings);

      /// Other than in the update request for our [Filter]s, where we
      /// use the update function on map, we will use the putIfAbsent
      /// since we only want to add a default value when there is no
      /// other present because otherwise the changed value is the
      /// correct one.
      for (final defaultFilterSetting in defaultFilterSettings.entries) {
        filterSettings.putIfAbsent(
          defaultFilterSetting.key,
          () => defaultFilterSetting.value,
        );
      }

      return filter.copyWith(filterSettings: filterSettings);
    } catch (_) {
      return filter;
    }
  }

  void stopTimers() {
    _getStatsTimer?.cancel();
    _checkConnectionTimer?.cancel();
    _lanRetryTimer?.cancel();
    _previewRetry?.cancel();
    _previewHoldTimer?.cancel();
    _previewSceneOverrideTimer?.cancel();
    _mediaInProgramSettle?.cancel();
  }

  void fetchSceneItemsFilters() => NetworkHelper.sendBatchRequest(
    GetIt.instance<NetworkStore>().activeSession!.socket,
    RequestBatchType.FilterList,
    this.currentSceneItems
        .map(
          (sceneItem) => RequestBatchObject(RequestType.GetSourceFilterList, {
            'sourceName': sceneItem.sourceName,
          }),
        )
        .toList(),
  );

  /// Fetches the private settings (the OBS 32+ source color) of [items] in
  /// one batch - [sceneName] is the item's own scene: the displayed scene
  /// for top-level items, the parent group's source name for its children
  /// (same rule the mutations follow). Older OBS does not offer the
  /// request: no fetches then, rows stay untinted
  void _fetchSceneItemColors(String sceneName, Iterable<SceneItem> items) {
    if (!this.supportsRequest(RequestType.GetSceneItemPrivateSettings)) {
      return;
    }
    final session = GetIt.instance<NetworkStore>().activeSession;
    if (session == null) return;
    NetworkHelper.sendBatchRequest(
      session.socket,
      RequestBatchType.SceneItemPrivateSettings,
      [
        for (final sceneItem in items)
          if (sceneItem.sceneItemId != null)
            RequestBatchObject(RequestType.GetSceneItemPrivateSettings, {
              'sceneName': sceneName,
              'sceneItemId': sceneItem.sceneItemId,
            }),
      ],
    );
  }

  /// Drops cached source colors of [sceneName] whose item is gone (removed
  /// in OBS) - such items are part of no fetch, so nothing else would
  /// clear their entry
  void _reconcileSceneItemColors(String sceneName, Iterable<SceneItem> items) {
    final ids = {for (final sceneItem in items) sceneItem.sceneItemId};
    this.sceneItemColors.removeWhere((key, _) {
      final parts = sceneItemColorKeyParts(key);
      return parts != null &&
          parts.sceneName == sceneName &&
          !ids.contains(parts.sceneItemId);
    });
  }

  @action
  void init() {
    this.handleStream();
    this.initialRequests();

    /// Since [setupNetworkStoreHandling] gets called as soon as we connect
    /// to an OBS instance, we trigger this [Timer] which will check if
    /// the connection is still alive periodically - see [_checkOBSConnection]
    /// for more information_checkConnectionTimer
    _checkConnectionTimer?.cancel();
    _checkConnectionTimer = Timer(
      const Duration(seconds: 5),
      () => _checkOBSConnection(),
    );

    _periodicStatsRequest();
    _startLanRetry();
  }

  void _startLanRetry() {
    _lanRetryTimer?.cancel();
    _lanRetryTimer = Timer.periodic(this.lanRetryInterval, (_) => _retryLan());
  }

  /// Pro, paired, and the saved host only works on the home network
  static bool _canSwitchRoute(Connection connection) =>
      !kFoss &&
      connection.hasRemote &&
      GetIt.instance.isRegistered<ProStore>() &&
      GetIt.instance<ProStore>().isPro &&
      !(connection.isDomain ?? false) &&
      hostIsLanOnly(connection.host);

  static bool _onLocalNetwork(List<ConnectivityResult> results) =>
      results.contains(ConnectivityResult.wifi) ||
      results.contains(ConnectivityResult.ethernet);

  @visibleForTesting
  Future<void> retryLanNow() => _retryLan();

  /// The periodic relay -> LAN check (see [_lanRetryTimer])
  Future<void> _retryLan() async {
    final NetworkStore network = GetIt.instance<NetworkStore>();
    final Session? session = network.activeSession;
    if (_lanRetryInFlight ||
        _lanRetryBlocked ||
        this.reconnecting ||
        session == null ||
        !session.viaRemote ||
        network.obsTerminated ||
        !_canSwitchRoute(session.connection)) {
      return;
    }
    _lanRetryInFlight = true;
    try {
      if (!_onLocalNetwork(await this.networkNow()) ||
          !await _lanAnswers(session.connection) ||
          this.reconnecting ||
          _lanRetryBlocked ||
          !identical(network.activeSession, session)) {
        return;
      }
      GeneralHelper.advLog(
        'OBS answers on the local network now - switching from the remote '
        'relay to the local connection',
        includeInLogs: true,
      );
      await _reconnect(force: true, keepOnFailure: true);
    } finally {
      _lanRetryInFlight = false;
    }
  }

  /// Loads the per-input audio settings the inputs batch doesn't carry
  /// (balance, monitoring) - the advanced audio sheet calls this on open;
  /// live changes afterwards arrive via the Input* events
  void requestInputAudioSettings(String inputName) {
    final session = GetIt.instance<NetworkStore>().activeSession;
    if (session == null) return;
    NetworkHelper.sendRequest(
      session.socket,
      RequestType.GetInputAudioBalance,
      {'inputName': inputName},
    );
    NetworkHelper.sendRequest(
      session.socket,
      RequestType.GetInputAudioMonitorType,
      {'inputName': inputName},
    );
  }

  void requestMediaStatus(String inputName) {
    final session = GetIt.instance<NetworkStore>().activeSession;
    if (session == null) return;
    NetworkHelper.sendRequest(session.socket, RequestType.GetMediaInputStatus, {
      'inputName': inputName,
    });
  }

  /// Status, settings and in-program state of every media input - the
  /// Media hub calls this when it shows up; the input list reload keeps it
  /// current after
  void requestAllMediaStatus() {
    for (final input in this.mediaInputs) {
      if (input.inputName == null) continue;
      requestMediaStatus(input.inputName!);
      requestMediaSettings(input.inputName!);
    }
    requestMediaInProgram();
  }

  /// The Media hub's view of one media input - read it inside an Observer
  MediaPlayback mediaPlayback(String inputName) => MediaPlayback(
    status: this.mediaStatus[inputName],
    live: this.mediaInProgram[inputName] ?? true,
    behavior: this.mediaLiveBehavior[inputName],
  );

  /// Re-reads [mediaLiveBehavior] for one media input
  void requestMediaSettings(String inputName) {
    final session = GetIt.instance<NetworkStore>().activeSession;
    if (session == null) return;
    NetworkHelper.sendRequest(session.socket, RequestType.GetInputSettings, {
      'inputName': inputName,
    });
  }

  /// Re-reads GetSourceActive for the media inputs - cheap (one request per
  /// media input) and only issued on program-changing events
  void requestMediaInProgram() {
    final session = GetIt.instance<NetworkStore>().activeSession;
    if (session == null) return;
    for (final input in this.mediaInputs) {
      if (input.inputName == null) continue;
      NetworkHelper.sendRequest(session.socket, RequestType.GetSourceActive, {
        'sourceName': input.inputName,
      });
    }
  }

  /// OBS flips a source's active state on its next video frame, not with
  /// the program / transition event (measured ~55 ms after
  /// SceneTransitionEnded, OBS 32) - a read right at the event can still
  /// see the old state, and nothing would read again. A second read this
  /// much later catches the settled value
  static const Duration kMediaInProgramSettle = Duration(milliseconds: 250);

  Timer? _mediaInProgramSettle;

  /// Event-driven re-read - only once the hub has asked (no hub, no reads)
  void _refreshMediaInProgram() {
    if (this.mediaInProgram.isEmpty) return;
    requestMediaInProgram();
    _mediaInProgramSettle?.cancel();
    _mediaInProgramSettle = Timer(kMediaInProgramSettle, () {
      if (this.mediaInProgram.isNotEmpty) requestMediaInProgram();
    });
  }

  /// Media hub "Stop all": stops every media input that is playing or
  /// paused among [inputNames]
  void stopAllMedia(Iterable<String> inputNames) {
    for (final inputName in inputNames) {
      if (this.mediaStatus[inputName]?.active ?? false) {
        triggerMediaAction(inputName, kMediaActionStop);
      }
    }
  }

  /// Seek a media input to [cursorMs]. OBS fires no event for a seek, so
  /// the known position moves right away (the slider would snap back to
  /// the old extrapolated cursor otherwise) and is re-read on success - a
  /// rejection re-reads via the failed-mutation resync
  Future<ObsRequestAck> setMediaCursor(String inputName, int cursorMs) async {
    final MediaStatus? previous = this.mediaStatus[inputName];
    if (previous != null) {
      runInAction(
        () => this.mediaStatus[inputName] = MediaStatus(
          state: previous.state,
          duration: previous.duration,
          cursor: cursorMs,
          receivedAt: DateTime.now(),
        ),
      );
    }
    final ObsRequestAck ack = await this.sendMutation(
      RequestType.SetMediaInputCursor,
      fields: {'inputName': inputName, 'mediaCursor': cursorMs},
      label: 'Media seek',
    );
    if (ack.success) requestMediaStatus(inputName);
    return ack;
  }

  /// Play / pause / restart / stop a media input (`OBS_WEBSOCKET_MEDIA_INPUT_ACTION_*`)
  Future<ObsRequestAck> triggerMediaAction(String inputName, String action) =>
      this.sendMutation(
        RequestType.TriggerMediaInputAction,
        fields: {'inputName': inputName, 'mediaAction': action},
        label: 'Media control',
      );

  void _updateInput(String? inputName, Input Function(Input input) update) {
    if (inputName == null) return;
    this.allInputs = ObservableList.of(
      this.allInputs.map(
        (input) => input.inputName == inputName ? update(input) : input,
      ),
    );
  }

  /// The closed-socket check, now (tests: the periodic timer isn't running)
  @visibleForTesting
  Future<void> checkConnection() => _checkOBSConnection();

  /// Runs the connection check right away instead of waiting for the next
  /// periodic tick - called when the app comes back to the foreground or
  /// the device regains network, so a dropped socket starts reconnecting
  /// immediately. A reconnect loop already in flight owns the check (its
  /// timer is cancelled while it runs), so this is a no-op then.
  void checkConnectionNow() {
    if (this.reconnecting || _checkConnectionTimer?.isActive != true) return;
    _checkConnectionTimer!.cancel();
    _checkOBSConnection();
  }

  /// While using the device this app is running on while connected to an OBS
  /// instance, it may happen that we lose the connection due to OS background
  /// behaviour or because we lose network connection or other reasons. This function
  /// intents to check if the connection (in this case a WebSocket connection) is
  /// still active (no [closeCode] present) - if so, we try to establish a new connection.
  /// If we still have a [closeCode] after trying to establish a new connection, we
  /// set the [obsTerminated] flag to initiate that we can't reach OBS anymore and
  /// we get back to our [HomeView]
  @action
  Future<void> _checkOBSConnection() async {
    final Session? lost = GetIt.instance<NetworkStore>().activeSession;
    if (lost?.socket.closeCode != null &&
        !GetIt.instance<NetworkStore>().obsTerminated) {
      /// Code and reason say who ended it (1001 from dart:io's ping, the
      /// relay's 49xx, 4998 the relay watchdog, 1006 a dropped line)
      final String reason = lost!.socket.closeReason ?? '';
      GeneralHelper.advLog(
        'Lost active connection to OBS (${lost.viaRemote ? 'relay' : 'local'}, '
        'code ${lost.socket.closeCode}${reason.isEmpty ? '' : ': $reason'}), '
        'trying to reconnect',
        level: LogLevel.Warning,
        includeInLogs: true,
      );
      await _reconnect();
    } else {
      _checkConnectionTimer?.cancel();
      _checkConnectionTimer = Timer(
        const Duration(seconds: 3),
        () => _checkOBSConnection(),
      );
    }
  }

  /// The network changed while the dashboard is up (remote access, Pro):
  /// - Wi-Fi gone, only mobile data, on a LAN session to a home-network
  ///   address: that socket can't survive, but iOS only reports it dead
  ///   once the ping times out (up to ~30 s) - switch to the relay now.
  /// - Wi-Fi back on a relay session and OBS answers on the LAN: back to
  ///   the LAN (no relay overhead at home).
  /// Anything else: the usual closed-socket check.
  /// (Dogfood 2026-11-08: Wi-Fi off mid-session switched to the relay
  /// only after the old socket timed out.)
  Future<void> onNetworkChanged(List<ConnectivityResult> results) async {
    final NetworkStore network = GetIt.instance<NetworkStore>();
    final Session? session = network.activeSession;

    /// A new network: a LAN that refused the session may take it now
    _lanRetryBlocked = false;
    if (this.reconnecting || session == null || network.obsTerminated) return;
    final Connection connection = session.connection;
    final bool canSwitch = _canSwitchRoute(connection);

    if (canSwitch && !session.viaRemote && mobileDataOnly(results)) {
      GeneralHelper.advLog(
        'Wi-Fi gone - the local connection to OBS can\'t last, switching '
        'to the remote relay',
        includeInLogs: true,
      );
      return _reconnect(force: true);
    }
    if (canSwitch &&
        session.viaRemote &&
        _onLocalNetwork(results) &&
        await _lanAnswers(connection)) {
      if (this.reconnecting || !identical(network.activeSession, session)) {
        return;
      }
      GeneralHelper.advLog(
        'Back on the local network - switching from the remote relay to '
        'the local connection',
        includeInLogs: true,
      );
      return _reconnect(force: true, keepOnFailure: true);
    }
    this.checkConnectionNow();
  }

  /// OBS's port accepts a connection on the LAN (a quick probe before
  /// leaving a working relay session)
  static Future<bool> _lanAnswers(Connection connection) async {
    try {
      final Socket socket = await Socket.connect(
        connection.host,
        connection.port ?? 4455,
        timeout: const Duration(milliseconds: 1500),
      );
      socket.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// The reconnect loop. [force]: the current socket still looks open but
  /// is known to be the wrong route - replaced (and closed) right away.
  /// [keepOnFailure]: the current session still works (relay -> LAN) - one
  /// try only, and if the LAN doesn't take it (wrong saved password, OBS
  /// busy), stay on the current session instead of retrying and ending it.
  @action
  Future<void> _reconnect({
    bool force = false,
    bool keepOnFailure = false,
  }) async {
    final NetworkStore network = GetIt.instance<NetworkStore>();
    final Session? before = network.activeSession;
    if (before == null) return;
    _checkConnectionTimer?.cancel();
    this.reconnecting = true;
    this.routeSwitch = null;

    /// Nothing may hit the wire until the new socket is identified -
    /// polls on a dead socket only produce noise
    _pauseStatsPolling();
    WebSocketCloseCode? closeCode;
    int tries = 0;
    int attempts = 0;
    int quickLeft =
        !force &&
            before.viaRemote &&
            _relayMayBeBackSoon.contains(before.socket.closeCode)
        ? kRelayQuickRetries
        : 0;

    while ((Hive.box(
              HiveKeys.Settings.name,
            ).get(SettingsKeys.UnlimitedReconnects.name, defaultValue: false) ||
            tries < 5) &&
        !(keepOnFailure && attempts > 0) &&
        (closeCode == null || closeCode != WebSocketCloseCode.DontClose)) {
      /// First attempt right away - a WLAN blip is usually over by the
      /// time the drop is detected; back off between retries only
      bool quick = false;
      if (attempts > 0) {
        quick = quickLeft > 0;
        if (quick) quickLeft--;
        await Future.delayed(quick ? relayQuickRetryDelay : reconnectDelay);
      }
      closeCode = await network.setOBSWebSocket(
        network.activeSession!.connection,
        reconnect: true,
      );
      attempts++;
      if (!quick) tries++;
      GeneralHelper.advLog(
        '$attempts. attempt to reconnect${quick ? ' (relay, quick)' : ''}...',
        level: LogLevel.Warning,
        includeInLogs: true,
      );
    }
    if (closeCode != WebSocketCloseCode.DontClose &&
        keepOnFailure &&
        identical(network.activeSession, before) &&
        before.socket.closeCode == null) {
      /// The relay session is still up: the attempt only detached
      /// NetworkStore's pump - re-attach it and carry on as before.
      /// OBS answered on the LAN and refused: don't ask it again on this
      /// network ([_retryLan])
      _lanRetryBlocked = true;
      GeneralHelper.advLog(
        'Local connection to OBS failed (${closeCode?.message}) - staying '
        'on the remote relay',
        level: LogLevel.Warning,
        includeInLogs: true,
      );
      network.handleStream();
      this.reconnecting = false;
      _periodicStatsRequest();
      if (this.shouldRequestPreviewImage) _requestPreviewImage();
      _checkConnectionTimer?.cancel();
      _checkConnectionTimer = Timer(
        const Duration(seconds: 3),
        () => _checkOBSConnection(),
      );
    } else if (closeCode == null || closeCode != WebSocketCloseCode.DontClose) {
      GeneralHelper.advLog(
        'Not able to reconnect to OBS, initiating termination process!',
        level: LogLevel.Warning,
        includeInLogs: true,
      );
      if (force) before.socket.sink.close();
      network.obsTerminated = true;
    } else {
      GeneralHelper.advLog(
        'Successfully reconnected to OBS!',
        level: LogLevel.Warning,
        includeInLogs: true,
      );

      final Session after = network.activeSession!;

      /// The LAN didn't take it (unreachable after all), the relay leg
      /// did: a new relay session - don't hop relay -> relay every tick
      if (keepOnFailure && after.viaRemote) _lanRetryBlocked = true;
      if (!identical(before, after)) {
        /// A forced switch leaves the old socket open otherwise (the relay
        /// session would linger on the bridge)
        before.socket.sink.close();
      }
      this.routeSwitch = before.viaRemote == after.viaRemote
          ? null
          : after.viaRemote
          ? RouteSwitch.toRelay
          : RouteSwitch.toLan;

      this.reconnecting = false;
      this.handleStream();
      this.initialRequests();
      _periodicStatsRequest();

      /// The preview loop is response-driven - its last request died
      /// with the old socket, so kick it again
      if (this.shouldRequestPreviewImage) _requestPreviewImage();
      _checkConnectionTimer?.cancel();
      _checkConnectionTimer = Timer(
        const Duration(seconds: 3),
        () => _checkOBSConnection(),
      );
    }
  }

  @action
  void setShouldRequestPreviewImage(bool shouldRequestPreviewImage) {
    this.shouldRequestPreviewImage = shouldRequestPreviewImage;
    if (shouldRequestPreviewImage) {
      this.scenePreviewImageBytes = null;
      _programPictureScene.value = null;
      _studioPreviewImage.value = null;
      _studioPreviewPictureScene.value = null;
      _studioPreviewRequested = null;
      _resetPreviewTransitions();
      _requestPreviewImage();
    }
  }

  @action
  void toggleSceneItemGroupVisibility(SceneItem sceneItem) {
    this.currentSceneItems = ObservableList.of(
      this.currentSceneItems.map((currentSceneItem) {
        if (currentSceneItem == sceneItem) {
          return currentSceneItem.copyWith(
            displayGroup: !sceneItem.displayGroup,
          );
        }
        return currentSceneItem;
      }),
    );
  }

  @action
  void setEditSceneItemVisibility(bool editSceneItemVisibility) =>
      this.editSceneItemVisibility = editSceneItemVisibility;

  @action
  void setEditAudioVisibility(bool editAudioVisibility) =>
      this.editAudioVisibility = editAudioVisibility;

  @action
  void setEditSceneVisibility(bool editSceneVisibility) =>
      this.editSceneVisibility = editSceneVisibility;

  /// The app switches the program scene (scene tile, studio transition) -
  /// set optimistically, OBS confirms with its events. Also tells the
  /// preview a transition into [activeSceneName] is coming
  @action
  void setActiveSceneName(String activeSceneName) {
    this.activeSceneName = activeSceneName;

    /// An app switch beats every program read already in flight (e.g. the
    /// early read of the previous tap's transition) - those would put the
    /// dashboard back on the earlier scene. A rejected switch re-reads
    /// after this point, so it still lands
    _sceneOrdering.noteEvent(_SceneField.program);
    _previewTransitions.appSwitchRequested(activeSceneName, DateTime.now());
  }

  @action
  void setStudioModePreviewSceneName(String studioModePreviewSceneName) =>
      this.studioModePreviewSceneName = studioModePreviewSceneName;

  /// The last Studio Mode scene tile tap - a second tap on the same tile
  /// within [kStudioDoubleTapWindow] transitions it
  ({String scene, DateTime at})? _lastStudioSceneTap;

  /// A scene tile tapped while Studio Mode is shown: the scene goes to
  /// Preview right away (no waiting for a possible second tap - this is
  /// used live). A second tap on the same tile within
  /// [kStudioDoubleTapWindow] sends it to Program like the Transition
  /// button, with OBS' transition and duration (Settings -> Studio Mode ->
  /// Double Tap to Transition, on by default). OBS' own "Transition to
  /// scene when double-clicked" lives in its user config, which
  /// obs-websocket doesn't expose - so the app has its own setting.
  void studioSceneTapped(String sceneName, {DateTime? now}) {
    final DateTime at = now ?? DateTime.now();
    final last = _lastStudioSceneTap;
    final bool doubleTap =
        last != null &&
        last.scene == sceneName &&
        at.difference(last.at) <= kStudioDoubleTapWindow &&
        Hive.box(
          HiveKeys.Settings.name,
        ).get(SettingsKeys.StudioDoubleTapTransition.name, defaultValue: true);
    if (doubleTap) {
      _lastStudioSceneTap = null;
      this.transitionStudioMode();
      return;
    }
    _lastStudioSceneTap = (scene: sceneName, at: at);
    this.setStudioModePreviewSceneName(sceneName);
    this.sendMutation(
      RequestType.SetCurrentPreviewScene,
      fields: {'sceneName': sceneName},
      label: 'Preview scene switch',
    );
  }

  /// Screen readers: their double tap activates, so a scene tile offers
  /// this as a custom action instead - preview, then transition
  void studioSceneToProgram(String sceneName) {
    _lastStudioSceneTap = null;
    this.setStudioModePreviewSceneName(sceneName);
    this.sendMutation(
      RequestType.SetCurrentPreviewScene,
      fields: {'sceneName': sceneName},
      label: 'Preview scene switch',
    );
    this.transitionStudioMode();
  }

  /// Studio Mode: Preview to Program with OBS' transition (the Transition
  /// button, a double tap on a scene tile). OBS swaps program/preview and
  /// confirms via events; on failure the store re-reads GetSceneList
  void transitionStudioMode() {
    final String? preview = this.studioModePreviewSceneName;
    if (preview != null) this.setActiveSceneName(preview);
    this.sendMutation(
      RequestType.TriggerStudioModeTransition,
      label: 'Studio transition',
    );
  }

  @action
  Future<void> _handleEvent(BaseEvent event) async {
    if (event.eventType == null) {
      GeneralHelper.advLog(
        'NOT HANDLED - Event Incoming: ${event.jsonRAW['d']['eventType']}',
      );
    } else {
      if (event.eventType != EventType.InputVolumeMeters) {
        GeneralHelper.advLog('Event Incoming: ${event.eventType}');
      }
    }

    switch (event.eventType) {
      // Stream/Record output state: intentionally not handled here — the 1s
      // Stats batch owns isLive / isRecording / charts. See
      // docs/dashboard-store-websocket-audit.md
      // case EventType.StreamStateChanged:
      // case EventType.RecordStateChanged:
      case EventType.ReplayBufferStateChanged:
        ReplayBufferStateChangedEvent replayBufferStateChangedEvent =
            ReplayBufferStateChangedEvent(event.jsonRAW);
        this.isReplayBufferActive = replayBufferStateChangedEvent.outputActive;

        if (!this.isReplayBufferActive) {
          OverlayHandler.closeAnyOverlay();
        }
        break;
      case EventType.VirtualcamStateChanged:
        VirtualCamStateChangedEvent virtualCamStateChangedEvent =
            VirtualCamStateChangedEvent(event.jsonRAW);
        this.isVirtualCamActive = virtualCamStateChangedEvent.outputActive;
        break;
      case EventType.CurrentSceneCollectionChanging:

        /// OBS: requests during a collection change are undefined / crash-risk.
        _resetOrdering();
        _handleRequestsEvents = false;
        _pauseStatsPolling();
        break;
      case EventType.CurrentSceneCollectionChanged:
        CurrentSceneCollectionChangedEvent currentSceneCollectionChangedEvent =
            CurrentSceneCollectionChangedEvent(event.jsonRAW);

        NetworkHelper.sendRequest(
          GetIt.instance<NetworkStore>().activeSession!.socket,
          RequestType.GetSceneCollectionList,
        );

        OverlayHandler.closeAnyOverlay();
        _resetPreviewTransitions();

        /// Same-named transitions of another collection run differently
        _transitionSettings.clear();
        _previewTransitions.clearMeasurements();

        /// Same-named scenes of another collection carry their own source
        /// colors - the old collection's must not show until the re-read
        this.sceneItemColors.clear();

        this.currentSceneCollectionName =
            currentSceneCollectionChangedEvent.sceneCollectionName;

        /// The new collection is a fresh state base - invalidate everything
        /// in flight before the refresh burst re-reads it
        _resetOrdering();
        _handleRequestsEvents = true;
        _sceneCollectionRequests();

        /// The answer to the screenshot in flight was dropped with all the
        /// others since "Changing" - without a new request the preview
        /// stands still until a reconnect
        _previewRetry?.cancel();
        _previewInFlight = false;
        if (this.shouldRequestPreviewImage) _requestPreviewImage();
        _periodicStatsRequest();
        break;
      case EventType.SceneCollectionListChanged:
        SceneCollectionListChangedEvent sceneCollectionListChangedEvent =
            SceneCollectionListChangedEvent(event.jsonRAW);

        this.sceneCollections = ObservableList.of(
          sceneCollectionListChangedEvent.sceneCollections,
        );

        break;
      case EventType.CurrentProfileChanged:
        CurrentProfileChangedEvent currentProfileChangedEvent =
            CurrentProfileChangedEvent(event.jsonRAW);

        this.currentProfileName = currentProfileChangedEvent.profileName;

        /// Video settings and the record directory are per-profile in OBS -
        /// they changed with the switch and have no own events
        NetworkHelper.sendRequest(
          GetIt.instance<NetworkStore>().activeSession!.socket,
          RequestType.GetVideoSettings,
        );
        NetworkHelper.sendRequest(
          GetIt.instance<NetworkStore>().activeSession!.socket,
          RequestType.GetRecordDirectory,
        );
        break;
      case EventType.ProfileListChanged:
        ProfileListChangedEvent profileListChangedEvent =
            ProfileListChangedEvent(event.jsonRAW);

        this.profiles = ObservableList.of(profileListChangedEvent.profiles);

        break;
      case EventType.SceneListChanged:

        /// Structural change: every in-flight scene / scene-item read
        /// predates it and must not apply (audio is unaffected). The re-read
        /// captures fresh tags in the new epoch.
        _sceneOrdering.newEpoch();
        _sceneItemOrdering.newEpoch();
        _sendGetSceneList();
        break;
      case EventType.SceneNameChanged:

        /// A rename invalidates name-keyed journals (items, audio) and the
        /// scene list holds a stale name until re-read
        _sceneItemOrdering.newEpoch();
        _audioOrdering.newEpoch();
        _sendGetSceneList();
        break;
      case EventType.CurrentSceneTransitionChanged:
        NetworkHelper.sendRequest(
          GetIt.instance<NetworkStore>().activeSession!.socket,
          RequestType.GetSceneTransitionList,
        );
        break;
      case EventType.CurrentSceneTransitionDurationChanged:
        CurrentSceneTransitionDurationChangedEvent
        currentSceneTransitionDurationChangedEvent =
            CurrentSceneTransitionDurationChangedEvent(event.jsonRAW);

        this.currentTransition = this.currentTransition?.copyWith(
          transitionDuration:
              currentSceneTransitionDurationChangedEvent.transitionDuration,
        );
        break;
      case EventType.StudioModeStateChanged:
        StudioModeStateChangedEvent studioModeStateChangedEvent =
            StudioModeStateChangedEvent(event.jsonRAW);

        _sceneOrdering.noteEvent(_SceneField.studioMode);
        this.studioMode = studioModeStateChangedEvent.studioModeEnabled;

        /// OBS doesn't announce the preview scene it starts with. Also with
        /// the controls hidden - they can be turned on later
        if (this.studioMode) _sendGetSceneList();
        break;
      case EventType.CurrentProgramSceneChanged:
        CurrentProgramSceneChangedEvent currentProgramSceneChangedEvent =
            CurrentProgramSceneChangedEvent(event.jsonRAW);

        _sceneOrdering.noteEvent(_SceneField.program);
        _clearPreviewSceneOverride();

        this.activeSceneName = currentProgramSceneChangedEvent.sceneName;
        _requestDisplayedSceneItems();
        _refreshMediaInProgram();
        break;
      case EventType.SceneTransitionStarted:
        _sceneTransitionRunning.value = true;
        _onSceneTransitionStarted(SceneTransitionEvent(event.jsonRAW));
        break;
      case EventType.SceneTransitionVideoEnded:
        final String? endedName = SceneTransitionEvent(
          event.jsonRAW,
        ).transitionName;
        if (endedName != null) {
          _previewTransitions.videoEnded(endedName, DateTime.now());
        }
        break;
      case EventType.SceneTransitionEnded:
        _sceneTransitionRunning.value = false;
        _clearPreviewSceneOverride();
        if (this.studioMode) _checkStudioTransitionOver();

        /// Sources of the old scene only go inactive once the transition
        /// finished - re-read after it, not just on the program switch
        _refreshMediaInProgram();
        break;
      case EventType.CurrentPreviewSceneChanged:
        CurrentPreviewSceneChangedEvent currentPreviewSceneChangedEvent =
            CurrentPreviewSceneChangedEvent(event.jsonRAW);

        _sceneOrdering.noteEvent(_SceneField.preview);
        this.studioModePreviewSceneName =
            currentPreviewSceneChangedEvent.sceneName;

        if (Hive.box(HiveKeys.Settings.name).get(
              SettingsKeys.ExposeStudioControls.name,
              defaultValue: false,
            ) &&
            this.studioMode) {
          _requestDisplayedSceneItems();
        }
        break;

      /// Full collection refresh: scene items ↔ inputs/groups cross-cut;
      /// incremental patches are not worth the edge cases yet.
      case EventType.SceneItemCreated:
        _sceneCollectionRequests();
        break;
      case EventType.SceneItemRemoved:
        _sceneCollectionRequests();
        break;
      case EventType.InputNameChanged:

        /// A rename invalidates the name-keyed audio journal - in-flight
        /// input reads keyed by the old name must not apply
        _audioOrdering.newEpoch();
        _sceneCollectionRequests();
        break;

      /// Inputs created / removed without a scene-item change (global audio
      /// devices, unplaced sources) fire no scene event - re-read the list
      /// (its response chains the per-input audio re-read)
      case EventType.InputCreated:
      case EventType.InputRemoved:
        NetworkHelper.sendRequest(
          GetIt.instance<NetworkStore>().activeSession!.socket,
          RequestType.GetInputList,
        );
        break;
      case EventType.SceneItemListReindexed:
        _sceneCollectionRequests();
        break;
      case EventType.InputVolumeChanged:
        InputVolumeChangedEvent inputVolumeChangedEvent =
            InputVolumeChangedEvent(event.jsonRAW);

        _audioOrdering.noteEvent((
          inputVolumeChangedEvent.inputName,
          _AudioField.volume,
        ));
        this.allInputs = ObservableList.of(
          this.allInputs.map((input) {
            if (input.inputName == inputVolumeChangedEvent.inputName) {
              return input.copyWith(
                inputVolumeMul: inputVolumeChangedEvent.inputVolumeMul,
                inputVolumeDb: inputVolumeChangedEvent.inputVolumeDb,
              );
            }
            return input;
          }),
        );

        break;
      case EventType.InputVolumeMeters:
        InputVolumeMetersEvent inputVolumeMetersEvent = InputVolumeMetersEvent(
          event.jsonRAW,
        );

        this.allInputs = ObservableList.of(
          this.allInputs.map((input) {
            try {
              InputLevel inputLevel = inputVolumeMetersEvent.inputs.firstWhere(
                (inputLevel) => inputLevel.inputName == input.inputName,
              );

              if (input.inputName == inputLevel.inputName) {
                return input.copyWith(
                  inputLevelsMul: inputLevel.inputLevelsMul,
                );
              }
            } catch (e) {}

            return input;
          }),
        );

        break;
      case EventType.InputMuteStateChanged:
        InputMuteStateChangedEvent inputMuteStateChangedEvent =
            InputMuteStateChangedEvent(event.jsonRAW);

        _audioOrdering.noteEvent((
          inputMuteStateChangedEvent.inputName,
          _AudioField.mute,
        ));
        this.allInputs = ObservableList.of(
          this.allInputs.map((input) {
            if (input.inputName == inputMuteStateChangedEvent.inputName) {
              return input.copyWith(
                inputMuted: inputMuteStateChangedEvent.inputMuted,
              );
            }
            return input;
          }),
        );

        break;
      case EventType.SceneItemEnableStateChanged:
        SceneItemEnableStateChangedEvent sceneItemEnableStateChangedEvent =
            SceneItemEnableStateChangedEvent(event.jsonRAW);

        /// Any scene counts for the Media hub's in-program marker: an eye
        /// toggle inside a nested "Soundboard" scene changes what is heard
        /// without touching the displayed scene
        _refreshMediaInProgram();

        /// sceneItemId is only unique within a scene — ignore other scenes
        /// (incl. same-named scenes of other canvases); a shown group's
        /// event is for its children
        final enableScope = _itemEventScope(
          sceneItemEnableStateChangedEvent.sceneName,
          sceneItemEnableStateChangedEvent.sceneUuid,
        );
        if (enableScope == null) break;

        _sceneItemOrdering.noteEvent((
          sceneItemEnableStateChangedEvent.sceneName,
          sceneItemEnableStateChangedEvent.sceneItemId,
        ));

        this.currentSceneItems = ObservableList.of(
          this.currentSceneItems.map((sceneItem) {
            if (sceneItem.sceneItemId ==
                    sceneItemEnableStateChangedEvent.sceneItemId &&
                sceneItem.parentGroupName == enableScope.group) {
              return sceneItem.copyWith(
                sceneItemEnabled:
                    sceneItemEnableStateChangedEvent.sceneItemEnabled,
              );
            }
            return sceneItem;
          }),
        );
        break;
      case EventType.SceneItemLockStateChanged:
        SceneItemLockStateChangedEvent sceneItemLockStateChangedEvent =
            SceneItemLockStateChangedEvent(event.jsonRAW);

        /// Same per-scene id scoping as the enable state. Lock state isn't
        /// ordering-journaled: nothing optimistic writes it and every
        /// GetSceneItemList re-read carries the confirmed value anyway
        final lockScope = _itemEventScope(
          sceneItemLockStateChangedEvent.sceneName,
          sceneItemLockStateChangedEvent.sceneUuid,
        );
        if (lockScope == null) break;

        this.currentSceneItems = ObservableList.of(
          this.currentSceneItems.map((sceneItem) {
            if (sceneItem.sceneItemId ==
                    sceneItemLockStateChangedEvent.sceneItemId &&
                sceneItem.parentGroupName == lockScope.group) {
              return sceneItem.copyWith(
                sceneItemLocked: sceneItemLockStateChangedEvent.sceneItemLocked,
              );
            }
            return sceneItem;
          }),
        );
        break;
      case EventType.MediaInputPlaybackStarted:
      case EventType.MediaInputPlaybackEnded:
      case EventType.MediaInputActionTriggered:

        /// The events only say *that* something happened - re-read the
        /// state for inputs the media controls are showing
        final String? mediaInputName = event.json['inputName'];
        if (mediaInputName != null &&
            (this.mediaStates.containsKey(mediaInputName) ||
                this.mediaStatus.containsKey(mediaInputName))) {
          requestMediaStatus(mediaInputName);
        }
        break;
      case EventType.InputAudioBalanceChanged:
        final balanceEvent = InputAudioBalanceChangedEvent(event.jsonRAW);
        _updateInput(
          balanceEvent.inputName,
          (input) =>
              input.copyWith(audioBalance: balanceEvent.inputAudioBalance),
        );
        break;
      case EventType.InputAudioMonitorTypeChanged:
        final monitorEvent = InputAudioMonitorTypeChangedEvent(event.jsonRAW);
        _updateInput(
          monitorEvent.inputName,
          (input) => input.copyWith(monitorType: monitorEvent.monitorType),
        );
        break;
      case EventType.InputAudioSyncOffsetChanged:
        InputAudioSyncOffsetChangedEvent inputAudioSyncOffsetChangedEvent =
            InputAudioSyncOffsetChangedEvent(event.jsonRAW);

        this.allInputs = ObservableList.of(
          this.allInputs.map((input) {
            if (input.inputName == inputAudioSyncOffsetChangedEvent.inputName) {
              return input.copyWith(
                syncOffset:
                    inputAudioSyncOffsetChangedEvent.inputAudioSyncOffset,
              );
            }
            return input;
          }),
        );

        break;

      case EventType.SourceFilterEnableStateChanged:
        SourceFilterEnableStateChangedEvent
        sourceFilterEnableStateChangedEvent =
            SourceFilterEnableStateChangedEvent(event.jsonRAW);

        this.currentSceneItems = ObservableList.of(
          this.currentSceneItems.map((sceneItem) {
            if ((sceneItem.filters.isNotEmpty) &&
                sceneItem.sourceName ==
                    sourceFilterEnableStateChangedEvent.sourceName) {
              return sceneItem.copyWith(
                filters: sceneItem.filters.map((filter) {
                  if (filter.filterName ==
                      sourceFilterEnableStateChangedEvent.filterName) {
                    return filter.copyWith(
                      filterEnabled:
                          sourceFilterEnableStateChangedEvent.filterEnabled,
                    );
                  }
                  return filter;
                }).toList(),
              );
            }
            return sceneItem;
          }),
        );
        break;

      /// Structural filter changes (add / remove / rename / reorder /
      /// settings) - re-read the filters of the shown scene's items
      case EventType.SourceFilterCreated:
      case EventType.SourceFilterRemoved:
      case EventType.SourceFilterNameChanged:
      case EventType.SourceFilterListReindexed:
      case EventType.SourceFilterSettingsChanged:
        this.fetchSceneItemsFilters();
        break;
      case EventType.ExitStarted:
        await _finishPastStreamData();
        await _finishPastRecordData();
        this.stopTimers();
        GetIt.instance<NetworkStore>().obsTerminated = true;
        break;
      default:
        break;
    }
  }

  @action
  void _handleResponse(BaseResponse response) {
    /// One-off reads of other components (e.g. a non-main canvas' scenes or
    /// screenshots) - applying them here would overwrite the program state
    if (NetworkHelper.isScopedResponse(response.uuid)) return;

    if (response.requestType != RequestType.GetSourceScreenshot) {
      GeneralHelper.advLog('Response Incoming: ${(response.requestType)}');
    }

    if (response.requestType == RequestType.GetSourceScreenshot &&
        response.uuid != _previewRequestId) {
      return;
    }

    final bool succeeded = _obsRequestSucceeded(response);
    if (response.requestType == RequestType.GetSourceScreenshot && !succeeded) {
      _previewAnswered(succeeded: false);
    }
    if (!succeeded) return;

    switch (response.requestType) {
      case RequestType.GetVersion:
        GetVersionResponse getVersionResponse = GetVersionResponse(
          response.jsonRAW,
        );

        this.availableRequests = ObservableSet.of(
          getVersionResponse.availableRequests.cast<String>(),
        );
        this.obsVersion = getVersionResponse.obsVersion;

        if (!getVersionResponse.supportedImageFormats.contains('jpg') &&
            !getVersionResponse.supportedImageFormats.contains('jpeg')) {
          this.previewFileFormat = 'png';
        }

        if (!getVersionResponse.supportedImageFormats.contains('png')) {
          this.screenshotFileFormat = this.previewFileFormat;
        }
        break;
      case RequestType.GetRecordDirectory:
        GetRecordDirectoryResponse getRecordDirectoryResponse =
            GetRecordDirectoryResponse(response.jsonRAW);

        this.recordDirectory = getRecordDirectoryResponse.recordDirectory;
        break;
      case RequestType.GetVideoSettings:
        final GetVideoSettingsResponse videoSettings = GetVideoSettingsResponse(
          response.jsonRAW,
        );
        _canvasWidth = videoSettings.baseWidth;
        _obsFps = videoSettings.fps;
        break;
      case RequestType.GetSceneList:
        GetSceneListResponse getSceneListResponse = GetSceneListResponse(
          response.jsonRAW,
        );

        /// A scene event that arrived after this read was sent beats its
        /// (stale) value - per field; an empty tag queue means the response
        /// belongs to an untracked send and applies as before
        final sceneListTag = _sceneListTags.isEmpty
            ? null
            : _sceneListTags.removeFirst();
        if (sceneListTag == null ||
            _sceneOrdering.shouldApplyRead(_SceneField.program, sceneListTag)) {
          this.activeSceneName = getSceneListResponse.currentProgramSceneName;
        }
        if (sceneListTag == null ||
            _sceneOrdering.shouldApplyRead(_SceneField.preview, sceneListTag)) {
          this.studioModePreviewSceneName =
              getSceneListResponse.currentPreviewSceneName;
        }
        this.scenes = ObservableList.of(
          [...getSceneListResponse.scenes]
            ..sort((a, b) => b.sceneIndex - a.sceneIndex),
        );

        /// The displayed scene may have just been applied above - refresh its
        /// items (routed through the tagging wrapper like every send)
        _requestDisplayedSceneItems();
        break;
      case RequestType.GetSceneCollectionList:
        GetSceneCollectionListResponse getSceneCollectionListResponse =
            GetSceneCollectionListResponse(response.jsonRAW);

        this.sceneCollections = ObservableList.of(
          getSceneCollectionListResponse.sceneCollections,
        );

        this.currentSceneCollectionName =
            getSceneCollectionListResponse.currentSceneCollectionName;
        break;

      case RequestType.GetProfileList:
        GetProfileListResponse getProfileListResponse = GetProfileListResponse(
          response.jsonRAW,
        );

        this.profiles = ObservableList.of(getProfileListResponse.profiles);

        this.currentProfileName = getProfileListResponse.currentProfileName;
        break;
      case RequestType.GetSceneItemList:
        GetSceneItemListResponse getSceneItemListResponse =
            GetSceneItemListResponse(response.jsonRAW);

        /// The response carries no scene name - resolve it from the tracked
        /// request body and pop the tag captured when the read was sent. An
        /// enable-state event that arrived after the send beats this read.
        final sceneName =
            NetworkHelper.getRequestBodyForUUID(response.uuid)?['sceneName']
                as String?;
        final itemListTag =
            sceneName != null &&
                (_sceneItemListTags[sceneName]?.isNotEmpty ?? false)
            ? _sceneItemListTags[sceneName]!.removeFirst()
            : null;

        /// OBS answers requests from a thread pool, so responses can
        /// arrive out of send order: after a quick A -> B switch, A's item
        /// list may land after B's and would replace B's items. Only the
        /// displayed scene's list applies - the tag is popped above
        /// either way so the per-scene FIFO stays aligned
        if (sceneName != null && sceneName != _displayedSceneName) {
          break;
        }

        SceneItem applyItem(SceneItem item) {
          if (sceneName == null || itemListTag == null) return item;
          final id = item.sceneItemId;
          if (id == null) return item;
          if (_sceneItemOrdering.shouldApplyRead((
            sceneName,
            id,
          ), itemListTag)) {
            return item;
          }
          // an event beat this read - keep the event value already in state
          for (final current in this.currentSceneItems) {
            if (current.sceneItemId == id && current.parentGroupName == null) {
              return item.copyWith(sceneItemEnabled: current.sceneItemEnabled);
            }
          }
          return item;
        }

        this.currentSceneItems =
            ObservableList.of(
              getSceneItemListResponse.sceneItems.map(applyItem),
            )..sort(
              (sc1, sc2) =>
                  (sc2.sceneItemIndex ?? 0) - (sc1.sceneItemIndex ?? 0),
            );
        this.sceneItemsSceneName = sceneName;

        this.fetchSceneItemsFilters();

        /// The fresh list is all top-level items (children get spliced in
        /// by the group reads below) - refresh their source colors and drop
        /// colors of items this scene no longer has
        if (sceneName != null) {
          _reconcileSceneItemColors(sceneName, this.currentSceneItems);
          _fetchSceneItemColors(sceneName, this.currentSceneItems);
        }

        for (final sceneItem in this.currentSceneItems) {
          final groupSourceName = sceneItem.sourceName;
          if ((sceneItem.isGroup ?? false) && groupSourceName != null) {
            _sendGetGroupSceneItemList(groupSourceName);
          }
        }

        break;
      case RequestType.GetGroupSceneItemList:
        GetGroupSceneItemListResponse getGroupSceneItemListResponse =
            GetGroupSceneItemListResponse(response.jsonRAW);

        final requestBody = NetworkHelper.getRequestBodyForUUID(
          getGroupSceneItemListResponse.uuid,
        );
        if (requestBody == null) {
          GeneralHelper.advLog(
            'GetGroupSceneItemList: missing request body for uuid',
            level: LogLevel.Warning,
            includeInLogs: true,
          );
          break;
        }
        final parentSceneItemName = requestBody['sceneName'] as String?;

        /// Same ordering gate as GetSceneItemList, keyed by the group source
        /// name + child item id - only the child's enabled state is gated
        final groupItemListTag =
            parentSceneItemName != null &&
                (_groupSceneItemListTags[parentSceneItemName]?.isNotEmpty ??
                    false)
            ? _groupSceneItemListTags[parentSceneItemName]!.removeFirst()
            : null;

        SceneItem applyChild(SceneItem child) {
          final item = child.copyWith(parentGroupName: parentSceneItemName);
          if (parentSceneItemName == null || groupItemListTag == null) {
            return item;
          }
          final id = item.sceneItemId;
          if (id == null) return item;
          if (_sceneItemOrdering.shouldApplyRead((
            parentSceneItemName,
            id,
          ), groupItemListTag)) {
            return item;
          }
          // an event beat this read - keep the event value already in state
          for (final current in this.currentSceneItems) {
            if (current.parentGroupName == parentSceneItemName &&
                current.sceneItemId == id) {
              return item.copyWith(sceneItemEnabled: current.sceneItemEnabled);
            }
          }
          return item;
        }

        List<SceneItem> childrenSceneItems = getGroupSceneItemListResponse
            .sceneItems
            .map(applyChild)
            .toList();

        /// Same out-of-order guard as GetSceneItemList: a group read sent
        /// for the previous scene finds no parent here and drops below;
        /// one whose group name also exists in the new scene would splice
        /// its children in twice, so skip when they are already present
        if (this.currentSceneItems.any(
          (sceneItem) => sceneItem.parentGroupName == parentSceneItemName,
        )) {
          break;
        }

        final parentIndex = this.currentSceneItems.indexWhere(
          (sceneItem) =>
              (sceneItem.isGroup ?? false) &&
              sceneItem.sourceName == parentSceneItemName,
        );
        if (parentIndex < 0) break;

        this.currentSceneItems = ObservableList.of([
          ...this.currentSceneItems..insertAll(
            parentIndex + 1,
            childrenSceneItems..sort(
              (sc1, sc2) =>
                  (sc2.sceneItemIndex ?? 0) - (sc1.sceneItemIndex ?? 0),
            ),
          ),
        ]);

        /// Group children look up their private settings by the group's
        /// source name (same rule as mutations)
        if (parentSceneItemName != null) {
          _reconcileSceneItemColors(parentSceneItemName, childrenSceneItems);
          _fetchSceneItemColors(parentSceneItemName, childrenSceneItems);
        }

        break;
      case RequestType.GetInputList:
        GetInputListResponse getInputListResponse = GetInputListResponse(
          response.jsonRAW,
        );

        this.allInputs = ObservableList.of(getInputListResponse.inputs);

        /// Media hub: drop stale entries (renamed / removed inputs, other
        /// collection) and refresh the rest once the hub has asked
        final Set<String> mediaNames = {
          for (final input in this.mediaInputs)
            if (input.inputName != null) input.inputName!,
        };
        this.mediaStatus.removeWhere((name, _) => !mediaNames.contains(name));
        this.mediaInProgram.removeWhere(
          (name, _) => !mediaNames.contains(name),
        );
        this.mediaLiveBehavior.removeWhere(
          (name, _) => !mediaNames.contains(name),
        );
        if (this.mediaStatus.isNotEmpty || this.mediaInProgram.isNotEmpty) {
          requestAllMediaStatus();
        }

        /// Tag the batch so an InputVolumeChanged / InputMuteStateChanged
        /// event that arrives while it is in flight beats its stale values
        _inputBatchTags.add(_audioOrdering.capture());
        NetworkHelper.sendBatchRequest(
          GetIt.instance<NetworkStore>().activeSession!.socket,
          RequestBatchType.Input,
          [
            for (var input in this.allInputs) ...[
              RequestBatchObject(RequestType.GetInputVolume, {
                'inputName': input.inputName,
              }),
              RequestBatchObject(RequestType.GetInputMute, {
                'inputName': input.inputName,
              }),
              RequestBatchObject(RequestType.GetInputAudioSyncOffset, {
                'inputName': input.inputName,
              }),
            ],
          ],
        );
        break;
      case RequestType.GetSceneTransitionList:
        GetSceneTransitionListResponse getSceneTransitionListResponse =
            GetSceneTransitionListResponse(response.jsonRAW);

        this.availableTransitions = getSceneTransitionListResponse.transitions;

        NetworkHelper.sendRequest(
          GetIt.instance<NetworkStore>().activeSession!.socket,
          RequestType.GetCurrentSceneTransition,
        );
        break;
      case RequestType.GetCurrentSceneTransition:
        GetCurrentSceneTransitionResponse getCurrentSceneTransitionResponse =
            GetCurrentSceneTransitionResponse(response.jsonRAW);

        final Object? currentSettings =
            getCurrentSceneTransitionResponse.transitionSettings;
        if (currentSettings is Map) {
          _transitionSettings[getCurrentSceneTransitionResponse
              .transitionName] = Map<String, dynamic>.from(
            currentSettings,
          );
        }

        this.currentTransition = Transition(
          transitionName: getCurrentSceneTransitionResponse.transitionName,
          transitionKind: getCurrentSceneTransitionResponse.transitionKind,
          transitionFixed: getCurrentSceneTransitionResponse.transitionFixed,
          transitionDuration:
              getCurrentSceneTransitionResponse.transitionDuration,
          transitionConfigurable:
              getCurrentSceneTransitionResponse.transitionConfigurable,
          transitionSettings:
              getCurrentSceneTransitionResponse.transitionSettings,
        );
        break;
      case RequestType.GetStudioModeEnabled:
        GetStudioModeEnabledResponse getStudioModeEnabledResponse =
            GetStudioModeEnabledResponse(response.jsonRAW);

        final studioModeTag = _studioModeTags.isEmpty
            ? null
            : _studioModeTags.removeFirst();
        if (studioModeTag == null ||
            _sceneOrdering.shouldApplyRead(
              _SceneField.studioMode,
              studioModeTag,
            )) {
          this.studioMode = getStudioModeEnabledResponse.studioModeEnabled;
        }
        if (Hive.box(HiveKeys.Settings.name).get(
              SettingsKeys.ExposeStudioControls.name,
              defaultValue: false,
            ) &&
            this.studioMode) {
          _sendGetSceneList();
        }
        break;
      // case RequestType.GetStreamStatus:
      //   GetStreamStatusResponse getStreamStatusResponse =
      //       GetStreamStatusResponse(response.jsonRAW);

      //   this.isLive = getStreamStatusResponse.outputActive;

      //   if (this.isLive) {
      //     this.latestStreamTimeDurationMS =
      //         _timecodeToMS(getStreamStatusResponse.outputTimecode);
      //   }
      //   break;
      // case RequestType.GetRecordStatus:
      //   GetRecordStatusResponse getRecordStatusResponse =
      //       GetRecordStatusResponse(response.jsonRAW);

      //   this.isRecordingPaused = getRecordStatusResponse.ouputPaused ?? false;
      //   this.isRecording = this.isRecordingPaused
      //       ? true
      //       : getRecordStatusResponse.outputActive;

      //   if (this.isRecording) {
      //     this.latestRecordTimeDurationMS =
      //         _timecodeToMS(getRecordStatusResponse.outputTimecode);
      //   }
      //   break;
      case RequestType.GetReplayBufferStatus:
        GetReplayBufferStatusResponse getReplayBufferStatusResponse =
            GetReplayBufferStatusResponse(response.jsonRAW);

        this.isReplayBufferActive =
            getReplayBufferStatusResponse.isReplayBufferActive ?? false;

        break;
      case RequestType.GetVirtualCamStatus:
        GetVirtualCamStatusResponse getVirtualCamStatusResponse =
            GetVirtualCamStatusResponse(response.jsonRAW);

        this.isVirtualCamActive = getVirtualCamStatusResponse.outputActive;

        break;
      case RequestType.GetSpecialInputs:
        GetSpecialInputsResponse getSpecialInputsResponse =
            GetSpecialInputsResponse(response.jsonRAW);

        this.globalInputNames = ObservableList.of([
          if (getSpecialInputsResponse.desktop1 != null)
            getSpecialInputsResponse.desktop1!,
          if (getSpecialInputsResponse.desktop2 != null)
            getSpecialInputsResponse.desktop2!,
          if (getSpecialInputsResponse.mic1 != null)
            getSpecialInputsResponse.mic1!,
          if (getSpecialInputsResponse.mic2 != null)
            getSpecialInputsResponse.mic2!,
          if (getSpecialInputsResponse.mic3 != null)
            getSpecialInputsResponse.mic3!,
          if (getSpecialInputsResponse.mic4 != null)
            getSpecialInputsResponse.mic4!,
        ]);

        break;
      case RequestType.GetInputVolume:
        GetInputVolumeResponse getInputVolumeResponse = GetInputVolumeResponse(
          response.jsonRAW,
        );

        final requestData = NetworkHelper.getRequestBodyForUUID(
          getInputVolumeResponse.uuid,
        );
        if (requestData == null) break;

        /// An InputVolumeChanged event that arrived after this read was sent
        /// beats its (stale) value - keep the event value already in state.
        /// An empty tag queue means the response belongs to an untracked
        /// send and applies as before
        final volumeInputName = requestData['inputName'] as String?;
        final volumeTag =
            volumeInputName != null &&
                (_inputReadTags[(volumeInputName, _AudioField.volume)]
                        ?.isNotEmpty ??
                    false)
            ? _inputReadTags[(volumeInputName, _AudioField.volume)]!
                  .removeFirst()
            : null;
        if (volumeTag != null &&
            volumeInputName != null &&
            !_audioOrdering.shouldApplyRead((
              volumeInputName,
              _AudioField.volume,
            ), volumeTag)) {
          break;
        }

        this.allInputs = ObservableList.of(
          this.allInputs.map((input) {
            if (input.inputName == requestData['inputName']) {
              return input.copyWith(
                inputVolumeDb: getInputVolumeResponse.inputVolumeDb,
                inputVolumeMul: getInputVolumeResponse.inputVolumeMul,
              );
            }
            return input;
          }),
        );

        break;
      case RequestType.GetInputMute:
        GetInputMuteResponse getInputMuteResponse = GetInputMuteResponse(
          response.jsonRAW,
        );

        final requestData = NetworkHelper.getRequestBodyForUUID(response.uuid);
        if (requestData == null) break;

        /// InputMuteStateChanged pendant of the GetInputVolume gate above
        final muteInputName = requestData['inputName'] as String?;
        final muteTag =
            muteInputName != null &&
                (_inputReadTags[(muteInputName, _AudioField.mute)]
                        ?.isNotEmpty ??
                    false)
            ? _inputReadTags[(muteInputName, _AudioField.mute)]!.removeFirst()
            : null;
        if (muteTag != null &&
            muteInputName != null &&
            !_audioOrdering.shouldApplyRead((
              muteInputName,
              _AudioField.mute,
            ), muteTag)) {
          break;
        }

        this.allInputs = ObservableList.of(
          this.allInputs.map((input) {
            if (input.inputName == requestData['inputName']) {
              return input.copyWith(
                inputMuted: getInputMuteResponse.inputMuted,
              );
            }
            return input;
          }),
        );
        break;
      case RequestType.GetMediaInputStatus:
        final requestData = NetworkHelper.getRequestBodyForUUID(response.uuid);
        final String? mediaInputName = requestData?['inputName'];
        if (mediaInputName != null) {
          final status = GetMediaInputStatusResponse(response.jsonRAW);
          this.mediaStates[mediaInputName] = status.mediaState;
          this.mediaStatus[mediaInputName] = MediaStatus(
            state: status.mediaState,
            duration: status.mediaDuration,
            cursor: status.mediaCursor,
            receivedAt: DateTime.now(),
          );
        }
        break;
      case RequestType.GetSourceActive:
        final requestData = NetworkHelper.getRequestBodyForUUID(response.uuid);
        final String? sourceName = requestData?['sourceName'];
        if (sourceName != null) {
          final bool active = GetSourceActiveResponse(
            response.jsonRAW,
          ).videoActive;
          final bool? before = this.mediaInProgram[sourceName];
          this.mediaInProgram[sourceName] = active;

          /// Entering or leaving the live scene can change playback
          /// without a media event of its own (a source that restarts on
          /// activation stops on leaving and starts again once live) -
          /// re-read so the hub shows the real state and cursor
          if (before != null && before != active) {
            requestMediaStatus(sourceName);
          }
        }
        break;
      case RequestType.GetInputSettings:

        /// Only media inputs are kept - other readers (the text source
        /// sheet) listen for their own answer
        final requestData = NetworkHelper.getRequestBodyForUUID(response.uuid);
        final String? inputName = requestData?['inputName'];
        final MediaLiveBehavior? behavior = mediaLiveBehaviorOf(
          response.json['inputKind'] as String?,
          (response.json['inputSettings'] as Map?)?.cast<String, dynamic>(),
        );
        if (inputName != null && behavior != null) {
          this.mediaLiveBehavior[inputName] = behavior;
        }
        break;
      case RequestType.GetInputAudioBalance:
        final requestData = NetworkHelper.getRequestBodyForUUID(response.uuid);
        _updateInput(
          requestData?['inputName'] as String?,
          (input) => input.copyWith(
            audioBalance: GetInputAudioBalanceResponse(
              response.jsonRAW,
            ).inputAudioBalance,
          ),
        );
        break;
      case RequestType.GetInputAudioMonitorType:
        final requestData = NetworkHelper.getRequestBodyForUUID(response.uuid);
        _updateInput(
          requestData?['inputName'] as String?,
          (input) => input.copyWith(
            monitorType: GetInputAudioMonitorTypeResponse(
              response.jsonRAW,
            ).monitorType,
          ),
        );
        break;
      case RequestType.GetInputAudioSyncOffset:
        GetInputAudioSyncOffsetResponse getInputAudioSyncOffsetResponse =
            GetInputAudioSyncOffsetResponse(response.jsonRAW);

        final requestData = NetworkHelper.getRequestBodyForUUID(response.uuid);
        if (requestData == null) break;

        this.allInputs = ObservableList.of(
          this.allInputs.map((input) {
            if (input.inputName == requestData['inputName']) {
              return input.copyWith(
                syncOffset:
                    getInputAudioSyncOffsetResponse.inputAudioSyncOffset,
              );
            }
            return input;
          }),
        );
        break;
      case RequestType.GetSourceScreenshot:
        GetSourceScreenshotResponse getSourceScreenshotResponse =
            GetSourceScreenshotResponse(response.jsonRAW);

        _applyPreviewFrame(
          _previewInFlightScene,
          base64Decode(getSourceScreenshotResponse.imageData.split(',')[1]),
        );

        _previewAnswered(succeeded: true);
        break;
      // case RequestType.SaveSourceScreenshot:
      //   SaveSourceScreenshotResponse saveSourceScreenshotResponse =
      //       SaveSourceScreenshotResponse(response.jsonRAW);

      //   this.manualScreenshotImageBytes =
      //       base64Decode(saveSourceScreenshotResponse.imageData.split(',')[1]);
      //   break;
      case RequestType.GetHotkeyList:
        GetHotkeyListResponse getHotkeyListResponse = GetHotkeyListResponse(
          response.jsonRAW,
        );

        this.hotkeys = ObservableSet.of(
          Set.of(getHotkeyListResponse.hotkeys).map((name) => Hotkey(name)),
        );
        break;
      default:
        break;
    }
  }

  /// Returns false when OBS rejected the request — skip applying responseData.
  bool _obsRequestSucceeded(BaseResponse response) {
    if (response.status.result) return true;

    GeneralHelper.advLog(
      'OBS request failed: ${response.requestType} '
      '(code ${response.status.code}'
      '${response.status.comment != null ? ", ${response.status.comment}" : ""})',
      level: LogLevel.Warning,
      includeInLogs: true,
    );
    return false;
  }

  @action
  Future<void> _handleBatchResponse(BaseBatchResponse batchResponse) async {
    if (batchResponse.batchRequestType != RequestBatchType.Stats) {
      GeneralHelper.advLog(
        'Batch Response Incoming: ${batchResponse.batchRequestType}',
      );
    }

    switch (batchResponse.batchRequestType) {
      case RequestBatchType.Stats:
        StatsBatchResponse statsBatchResponse = StatsBatchResponse(
          batchResponse.jsonRAW,
        );

        if (!_obsRequestSucceeded(statsBatchResponse.streamStatus) ||
            !_obsRequestSucceeded(statsBatchResponse.recordStatus) ||
            !_obsRequestSucceeded(statsBatchResponse.stats)) {
          break;
        }

        this.latestOBSStats = statsBatchResponse.stats;

        /// Set the timestamps or recording and streaming according
        /// to the current status received by the batch
        this.latestRecordTimeDurationMS = _timecodeToMS(
          statsBatchResponse.recordStatus.outputTimecode,
        );
        this.latestStreamTimeDurationMS = _timecodeToMS(
          statsBatchResponse.streamStatus.outputTimecode,
        );

        this.isRecordingPaused =
            statsBatchResponse.recordStatus.outputPaused ?? false;

        bool previouslyRecording = this.isRecording;
        this.isRecording = this.isRecordingPaused
            ? true
            : statsBatchResponse.recordStatus.outputActive;

        /// We were recording and this batch request now indicates we are
        /// not recording anymore - we can finish our recording statistic
        if (previouslyRecording && !this.isRecording) {
          _finishPastRecordData();
        }

        bool previouslyLive = this.isLive;
        this.isLive = statsBatchResponse.streamStatus.outputActive;

        /// We were live and this batch request now indicates we are
        /// not live anymore - we can finish our stream statistic
        if (previouslyLive && !this.isLive) {
          _finishPastStreamData();
        }

        if (this.isLive) {
          /// Make sure our temp value is lower than the actual bytes emitted
          /// (might not be the case when starting and stopping the stream
          /// multiple times in a session and the value of the response gets
          /// resetted)
          if (_streamBytes > statsBatchResponse.streamStatus.outputBytes) {
            _streamBytes = statsBatchResponse.streamStatus.outputBytes;
          }

          this.latestStreamStats = StreamStats(
            kbitsPerSec:
                (statsBatchResponse.streamStatus.outputBytes - _streamBytes) ~/
                125,
            totalTime:
                (_timecodeToMS(
                      statsBatchResponse.streamStatus.outputTimecode,
                    ) ??
                    0) ~/
                1000,
            fps: statsBatchResponse.stats.activeFps,
            renderTotalFrames:
                statsBatchResponse.stats.renderTotalFrames -
                _streamStartedRenderFramesTotal,
            renderSkippedFrames:
                statsBatchResponse.stats.renderSkippedFrames -
                _streamStartedRenderFramesSkipped,
            outputTotalFrames:
                statsBatchResponse.streamStatus.outputTotalFrames,
            outputSkippedFrames:
                statsBatchResponse.streamStatus.outputSkippedFrames,
            averageFrameTime: statsBatchResponse.stats.averageFrameRenderTime,
            cpuUsage: statsBatchResponse.stats.cpuUsage,
            memoryUsage: statsBatchResponse.stats.memoryUsage,
            freeDiskSpace: statsBatchResponse.stats.availableDiskSpace,
          );

          if (this.streamData == null) {
            _manageStreamDataInit();
          }

          /// Set temp bytes to current for next iteration to correctly caluclate
          /// kbits
          _streamBytes = statsBatchResponse.streamStatus.outputBytes;

          this.streamData!.addStreamStats(this.latestStreamStats!);
          await this.streamData!.save();
        } else {
          /// While we are not streaming, we set the render data to the current
          /// value as exposed by the general OBS stats wo when we start to
          /// stream, we can subtract this value by all upcoming stats so
          /// we have the ones which have been generated while streaming
          _streamStartedRenderFramesTotal =
              statsBatchResponse.stats.renderTotalFrames;
          _streamStartedRenderFramesSkipped =
              statsBatchResponse.stats.renderSkippedFrames;
        }

        if (this.isRecording && !this.isRecordingPaused) {
          /// Make sure our temp value is lower than the actual bytes emitted
          /// (might not be the case when starting and stopping the stream
          /// multiple times in a session and the value of the response gets
          /// resetted)
          if (_recordBytes > statsBatchResponse.recordStatus.outputBytes) {
            _recordBytes = statsBatchResponse.recordStatus.outputBytes;
          }

          this.latestRecordStats = RecordStats(
            kbitsPerSec:
                (statsBatchResponse.recordStatus.outputBytes - _recordBytes) ~/
                125,
            totalTime:
                (_timecodeToMS(
                      statsBatchResponse.recordStatus.outputTimecode,
                    ) ??
                    0) ~/
                1000,
            fps: statsBatchResponse.stats.activeFps,
            renderTotalFrames:
                statsBatchResponse.stats.renderTotalFrames -
                _recordingStartedRenderFramesTotal,
            renderSkippedFrames:
                statsBatchResponse.stats.renderSkippedFrames -
                _recordingStartedRenderFramesSkipped,
            outputTotalFrames: statsBatchResponse.stats.outputTotalFrames,
            outputSkippedFrames: statsBatchResponse.stats.outputSkippedFrames,
            averageFrameTime: statsBatchResponse.stats.averageFrameRenderTime,
            cpuUsage: statsBatchResponse.stats.cpuUsage,
            memoryUsage: statsBatchResponse.stats.memoryUsage,
            freeDiskSpace: statsBatchResponse.stats.availableDiskSpace,
          );

          if (this.recordData == null) {
            _manageRecordDataInit();
          }

          /// Set temp bytes to current for next iteration to correctly caluclate
          /// kbits
          _recordBytes = statsBatchResponse.recordStatus.outputBytes;

          this.recordData!.addRecordStats(this.latestRecordStats!);
          await this.recordData!.save();
        } else {
          /// While we are not recording, we set the render data to the current
          /// value as exposed by the general OBS stats wo when we start to
          /// record, we can subtract this value by all upcoming stats so
          /// we have the ones which have been generated while recording
          _recordingStartedRenderFramesTotal =
              statsBatchResponse.stats.renderTotalFrames;
          _recordingStartedRenderFramesSkipped =
              statsBatchResponse.stats.renderSkippedFrames;
        }
        break;
      case RequestBatchType.Input:
        InputsBatchResponse inputsBatchResponse = InputsBatchResponse(
          batchResponse.jsonRAW,
        );

        final requestBatchObjects = NetworkHelper.getRequestBatchBodyForUUID(
          inputsBatchResponse.uuid,
        )!;

        /// Pop the tag captured when this batch was sent - an
        /// InputVolumeChanged / InputMuteStateChanged event that arrived
        /// after the send beats the batch's (stale) values for that input.
        /// An empty queue means the batch was untracked and applies as before
        final inputBatchTag = _inputBatchTags.isEmpty
            ? null
            : _inputBatchTags.removeFirst();

        /// No audio (InvalidResourceState), or removed in OBS while the
        /// batch was under way (ResourceNotFound) - those answers are empty
        final Set<String?> failed = {
          for (final response in inputsBatchResponse.responses)
            if (!response.status.result) response.uuid,
        };
        final Set<Object?> unreadable = {
          for (final request in requestBatchObjects)
            if (failed.contains(request.uuid)) request.body!['inputName'],
        };
        final validGetInputMuteRespones = inputsBatchResponse.inputsMute.where(
          (getInputMuteRespone) => !failed.contains(getInputMuteRespone.uuid),
        );

        List<Map<String, dynamic>> muteObjects = [];
        List<Map<String, dynamic>> volumeObjects = [];
        List<Map<String, dynamic>> syncOffsetObjects = [];

        for (final validGetInputMuteRespone in validGetInputMuteRespones) {
          for (final requestBatchObject in requestBatchObjects) {
            if (validGetInputMuteRespone.uuid == requestBatchObject.uuid &&
                !unreadable.contains(requestBatchObject.body!['inputName'])) {
              muteObjects.add({
                'inputName': requestBatchObject.body!['inputName'],
                'response': validGetInputMuteRespone,
              });
              break;
            }
          }
        }

        for (final muteObject in muteObjects) {
          for (final requestBatchObject in requestBatchObjects) {
            if (requestBatchObject.type == RequestType.GetInputVolume &&
                muteObject['inputName'] ==
                    requestBatchObject.body!['inputName']) {
              volumeObjects.add({
                'inputName': requestBatchObject.body!['inputName'],
                'response': inputsBatchResponse.inputsVolume.firstWhere(
                  (getInputVolumeResponse) =>
                      getInputVolumeResponse.uuid == requestBatchObject.uuid,
                ),
              });
              break;
            }
          }
        }

        for (final muteObject in muteObjects) {
          for (final requestBatchObject in requestBatchObjects) {
            if (requestBatchObject.type ==
                    RequestType.GetInputAudioSyncOffset &&
                muteObject['inputName'] ==
                    requestBatchObject.body!['inputName']) {
              syncOffsetObjects.add({
                'inputName': requestBatchObject.body!['inputName'],
                'response': inputsBatchResponse.inputsAudioSyncOffset
                    .firstWhere(
                      (getInputAudioSyncOffset) =>
                          getInputAudioSyncOffset.uuid ==
                          requestBatchObject.uuid,
                    ),
              });
              break;
            }
          }
        }

        this.allInputs = ObservableList.of(
          this.allInputs
              .where(
                (tempInput) => muteObjects.any(
                  (muteObject) =>
                      muteObject['inputName'] == tempInput.inputName,
                ),
              )
              .map((tempInput) {
                final muteObject = muteObjects.firstWhere(
                  (muteObject) =>
                      muteObject['inputName'] == tempInput.inputName,
                );

                final volumeObject = volumeObjects.firstWhere(
                  (volumeObject) =>
                      volumeObject['inputName'] == tempInput.inputName,
                );

                final syncOffsetObject = syncOffsetObjects.firstWhere(
                  (syncOffsetObject) =>
                      syncOffsetObject['inputName'] == tempInput.inputName,
                );

                /// Gated per input + field: an event that beat this batch
                /// keeps the event value already in state; syncOffset is
                /// deliberately not gated (no event journals it)
                final batchInputName = tempInput.inputName;
                final applyVolume =
                    inputBatchTag == null ||
                    batchInputName == null ||
                    _audioOrdering.shouldApplyRead((
                      batchInputName,
                      _AudioField.volume,
                    ), inputBatchTag);
                final applyMute =
                    inputBatchTag == null ||
                    batchInputName == null ||
                    _audioOrdering.shouldApplyRead((
                      batchInputName,
                      _AudioField.mute,
                    ), inputBatchTag);

                tempInput = tempInput.copyWith(
                  inputVolumeDb: applyVolume
                      ? (volumeObject['response'] as GetInputVolumeResponse)
                            .inputVolumeDb
                      : tempInput.inputVolumeDb,
                  inputVolumeMul: applyVolume
                      ? (volumeObject['response'] as GetInputVolumeResponse)
                            .inputVolumeMul
                      : tempInput.inputVolumeMul,
                  inputMuted: applyMute
                      ? (muteObject['response'] as GetInputMuteResponse)
                            .inputMuted
                      : tempInput.inputMuted,
                  syncOffset:
                      (syncOffsetObject['response']
                              as GetInputAudioSyncOffsetResponse)
                          .inputAudioSyncOffset,
                );

                return tempInput;
              }),
        );

        break;
      case RequestBatchType.Screenshot:
        ScreenshotBatchResponse screenshotBatchResponse =
            ScreenshotBatchResponse(batchResponse.jsonRAW);

        if (!_obsRequestSucceeded(
          screenshotBatchResponse.getSourceScreenshotResponse,
        )) {
          break;
        }

        this.manualScreenshotImageBytes = base64Decode(
          screenshotBatchResponse.getSourceScreenshotResponse.imageData.split(
            ',',
          )[1],
        );
        break;

      case RequestBatchType.FilterList:
        FilterListBatchResponse filterListBatchResponse =
            FilterListBatchResponse(batchResponse.jsonRAW);
        final requestBatchObjects = NetworkHelper.getRequestBatchBodyForUUID(
          filterListBatchResponse.uuid,
        );
        if (requestBatchObjects == null) {
          GeneralHelper.advLog(
            'FilterList batch: missing request bodies for uuid',
            level: LogLevel.Warning,
            includeInLogs: true,
          );
          break;
        }

        List<Map<String, dynamic>> filterObjects = [];

        for (final getSourceFilterListResponse
            in filterListBatchResponse.filterLists) {
          if (!_obsRequestSucceeded(getSourceFilterListResponse)) continue;

          for (final requestBatchObject in requestBatchObjects) {
            if (getSourceFilterListResponse.uuid == requestBatchObject.uuid) {
              filterObjects.add({
                'sourceName': requestBatchObject.body!['sourceName'],
                'response': getSourceFilterListResponse,
              });
            }
          }
        }

        /// We only want to update our [currentSceneItems] when we actually have
        /// new values in our FilterSettings of our [Filters] to avoid possible
        /// UI rebuilds
        if (!_filterSettingsUnchanged(filterObjects)) {
          this.currentSceneItems = ObservableList.of(
            this.currentSceneItems.map((sceneItem) {
              final filterObject = filterObjects.firstWhere(
                (filterObject) =>
                    filterObject['sourceName'] == sceneItem.sourceName,
              );

              final List<Filter> responseFilters =
                  (filterObject['response'] as GetSourceFilterListResponse)
                      .filters;

              /// Our existing [Filter]s are the leading information. Since the
              /// the order is: first getting all [Filter]s of a [SceneItem]
              /// which will only expose the FilterSettings of non-default values
              /// and then (since we now have the [filterKind]s) we fetch the
              /// default FilterSettings of these.
              List<Filter> filters = [...sceneItem.filters];

              /// If this is the first time we fetch the current [Filter]s or we
              /// have new ones or some were deleted, we can just add them since
              /// there are no default ones.
              if (filters.length != responseFilters.length) {
                filters = [];
                filters.addAll(
                  responseFilters.map(_populateFiltersWithDefaults),
                );
              } else {
                /// We handle this case if this is a subsequent fetch and our
                /// [Filter]s are already populated. Here we need to make sure
                /// to find the correct corresponding FilterSetting of our response
                /// and update our existing ones.
                filters = filters.map((filter) {
                  final responseFilterSettings = responseFilters
                      .firstWhere(
                        (responseFilter) =>
                            responseFilter.filterKind == filter.filterKind,
                      )
                      .filterSettings;

                  final filterSettings = <String, dynamic>{}
                    ..addAll(filter.filterSettings);

                  _removeEmptyDefaultFilterSettings(
                    filterSettings,
                    responseFilterSettings,
                    filter,
                  );

                  for (final responseFilterSetting
                      in responseFilterSettings.entries) {
                    filterSettings.update(
                      responseFilterSetting.key,
                      (_) => responseFilterSetting.value,
                      ifAbsent: () => responseFilterSetting.value,
                    );
                  }

                  return filter.copyWith(filterSettings: filterSettings);
                }).toList();
              }
              filters.sort((a, b) => a.filterIndex - b.filterIndex);

              return sceneItem.copyWith(filters: filters);
            }),
          );
        }

        /// Since this request is used for updating our FilterSettings but is
        /// also the first one to call without having one before, we need
        /// to check that. We basically check if we already have the
        /// default values for the [Filter]s we have active. If that is
        /// the case, we don't need to get these and therefore don't update
        /// our [Filter]s. If not done yet or we just got a new [Filter], we
        /// will make an additional batch request (see below)
        Set<String> filterKinds = {};

        for (final sceneItem in this.currentSceneItems) {
          for (final filter in sceneItem.filters) {
            if (!_defaultFilters.any(
              (defaultFilter) => defaultFilter.filterKind == filter.filterKind,
            )) {
              filterKinds.add(filter.filterKind);
            }
          }
        }

        if (filterKinds.isNotEmpty) {
          NetworkHelper.sendBatchRequest(
            GetIt.instance<NetworkStore>().activeSession!.socket,
            RequestBatchType.FilterDefaultSettings,
            filterKinds
                .map(
                  (filterKind) => RequestBatchObject(
                    RequestType.GetSourceFilterDefaultSettings,
                    {'filterKind': filterKind},
                  ),
                )
                .toList(),
          );
        }
        break;
      case RequestBatchType.FilterDefaultSettings:
        FilterDefaultSettingsResponse filterDefaultSettingsResponse =
            FilterDefaultSettingsResponse(batchResponse.jsonRAW);
        final requestBatchObjects = NetworkHelper.getRequestBatchBodyForUUID(
          filterDefaultSettingsResponse.uuid,
        )!;

        for (final getSourceFilterDefaultSettingsResponse
            in filterDefaultSettingsResponse.defaultSettings) {
          for (final requestBatchObject in requestBatchObjects) {
            if (getSourceFilterDefaultSettingsResponse.uuid ==
                    requestBatchObject.uuid &&
                !_defaultFilters.any(
                  (defaultFilter) =>
                      defaultFilter.filterKind ==
                      requestBatchObject.body!['filterKind'],
                )) {
              _defaultFilters.add(
                DefaultFilter(
                  requestBatchObject.body!['filterKind'],
                  getSourceFilterDefaultSettingsResponse.defaultFilterSettings,
                ),
              );
            }
          }
        }

        this.currentSceneItems = ObservableList.of(
          this.currentSceneItems.map(
            (sceneItem) => sceneItem.copyWith(
              filters: sceneItem.filters
                  .map(_populateFiltersWithDefaults)
                  .toList(),
            ),
          ),
        );

        break;
      case RequestBatchType.StreamService:

        /// Belongs to StreamServiceStore, which waits for the ack
        break;
      case RequestBatchType.SceneItemPrivateSettings:
        SceneItemPrivateSettingsBatchResponse privateSettingsBatchResponse =
            SceneItemPrivateSettingsBatchResponse(batchResponse.jsonRAW);
        final colorRequestObjects = NetworkHelper.getRequestBatchBodyForUUID(
          privateSettingsBatchResponse.uuid,
        );
        if (colorRequestObjects == null) {
          GeneralHelper.advLog(
            'SceneItemPrivateSettings batch: missing request bodies for uuid',
            level: LogLevel.Warning,
            includeInLogs: true,
          );
          break;
        }

        for (final privateSettingsResponse
            in privateSettingsBatchResponse.privateSettings) {
          /// A failed read (logged via [_obsRequestSucceeded], surfaces in
          /// Settings -> Logs) must not clear a color we already hold -
          /// skip it and keep the others
          if (!_obsRequestSucceeded(privateSettingsResponse)) continue;

          final requestObject = colorRequestObjects
              .where((object) => object.uuid == privateSettingsResponse.uuid)
              .firstOrNull;
          final sceneName = requestObject?.body?['sceneName'];
          final sceneItemId = requestObject?.body?['sceneItemId'];
          if (sceneName is! String || sceneItemId is! int) continue;

          final color = sceneItemColor(
            privateSettingsResponse.sceneItemSettings,
          );
          if (color != null) {
            this.sceneItemColors[sceneItemColorKey(sceneName, sceneItemId)] =
                color;
          } else {
            this.sceneItemColors.remove(
              sceneItemColorKey(sceneName, sceneItemId),
            );
          }
        }

        break;
    }
  }
}

/// How a reconnect changed the way OBS is reached (remote access, Pro)
enum RouteSwitch { toRelay, toLan }
