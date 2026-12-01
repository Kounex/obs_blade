import 'dart:convert';

import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:obs_blade/types/classes/chat/stream_info.dart';
import 'package:obs_blade/types/classes/youtube/youtube_chat_message.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/utils/youtube/youtube_auth_service.dart';
import 'package:obs_blade/utils/youtube/youtube_live_broadcast.dart';
import 'package:obs_blade/utils/youtube/youtube_live_chat_stream.dart';
import 'package:obs_blade/utils/renewing_http_client.dart';
import 'package:obs_blade/utils/youtube/youtube_quota_meter.dart';

const String _kApiBase = 'https://www.googleapis.com/youtube/v3';

/// One page of a `liveChatMessages.list` response.
/// One `liveChatModerator` resource: [id] is what removal takes.
class YouTubeChatModerator {
  final String id;
  final String channelId;
  final String? displayName;

  const YouTubeChatModerator({
    required this.id,
    required this.channelId,
    this.displayName,
  });

  static YouTubeChatModerator? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final details = (json['snippet'] as Map?)?['moderatorDetails'] as Map?;
    final channelId = details?['channelId'];
    if (id is! String || channelId is! String) return null;
    return YouTubeChatModerator(
      id: id,
      channelId: channelId,
      displayName: details?['displayName'] as String?,
    );
  }
}

class YouTubeLiveChatPage {
  final List<YouTubeChatMessage> messages;
  final String? nextPageToken;

  /// Server-mandated delay before the next poll — polling faster triggers
  /// `rateLimitExceeded`.
  final int pollingIntervalMillis;

  /// Set when the broadcast went offline (stream-end signal).
  final DateTime? offlineAt;

  /// The currently active poll (full liveChatMessage resource), if any.
  final YouTubeChatMessage? activePollItem;

  const YouTubeLiveChatPage({
    required this.messages,
    required this.pollingIntervalMillis,
    this.nextPageToken,
    this.offlineAt,
    this.activePollItem,
  });
}

/// Result of a `videos.list?part=liveStreamingDetails` lookup — both
/// fields ride the same 1-quota-unit call. [concurrentViewers] is a
/// point-in-time snapshot taken when the chat connects; nothing re-polls
/// it afterward (kept intentionally simple — see [YouTubeLiveChatService
/// .resolveLiveStreamingDetails]).
class YouTubeLiveStreamingDetails {
  final String? liveChatId;
  final int? concurrentViewers;

  /// When the broadcast really started (`actualStartTime`) - null before
  /// it went live
  final DateTime? actualStartTime;

  /// The broadcasting channel (`snippet.channelId`) - its member emojis
  /// are the ones usable in this chat
  final String? channelId;

  const YouTubeLiveStreamingDetails({
    this.liveChatId,
    this.concurrentViewers,
    this.actualStartTime,
    this.channelId,
  });
}

/// Public channel facts for the user card (`channels.list?part=snippet`,
/// 1 quota unit) — a plain API-key read, no sign-in required.
class YouTubeChannelInfo {
  final String? title;
  final String? thumbnailUrl;
  final DateTime? publishedAt;

  const YouTubeChannelInfo({this.title, this.thumbnailUrl, this.publishedAt});
}

/// Failure of a YouTube Data API call the UI can surface via [message].
class YouTubeApiException implements Exception {
  final String message;
  final Object? cause;
  final int? statusCode;

  /// Google's `errors[0].reason` (`quotaExceeded`,
  /// `insufficientLivePermissions`, ...), when the body had one
  final String? reason;

  const YouTubeApiException(
    this.message, {
    this.cause,
    this.statusCode,
    this.reason,
  });

  @override
  String toString() =>
      'YouTubeApiException: $message${this.cause != null ? ' (${this.cause})' : ''}';
}

/// Project quota is exhausted (`quotaExceeded` / `dailyLimitExceeded`) —
/// polling must stop until the midnight-PT reset.
class YouTubeQuotaExceededException extends YouTubeApiException {
  const YouTubeQuotaExceededException(
    super.message, {
    super.cause,
    super.statusCode,
    super.reason,
  });
}

