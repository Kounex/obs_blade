import '../../models/enums/chat_type.dart';
import '../../stores/views/kick_chat.dart';
import '../../stores/views/twitch_chat.dart';
import '../../types/classes/chat/stream_info.dart';
import '../kick/kick_auth_service.dart';
import '../kick/kick_stream_info_service.dart';
import '../twitch/twitch_auth_service.dart';
import '../twitch/twitch_stream_info_service.dart';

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

  /// Sends only what's given.
  Future<void> save({String? title, StreamCategory? category});

  Future<List<StreamCategory>> searchCategories(String query);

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
    return StreamInfoSnapshot(
      title: info.title,
      category: info.category,
      isLive: isLive,
    );
  }

  @override
  Future<void> save({String? title, StreamCategory? category}) {
    final broadcasterId = this._broadcasterId;
    return this._withToken(
      (token) => this.service.modifyChannelInfo(
        accessToken: token,
        broadcasterId: broadcasterId,
        title: title,
        gameId: category?.id,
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
  Future<void> save({String? title, StreamCategory? category}) => this._guard(
    () => this.service.updateChannel(
      title: title,
      categoryId: category == null ? null : int.tryParse(category.id),
    ),
  );

  @override
  Future<List<StreamCategory>> searchCategories(String query) =>
      this._guard(() => this.service.searchCategories(query));

  @override
  Future<int?> createMarker(String? description) =>
      throw const StreamToolException(StreamToolFailure.failed);
}
