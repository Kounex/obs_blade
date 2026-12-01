import 'dart:convert';
import 'dart:ui' show Locale, PlatformDispatcher;

import '../../models/enums/chat_type.dart';
import '../../stores/views/kick_chat.dart';
import '../../stores/views/twitch_chat.dart';
import '../../stores/views/youtube_chat.dart';
import '../../types/classes/chat/stream_info.dart';
import '../kick/kick_auth_service.dart';
import '../kick/kick_stream_info_service.dart';
import '../twitch/twitch_auth_service.dart';
import '../twitch/twitch_stream_info_service.dart';
import '../youtube/youtube_auth_service.dart';
import '../youtube/youtube_live_broadcast.dart';
import '../youtube/youtube_live_chat_service.dart';

/// Whether the signed-in session can use the stream info sheet.
enum StreamInfoAccess {
  /// Not signed in on this platform
  signedOut,

  /// Signed in with a token from before the stream tools bundle - a new
  /// sign-in asks for it
  missingScope,

  /// The session's sign-in asked for the bundle and the platform left it
  /// out of the grant (Kick: an app registration without the scopes) - a
  /// new sign-in alone won't fix it
  scopeNotGranted,
  ready,
}

/// One platform behind the stream info sheet: the own channel's title,
/// category and (Twitch) markers. Reads the platform store for the
/// session, talks to the platform through its service, and throws
/// [StreamToolException] only.
abstract class StreamInfoBackend {
  ChatType get platform;

  /// The platform's title limit, null when it documents none
  int? get titleMaxLength;

  /// Stream markers (Twitch only - Kick has no marker API)
  bool get supportsMarkers;

  /// How the category is shown and changed: a search (Twitch games, Kick
  /// categories) or a list picked from (YouTube's broad video categories
  /// - [listCategories])
  StreamCategoryInput get categoryInput;

  /// Why [title] (trimmed, non-empty, within [titleMaxLength]) breaks a
  /// platform rule beyond its length; null when it doesn't
  String? titleRuleProblem(String title);

  /// The platform's tag rules; null when the sheet offers no tags
  StreamTagRules? get tagRules;

  /// The content labels the platform has, settable or not (Twitch CCLs);
  /// empty when it has none
  List<StreamContentLabel> get contentLabelOptions;

  /// A "branded content" flag to show and change (Twitch)
  bool get supportsBrandedContent;

  /// A description to show and change (YouTube)
  bool get supportsDescription;

  /// The description's limit in UTF-8 bytes (YouTube: 5000), null when
  /// the platform documents none
  int? get descriptionMaxBytes;

  /// Why [description] (as typed) can't be saved; null when it can
  String? descriptionProblem(String description);

  /// Identity of the signed-in session - an answer that comes back after
  /// it changed (sign-out, another account) is dropped. Null signed out.
  /// Reactive: reads the store's observable auth state.
  String? get sessionKey;

  /// Reactive like [sessionKey].
  StreamInfoAccess get access;

  /// Whether title / category can be read without the stream tools
  /// scopes (Twitch: `GET /channels` needs none; Kick needs
  /// `channel:read`)
  bool get readsWithoutScope;

  Future<StreamInfoSnapshot> load();

  /// Sends only the fields [edit] carries, in one request (YouTube: its
  /// read-before-write round trip).
  Future<void> save(StreamInfoEdit edit);

  Future<List<StreamCategory>> searchCategories(String query);

  /// Every category [categoryInput] `list` offers (YouTube: the
  /// assignable video categories of the device's region)
  Future<List<StreamCategory>> listCategories();

  /// The marker's offset in seconds (null when the answer had none).
  Future<int?> createMarker(String? description);
}

/// Twitch: the signed-in user's own channel (`user.id` is the
/// broadcaster - PATCH and markers only accept the token's own id).
class TwitchStreamInfoBackend implements StreamInfoBackend {
  final TwitchChatStore store;
  final TwitchStreamInfoService service;

