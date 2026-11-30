import '../../types/classes/twitch/twitch_prediction.dart';
import 'twitch_prediction_backend.dart';
import 'twitch_prediction_draft.dart';
import 'twitch_vote_controller.dart';

/// The own channel's Channel Points predictions: start one from a
/// [TwitchPredictionDraft], lock it early, resolve it (pick the winning
/// outcome) or cancel it (refunds). A locked one stays [current] until
/// it's resolved or cancelled - it blocks a new one, and Twitch refunds
/// it after 24 h. See [TwitchVoteController] for the shared state
/// machine.
class TwitchPredictionController
    extends TwitchVoteController<TwitchPrediction> {
  final TwitchPredictionBackend predictions;

  TwitchPredictionController(this.predictions, {super.now})
    : super(predictions);

  @override
  String get kindName => 'prediction';

  @override
  TwitchPrediction merge(TwitchPrediction older, TwitchPrediction newer) =>
      older.merge(newer);

  bool get canStart =>
      this.access == TwitchVoteAccess.ready &&
      this.current == null &&
      !this.busy;

  /// Lock: only while viewers can still predict
  bool get canLock =>
      this.current?.status == TwitchPredictionStatus.active && !this.busy;

  /// Resolve / cancel: active or locked
  bool get canEnd => this.current != null && !this.busy;

  /// Starts [draft]. Never retried on its own.
  Future<bool> start(TwitchPredictionDraft draft) async {
    if (!draft.isValid || this.current != null) return false;
    return this.runWrite(
      'start',
      () => this.predictions.create(draft),
      create: true,
    );
  }

  Future<bool> lock() async {
    final current = this.current;
    if (current == null || current.status != TwitchPredictionStatus.active) {
      return false;
    }
    return this.runWrite(
      'lock',
      () => this.predictions.end(current.id, TwitchPredictionStatus.locked),
    );
  }

  /// [outcomeId] won - Twitch pays out
  Future<bool> resolve(String outcomeId) async {
    final current = this.current;
    if (current == null || !current.outcomes.any((o) => o.id == outcomeId)) {
      return false;
    }
    return this.runWrite(
      'resolve',
      () => this.predictions.end(
        current.id,
        TwitchPredictionStatus.resolved,
        winningOutcomeId: outcomeId,
      ),
    );
  }

  /// Refunds everyone
  Future<bool> cancel() async {
    final current = this.current;
    if (current == null) return false;
    return this.runWrite(
      'cancel',
      () => this.predictions.end(current.id, TwitchPredictionStatus.canceled),
    );
  }
}
