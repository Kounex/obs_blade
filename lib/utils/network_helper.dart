import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:get_it/get_it.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:obs_blade/stores/shared/network.dart';
import 'package:obs_blade/types/enums/request_batch_type.dart';
import 'package:obs_blade/types/enums/web_socket_codes/request_batch_execution_type.dart';
import 'package:obs_blade/types/enums/web_socket_codes/web_socket_op_code.dart';
import 'package:uuid/uuid.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/connection.dart';
import 'connectivity_state.dart';
import 'remote/remote_connect.dart';
import 'remote/remote_e2e_channel.dart';
import '../models/enums/log_level.dart';
import '../types/classes/obs_request_ack.dart';
import '../types/classes/stream/batch_responses/base.dart';
import '../types/classes/stream/responses/base.dart';
import '../types/enums/request_type.dart';
import '../types/exceptions/network.dart';
import 'general_helper.dart';

/// Class which represents the result of a connection scan. Scans will create
/// [Connection] objects which will be wrapped with this class to also include
/// an optional error to handle after receiving the results
class ConnectionScan {
  Connection connection;
  Object? error;

  ConnectionScan(this.connection, [this.error]);
}

class RequestBatchObject {
  String uuid;
  RequestType type;
  Map<String, dynamic>? body;

  RequestBatchObject(this.type, [this.body]) : uuid = const Uuid().v4();
}

/// A request which has been sent and is waiting for its ack (RequestResponse)
/// from OBS - see [NetworkHelper.makeRequest]
class _PendingRequestAck {
  final RequestType? requestType;
  final Completer<ObsRequestAck> completer = Completer();
  Timer? timeoutTimer;

  _PendingRequestAck(this.requestType);
}

/// Batch equivalent of [_PendingRequestAck]
class _PendingBatchAck {
  final Completer<ObsBatchAck> completer = Completer();
  Timer? timeoutTimer;
}

class NetworkHelper {
  static Map<String, Map<String, dynamic>?> _requestBodyByUUID = {};
  static Map<String, List<RequestBatchObject>> _requestBatchByUUID = {};
  static Map<String, _PendingRequestAck> _pendingRequestByUUID = {};
  static Map<String, _PendingBatchAck> _pendingBatchByUUID = {};

  /// Request ids sent through [makeScopedRequest] - their responses belong
  /// to the caller only, the shared stream listeners skip them (see
  /// [isScopedResponse]). Bounded: ids of answered requests age out
  static final LinkedHashSet<String> _scopedRequestIds = LinkedHashSet();
  static const int _scopedRequestIdsCap = 256;

  /// WebSocket keepalive: a ping goes out after this much quiet and the
  /// socket counts as dead when its pong doesn't arrive within the same
  /// span again - so a dead socket is detected after at most twice this.
  /// WLAN stalls of several seconds are normal (power save, roaming); a
  /// shorter interval tore down sockets that would have recovered and
  /// failed every request in flight with them.
  static const Duration socketPingInterval = Duration(seconds: 15);

  /// How long an acked request ([makeRequest] / [makeBatchRequest]) waits
  /// for OBS to answer before it counts as failed (hard timeout). Longer
  /// than the worst-case dead-socket detection (2x [socketPingInterval]) on
  /// purpose: a stall either recovers (the ack arrives) or ends as a
  /// connection loss - a timeout then really means OBS didn't answer on a
  /// live socket. Tests lower this to keep the suite fast.
  static Duration requestAckTimeout = const Duration(seconds: 35);

  /// Amount of request / batch acks still waiting for an answer - test hook
  /// to assert pending-map hygiene (late acks, timeouts, disconnects must
  /// not leak entries)
  static int get pendingAckCount =>
      _pendingRequestByUUID.length + _pendingBatchByUUID.length;