  TwitchStreamInfoBackend(this.store, {TwitchStreamInfoService? service})
    : service = service ?? TwitchStreamInfoService();

  @override
  ChatType get platform => ChatType.Twitch;

  @override
  int? get titleMaxLength => kTwitchTitleMaxLength;

  @override
  bool get supportsMarkers => true;

  @override
  StreamCategoryInput get categoryInput => StreamCategoryInput.search;

  @override
  String? titleRuleProblem(String title) => null;

  @override
  StreamTagRules? get tagRules => kTwitchTagRules;

  @override
  List<StreamContentLabel> get contentLabelOptions => kTwitchContentLabels;

  @override
  bool get supportsBrandedContent => true;

  @override
  bool get supportsDescription => false;

  @override
  int? get descriptionMaxBytes => null;

  @override
  String? descriptionProblem(String description) => null;

  @override
  String? get sessionKey => this.store.isLoggedIn ? this.store.user?.id : null;

  @override
  StreamInfoAccess get access {
    if (!this.store.isLoggedIn || this.store.user == null) {
      return StreamInfoAccess.signedOut;
    }
    return this.store.canManageBroadcast
        ? StreamInfoAccess.ready
        : StreamInfoAccess.missingScope;
  }

  @override
  bool get readsWithoutScope => true;

  String get _broadcasterId {
    final id = this.store.user?.id;
    if (id == null) {
      throw const StreamToolException(StreamToolFailure.signInAgain);
    }
    return id;
  }

  /// [call] with the store's token; a 401 refreshes once and retries, a
  /// second 401 is the answer (the grant lacks the scope). Failures come
  /// out as [StreamToolException].
  Future<T> _withToken<T>(Future<T> Function(String token) call) async {
    /// The token endpoint's own failure must not read as a Helix answer
    Future<String> token({bool forceRefresh = false}) async {
      try {
        return await this.store.accessTokenForCall(forceRefresh: forceRefresh);
      } on TwitchAuthException catch (e) {
        throw StreamToolException(
          e.statusCode == 400 || e.statusCode == 401 || e.statusCode == 403
              ? StreamToolFailure.signInAgain
              : StreamToolFailure.failed,
        );
      }
    }

    try {
      try {
        return await call(await token());
      } on TwitchAuthException catch (e) {
        if (e.statusCode != 401) rethrow;
        return await call(await token(forceRefresh: true));
      }
    } catch (e) {
      throw classifyTwitchStreamToolError(e);
    }
  }

  @override
  Future<StreamInfoSnapshot> load() async {
    final broadcasterId = this._broadcasterId;
    final info = await this._withToken(
      (token) => this.service.getChannelInfo(
        accessToken: token,
        broadcasterId: broadcasterId,
      ),
    );

    /// The live state only gates the marker - its failure leaves it
    /// unknown instead of failing the sheet
    bool? isLive;
    try {
      isLive = await this._withToken(
        (token) => this.service.isLive(
          accessToken: token,
          broadcasterId: broadcasterId,
        ),
      );
    } on StreamToolException {
      isLive = null;
    }
    return info.withLive(isLive);
  }

  /// Content labels go out as every settable label with its state - the
  /// edit's set is the labels to have on (Helix adds / removes per
  /// entry; `MatureGame` can't be sent)
  @override
  Future<void> save(StreamInfoEdit edit) {
    final broadcasterId = this._broadcasterId;
    final labels = edit.contentLabels;
    return this._withToken(
      (token) => this.service.modifyChannelInfo(
        accessToken: token,
        broadcasterId: broadcasterId,
        title: edit.title,
        gameId: edit.category?.id,
        tags: edit.tags,
        contentLabels: labels == null
            ? null
            : {
                for (final label in kTwitchContentLabels)
                  if (label.settable) label.id: labels.contains(label.id),
              },
        isBrandedContent: edit.brandedContent,
      ),
    );
  }

  @override
  Future<List<StreamCategory>> searchCategories(String query) =>
      this._withToken(
        (token) =>
            this.service.searchCategories(accessToken: token, query: query),
      );