/// Transient throttling — the poll loop should back off briefly and retry
/// instead of stopping until the midnight-PT quota reset:
/// `userRateLimitExceeded`, and `rateLimitExceeded`, which on
/// `liveChatMessages.list` means "sent too quickly after the previous
/// request" (Google's errors table for that method), not a used-up quota.
class YouTubeRateLimitedException extends YouTubeApiException {
  const YouTubeRateLimitedException(
    super.message, {
    super.cause,
    super.statusCode,
    super.reason,
  });
}

/// 401/403 that isn't quota — missing credentials, insufficient
/// permission (e.g. a mod action without being a mod), or a dead token.
class YouTubeForbiddenException extends YouTubeApiException {
  const YouTubeForbiddenException(
    super.message, {
    super.cause,
    super.statusCode,
    super.reason,
  });
}

/// `liveBroadcasts.list` 403 `liveStreamingNotEnabled`: "The user that
/// authorized the request is not enabled to stream live video on
/// YouTube" - the channel can't be live (a viewer / mod who never
/// streamed, or live streaming not turned on yet in YouTube Studio).
class YouTubeLiveStreamingNotEnabledException
    extends YouTubeForbiddenException {
  const YouTubeLiveStreamingNotEnabledException(
    super.message, {
    super.cause,
    super.statusCode,
    super.reason,
  });
}

/// The live chat has ended (`liveChatEnded`) — stop polling, no retry.
class YouTubeChatEndedException extends YouTubeApiException {
  const YouTubeChatEndedException(
    super.message, {
    super.cause,
    super.statusCode,
    super.reason,
  });
}

/// Hand-rolled YouTube Data API live-chat REST service — same idiom as
/// `lib/utils/twitch/` ([client] is injectable, no real HTTP in tests).
///
/// Reads accept either an API key (`key` query param) or an OAuth bearer
/// token; writes (insert/delete/ban) require the bearer token.
class YouTubeLiveChatService {
  final http.Client _client;
  final YouTubeLiveChatStreamer _streamer;

  YouTubeLiveChatService({
    http.Client? client,
    YouTubeLiveChatStreamer? streamer,
  }) : _client = client ?? YouTubeMeteredClient(RenewingHttpClient()),
       _streamer = streamer ?? const YouTubeLiveChatStreamer();

  /// API key resolution: the user's own key ([SettingsKeys.YouTubeApiKey])
  /// wins over the app-owned [kYouTubeApiKey] constant.
  static String resolveApiKey() {
    if (Hive.isBoxOpen(HiveKeys.Settings.name)) {
      final value = Hive.box(
        HiveKeys.Settings.name,
      ).get(SettingsKeys.YouTubeApiKey.name);
      if (value is String && value.isNotEmpty) return value;
    }
    return kYouTubeApiKey;
  }

  Uri _uri(String path, Map<String, String> query, {String? apiKey}) =>
      Uri.parse('$_kApiBase/$path').replace(
        queryParameters: {
          ...query,
          if (apiKey != null && apiKey.isNotEmpty) 'key': apiKey,
        },
      );

  Map<String, String> _headers({String? accessToken, bool jsonBody = false}) =>
      {
        if (accessToken != null && accessToken.isNotEmpty)
          'Authorization': 'Bearer $accessToken',
        if (jsonBody) 'Content-Type': 'application/json',
      };

  /// `liveChatMessages.list` — one poll page. [pageToken] resumes where
  /// the last poll left off; honor [YouTubeLiveChatPage.pollingIntervalMillis]
  /// before calling again.
  Future<YouTubeLiveChatPage> listMessages(
    String liveChatId,
    String? pageToken, {
    String? apiKey,
    String? accessToken,
  }) async {
    final response = await this._client.get(
      this._uri('liveChat/messages', {
        'liveChatId': liveChatId,
        'part': 'id,snippet,authorDetails',
        'pageToken': ?pageToken,
      }, apiKey: apiKey),
      headers: this._headers(accessToken: accessToken),
    );
    if (response.statusCode != 200) {
      throw YouTubeLiveChatService._errorFor(response, 'Listing chat');
    }
    final body = json.decode(response.body) as Map<String, dynamic>;
    return YouTubeLiveChatPage(
      messages: ((body['items'] as List?) ?? const [])
          .map(
            (item) => YouTubeChatMessage.fromJson(item as Map<String, Object?>),
          )
          .toList(),
      nextPageToken: body['nextPageToken'] as String?,
      pollingIntervalMillis:
          (body['pollingIntervalMillis'] as num?)?.toInt() ?? 5000,
      offlineAt: body['offlineAt'] != null
          ? DateTime.parse(body['offlineAt'] as String)
          : null,
      activePollItem: body['activePollItem'] != null
          ? YouTubeChatMessage.fromJson(
              body['activePollItem'] as Map<String, Object?>,
            )
          : null,
    );
  }

