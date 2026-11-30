import '../twitch_poll.dart';
import '../twitch_vote.dart';

/// Which `channel.poll.*` v1 event it was.
enum ChannelPollEventKind { begin, progress, end }

/// `channel.poll.begin` / `.progress` / `.end` v1 (EventSub reference,
/// Poll, fetched 2026-12-01). Condition `broadcaster_user_id` only; a user
/// token with `channel:read:polls` **or** `channel:manage:polls` for that
/// user; cost 0. Wire facts:
///
/// - begin: choices carry only `id` + `title` ("Vote counts are sent in
///   channel.poll.progress and channel.poll.end") - [TwitchPoll.hasCounts]
///   is false, so it never wipes counts already known.
/// - progress: "when users respond to a poll" - full counts, no status.
/// - end: `status` lower case - `completed`, `terminated` or `archived`.
///   "You can receive two notifications for the same poll": completed /
///   terminated, then shortly after `archived` with the same counts; a
///   poll archived while running sends only the archived one.
/// - `bits_voting` is "Not supported" (always off) - ignored.
/// - begin / progress have `ends_at`, end has `ended_at`.
class ChannelPollEvent {
  final ChannelPollEventKind kind;
  final TwitchPoll poll;

  const ChannelPollEvent(this.kind, this.poll);

  static const Map<String, ChannelPollEventKind> types = {
    'channel.poll.begin': ChannelPollEventKind.begin,
    'channel.poll.progress': ChannelPollEventKind.progress,
    'channel.poll.end': ChannelPollEventKind.end,
  };

  /// [type]'s event payload; null for another type, a missing id /
  /// broadcaster or an end without a known status.
  static ChannelPollEvent? tryParse(String type, Object? json) {
    final kind = types[type];
    if (kind == null || json is! Map) return null;
    final id = json['id'];
    final broadcaster = json['broadcaster_user_id'];
    if (id is! String ||
        id.isEmpty ||
        broadcaster is! String ||
        broadcaster.isEmpty) {
      return null;
    }
    final status = kind == ChannelPollEventKind.end
        ? TwitchPollStatus.tryParse(json['status'])
        : TwitchPollStatus.active;
    if (status == null ||
        (kind == ChannelPollEventKind.end &&
            status == TwitchPollStatus.active)) {
      return null;
    }
    final points = json['channel_points_voting'];
    return ChannelPollEvent(
      kind,
      TwitchPoll(
        id: id,
        broadcasterId: broadcaster,
        title: twitchVoteString(json['title']),
        choices: [
          if (json['choices'] case final List choices)
            for (final choice in choices) ?TwitchPollChoice.tryParse(choice),
        ],
        channelPointsVoting: points is Map && points['is_enabled'] == true,
        channelPointsPerVote: points is Map
            ? twitchVoteInt(points['amount_per_vote']) ?? 0
            : 0,
        status: status,
        startedAt: twitchVoteTime(json['started_at']),
        endsAt: twitchVoteTime(json['ends_at']),
        endedAt: twitchVoteTime(json['ended_at']),
        hasCounts: kind != ChannelPollEventKind.begin,
      ),
    );
  }
}
