/// Chat search queries with Chatterino-style operators (chatterino2
/// `src/messages/search/`, adapted): `from:<name>`, `has:link`,
/// `is:first-msg`, `is:deleted` and plain text, every part ANDed. Pure
/// Dart - the search sheet parses, the search controller matches.
///
/// - `from:` takes a name, a comma list (`from:a,b` - any of them) or a
///   quoted name with spaces (`from:"Big Spender"`, YouTube names). It
///   compares whole names, case-insensitively, a leading `@` ignored.
/// - Plain words form one phrase in their order (`good game` matches
///   "good game" - the search before operators did the same with the
///   whole field); a `"quoted phrase"` is a phrase of its own. A phrase
///   matches the author's names or the message, case-insensitively.
/// - Only the known operators are operators: `https://…`, `12:30` or
///   `has:emote` stay plain text. A `from:` without a name yet is left
///   out (still typing).
library;

import 'chat_url_pattern.dart';

enum ChatSearchTokenKind { text, from, hasLink, firstMessage, deleted }

/// One part of the query as typed: its kind, its value (the names of a
/// `from:`, the phrase of a text part) and where it sits in the source
/// (for the sheet's chips, which remove it from the field).
class ChatSearchToken {
  final ChatSearchTokenKind kind;

  /// `from:` names (lower-cased, `@` stripped) - empty for other kinds.
  final List<String> names;

  /// A text part's phrase as typed - null for operators.
  final String? phrase;

  /// The token's range in the source text.
  final int start;
  final int end;

  const ChatSearchToken({
    required this.kind,
    required this.start,
    required this.end,
    this.names = const [],
    this.phrase,
  });

  bool get isOperator => this.kind != ChatSearchTokenKind.text;
}

/// What a message offers the matcher. [authorNames]: every name the
/// author goes by on the platform (Twitch login + display name).
class ChatSearchCandidate {
  final List<String?> authorNames;
  final String content;
  final bool isFirstMessage;
  final bool isDeleted;

  const ChatSearchCandidate({
    required this.authorNames,
    required this.content,
    this.isFirstMessage = false,
    this.isDeleted = false,
  });
}

/// The operators the sheet offers while the field is empty, in order.
const List<String> kChatSearchOperatorHints = [
  'from:',
  'has:link',
  'is:first-msg',
  'is:deleted',
];

class ChatSearchQuery {
  final String source;
  final List<ChatSearchToken> tokens;

  /// Any of these names (`from:`; several `from:` parts all have to hold).
  final List<Set<String>> fromNames;
  final bool hasLink;
  final bool firstMessage;
  final bool deleted;

  /// Lower-cased phrases, every one has to match.
  final List<String> phrases;

  const ChatSearchQuery._({
    required this.source,
    required this.tokens,
    required this.fromNames,
    required this.hasLink,
    required this.firstMessage,
    required this.deleted,
    required this.phrases,
  });

  static const ChatSearchQuery empty = ChatSearchQuery._(
    source: '',
    tokens: [],
    fromNames: [],
    hasLink: false,
    firstMessage: false,
    deleted: false,
    phrases: [],
  );

  /// Nothing to search for (only whitespace).
  bool get isEmpty =>
      this.fromNames.isEmpty &&
      !this.hasLink &&
      !this.firstMessage &&
      !this.deleted &&
      this.phrases.isEmpty;

  /// The operator parts, in the order typed (the sheet's chips).
  List<ChatSearchToken> get operators => [
    for (final token in this.tokens)
      if (token.isOperator) token,
  ];

  static ChatSearchQuery parse(String source) {
    /// Typographic double quotes count as `"` (iOS Smart Punctuation,
    /// pasted text) - one UTF-16 unit for one, so the chips' ranges into
    /// [source] hold
    final input = source.replaceAllMapped(_kTypographicQuotes, (_) => '"');
    final tokens = <ChatSearchToken>[];
    final length = input.length;
    var i = 0;
    bool isSpace(int at) => _isChatSearchSpace(input.codeUnitAt(at));

    /// Index after the quote that closes the one at [open] (the end of
    /// the input when it isn't closed yet - still typing)
    int closeQuote(int open) {
      final close = input.indexOf('"', open + 1);
      return close < 0 ? length : close + 1;
    }

    String unquote(String raw) {
      var value = raw;
      if (value.startsWith('"')) value = value.substring(1);
      if (value.endsWith('"')) value = value.substring(0, value.length - 1);
      return value;
    }

    while (i < length) {
      if (isSpace(i)) {
        i++;
        continue;
      }
      final start = i;
      if (input.codeUnitAt(i) == 0x22 /* " */ ) {
        i = closeQuote(i);
        final phrase = unquote(input.substring(start, i)).trim();
        if (phrase.isNotEmpty) {
          tokens.add(
            ChatSearchToken(
              kind: ChatSearchTokenKind.text,
              phrase: phrase,
              start: start,
              end: i,
            ),
          );
        }
        continue;
      }
      while (i < length && !isSpace(i)) {
        /// `from:"Big Spender"` - the quoted value runs past spaces
        if (input.codeUnitAt(i) == 0x22 &&
            input.substring(start, i).toLowerCase() == 'from:') {
          i = closeQuote(i);
          break;
        }
        i++;
      }
      final word = input.substring(start, i);
      if (_classify(word, start, i) case final token?) tokens.add(token);
    }

    final fromNames = <Set<String>>[];
    var hasLink = false;
    var firstMessage = false;
    var deleted = false;
    final phrases = <String>[];
    final plain = <String>[];
    for (final token in tokens) {
      switch (token.kind) {
        case ChatSearchTokenKind.from:
          fromNames.add(token.names.toSet());
        case ChatSearchTokenKind.hasLink:
          hasLink = true;
        case ChatSearchTokenKind.firstMessage:
          firstMessage = true;
        case ChatSearchTokenKind.deleted:
          deleted = true;
        case ChatSearchTokenKind.text:
          final phrase = token.phrase!;
          if (input.codeUnitAt(token.start) == 0x22) {
            phrases.add(phrase.toLowerCase());
          } else {
            plain.add(phrase);
          }
      }
    }
    if (plain.isNotEmpty) phrases.insert(0, plain.join(' ').toLowerCase());
    return ChatSearchQuery._(
      source: source,
      tokens: tokens,
      fromNames: fromNames,
      hasLink: hasLink,
      firstMessage: firstMessage,
      deleted: deleted,
      phrases: phrases,
    );
  }

