import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:obs_blade/types/classes/chat/stream_info.dart';
import 'package:obs_blade/utils/kick/kick_api_service.dart'
    show KickTokenProvider;
import 'package:obs_blade/utils/kick/kick_channel_service.dart'
    show KickApiException;
import 'package:obs_blade/utils/renewing_http_client.dart';

/// Tags on a Kick channel (`PATCH /channels` `custom_tags`: array of
/// strings, `maxItems` 10 - no per-tag length or character rule
/// documented, checked 2026-12-01).
const StreamTagRules kKickTagRules = StreamTagRules(
  platform: 'Kick',
  maxCount: 10,
);

/// Kick's official channel-metadata surface for the stream info sheet
/// (`api.kick.com/public/v1`, Bearer token). Facts from
/// api.kick.com/swagger/doc.yaml + docs.kick.com (fetched 2026-11-30):
///
/// - `GET /channels` without parameters answers the token's own channel
///   (user token needs `channel:read`): `data[]` of `{broadcaster_user_id,
///   slug, stream_title, category {id, name, thumbnail}, stream {is_live,
///   custom_tags, ...}}`. Errors 400 / 401 / 403 / 500, body `{data,
///   message}`. Whether an offline channel's `stream` (and its
///   `custom_tags`) is there isn't documented - a missing / null one,
///   or an empty list while not live, leaves the tags unknown.
/// - `PATCH /channels` - `channel:write`; body `stream_title`
///   (minLength 1), `category_id` (integer >= 1, so a category can't be
///   removed) and / or `custom_tags` (<= 10 strings), "at least one must
///   be set"; **204**. Whether `custom_tags: []` clears them (and counts
///   as "set") isn't documented.
/// - Categories: `GET /categories?q=` (search word, up to 100 a page) is
///   marked deprecated since 2026-01-15 ("will be removed in due time");
///   its successor `GET /public/v2/categories?name=` (3-100 chars) doesn't
///   document whether `name` matches partially - so v1 first, v2 when v1
///   is gone (404 / 410).
///
/// Every call refreshes once on a 401 and retries once (same as
/// [KickApiException]'s other users); failures throw [KickApiException]
/// with the status and raw body - [classifyKickStreamToolError] words it.
class KickStreamInfoService {
  static const String _kApiBase = 'https://api.kick.com/public/v1';
  static const String _kApiV2Base = 'https://api.kick.com/public/v2';

  final http.Client _client;

  /// The owning store's refresh path (`KickChatStore.accessTokenForCall`)
  final KickTokenProvider tokenProvider;

  KickStreamInfoService({http.Client? client, required this.tokenProvider})
    : _client = client ?? RenewingHttpClient();

  Map<String, String> _headers(String token) => <String, String>{
    'Authorization': 'Bearer $token',
    'Accept': 'application/json',
    'Content-Type': 'application/json',
  };

  Future<http.Response> _authed(
    Future<http.Response> Function(String token) call,
  ) async {
    var response = await call(await this.tokenProvider(forceRefresh: false));
    if (response.statusCode == 401) {
      response = await call(await this.tokenProvider(forceRefresh: true));
    }
    return response;
  }

  KickApiException _error(String what, http.Response response) =>
      KickApiException(
        '$what (${response.statusCode})',
        cause: response.body,
        statusCode: response.statusCode,
      );

  List<dynamic> _data(http.Response response) {
    final decoded = json.decode(response.body);
    final data = decoded is Map ? decoded['data'] : null;
    return data is List ? data : const [];
  }

  static StreamCategory? _category(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final name = raw['name'];
    if (id is! num || id < 1 || name is! String || name.isEmpty) return null;
    final thumbnail = raw['thumbnail'];
    return StreamCategory(
      id: id.toInt().toString(),
      name: name,
      imageUrl: thumbnail is String && thumbnail.isNotEmpty ? thumbnail : null,
    );
  }