  /// Establish and return an instance of [IOWebSocketChannel] based on the
  /// information inside a connection (IP and port). Currently using a
  /// [pingInterval] of [socketPingInterval] which will check if the WebSocket
  /// connection is still alive - this will result in being able
  /// to check for [closeStatus] or [closeResult] whether the connection is
  /// alive or not. Mainly used in [DashboardStore] where a [Timer] is periodically
  /// checking this to be able to reconnect if possible or navigate back to
  /// [HomeView] otherwise.
  ///
  /// [connectTimeout] bounds the TCP/WebSocket upgrade. The channel is returned
  /// immediately; await [IOWebSocketChannel.ready] (and treat failure as
  /// unreachable) before assuming the peer is OBS.
  ///
  /// [remote]: connect through the remote relay instead (Pro) - its URL and
  /// the pairing's token header. The session inside is end-to-end
  /// encrypted ([RemoteE2eChannel]) and otherwise plain obs-websocket (the
  /// bridge next to OBS handles OBS's password).
  static WebSocketChannel establishWebSocket(
    Connection connection, {
    Duration pingInterval = socketPingInterval,
    Duration? connectTimeout,
    RemoteSocketTarget? remote,
  }) {
    NetworkHelper._requestBodyByUUID = {};
    NetworkHelper._requestBatchByUUID = {};

    /// A new socket means the previous one (if any) is gone - requests still
    /// waiting for their ack on it will never be answered
    NetworkHelper.failAllPendingAcks();

    if (remote != null) {
      return RemoteE2eChannel(
        IOWebSocketChannel.connect(
          remote.uri,
          headers: remote.headers,
          protocols: const ['obswebsocket.json'],

          /// No dart:io ping: its pong-or-close rule cut busy mobile
          /// sessions; the channel's data watchdog decides instead
          pingInterval: null,
          connectTimeout: connectTimeout,
        ),
        appKey: remote.appKey,
        bridgeKey: remote.bridgeKey,
      );
    }
    return IOWebSocketChannel.connect(
      NetworkHelper.websocketUri(connection),
      pingInterval: pingInterval,
      connectTimeout: connectTimeout,
    );
  }

  /// Builds a WebSocket [Uri] for OBS.
  ///
  /// - Plain IP / hostname (typical LAN): `ws://host:port` (default port 4455).
  /// - Domain mode may store a scheme in [Connection.host] (`ws://…` / `wss://…`);
  ///   that scheme is kept and [Connection.port] is applied when set.
  static Uri websocketUri(Connection connection) {
    final rawHost = connection.host.trim();
    final port = connection.port;

    if (rawHost.contains('://')) {
      final parsed = Uri.parse(rawHost);
      if (port != null && port > 0) {
        return parsed.replace(port: port);
      }
      return parsed;
    }

    return Uri(scheme: 'ws', host: rawHost, port: port ?? 4455);
  }

  /// Initiating an autodiscover process with an isolate function to make this
  /// kind of resource hungry operation threaded. Basically initiating a [Socket]
  /// connection to each IP in the corresponding IP range and see if timeout
  /// is triggered (therefore [SocketException] is thrown) or if not, there is
  /// an application (most likely OBS in this case) which listens on this port
  static Future<List<Connection>> getAvailableOBSIPs(int port) async {
    if ((await settledConnectivity()).contains(ConnectivityResult.wifi)) {
      NetworkStore networkStore = GetIt.instance<NetworkStore>();
      NetworkInfo info = NetworkInfo();
      networkStore.ip = await info.getWifiIP();

      GeneralHelper.advLog('Autodiscover base IP: ${networkStore.ip}');

      /// Check if the subnet mask is non "default" since it will
      /// change the amount of possible clients and the general client
      /// ip address range. 255.255.0.0 would already lead to roughly
      /// 65k ip address to check which is not feasable. We set
      /// [nonDefaultSubnetMask] which will indicate that we actually
      /// have a case of non default subnet mask for this autodiscover
      /// process so I can adjust the information to the user
      networkStore.subnetMask = await info.getWifiSubmask();
      networkStore.nonDefaultSubnetMask =
          networkStore.subnetMask != '255.255.255.0';

      if (networkStore.ip != null) {
        /// Completer used to manully deal with Future. [Completer] enables us to
        /// call the [complete] funciton which will finalise the Future of
        /// [Completer.future] so we can await this
        Completer<List<ConnectionScan?>> completer = Completer();
        ReceivePort receivePort = ReceivePort();

        /// "Spawning" the [Isolate] (thread) to deal with multiple [Socket]
        /// connection tries.
        Isolate.spawn<Map<String, dynamic>>(_isolateFullScanIPs, {
          'sendPort': receivePort.sendPort,
          'ip': networkStore.ip,
          'port': port,
          'timeout': const Duration(milliseconds: 5000),
        });

        receivePort.listen((availableConnections) {
          receivePort.close();
          completer.complete(availableConnections);
        });

        return List.from(
          (await completer.future)
              .where(
                (connectionScan) =>
                    connectionScan != null && connectionScan.error == null,
              )
              .map((connectionScan) => connectionScan!.connection),
        );
      }
      throw NoNetworkException();
    }
    throw NotInWLANException();
  }

