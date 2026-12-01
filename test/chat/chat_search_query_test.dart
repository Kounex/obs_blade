import 'package:flutter_test/flutter_test.dart';
import 'package:obs_blade/utils/chat_search_query.dart';

ChatSearchCandidate msg(
  String content, {
  List<String?> authors = const ['viewer', 'Viewer'],
  bool first = false,
  bool deleted = false,
}) => ChatSearchCandidate(
  authorNames: authors,
  content: content,
  isFirstMessage: first,
  isDeleted: deleted,
);

bool hit(String query, ChatSearchCandidate candidate) =>
    ChatSearchQuery.parse(query).matches(candidate);

void main() {
  group('plain text (the search before operators)', () {
    test('matches content case-insensitively', () {
      expect(hit('GIVEAWAY', msg('check out my giveaway')), isTrue);
    });

    test('matches an author name', () {
      expect(hit('kounex', msg('hello', authors: ['Kounex'])), isTrue);
    });

    test('a substring, not a whole word', () {
      expect(hit('give', msg('giveaway time')), isTrue);
    });

    test('no match when neither author nor content contains it', () {
      expect(hit('giveaway', msg('just a regular message')), isFalse);
    });

    test('blank never matches and is empty', () {
      expect(ChatSearchQuery.parse('   ').isEmpty, isTrue);
      expect(hit('   ', msg('hello')), isFalse);
    });

    test('surrounding whitespace is ignored', () {
      expect(hit('  giveaway  ', msg('my giveaway')), isTrue);
    });

    test('plain words are one phrase in their order', () {
      expect(hit('good game', msg('that was a good game')), isTrue);
      expect(hit('game good', msg('that was a good game')), isFalse);
    });

    test('quoted phrases are ANDed', () {
      expect(hit('"good" "game"', msg('game was good')), isTrue);
      expect(hit('"good" "lost"', msg('game was good')), isFalse);
    });

    test('an unclosed quote still searches what is typed', () {
      expect(hit('"good ga', msg('good game')), isTrue);
    });

    test('colons that are not operators stay text', () {
      expect(ChatSearchQuery.parse('https://example.com').operators, isEmpty);
      expect(
        hit('https://example.com', msg('see https://example.com/x')),
        isTrue,
      );
      expect(hit('12:30', msg('starts at 12:30')), isTrue);
      expect(hit('has:emote', msg('it has:emote here')), isTrue);
      expect(ChatSearchQuery.parse('from:').operators, isEmpty);
    });

    test('a from: without its name yet searches nothing', () {
      expect(ChatSearchQuery.parse('from:').isEmpty, isTrue);
      expect(ChatSearchQuery.parse('from: ').isEmpty, isTrue);
      expect(ChatSearchQuery.parse('gg from:').phrases, ['gg']);
    });
  });

  group('from:', () {
    test('whole name, case-insensitive, any of the author names', () {
      expect(hit('from:VIEWER', msg('hi')), isTrue);
      expect(hit('from:view', msg('hi')), isFalse);
      expect(
        hit('from:kounex', msg('hi', authors: ['kounex', 'Kounex'])),
        isTrue,
      );
    });

    test('a leading @ is ignored on both sides', () {
      expect(hit('from:@viewer', msg('hi')), isTrue);
      expect(
        hit('from:bigspender', msg('hi', authors: ['@BigSpender'])),
        isTrue,
      );
    });

    test('a comma list is any of them', () {
      expect(hit('from:a,viewer', msg('hi')), isTrue);
      expect(hit('from:a,b', msg('hi')), isFalse);
    });

    test('two from: parts both have to hold', () {
      expect(hit('from:viewer from:other', msg('hi')), isFalse);
    });

    test('a quoted name with spaces (YouTube)', () {
      final query = ChatSearchQuery.parse('from:"Big Spender" thanks');
      expect(query.operators.single.names, ['big spender']);
      expect(query.matches(msg('thanks!', authors: ['Big Spender'])), isTrue);
      expect(query.matches(msg('thanks!', authors: ['Big'])), isFalse);
    });

    test('combines with text', () {
      expect(hit('from:viewer hello', msg('hello there')), isTrue);
      expect(hit('from:viewer bye', msg('hello there')), isFalse);
    });
  });

  group('flags', () {
    test('has:link', () {
      expect(hit('has:link', msg('go to twitch.tv/foo')), isTrue);
      expect(hit('has:link', msg('look at clip.mp4')), isFalse);
      expect(hit('has:link', msg('no links')), isFalse);
    });

    test('is:first-msg', () {
      expect(hit('is:first-msg', msg('hi', first: true)), isTrue);
      expect(hit('is:first-msg', msg('hi')), isFalse);
    });

    test('is:deleted', () {
      expect(hit('is:deleted', msg('spam', deleted: true)), isTrue);
      expect(hit('is:deleted', msg('spam')), isFalse);
    });

    test('operators are case-insensitive and ANDed', () {
      final query = ChatSearchQuery.parse('IS:DELETED from:viewer has:link');
      expect(query.operators, hasLength(3));
      expect(query.matches(msg('x.com/a', deleted: true)), isTrue);
      expect(query.matches(msg('x.com/a')), isFalse);
      expect(query.matches(msg('nothing', deleted: true)), isFalse);
    });

    test('an operator alone is a valid query', () {
      expect(ChatSearchQuery.parse('is:deleted').isEmpty, isFalse);
    });
  });

  group('chips', () {
    test('operators in typed order with their ranges', () {
      final query = ChatSearchQuery.parse('hey from:a is:deleted');
      expect(query.operators.map((t) => t.kind), [
        ChatSearchTokenKind.from,
        ChatSearchTokenKind.deleted,
      ]);
    });

    test('removing a chip closes the gap', () {
      final query = ChatSearchQuery.parse('hey from:a is:deleted');
      expect(query.without(query.operators.first), 'hey is:deleted');
      expect(query.without(query.operators.last), 'hey from:a ');
      final only = ChatSearchQuery.parse('has:link');
      expect(only.without(only.operators.single), '');
    });
  });

  /// Review 2026-12-01: iOS Smart Punctuation types curly quotes, CJK
  /// keyboards an ideographic space - both broke quoted queries.
  group('typed on a phone', () {
    test('curly and low-9 quotes work like "', () {
      expect(hit('“good game”', msg('that was a good game')), isTrue);
      expect(hit('„good game“', msg('that was a good game')), isTrue);
      expect(hit('‟good” “lost”', msg('good game')), isFalse);
      final query = ChatSearchQuery.parse('from:“Big Spender” thanks');
      expect(query.operators.single.names, ['big spender']);
      expect(query.matches(msg('thanks!', authors: ['Big Spender'])), isTrue);
    });

    test('the chips keep their ranges in the typed text', () {
      const typed = '“gg” from:“Big Spender” is:deleted';
      final query = ChatSearchQuery.parse(typed);
      expect(query.source, typed);
      expect(query.without(query.operators.first), '“gg” is:deleted');
    });

    test('Unicode spaces separate parts', () {
      for (final space in ['　', ' ', ' ', ' ']) {
        final query = ChatSearchQuery.parse('from:viewer${space}is:deleted');
        expect(
          query.operators,
          hasLength(2),
          reason: space.codeUnits.first.toRadixString(16),
        );
        expect(query.matches(msg('x', deleted: true)), isTrue);
      }
      expect(hit('good　game', msg('good game')), isTrue);
    });
  });
}
