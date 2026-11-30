import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../types/classes/twitch/twitch_poll.dart';
import '../renewing_http_client.dart';
import 'twitch_auth_service.dart';
import 'twitch_vote_common.dart';

/// Poll limits from Create Poll (dev.twitch.tv/docs/api/reference/polls,
/// fetched 2026-12-01).
const int kTwitchPollTitleMax = 60;
const int kTwitchPollChoiceMax = 25;
const int kTwitchPollMinChoices = 2;
const int kTwitchPollMaxChoices = 5;
const int kTwitchPollMinSeconds = 15;
const int kTwitchPollMaxSeconds = 1800;
const int kTwitchPollMinPointsPerVote = 1;
const int kTwitchPollMaxPointsPerVote = 1000000;

/// Helix polls. Facts from the reference (fetched 2026-12-01):
///
/// - Every call: a user token whose user is `broadcaster_id` - the
///   broadcaster only. (The guide says moderators and editors may manage
///   polls - on twitch.tv; the API has no moderator variant.)
///   `channel:manage:polls` covers create, end and get.
/// - `GET /polls?broadcaster_id=&first=` - newest first; "available for
///   90 days after they're created"; `ended_at` absent while ACTIVE.
///   Statuses ACTIVE, COMPLETED, TERMINATED, ARCHIVED, INVALID
///   (+ MODERATED on create / end answers).
/// - `POST /polls` - title <= 60, 2-5 choices <= 25 each, duration
///   15-1800 s, optional channel points voting (1-1,000,000 per vote).
///   "You may run only one poll at a time." 400: the field list, a title
///   too long, AutoMod, channel points not enabled, a poll already
///   running. 401: id / token / scope / client id mismatch. 403: "The
///   broadcaster is not a partner or affiliate."
/// - `PATCH /polls` `{broadcaster_id, id, status}` - TERMINATED ends it
///   and keeps the results in chat a while, ARCHIVED ends it and removes
///   it. 400: "To terminate the poll, its status must be ACTIVE." 403:
///   another broadcaster's / deleted (MODERATED). 404: not found.
/// - No poll-specific rate limit; a 429 is the Helix bucket.
///
/// Failures throw [TwitchAuthException] with the status and raw body;
/// [classifyTwitchVoteError] words them.
class TwitchPollService {
  final http.Client _client;

  TwitchPollService({http.Client? client})
    : _client = client ?? RenewingHttpClient();

  http.Client get client => this._client;

  Map<String, String> _jsonHeaders(String token) => {
    ...TwitchAuthService.helixHeaders(token),
    'Content-Type': 'application/json',
  };

  TwitchPoll _single(http.Response response, String what) {
    final poll = TwitchPoll.fromHelix(twitchVoteFirstData(response.body));
    if (poll == null) {
      throw TwitchAuthException(
        '$what: Twitch answered without a poll',
        cause: response.body,
        statusCode: response.statusCode,
      );
    }
    return poll;
  }

  /// The broadcaster's newest poll (null when there is none in the last
  /// 90 days).
  Future<TwitchPoll?> latestPoll({
    required String accessToken,
    required String broadcasterId,
  }) async {
    final response = await this._client.get(
      Uri.parse('$kTwitchHelixBase/polls').replace(
        queryParameters: {'broadcaster_id': broadcasterId, 'first': '1'},
      ),
      headers: TwitchAuthService.helixHeaders(accessToken),
    );
    if (response.statusCode != 200) {
      throw TwitchAuthException(
        'Reading Twitch polls failed (${response.statusCode})',
        cause: response.body,
        statusCode: response.statusCode,
      );
    }
    return TwitchPoll.fromHelix(twitchVoteFirstData(response.body));
  }

  /// Starts a poll; Twitch's answer (ACTIVE, zero votes).
  Future<TwitchPoll> createPoll({
    required String accessToken,
    required String broadcasterId,
    required String title,
    required List<String> choices,
    required int durationSeconds,
    int? channelPointsPerVote,
  }) async {
    final response = await this._client.post(
      Uri.parse('$kTwitchHelixBase/polls'),
      headers: this._jsonHeaders(accessToken),
      body: json.encode({
        'broadcaster_id': broadcasterId,
        'title': title,
        'choices': [
          for (final choice in choices) {'title': choice},
        ],
        'duration': durationSeconds,
        if (channelPointsPerVote != null) ...{
          'channel_points_voting_enabled': true,
          'channel_points_per_vote': channelPointsPerVote,
        },
      }),
    );
    if (response.statusCode != 200) {
      throw TwitchAuthException(
        'Starting a Twitch poll failed (${response.statusCode})',
        cause: response.body,
        statusCode: response.statusCode,
      );
    }
    return this._single(response, 'Starting a Twitch poll');
  }

  /// Ends poll [id]: [archive] false = TERMINATED (results stay in chat a
  /// while), true = ARCHIVED (gone from the channel). Twitch's answer.
  Future<TwitchPoll> endPoll({
    required String accessToken,
    required String broadcasterId,
    required String id,
    required bool archive,
  }) async {
    final response = await this._client.patch(
      Uri.parse('$kTwitchHelixBase/polls'),
      headers: this._jsonHeaders(accessToken),
      body: json.encode({
        'broadcaster_id': broadcasterId,
        'id': id,
        'status': archive ? 'ARCHIVED' : 'TERMINATED',
      }),
    );
    if (response.statusCode != 200) {
      throw TwitchAuthException(
        'Ending a Twitch poll failed (${response.statusCode})',
        cause: response.body,
        statusCode: response.statusCode,
      );
    }
    return this._single(response, 'Ending a Twitch poll');
  }
}
