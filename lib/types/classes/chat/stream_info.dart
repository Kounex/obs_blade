/// Platform-neutral shapes of the stream info sheet (title, category,
/// marker) - each platform's service maps its own answers into these.
library;

import 'dart:convert';

/// A game / category a stream can be filed under (Twitch `game_id`,
/// Kick `category_id`). [id] is a string on every platform (Kick's
/// integer ids are stringified) so the sheet doesn't care.
class StreamCategory {
  final String id;
  final String name;

  /// Box art / thumbnail, when the platform sends one
  final String? imageUrl;

  const StreamCategory({required this.id, required this.name, this.imageUrl});

  @override
  bool operator ==(Object other) =>
      other is StreamCategory && other.id == this.id;

  @override
  int get hashCode => this.id.hashCode;
}

/// The own channel's stream info as the platform has it now.
class StreamInfoSnapshot {
  final String title;

  /// Null when the channel has none set (Twitch: empty `game_id`)
  final StreamCategory? category;

  /// Null when the platform's answer didn't say
  final bool? isLive;

  const StreamInfoSnapshot({required this.title, this.category, this.isLive});
}

/// Why a stream info call failed, in the user's terms. Each platform
/// classifies its own answers (status + documented message) into these.
enum StreamToolFailure {
  /// 401 again after a forced token refresh (scope missing from the
  /// grant, or revoked), Kick's 403 on its own channel - a new sign-in.
  signInAgain,

  /// Twitch marker 404 "not streaming live".
  notLive,

  /// Twitch marker 404 "hasn't enabled video on demand (VOD)".
  noVod,

  /// Twitch marker 404 "not available during the first few seconds".
  tooEarly,

  /// Twitch marker 400 "streaming a rerun or a premiere".
  rerunOrPremiere,

  /// 400 the platform explains in [StreamToolException.detail].
  invalid,

  /// 404 without a known meaning.
  notFound,

  /// 429.
  rateLimited,

  /// YouTube's daily Data API quota is used up (`quotaExceeded`) - back
  /// after midnight Pacific time.
  quotaExceeded,

  /// Offline, 5xx, anything else.
  failed,
}

class StreamToolException implements Exception {
  final StreamToolFailure kind;

  /// The platform's own message (Helix `message`), when it sent one
  final String? detail;

  const StreamToolException(this.kind, {this.detail});

  @override
  String toString() =>
      'StreamToolException: ${this.kind.name}${this.detail != null ? ' (${this.detail})' : ''}';
}

/// The `message` of a JSON error body (`{"message": "..."}` - Helix and
/// Kick's `httpx.Response` both use it); the raw text when it isn't JSON,
/// empty for no body.
String streamToolErrorMessage(Object? body) {
  if (body is! String || body.isEmpty) return '';
  try {
    final decoded = json.decode(body);
    if (decoded is Map && decoded['message'] is String) {
      return decoded['message'] as String;
    }
    return '';
  } catch (_) {
    /// Not JSON - a proxy's HTML page says nothing useful, plain text may
    return body.trimLeft().startsWith('<') ? '' : body;
  }
}
