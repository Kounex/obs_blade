import 'package:get_it/get_it.dart';
import 'package:mobx/mobx.dart';

import '../../models/enums/log_level.dart';
import '../../types/classes/api/obs_stream_service.dart';
import '../../types/classes/obs_request_ack.dart';
import '../../types/classes/session.dart';
import '../../types/enums/request_batch_type.dart';
import '../../types/enums/request_type.dart';
import '../../types/enums/web_socket_codes/request_status.dart';
import '../../utils/general_helper.dart';
import '../../utils/network_helper.dart';
import '../shared/network.dart';
import 'dashboard.dart';

part 'stream_service.g.dart';

/// How often a visible destination is read again
const Duration kStreamServiceRefreshInterval = Duration(seconds: 10);

/// What became of [StreamServiceStore.update]
enum StreamServiceUpdateResult {
  /// OBS has the new values (read back)
  done,

  /// OBS refuses changes while it streams
  streaming,

  /// OBS isn't set to what the user was looking at anymore (profile
  /// switched, edited on the PC) - nothing was sent
  changedMeanwhile,

  failed,
}

// ignore: library_private_types_in_public_api
class StreamServiceStore = _StreamServiceStore with _$StreamServiceStore;

/// OBS' main stream destination: which service it streams to, and changing
/// service, server and key ([ObsStreamService] has the rules).
///
/// OBS sends no event when these settings change, so they're read when
/// something is about to show them ([load]), every now and then while it
/// does ([refresh]) and after a profile switch or a reconnect. The stream key is part of OBS' answer - it's
/// compared once after a change and never kept.
abstract class _StreamServiceStore with Store {
  final List<ReactionDisposer> _disposers = [];

  /// Drops answers of a [load] that was overtaken by a newer one
  int _generation = 0;

  /// [load] was called: something shows the destination
  bool _wanted = false;

  /// Null until read, or when OBS didn't answer
  @observable
  ObsStreamService? service;

  @observable
  bool loading = false;

  DashboardStore get _dashboardStore => GetIt.instance<DashboardStore>();

  Session? get _session => GetIt.instance<NetworkStore>().activeSession;

  /// Other profile or new socket: what was read is another setup's
  void init() {
    _disposers.add(
      reaction<(String?, Session?)>(
        (_) => (_dashboardStore.currentProfileName, _session),
        (_) {
          /// Nobody asked yet: the answer has the key in it, no reason to
          /// fetch it on every connect
          if (_wanted) this.load(fresh: true);
        },
      ),
    );
  }

  void dispose() {
    for (final dispose in _disposers) {
      dispose();
    }
    _disposers.clear();
    _generation++;
  }

  /// [fresh] drops the last known destination first - it may be wrong now
  @action
  Future<void> load({bool fresh = false}) async {
    _wanted = true;
    final int generation = ++_generation;
    if (fresh) this.service = null;
    this.loading = true;
    final (service, _) = await _read(_session);
    if (generation != _generation) return;
    runInAction(() {
      this.service = service;
      this.loading = false;
    });
  }

  /// Catches a change made on the PC. An unanswered read keeps what's known,
  /// the next one is seconds away. Not while live (OBS takes no changes
  /// then) or while [update] writes (its first step isn't the result)
  @action
  Future<void> refresh() async {
    if (_updating || _dashboardStore.isLive) return;
    final int generation = _generation;
    final (service, _) = await _read(_session);
    if (service == null || _updating || generation != _generation) return;
    runInAction(() => this.service = service);
  }

  bool _updating = false;

  /// Points OBS to [destination]. [seen] is what the user was shown: OBS is
  /// read again right before writing, so a profile switched on the PC in
  /// the meantime doesn't get another profile's key
  @action
  Future<StreamServiceUpdateResult> update({
    required ObsStreamService seen,
    required ObsStreamDestination destination,
    String key = '',
    String server = '',
  }) async {
    _updating = true;
    try {
      return await _update(seen, destination, key, server);
    } finally {
      _updating = false;
    }
  }