  /// `liveChatMessages.streamList` — one server-streamed call: pages as
  /// they arrive, after [pageToken] (null: recent history first), until
  /// the server closes it. 5 units per call however long it stays open
  /// ([YouTubeLiveChatStreamer.stream] has the errors and [onOpen]).
  Stream<YouTubeLiveChatPage> streamMessages(
    String liveChatId,
    String? pageToken, {
    String? apiKey,
    String? accessToken,
    void Function()? onOpen,
  }) => this._streamer.stream(
    liveChatId,
    pageToken,
    apiKey: apiKey,
    accessToken: accessToken,
    onOpen: onOpen,
  );

  /// `liveChatMessages.insert` — sends a text message as the
  /// authenticated user (requires the `youtube` scope).
  Future<YouTubeChatMessage> insert({
    required String accessToken,
    required String liveChatId,
    required String message,
  }) async {
    final response = await this._client.post(
      this._uri('liveChat/messages', {'part': 'snippet'}),
      headers: this._headers(accessToken: accessToken, jsonBody: true),
      body: json.encode({
        'snippet': {
          'liveChatId': liveChatId,
          'type': 'textMessageEvent',
          'textMessageDetails': {'messageText': message},
        },
      }),
    );
    if (response.statusCode != 200) {
      throw YouTubeLiveChatService._errorFor(response, 'Sending chat message');
    }
    return YouTubeChatMessage.fromJson(
      json.decode(response.body) as Map<String, Object?>,
    );
  }

  /// `liveChatMessages.delete` — 204 on success. Only the channel owner
  /// or a moderator can delete (403 surfaces as [YouTubeForbiddenException]).
  Future<void> delete({
    required String accessToken,
    required String messageId,
  }) async {
    final response = await this._client.delete(
      this._uri('liveChat/messages', {'id': messageId}),
      headers: this._headers(accessToken: accessToken),
    );
    if (response.statusCode != 204) {
      throw YouTubeLiveChatService._errorFor(response, 'Deleting chat message');
    }
  }

  /// `liveChatBans.insert` — permanent when [durationSeconds] is null,
  /// temporary (timeout) otherwise. Returns the ban resource id
  /// (`liveChatBans.delete` needs it to lift the ban), null if absent.
  Future<String?> ban({
    required String accessToken,
    required String liveChatId,
    required String channelId,
    int? durationSeconds,
  }) async {
    final response = await this._client.post(
      this._uri('liveChat/bans', {'part': 'snippet'}),
      headers: this._headers(accessToken: accessToken, jsonBody: true),
      body: json.encode({
        'snippet': {
          'liveChatId': liveChatId,
          'type': durationSeconds != null ? 'temporary' : 'permanent',
          'banDurationSeconds': ?durationSeconds,
          'bannedUserDetails': {'channelId': channelId},
        },
      }),
    );
    if (response.statusCode != 200) {
      throw YouTubeLiveChatService._errorFor(response, 'Banning user');
    }
    try {
      return (json.decode(response.body) as Map<String, dynamic>)['id']
          as String?;
    } catch (_) {
      return null;
    }
  }

  /// `liveChatBans.delete` — [banId] is the id of the ban resource
  /// (not the channel id).
  Future<void> unban({
    required String accessToken,
    required String banId,
  }) async {
    final response = await this._client.delete(
      this._uri('liveChat/bans', {'id': banId}),
      headers: this._headers(accessToken: accessToken),
    );
    if (response.statusCode != 204) {
      throw YouTubeLiveChatService._errorFor(response, 'Unbanning user');
    }
  }

