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
/// [ChatRowContext.forPlatform] from the registered store) - for the
/// selected room, or with a channel argument for another room the store
/// still buffers (the mentions view) - and handed to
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

  /// A mentioned chatter's `#RRGGBB` from this room's recent history
  /// (Twitch [TwitchChatStore.chatterColor], Kick
  /// [KickChatStore.chatterColorFor]). Null on YouTube (no name colours).
  final String? Function(String userId)? mentionHexFor;

  /// The user id behind an @name in a message: [mentionUserIdFor] from
  /// what the store already knows (colour, tap), [resolveMentionUserId]
  /// also asks the platform (tap, cached). Twitch: names whose mention
  /// fragment has no id (recent-messages history); Kick: usernames (id as
  /// a string); YouTube: handles without the `@` (channel id).
  final String? Function(String login)? mentionUserIdFor;
  final Future<String?> Function(String login)? resolveMentionUserId;

  const ChatRowContext({
    required this.platform,
    this.sourceChannel,
    this.broadcasterId,
    this.selfDisplayNames = const [],
    this.lifecycleVersion = 0,
    this.canModerate = false,
    this.mentionHexFor,
    this.mentionUserIdFor,
    this.resolveMentionUserId,
  });

  /// [channel]: a room the store holds rows for other than the selected
  /// one ([TwitchChatStore.bufferedRooms] - a broadcaster id); null = the
  /// selected room. Another room's rows get no mod sheet (the store's mod
  /// actions act on the selected room) and no chatter colors (the store
  /// keeps the selected room's only).
  factory ChatRowContext.twitch(TwitchChatStore store, {String? channel}) {
    final selected = store.selectedChannelId ?? store.user?.id;
    final room = channel ?? selected;
    final isSelected = room == selected;
    return ChatRowContext(
      platform: ChatType.Twitch,
      sourceChannel: room,
      broadcasterId: room,
      selfDisplayNames: [store.user?.login, store.user?.displayName],
      lifecycleVersion: store.lifecycleVersion,
      canModerate: isSelected && store.canModerateSelectedChannel,
      mentionHexFor: isSelected ? store.chatterColor : null,
      mentionUserIdFor: store.userIdForLogin,
      resolveMentionUserId: store.resolveUserIdForLogin,
    );
  }

  /// [slug]: another buffered channel than the selected one - its own
  /// resolved owner id ([KickChatStore.channelInfoFor]) keys its 7TV
  /// emotes; no mod sheet there (mod actions act on the selected channel).
  factory ChatRowContext.kick(KickChatStore store, {String? slug}) {
    final selected = store.selectedChannelSlug;
    final room = slug ?? selected;
    return ChatRowContext(
      platform: ChatType.Kick,
      sourceChannel: room,
      broadcasterId:
          (slug == null ? store.channelInfo : store.channelInfoFor(slug))
              ?.userId
              ?.toString(),
      selfDisplayNames: [store.selfUsername],
      canModerate: room == selected && store.canWrite,
      mentionHexFor: store.chatterColorFor,
      mentionUserIdFor: store.mentionUserIdFor,
      resolveMentionUserId: store.resolveMentionUserId,
    );
  }

  /// [label]: another buffered channel entry than the selected one; no mod
  /// sheet there (mod actions act on the selected entry's chat).
  factory ChatRowContext.youTube(YouTubeChatStore store, {String? label}) {
    final selected = store.selectedChannelLabel;
    final room = label ?? selected;
    return ChatRowContext(
      platform: ChatType.YouTube,
      sourceChannel: room,
      selfDisplayNames: [store.selfChannelTitle],
      canModerate: room == selected && store.canWrite,
      mentionUserIdFor: store.mentionChannelIdFor,
      resolveMentionUserId: store.resolveMentionChannelId,
    );
  }

  /// The room of [platform]'s registered store - null when the store
  /// isn't registered or [platform] has no native rows. For surfaces
  /// that aren't one platform's timeline (search, combined chat, a
  /// cross-platform list). [channel]: one of the store's other buffered
  /// rooms (its own key: Twitch broadcaster id, Kick slug, YouTube entry
  /// label) instead of the selected one. Creates the store if it wasn't
  /// yet - call it only for a platform that has rows.
  static ChatRowContext? forPlatform(ChatType platform, {String? channel}) {
    final getIt = GetIt.instance;
    return switch (platform) {
      ChatType.Twitch when getIt.isRegistered<TwitchChatStore>() =>
        ChatRowContext.twitch(getIt<TwitchChatStore>(), channel: channel),
      ChatType.Kick when getIt.isRegistered<KickChatStore>() =>
        ChatRowContext.kick(getIt<KickChatStore>(), slug: channel),
      ChatType.YouTube when getIt.isRegistered<YouTubeChatStore>() =>
        ChatRowContext.youTube(getIt<YouTubeChatStore>(), label: channel),
      _ => null,
    };
  }
}
