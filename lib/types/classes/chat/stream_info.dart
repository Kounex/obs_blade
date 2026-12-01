/// Platform-neutral shapes of the stream info sheet (title, category,
/// marker) - each platform's service maps its own answers into these.
library;

import 'dart:convert';

/// A game / category a stream can be filed under (Twitch `game_id`,
/// Kick `category_id`). [id] is a string on every platform (Kick's
/// integer ids are stringified) so the sheet doesn't care.
class StreamCategory {
  final String id;
  final String name;

  /// Box art / thumbnail, when the platform sends one
  final String? imageUrl;

  const StreamCategory({required this.id, required this.name, this.imageUrl});

  @override
  bool operator ==(Object other) =>
      other is StreamCategory && other.id == this.id;

  @override
  int get hashCode => this.id.hashCode;
}

/// The own channel's stream info as the platform has it now. The extra
/// fields are null when the platform doesn't have them or its answer
/// didn't say (a missing key) - not the same as an empty list.
class StreamInfoSnapshot {
  final String title;

  /// Null when the channel has none set (Twitch: empty `game_id`)
  final StreamCategory? category;

  /// Null when the platform's answer didn't say
  final bool? isLive;

  /// The channel's tags in the platform's order (Twitch `tags`, Kick
  /// `stream.custom_tags`)
  final List<String>? tags;

  /// Ids of the content classification labels on the channel (Twitch
  /// `content_classification_labels`), including ones the user can't set
  final Set<String>? contentLabels;

  /// Twitch `is_branded_content`
  final bool? brandedContent;

  /// The stream's description (YouTube `snippet.description`)
  final String? description;

  const StreamInfoSnapshot({
    required this.title,
    this.category,
    this.isLive,
    this.tags,
    this.contentLabels,
    this.brandedContent,
    this.description,
  });

  /// A copy with [isLive] replaced, every other field kept
  StreamInfoSnapshot withLive(bool? isLive) => StreamInfoSnapshot(
    title: this.title,
    category: this.category,
    isLive: isLive,
    tags: this.tags,
    contentLabels: this.contentLabels,
    brandedContent: this.brandedContent,
    description: this.description,
  );

  /// What the platform has after [edit] went through: every field the
  /// edit sent replaces this one's. [StreamInfoEdit.contentLabels] holds
  /// only the labels the user can set - [settableLabels] are replaced by
  /// it, the others (Twitch's `MatureGame`, set by the category) stay.
  StreamInfoSnapshot applying(
    StreamInfoEdit edit, {
    Set<String> settableLabels = const {},
  }) => StreamInfoSnapshot(
    title: edit.title ?? this.title,
    category: edit.category ?? this.category,
    isLive: this.isLive,
    tags: edit.tags ?? this.tags,
    contentLabels: edit.contentLabels == null
        ? this.contentLabels
        : {
            ...?this.contentLabels?.where((id) => !settableLabels.contains(id)),
            ...edit.contentLabels!,
          },
    brandedContent: edit.brandedContent ?? this.brandedContent,
    description: edit.description ?? this.description,
  );
}

/// One save of the stream info sheet: only the fields the user changed,
/// null for the ones to leave alone (an empty [tags] list clears them).
/// Each backend sends it as one request.
class StreamInfoEdit {
  final String? title;
  final StreamCategory? category;
  final List<String>? tags;

  /// The settable labels that should be on after the save (the full set,
  /// not a diff - the backend says which of its labels are off)
  final Set<String>? contentLabels;
  final bool? brandedContent;
  final String? description;

  const StreamInfoEdit({
    this.title,
    this.category,
    this.tags,
    this.contentLabels,
    this.brandedContent,
    this.description,
  });

  bool get isEmpty =>
      this.title == null &&
      this.category == null &&
      this.tags == null &&
      this.contentLabels == null &&
      this.brandedContent == null &&
      this.description == null;

  @override
  String toString() =>
      'StreamInfoEdit(${[if (this.title != null) 'title', if (this.category != null) 'category', if (this.tags != null) 'tags', if (this.contentLabels != null) 'contentLabels', if (this.brandedContent != null) 'brandedContent', if (this.description != null) 'description'].join(', ')})';
}

/// How the sheet offers the category: not at all, a search over the
/// platform's catalogue (Twitch games, Kick categories) or a pick from a
/// short list the platform hands out whole (YouTube's video categories)
enum StreamCategoryInput { none, search, list }

/// A platform's tag rules for the tags editor: what one tag may be and how
/// many fit. [tagRule] / [listRule] add the platform's own rules (Twitch:
/// letters and numbers only; YouTube: a total length) and return the
/// user-facing reason, null when the tag / list is fine.
class StreamTagRules {
  /// The platform's name in messages ("Twitch")
  final String platform;

