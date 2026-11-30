import 'package:flutter/foundation.dart';
import 'package:get_it/get_it.dart';

import '../../../../../models/enums/chat_type.dart';
import '../../../../../stores/views/kick_chat.dart';
import '../../../../../stores/views/twitch_chat.dart';
import '../../../../../stores/views/youtube_chat.dart';

/// What a native chat message row needs to know about the room it is
/// drawn in, as opposed to the message itself: whose channel it is (Kick
/// 7TV channel emotes are keyed by the owner's user id), who "me" is (the
/// self-mention wash), the room's chatter colors (Twitch mention colors)
/// and whether the user may moderate it.
///
/// Built in one place per platform ([ChatRowContext.twitch] /
/// [ChatRowContext.kick] / [ChatRowContext.youTube], or
/// [ChatRowContext.forPlatform] from the registered store) and handed to
/// the row as `room` - every surface that renders a platform's rows (the
/// platform's timeline, the combined chat, chat search) gets the same
/// facts instead of assembling them per call site (2026-11-30: search
/// rows missed Kick's broadcaster id and everyone's self names).
///
/// Build it inside the `Observer` that renders the rows: the factories
/// read the store's observables (Twitch [lifecycleVersion] included), so
/// a change to any of them rebuilds the rows. Per-row view state (the
/// mod-sheet target highlight, tap / long-press handlers, the expanded
/// deleted rows) stays with the view.
@immutable
class ChatRowContext {
  final ChatType platform;

  /// The room as its store selects it: Twitch broadcaster id (the own
  /// channel's id when no other is selected), Kick channel slug, YouTube
  /// channel label (`kYouTubeOwnChannelLabel` for "You"). Null while
  /// there is none (signed out with no channel added).
  final String? sourceChannel;

  /// The channel owner's platform user id where rows need it: Kick (7TV's
  /// `kick` platform is keyed by user id; null until the channel info
  /// resolved) and Twitch (the selected broadcaster - the Twitch row
  /// itself keeps reading each event's `broadcasterUserId`, which differs
  /// for shared-chat messages). Null for YouTube (no row needs it).
  final String? broadcasterId;

  /// The signed-in user's own name(s) on this platform, for the
  /// self-mention wash (blank / null entries are ignored by the matcher).
  final List<String?> selfDisplayNames;

  /// Twitch's tombstone / notice version ([TwitchChatStore.
  /// lifecycleVersion]) at build time - read by the factory, which is
  /// what makes the building `Observer` rebuild on live deletes. Always 0
  /// for Kick and YouTube: their tombstones replace the buffered message
  /// in the observable list, which the rows' list already tracks.
  final int lifecycleVersion;

  /// Whether long-press offers the platform's mod sheet in this room
  /// (else the read-only / reply sheet): Twitch
  /// [TwitchChatStore.canModerateSelectedChannel], Kick and YouTube
  /// `canWrite` (their stores don't know mod status up front; a 403
  /// toasts on the action).
  final bool canModerate;

  /// Twitch: a mentioned chatter's `#RRGGBB` from this room's recent
  /// history ([TwitchChatStore.chatterColor]). Null elsewhere.
  final String? Function(String userId)? mentionHexFor;

  const ChatRowContext({
    required this.platform,
    this.sourceChannel,
    this.broadcasterId,
    this.selfDisplayNames = const [],
    this.lifecycleVersion = 0,
    this.canModerate = false,
    this.mentionHexFor,
  });

  factory ChatRowContext.twitch(TwitchChatStore store) {
    final channel = store.selectedChannelId ?? store.user?.id;
    return ChatRowContext(
      platform: ChatType.Twitch,
      sourceChannel: channel,
      broadcasterId: channel,
      selfDisplayNames: [store.user?.login, store.user?.displayName],
      lifecycleVersion: store.lifecycleVersion,
      canModerate: store.canModerateSelectedChannel,
      mentionHexFor: store.chatterColor,
    );
  }

  factory ChatRowContext.kick(KickChatStore store) => ChatRowContext(
    platform: ChatType.Kick,
    sourceChannel: store.selectedChannelSlug,
    broadcasterId: store.channelInfo?.userId?.toString(),
    selfDisplayNames: [store.selfUsername],
    canModerate: store.canWrite,
  );

  factory ChatRowContext.youTube(YouTubeChatStore store) => ChatRowContext(
    platform: ChatType.YouTube,
    sourceChannel: store.selectedChannelLabel,
    selfDisplayNames: [store.selfChannelTitle],
    canModerate: store.canWrite,
  );

  /// The room of [platform]'s registered store - null when the store
  /// isn't registered or [platform] has no native rows. For surfaces
  /// that aren't one platform's timeline (search, combined chat, a
  /// cross-platform list).
  static ChatRowContext? forPlatform(ChatType platform) {
    final getIt = GetIt.instance;
    return switch (platform) {
      ChatType.Twitch when getIt.isRegistered<TwitchChatStore>() =>
        ChatRowContext.twitch(getIt<TwitchChatStore>()),
      ChatType.Kick when getIt.isRegistered<KickChatStore>() =>
        ChatRowContext.kick(getIt<KickChatStore>()),
      ChatType.YouTube when getIt.isRegistered<YouTubeChatStore>() =>
        ChatRowContext.youTube(getIt<YouTubeChatStore>()),
      _ => null,
    };
  }
}
