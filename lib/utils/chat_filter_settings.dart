/// The native chats' filter and highlight settings, parsed from the
/// settings box - shared by the timelines, the rows, chat search and the
/// mentions view ([ChatMentionsStore]), so a row is hidden or washed by
/// the same rule everywhere.
library;

import 'package:hive_ce/hive.dart';

import '../types/enums/settings_keys.dart';
import 'chat_highlight_helper.dart';
import 'chat_mute_helper.dart';

/// Filter / highlight settings shared by every native engine, parsed once
/// per timeline build (views) or row build (rows).
class ChatFilterSettings {
  final List<String> muteWords;

  /// Mute-word matches are censored to `***` instead of hiding the row.
  final bool muteReplace;
  final Set<String> highlightUsers;
  final Set<String> ignoredUsers;

  const ChatFilterSettings({
    required this.muteWords,
    required this.muteReplace,
    required this.highlightUsers,
    required this.ignoredUsers,
  });

  factory ChatFilterSettings.of(Box settings) => ChatFilterSettings(
    muteWords: parseChatHighlightKeywords(
      settings.get(SettingsKeys.ChatMuteWords.name, defaultValue: '') as String,
    ),
    muteReplace:
        settings.get(SettingsKeys.ChatMuteReplace.name, defaultValue: false) ==
        true,
    highlightUsers: parseChatUserList(
      settings.get(SettingsKeys.ChatHighlightUsers.name, defaultValue: '')
          as String,
    ),
    ignoredUsers: parseChatUserList(
      settings.get(SettingsKeys.ChatIgnoredUsers.name, defaultValue: '')
          as String,
    ),
  );

  /// Settings keys a timeline must rebuild on.
  static const List<SettingsKeys> keys = [
    SettingsKeys.ChatMuteWords,
    SettingsKeys.ChatMuteReplace,
    SettingsKeys.ChatHighlightUsers,
    SettingsKeys.ChatIgnoredUsers,
  ];

  /// Whether a message by [authorNames] with [content] is dropped from the
  /// timeline: an ignored author always, a mute-word match unless
  /// [muteReplace] censors it in place instead.
  bool hides(List<String?> authorNames, String content) =>
      chatAuthorInList(this.ignoredUsers, authorNames) ||
      (!this.muteReplace && chatContentIsMuted(content, this.muteWords));

  /// Text as rendered: censored when [muteReplace] is on.
  String display(String text) =>
      this.muteReplace ? censorChatContent(text, this.muteWords) : text;
}

/// The highlight settings ([SettingsKeys.ChatHighlightSelfMention],
/// [SettingsKeys.ChatHighlightKeywords], [SettingsKeys.ChatHighlightUsers])
/// parsed once - [match] is [chatHighlightMatch] over them.
class ChatHighlightRules {
  final bool selfMentionEnabled;
  final List<String> keywords;
  final Set<String> highlightUsers;

  const ChatHighlightRules({
    required this.selfMentionEnabled,
    required this.keywords,
    required this.highlightUsers,
  });

  factory ChatHighlightRules.of(Box settings) => ChatHighlightRules(
    selfMentionEnabled:
        settings.get(
          SettingsKeys.ChatHighlightSelfMention.name,
          defaultValue: true,
        ) !=
        false,
    keywords: parseChatHighlightKeywords(
      settings.get(SettingsKeys.ChatHighlightKeywords.name, defaultValue: '')
          as String,
    ),
    highlightUsers: parseChatUserList(
      settings.get(SettingsKeys.ChatHighlightUsers.name, defaultValue: '')
          as String,
    ),
  );

  /// Settings keys whose change can change a match.
  static const List<SettingsKeys> keys = [
    SettingsKeys.ChatHighlightSelfMention,
    SettingsKeys.ChatHighlightKeywords,
    SettingsKeys.ChatHighlightUsers,
  ];

  /// Whether any rule can match at all: self mentions on, or a keyword
  /// or highlighted user set.
  bool get anyEnabled =>
      this.selfMentionEnabled ||
      this.keywords.isNotEmpty ||
      this.highlightUsers.isNotEmpty;

  ChatHighlightMatch? match(
    String content, {
    required List<String?> selfNames,
    required List<String?> authorNames,
  }) => chatHighlightMatch(
    content,
    selfMentionEnabled: this.selfMentionEnabled,
    selfNames: selfNames,
    keywords: this.keywords,
    highlightUsers: this.highlightUsers,
    authorNames: authorNames,
  );
}
