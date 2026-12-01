import 'package:flutter/material.dart';
import 'package:obs_blade/shared/design/design.dart';
import 'package:obs_blade/shared/dialogs/confirmation.dart';
import 'package:obs_blade/utils/modal_handler.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../../utils/chat_url_pattern.dart';

export '../../../../../utils/chat_url_pattern.dart';

/// Strip trailing sentence punctuation and ensure an http(s) scheme.
/// Returns null when the result is not a usable http(s) URI.
String? normalizeChatLinkUrl(String rawUrl) {
  final cleaned = rawUrl.replaceFirst(RegExp(r'[.,!?;:]+$'), '');
  if (cleaned.isEmpty) return null;
  final withScheme =
      RegExp(r'^https?://', caseSensitive: false).hasMatch(cleaned)
      ? cleaned
      : 'https://$cleaned';
  final uri = Uri.tryParse(withScheme);

  /// Dart percent-encodes spaces into the host (`not%20a%20url`) — reject
  /// those along with hosts that have no dot (chat never needs localhost).
  if (uri == null ||
      !(uri.isScheme('http') || uri.isScheme('https')) ||
      uri.host.isEmpty ||
      uri.host.contains('%') ||
      !uri.host.contains('.') ||
      !RegExp(r'^[a-z0-9.-]+$', caseSensitive: false).hasMatch(uri.host)) {
    return null;
  }
  return withScheme;
}

/// Split [text] into plain runs and tappable links (http(s) + bare domains).
///
/// [style] is the surrounding body style. Links stay the highlight color
/// with an underline, on top of that style's size and weight. Omit it
/// when the parent [Text.rich] already supplies the body style.
List<InlineSpan> chatLinkTextSpans(
  BuildContext context,
  String text, {
  TextStyle? style,
}) {
  if (text.isEmpty) return const [];
  final matches = chatUrlMatches(text).toList();
  if (matches.isEmpty) return [TextSpan(text: text, style: style)];

  final linkColor =
      (Theme.of(context).extension<AppTextColors>() ?? AppTextColors.standard)
          .highlightText;
  final linkStyle = (style ?? const TextStyle()).copyWith(
    color: linkColor,
    decoration: TextDecoration.underline,
    decorationColor: linkColor,
  );
  final spans = <InlineSpan>[];
  var cursor = 0;
  for (final match in matches) {
    if (match.start > cursor) {
      spans.add(
        TextSpan(text: text.substring(cursor, match.start), style: style),
      );
    }
    final url = match.group(0)!;
    spans.add(
      WidgetSpan(
        alignment: PlaceholderAlignment.baseline,
        baseline: TextBaseline.alphabetic,
        child: Pressable(
          haptic: true,
          onTap: () => confirmAndOpenChatLink(context, url),
          child: Text(url, style: linkStyle),
        ),
      ),
    );
    cursor = match.end;
  }
  if (cursor < text.length) {
    spans.add(TextSpan(text: text.substring(cursor), style: style));
  }
  return spans;
}

/// Confirm, then open [rawUrl] in an external browser. Trailing sentence
/// punctuation is stripped for the launch URI but shown in the prompt.
Future<void> confirmAndOpenChatLink(BuildContext context, String rawUrl) async {
  final launchUrlString = normalizeChatLinkUrl(rawUrl);
  if (launchUrlString == null) return;
  final uri = Uri.parse(launchUrlString);
  final display = rawUrl.replaceFirst(RegExp(r'[.,!?;:]+$'), '');
  await ModalHandler.showBaseDialog(
    context: context,
    barrierDismissible: true,
    dialogWidget: ConfirmationDialog(
      title: 'Open link?',
      body: display,
      okText: 'Open',
      noText: 'Cancel',
      onOk: (_) async {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      },
    ),
  );
}