  static ChatSearchToken? _classify(String word, int start, int end) {
    final lower = word.toLowerCase();
    ChatSearchToken operator(ChatSearchTokenKind kind) =>
        ChatSearchToken(kind: kind, start: start, end: end);
    switch (lower) {
      case 'has:link':
        return operator(ChatSearchTokenKind.hasLink);
      case 'is:first-msg':
        return operator(ChatSearchTokenKind.firstMessage);
      case 'is:deleted':
        return operator(ChatSearchTokenKind.deleted);
    }
    if (lower.startsWith('from:')) {
      var value = word.substring(5);
      if (value.startsWith('"')) {
        value = value.substring(1);
        if (value.endsWith('"')) value = value.substring(0, value.length - 1);
      }
      final names = [
        for (final name in value.split(','))
          if (normalizeChatSearchName(name) case final normalized
              when normalized.isNotEmpty)
            normalized,
      ];
      if (names.isNotEmpty) {
        return ChatSearchToken(
          kind: ChatSearchTokenKind.from,
          names: names,
          start: start,
          end: end,
        );
      }

      /// `from:` still waiting for its name (the hint chip puts it in the
      /// field): nothing to search yet - not the literal text "from:"
      return null;
    }
    return ChatSearchToken(
      kind: ChatSearchTokenKind.text,
      phrase: word,
      start: start,
      end: end,
    );
  }

  /// The source without [token] (a chip's ✕), the gap it leaves closed.
  String without(ChatSearchToken token) {
    final before = this.source.substring(0, token.start).trimRight();
    final after = this.source.substring(token.end).trimLeft();
    if (before.isEmpty) return after;
    if (after.isEmpty) return '$before ';
    return '$before $after';
  }

  /// Whether [candidate] satisfies every part. Cheap checks first; the
  /// link pattern runs last.
  bool matches(ChatSearchCandidate candidate) {
    if (this.isEmpty) return false;
    if (this.firstMessage && !candidate.isFirstMessage) return false;
    if (this.deleted && !candidate.isDeleted) return false;
    if (this.fromNames.isNotEmpty) {
      final names = {
        for (final name in candidate.authorNames)
          if (name != null) normalizeChatSearchName(name),
      };
      for (final anyOf in this.fromNames) {
        if (!anyOf.any(names.contains)) return false;
      }
    }
    if (this.phrases.isNotEmpty) {
      final content = candidate.content.toLowerCase();
      final authors = [
        for (final name in candidate.authorNames)
          if (name != null) name.toLowerCase(),
      ];
      for (final phrase in this.phrases) {
        if (!content.contains(phrase) &&
            !authors.any((author) => author.contains(phrase))) {
          return false;
        }
      }
    }
    if (this.hasLink && chatUrlMatches(candidate.content).isEmpty) {
      return false;
    }
    return true;
  }
}

/// `“ ” „ ‟` - each one UTF-16 unit, like the `"` it stands for.
final RegExp _kTypographicQuotes = RegExp('[\u201C\u201D\u201E\u201F]');

/// A separator between query parts: ASCII whitespace / controls and the
/// Unicode spaces (no-break, en / em / thin..., ideographic U+3000 of
/// CJK keyboards, line / paragraph separators, BOM).
bool _isChatSearchSpace(int unit) =>
    unit <= 0x20 ||
    unit == 0x85 ||
    unit == 0xA0 ||
    unit == 0x1680 ||
    (unit >= 0x2000 && unit <= 0x200A) ||
    unit == 0x2028 ||
    unit == 0x2029 ||
    unit == 0x202F ||
    unit == 0x205F ||
    unit == 0x3000 ||
    unit == 0xFEFF;

/// A name as `from:` compares it: trimmed, lower-cased, without a
/// leading `@` (YouTube handles, a typed `from:@name`).
String normalizeChatSearchName(String name) {
  var value = name.trim().toLowerCase();
  if (value.startsWith('@')) value = value.substring(1);
  return value;
}
