import 'package:hive_ce/hive.dart';

import '../models/enums/chat_type.dart';
import '../types/enums/hive_keys.dart';
import '../types/enums/settings_keys.dart';
import 'general_helper.dart';

/// Timeout presets every native mod sheet offers (Twitch / Kick / YouTube,
/// combined chat too), stored as seconds in [SettingsKeys.ChatTimeoutPresets]
/// and edited in native chat options → Timeout presets.
///
/// Each platform hides the presets it can't send ([chatTimeoutPresetIssue])
/// instead of rounding them: the confirm says "Timeout X for <label>", so
/// what goes out must be exactly that.

/// The list the mod sheets had built in before presets were editable
/// (Twitch and Kick: all eight; YouTube had five of them - it now shows
/// 30 minutes and 12 hours too)
const List<int> kChatTimeoutPresetsDefault = [
  60,
  300,
  600,
  1800,
  3600,
  43200,
  86400,
  604800,
];

/// Longest preset the editor takes: Twitch's maximum (2 weeks) - the
/// longest any platform allows. Longer is a ban.
const int kChatTimeoutPresetMaxSeconds = 1209600;

/// More rows than this stop being a quick pick
const int kChatTimeoutPresetsMaxCount = 12;

/// What each platform accepts for a timeout, from its API reference
/// (fetched 2026-11-30):
/// - Twitch `POST /helix/moderation/bans` `duration`: seconds,
///   1 - 1,209,600.
/// - Kick `POST /public/v1/moderation/bans` `duration`: minutes,
///   1 - 10080 - so whole minutes, 1 minute to 7 days.
/// - YouTube `liveChatBans.insert` `banDurationSeconds`: no documented
///   minimum or maximum (default 300). The app caps it at 24 hours, the
///   longest it has sent so far - longer is unverified, and every
///   attempt costs 200 quota units.
class ChatTimeoutLimit {
  final int minSeconds;
  final int maxSeconds;

  /// The API takes minutes - a preset must be a whole number of them
  final bool wholeMinutes;

  /// The cap is the app's choice, not the platform's documented one
  final bool appCap;

  const ChatTimeoutLimit({
    required this.minSeconds,
    required this.maxSeconds,
    this.wholeMinutes = false,
    this.appCap = false,
  });
}

const Map<ChatType, ChatTimeoutLimit> kChatTimeoutLimits = {
  ChatType.Twitch: ChatTimeoutLimit(minSeconds: 1, maxSeconds: 1209600),
  ChatType.Kick: ChatTimeoutLimit(
    minSeconds: 60,
    maxSeconds: 10080 * 60,
    wholeMinutes: true,
  ),
  ChatType.YouTube: ChatTimeoutLimit(
    minSeconds: 1,
    maxSeconds: 86400,
    appCap: true,
  ),
};

/// The platforms with a native mod sheet, in the order hints name them
const List<ChatType> kChatTimeoutPlatforms = [
  ChatType.Twitch,
  ChatType.Kick,
  ChatType.YouTube,
];

/// Why [platform] can't send a [seconds] timeout ("over 7 days", "whole
/// minutes only"), null when it can. Unknown platforms: null.
String? chatTimeoutPresetIssue(ChatType platform, int seconds) {
  final limit = kChatTimeoutLimits[platform];
  if (limit == null) return null;
  if (limit.wholeMinutes && seconds % 60 != 0) return 'whole minutes only';
  if (seconds < limit.minSeconds) {
    return 'at least ${formatChatTimeoutDuration(limit.minSeconds)}';
  }
  if (seconds > limit.maxSeconds) {
    return 'over ${formatChatTimeoutDuration(limit.maxSeconds)}';
  }
  return null;
}

/// What [platform] takes, for copy: "whole minutes, 1 minute to 1 week"
String chatTimeoutLimitText(ChatType platform) {
  final limit = kChatTimeoutLimits[platform];
  if (limit == null) return '';
  final range =
      '${formatChatTimeoutDuration(limit.minSeconds)} to '
      '${formatChatTimeoutDuration(limit.maxSeconds)}';
  if (limit.wholeMinutes) return 'whole minutes, $range';
  if (limit.appCap) {
    return 'up to ${formatChatTimeoutDuration(limit.maxSeconds)} in OBS Blade';
  }
  return range;
}

/// [presets] that [platform] can send, in order
List<int> chatTimeoutPresetsFor(ChatType platform, List<int> presets) => [
  for (final seconds in presets)
    if (chatTimeoutPresetIssue(platform, seconds) == null) seconds,
];

/// Short "where it's hidden" line for the editor, e.g. "Not on Kick (over
/// 7 days) or YouTube (over 24 hours)" - null when every platform takes it
String? chatTimeoutPresetHint(int seconds) {
  final parts = [
    for (final platform in kChatTimeoutPlatforms)
      if (chatTimeoutPresetIssue(platform, seconds) case final issue?)
        '${platform.text} ($issue)',
  ];
  if (parts.isEmpty) return null;
  final joined = parts.length == 1
      ? parts.single
      : '${parts.sublist(0, parts.length - 1).join(', ')} or ${parts.last}';
  return 'Not on $joined';
}

