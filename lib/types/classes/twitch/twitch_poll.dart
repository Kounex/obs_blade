import 'twitch_vote.dart';

/// A poll's status. Helix sends them upper case (`ACTIVE`, `COMPLETED`,
/// `TERMINATED`, `ARCHIVED`, `MODERATED`, `INVALID`), EventSub's
/// `channel.poll.end` lower case (`completed`, `terminated`, `archived`);
/// `channel.poll.begin` / `.progress` carry none (running).
enum TwitchPollStatus {
  active,

  /// Ran for its whole duration
  completed,

  /// Ended early (End Poll `TERMINATED`) - results stay in chat a while
  terminated,

  /// Ended and taken off the channel (End Poll `ARCHIVED`), or archived
  /// shortly after it completed / terminated (a second `channel.poll.end`)
  archived,

  /// Deleted by Twitch (Helix only)
  moderated,

  /// "Something went wrong while determining the state" (Helix only)
  invalid;

  static TwitchPollStatus? tryParse(Object? value) => switch (value) {
    final String text => switch (text.toLowerCase()) {
      'active' => TwitchPollStatus.active,
      'completed' => TwitchPollStatus.completed,
      'terminated' => TwitchPollStatus.terminated,
      'archived' => TwitchPollStatus.archived,
      'moderated' => TwitchPollStatus.moderated,
      'invalid' => TwitchPollStatus.invalid,
      _ => null,
    },
    _ => null,
  };
}

class TwitchPollChoice {
  final String id;
  final String title;

  /// "Total number of votes received for the choice across all methods
  /// of voting" (channel points votes included)
  final int votes;
  final int channelPointsVotes;

  const TwitchPollChoice({
    required this.id,
    required this.title,
    this.votes = 0,
    this.channelPointsVotes = 0,
  });

  static TwitchPollChoice? tryParse(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    if (id is! String || id.isEmpty) return null;
    return TwitchPollChoice(
      id: id,
      title: twitchVoteString(json['title']),
      votes: twitchVoteInt(json['votes']) ?? 0,
      channelPointsVotes: twitchVoteInt(json['channel_points_votes']) ?? 0,
    );
  }
}

/// A Twitch poll - from Helix (`GET / POST / PATCH /polls`, facts in
/// [TwitchPollService]) or an EventSub `channel.poll.*` event
/// ([ChannelPollEvent]). Plain class, parsed defensively.
class TwitchPoll implements TwitchVote {
  @override
  final String id;
  @override
  final String broadcasterId;
  @override
  final String title;
  final List<TwitchPollChoice> choices;
  final bool channelPointsVoting;
  final int channelPointsPerVote;
  final TwitchPollStatus status;
  final DateTime? startedAt;

  /// When it ends on schedule: EventSub's `ends_at`, or Helix
  /// `started_at` + `duration`
  final DateTime? endsAt;

  /// Absent while active (Helix leaves the field out)
  final DateTime? endedAt;

  @override
  final bool hasCounts;

  const TwitchPoll({
    required this.id,
    this.broadcasterId = '',
    required this.title,
    required this.choices,
    this.channelPointsVoting = false,
    this.channelPointsPerVote = 0,
    required this.status,
    this.startedAt,
    this.endsAt,
    this.endedAt,
    this.hasCounts = true,
  });

  /// A Helix `data[]` entry; null without an id or a known status.
  static TwitchPoll? fromHelix(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final status = TwitchPollStatus.tryParse(json['status']);
    if (id is! String || id.isEmpty || status == null) return null;
    final started = twitchVoteTime(json['started_at']);
    final duration = twitchVoteInt(json['duration']);
    return TwitchPoll(
      id: id,
      broadcasterId: twitchVoteString(json['broadcaster_id']),
      title: twitchVoteString(json['title']),
      choices: _choices(json['choices']),
      channelPointsVoting: json['channel_points_voting_enabled'] == true,
      channelPointsPerVote: twitchVoteInt(json['channel_points_per_vote']) ?? 0,
      status: status,
      startedAt: started,
      endsAt: started != null && duration != null
          ? started.add(Duration(seconds: duration))
          : null,
      endedAt: twitchVoteTime(json['ended_at']),
    );
  }

  static List<TwitchPollChoice> _choices(Object? json) => [
    if (json is List)
      for (final choice in json) ?TwitchPollChoice.tryParse(choice),
  ];

  @override
  int get stage => this.status == TwitchPollStatus.active ? 0 : 2;

  int get totalVotes => this.choices.fold(0, (sum, c) => sum + c.votes);

  @override
  int get weight => this.totalVotes;

  @override
  DateTime? get deadline =>
      this.status == TwitchPollStatus.active ? this.endsAt : null;

  @override
  bool get isOver => this.stage >= 2;

  /// The choices with the most votes (several on a tie, none without
  /// votes)
  List<TwitchPollChoice> get leaders {
    var best = 0;
    for (final choice in this.choices) {
      if (choice.votes > best) best = choice.votes;
    }
    if (best == 0) return const [];
    return [
      for (final choice in this.choices)
        if (choice.votes == best) choice,
    ];
  }

  /// [choice]'s share of the votes, 0-100 (0 without votes)
  int percentOf(TwitchPollChoice choice) {
    final total = this.totalVotes;
    return total == 0 ? 0 : (choice.votes * 100 / total).round();
  }

  /// This poll with [newer]'s state - for two snapshots of the same id
  /// from different sources (create answer, begin / progress / end
  /// event, a GET): never back a stage, never fewer votes at the same
  /// stage, and a snapshot without counts keeps the known ones. Fields
  /// the newer one lacks (an EventSub event has no `duration`) are kept.
  TwitchPoll merge(TwitchPoll newer) {
    if (newer.id != this.id) return newer;
    if (newer.stage < this.stage) return this;

    /// An archive after completed / terminated keeps why it ended (the
    /// reference: "the same vote counts"); the counts stay the larger
    final status =
        newer.status == TwitchPollStatus.archived &&
            (this.status == TwitchPollStatus.completed ||
                this.status == TwitchPollStatus.terminated)
        ? this.status
        : newer.status;
    final keepCounts =
        !newer.hasCounts ||
        (newer.stage == this.stage && newer.weight < this.weight);
    return TwitchPoll(
      id: this.id,
      broadcasterId: newer.broadcasterId.isNotEmpty
          ? newer.broadcasterId
          : this.broadcasterId,
      title: newer.title.isNotEmpty ? newer.title : this.title,
      choices: keepCounts && this.choices.isNotEmpty
          ? this.choices
          : newer.choices,
      channelPointsVoting: newer.channelPointsVoting,
      channelPointsPerVote: newer.channelPointsPerVote,
      status: status,
      startedAt: newer.startedAt ?? this.startedAt,
      endsAt: newer.endsAt ?? this.endsAt,
      endedAt: newer.endedAt ?? this.endedAt,
      hasCounts: this.hasCounts || newer.hasCounts,
    );
  }
}
