/// OBS' main stream destination, out of `GetStreamServiceSettings` plus the
/// profile parameters that decide whether changing it has any effect.
///
/// The answer also carries the stream **key**: only [hasKey] leaves this
/// parser - never store, show or log the key itself.
library;

/// Service types the app can edit (obs-studio `plugins/rtmp-services`).
/// Anything else (WHIP, plugin services) has other fields
const String kObsPresetServiceType = 'rtmp_common';
const String kObsCustomServiceType = 'rtmp_custom';

/// Preset names in obs-studio's `services.json`
const String kObsTwitchService = 'Twitch';
const String kObsYouTubeService = 'YouTube - RTMPS';

/// Where the app can point the main stream
enum ObsStreamDestination {
  twitch,
  youtube,

  /// The preset OBS is set to, when it's another one (Facebook, Restream,
  /// ...) - OBS knows ~75 and can't list them over the websocket, so only
  /// the current one is offered
  currentPreset,

  /// Any RTMP server: TikTok, Kick, ... - OBS has no preset for them
  custom,
}

/// Why the app must not change something - each one would look like it
/// worked and fail (or do harm) at the next start
enum ObsStreamServiceLock {
  /// An account is connected in OBS: it writes its own key into whatever
  /// service is set at every start (`OAuthStreamKey::OnStreamConfig`), so a
  /// key from here is lost - and the account's key would go to a server
  /// picked here
  connectedAccount,

  /// WHIP, SRT / RIST or a plugin's own service type - their fields and
  /// encoder settings aren't server + key
  unsupportedType,
}

class ObsStreamService {
  /// The OBS profile these settings belong to
  final String profile;

  final String type;

  /// Preset name, empty for a custom server
  final String service;
  final String server;
  final bool hasKey;

  /// A custom server with its own user name and password (`use_auth`)
  final bool hasLogin;

  /// Service name of the account connected in OBS (`Auth` / `Type` in the
  /// profile), null without one
  final String? connectedAccount;

  /// Enhanced Broadcasting (`Stream1` / `EnableMultitrackVideo`). OBS only
  /// turns it off in its own dialog when the service changes - switched over
  /// the websocket, the next start stops at an error box on the PC
  final bool enhancedBroadcasting;

  const ObsStreamService({
    this.profile = '',
    required this.type,
    this.service = '',
    this.server = '',
    this.hasKey = false,
    this.hasLogin = false,
    this.connectedAccount,
    this.enhancedBroadcasting = false,
  });

  /// Null when the answer has no service type
  static ObsStreamService? parse(
    Map<String, dynamic>? response, {
    String profile = '',
    String? connectedAccount,
    bool enhancedBroadcasting = false,
  }) {
    final type = response?['streamServiceType'];
    if (type is! String || type.isEmpty) return null;
    final raw = response!['streamServiceSettings'];
    final Map<dynamic, dynamic> settings = raw is Map ? raw : const {};
    String text(String name) => switch (settings[name]) {
      final String value => value.trim(),
      _ => '',
    };
    final account = connectedAccount?.trim() ?? '';
    return ObsStreamService(
      profile: profile,
      type: type,
      service: type == kObsPresetServiceType ? text('service') : '',
      server: text('server'),
      hasKey: text('key').isNotEmpty,
      hasLogin: type == kObsCustomServiceType && settings['use_auth'] == true,
      connectedAccount: account.isEmpty ? null : account,
      enhancedBroadcasting: enhancedBroadcasting,
    );
  }

  /// Still the setup [other] was - everything the user decides on
  bool sameSetupAs(ObsStreamService other) =>
      this.profile == other.profile &&
      this.type == other.type &&
      this.service == other.service &&
      this.server == other.server &&
      this.connectedAccount == other.connectedAccount &&
      this.enhancedBroadcasting == other.enhancedBroadcasting;

  bool get isCustom => this.type == kObsCustomServiceType;

  /// Another destination wipes something OBS can't bring back - not only a
  /// key: a custom server's address and login are gone, too
  bool get hasSomethingToLose =>
      this.hasKey || this.hasLogin || (this.isCustom && this.server.isNotEmpty);

  ObsStreamServiceLock? get lock => this.connectedAccount != null
      ? ObsStreamServiceLock.connectedAccount
      : (this.type != kObsPresetServiceType && !this.isCustom) ||
            (this.isCustom &&
                this.server.isNotEmpty &&
                !_rtmpAddress.hasMatch(this.server))
      ? ObsStreamServiceLock.unsupportedType
      : null;

  /// Null for a service type the app can't edit, and for a fresh profile
  /// without a service
  ObsStreamDestination? get destination => this.isCustom
      ? ObsStreamDestination.custom
      : this.type != kObsPresetServiceType || this.service.isEmpty
      ? null
      : this.service == kObsTwitchService
      ? ObsStreamDestination.twitch
      : _isYouTube(this.service)
      ? ObsStreamDestination.youtube
      : ObsStreamDestination.currentPreset;

  /// What the user calls it
  String get name => switch (this.destination) {
    ObsStreamDestination.custom => 'Custom server',
    null when this.type == kObsPresetServiceType => 'Not set up',
    null => 'Another service',
    _ => _isYouTube(this.service) ? 'YouTube' : this.service,
  };

