import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../types/classes/chat/stream_info.dart' show streamToolErrorMessage;
import '../renewing_http_client.dart';
import 'twitch_auth_service.dart';

/// Most chatters one `GET /chat/chatters` page returns (`first`, 1-1000).
const int kTwitchChattersPageMax = 1000;

/// One user connected to a channel's chat.
class TwitchChatter {
  final String userId;
  final String login;
  final String displayName;

  const TwitchChatter({
    required this.userId,
    required this.login,
    required this.displayName,
  });
}

/// One page of the chatters list.
class TwitchChattersPage {
  final List<TwitchChatter> chatters;

  /// Pass as `after` for the next page - null on the last one.
  final String? cursor;

  /// Everyone connected - "can change as you page through the list".
  final int total;

  const TwitchChattersPage({
    required this.chatters,
    required this.cursor,
    required this.total,
  });
}

/// Helix chatters list. Facts from the reference (Get Chatters,
/// dev.twitch.tv/docs/api/reference/chat, fetched 2026-12-01):
///
/// - `GET /chat/chatters?broadcaster_id=&moderator_id=&first=&after=` -
///   `moderator:read:chatters`; `moderator_id` is the broadcaster or one
///   of their moderators and must be the token's user. `first` 1-1000,
///   default 100.
/// - 200: `data[]` of `user_id`, `user_login`, `user_name` ("The list is
///   empty if no users are connected"), `pagination.cursor` (an empty
///   object on the last page), `total` (may change while paging). "There
///   is a delay between when users join and leave a chat and when the
///   list is updated accordingly."
/// - 400: a parameter missing, `first` out of range, an invalid cursor -
///   or "the cursor is past the end of the list because users left".
///   401: `moderator_id` isn't the token's user, the scope is missing, a
///   bad / expired token or client id. 403: "the user in moderator_id is
///   not one of the broadcaster's moderators". 404: the broadcaster
///   wasn't found. No 429 is documented - the Helix rate bucket applies.
///
/// Failures throw [TwitchAuthException] with the status and raw body;
/// [classifyTwitchChattersError] words them.
class TwitchChattersService {
  final http.Client _client;

  TwitchChattersService({http.Client? client})
    : _client = client ?? RenewingHttpClient();

  Future<TwitchChattersPage> fetchChatters({
    required String accessToken,
    required String broadcasterId,
    required String moderatorId,
    int first = kTwitchChattersPageMax,
    String? after,
  }) async {
    final response = await this._client.get(
      Uri.parse('$kTwitchHelixBase/chat/chatters').replace(
        queryParameters: {
          'broadcaster_id': broadcasterId,
          'moderator_id': moderatorId,
          'first': '$first',
          'after': ?after,
        },
      ),
      headers: TwitchAuthService.helixHeaders(accessToken),
    );
    if (response.statusCode != 200) {
      throw TwitchAuthException(
        'Reading the Twitch chatters failed (${response.statusCode})',
        cause: response.body,
        statusCode: response.statusCode,
      );
    }
    final body = json.decode(response.body);
    if (body is! Map) {
      throw TwitchAuthException(
        'Reading the Twitch chatters failed (unexpected answer)',
        cause: response.body,
        statusCode: response.statusCode,
      );
    }
    final data = body['data'];
    final chatters = <TwitchChatter>[
      if (data is List)
        for (final row in data)
          if (row is Map && row['user_id'] is String)
            TwitchChatter(
              userId: row['user_id'] as String,
              login: (row['user_login'] as String?) ?? '',
              displayName:
                  (row['user_name'] as String?) ??
                  (row['user_login'] as String?) ??
                  '',
            ),
    ];
    final pagination = body['pagination'];
    final cursor = pagination is Map ? pagination['cursor'] : null;
    final total = body['total'];
    return TwitchChattersPage(
      chatters: chatters,
      cursor: cursor is String && cursor.isNotEmpty ? cursor : null,
      total: total is num ? total.toInt() : chatters.length,
    );
  }
}

/// Why the chatters list couldn't load, in the user's terms.
enum TwitchChattersFailure {
  /// 401 again after a forced refresh (scope missing, revoked) or a
  /// token-endpoint refusal - a new sign-in
  signInAgain,

  /// 403: not (or no longer) a moderator of the channel
  notModerator,

  /// 400 on a next page: the cursor ran past the end because people
  /// left - the list changed, load it again
  listChanged,

  /// 404: the channel wasn't found
  channelNotFound,

  /// 429 - the Helix bucket (none documented for this endpoint)
  rateLimited,

  /// Offline, timeout, 5xx, any other 400, anything else
  failed,
}

class TwitchChattersException implements Exception {
  final TwitchChattersFailure kind;

  /// Helix's `message`, when it sent one
  final String? detail;

  const TwitchChattersException(this.kind, {this.detail});

  @override
  String toString() =>
      'TwitchChattersException: ${this.kind.name}${this.detail != null ? ' (${this.detail})' : ''}';
}

/// Words a [TwitchChattersService] failure. [nextPage]: the call carried a
/// cursor - a 400 then means the list moved on under it.
TwitchChattersException classifyTwitchChattersError(
  Object error, {
  bool nextPage = false,
}) {
  if (error is TwitchChattersException) return error;
  if (error is! TwitchAuthException) {
    return const TwitchChattersException(TwitchChattersFailure.failed);
  }
  final detail = streamToolErrorMessage(error.cause);
  final kind = switch (error.statusCode) {
    401 => TwitchChattersFailure.signInAgain,
    403 => TwitchChattersFailure.notModerator,
    400 when nextPage => TwitchChattersFailure.listChanged,
    404 => TwitchChattersFailure.channelNotFound,
    429 => TwitchChattersFailure.rateLimited,
    _ => TwitchChattersFailure.failed,
  };
  return TwitchChattersException(kind, detail: detail.isEmpty ? null : detail);
}
