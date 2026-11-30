import 'package:flutter_test/flutter_test.dart';
import 'package:obs_blade/utils/chat_highlight_helper.dart';

void main() {
  _regexAndUserListTests();
  _matchKindTests();

  group('parseChatHighlightKeywords', () {
    test('splits on newlines and commas, trims whitespace', () {
      expect(parseChatHighlightKeywords('  foo\nbar , baz\n\nqux  '), [
        'foo',
        'bar',
        'baz',
        'qux',
      ]);
    });

    test('drops empty entries', () {
      expect(parseChatHighlightKeywords('foo,,  ,\nbar'), ['foo', 'bar']);
    });

    test('dedupes case-insensitively, keeping first occurrence', () {
      expect(parseChatHighlightKeywords('Foo, bar, FOO, BAR, baz'), [
        'Foo',
        'bar',
        'baz',
      ]);
    });

    test('empty string yields an empty list', () {
      expect(parseChatHighlightKeywords(''), isEmpty);
    });
  });

  group('chatContentIsHighlighted', () {
    test('matches a self name case-insensitively when enabled', () {
      expect(
        chatContentIsHighlighted(
          'hey KOUNEX, nice stream',
          selfMentionEnabled: true,
          selfNames: ['kounex'],
          keywords: const [],
        ),
        isTrue,
      );
    });

    test('does not match a self name when disabled', () {
      expect(
        chatContentIsHighlighted(
          'hey kounex, nice stream',
          selfMentionEnabled: false,
          selfNames: ['kounex'],
          keywords: const [],
        ),
        isFalse,
      );
    });

    test('ignores null/blank self names', () {
      expect(
        chatContentIsHighlighted(
          'hello world',
          selfMentionEnabled: true,
          selfNames: [null, '', '   '],
          keywords: const [],
        ),
        isFalse,
      );
    });

    test('matches a configured keyword regardless of self-mention toggle', () {
      expect(
        chatContentIsHighlighted(
          'anyone seen my GIVEAWAY post?',
          selfMentionEnabled: false,
          selfNames: const [],
          keywords: const ['giveaway'],
        ),
        isTrue,
      );
    });

    test('matches as a substring, not a whole word', () {
      expect(
        chatContentIsHighlighted(
          'kounexFan99 says hi',
          selfMentionEnabled: true,
          selfNames: ['kounex'],
          keywords: const [],
        ),
        isTrue,
      );
    });

    test('empty content never matches', () {
      expect(
        chatContentIsHighlighted(
          '',
          selfMentionEnabled: true,
          selfNames: ['kounex'],
          keywords: const ['kounex'],
        ),
        isFalse,
      );
    });

    test('no match when neither self names nor keywords are present', () {
      expect(
        chatContentIsHighlighted(
          'just a regular message',
          selfMentionEnabled: true,
          selfNames: ['kounex'],
          keywords: const ['giveaway'],
        ),
        isFalse,
      );
    });
  });
}

void _regexAndUserListTests() {
  group('regex entries', () {
    test('/pattern/ matches as a case-insensitive regex', () {
      expect(chatKeywordMatches('/^!drop/', '!DROP now', '!drop now'), isTrue);
      expect(chatKeywordMatches('/^!drop/', 'no !drop', 'no !drop'), isFalse);
    });

    test('an invalid pattern never matches and never throws', () {
      expect(
        chatKeywordMatches('/(unclosed/', '(unclosed', '(unclosed'),
        isFalse,
      );
    });

    test('plain entries stay substrings', () {
      expect(chatKeywordMatches('/', 'a/b', 'a/b'), isTrue);
    });

    test('highlight keywords accept regex', () {
      expect(
        chatContentIsHighlighted(
          'Giveaway starts',
          selfMentionEnabled: false,
          selfNames: const [],
          keywords: const ['/give(away|aways)/'],
        ),
        isTrue,
      );
    });
  });

  group('user lists', () {
    test('parse normalizes case and @', () {
      expect(parseChatUserList('@Alice, bob\n  CAROL '), {
        'alice',
        'bob',
        'carol',
      });
    });

    test('chatAuthorInList checks every name', () {
      final users = parseChatUserList('tanaka_1');
      expect(chatAuthorInList(users, ['田中', 'tanaka_1']), isTrue);
      expect(chatAuthorInList(users, [null, 'someone']), isFalse);
    });

    test('toggle adds, then removes, keeping other entries', () {
      final added = toggleChatUserListEntry('alice\nbob', 'Carol');
      expect(parseChatUserList(added), {'alice', 'bob', 'carol'});
      final removed = toggleChatUserListEntry(added, '@BOB');
      expect(removed, 'alice\nCarol');
    });
  });
}

/// [chatHighlightMatch]: the one rule the rows and the mentions view share,
/// telling a mention (own name) from a highlight (keyword / user).
void _matchKindTests() {
  ChatHighlightMatch? match(
    String content, {
    bool selfMention = true,
    List<String> keywords = const [],
    Set<String> users = const {},
    List<String?> authors = const ['viewer'],
  }) => chatHighlightMatch(
    content,
    selfMentionEnabled: selfMention,
    selfNames: const ['kounex', null, ''],
    keywords: keywords,
    highlightUsers: users,
    authorNames: authors,
  );

  group('chatHighlightMatch', () {
    test('own name is a mention, not a highlight', () {
      final result = match('hey @Kounex');
      expect(result?.mention, isTrue);
      expect(result?.highlight, isFalse);
    });

    test('a keyword or a highlighted author is a highlight', () {
      expect(match('giveaway time', keywords: ['giveaway'])?.highlight, isTrue);
      expect(match('giveaway time', keywords: ['giveaway'])?.mention, isFalse);
      expect(
        match('hello', users: {'friend'}, authors: ['x', 'Friend'])?.highlight,
        isTrue,
      );
    });

    test('both at once', () {
      final result = match('kounex giveaway', keywords: ['giveaway']);
      expect(result?.mention, isTrue);
      expect(result?.highlight, isTrue);
    });

    test('self mentions off: the name alone is no match', () {
      expect(match('hey kounex', selfMention: false), isNull);
      expect(match('nothing here'), isNull);
    });

    test('a highlighted author matches an empty message too', () {
      expect(match('', users: {'viewer'})?.highlight, isTrue);
      expect(match(''), isNull);
    });
  });
}
