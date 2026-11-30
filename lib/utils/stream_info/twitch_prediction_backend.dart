import '../../stores/views/twitch_chat.dart';
import '../../types/classes/twitch/twitch_prediction.dart';
import '../twitch/twitch_prediction_service.dart';
import '../twitch/twitch_vote_common.dart';
import 'twitch_prediction_draft.dart';
import 'twitch_vote_backend.dart';

/// Predictions: the shared vote reads plus create and lock / resolve /
/// cancel.
abstract class TwitchPredictionBackend
    implements TwitchVoteBackend<TwitchPrediction> {
  Future<TwitchPrediction> create(TwitchPredictionDraft draft);

  /// [status] LOCKED, CANCELED or RESOLVED (with [winningOutcomeId])
  Future<TwitchPrediction> end(
    String id,
    TwitchPredictionStatus status, {
    String? winningOutcomeId,
  });
}

/// The live [TwitchPredictionBackend]: the [TwitchChatStore]'s session and
/// refreshing token, Helix through [TwitchPredictionService], events from
/// the store's `channel.prediction.*` subscriptions.
class LiveTwitchPredictionBackend
    with TwitchStoreVoteAccess
    implements TwitchPredictionBackend {
  @override
  final TwitchChatStore store;
  final TwitchPredictionService predictions;

  LiveTwitchPredictionBackend(
    this.store, {
    TwitchPredictionService? predictions,
  }) : predictions = predictions ?? TwitchPredictionService();

  @override
  bool get hasScope => this.store.canManagePredictions;

  @override
  Stream<TwitchPrediction> get events => this.store.predictionEvents;

  @override
  Future<TwitchBroadcasterType> broadcasterType() {
    final id = this.broadcasterId;
    return this.withVoteToken(
      (token) => fetchTwitchBroadcasterType(
        this.predictions.client,
        accessToken: token,
        userId: id,
      ),
    );
  }

  @override
  Future<TwitchPrediction?> latest() {
    final id = this.broadcasterId;
    return this.withVoteToken(
      (token) => this.predictions.latestPrediction(
        accessToken: token,
        broadcasterId: id,
      ),
    );
  }

  @override
  Future<TwitchPrediction> create(TwitchPredictionDraft draft) {
    final id = this.broadcasterId;
    return this.withVoteToken(
      (token) => this.predictions.createPrediction(
        accessToken: token,
        broadcasterId: id,
        title: draft.trimmedTitle,
        outcomes: draft.filledOutcomes,
        windowSeconds: draft.windowSeconds,
      ),
      create: true,
    );
  }

  @override
  Future<TwitchPrediction> end(
    String predictionId,
    TwitchPredictionStatus status, {
    String? winningOutcomeId,
  }) {
    final id = this.broadcasterId;
    return this.withVoteToken(
      (token) => this.predictions.endPrediction(
        accessToken: token,
        broadcasterId: id,
        id: predictionId,
        status: status,
        winningOutcomeId: winningOutcomeId,
      ),
    );
  }

  @override
  void dispose() => this.disposeVoteAccess();
}
