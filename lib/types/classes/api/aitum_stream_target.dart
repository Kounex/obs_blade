/// Aitum Multistream (github.com/Aitum/obs-aitum-multistream) registers its
/// own vendor. With it installed, its `get_outputs` names Aitum Vertical's
/// stream outputs - Aitum Vertical itself can't list them
const String kAitumMultistreamVendorName = 'aitum-multistream';

/// How many outputs the picker offers while their names are unknown
const int kAitumUnnamedOutputs = 8;

/// Names of Aitum Vertical's stream outputs out of Aitum Multistream's
/// `get_outputs` answer, in the order the vendor's `index` counts them
/// (Multistream reads them from Aitum Vertical in that order,
/// `MultistreamDock::LoadVerticalOutputs`). Null when there's nothing
/// usable - Multistream reads them once Aitum Vertical is up, so "none" can
/// also mean "not read yet" and must not be taken as "no outputs"
List<String>? aitumVerticalOutputNames(Map<String, dynamic>? response) {
  final outputs = response?['outputs'];
  if (outputs is! List) return null;
  final names = [
    for (final output in outputs)
      if (output is Map && output['vertical'] == true)
        output['name'] as String? ?? '',
  ];
  return names.isEmpty ? null : names;
}

/// What is known about Aitum Vertical's outputs. [unclear]: Aitum
/// Multistream may well know their names, but gave no usable answer (none
/// at all, or not read yet) - unlike without it, there are probably several
typedef AitumOutputs = ({List<String>? names, bool unclear});

/// What an output is called - Aitum's own fallback for an unnamed one
String aitumOutputName(List<String>? names, int output) {
  final name = names != null && output < names.length ? names[output] : '';
  return name.isEmpty ? 'Output ${output + 1}' : name;
}

/// Error text for a stream server, null when it can be sent (empty = keep
/// the one in OBS)
String? aitumServerError(String? text) {
  final server = text?.trim() ?? '';
  if (server.isEmpty) return null;
  return RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://[^\s/]\S*$').hasMatch(server)
      ? null
      : 'Needs a full address, like rtmp://...';
}

/// Error text for a stream key, null when it can be sent (empty = keep the
/// one in OBS). Catches the two values pasted the wrong way round - OBS
/// can't show the old key again once it's overwritten
String? aitumStreamKeyError(String? text) {
  final key = text?.trim() ?? '';
  if (key.contains('://')) return 'That\'s a server address, not a key';
  if (key.contains(RegExp(r'\s'))) return 'A stream key has no spaces';
  return null;
}

/// Why Aitum Vertical's stream ended, from the `code` of its
/// `streaming_stopped` event (libobs `OBS_OUTPUT_*`, `libobs/obs-defs.h`) -
/// null for a normal stop. A wrong or used up key only shows here: the
/// vendor takes any key. Servers refuse one with an answer (-3) or by just
/// dropping the connection (-2) - Aitum hints at the key for both too. A
/// start OBS refuses right away (output off, no server, encoder) sends no
/// event at all - see [kAitumStreamNotStarted]
String? aitumStreamFailure(int? code) => switch (code) {
  null || 0 => null,
  -1 => 'failed - the server address isn\'t valid',
  -2 => 'failed - no connection to the server. Check server and stream key',
  -3 => 'failed - the server refused it. Check the stream key',
  -5 => 'ended - the connection to the server was lost',
  -8 => 'ended - the encoder failed',
  _ => 'ended - OBS reported an error ($code)',
};

/// Shown when a start neither went live nor failed: Aitum answers it with
/// `success: true` once it is queued and stays silent about the rest
const String kAitumStreamNotStarted =
    'hasn\'t started. Check in OBS that its output is turned on and has a '
    'server';

/// How the app remembers an output: by name when there is one - Aitum
/// Vertical matches its outputs by name, so renaming or removing one in
/// Aitum Multistream moves the others to another index
/// (`CanvasDock::LoadStreamOutputs`) - by its number otherwise
String aitumOutputKey(List<String>? names, int output) {
  final name = names != null && output < names.length ? names[output] : '';
  return name.isEmpty ? '#$output' : 'name:$name';
}

/// Whether [server] can be remembered: some carry the secret themselves
/// (`srt://...?streamid=..&passphrase=..`, `rtmp://user:pass@...`)
bool aitumServerIsPublic(String server) {
  final uri = Uri.tryParse(server);
  return uri != null && uri.userInfo.isEmpty && !uri.hasQuery;
}

/// What the app remembers of the stream target sheet for one OBS
/// connection: the output used last and each output's server, both by
/// [aitumOutputKey]. **Never the stream key**, nor a server that contains
/// one ([aitumServerIsPublic]).
///
/// Stored as plain settings JSON in `SettingsKeys.AitumStreamTargets`
/// (connection key → this) - additive, no Hive type involved.
class AitumStreamTargets {
  /// Null: nothing sent from this app yet
  final String? output;

  final Map<String, String> servers;

  const AitumStreamTargets({this.output, this.servers = const {}});

  static const AitumStreamTargets empty = AitumStreamTargets();

  factory AitumStreamTargets.fromJson(Object? raw) {
    if (raw is! Map) return empty;
    final output = raw['output'];
    final servers = raw['servers'];
    return AitumStreamTargets(
      output: output is String ? output : null,
      servers: {
        if (servers is Map)
          for (final entry in servers.entries)
            if (entry.key is String && entry.value is String)
              entry.key as String: entry.value as String,
      },
    );
  }

  Map<String, Object?> toJson() => {
    'output': this.output,
    'servers': this.servers,
  };

  /// The output to start with - null when the user has to pick one, because
  /// a wrong guess overwrites another platform's key for good: the one used
  /// last isn't there anymore (renamed, removed), or none used yet and
  /// there are several, or could be ([AitumOutputs.unclear])
  int? initialOutput(AitumOutputs outputs) {
    final names = outputs.names;
    final output = this.output;
    if (output != null) {
      if (names == null) {
        final index = output.startsWith('#')
            ? int.tryParse(output.substring(1))
            : null;
        return index != null && index >= 0 ? index : null;
      }
      for (var i = 0; i < names.length; i++) {
        if (aitumOutputKey(names, i) == output) return i;
      }
    }
    return names?.length == 1 ||
            (names == null && output == null && !outputs.unclear)
        ? 0
        : null;
  }

  /// [output] was used, with [server] when one was sent. A server that
  /// can't be remembered drops the old one - it isn't OBS' anymore
  AitumStreamTargets withUsed(String output, String? server) {
    final servers = {...this.servers};
    if (server != null) {
      if (aitumServerIsPublic(server)) {
        servers[output] = server;
      } else {
        servers.remove(output);
      }
    }
    return AitumStreamTargets(output: output, servers: servers);
  }

  /// One connection's entry out of the raw setting - anything malformed
  /// reads as [empty]
  static AitumStreamTargets read(Object? raw, String? connectionKey) =>
      raw is Map && connectionKey != null
      ? AitumStreamTargets.fromJson(raw[connectionKey])
      : empty;

  /// The raw setting with [connectionKey] replaced by [targets] - other
  /// connections' entries are kept verbatim
  static Map<String, Object?> write(
    Object? raw,
    String connectionKey,
    AitumStreamTargets targets,
  ) => {
    if (raw is Map)
      for (final entry in raw.entries)
        if (entry.key is String) entry.key as String: entry.value,
    connectionKey: targets.toJson(),
  };
}
