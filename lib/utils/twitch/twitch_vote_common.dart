import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../types/classes/chat/stream_info.dart' show streamToolErrorMessage;
import 'twitch_auth_service.dart';

/// Whether the channel can run polls and predictions: "Running polls is
/// available to partners and affiliates only" (Running a Poll / Running a
/// Prediction guides, fetched 2026-12-01). Read from `GET /helix/users`
/// `broadcaster_type` - `affiliate`, `partner` or an empty string ("A
/// normal broadcaster"). A hint before the form only: Create Poll's 403
/// ("The broadcaster is not a partner or affiliate") stays the authority.
enum TwitchBroadcasterType { normal, affiliate, partner }

/// `GET /helix/users?id=[userId]` - the user's `broadcaster_type`. Throws
/// [TwitchAuthException] on a non-200 (any token works - no scope).
Future<TwitchBroadcasterType> fetchTwitchBroadcasterType(
  http.Client client, {
  required String accessToken,
  required String userId,
}) async {
  final response = await client.get(
    Uri.parse(
      '$kTwitchHelixBase/users',
    ).replace(queryParameters: {'id': userId}),
    headers: TwitchAuthService.helixHeaders(accessToken),
  );
  if (response.statusCode != 200) {
    throw TwitchAuthException(
      'Reading the Twitch broadcaster type failed (${response.statusCode})',
      cause: response.body,
      statusCode: response.statusCode,
    );
  }
  final data = (json.decode(response.body) as Map)['data'];
  final first = data is List && data.isNotEmpty ? data.first : null;
  final type = first is Map ? first['broadcaster_type'] : null;
  return switch (type) {
    'affiliate' => TwitchBroadcasterType.affiliate,
    'partner' => TwitchBroadcasterType.partner,
    _ => TwitchBroadcasterType.normal,
  };
}

/// Why a poll / prediction call failed, in the user's terms. The 400
/// reasons are prose in the reference (the wire wording isn't documented)
/// and matched loosely, with [refused] + Twitch's own message as the
/// fallback.
enum TwitchVoteFailure {
  /// 401 (scope missing, revoked, token / client mismatch) - also after a
  /// forced refresh - or a token-endpoint refusal: a new sign-in
  signInAgain,

  /// Create Poll 403 "The broadcaster is not a partner or affiliate."
  notEligible,

  /// 400 "...the broadcaster doesn't have Channel Points enabled" (poll
  /// with channel points voting) / "The broadcaster must have Channel
  /// Points enabled." (Create Prediction - which documents no 403, so a
  /// channel without Affiliate gets this one)
  channelPointsOff,

  /// 400 "The broadcaster already has a poll / prediction that's running"
  /// - one started on twitch.tv, a bot, or a timed-out create that went
  /// through: a state to load, not a failure
  alreadyRunning,

  /// 400 "The choice's / outcome's title failed AutoMod checks."
  automod,

  /// 400 "...title is too long." (the form counts too, but Twitch's
  /// counting isn't documented)
  tooLong,

  /// 400 "To terminate the poll, its status must be ACTIVE." / "...its
  /// current status must be ACTIVE or LOCKED" - it ended meanwhile: a
  /// state to re-read
  wrongState,

  /// Any other 400 - Twitch's message in [TwitchVoteException.detail]
  refused,

  /// 403 on an update: it "belongs to another broadcaster" or "was
  /// deleted (its status is MODERATED)"
  removed,

  /// 404: the poll / prediction (or the winning outcome) wasn't found
  notFound,

  /// 429 - the Helix bucket (800 points a minute per user and client);
  /// no poll / prediction specific limit is documented
  rateLimited,

  /// Offline, timeout, 5xx, anything else - for a create, whether Twitch
  /// got it is unknown
  failed,
}

class TwitchVoteException implements Exception {
  final TwitchVoteFailure kind;

  /// Helix's `message`, when it sent one
  final String? detail;

  const TwitchVoteException(this.kind, {this.detail});

  /// A state the controller loads instead of showing as an error
  bool get isState =>
      this.kind == TwitchVoteFailure.alreadyRunning ||
      this.kind == TwitchVoteFailure.wrongState;

  @override
  String toString() =>
      'TwitchVoteException: ${this.kind.name}${this.detail != null ? ' (${this.detail})' : ''}';
}

/// Words a poll / prediction Helix failure ([TwitchAuthException] with
/// the status and raw body). [create]: the answer was to a POST (a 403
/// there means not Affiliate / Partner, on a PATCH it means removed).
TwitchVoteException classifyTwitchVoteError(
  Object error, {
  bool create = false,
}) {
  if (error is TwitchVoteException) return error;
  if (error is! TwitchAuthException) {
    return const TwitchVoteException(TwitchVoteFailure.failed);
  }
  final detail = streamToolErrorMessage(error.cause);
  final message = detail.toLowerCase();
  final kind = switch (error.statusCode) {
    401 => TwitchVoteFailure.signInAgain,
    403 when create => TwitchVoteFailure.notEligible,
    403 => TwitchVoteFailure.removed,
    400 when message.contains('channel points') =>
      TwitchVoteFailure.channelPointsOff,
    400 when message.contains('already') => TwitchVoteFailure.alreadyRunning,
    400 when message.contains('automod') => TwitchVoteFailure.automod,
    400 when message.contains('too long') || message.contains('maximum') =>
      TwitchVoteFailure.tooLong,
    400
        when message.contains('status must be') ||
            message.contains('current status') =>
      TwitchVoteFailure.wrongState,
    400 => TwitchVoteFailure.refused,
    404 => TwitchVoteFailure.notFound,
    429 => TwitchVoteFailure.rateLimited,
    _ => TwitchVoteFailure.failed,
  };
  return TwitchVoteException(kind, detail: detail.isEmpty ? null : detail);
}

/// The JSON body's `data[0]`, null when there is none.
Object? twitchVoteFirstData(String body) {
  try {
    final data = (json.decode(body) as Map)['data'];
    return data is List && data.isNotEmpty ? data.first : null;
  } catch (_) {
    return null;
  }
}