  Future<StreamServiceUpdateResult> _update(
    ObsStreamService seen,
    ObsStreamDestination destination,
    String key,
    String server,
  ) async {
    /// All of it on one connection: after a reconnect it may be another
    /// OBS that would get the key
    final Session? session = _session;
    bool gone() =>
        session == null || _session != session || _dashboardStore.obsStateStale;
    if (gone()) return StreamServiceUpdateResult.failed;

    final (before, _) = await _read(session);
    if (before == null || gone()) return StreamServiceUpdateResult.failed;
    if (!before.sameSetupAs(seen)) {
      _apply(before);
      return StreamServiceUpdateResult.changedMeanwhile;
    }

    final requests = obsStreamServiceUpdate(
      current: before,
      destination: destination,
      key: key,
      server: server,
    );
    if (requests == null) return StreamServiceUpdateResult.failed;

    final ack = await NetworkHelper.makeBatchRequest(
      session!.socket,
      RequestBatchType.StreamService,
      [
        for (final fields in requests)
          RequestBatchObject(RequestType.SetStreamServiceSettings, fields),
      ],

      /// The second one alone would be merged into the old service
      haltOnFailure: true,
    );
    if (!ack.success) {
      /// Logged only: the sheet that asked says it, a toast would sit under
      /// it
      GeneralHelper.advLog(
        'Stream destination update failed: ${ack.describe()}',
        level: LogLevel.Warning,
        includeInLogs: true,
      );
      if (ack.failures.any(
        (failure) =>
            failure.statusCode == RequestStatus.OutputRunning.identifier,
      )) {
        return StreamServiceUpdateResult.streaming;
      }

      /// It may have been taken in part - show what OBS has now
      if (!gone()) await this.load();
      return StreamServiceUpdateResult.failed;
    }

    /// OBS confirms the request, not the values
    final (after, raw) = await _read(session);
    if (after == null || gone()) return StreamServiceUpdateResult.failed;
    _apply(after);
    final target = requests.last['streamServiceSettings'] as Map;
    return after.profile == before.profile &&
            after.type == requests.last['streamServiceType'] &&
            after.destination == destination &&
            target.entries.every((entry) => raw[entry.key] == entry.value) &&
            (target.containsKey('server') || after.server == before.server)
        ? StreamServiceUpdateResult.done
        : StreamServiceUpdateResult.failed;
  }

  @action
  void _apply(ObsStreamService service) {
    _generation++;
    this.service = service;
    this.loading = false;
  }

  /// The service and, for comparing only, OBS' raw settings (with the key)
  Future<(ObsStreamService?, Map<dynamic, dynamic>)> _read(
    Session? session,
  ) async {
    if (session == null) return (null, const {});
    Future<ObsRequestAck> request(
      RequestType type, [
      Map<String, dynamic>? fields,
    ]) => NetworkHelper.makeScopedRequest(session.socket, type, fields);
    Future<ObsRequestAck> profileParameter(String category, String name) =>
        request(RequestType.GetProfileParameter, {
          'parameterCategory': category,
          'parameterName': name,
        });

    final answers = await Future.wait([
      request(RequestType.GetStreamServiceSettings),
      profileParameter('Auth', 'Type'),
      profileParameter('Stream1', 'EnableMultitrackVideo'),
      request(RequestType.GetProfileList),
    ]);

    /// All or nothing: without the account a change could be offered that
    /// OBS throws away
    if (answers.any((ack) => !ack.success)) {
      return (null, const {});
    }
    String? parameter(ObsRequestAck ack) =>
        ack.responseData?['parameterValue']?.toString();
    final enhanced = parameter(answers[2]);
    final settings = answers[0].responseData?['streamServiceSettings'];
    return (
      ObsStreamService.parse(
        answers[0].responseData,
        profile:
            answers[3].responseData?['currentProfileName'] as String? ?? '',
        connectedAccount: parameter(answers[1]),
        enhancedBroadcasting: enhanced == 'true' || enhanced == '1',
      ),
      settings is Map ? settings : const {},
    );
  }
}

/// Null outside the dashboard (widget tests, settings previews)
StreamServiceStore? streamServiceStoreOrNull() =>
    GetIt.instance.isRegistered<StreamServiceStore>()
    ? GetIt.instance<StreamServiceStore>()
    : null;
