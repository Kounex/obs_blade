import 'package:get_it/get_it.dart';

import '../../stores/shared/network.dart';
import '../../stores/views/dashboard.dart';
import '../../types/classes/obs_request_ack.dart';
import '../../types/enums/request_type.dart';
import '../network_helper.dart';

/// What adding a recording chapter would do right now (sync, from the
/// dashboard's last known state - [ObsChapterPort.addChapter] asks OBS
/// again before sending).
enum ObsChapterState {
  /// No OBS session - the marker action says nothing about OBS
  notConnected,

  /// obs-websocket older than 5.5 (OBS < 30.2) - no `CreateRecordChapter`
  unsupportedObs,
  notRecording,
  paused,
  ready,
}

/// How a chapter attempt ended.
enum ObsChapterResult {
  added,
  notConnected,
  notRecording,

  /// OBS refuses a chapter while the recording is paused (702, same code
  /// as an unsupported format - told apart by asking first)
  paused,

  /// 702 "Verify that the output being used supports chapter markers."
  unsupportedFormat,

  /// No `CreateRecordChapter` in this obs-websocket (204 / not listed)
  unsupportedObs,

  /// No answer in time or the connection dropped meanwhile
  noAnswer,
  failed,
}

/// The stream info sheet's way to OBS: one chapter in the running
/// recording. Facts (obs-websocket `RequestHandler_Record.cpp`, OBS
/// `frontend/OBSStudioAPI.cpp` + `plugins/obs-outputs/mp4-output.c`,
/// read 2026-11-30): request added in obs-websocket 5.5.0 (OBS 30.2);
/// 501 `OutputNotRunning` when not recording; 702 when OBS can't add it -
/// a paused recording (`obs_frontend_recording_add_chapter` refuses) or
/// an output without the `add_chapter` proc (only the Hybrid MP4 / Hybrid
/// MOV muxer registers it); 204 `UnknownRequestType` on older versions.
abstract class ObsChapterPort {
  ObsChapterState get state;

  /// Adds a chapter named [name] (OBS names it when null). Asks OBS for
  /// the record status first and only sends while it is recording and
  /// not paused. Never throws.
  Future<ObsChapterResult> addChapter(String? name);
}

/// The live app: the connected OBS session and its dashboard store.
class LiveObsChapterPort implements ObsChapterPort {
  const LiveObsChapterPort();

  /// The dashboard store is a lazy singleton - only read once a session
  /// exists (it is created with the dashboard then), never create one
  /// from the chat tab
  DashboardStore? get _dashboard {
    final getIt = GetIt.instance;
    if (!getIt.isRegistered<NetworkStore>() ||
        getIt<NetworkStore>().activeSession == null ||
        !getIt.isRegistered<DashboardStore>()) {
      return null;
    }
    return getIt<DashboardStore>();
  }

  @override
  ObsChapterState get state {
    final dashboard = this._dashboard;
    if (dashboard == null) return ObsChapterState.notConnected;
    if (!dashboard.supportsRequest(RequestType.CreateRecordChapter)) {
      return ObsChapterState.unsupportedObs;
    }
    if (!dashboard.isRecording) return ObsChapterState.notRecording;
    if (dashboard.isRecordingPaused) return ObsChapterState.paused;
    return ObsChapterState.ready;
  }

  @override
  Future<ObsChapterResult> addChapter(String? name) async {
    final session = GetIt.instance.isRegistered<NetworkStore>()
        ? GetIt.instance<NetworkStore>().activeSession
        : null;
    if (session == null) return ObsChapterResult.notConnected;
    if (this.state == ObsChapterState.unsupportedObs) {
      return ObsChapterResult.unsupportedObs;
    }
    try {
      /// The dashboard's flags come from its stats poll - ask OBS now
      final status = await NetworkHelper.makeScopedRequest(
        session.socket,
        RequestType.GetRecordStatus,
      );
      if (!status.success) return obsChapterResultFor(status);
      final data = status.responseData ?? const <String, dynamic>{};
      if (data['outputActive'] != true) return ObsChapterResult.notRecording;
      if (data['outputPaused'] == true) return ObsChapterResult.paused;
      final ack = await NetworkHelper.makeScopedRequest(
        session.socket,
        RequestType.CreateRecordChapter,
        {'chapterName': ?(name == null || name.isEmpty ? null : name)},
      );
      return obsChapterResultFor(ack);
    } catch (_) {
      return ObsChapterResult.failed;
    }
  }
}

/// Maps a `CreateRecordChapter` (or the record status read before it)
/// ack to its result - status codes from obs-websocket's
/// `RequestStatus.h`.
ObsChapterResult obsChapterResultFor(ObsRequestAck ack) {
  if (ack.success) return ObsChapterResult.added;
  return switch (ack.failureKind) {
    ObsRequestFailureKind.timeout ||
    ObsRequestFailureKind.connectionLost ||
    ObsRequestFailureKind.notSent => ObsChapterResult.noAnswer,
    _ => switch (ack.statusCode) {
      204 => ObsChapterResult.unsupportedObs,
      501 => ObsChapterResult.notRecording,
      702 => ObsChapterResult.unsupportedFormat,
      _ => ObsChapterResult.failed,
    },
  };
}
