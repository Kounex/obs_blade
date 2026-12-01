/// One `liveBroadcast` resource of the signed-in channel
/// (`liveBroadcasts.list`, developers.google.com/youtube/v3/live/docs/
/// liveBroadcasts, checked 2026-11-30). The broadcast id is its video id
/// ("the broadcast represents exactly one YouTube video").
class YouTubeLiveBroadcast {
  /// Broadcast id = video id
  final String id;

  /// `status.lifeCycleStatus`: `created`, `ready`, `testStarting`,
  /// `testing` (only visible to the owner), `liveStarting`, `live`,
  /// `complete`, `revoked`
  final String? lifeCycleStatus;

  /// `status.privacyStatus`: `public`, `unlisted`, `private`
  final String? privacyStatus;

  /// `snippet.liveChatId` - the chat id even while the chat is off;
  /// `videos.list`'s `activeLiveChatId` is the one that says it's on
  final String? liveChatId;

  /// `snippet.channelId`
  final String? channelId;

  /// `snippet.actualStartTime` - set once the broadcast is `live`
  final DateTime? actualStartTime;

  /// `snippet.actualEndTime` - set once it is `complete`
  final DateTime? actualEndTime;

  const YouTubeLiveBroadcast({
    required this.id,
    this.lifeCycleStatus,
    this.privacyStatus,
    this.liveChatId,
    this.channelId,
    this.actualStartTime,
    this.actualEndTime,
  });

  /// Null when [json] isn't a broadcast with an id
  static YouTubeLiveBroadcast? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    if (id is! String || id.isEmpty) return null;
    final snippet = json['snippet'] is Map ? json['snippet'] as Map : const {};
    final status = json['status'] is Map ? json['status'] as Map : const {};
    String? text(Object? value) => value is String ? value : null;
    DateTime? time(Object? value) =>
        value is String ? DateTime.tryParse(value)?.toUtc() : null;
    return YouTubeLiveBroadcast(
      id: id,
      lifeCycleStatus: text(status['lifeCycleStatus']),
      privacyStatus: text(status['privacyStatus']),
      liveChatId: text(snippet['liveChatId']),
      channelId: text(snippet['channelId']),
      actualStartTime: time(snippet['actualStartTime']),
      actualEndTime: time(snippet['actualEndTime']),
    );
  }

  /// On air for viewers: `live`, not ended, not private. `testing` is
  /// left out (only the owner sees it - the chat reads with the API key,
  /// as a viewer would), and so is a private broadcast (the API key can't
  /// read its chat; the `/live` page never showed either).
  bool get isOnAir =>
      this.lifeCycleStatus == 'live' &&
      this.actualEndTime == null &&
      this.privacyStatus != 'private';
}

/// The broadcast the own channel's chat attaches to: on air
/// ([YouTubeLiveBroadcast.isOnAir]), not [skipVideoId] (the chat that
/// just ended), and of several the most recently started (YouTube allows
/// more than one live broadcast per channel; the newest is the one the
/// streamer just started). Null: nothing live.
YouTubeLiveBroadcast? pickOwnLiveBroadcast(
  Iterable<YouTubeLiveBroadcast> broadcasts, {
  String? skipVideoId,
}) {
  YouTubeLiveBroadcast? best;
  for (final broadcast in broadcasts) {
    if (!broadcast.isOnAir || broadcast.id == skipVideoId) continue;
    final current = best;
    if (current == null) {
      best = broadcast;
      continue;
    }
    final start = broadcast.actualStartTime;
    final bestStart = current.actualStartTime;
    if (start != null && (bestStart == null || start.isAfter(bestStart))) {
      best = broadcast;
    }
  }
  return best;
}

/// The broadcast whose title the stream info sheet edits: the own
/// channel's current one from `liveBroadcasts.list?broadcastStatus=
/// active` - not ended, any privacy (a private or unlisted stream's title
/// is the owner's to change too), `testing` included (the Studio preview
/// before going live). Of several, a `live` one before the rest, then the
/// most recently started. Null: nothing current.
YouTubeLiveBroadcast? pickOwnEditableBroadcast(
  Iterable<YouTubeLiveBroadcast> broadcasts,
) {
  int rank(YouTubeLiveBroadcast b) => b.lifeCycleStatus == 'live' ? 1 : 0;
  YouTubeLiveBroadcast? best;
  for (final broadcast in broadcasts) {
    if (broadcast.actualEndTime != null ||
        broadcast.lifeCycleStatus == 'complete' ||
        broadcast.lifeCycleStatus == 'revoked') {
      continue;
    }
    final current = best;
    if (current == null || rank(broadcast) > rank(current)) {
      best = broadcast;
      continue;
    }
    if (rank(broadcast) < rank(current)) continue;
    final start = broadcast.actualStartTime;
    final bestStart = current.actualStartTime;
    if (start != null && (bestStart == null || start.isAfter(bestStart))) {
      best = broadcast;
    }
  }
  return best;
}