  /// `liveChatMessages.insert` with a `pollEvent` — [options] must hold
  /// 2–4 entries. Fails with `preconditionCheckFailed` while another poll
  /// is active. Returns the poll message (its id closes it).
  Future<YouTubeChatMessage> createPoll({
    required String accessToken,
    required String liveChatId,
    required String question,
    required List<String> options,
  }) async {
    final response = await this._client.post(
      this._uri('liveChat/messages', {'part': 'snippet'}),
      headers: this._headers(accessToken: accessToken, jsonBody: true),
      body: json.encode({
        'snippet': {
          'liveChatId': liveChatId,
          'type': 'pollEvent',
          'pollDetails': {
            'metadata': {
              'questionText': question,
              'options': [
                for (final option in options) {'optionText': option},
              ],
            },
          },
        },
      }),
    );
    if (response.statusCode != 200) {
      throw YouTubeLiveChatService._errorFor(response, 'Starting the poll');
    }
    return YouTubeChatMessage.fromJson(
      json.decode(response.body) as Map<String, Object?>,
    );
  }

  /// `liveChatMessages.transition?status=closed` — ends the active poll
  /// [pollMessageId].
  Future<void> closePoll({
    required String accessToken,
    required String pollMessageId,
  }) async {
    final response = await this._client.post(
      this._uri('liveChat/messages/transition', {
        'id': pollMessageId,
        'status': 'closed',
        'part': 'snippet',
      }),
      headers: this._headers(accessToken: accessToken),
    );
    if (response.statusCode != 200) {
      throw YouTubeLiveChatService._errorFor(response, 'Ending the poll');
    }
  }

  /// `liveChatModerators.list` — owner-only. All pages (50 per page).
  Future<List<YouTubeChatModerator>> listModerators({
    required String accessToken,
    required String liveChatId,
  }) async {
    final moderators = <YouTubeChatModerator>[];
    String? pageToken;
    do {
      final response = await this._client.get(
        this._uri('liveChat/moderators', {
          'liveChatId': liveChatId,
          'part': 'snippet',
          'maxResults': '50',
          'pageToken': ?pageToken,
        }),
        headers: this._headers(accessToken: accessToken),
      );
      if (response.statusCode != 200) {
        throw YouTubeLiveChatService._errorFor(response, 'Listing moderators');
      }
      final body = json.decode(response.body) as Map<String, dynamic>;
      for (final item in (body['items'] as List? ?? const [])) {
        final moderator = YouTubeChatModerator.fromJson(item);
        if (moderator != null) moderators.add(moderator);
      }
      pageToken = body['nextPageToken'] as String?;
    } while (pageToken != null && moderators.length < 500);
    return moderators;
  }

  /// `liveChatModerators.insert` — owner-only.
  Future<YouTubeChatModerator?> addModerator({
    required String accessToken,
    required String liveChatId,
    required String channelId,
  }) async {
    final response = await this._client.post(
      this._uri('liveChat/moderators', {'part': 'snippet'}),
      headers: this._headers(accessToken: accessToken, jsonBody: true),
      body: json.encode({
        'snippet': {
          'liveChatId': liveChatId,
          'moderatorDetails': {'channelId': channelId},
        },
      }),
    );
    if (response.statusCode != 200) {
      throw YouTubeLiveChatService._errorFor(response, 'Adding the moderator');
    }
    return YouTubeChatModerator.fromJson(json.decode(response.body));
  }

  /// `liveChatModerators.delete` — owner-only; [moderatorId] is the
  /// moderator resource id.
  Future<void> removeModerator({
    required String accessToken,
    required String moderatorId,
  }) async {
    final response = await this._client.delete(
      this._uri('liveChat/moderators', {'id': moderatorId}),
      headers: this._headers(accessToken: accessToken),
    );
    if (response.statusCode != 204) {
      throw YouTubeLiveChatService._errorFor(
        response,
        'Removing the moderator',
      );
    }
  }

