/// `channel.raid` v1 event: a raid went out - "sent when the raid starts
/// and viewers are sent to the target channel, either because the
/// broadcaster selected Raid Now or because the countdown ended.
/// Creating or canceling a raid doesn't send a notification. Twitch sends
/// the notification only for raids that it alerts the target channel
/// about." (EventSub reference, Channel Raid, fetched 2026-11-30). Plain
/// class (no freezed), parsed defensively: a malformed event is dropped.
class ChannelRaidEvent {
  final String fromBroadcasterId;
  final String toBroadcasterId;
  final String toBroadcasterLogin;
  final String toBroadcasterName;

  /// "The number Twitch shows in the raid alert in the target channel's
  /// chat. It can include the raiding broadcaster."
  final int? viewers;

  const ChannelRaidEvent({
    required this.fromBroadcasterId,
    required this.toBroadcasterId,
    required this.toBroadcasterLogin,
    required this.toBroadcasterName,
    this.viewers,
  });

  /// Null when the ids are missing.
  static ChannelRaidEvent? tryParse(Map<String, Object?> json) {
    final from = json['from_broadcaster_user_id'];
    final to = json['to_broadcaster_user_id'];
    if (from is! String || from.isEmpty || to is! String || to.isEmpty) {
      return null;
    }
    final login = json['to_broadcaster_user_login'];
    final name = json['to_broadcaster_user_name'];
    final viewers = json['viewers'];
    return ChannelRaidEvent(
      fromBroadcasterId: from,
      toBroadcasterId: to,
      toBroadcasterLogin: login is String ? login : '',
      toBroadcasterName: name is String && name.isNotEmpty
          ? name
          : (login is String ? login : ''),
      viewers: viewers is num ? viewers.toInt() : null,
    );
  }
}
