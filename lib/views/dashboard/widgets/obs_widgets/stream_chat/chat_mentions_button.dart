import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:get_it/get_it.dart';

import '../../../../../shared/design/design.dart';
import '../../../../../stores/views/chat_mentions.dart';
import '../../../../../utils/styling_helper.dart';
import '../../../../chat/widgets/activity/activity_entry_points.dart'
    show ActivityCountBadge;
import 'chat_mentions_sheet.dart';

/// The native chat bar's @ tile (every platform and Combined, phone and
/// tablet): opens [ChatMentionsSheet]. The badge counts matches that
/// arrived since the sheet was last opened ([ChatMentionsStore.
/// unreadCount] - in memory, per session). Styled like the shield and
/// options tiles next to it.
/// The bar's @ tile and its gap - nothing where the mentions store isn't
/// registered (isolated hosts, tests).
List<Widget> chatMentionsTile() =>
    GetIt.instance.isRegistered<ChatMentionsStore>()
    ? const [ChatMentionsButton(), SizedBox(width: AppSpacing.sm)]
    : const [];

/// Whether the @ tile still leaves the signed-out sign-in pill its full
/// text in a cluster [maxWidth] wide (tile + options + gaps + ~124 pt
/// pill). The cluster gets the whole row when no channel dropdown shares
/// it (Twitch / YouTube signed out: the tile stays at 320 pt); with one
/// (Kick read anonymously) phones narrower than ~412 pt drop the tile -
/// the sign-in pill is the next step there.
bool chatMentionsFitBesideSignIn(double maxWidth) =>
    maxWidth >=
    2 * kMinInteractiveDimensionCupertino + 2 * AppSpacing.sm + 124.0;

class ChatMentionsButton extends StatelessWidget {
  const ChatMentionsButton({super.key});

  @override
  Widget build(BuildContext context) {
    if (!GetIt.instance.isRegistered<ChatMentionsStore>()) {
      return const SizedBox.shrink();
    }
    return Observer(
      builder: (context) {
        final unread = GetIt.instance<ChatMentionsStore>().unreadCount;
        return Tooltip(
          message: 'Mentions & highlights',
          child: Semantics(
            button: true,
            label: unread == 0
                ? 'Mentions and highlights'
                : 'Mentions and highlights, $unread new',
            excludeSemantics: true,
            child: Pressable(
              key: const Key('chat-mentions-button'),
              haptic: true,
              onTap: () => showChatMentionsSheet(context),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    constraints: const BoxConstraints(
                      minWidth: kMinInteractiveDimensionCupertino,
                      minHeight: kMinInteractiveDimensionCupertino,
                    ),
                    decoration: BoxDecoration(
                      color: StylingHelper.lightenDarkenColor(
                        Theme.of(context).cardColor,
                      ),
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      border: Border.all(
                        color: Theme.of(
                          context,
                        ).dividerColor.withValues(alpha: 0.4),
                        width: 0.0,
                      ),
                    ),
                    child: Icon(
                      CupertinoIcons.at,
                      size: 18.0,
                      color: unread > 0
                          ? Theme.of(context).colorScheme.secondary
                          : null,
                    ),
                  ),
                  if (unread > 0)
                    Positioned(
                      top: -4.0,
                      right: -4.0,
                      child: ActivityCountBadge(
                        key: const Key('chat-mentions-badge'),
                        count: unread,
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
