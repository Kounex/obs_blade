import 'package:flutter/material.dart';
import 'package:obs_blade/shared/design/design.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/chat_message_display.dart';

/// A mention's look: the broadcaster's / chatter's colour when known
/// ([mentionColorForFragment]), else the highlight text colour.
TextStyle chatMentionStyle(
  BuildContext context, {
  String? userId,
  String? broadcasterId,
  String? chatterHex,
}) => TextStyle(
  fontWeight: FontWeight.w700,
  color:
      (userId == null
          ? null
          : mentionColorForFragment(
              mentionUserId: userId,
              broadcasterUserId: broadcasterId ?? '',
              chatterHex: chatterHex,
            )) ??
      (Theme.of(context).extension<AppTextColors>() ?? AppTextColors.standard)
          .highlightText,
);

/// One piece of message text: plain, or an @mention ([name] without the
/// `@`; [text] is what's shown, `@` included).
class ChatMentionRun {
  final String text;
  final String? name;

  const ChatMentionRun.text(this.text) : name = null;
  const ChatMentionRun.mention(this.text, String this.name);

  bool get isMention => this.name != null;

  @override
  bool operator ==(Object other) =>
      other is ChatMentionRun && other.text == this.text && other.name == name;

  @override
  int get hashCode => Object.hash(this.text, this.name);

  @override
  String toString() => this.isMention ? 'mention($text)' : 'text($text)';
}

/// Kick usernames: letters, digits, `_` (max 25).
final RegExp kKickMentionPattern = RegExp(
  r'(?<=^|\s)@([A-Za-z0-9_]{1,25})(?![A-Za-z0-9_])',
);

/// YouTube handles: letters of any script, digits, `_`, `-`, `.`, `·`. A
/// trailing `.` / `-` / `·` is the sentence, not the handle (cut off
/// below).
final RegExp kYouTubeMentionPattern = RegExp(
  r'(?<=^|\s)@([\p{L}\p{N}\p{M}_.\-·]+)',
  unicode: true,
);

/// Split [text] on @mentions matching [pattern] (group 1 = the name). An
/// `@` only counts at the start or after whitespace, so a link's `/@name`
/// (`youtube.com/@name`) and an e-mail address stay plain text.
List<ChatMentionRun> splitChatMentions(String text, RegExp pattern) {
  final runs = <ChatMentionRun>[];
  var cursor = 0;
  for (final match in pattern.allMatches(text)) {
    var name = match.group(1)!;
    final trimmed = name.replaceFirst(RegExp(r'[.\-·]+$'), '');
    if (trimmed.isEmpty) continue;
    name = trimmed;
    final end = match.start + 1 + name.length;
    if (match.start > cursor) {
      runs.add(ChatMentionRun.text(text.substring(cursor, match.start)));
    }
    runs.add(ChatMentionRun.mention(text.substring(match.start, end), name));
    cursor = end;
  }
  if (cursor < text.length) {
    runs.add(ChatMentionRun.text(text.substring(cursor)));
  }
  return runs;
}

/// A tappable @mention. [userId] when the row already knows who it is,
/// else [resolve] asks (buffer / platform lookup) on tap. Neither, or no
/// [onTap]: plain styled text. A lookup that finds nobody says so instead
/// of doing nothing.
InlineSpan chatMentionSpan({
  required String text,
  required TextStyle style,
  String? userId,
  Future<String?> Function()? resolve,
  ValueChanged<String>? onTap,
}) {
  if (onTap == null || (userId == null && resolve == null)) {
    return TextSpan(text: text, style: style);
  }
  return WidgetSpan(
    alignment: PlaceholderAlignment.middle,
    child: ChatMentionLink(
      text: text,
      style: style,
      userId: userId,
      resolve: resolve,
      onTap: onTap,
    ),
  );
}

class ChatMentionLink extends StatefulWidget {
  final String text;
  final TextStyle style;
  final String? userId;
  final Future<String?> Function()? resolve;
  final ValueChanged<String> onTap;

  const ChatMentionLink({
    super.key,
    required this.text,
    required this.style,
    required this.userId,
    required this.resolve,
    required this.onTap,
  });

  @override
  State<ChatMentionLink> createState() => _ChatMentionLinkState();
}

class _ChatMentionLinkState extends State<ChatMentionLink> {
  /// A lookup is out - a second tap doesn't stack a second card
  bool _busy = false;

  Future<void> _open() async {
    final known = this.widget.userId;
    if (known != null) {
      this.widget.onTap(known);
      return;
    }
    if (this._busy) return;
    this._busy = true;
    String? id;
    try {
      id = await this.widget.resolve!();
    } catch (_) {
      id = null;
    } finally {
      this._busy = false;
    }
    if (!mounted) return;
    if (id == null) {
      ScaffoldMessenger.maybeOf(this.context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('Couldn\'t find ${this.widget.text}')),
        );
      return;
    }
    this.widget.onTap(id);
  }

  @override
  Widget build(BuildContext context) => Pressable(
    haptic: true,
    onTap: this._open,
    child: Text(this.widget.text, style: this.widget.style),
  );
}
