import '../../stores/views/twitch_chat.dart';
import '../../types/classes/twitch/twitch_poll.dart';
import '../twitch/twitch_poll_service.dart';
import '../twitch/twitch_vote_common.dart';
import 'twitch_poll_draft.dart';
import 'twitch_vote_backend.dart';

/// Polls: the shared vote reads plus create and end.
abstract class TwitchPollBackend implements TwitchVoteBackend<TwitchPoll> {
  /// Starts [draft] (already valid); Twitch's answer
  Future<TwitchPoll> create(TwitchPollDraft draft);

  /// Ends poll [id] - [archive] removes it from chat too
  Future<TwitchPoll> end(String id, {required bool archive});
}

/// The live [TwitchPollBackend]: the [TwitchChatStore]'s session and
/// refreshing token, Helix through [TwitchPollService], events from the
/// store's `channel.poll.*` subscriptions.
class LiveTwitchPollBackend
    with TwitchStoreVoteAccess
    implements TwitchPollBackend {
  @override
  final TwitchChatStore store;
  final TwitchPollService polls;

  LiveTwitchPollBackend(this.store, {TwitchPollService? polls})
    : polls = polls ?? TwitchPollService();

  @override
  bool get hasScope => this.store.canManagePolls;

  @override
  Stream<TwitchPoll> get events => this.store.pollEvents;

  @override
  Future<TwitchBroadcasterType> broadcasterType() {
    final id = this.broadcasterId;
    return this.withVoteToken(
      (token) => fetchTwitchBroadcasterType(
        this.polls.client,
        accessToken: token,
        userId: id,
      ),
    );
  }

  @override
  Future<TwitchPoll?> latest() {
    final id = this.broadcasterId;
    return this.withVoteToken(
      (token) => this.polls.latestPoll(accessToken: token, broadcasterId: id),
    );
  }

  @override
  Future<TwitchPoll> create(TwitchPollDraft draft) {
    final id = this.broadcasterId;
    return this.withVoteToken(
      (token) => this.polls.createPoll(
        accessToken: token,
        broadcasterId: id,
        title: draft.trimmedTitle,
        choices: draft.filledChoices,
        durationSeconds: draft.durationSeconds,
        channelPointsPerVote: draft.channelPoints ? draft.points : null,
      ),
      create: true,
    );
  }

  @override
  Future<TwitchPoll> end(String pollId, {required bool archive}) {
    final id = this.broadcasterId;
    return this.withVoteToken(
      (token) => this.polls.endPoll(
        accessToken: token,
        broadcasterId: id,
        id: pollId,
        archive: archive,
      ),
    );
  }

  @override
  void dispose() => this.disposeVoteAccess();
}
