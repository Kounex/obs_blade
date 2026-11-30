import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:obs_blade/types/classes/chat/stream_info.dart';
import 'package:obs_blade/utils/renewing_http_client.dart';
import 'package:obs_blade/utils/twitch/twitch_auth_service.dart';

/// Twitch caps a stream title at 140 characters (Modify Channel
/// Information 400 "Title exceeds the 140 character limit.").
const int kTwitchTitleMaxLength = 140;

/// A stream marker's description: "The maximum length of the description
/// is 140 characters." (Create Stream Marker).
const int kTwitchMarkerDescriptionMaxLength = 140;

/// Helix surface of the stream info sheet - the own channel's title and
/// category, the category search, live state and stream markers. Facts
/// from dev.twitch.tv/docs/api/reference (fetched 2026-11-30):
///
/// - `GET /channels?broadcaster_id=` - any user / app token, no scope;
///   `game_id` / `game_name` are empty strings when none was ever set,
///   `title` is empty before the first stream.
/// - `PATCH /channels?broadcaster_id=` - `channel:manage:broadcast` (or
///   `user:edit:broadcast`), id must be the token's user; 204. A missing
///   scope is a **401** (not 403); title can't be empty, <= 140 chars; an
///   unknown `game_id` is silently not applied.
/// - `GET /search/categories?query=` - any token; prefix / word-start
///   match, case-insensitive, close misspellings too; `first` <= 100.
/// - `POST /streams/markers` - same scope; `user_id` + optional
///   `description` (<= 140); 200 with `data[0].position_seconds`. 404 for
///   not live, no VOD and the first few seconds of a stream (told apart
///   only by the message), 400 for a rerun / premiere.
///
/// Every failure throws [TwitchAuthException] with the status and raw
/// body; [classifyTwitchStreamToolError] words it.
class TwitchStreamInfoService {
  final http.Client _client;

  TwitchStreamInfoService({http.Client? client})
    : _client = client ?? RenewingHttpClient();

  TwitchAuthException _error(String what, http.Response response) =>
      TwitchAuthException(
        '$what (${response.statusCode})',
        cause: response.body,
        statusCode: response.statusCode,
      );

  List<dynamic> _data(http.Response response) {
    final decoded = json.decode(response.body);
    final data = decoded is Map ? decoded['data'] : null;
    return data is List ? data : const [];
  }

  /// Title + category of [broadcasterId]'s channel. Throws a 404-coded
  /// [TwitchAuthException] when Helix returns no row (unknown id).
  Future<StreamInfoSnapshot> getChannelInfo({
    required String accessToken,
    required String broadcasterId,
  }) async {
    final response = await this._client.get(
      Uri.parse(
        '$kTwitchHelixBase/channels',
      ).replace(queryParameters: {'broadcaster_id': broadcasterId}),
      headers: TwitchAuthService.helixHeaders(accessToken),
    );
    if (response.statusCode != 200) {
      throw this._error('Reading the Twitch channel failed', response);
    }
    final rows = this._data(response);
    if (rows.isEmpty || rows.first is! Map) {
      throw TwitchAuthException(
        'Twitch returned no channel',
        cause: response.body,
        statusCode: 404,
      );
    }
    final row = rows.first as Map;
    final gameId = row['game_id'];
    final gameName = row['game_name'];
    return StreamInfoSnapshot(
      title: row['title'] is String ? row['title'] as String : '',
      category: gameId is String && gameId.isNotEmpty && gameId != '0'
          ? StreamCategory(
              id: gameId,
              name: gameName is String && gameName.isNotEmpty
                  ? gameName
                  : gameId,
            )
          : null,
    );
  }

  /// Whether [broadcasterId] is live now (`GET /streams?user_id=`; an
  /// offline channel has no row).
  Future<bool> isLive({
    required String accessToken,
    required String broadcasterId,
  }) async {
    final response = await this._client.get(
      Uri.parse(
        '$kTwitchHelixBase/streams',
      ).replace(queryParameters: {'user_id': broadcasterId, 'type': 'live'}),
      headers: TwitchAuthService.helixHeaders(accessToken),
    );
    if (response.statusCode != 200) {
      throw this._error('Reading the Twitch live state failed', response);
    }
    return this._data(response).isNotEmpty;
  }

