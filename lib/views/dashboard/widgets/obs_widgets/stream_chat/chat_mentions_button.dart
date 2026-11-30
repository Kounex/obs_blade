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
/// The bar's @ tile and its gap (where [chatMentionsPlacement] says tile).
List<Widget> chatMentionsTile() => const [
  ChatMentionsButton(),
  SizedBox(width: AppSpacing.sm),
];

/// Room the channel / chat-type dropdown keeps beside the native cluster -
/// a name plus its "You" / LIVE chip stay readable (at 320 pt the third
/// tile left "Kounex" cut off).
const double kChatBarDropdownMinWidth = 160.0;

/// What [NativeChatOptionsButton]'s mod fold adds to its tile.
const double kChatOptionsModFoldExtra = 28.0;

/// Where the mentions entry goes in a cluster [maxWidth] wide next to
/// [otherTiles] tiles (and, signed out, the sign-in pill's full ~124 pt):
/// a tile when it fits, else folded into the options (a row in the
/// options sheet, its count on the options tile). Neither where the
/// mentions store isn't registered (isolated hosts, tests).
({bool tile, bool folded}) chatMentionsPlacement(
  double maxWidth, {
  required int otherTiles,
  bool signInPill = false,
}) {
  if (!GetIt.instance.isRegistered<ChatMentionsStore>()) {
    return (tile: false, folded: false);
  }
  const tile = kMinInteractiveDimensionCupertino;
  const gap = AppSpacing.sm;
  final needed =
      (otherTiles + 1) * tile +
      otherTiles * gap +
      (signInPill ? gap + 124.0 : 0.0);
  final fits = needed <= maxWidth;
  return (tile: fits, folded: !fits);
}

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