/// Units the editor offers, with their size in seconds
enum ChatTimeoutUnit {
  seconds(1, 'Seconds'),
  minutes(60, 'Minutes'),
  hours(3600, 'Hours'),
  days(86400, 'Days');

  /// One of this unit, in seconds
  final int size;
  final String label;

  const ChatTimeoutUnit(this.size, this.label);
}

/// "1 minute", "90 minutes", "24 hours", "2 days", "1 week": the largest
/// unit that divides [seconds] evenly - except that a day stays "24
/// hours", the label the presets always had (days start at 2).
String formatChatTimeoutDuration(int seconds) {
  String plural(int n, String unit) => n == 1 ? '1 $unit' : '$n ${unit}s';
  if (seconds > 0 && seconds % 604800 == 0) {
    return plural(seconds ~/ 604800, 'week');
  }
  if (seconds > 86400 && seconds % 86400 == 0) {
    return plural(seconds ~/ 86400, 'day');
  }
  if (seconds > 0 && seconds % 3600 == 0) {
    return plural(seconds ~/ 3600, 'hour');
  }
  if (seconds > 0 && seconds % 60 == 0) {
    return plural(seconds ~/ 60, 'minute');
  }
  return plural(seconds, 'second');
}

/// Seconds from [raw] ("60,300,600"): blanks, non-numbers, values out of
/// 1 s - [kChatTimeoutPresetMaxSeconds] and repeats are dropped, at most
/// [kChatTimeoutPresetsMaxCount] kept. Null or nothing usable =
/// [kChatTimeoutPresetsDefault] - the sheets never get an empty list.
List<int> parseChatTimeoutPresets(Object? raw) {
  if (raw is! String) return List.of(kChatTimeoutPresetsDefault);
  final presets = <int>[];
  for (final part in raw.split(',')) {
    final seconds = int.tryParse(part.trim());
    if (seconds == null ||
        seconds < 1 ||
        seconds > kChatTimeoutPresetMaxSeconds ||
        presets.contains(seconds)) {
      continue;
    }
    presets.add(seconds);
    if (presets.length == kChatTimeoutPresetsMaxCount) break;
  }
  return presets.isEmpty ? List.of(kChatTimeoutPresetsDefault) : presets;
}

String encodeChatTimeoutPresets(List<int> presets) => presets.join(',');

/// Why [seconds] can't be added to [presets], null when it can
String? chatTimeoutPresetAddError(int? seconds, List<int> presets) {
  if (seconds == null || seconds < 1) return 'Enter a duration';
  if (seconds > kChatTimeoutPresetMaxSeconds) {
    return 'Timeouts go up to '
        '${formatChatTimeoutDuration(kChatTimeoutPresetMaxSeconds)} - '
        'longer is a ban';
  }
  if (presets.contains(seconds)) return 'Already in the list';
  if (presets.length >= kChatTimeoutPresetsMaxCount) {
    return 'Up to $kChatTimeoutPresetsMaxCount presets';
  }
  return null;
}

/// [presets] with the row at [oldIndex] moved - [newIndex] as
/// `ReorderableListView.onReorder` reports it (the slot before the move)
List<int> reorderChatTimeoutPresets(
  List<int> presets,
  int oldIndex,
  int newIndex,
) {
  final next = List.of(presets);
  final moved = next.removeAt(oldIndex);
  next.insert(newIndex > oldIndex ? newIndex - 1 : newIndex, moved);
  return next;
}

/// The saved presets (defaults when unset, unreadable or the settings box
/// isn't open)
List<int> readChatTimeoutPresets() {
  if (!Hive.isBoxOpen(HiveKeys.Settings.name)) {
    return List.of(kChatTimeoutPresetsDefault);
  }
  try {
    return parseChatTimeoutPresets(
      Hive.box(
        HiveKeys.Settings.name,
      ).get(SettingsKeys.ChatTimeoutPresets.name),
    );
  } catch (e) {
    GeneralHelper.logFailure('Timeout presets load failed', e);
    return List.of(kChatTimeoutPresetsDefault);
  }
}

/// Saves [presets]; the editor and the sheets rebuild from the key
Future<void> writeChatTimeoutPresets(List<int> presets) async {
  try {
    await Hive.box(HiveKeys.Settings.name).put(
      SettingsKeys.ChatTimeoutPresets.name,
      encodeChatTimeoutPresets(presets),
    );
  } catch (e) {
    GeneralHelper.logFailure('Timeout presets save failed', e);
  }
}

/// Back to [kChatTimeoutPresetsDefault] (the key goes, so a later change
/// of the defaults reaches this install too)
Future<void> resetChatTimeoutPresets() async {
  try {
    await Hive.box(
      HiveKeys.Settings.name,
    ).delete(SettingsKeys.ChatTimeoutPresets.name);
  } catch (e) {
    GeneralHelper.logFailure('Timeout presets reset failed', e);
  }
}