  @override
  Future<List<StreamCategory>> listCategories() async => const [];

  @override
  Future<int?> createMarker(String? description) {
    final userId = this._broadcasterId;
    return this._withToken(
      (token) => this.service.createStreamMarker(
        accessToken: token,
        userId: userId,
        description: description,
      ),
    );
  }
}

/// Kick: the token's own channel (`GET /channels` without parameters;
/// PATCH edits the token's channel).
class KickStreamInfoBackend implements StreamInfoBackend {
  final KickChatStore store;
  final KickStreamInfoService service;

  KickStreamInfoBackend(this.store, {KickStreamInfoService? service})
    : service =
          service ??
          KickStreamInfoService(
            tokenProvider: ({required forceRefresh}) =>
                store.accessTokenForCall(forceRefresh: forceRefresh),
          );

  @override
  ChatType get platform => ChatType.Kick;

  /// Kick's reference sets only a minimum (1)
  @override
  int? get titleMaxLength => null;

  @override
  bool get supportsMarkers => false;

  @override
  StreamCategoryInput get categoryInput => StreamCategoryInput.search;

  @override
  String? titleRuleProblem(String title) => null;

  @override
  StreamTagRules? get tagRules => kKickTagRules;

  /// Kick's API has no content labels or branded-content flag
  @override
  List<StreamContentLabel> get contentLabelOptions => const [];

  @override
  bool get supportsBrandedContent => false;

  @override
  bool get supportsDescription => false;

  @override
  int? get descriptionMaxBytes => null;

  @override
  String? descriptionProblem(String description) => null;

  @override
  String? get sessionKey =>
      this.store.isSignedInState ? '${this.store.selfUserId}' : null;

  @override
  StreamInfoAccess get access {
    if (!this.store.isSignedInState) return StreamInfoAccess.signedOut;
    if (this.store.canEditStreamInfo) return StreamInfoAccess.ready;
    return this.store.streamInfoScopesNotGranted
        ? StreamInfoAccess.scopeNotGranted
        : StreamInfoAccess.missingScope;
  }

  @override
  bool get readsWithoutScope => false;

  Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on KickAuthException catch (e) {
      /// The token refresh itself failed (a dead one ended the session -
      /// the sheet follows the auth state)
      throw StreamToolException(
        e.statusCode == 400 || e.statusCode == 401 || e.statusCode == 403
            ? StreamToolFailure.signInAgain
            : StreamToolFailure.failed,
      );
    } catch (e) {
      throw classifyKickStreamToolError(e);
    }
  }

  @override
  Future<StreamInfoSnapshot> load() => this._guard(this.service.getOwnChannel);

  @override
  Future<void> save(StreamInfoEdit edit) => this._guard(
    () => this.service.updateChannel(
      title: edit.title,
      categoryId: edit.category == null
          ? null
          : int.tryParse(edit.category!.id),
      customTags: edit.tags,
    ),
  );

  @override
  Future<List<StreamCategory>> searchCategories(String query) =>
      this._guard(() => this.service.searchCategories(query));

  @override
  Future<List<StreamCategory>> listCategories() async => const [];

  @override
  Future<int?> createMarker(String? description) =>
      throw const StreamToolException(StreamToolFailure.failed);
}

/// YouTube's title limit (`snippet.title`: "maximum length of 100
/// characters", videos resource, checked 2026-12-01).
const int kYouTubeTitleMaxLength = 100;

/// `snippet.description`: "maximum length of 5000 bytes and may contain
/// all valid UTF-8 characters except < and >" - bytes, so an emoji or an
/// umlaut takes more than one (videos resource, checked 2026-12-01).
const int kYouTubeDescriptionMaxBytes = 5000;

/// `snippet.tags[]`: "maximum length of 500 characters" for the whole
/// list - see [youTubeTagsLength] (videos resource, checked 2026-12-01).
const int kYouTubeTagsMaxTotal = 500;