  static Future<List<Connection>> checkConnectionAvailabilities(
    List<Connection> connections,
  ) async {
    Completer<List<ConnectionScan?>> completer = Completer();
    ReceivePort receivePort = ReceivePort();

    Isolate.spawn<Map<String, dynamic>>(_isolateFullScanConnections, {
      'sendPort': receivePort.sendPort,
      'hosts': connections.map((connection) => connection.host).toList(),
      'ports': connections.map((connection) => connection.port).toList(),
      'isDomains': connections
          .map((connection) => connection.isDomain)
          .toList(),
      'timeout': const Duration(milliseconds: 5000),
    });

    receivePort.listen((availableConnections) {
      receivePort.close();
      completer.complete(availableConnections);
    });

    List<ConnectionScan> connectionScans = List.from(
      (await completer.future).where(
        (connectionScan) => connectionScan != null,
      ),
    );

    connectionScans
        .where((connectionScan) => connectionScan.error != null)
        .forEach(
          (connectionScan) => GeneralHelper.advLog(
            'Reachable check for your saved connection ${connectionScan.connection.host}${connectionScan.connection.port != null ? (":${connectionScan.connection.port}") : ""} failed: ${connectionScan.error}',
            level: LogLevel.Error,
            includeInLogs: true,
          ),
        );

    return List.from(
      connectionScans
          .where((connectionScan) => connectionScan.error == null)
          .map((connectionScan) => connectionScan.connection),
    );
  }

  static void _isolateFullScanIPs(Map<String, dynamic> arguments) async {
    SendPort sendPort = arguments['sendPort'];
    String ip = arguments['ip'];
    int port = arguments['port'];
    Duration timeout = arguments['timeout'];

    List<Future<ConnectionScan?>> availableConnections = [];
    String cutIP = (ip.split('.')..removeLast()).join('.');

    for (int k = 0; k < 256; k++) {
      availableConnections.add(
        _singleScan({
          'address': '$cutIP.${k.toString()}',
          'port': port,
          'timeout': timeout,
        }),
      );
    }

    /// It's important to start and collect all scans (which return a [Future]
    /// in a list and then make use of [Future.wait] so all those scans
    /// run in parallel and we just wait until all are finished. Otherwise it
    /// will run in sequence and it will take approximately:
    ///
    ///   (amount available IP's) * (timeout duration)
    ///
    /// until the scan is done - way too long. In (kinda) parallel, even though more
    /// resource hungry (thats why it's in an [Isolate]), it will be finished around
    /// timeout duration!
    sendPort.send(await Future.wait(availableConnections));
  }