  /// `liveBroadcasts.list` — the signed-in channel's broadcasts that are
  /// on air (1 quota unit, OAuth only; scope `youtube` covers it). How
  /// the "You" entry finds its live stream, instead of the `/live` page.
  ///
  /// `broadcastStatus=active` rather than `mine=true`: the filters are
  /// exclusive ("specify exactly one"), both cover the authorized
  /// channel (Google's own ListBroadcasts sample filters by status
  /// alone), and `mine` lists every broadcast the channel ever had in an
  /// undocumented order, 50 a page at most - a live one could sit on a
  /// later page. `broadcastType=all` adds persistent ("Stream now")
  /// broadcasts to the default `event`. Pick with [pickOwnLiveBroadcast].
  /// A Brand Account: the token belongs to the channel picked at
  /// sign-in, so this lists that channel's broadcasts.
  ///
  /// Errors: [YouTubeLiveStreamingNotEnabledException] (403
  /// `liveStreamingNotEnabled`), [YouTubeForbiddenException] (401 token
  /// rejected; 403 `insufficientLivePermissions` / a missing scope),
  /// [YouTubeQuotaExceededException], [YouTubeRateLimitedException].
  Future<List<YouTubeLiveBroadcast>> listActiveBroadcasts({
    required String accessToken,
  }) async {
    final response = await this._client.get(
      this._uri('liveBroadcasts', {
        'part': 'id,snippet,status',
        'broadcastStatus': 'active',
        'broadcastType': 'all',
        'maxResults': '50',
      }),
      headers: this._headers(accessToken: accessToken),
    );
    if (response.statusCode != 200) {
      throw YouTubeLiveChatService._errorFor(
        response,
        'Checking your live broadcasts',
      );
    }
    final body = json.decode(response.body);
    final items = body is Map ? body['items'] : null;
    if (items is! List) return const [];
    return [for (final item in items) ?YouTubeLiveBroadcast.fromJson(item)];
  }

  /// `videos.list?part=snippet` with the owner's token (1 unit): the
  /// video's whole snippet as YouTube sent it, for [updateVideoSnippet]'s
  /// round trip - the owner gets `tags`, `categoryId`, `defaultLanguage`
  /// and the description, everything `videos.update` would otherwise
  /// delete. No `hl`, so `title` / `description` are the default
  /// language's. Null when the video isn't there (deleted, not the
  /// token's channel's private video).
  Future<Map<String, dynamic>?> getVideoSnippet(
    String videoId, {
    required String accessToken,
  }) async {
    final response = await this._client.get(
      this._uri('videos', {'part': 'snippet', 'id': videoId}),
      headers: this._headers(accessToken: accessToken),
    );
    if (response.statusCode != 200) {
      throw YouTubeLiveChatService._errorFor(response, 'Reading the video');
    }
    final body = json.decode(response.body);
    final items = body is Map ? body['items'] : null;
    if (items is! List || items.isEmpty) return null;
    final item = items.first;
    final snippet = item is Map ? item['snippet'] : null;
    return snippet is Map ? Map<String, dynamic>.from(snippet) : null;
  }

  /// `channels.list?forHandle=` (1 unit): the channel id behind an
  /// @handle (with or without the `@`), for an @mention in chat. Signed in
  /// ([accessToken]) or with an [apiKey]. Null when YouTube has no channel
  /// with that handle.
  Future<String?> channelIdForHandle(
    String handle, {
    String? accessToken,
    String? apiKey,
  }) async {
    final response = await this._client.get(
      this._uri('channels', {
        'part': 'id',
        'forHandle': handle.startsWith('@') ? handle : '@$handle',
      }, apiKey: accessToken == null ? apiKey : null),
      headers: this._headers(accessToken: accessToken),
    );
    if (response.statusCode != 200) {
      throw YouTubeLiveChatService._errorFor(
        response,
        'Looking up the channel',
      );
    }
    final body = json.decode(response.body);
    final items = body is Map ? body['items'] : null;
    if (items is! List || items.isEmpty) return null;
    final item = items.first;
    final id = item is Map ? item['id'] : null;
    return id is String && id.isNotEmpty ? id : null;
  }