/// How YouTube counts [tags] against [kYouTubeTagsMaxTotal]: "the
/// commas between items in a list count toward the limit", and "if a
/// tag contains a space, the API server handles the tag value as though
/// it were wrapped in quotation marks, and the quotation marks count
/// toward the character limit" - `Foo-Baz` is 7, `Foo Baz` 9. Characters
/// are counted as Unicode code points (the docs say characters here,
/// bytes only for the description).
int youTubeTagsLength(List<String> tags) {
  var total = tags.isEmpty ? 0 : tags.length - 1;
  for (final tag in tags) {
    total += tag.runes.length + (tag.contains(' ') ? 2 : 0);
  }
  return total;
}

/// Why [description] breaks `snippet.description`'s rules (5000 UTF-8
/// bytes, no `<` / `>`); null when it doesn't
String? youTubeDescriptionProblem(String description) {
  if (utf8.encode(description).length > kYouTubeDescriptionMaxBytes) {
    return 'YouTube descriptions are up to $kYouTubeDescriptionMaxBytes '
        'bytes (an emoji or accented letter takes 2-4)';
  }
  if (description.contains('<') || description.contains('>')) {
    return 'YouTube descriptions can\'t contain < or >';
  }
  return null;
}

/// YouTube's tags: no count or per-tag limit documented, 500 characters
/// for the list. A comma can't be in a tag - YouTube's count reads it as
/// the line between two.
final StreamTagRules kYouTubeTagRules = StreamTagRules(
  platform: 'YouTube',
  tagRule: (tag) => tag.contains(',')
      ? 'A YouTube tag can\'t contain a comma - add each tag on its own'
      : null,
  listRule: (tags) => youTubeTagsLength(tags) > kYouTubeTagsMaxTotal
      ? 'YouTube takes up to $kYouTubeTagsMaxTotal characters of tags in '
            'all (commas, and quotes around a tag with a space, count)'
      : null,
  maxTotal: kYouTubeTagsMaxTotal,
  totalOf: youTubeTagsLength,
);

/// `regionCode` for `videoCategories.list`: the device's country when it
/// is an ISO 3166-1 alpha-2 code, else US (a numeric region like `419`
/// or none at all)
String youTubeCategoryRegion(Locale locale) {
  final country = locale.countryCode;
  return country != null && RegExp(r'^[A-Za-z]{2}$').hasMatch(country)
      ? country.toUpperCase()
      : 'US';
}

/// `hl` for `videoCategories.list`: the device's language code (YouTube
/// takes `i18nLanguages` codes - `de`, `fr`, ...); null (YouTube's
/// default, English) when it isn't a plain language code
String? youTubeCategoryLanguage(Locale locale) {
  final language = locale.languageCode.toLowerCase();
  return RegExp(r'^[a-z]{2,3}$').hasMatch(language) && language != 'und'
      ? language
      : null;
}

/// YouTube: the stream info of the own channel's current broadcast,
/// edited on its video - `videos.list` reads the whole snippet,
/// `videos.update` writes it back with only the changed fields replaced
/// (YouTube deletes every snippet field a `videos.update` leaves out).
/// Not `liveBroadcasts.update`: it insists on a scheduled start in the
/// future, which a running stream doesn't have. Title, description,
/// tags and the video category (a pick from `videoCategories.list` - the
/// broad categories, not the game); no markers. Costs: load 2 units
/// (`liveBroadcasts.list` + `videos.list`), the category list 1 (once a
/// sheet), save 51 (`videos.list` again right before the write, so an
/// edit made in YouTube Studio since the sheet opened isn't undone, +
/// `videos.update`).
class YouTubeStreamInfoBackend implements StreamInfoBackend {
  final YouTubeChatStore store;
  final YouTubeLiveChatService service;

  /// The device's locale for the category list (test seam)
  final Locale Function() deviceLocale;

  YouTubeStreamInfoBackend(
    this.store, {
    YouTubeLiveChatService? service,
    Locale Function()? deviceLocale,
  }) : service = service ?? YouTubeLiveChatService(),
       deviceLocale =
           deviceLocale ?? (() => PlatformDispatcher.instance.locale);