  static void _isolateFullScanConnections(
    Map<String, dynamic> arguments,
  ) async {
    SendPort sendPort = arguments['sendPort'];
    List<String> hosts = List.from(arguments['hosts']);
    List<int?> ports = List.from(arguments['ports']);
    List<bool?> isDomains = List.from(arguments['isDomains']);
    Duration timeout = arguments['timeout'];

    List<Future<ConnectionScan?>> availableConnections = [];

    for (int i = 0; i < hosts.length; i++) {
      availableConnections.add(
        _singleScan({
          'address': hosts[i],
          'port': ports[i],
          'isDomain': isDomains[i],
          'timeout': timeout,
        }),
      );
    }

    sendPort.send(await Future.wait(availableConnections));
  }

  static Future<ConnectionScan?> _singleScan(
    Map<String, dynamic> arguments,
  ) async {
    String address = arguments['address'];
    int? port = arguments['port'];
    bool? isDomain = arguments['isDomain'];
    ConnectionScan connectionScan = ConnectionScan(
      Connection(address, port, null, isDomain),
    );
    Duration timeout = arguments['timeout'];
    SendPort? sendPort = arguments['sendPort'];

    if (isDomain == null || !isDomain) {
      Socket? socket;
      try {
        /// We try to establish a [Socket] connection for every IP of
        /// available IP ranges for the device. If an attempt hits the timeout,
        /// an exception is thrown and the IP address tested is not added
        /// to the list. If no timeout and therefore exception occurs, it means
        /// that there is a device listeneing on the IP:port combination (in this
        /// case very likely OBS WebSocket) and we will add it to the list
        socket = await Socket.connect(address, port ?? 4455, timeout: timeout);
        sendPort?.send(connectionScan);
        socket.destroy();
        return connectionScan;
      } catch (e) {
        // An exception means timeout which is okay
      } finally {
        socket?.destroy();
      }
      sendPort?.send(null);
      return null;
    }

    /// Domain mode: a completed WebSocket upgrade means reachable. Never judge
    /// by [IOWebSocketChannel.closeCode] - web_socket_channel 2.x left the
    /// socket unlistened, so unanswered pings closed a live one (non-null
    /// code = "reachable"); 3.x listens right away, a live socket stays open
    /// and every domain connection read as offline. [ready] must be awaited
    /// either way: its error is unhandled otherwise and kills this isolate,
    /// leaving the whole check hanging.
    WebSocketChannel? channel;
    try {
      channel = NetworkHelper.establishWebSocket(
        connectionScan.connection,
        connectTimeout: timeout,
      );

      await channel.ready;

      sendPort?.send(connectionScan);
      return connectionScan;
    } catch (e) {
      connectionScan.error = e;

      sendPort?.send(connectionScan);
      return connectionScan;
    } finally {
      channel?.sink.close();
    }
  }

  static Map<String, dynamic>? getRequestBodyForUUID(String uuid) =>
      NetworkHelper._requestBodyByUUID.remove(uuid);

  static Iterable<RequestBatchObject>? getRequestBatchBodyForUUID(
    String uuid,
  ) => NetworkHelper._requestBatchByUUID.remove(uuid);

  /// Sends a request without waiting for its answer - reads and polls
  /// (their responses are handled by the stream listeners) and continuous
  /// control ticks. Nothing is tracked, so polling costs no timers and a
  /// dropped socket has nothing of these to fail.
  /// Returns the id its answer will carry.
  static String sendRequest(
    WebSocketChannel channel,
    RequestType request, [
    Map<String, dynamic>? fields,
  ]) {
    final String requestUUID = const Uuid().v4();
    try {
      _addRequest(channel, requestUUID, request, fields);
    } catch (_) {
      /// Dead socket - the connection check takes it from here
    }
    return requestUUID;
  }

  /// Making a request to the OBS WebSocket and wait for its ack
  /// (command-ack layer) - for mutations whose outcome matters. The returned
  /// [Future] completes once OBS answers - with a rejection when
  /// `requestStatus.result` is false, with [ObsRequestFailureKind.timeout]
  /// after [requestAckTimeout] (live socket only) and with
  /// [ObsRequestFailureKind.connectionLost] when the connection drops first.
  /// Use [sendRequest] when nobody awaits the result.
  static Future<ObsRequestAck> makeRequest(
    WebSocketChannel channel,
    RequestType request, [
    Map<String, dynamic>? fields,
  ]) {
    String requestUUID = const Uuid().v4();
    final pending = _trackRequestAck(channel, requestUUID, request);

    try {
      _addRequest(channel, requestUUID, request, fields);
    } catch (e) {
      _completeAckOnSendFailure(
        requestUUID,
        pending,
        ObsRequestAck.connectionLost(request),
      );
    }

    return pending.completer.future;
  }

