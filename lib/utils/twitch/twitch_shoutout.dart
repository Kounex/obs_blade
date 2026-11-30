import 'dart:convert';

import 'package:obs_blade/utils/twitch/twitch_auth_service.dart';

/// How a shoutout (`POST /helix/chat/shoutouts`) ended. Each refusal is
/// one of the reference's documented answers (dev.twitch.tv/docs/api/
/// reference/#send-a-shoutout, checked 2026-11-30); the UI words each
/// one (`twitchShoutoutText`).
enum TwitchShoutoutResult {
  /// 204 - Twitch shows the shoutout card in the channel's chat.
  sent,

  /// 400 "The broadcaster is not streaming live." - the channel the
  /// shoutout is sent from must be live.
  notLive,

  /// 400 "The broadcaster may not give themselves a Shoutout." (the rows
  /// hide the broadcaster's own card, so this is a stale-room answer).
  self,

  /// 403 "The user in moderator_id is not one of the broadcaster's
  /// moderators." (lost mod since the list was read).
  notModerator,

  /// 403 "The broadcaster may not send the specified broadcaster a
  /// Shoutout." (Twitch's own rule, no reason given).
  notAllowed,

  /// 429 "...exceeded the number of Shoutouts they may send within a
  /// given window" - one every 2 minutes. Also any 429 whose message
  /// doesn't say which limit: Twitch documents no retry time (no
  /// `Ratelimit-Reset` for this limit - the Helix bucket header is the
  /// request budget, not the cooldown).
  cooldown,

  /// 429 "...may send the same broadcaster within a given window" - one
  /// per target every 60 minutes.
  targetCooldown,

  /// 401 again after a forced token refresh: the token lacks
  /// `moderator:manage:shoutouts` (granted list out of date) or was
  /// revoked - a new sign-in fixes both.
  signInAgain,

  /// Anything else (offline, Twitch 5xx, invalid ids, no token).
  failed,
}

/// Maps a [TwitchModerationService.sendShoutout] failure to its
/// [TwitchShoutoutResult]. Helix error bodies are
/// `{"error": "...", "status": 400, "message": "..."}`; the messages
/// are matched loosely (the reference lists them as prose, the wire
/// wording isn't documented) with the most common meaning of each status
/// as the fallback.
TwitchShoutoutResult classifyTwitchShoutoutError(Object error) {
  if (error is! TwitchAuthException) return TwitchShoutoutResult.failed;
  final message = _helixMessage(error.cause).toLowerCase();
  switch (error.statusCode) {
    case 400:
      if (message.contains('themselves')) return TwitchShoutoutResult.self;
      if (message.contains('required') || message.contains('not valid')) {
        return TwitchShoutoutResult.failed;
      }
      return TwitchShoutoutResult.notLive;
    case 401:
      return TwitchShoutoutResult.signInAgain;
    case 403:
      if (message.contains('may not send')) {
        return TwitchShoutoutResult.notAllowed;
      }
      return TwitchShoutoutResult.notModerator;
    case 429:
      return message.contains('same broadcaster')
          ? TwitchShoutoutResult.targetCooldown
          : TwitchShoutoutResult.cooldown;
  }
  return TwitchShoutoutResult.failed;
}

String _helixMessage(Object? body) {
  if (body is! String || body.isEmpty) return '';
  try {
    final decoded = json.decode(body);
    if (decoded is Map && decoded['message'] is String) {
      return decoded['message'] as String;
    }
  } catch (_) {
    /// Not JSON (a proxy's HTML page): match the raw text
  }
  return body;
}