  /// [name], with the host for a custom server - several platforms are
  /// "custom", the host tells them apart
  String get description {
    final host = Uri.tryParse(this.server)?.host ?? '';
    return this.isCustom && host.isNotEmpty ? host : this.name;
  }

  /// The server when it can be shown: some carry a login or token
  String? get publicServer {
    final uri = Uri.tryParse(this.server);
    return this.server.isNotEmpty &&
            uri != null &&
            uri.userInfo.isEmpty &&
            !uri.hasQuery
        ? this.server
        : null;
  }
}

/// RTMP(S) under its current and older names. Not `YouTube - HLS`: that's
/// another protocol, and picking YouTube here means [kObsYouTubeService]
bool _isYouTube(String service) {
  final String name = service.toLowerCase();
  return name.startsWith('youtube') && !name.contains('hls');
}

final RegExp _rtmpAddress = RegExp(
  r'^rtmps?://[^\s/]\S*$',
  caseSensitive: false,
);

/// Error text for a custom server (empty is for the caller to judge). RTMP
/// only: OBS also takes `srt://` / `rist://` here, but needs other encoder
/// settings for them, which only its own dialog changes. An address that
/// can't be taken apart (`host:port`, a `#` in the password) doesn't pass:
/// nobody could say where it leads
String? obsStreamServerError(String? text) {
  final server = text?.trim() ?? '';
  if (server.isEmpty) return null;
  return _rtmpAddress.hasMatch(server) &&
          (Uri.tryParse(server)?.host.isNotEmpty ?? false)
      ? null
      : 'Needs a full address, like rtmp://...';
}

/// Whether [server] is another endpoint than [current]. The whole address
/// counts: one host can serve several platforms on other paths, and a key
/// for `rtmps://` must not go out over `rtmp://`
bool _otherEndpoint(String current, String server) {
  (String, String, int, String, String)? endpoint(String text) {
    final uri = Uri.tryParse(text);
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    return (
      scheme,
      uri.host.toLowerCase(),
      uri.hasPort ? uri.port : (scheme == 'rtmps' ? 443 : 1935),
      uri.path.replaceFirst(RegExp(r'/+$'), ''),
      '${uri.userInfo}?${uri.query}',
    );
  }

  final before = endpoint(current);
  return before == null || before != endpoint(server);
}

/// Whether [destination] / [server] is somewhere else than [current]
bool obsStreamDestinationChanges({
  required ObsStreamService current,
  required ObsStreamDestination destination,
  String server = '',
}) =>
    destination != current.destination ||
    (current.isCustom &&
        server.trim().isNotEmpty &&
        _otherEndpoint(current.server, server.trim()));

/// Whether this change needs a key of its own: another destination would
/// otherwise get the key OBS has now
bool obsStreamChangeNeedsKey({
  required ObsStreamService current,
  required ObsStreamDestination destination,
  String server = '',
}) =>
    !current.hasKey ||
    obsStreamDestinationChanges(
      current: current,
      destination: destination,
      server: server,
    );

/// The `SetStreamServiceSettings` requests (in order, for one batch) that
/// point OBS to [destination], or null when nothing may or needs to be sent.
/// The last one is what OBS has to end up with.
///
/// OBS **merges** the settings while the service type stays the same. For a
/// new [key] on the same destination that's right: everything else stays.
/// Another destination must not inherit anything (Twitch's multitrack
/// address or bandwidth test, a server's login), so it's always a new
/// service: through the other type first when the type wouldn't change.
///
/// No update without a key where [obsStreamChangeNeedsKey] says so.
List<Map<String, dynamic>>? obsStreamServiceUpdate({
  required ObsStreamService current,
  required ObsStreamDestination destination,
  String key = '',
  String server = '',
}) {
  final String newKey = key.trim();
  final String newServer = server.trim();
  if (current.lock != null) return null;

  Map<String, dynamic> request(String type, Map<String, dynamic> settings) => {
    'streamServiceType': type,
    'streamServiceSettings': settings,
  };

  if (!obsStreamDestinationChanges(
    current: current,
    destination: destination,
    server: newServer,
  )) {
    return newKey.isEmpty
        ? null
        : [
            request(current.type, {'key': newKey}),
          ];
  }

  if (newKey.isEmpty || current.enhancedBroadcasting) return null;
  Map<String, dynamic> preset(String service, String server, String protocol) =>
      request(kObsPresetServiceType, {
        'service': service,
        'server': server,
        'protocol': protocol,
        'key': newKey,
      });
  final Map<String, dynamic>? target = switch (destination) {
    ObsStreamDestination.twitch => preset(kObsTwitchService, 'auto', 'RTMP'),

    /// OBS' default: the first server of the preset
    ObsStreamDestination.youtube => preset(
      kObsYouTubeService,
      'rtmps://a.rtmps.youtube.com:443/live2',
      'RTMPS',
    ),
    ObsStreamDestination.custom
        when newServer.isNotEmpty && obsStreamServerError(newServer) == null =>
      request(kObsCustomServiceType, {
        'server': newServer,
        'key': newKey,
        'use_auth': false,
      }),
    _ => null,
  };
  if (target == null) return null;
  return [
    /// With a field in it: OBS refuses empty settings
    if (target['streamServiceType'] == current.type)
      current.isCustom
          ? request(kObsPresetServiceType, const {'service': ''})
          : request(kObsCustomServiceType, const {'server': ''}),
    target,
  ];
}