  /// [makeRequest] for one-off reads/writes whose answer only the caller
  /// uses (e.g. scenes of a non-main OBS canvas): the response data comes
  /// with the ack, and stores listening on the shared stream
  /// (DashboardStore) ignore the response instead of applying it to their
  /// own state.
  static Future<ObsRequestAck> makeScopedRequest(
    WebSocketChannel channel,
    RequestType request, [
    Map<String, dynamic>? fields,
  ]) {
    String requestUUID = const Uuid().v4();
    NetworkHelper._scopedRequestIds.add(requestUUID);
    while (NetworkHelper._scopedRequestIds.length > _scopedRequestIdsCap) {
      NetworkHelper._scopedRequestIds.remove(
        NetworkHelper._scopedRequestIds.first,
      );
    }
    final pending = _trackRequestAck(channel, requestUUID, request);

    try {
      _addRequest(channel, requestUUID, request, fields, storeBody: false);
    } catch (e) {
      _completeAckOnSendFailure(
        requestUUID,
        pending,
        ObsRequestAck.connectionLost(request),
      );
    }

    return pending.completer.future;
  }

  /// Whether [uuid] belongs to a [makeScopedRequest] - shared stream
  /// listeners must not apply such a response
  static bool isScopedResponse(String uuid) =>
      NetworkHelper._scopedRequestIds.contains(uuid);

  static void _addRequest(
    WebSocketChannel channel,
    String requestUUID,
    RequestType request,
    Map<String, dynamic>? fields, {
    bool storeBody = true,
  }) {
    if (request != RequestType.GetSourceScreenshot) {
      GeneralHelper.advLog('Outgoing: $request');
    }

    /// If we send a request which has fields, we want to
    /// be able to know, once we receive the response, what
    /// information we sent initially (like input name etc.) since
    /// in the new protocol (>= 5.X) we don't get this information
    /// in the response anymore
    if (storeBody && fields != null && request.name.startsWith('Get')) {
      NetworkHelper._requestBodyByUUID[requestUUID] = fields;
    }

    channel.sink.add(
      json.encode(
        _requestObject({
          'requestType': request.name,
          'requestId': requestUUID,
          'requestData': {...?fields},
        }),
      ),
    );
  }

  /// Fire-and-forget pendant of [makeBatchRequest] - see [sendRequest]
  static void sendBatchRequest(
    WebSocketChannel channel,
    RequestBatchType batchRequest,
    List<RequestBatchObject> batch,
  ) {
    if (batch.isEmpty) return;
    try {
      _addBatch(channel, const Uuid().v4(), batchRequest, batch);
    } catch (_) {
      /// Dead socket - the connection check takes it from here
    }
  }

  /// Making use of the batch request capability to request information
  /// bundled together - useful since now the API divided information
  /// in several entities so we can choose what exactly we need
  ///
  /// Same ack semantics as [makeRequest]: the returned [Future] carries the
  /// per-request statuses of the batch (v5 batches answer with one status
  /// per entry) once OBS responds.
  ///
  /// [haltOnFailure]: OBS skips the rest once one request is refused - for
  /// requests that build on each other (the skipped ones have no result).
  static Future<ObsBatchAck> makeBatchRequest(
    WebSocketChannel channel,
    RequestBatchType batchRequest,
    List<RequestBatchObject> batch, {
    bool haltOnFailure = false,
  }) {
    /// Nothing to ask: never put an empty batch on the wire - OBS answers
    /// with an empty results list, which the response path cannot type
    /// (BaseBatchResponse.batchRequestType throws "No element" on it).
    /// Awaiting callers get an immediate, successful empty ack.
    if (batch.isEmpty) {
      GeneralHelper.advLog('Skipping empty batch: $batchRequest');
      return Future.value(const ObsBatchAck());
    }

    String requestUUID = const Uuid().v4();
    final pending = _trackBatchAck(channel, requestUUID);

    try {
      _addBatch(
        channel,
        requestUUID,
        batchRequest,
        batch,
        haltOnFailure: haltOnFailure,
      );
    } catch (e) {
      _completeAckOnSendFailure(
        requestUUID,
        pending,
        const ObsBatchAck.connectionLost(),
      );
    }

    return pending.completer.future;
  }

