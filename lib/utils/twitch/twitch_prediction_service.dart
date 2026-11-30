import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../types/classes/twitch/twitch_prediction.dart';
import '../renewing_http_client.dart';
import 'twitch_auth_service.dart';
import 'twitch_vote_common.dart';

/// Prediction limits from Create Prediction (dev.twitch.tv/docs/api/
/// reference/predictions, fetched 2026-12-01). The window's documented
/// minimum is **1 s** (the build brief said 30); the form offers 30 s and
/// up, the check accepts what Twitch documents.
const int kTwitchPredictionTitleMax = 45;
const int kTwitchPredictionOutcomeMax = 25;
const int kTwitchPredictionMinOutcomes = 2;
const int kTwitchPredictionMaxOutcomes = 10;
const int kTwitchPredictionMinSeconds = 1;
const int kTwitchPredictionMaxSeconds = 1800;

/// Helix predictions. Facts from the reference and the "Running a
/// Prediction" guide (fetched 2026-12-01):
///
/// - Every call: `broadcaster_id` must be the token's user - broadcaster
///   only. `channel:manage:predictions` covers create, end and get.
///   "available to partners and affiliates only".
/// - `GET /predictions?broadcaster_id=&first=` - newest first; `ended_at`
///   / `locked_at` null until then, `winning_outcome_id` null unless
///   RESOLVED. Statuses ACTIVE, LOCKED, RESOLVED, CANCELED.
/// - `POST /predictions` - title <= 45, 2-10 outcomes <= 25 each,
///   `prediction_window` 1-1800 s; one at a time ("until the current
///   prediction is resolved or canceled" - a LOCKED one blocks too). 400:
///   the field list, too long, AutoMod, "The broadcaster must have Channel
///   Points enabled.", one already running. 401 as usual. 429 (no text).
///   **No 403 is documented** - a channel without Affiliate presumably
///   gets the Channel Points 400 (device check).
/// - `PATCH /predictions` `{broadcaster_id, id, status,
///   winning_outcome_id}` - RESOLVED (needs the winner), CANCELED
///   (refunds), LOCKED. 400: winner missing; "To update ... to RESOLVED
///   or CANCELED, its current status must be ACTIVE or LOCKED"; "To
///   update ... to LOCKED, its current status must be ACTIVE". 403:
///   another broadcaster's. 404: the prediction or the outcome. Not
///   resolved within 24 h: Twitch refunds.
///
/// Failures throw [TwitchAuthException] with the status and raw body;
/// [classifyTwitchVoteError] words them.
class TwitchPredictionService {
  final http.Client _client;

  TwitchPredictionService({http.Client? client})
    : _client = client ?? RenewingHttpClient();

  http.Client get client => this._client;

  Map<String, String> _jsonHeaders(String token) => {
    ...TwitchAuthService.helixHeaders(token),
    'Content-Type': 'application/json',
  };

  TwitchPrediction _single(http.Response response, String what) {
    final prediction = TwitchPrediction.fromHelix(
      twitchVoteFirstData(response.body),
    );
    if (prediction == null) {
      throw TwitchAuthException(
        '$what: Twitch answered without a prediction',
        cause: response.body,
        statusCode: response.statusCode,
      );
    }
    return prediction;
  }

  /// The broadcaster's newest prediction (null without one).
  Future<TwitchPrediction?> latestPrediction({
    required String accessToken,
    required String broadcasterId,
  }) async {
    final response = await this._client.get(
      Uri.parse('$kTwitchHelixBase/predictions').replace(
        queryParameters: {'broadcaster_id': broadcasterId, 'first': '1'},
      ),
      headers: TwitchAuthService.helixHeaders(accessToken),
    );
    if (response.statusCode != 200) {
      throw TwitchAuthException(
        'Reading Twitch predictions failed (${response.statusCode})',
        cause: response.body,
        statusCode: response.statusCode,
      );
    }
    return TwitchPrediction.fromHelix(twitchVoteFirstData(response.body));
  }

  /// Starts a prediction; Twitch's answer (ACTIVE, no counts yet).
  Future<TwitchPrediction> createPrediction({
    required String accessToken,
    required String broadcasterId,
    required String title,
    required List<String> outcomes,
    required int windowSeconds,
  }) async {
    final response = await this._client.post(
      Uri.parse('$kTwitchHelixBase/predictions'),
      headers: this._jsonHeaders(accessToken),
      body: json.encode({
        'broadcaster_id': broadcasterId,
        'title': title,
        'outcomes': [
          for (final outcome in outcomes) {'title': outcome},
        ],
        'prediction_window': windowSeconds,
      }),
    );
    if (response.statusCode != 200) {
      throw TwitchAuthException(
        'Starting a Twitch prediction failed (${response.statusCode})',
        cause: response.body,
        statusCode: response.statusCode,
      );
    }
    return this._single(response, 'Starting a Twitch prediction');
  }

  /// Locks, resolves ([winningOutcomeId] required) or cancels prediction
  /// [id]. Twitch's answer.
  Future<TwitchPrediction> endPrediction({
    required String accessToken,
    required String broadcasterId,
    required String id,
    required TwitchPredictionStatus status,
    String? winningOutcomeId,
  }) async {
    final response = await this._client.patch(
      Uri.parse('$kTwitchHelixBase/predictions'),
      headers: this._jsonHeaders(accessToken),
      body: json.encode({
        'broadcaster_id': broadcasterId,
        'id': id,
        'status': status.name.toUpperCase(),
        'winning_outcome_id': ?winningOutcomeId,
      }),
    );
    if (response.statusCode != 200) {
      throw TwitchAuthException(
        'Updating a Twitch prediction failed (${response.statusCode})',
        cause: response.body,
        statusCode: response.statusCode,
      );
    }
    return this._single(response, 'Updating a Twitch prediction');
  }
}
