import '../../stores/views/twitch_chat.dart';
import '../../types/classes/twitch/eventsub/channel_raid_event.dart';
import '../../types/classes/twitch/twitch_channel_search_result.dart';
import '../twitch/twitch_auth_service.dart';
import '../twitch/twitch_channel_service.dart';
import '../twitch/twitch_raid_service.dart';

/// What the raid controller needs from Twitch: the signed-in session,
/// the channel search, start / cancel and the outgoing `channel.raid`
/// events. Every failure comes out as [TwitchRaidException].
abstract class TwitchRaidBackend {
  /// The signed-in user's id (the raiding broadcaster), null signed out.
  /// Reactive: reads the store's observable user. Not `isLoggedIn`: a
  /// device-flow re-sign-in leaves `loggedIn` for a while with the
  /// session still stored - a pending raid must not reset on that.
  String? get sessionKey;

  /// Whether the token carries `channel:manage:raids` (a plain read of
  /// the stored grant, like the store's scope getters).
  bool get canRaid;

  /// The user's own raids as they go out (`channel.raid`).
  Stream<ChannelRaidEvent> get outgoingRaids;

  Future<List<TwitchChannelSearchResult>> searchChannels(String query);

  /// Twitch's `created_at` (null when the answer had none).
  Future<DateTime?> startRaid(String toBroadcasterId);

  Future<void> cancelRaid();
}

/// The live [TwitchRaidBackend]: the [TwitchChatStore]'s session and
/// refreshing token, Helix through [TwitchRaidService] and the add-chat
/// sheet's channel search ([TwitchChannelService.searchChannels]).
class LiveTwitchRaidBackend implements TwitchRaidBackend {
  final TwitchChatStore store;
  final TwitchRaidService raids;
  final TwitchChannelService channels;

  LiveTwitchRaidBackend(
    this.store, {
    TwitchRaidService? raids,
    TwitchChannelService? channels,
  }) : raids = raids ?? TwitchRaidService(),
       channels = channels ?? TwitchChannelService();

  @override
  String? get sessionKey => this.store.user?.id;

  @override
  bool get canRaid => this.store.canManageRaids;

  @override
  Stream<ChannelRaidEvent> get outgoingRaids => this.store.outgoingRaids;

  String get _broadcasterId {
    final id = this.store.user?.id;
    if (id == null) {
      throw const TwitchRaidException(TwitchRaidFailure.signInAgain);
    }
    return id;
  }

  /// [call] with the store's token; a 401 refreshes once and retries (a
  /// 401 means Twitch refused, so no raid started - the only retry a
  /// start ever gets), a second 401 is the answer.
  Future<T> _withToken<T>(
    Future<T> Function(String token) call, {
    bool cancel = false,
  }) async {
    /// The token endpoint's own failure must not read as a Helix answer
    Future<String> token({bool forceRefresh = false}) async {
      try {
        return await this.store.accessTokenForCall(forceRefresh: forceRefresh);
      } on TwitchAuthException catch (e) {
        throw TwitchRaidException(
          e.statusCode == 400 || e.statusCode == 401 || e.statusCode == 403
              ? TwitchRaidFailure.signInAgain
              : TwitchRaidFailure.failed,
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
      throw classifyTwitchRaidError(e, cancel: cancel);
    }
  }

  @override
  Future<List<TwitchChannelSearchResult>> searchChannels(String query) =>
      this._withToken(
        (token) =>
            this.channels.searchChannels(accessToken: token, query: query),
      );

  @override
  Future<DateTime?> startRaid(String toBroadcasterId) {
    final from = this._broadcasterId;
    return this._withToken(
      (token) => this.raids.startRaid(
        accessToken: token,
        fromBroadcasterId: from,
        toBroadcasterId: toBroadcasterId,
      ),
    );
  }

  @override
  Future<void> cancelRaid() {
    final id = this._broadcasterId;
    return this._withToken(
      (token) => this.raids.cancelRaid(accessToken: token, broadcasterId: id),
      cancel: true,
    );
  }
}