  /// `videos.update?part=snippet` (50 units, `youtube` scope): writes
  /// [snippet] to [videoId]. YouTube deletes every mutable snippet
  /// property the body leaves out ("the property's existing value will be
  /// deleted"), so [snippet] must be the whole one [getVideoSnippet]
  /// read, changed only where meant - read-only fields in it
  /// (`publishedAt`, `thumbnails`, `localized`, ...) are ignored, as in
  /// Google's own update_video sample, which sends the read snippet back.
  /// `snippet.title` and `snippet.categoryId` are required.
  ///
  /// Errors: 400 `invalidTitle` / `invalidDescription` / `invalidTags` /
  /// `invalidCategoryId` / `invalidVideoMetadata`, 403 `forbidden`, 404
  /// `videoNotFound`, quota / rate limits as typed exceptions.
  Future<void> updateVideoSnippet(
    String videoId,
    Map<String, dynamic> snippet, {
    required String accessToken,
  }) async {
    final response = await this._client.put(
      this._uri('videos', {'part': 'snippet'}),
      headers: this._headers(accessToken: accessToken, jsonBody: true),
      body: json.encode({'id': videoId, 'snippet': snippet}),
    );
    if (response.statusCode != 200) {
      throw YouTubeLiveChatService._errorFor(
        response,
        'Saving the stream info',
      );
    }
  }

  /// `videoCategories.list?part=snippet&regionCode=..&hl=..` (1 unit):
  /// the categories a video in [regionCode] (ISO 3166-1 alpha-2) can be
  /// filed under, named in [hl] (an `i18nLanguages` code; YouTube's
  /// default `en_US` when null). Only `snippet.assignable == true` ones -
  /// the others can't be set ("Indicates whether videos can be
  /// associated with the category", videoCategory resource, checked
  /// 2026-12-01); entries without an id or title are skipped. The list
  /// isn't paged in practice (one region has ~30); `nextPageToken` isn't
  /// followed (the method documents no `pageToken` parameter).
  Future<List<StreamCategory>> listVideoCategories({
    required String accessToken,
    required String regionCode,
    String? hl,
  }) async {
    final response = await this._client.get(
      this._uri('videoCategories', {
        'part': 'snippet',
        'regionCode': regionCode,
        'hl': ?hl,
      }),
      headers: this._headers(accessToken: accessToken),
    );
    if (response.statusCode != 200) {
      throw YouTubeLiveChatService._errorFor(
        response,
        'Listing video categories',
      );
    }
    final body = json.decode(response.body);
    final items = body is Map ? body['items'] : null;
    if (items is! List) return const [];
    return [
      for (final item in items)
        if (item case {
          'id': final String id,
          'snippet': {'title': final String title, 'assignable': true},
        })
          if (id.isNotEmpty && title.isNotEmpty)
            StreamCategory(id: id, name: title),
    ];
  }

  /// `videos.list?part=liveStreamingDetails` — resolves a video id's
  /// `activeLiveChatId` and `concurrentViewers` (1 quota unit total,
  /// both fields ride the same call). Empty details = not live / no
  /// active chat (both fields null).
  Future<YouTubeLiveStreamingDetails> resolveLiveStreamingDetails(
    String videoId, {
    String? apiKey,
    String? accessToken,
  }) async {
    final response = await this._client.get(
      this._uri('videos', {
        /// videos.list costs 1 unit whatever the parts
        'part': 'snippet,liveStreamingDetails',
        'id': videoId,
      }, apiKey: apiKey),
      headers: this._headers(accessToken: accessToken),
    );
    if (response.statusCode != 200) {
      throw YouTubeLiveChatService._errorFor(response, 'Resolving live chat');
    }
    final body = json.decode(response.body) as Map<String, dynamic>;
    final items = body['items'];
    if (items is! List || items.isEmpty) {
      return const YouTubeLiveStreamingDetails();
    }
    final item = items.first as Map<String, dynamic>;
    final channelId = (item['snippet'] as Map?)?['channelId'] as String?;
    final details = item['liveStreamingDetails'];
    if (details is! Map<String, dynamic>) {
      return const YouTubeLiveStreamingDetails();
    }

    /// `concurrentViewers` is a YouTube `uint64`, serialized as a JSON
    /// string (same reason `id`/`activeLiveChatId` are strings) — parse
    /// defensively in case it ever arrives as a raw number instead.
    final rawViewers = details['concurrentViewers'];
    return YouTubeLiveStreamingDetails(
      liveChatId: details['activeLiveChatId'] as String?,
      concurrentViewers: rawViewers == null
          ? null
          : int.tryParse(rawViewers.toString()),
      actualStartTime: DateTime.tryParse(
        '${details['actualStartTime'] ?? ''}',
      )?.toUtc(),
      channelId: channelId,
    );
  }