  /// Sets the title and / or category (only what's given). 204.
  Future<void> modifyChannelInfo({
    required String accessToken,
    required String broadcasterId,
    String? title,
    String? gameId,
  }) async {
    final response = await this._client.patch(
      Uri.parse(
        '$kTwitchHelixBase/channels',
      ).replace(queryParameters: {'broadcaster_id': broadcasterId}),
      headers: {
        ...TwitchAuthService.helixHeaders(accessToken),
        'Content-Type': 'application/json',
      },
      body: json.encode(<String, String>{'title': ?title, 'game_id': ?gameId}),
    );
    if (response.statusCode != 204) {
      throw this._error('Updating the Twitch channel failed', response);
    }
  }

  /// Categories matching [query] (first page of 20).
  Future<List<StreamCategory>> searchCategories({
    required String accessToken,
    required String query,
  }) async {
    final response = await this._client.get(
      Uri.parse(
        '$kTwitchHelixBase/search/categories',
      ).replace(queryParameters: {'query': query, 'first': '20'}),
      headers: TwitchAuthService.helixHeaders(accessToken),
    );
    if (response.statusCode != 200) {
      throw this._error('Searching Twitch categories failed', response);
    }
    return [
      for (final row in this._data(response))
        if (row is Map && row['id'] is String && row['name'] is String)
          StreamCategory(
            id: row['id'] as String,
            name: row['name'] as String,
            imageUrl: row['box_art_url'] as String?,
          ),
    ];
  }

  /// Adds a marker at the live position of [userId]'s stream; returns its
  /// offset in seconds (null when the answer has none).
  Future<int?> createStreamMarker({
    required String accessToken,
    required String userId,
    String? description,
  }) async {
    final response = await this._client.post(
      Uri.parse('$kTwitchHelixBase/streams/markers'),
      headers: {
        ...TwitchAuthService.helixHeaders(accessToken),
        'Content-Type': 'application/json',
      },
      body: json.encode(<String, String>{
        'user_id': userId,
        if (description != null && description.isNotEmpty)
          'description': description,
      }),
    );
    if (response.statusCode != 200) {
      throw this._error('Creating a Twitch stream marker failed', response);
    }
    final rows = this._data(response);
    final first = rows.isEmpty ? null : rows.first;
    final position = first is Map ? first['position_seconds'] : null;
    return position is num ? position.toInt() : null;
  }
}

/// Words a [TwitchStreamInfoService] failure. Messages are matched
/// loosely (the reference lists them as prose; the wire wording isn't
/// documented), with the status' most common meaning as the fallback.
/// A 401 here is the answer *after* the caller's forced refresh.
StreamToolException classifyTwitchStreamToolError(Object error) {
  if (error is StreamToolException) return error;
  if (error is! TwitchAuthException) {
    return const StreamToolException(StreamToolFailure.failed);
  }
  final detail = streamToolErrorMessage(error.cause);
  final message = detail.toLowerCase();
  final kind = switch (error.statusCode) {
    401 => StreamToolFailure.signInAgain,
    400 when message.contains('rerun') || message.contains('premiere') =>
      StreamToolFailure.rerunOrPremiere,
    400 => StreamToolFailure.invalid,
    404 when message.contains('video on demand') || message.contains('vod') =>
      StreamToolFailure.noVod,
    404 when message.contains('first few seconds') =>
      StreamToolFailure.tooEarly,
    404 when message.contains('not streaming') || message.contains('live') =>
      StreamToolFailure.notLive,
    404 => StreamToolFailure.notFound,

    /// Helix documents 403 only for an editor without rights - on the
    /// own channel that's a token / account mismatch: a new sign-in
    403 => StreamToolFailure.signInAgain,
    429 => StreamToolFailure.rateLimited,
    _ => StreamToolFailure.failed,
  };
  return StreamToolException(kind, detail: detail.isEmpty ? null : detail);
}