  /// Tags per channel, null when the platform documents no count
  final int? maxCount;

  /// Characters per tag, null when the platform documents none
  final int? maxLength;
  final String? Function(String tag)? tagRule;
  final String? Function(List<String> tags)? listRule;

  /// A length budget for the whole list (YouTube: 500), counted by
  /// [totalOf] - the editor shows what's left. Null: no budget
  final int? maxTotal;
  final int Function(List<String> tags)? totalOf;

  const StreamTagRules({
    required this.platform,
    this.maxCount,
    this.maxLength,
    this.tagRule,
    this.listRule,
    this.maxTotal,
    this.totalOf,
  });

  /// Tags are told apart without case (Twitch and Kick show one per word)
  static bool same(String a, String b) => a.toLowerCase() == b.toLowerCase();

  /// Why [raw] (trimmed) can't be added to [current]; null when it can
  String? problemAdding(String raw, List<String> current) {
    final tag = raw.trim();
    if (tag.isEmpty) return 'Type a tag first';
    if (current.any((other) => same(other, tag))) {
      return '"$tag" is already a tag';
    }
    final maxCount = this.maxCount;
    if (maxCount != null && current.length >= maxCount) {
      return '$platform takes up to $maxCount tags - remove one first';
    }
    final maxLength = this.maxLength;
    if (maxLength != null && tag.runes.length > maxLength) {
      return '$platform tags are up to $maxLength characters';
    }
    return this.tagRule?.call(tag) ?? this.listRule?.call([...current, tag]);
  }

  /// Why [tags] can't be saved as they are; null when they can
  String? listProblem(List<String> tags) {
    final maxCount = this.maxCount;
    if (maxCount != null && tags.length > maxCount) {
      return '$platform takes up to $maxCount tags';
    }
    return this.listRule?.call(tags);
  }
}

/// A content classification label the platform offers (Twitch CCLs):
/// its id on the wire and the platform's own name and description.
/// [settable] is false for labels the platform sets itself (Twitch's
/// `MatureGame`, from the category's rating).
class StreamContentLabel {
  final String id;
  final String name;

  /// A word or two for one-line summaries ("Profanity"); [name] when null
  final String? shortName;
  final String description;
  final bool settable;

  const StreamContentLabel({
    required this.id,
    required this.name,
    this.shortName,
    required this.description,
    this.settable = true,
  });

  String get short => this.shortName ?? this.name;
}

/// The one-line state of the settable labels in [on]: "none", their
/// short names ("Gambling, Profanity") while that stays short, else "3 on".
String contentLabelsSummary(List<StreamContentLabel> options, Set<String> on) {
  final names = [
    for (final label in options)
      if (label.settable && on.contains(label.id)) label.short,
  ];
  if (names.isEmpty) return 'none';
  final joined = names.join(', ');
  return names.length > 2 || joined.length > 28 ? '${names.length} on' : joined;
}

/// Why a stream info call failed, in the user's terms. Each platform
/// classifies its own answers (status + documented message) into these.
enum StreamToolFailure {
  /// 401 again after a forced token refresh (scope missing from the
  /// grant, or revoked), Kick's 403 on its own channel - a new sign-in.
  signInAgain,

  /// Twitch marker 404 "not streaming live".
  notLive,

  /// Twitch marker 404 "hasn't enabled video on demand (VOD)".
  noVod,

  /// Twitch marker 404 "not available during the first few seconds".
  tooEarly,

  /// Twitch marker 400 "streaming a rerun or a premiere".
  rerunOrPremiere,

  /// 400 the platform explains in [StreamToolException.detail].
  invalid,

  /// 404 without a known meaning.
  notFound,

  /// 429.
  rateLimited,

  /// YouTube's daily Data API quota is used up (`quotaExceeded`) - back
  /// after midnight Pacific time.
  quotaExceeded,

  /// Offline, 5xx, anything else.
  failed,
}

class StreamToolException implements Exception {
  final StreamToolFailure kind;

  /// The platform's own message (Helix `message`), when it sent one
  final String? detail;

  const StreamToolException(this.kind, {this.detail});

  @override
  String toString() =>
      'StreamToolException: ${this.kind.name}${this.detail != null ? ' (${this.detail})' : ''}';
}

/// The `message` of a JSON error body (`{"message": "..."}` - Helix and
/// Kick's `httpx.Response` both use it); the raw text when it isn't JSON,
/// empty for no body.
String streamToolErrorMessage(Object? body) {
  if (body is! String || body.isEmpty) return '';
  try {
    final decoded = json.decode(body);
    if (decoded is Map && decoded['message'] is String) {
      return decoded['message'] as String;
    }
    return '';
  } catch (_) {
    /// Not JSON - a proxy's HTML page says nothing useful, plain text may
    return body.trimLeft().startsWith('<') ? '' : body;
  }
}
