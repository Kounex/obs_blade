import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:obs_blade/types/classes/chat/stream_info.dart'
    show streamToolErrorMessage;
import 'package:obs_blade/utils/renewing_http_client.dart';
import 'package:obs_blade/utils/twitch/twitch_auth_service.dart';

/// How long a raid waits before Twitch sends the viewers: "The raid
/// occurs when the broadcaster clicks Raid Now or after the 90-second
/// countdown expires" (Start a raid, dev.twitch.tv/docs/api/reference/
/// raids, fetched 2026-11-30).
const Duration kTwitchRaidCountdown = Duration(seconds: 90);

/// Helix raids: start and cancel. Facts from the reference (fetched
/// 2026-11-30):
///
/// - `POST /raids?from_broadcaster_id=&to_broadcaster_id=` -
///   `channel:manage:raids`, `from_broadcaster_id` must be the token's
///   user. 200 with `data[0].created_at` (`is_mature` is deprecated,
///   always false). The 200 only means *requested*: the raid happens on
///   Raid Now (Twitch's own UI) or when the 90 s countdown ends - only
///   `channel.raid` EventSub confirms it.
///   400: blocked by the target, the target doesn't accept raids from
///   this broadcaster, too many viewers in the party, from = to, an
///   invalid id. 401: id / token / scope / client id mismatch. 404: the
///   target wasn't found. 409: already raiding. 429: more than 10
///   requests in 10 minutes (shared with cancel).
///   No documented answer for a raider who isn't live.
/// - `DELETE /raids?broadcaster_id=` - same scope; 204. Only until Raid
///   Now or the countdown's end. 404: no pending raid. 429 as above.
///
/// Failures throw [TwitchAuthException] with the status and raw body;
/// [classifyTwitchRaidError] words them.
class TwitchRaidService {
  final http.Client _client;

  TwitchRaidService({http.Client? client})
    : _client = client ?? RenewingHttpClient();

  /// Requests a raid from [fromBroadcasterId] (the token's user) to
  /// [toBroadcasterId]; returns Twitch's `created_at` (null when the
  /// answer has none).
  Future<DateTime?> startRaid({
    required String accessToken,
    required String fromBroadcasterId,
    required String toBroadcasterId,
  }) async {
    final response = await this._client.post(
      Uri.parse('$kTwitchHelixBase/raids').replace(
        queryParameters: {
          'from_broadcaster_id': fromBroadcasterId,
          'to_broadcaster_id': toBroadcasterId,
        },
      ),
      headers: TwitchAuthService.helixHeaders(accessToken),
    );
    if (response.statusCode != 200) {
      throw TwitchAuthException(
        'Starting a Twitch raid failed (${response.statusCode})',
        cause: response.body,
        statusCode: response.statusCode,
      );
    }
    try {
      final data = (json.decode(response.body) as Map)['data'];
      final first = data is List && data.isNotEmpty ? data.first : null;
      final created = first is Map ? first['created_at'] : null;
      return created is String ? DateTime.tryParse(created) : null;
    } catch (_) {
      /// The raid was accepted - an odd body doesn't change that
      return null;
    }
  }

  /// Cancels [broadcasterId]'s pending raid. 204.
  Future<void> cancelRaid({
    required String accessToken,
    required String broadcasterId,
  }) async {
    final response = await this._client.delete(
      Uri.parse(
        '$kTwitchHelixBase/raids',
      ).replace(queryParameters: {'broadcaster_id': broadcasterId}),
      headers: TwitchAuthService.helixHeaders(accessToken),
    );
    if (response.statusCode != 204) {
      throw TwitchAuthException(
        'Cancelling a Twitch raid failed (${response.statusCode})',
        cause: response.body,
        statusCode: response.statusCode,
      );
    }
  }
}

/// Why a raid call failed, in the user's terms.
enum TwitchRaidFailure {
  /// 401 again after a forced refresh (scope missing, revoked) or a
  /// token-endpoint refusal - a new sign-in.
  signInAgain,

  /// 400 "The raiding broadcaster is blocked from the targeted channel."
  blocked,

  /// 400 "The targeted channel doesn't accept raids from this
  /// broadcaster." (its raid settings).
  notAccepted,

  /// 400 "There are too many viewers in the raiding party."
  tooManyViewers,

  /// 400 "The IDs in from_broadcaster_id and to_broadcaster_id cannot be
  /// the same ID." (the picker hides the own channel - a stale case).
  self,

  /// Any other 400 (invalid ids, undocumented reasons) - Twitch's
  /// message in [TwitchRaidException.detail].
  refused,

  /// 404 on start: "The targeted channel was not found."
  targetNotFound,

  /// 409: "The broadcaster is already in the process of raiding another
  /// channel." - a raid is waiting (from here, twitch.tv or a bot).
  alreadyRaiding,

  /// 404 on cancel: "The broadcaster doesn't have a pending raid to
  /// cancel." - it already went (Raid Now, countdown) or was cancelled
  /// elsewhere. A normal end, not a failure.
  noPendingRaid,

  /// 429: 10 raid requests (start + cancel) in 10 minutes.
  rateLimited,

  /// Offline, timeout, 5xx, anything else - for a start, whether Twitch
  /// got it is unknown.
  failed,
}

class TwitchRaidException implements Exception {
  final TwitchRaidFailure kind;

  /// Helix's `message`, when it sent one
  final String? detail;

  const TwitchRaidException(this.kind, {this.detail});

  @override
  String toString() =>
      'TwitchRaidException: ${this.kind.name}${this.detail != null ? ' (${this.detail})' : ''}';
}

/// Words a [TwitchRaidService] failure. The 400 messages are matched
/// loosely - the reference lists them as prose, the wire wording isn't
/// documented - with [TwitchRaidFailure.refused] (Twitch's own message
/// shown) as the fallback. [cancel]: the answer was to a DELETE (a 404
/// there means no pending raid, not an unknown target).
TwitchRaidException classifyTwitchRaidError(
  Object error, {
  bool cancel = false,
}) {
  if (error is TwitchRaidException) return error;
  if (error is! TwitchAuthException) {
    return const TwitchRaidException(TwitchRaidFailure.failed);
  }
  final detail = streamToolErrorMessage(error.cause);
  final message = detail.toLowerCase();
  final kind = switch (error.statusCode) {
    401 || 403 => TwitchRaidFailure.signInAgain,
    400 when message.contains('blocked') => TwitchRaidFailure.blocked,
    400
        when message.contains('accept') ||
            message.contains('allow') ||
            message.contains('setting') =>
      TwitchRaidFailure.notAccepted,
    400 when message.contains('too many') || message.contains('too large') =>
      TwitchRaidFailure.tooManyViewers,
    400
        when message.contains('same') ||
            message.contains('yourself') ||
            message.contains('themselves') =>
      TwitchRaidFailure.self,
    400 => TwitchRaidFailure.refused,
    404 when cancel => TwitchRaidFailure.noPendingRaid,
    404 => TwitchRaidFailure.targetNotFound,
    409 => TwitchRaidFailure.alreadyRaiding,
    429 => TwitchRaidFailure.rateLimited,
    _ => TwitchRaidFailure.failed,
  };
  return TwitchRaidException(kind, detail: detail.isEmpty ? null : detail);
}
