import 'package:flutter_test/flutter_test.dart';
import 'package:obs_blade/types/classes/youtube/youtube_chat_message.dart';

void main() {
  test('an @handle display name is the mention handle', () {
    expect(youTubeMentionHandle('@Team_Snoopy_273'), '@Team_Snoopy_273');
    expect(youTubeMentionHandle(' @kou.nex '), '@kou.nex');
  });

  test('plain display names never become a handle', () {
    /// `@Big Spender` would tag `@Big`; `@Remy` could be someone else
    expect(youTubeMentionHandle('Big Spender'), isNull);
    expect(youTubeMentionHandle('Remy'), isNull);
  });

  test('whitespace, a bare @ and missing names give no handle', () {
    expect(youTubeMentionHandle('@Big Spender'), isNull);
    expect(youTubeMentionHandle('@'), isNull);
    expect(youTubeMentionHandle(''), isNull);
    expect(youTubeMentionHandle(null), isNull);
  });

  test('an author-less row ("Live chat has ended") has no handle', () {
    final ended = YouTubeChatMessage(
      id: 'end',
      snippet: YouTubeChatMessageSnippet(
        type: YouTubeChatMessageType.chatEnded,
        publishedAt: DateTime.utc(2026, 11, 30),
      ),
    );
    expect(ended.mentionHandle, isNull);
  });
}