  static void _addBatch(
    WebSocketChannel channel,
    String requestUUID,
    RequestBatchType batchRequest,
    List<RequestBatchObject> batch, {
    bool haltOnFailure = false,
  }) {
    if (batchRequest != RequestBatchType.Stats) {
      GeneralHelper.advLog('Outgoing Batch: $batchRequest');
    }

    if (batchRequest.lookup) {
      NetworkHelper._requestBatchByUUID[requestUUID] = batch;
    }

    channel.sink.add(
      json.encode(_requestBatchObject(requestUUID, batch, haltOnFailure)),
    );
  }

  /// A timeout only means "OBS didn't answer" while the socket is still
  /// open - on a socket that died meanwhile the answer was lost with it
  static _PendingRequestAck _trackRequestAck(
    WebSocketChannel channel,
    String requestUUID,
    RequestType? requestType,
  ) {
    final pending = _PendingRequestAck(requestType);
    NetworkHelper._pendingRequestByUUID[requestUUID] = pending;
    pending.timeoutTimer = Timer(NetworkHelper.requestAckTimeout, () {
      if (NetworkHelper._pendingRequestByUUID.remove(requestUUID) == null ||
          pending.completer.isCompleted) {
        return;
      }
      final socketDead = channel.closeCode != null;
      GeneralHelper.advLog(
        'Request timed out waiting for ack: $requestType'
        '${socketDead ? " (socket closed)" : ""}',
        level: LogLevel.Warning,
        includeInLogs: true,
      );
      pending.completer.complete(
        socketDead
            ? ObsRequestAck.connectionLost(requestType)
            : ObsRequestAck.timeout(requestType),
      );
    });
    return pending;
  }

  static _PendingBatchAck _trackBatchAck(
    WebSocketChannel channel,
    String requestUUID,
  ) {
    final pending = _PendingBatchAck();
    NetworkHelper._pendingBatchByUUID[requestUUID] = pending;
    pending.timeoutTimer = Timer(NetworkHelper.requestAckTimeout, () {
      if (NetworkHelper._pendingBatchByUUID.remove(requestUUID) == null ||
          pending.completer.isCompleted) {
        return;
      }
      final socketDead = channel.closeCode != null;
      GeneralHelper.advLog(
        'Batch request timed out waiting for ack'
        '${socketDead ? " (socket closed)" : ""}',
        level: LogLevel.Warning,
        includeInLogs: true,
      );
      pending.completer.complete(
        socketDead
            ? const ObsBatchAck.connectionLost()
            : const ObsBatchAck.timeout(),
      );
    });
    return pending;
  }

  static void _completeAckOnSendFailure(
    String requestUUID,
    Object pending,
    Object ack,
  ) {
    if (pending is _PendingRequestAck) {
      if (NetworkHelper._pendingRequestByUUID.remove(requestUUID) == null) {
        return;
      }
      pending.timeoutTimer?.cancel();
      if (!pending.completer.isCompleted) {
        pending.completer.complete(ack as ObsRequestAck);
      }
    } else if (pending is _PendingBatchAck) {
      if (NetworkHelper._pendingBatchByUUID.remove(requestUUID) == null) {
        return;
      }
      pending.timeoutTimer?.cancel();
      if (!pending.completer.isCompleted) {
        pending.completer.complete(ack as ObsBatchAck);
      }
    }
  }