  /// Back-compat convenience over [resolveLiveStreamingDetails] for
  /// callers that only need the chat id.
  Future<String?> getActiveLiveChatId(
    String videoId, {
    String? apiKey,
    String? accessToken,
  }) async => (await this.resolveLiveStreamingDetails(
    videoId,
    apiKey: apiKey,
    accessToken: accessToken,
  )).liveChatId;

  /// `channels.list?part=snippet` — public channel facts for the user
  /// card (1 quota unit; a plain API-key read, no bearer token needed).
  /// Null when the channel id doesn't resolve to anything.
  Future<YouTubeChannelInfo?> fetchChannel(
    String channelId, {
    String? apiKey,
  }) async {
    final response = await this._client.get(
      this._uri('channels', {
        'part': 'snippet',
        'id': channelId,
      }, apiKey: apiKey),
    );
    if (response.statusCode != 200) {
      throw YouTubeLiveChatService._errorFor(response, 'Fetching the channel');
    }
    final body = json.decode(response.body) as Map<String, dynamic>;
    final items = body['items'];
    if (items is! List || items.isEmpty) return null;
    final snippet = (items.first as Map<String, dynamic>)['snippet'];
    if (snippet is! Map<String, dynamic>) return null;
    final publishedAt = snippet['publishedAt'] as String?;
    final thumbnails = snippet['thumbnails'];
    String? thumbnailUrl;
    if (thumbnails is Map<String, dynamic>) {
      final medium = thumbnails['medium'] ?? thumbnails['default'];
      if (medium is Map<String, dynamic>) {
        thumbnailUrl = medium['url'] as String?;
      }
    }
    return YouTubeChannelInfo(
      title: snippet['title'] as String?,
      thumbnailUrl: thumbnailUrl,
      publishedAt: publishedAt == null ? null : DateTime.parse(publishedAt),
    );
  }

  /// [_errorFor] for the other Data API services (channel search).
  static YouTubeApiException errorFor(http.Response response, String action) =>
      _errorFor(response, action);

  /// Maps a failing response to a typed error. YouTube error bodies look
  /// like `{error: {code, message, errors: [{reason, ...}]}}`.
  static YouTubeApiException _errorFor(http.Response response, String action) {
    String? reason;
    String? apiMessage;
    try {
      final error =
          (json.decode(response.body) as Map<String, dynamic>)['error'];
      if (error is Map<String, dynamic>) {
        apiMessage = error['message'] as String?;
        final errors = error['errors'];
        if (errors is List && errors.isNotEmpty) {
          reason = (errors.first as Map<String, dynamic>)['reason'] as String?;
        }
      }
    } catch (_) {
      // non-JSON body
    }

    final message =
        '$action failed (${response.statusCode}${apiMessage != null ? ': $apiMessage' : ''})';

    if (reason == 'liveChatEnded') {
      return YouTubeChatEndedException(
        message,
        cause: response.body,
        statusCode: response.statusCode,
        reason: reason,
      );
    }

    /// Transient throttling — the poll loop should back off briefly and
    /// retry, not treat it as project-quota exhaustion.
    if (reason == 'userRateLimitExceeded' || reason == 'rateLimitExceeded') {
      return YouTubeRateLimitedException(
        message,
        cause: response.body,
        statusCode: response.statusCode,
        reason: reason,
      );
    }
    if (reason == 'quotaExceeded' || reason == 'dailyLimitExceeded') {
      return YouTubeQuotaExceededException(
        message,
        cause: response.body,
        statusCode: response.statusCode,
        reason: reason,
      );
    }
    if (reason == 'liveStreamingNotEnabled') {
      return YouTubeLiveStreamingNotEnabledException(
        message,
        cause: response.body,
        statusCode: response.statusCode,
        reason: reason,
      );
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      return YouTubeForbiddenException(
        message,
        cause: response.body,
        statusCode: response.statusCode,
        reason: reason,
      );
    }
    return YouTubeApiException(
      message,
      cause: response.body,
      statusCode: response.statusCode,
      reason: reason,
    );
  }
}