  /// The video the last [load] found (the broadcast id is its video id)
  String? _videoId;

  @override
  ChatType get platform => ChatType.YouTube;

  @override
  int? get titleMaxLength => kYouTubeTitleMaxLength;

  @override
  bool get supportsMarkers => false;

  @override
  StreamCategoryInput get categoryInput => StreamCategoryInput.list;

  /// "Must not contain < or >" (videos resource, `snippet.title`)
  @override
  String? titleRuleProblem(String title) =>
      title.contains('<') || title.contains('>')
      ? 'YouTube titles can\'t contain < or >'
      : null;

  @override
  StreamTagRules? get tagRules => kYouTubeTagRules;

  @override
  List<StreamContentLabel> get contentLabelOptions => const [];

  @override
  bool get supportsBrandedContent => false;

  @override
  bool get supportsDescription => true;

  @override
  int? get descriptionMaxBytes => kYouTubeDescriptionMaxBytes;

  @override
  String? descriptionProblem(String description) =>
      youTubeDescriptionProblem(description);

  /// The signed-in channel - a Google account without one has no stream
  @override
  String? get sessionKey =>
      this.store.isSignedInState ? this.store.selfChannelId : null;

  @override
  StreamInfoAccess get access => this.sessionKey != null && this.store.canWrite
      ? StreamInfoAccess.ready
      : StreamInfoAccess.signedOut;

  @override
  bool get readsWithoutScope => false;

  /// [call] with the store's token; a 401 expires it, refreshes once and
  /// asks again (a dead grant ends the session in the store). Failures
  /// come out as [StreamToolException].
  Future<T> _withToken<T>(Future<T> Function(String token) call) async {
    try {
      final token = await this.store.accessTokenForCall();
      try {
        return await call(token);
      } on YouTubeForbiddenException catch (e) {
        if (e.statusCode != 401) rethrow;
        return await call(await this.store.accessTokenForCall(rejected: e));
      }
    } catch (e) {
      /// The session ended while the call was out (a dead grant found by
      /// this refresh or the chat's own) - what's left is a sign-in
      if (this.sessionKey == null) {
        throw const StreamToolException(StreamToolFailure.signInAgain);
      }
      throw classifyYouTubeStreamToolError(e);
    }
  }

  /// The category id as a [StreamCategory] - its name comes from the
  /// category list (the panel looks it up), `Category <id>` until then
  static StreamCategory? _category(Object? id) => id is String && id.isNotEmpty
      ? StreamCategory(id: id, name: 'Category $id')
      : null;

  @override
  Future<StreamInfoSnapshot> load() async {
    this._videoId = null;
    final broadcasts = await this._withToken(
      (token) => this.service.listActiveBroadcasts(accessToken: token),
    );
    final broadcast = pickOwnEditableBroadcast(broadcasts);
    if (broadcast == null) {
      throw const StreamToolException(StreamToolFailure.notLive);
    }
    final snippet = await this._withToken(
      (token) => this.service.getVideoSnippet(broadcast.id, accessToken: token),
    );
    if (snippet == null) {
      throw const StreamToolException(StreamToolFailure.notFound);
    }
    this._videoId = broadcast.id;
    final title = snippet['title'];
    final description = snippet['description'];
    final tags = snippet['tags'];
    return StreamInfoSnapshot(
      title: title is String ? title : '',
      isLive: broadcast.lifeCycleStatus == 'live',

      /// The owner's snippet leaves `tags` out when there are none - the
      /// whole snippet is here, so a missing key is "no tags", not unknown
      tags: tags is List
          ? List.unmodifiable(tags.whereType<String>())
          : const [],
      description: description is String ? description : '',
      category: _category(snippet['categoryId']),
    );
  }