  /// Completes the pending ack for [response] - called by the central
  /// response dispatch for **every** RequestResponse, including error
  /// statuses. Unknown request ids (late acks for timed out requests,
  /// responses to requests sent before a reconnect) are dropped, never
  /// misrouted.
  static void completeRequestAck(BaseResponse response) {
    final pending = NetworkHelper._pendingRequestByUUID.remove(response.uuid);
    if (pending == null || pending.completer.isCompleted) return;

    pending.timeoutTimer?.cancel();

    final status = response.status;
    pending.completer.complete(
      status.result
          ? ObsRequestAck.success(pending.requestType, response.json)
          : ObsRequestAck.rejected(
              pending.requestType,
              status.code,
              status.comment,
            ),
    );
  }

  /// Batch equivalent of [completeRequestAck] - surfaces the per-request
  /// statuses the v5 batch response carries.
  static void completeBatchRequestAck(BaseBatchResponse batchResponse) {
    final pending = NetworkHelper._pendingBatchByUUID.remove(
      batchResponse.uuid,
    );
    if (pending == null || pending.completer.isCompleted) return;

    pending.timeoutTimer?.cancel();

    pending.completer.complete(
      ObsBatchAck(
        results: batchResponse.responses.map((response) {
          final status = response.status;
          RequestType? requestType;
          try {
            requestType = response.requestType;
          } catch (_) {
            /// Unknown request types (newer OBS API) must not break the ack
          }
          return status.result
              ? ObsRequestAck.success(requestType)
              : ObsRequestAck.rejected(
                  requestType,
                  status.code,
                  status.comment,
                );
        }).toList(),
      ),
    );
  }

  /// Fails every pending request / batch ack at once - called when the
  /// connection drops or the session is closed so awaiting callers resolve
  /// with [ObsRequestFailureKind.connectionLost] instead of hanging until
  /// their timeout. Awaiting call sites aggregate this into a single notice.
  static void failAllPendingAcks() {
    final pendingRequests = NetworkHelper._pendingRequestByUUID.values.toList();
    final pendingBatches = NetworkHelper._pendingBatchByUUID.values.toList();
    NetworkHelper._pendingRequestByUUID = {};
    NetworkHelper._pendingBatchByUUID = {};

    for (final pending in pendingRequests) {
      pending.timeoutTimer?.cancel();
      if (!pending.completer.isCompleted) {
        pending.completer.complete(
          ObsRequestAck.connectionLost(pending.requestType),
        );
      }
    }
    for (final pending in pendingBatches) {
      pending.timeoutTimer?.cancel();
      if (!pending.completer.isCompleted) {
        pending.completer.complete(const ObsBatchAck.connectionLost());
      }
    }

    if (pendingRequests.isNotEmpty || pendingBatches.isNotEmpty) {
      GeneralHelper.advLog(
        'Connection lost - failing ${pendingRequests.length + pendingBatches.length} pending request(s)',
        level: LogLevel.Warning,
        includeInLogs: true,
      );
    }
  }

  static Map<String, dynamic> _requestObject(
    Map<String, dynamic> body, [
    WebSocketOpCode op = WebSocketOpCode.Request,
  ]) => {'op': op.identifier, 'd': body};

  static Map<String, dynamic> _requestBatchObject(
    String uuid,
    Iterable<RequestBatchObject> batch, [
    bool haltOnFailure = false,
    RequestBatchExecutionType executionType =
        RequestBatchExecutionType.SerialRealtime,
  ]) => {
    'op': WebSocketOpCode.RequestBatch.identifier,
    'd': {
      'requestId': uuid,
      'haltOnFailure': haltOnFailure,
      'executionType': executionType.identifier,
      'requests': batch
          .map(
            (batchEntry) => _requestObject({
              'requestType': batchEntry.type.name,
              'requestId': batchEntry.uuid,
              'requestData': batchEntry.body,
            })['d'],
          )
          .toList(),
    },
  };
}
