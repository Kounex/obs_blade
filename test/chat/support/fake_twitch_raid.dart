import 'dart:async';

import 'package:mobx/mobx.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_raid_event.dart';
import 'package:obs_blade/types/classes/twitch/twitch_channel_search_result.dart';
import 'package:obs_blade/utils/stream_info/twitch_raid_backend.dart';
import 'package:obs_blade/utils/twitch/twitch_raid_service.dart';

/// Search hits as Helix sends them: an offline one first (the
/// controller sorts live first), and the own channel (left out).
const List<TwitchChannelSearchResult> kFakeRaidHits = [
  TwitchChannelSearchResult(
    id: '8',
    login: 'friend_offline',
    displayName: 'FriendOffline',
    gameName: '',
    isLive: false,
  ),
  TwitchChannelSearchResult(
    id: 'user-1',
    login: 'me',
    displayName: 'Me',
    gameName: 'Celeste',
    isLive: true,
  ),
  TwitchChannelSearchResult(
    id: '7',
    login: 'friend',
    displayName: 'Friend',
    gameName: 'Celeste',
    isLive: true,
  ),
];

/// A scriptable [TwitchRaidBackend]. [session] is a MobX observable like
/// the store's auth state; each call answers from its `*Answer` (a value
/// or a [TwitchRaidException] to throw), after its `*Gate` when set.
class FakeTwitchRaidBackend implements TwitchRaidBackend {
  final Observable<String?> session;

  @override
  bool canRaid;

  FakeTwitchRaidBackend({String? session = 'user-1', this.canRaid = true})
    : session = Observable<String?>(session);

  final StreamController<ChannelRaidEvent> events = StreamController.broadcast(
    sync: true,
  );

  Object searchAnswer = kFakeRaidHits;
  Object? startAnswer;
  Object? cancelAnswer;

  Completer<void>? searchGate;
  Completer<void>? startGate;
  Completer<void>? cancelGate;

  final List<String> searches = [];
  final List<String> starts = [];
  int cancels = 0;

  void signInAs(String? key) => runInAction(() => this.session.value = key);

  /// `channel.raid` for [from] (the own id by default)
  void raidWentOut({
    String? from,
    String to = '7',
    String name = 'Friend',
    int? viewers = 42,
  }) => this.events.add(
    ChannelRaidEvent(
      fromBroadcasterId: from ?? this.session.value!,
      toBroadcasterId: to,
      toBroadcasterLogin: name.toLowerCase(),
      toBroadcasterName: name,
      viewers: viewers,
    ),
  );

  @override
  String? get sessionKey => this.session.value;

  @override
  Stream<ChannelRaidEvent> get outgoingRaids => this.events.stream;

  @override
  Future<List<TwitchChannelSearchResult>> searchChannels(String query) async {
    this.searches.add(query);
    await this.searchGate?.future;
    final answer = this.searchAnswer;
    if (answer is TwitchRaidException) throw answer;
    return answer as List<TwitchChannelSearchResult>;
  }

  @override
  Future<DateTime?> startRaid(String toBroadcasterId) async {
    this.starts.add(toBroadcasterId);
    await this.startGate?.future;
    if (this.startAnswer case final TwitchRaidException error) throw error;
    return DateTime.utc(2026, 11, 30, 20);
  }

  @override
  Future<void> cancelRaid() async {
    this.cancels++;
    await this.cancelGate?.future;
    if (this.cancelAnswer case final TwitchRaidException error) throw error;
  }
}

/// A clock tests move by hand.
class FakeRaidClock {
  DateTime value = DateTime(2026, 11, 30, 21);

  DateTime now() => this.value;

  void advance(Duration by) => this.value = this.value.add(by);
}