  /// Re-reads the snippet and replaces only the fields [edit] carries;
  /// every other one goes back as read. Tags go out as the full list -
  /// `[]` when the user removed them all (an explicit empty list rather
  /// than a missing key, which YouTube would read as "delete" too).
  @override
  Future<void> save(StreamInfoEdit edit) async {
    final changes = <String, Object>{
      'title': ?edit.title,
      'description': ?edit.description,
      'tags': ?edit.tags,
      'categoryId': ?edit.category?.id,
    };
    if (changes.isEmpty) return;
    final videoId = this._videoId;
    if (videoId == null) {
      throw const StreamToolException(StreamToolFailure.notFound);
    }
    final snippet = await this._withToken(
      (token) => this.service.getVideoSnippet(videoId, accessToken: token),
    );
    if (snippet == null) {
      throw const StreamToolException(StreamToolFailure.notFound);
    }
    snippet.addAll(changes);
    await this._withToken(
      (token) =>
          this.service.updateVideoSnippet(videoId, snippet, accessToken: token),
    );
  }

  @override
  Future<List<StreamCategory>> searchCategories(String query) async => const [];

  /// The device region's assignable categories, named in the device's
  /// language. A region / language YouTube refuses (400) or one without
  /// categories asks once more for the US list in YouTube's default
  /// language (English).
  @override
  Future<List<StreamCategory>> listCategories() async {
    final locale = this.deviceLocale();
    final region = youTubeCategoryRegion(locale);
    final hl = youTubeCategoryLanguage(locale);
    final isFallback = region == 'US' && hl == null;
    Future<List<StreamCategory>> ask(String region, String? hl) =>
        this._withToken(
          (token) => this.service.listVideoCategories(
            accessToken: token,
            regionCode: region,
            hl: hl,
          ),
        );
    try {
      final categories = await ask(region, hl);
      if (categories.isNotEmpty || isFallback) return categories;
    } on StreamToolException catch (e) {
      if (e.kind != StreamToolFailure.invalid || isFallback) rethrow;
    }
    return ask('US', null);
  }

  @override
  Future<int?> createMarker(String? description) =>
      throw const StreamToolException(StreamToolFailure.failed);
}

/// A YouTube failure → what the sheet tells the user. The token
/// refresh's own failure is a new sign-in when Google answered 400 / 401
/// / 403 (dead grant), else a connection problem.
StreamToolException classifyYouTubeStreamToolError(Object error) {
  if (error is StreamToolException) return error;
  if (error is YouTubeAuthException) {
    final status = error.statusCode;
    return StreamToolException(
      status == 400 || status == 401 || status == 403
          ? StreamToolFailure.signInAgain
          : StreamToolFailure.failed,
    );
  }
  if (error is YouTubeQuotaExceededException) {
    return const StreamToolException(StreamToolFailure.quotaExceeded);
  }
  if (error is YouTubeRateLimitedException) {
    return const StreamToolException(StreamToolFailure.rateLimited);
  }

  /// "Not enabled to stream live video" - the channel can't be live
  if (error is YouTubeLiveStreamingNotEnabledException) {
    return const StreamToolException(StreamToolFailure.notLive);
  }

  /// 401 again after the refresh, 403 `forbidden` / a missing scope
  if (error is YouTubeForbiddenException) {
    return const StreamToolException(StreamToolFailure.signInAgain);
  }
  if (error is YouTubeApiException) {
    if (error.statusCode == 400) {
      final detail = youTubeErrorMessage(error.cause);
      return StreamToolException(
        StreamToolFailure.invalid,
        detail: detail.isEmpty ? null : detail,
      );
    }
    if (error.statusCode == 404) {
      return const StreamToolException(StreamToolFailure.notFound);
    }
  }
  return const StreamToolException(StreamToolFailure.failed);
}

/// Google's `error.message` from an error body; empty when there's none.
String youTubeErrorMessage(Object? body) {
  if (body is! String || body.isEmpty) return '';
  try {
    final decoded = json.decode(body);
    final error = decoded is Map ? decoded['error'] : null;
    final message = error is Map ? error['message'] : null;
    return message is String ? message : '';
  } catch (_) {
    return '';
  }
}
