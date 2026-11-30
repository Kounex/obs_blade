import 'dart:async';
import 'dart:convert';

import 'package:mobx/mobx.dart';
import 'package:obs_blade/types/classes/twitch/eventsub/channel_prediction_event.dart';
import 'package:obs_blade/types/classes/twitch/twitch_prediction.dart';
import 'package:obs_blade/utils/stream_info/twitch_prediction_backend.dart';
import 'package:obs_blade/utils/stream_info/twitch_prediction_draft.dart';
import 'package:obs_blade/utils/twitch/twitch_vote_common.dart';

/// An EventSub example's `event`, its broadcaster swapped to [broadcaster]
/// (the docs use 1337), parsed like the service does.
TwitchPrediction predictionFromEventSubExample(
  String example,
  String type, {
  String broadcaster = 'user-1',
  Map<String, Object?> overrides = const {},
}) {
  final event = Map<String, Object?>.from(
    (json.decode(example) as Map)['event'] as Map,
  )..['broadcaster_user_id'] = broadcaster;
  event.addAll(overrides);
  return ChannelPredictionEvent.tryParse(type, event)!.prediction;
}

/// A prediction in the shape the controller tests need.
TwitchPrediction fakePrediction({
  String id = 'pred-1',
  String broadcaster = 'user-1',
  TwitchPredictionStatus status = TwitchPredictionStatus.active,
  List<int> points = const [0, 0],
  String? winner,
  DateTime? locksAt,
  bool hasCounts = true,
  String title = 'First try?',
}) => TwitchPrediction(
  id: id,
  broadcasterId: broadcaster,
  title: title,
  outcomes: [
    for (var i = 0; i < points.length; i++)
      TwitchPredictionOutcome(
        id: 'o$i',
        title: ['Yes', 'No', 'Maybe', 'Later'][i],
        color: i == 1 && points.length == 2
            ? TwitchPredictionColor.pink
            : TwitchPredictionColor.blue,
        users: points[i] == 0 ? 0 : 1 + points[i] ~/ 1000,
        channelPoints: points[i],
      ),
  ],
  status: status,
  winningOutcomeId: winner,
  locksAt: locksAt,
  hasCounts: hasCounts,
);

/// A scriptable [TwitchPredictionBackend], like [FakeTwitchPollBackend].
class FakeTwitchPredictionBackend implements TwitchPredictionBackend {
  final Observable<String?> session;

  @override
  bool hasScope;

  FakeTwitchPredictionBackend({
    String? session = 'user-1',
    this.hasScope = true,
  }) : session = Observable<String?>(session);

  final StreamController<TwitchPrediction> eventsController =
      StreamController.broadcast(sync: true);
  final StreamController<void> resyncController = StreamController.broadcast(
    sync: true,
  );

  Object typeAnswer = TwitchBroadcasterType.affiliate;
  Object? latestAnswer;
  Object? createAnswer;
  Object? endAnswer;

  Completer<void>? createGate;
  Completer<void>? endGate;

  int typeCalls = 0;
  int latestCalls = 0;
  final List<TwitchPredictionDraft> creates = [];
  final List<(String, TwitchPredictionStatus, String?)> ends = [];
  bool disposed = false;

  void signInAs(String? key) => runInAction(() => this.session.value = key);

  void emit(TwitchPrediction prediction) =>
      this.eventsController.add(prediction);

  @override
  String? get sessionKey => this.session.value;

  @override
  Stream<TwitchPrediction> get events => this.eventsController.stream;

  @override
  Stream<void> get resyncs => this.resyncController.stream;

  @override
  Future<TwitchBroadcasterType> broadcasterType() async {
    this.typeCalls++;
    final answer = this.typeAnswer;
    if (answer is TwitchVoteException) throw answer;
    return answer as TwitchBroadcasterType;
  }

  @override
  Future<TwitchPrediction?> latest() async {
    this.latestCalls++;
    final answer = this.latestAnswer;
    if (answer is TwitchVoteException) throw answer;
    return answer as TwitchPrediction?;
  }

  @override
  Future<TwitchPrediction> create(TwitchPredictionDraft draft) async {
    this.creates.add(draft);
    await this.createGate?.future;
    final answer = this.createAnswer;
    if (answer is TwitchVoteException) throw answer;
    return (answer as TwitchPrediction?) ??
        fakePrediction(id: 'created-${this.creates.length}');
  }

  @override
  Future<TwitchPrediction> end(
    String id,
    TwitchPredictionStatus status, {
    String? winningOutcomeId,
  }) async {
    this.ends.add((id, status, winningOutcomeId));
    await this.endGate?.future;
    final answer = this.endAnswer;
    if (answer is TwitchVoteException) throw answer;
    return (answer as TwitchPrediction?) ??
        fakePrediction(
          id: id,
          status: status,
          winner: winningOutcomeId,
          points: const [5000, 700],
        );
  }

  @override
  void dispose() => this.disposed = true;
}