  /// The token's own channel: title, category, live state.
  Future<StreamInfoSnapshot> getOwnChannel() async {
    final response = await this._authed(
      (token) => this._client.get(
        Uri.parse('$_kApiBase/channels'),
        headers: this._headers(token),
      ),
    );
    if (response.statusCode != 200) {
      throw this._error('Reading the Kick channel failed', response);
    }
    final rows = this._data(response);
    if (rows.isEmpty || rows.first is! Map) {
      throw KickApiException(
        'Kick returned no channel',
        cause: response.body,
        statusCode: 404,
      );
    }
    final row = rows.first as Map;
    final stream = row['stream'];
    final isLive = stream is Map ? stream['is_live'] : null;
    var tags = stream is Map ? stream['custom_tags'] : null;

    /// Offline, `stream` may be a zero-valued object (the schema's
    /// example `start_time` is Go's zero time) - an empty list there
    /// can't be told from "no tags", so it stays unknown
    if (tags is List && tags.isEmpty && isLive != true) tags = null;
    return StreamInfoSnapshot(
      title: row['stream_title'] is String ? row['stream_title'] as String : '',
      category: _category(row['category']),
      isLive: isLive is bool ? isLive : null,

      /// No `stream` / no key: Kick didn't say (not "no tags")
      tags: tags is List
          ? [
              for (final tag in tags)
                if (tag is String && tag.isNotEmpty) tag,
            ]
          : null,
    );
  }

  /// Sets only what's given, in one request ([customTags] replaces the
  /// channel's tags).
  Future<void> updateChannel({
    String? title,
    int? categoryId,
    List<String>? customTags,
  }) async {
    final response = await this._authed(
      (token) => this._client.patch(
        Uri.parse('$_kApiBase/channels'),
        headers: this._headers(token),
        body: json.encode(<String, Object>{
          'stream_title': ?title,
          'category_id': ?categoryId,
          'custom_tags': ?customTags,
        }),
      ),
    );

    /// 204 is documented; a 200 would be just as much a success
    if (response.statusCode != 204 && response.statusCode != 200) {
      throw this._error('Updating the Kick channel failed', response);
    }
  }

  /// Categories matching [query] - v1 search, v2 by name once v1 is
  /// removed (see the class doc).
  Future<List<StreamCategory>> searchCategories(String query) async {
    final v1 = await this._authed(
      (token) => this._client.get(
        Uri.parse(
          '$_kApiBase/categories',
        ).replace(queryParameters: {'q': query}),
        headers: this._headers(token),
      ),
    );
    if (v1.statusCode == 200) return this._categories(v1);
    if (v1.statusCode != 404 && v1.statusCode != 410) {
      throw this._error('Searching Kick categories failed', v1);
    }

    /// v2 takes 3+ characters
    if (query.trim().length < 3) return const [];
    final v2 = await this._authed(
      (token) => this._client.get(
        Uri.parse(
          '$_kApiV2Base/categories',
        ).replace(queryParameters: {'name': query.trim(), 'limit': '25'}),
        headers: this._headers(token),
      ),
    );
    if (v2.statusCode != 200) {
      throw this._error('Searching Kick categories failed', v2);
    }
    return this._categories(v2);
  }

  List<StreamCategory> _categories(http.Response response) => [
    for (final row in this._data(response)) ?_category(row),
  ];
}

/// Words a [KickStreamInfoService] failure. A 401 here is the answer
/// after the forced refresh; 403 on the token's own channel means the
/// grant lacks the scope - both need a new sign-in.
StreamToolException classifyKickStreamToolError(Object error) {
  if (error is StreamToolException) return error;
  if (error is! KickApiException) {
    return const StreamToolException(StreamToolFailure.failed);
  }
  final detail = streamToolErrorMessage(error.cause);
  final kind = switch (error.statusCode) {
    401 || 403 => StreamToolFailure.signInAgain,
    400 => StreamToolFailure.invalid,
    404 => StreamToolFailure.notFound,
    429 => StreamToolFailure.rateLimited,
    _ => StreamToolFailure.failed,
  };
  return StreamToolException(kind, detail: detail.isEmpty ? null : detail);
}
