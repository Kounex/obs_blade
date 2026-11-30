import 'dart:async';
import 'dart:convert';

import 'package:mobx/mobx.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_poll_event.dart';
import 'package:obs_blade/types/classes/twitch/twitch_poll.dart';
import 'package:obs_blade/utils/stream_info/twitch_poll_backend.dart';
import 'package:obs_blade/utils/stream_info/twitch_poll_draft.dart';
import 'package:obs_blade/utils/twitch/twitch_vote_common.dart';

import 'twitch_vote_fixtures.dart';

/// An EventSub example's `event`, its broadcaster swapped to [broadcaster]
/// (the docs use 1337), parsed like the service does.
TwitchPoll pollFromEventSubExample(
  String example,
  String type, {
  String broadcaster = 'user-1',
  Map<String, Object?> overrides = const {},
}) {
  final event = Map<String, Object?>.from(
    (json.decode(example) as Map)['event'] as Map,
  )..['broadcaster_user_id'] = broadcaster;
  event.addAll(overrides);
  return ChannelPollEvent.tryParse(type, event)!.poll;
}

/// The Create Poll example's poll on [broadcaster], started at [startedAt]
/// (the docs' 2021 date would be long over).
TwitchPoll pollFromCreateExample({
  String broadcaster = 'user-1',
  DateTime? startedAt,
  int duration = 300,
}) {
  final data = Map<String, Object?>.from(
    ((json.decode(kHelixCreatePollExample) as Map)['data'] as List).first
        as Map,
  );
  data
    ..['broadcaster_id'] = broadcaster
    ..['duration'] = duration;
  if (startedAt != null) data['started_at'] = startedAt.toIso8601String();
  return TwitchPoll.fromHelix(data)!;
}

/// A poll in the shape the controller tests need.
TwitchPoll fakePoll({
  String id = 'poll-1',
  String broadcaster = 'user-1',
  TwitchPollStatus status = TwitchPollStatus.active,
  List<int> votes = const [0, 0],
  DateTime? endsAt,
  bool hasCounts = true,
  String title = 'Heads or Tails?',
}) => TwitchPoll(
  id: id,
  broadcasterId: broadcaster,
  title: title,
  choices: [
    for (var i = 0; i < votes.length; i++)
      TwitchPollChoice(
        id: 'c$i',
        title: ['Heads', 'Tails', 'Edge', 'Both', 'Neither'][i],
        votes: votes[i],
      ),
  ],
  status: status,
  endsAt: endsAt,
  hasCounts: hasCounts,
);

/// A scriptable [TwitchPollBackend]. [session] is a MobX observable like
/// the store's user; each call answers from its `*Answer` (a value or a
/// [TwitchVoteException] to throw), after its `*Gate` when set.
class FakeTwitchPollBackend implements TwitchPollBackend {
  final Observable<String?> session;

  @override
  bool hasScope;

  FakeTwitchPollBackend({String? session = 'user-1', this.hasScope = true})
    : session = Observable<String?>(session);

  final StreamController<TwitchPoll> eventsController =
      StreamController.broadcast(sync: true);
  final StreamController<void> resyncController = StreamController.broadcast(
    sync: true,
  );

  Object typeAnswer = TwitchBroadcasterType.affiliate;
  Object? latestAnswer;
  Object? createAnswer;
  Object? endAnswer;

  Completer<void>? typeGate;
  Completer<void>? latestGate;
  Completer<void>? createGate;
  Completer<void>? endGate;

  int typeCalls = 0;
  int latestCalls = 0;
  final List<TwitchPollDraft> creates = [];
  final List<(String, bool)> ends = [];
  bool disposed = false;

  void signInAs(String? key) => runInAction(() => this.session.value = key);

  void emit(TwitchPoll poll) => this.eventsController.add(poll);

  @override
  String? get sessionKey => this.session.value;

  @override
  Stream<TwitchPoll> get events => this.eventsController.stream;

  @override
  Stream<void> get resyncs => this.resyncController.stream;

  @override
  Future<TwitchBroadcasterType> broadcasterType() async {
    this.typeCalls++;
    await this.typeGate?.future;
    final answer = this.typeAnswer;
    if (answer is TwitchVoteException) throw answer;
    return answer as TwitchBroadcasterType;
  }

  @override
  Future<TwitchPoll?> latest() async {
    this.latestCalls++;
    await this.latestGate?.future;
    final answer = this.latestAnswer;
    if (answer is TwitchVoteException) throw answer;
    return answer as TwitchPoll?;
  }

  @override
  Future<TwitchPoll> create(TwitchPollDraft draft) async {
    this.creates.add(draft);
    await this.createGate?.future;
    final answer = this.createAnswer;
    if (answer is TwitchVoteException) throw answer;
    return (answer as TwitchPoll?) ??
        fakePoll(id: 'created-${this.creates.length}');
  }

  @override
  Future<TwitchPoll> end(String id, {required bool archive}) async {
    this.ends.add((id, archive));
    await this.endGate?.future;
    final answer = this.endAnswer;
    if (answer is TwitchVoteException) throw answer;
    return (answer as TwitchPoll?) ??
        fakePoll(
          id: id,
          status: archive
              ? TwitchPollStatus.archived
              : TwitchPollStatus.terminated,
          votes: const [3, 1],
        );
  }

  @override
  void dispose() => this.disposed = true;
}

/// A clock tests move by hand.
class FakeVoteClock {
  DateTime value = DateTime.utc(2026, 12, 1, 20);

  DateTime now() => this.value;

  void advance(Duration by) => this.value = this.value.add(by);
}
