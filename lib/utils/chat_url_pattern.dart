/// What chat counts as a link - pure Dart, shared by the tappable link
/// spans (`chat_link.dart`) and the search's `has:link` operator
/// (`chat_search_query.dart`).
library;

/// http(s) URLs, plus bare / www hosts that look like domains (Twitch-like).
/// Prefer [chatUrlMatches] — it drops common file-extension false positives.
/// Bare TLDs are letters-only and must not be a prefix of a longer token
/// (`clip.mp4` must not match as `clip.mp`).
final RegExp kChatUrlPattern = RegExp(
  r'(?:https?://[^\s<>\[\]{}]+)'
  r'|(?<![@\w./])(?:(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}'
  r'(?![a-z0-9])(?:/[^\s<>\[\]{}]*)?)',
  caseSensitive: false,
);

/// Last labels that are almost always filenames, not TLDs.
const Set<String> kChatUrlIgnoredTlds = {
  'png',
  'jpg',
  'jpeg',
  'gif',
  'webp',
  'bmp',
  'svg',
  'mp4',
  'mov',
  'avi',
  'mkv',
  'webm',
  'mp3',
  'wav',
  'flac',
  'aac',
  'txt',
  'pdf',
  'doc',
  'docx',
  'xls',
  'xlsx',
  'csv',
  'zip',
  'rar',
  '7z',
  'tar',
  'gz',
  'exe',
  'dmg',
  'apk',
  'ipa',
};

bool isIgnoredChatUrlMatch(String raw) {
  final cleaned = raw.replaceFirst(RegExp(r'[.,!?;:]+$'), '');
  final withoutScheme = cleaned.replaceFirst(
    RegExp(r'^https?://', caseSensitive: false),
    '',
  );
  final host = withoutScheme.split('/').first.split('?').first.split('#').first;
  final parts = host.split('.');
  if (parts.length < 2) return true;
  return kChatUrlIgnoredTlds.contains(parts.last.toLowerCase());
}

/// Matches from [kChatUrlPattern], excluding file-extension lookalikes.
Iterable<RegExpMatch> chatUrlMatches(String text) => kChatUrlPattern
    .allMatches(text)
    .where((match) => !isIgnoredChatUrlMatch(match.group(0)!));
