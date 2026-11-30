import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:obs_blade/models/enums/chat_type.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/utils/chat_timeout_presets.dart';

import '../persistence/support/hive_test_harness.dart';

void main() {
  group('formatChatTimeoutDuration', () {
    test('the default list keeps the labels the sheets always had', () {
      expect(kChatTimeoutPresetsDefault.map(formatChatTimeoutDuration), [
        '1 minute',
        '5 minutes',
        '10 minutes',
        '30 minutes',
        '1 hour',
        '12 hours',
        '24 hours',
        '1 week',
      ]);
    });

    test('largest unit that divides evenly, singular / plural', () {
      expect(formatChatTimeoutDuration(1), '1 second');
      expect(formatChatTimeoutDuration(45), '45 seconds');
      expect(formatChatTimeoutDuration(90), '90 seconds');
      expect(formatChatTimeoutDuration(5400), '90 minutes');
      expect(formatChatTimeoutDuration(7200), '2 hours');
      expect(formatChatTimeoutDuration(129600), '36 hours');
      expect(formatChatTimeoutDuration(172800), '2 days');
      expect(formatChatTimeoutDuration(864000), '10 days');
      expect(formatChatTimeoutDuration(1209600), '2 weeks');
    });
  });

  group('parseChatTimeoutPresets', () {
    test('unset or not a string = the defaults', () {
      expect(parseChatTimeoutPresets(null), kChatTimeoutPresetsDefault);
      expect(parseChatTimeoutPresets(42), kChatTimeoutPresetsDefault);
      expect(parseChatTimeoutPresets(const [60]), kChatTimeoutPresetsDefault);
    });

    test('nothing usable = the defaults, never an empty list', () {
      expect(parseChatTimeoutPresets(''), kChatTimeoutPresetsDefault);
      expect(parseChatTimeoutPresets(' , ,abc'), kChatTimeoutPresetsDefault);
      expect(
        parseChatTimeoutPresets('0,-5,9999999'),
        kChatTimeoutPresetsDefault,
      );
    });

    test('keeps order, drops junk, repeats and out-of-range values', () {
      expect(
        parseChatTimeoutPresets(' 600,abc,60,600,0,1209601,1209600, 90 '),
        [600, 60, 1209600, 90],
      );
    });

    test('caps the count', () {
      final raw = [for (var i = 1; i <= 20; i++) i * 60].join(',');
      expect(
        parseChatTimeoutPresets(raw),
        hasLength(kChatTimeoutPresetsMaxCount),
      );
    });

    test('encode round-trips', () {
      const presets = [90, 60, 86400];
      expect(
        parseChatTimeoutPresets(encodeChatTimeoutPresets(presets)),
        presets,
      );
    });
  });

  group('per-platform limits', () {
    test(
      'defaults: Twitch and Kick show all eight, YouTube all but 1 week',
      () {
        expect(
          chatTimeoutPresetsFor(ChatType.Twitch, kChatTimeoutPresetsDefault),
          kChatTimeoutPresetsDefault,
        );
        expect(
          chatTimeoutPresetsFor(ChatType.Kick, kChatTimeoutPresetsDefault),
          kChatTimeoutPresetsDefault,
        );
        expect(
          chatTimeoutPresetsFor(ChatType.YouTube, kChatTimeoutPresetsDefault),
          [60, 300, 600, 1800, 3600, 43200, 86400],
        );
      },
    );

    test('Twitch: 1 s to 2 weeks', () {
      expect(chatTimeoutPresetIssue(ChatType.Twitch, 1), isNull);
      expect(chatTimeoutPresetIssue(ChatType.Twitch, 1209600), isNull);
      expect(chatTimeoutPresetIssue(ChatType.Twitch, 1209601), 'over 2 weeks');
    });

    test('Kick: whole minutes, 1 minute to 1 week - hidden, not rounded', () {
      expect(chatTimeoutPresetIssue(ChatType.Kick, 60), isNull);
      expect(chatTimeoutPresetIssue(ChatType.Kick, 604800), isNull);
      expect(chatTimeoutPresetIssue(ChatType.Kick, 30), 'whole minutes only');
      expect(chatTimeoutPresetIssue(ChatType.Kick, 90), 'whole minutes only');
      expect(chatTimeoutPresetIssue(ChatType.Kick, 604860), 'over 1 week');
      expect(chatTimeoutPresetIssue(ChatType.Kick, 1209600), 'over 1 week');

      /// The sheet sends seconds ~/ 60 - exact at both edges (1 - 10080)
      final kick = chatTimeoutPresetsFor(ChatType.Kick, [30, 60, 90, 604800]);
      expect(kick, [60, 604800]);
      expect(kick.map((s) => s ~/ 60), [1, 10080]);
    });

    test('YouTube: up to 24 hours (the app cap)', () {
      expect(chatTimeoutPresetIssue(ChatType.YouTube, 1), isNull);
      expect(chatTimeoutPresetIssue(ChatType.YouTube, 86400), isNull);
      expect(chatTimeoutPresetIssue(ChatType.YouTube, 86401), 'over 24 hours');
      expect(kChatTimeoutLimits[ChatType.YouTube]!.appCap, isTrue);
    });

    test('other chat types take anything', () {
      expect(chatTimeoutPresetIssue(ChatType.Owncast, 5), isNull);
    });

    test('editor hint names every platform that hides a preset', () {
      expect(chatTimeoutPresetHint(600), isNull);
      expect(chatTimeoutPresetHint(90), 'Not on Kick (whole minutes only)');
      expect(chatTimeoutPresetHint(604800), 'Not on YouTube (over 24 hours)');
      expect(
        chatTimeoutPresetHint(1209600),
        'Not on Kick (over 1 week) or YouTube (over 24 hours)',
      );
      expect(
        chatTimeoutPresetHint(172830),
        'Not on Kick (whole minutes only) or YouTube (over 24 hours)',
      );
    });

    test('limit copy', () {
      expect(chatTimeoutLimitText(ChatType.Twitch), '1 second to 2 weeks');
      expect(
        chatTimeoutLimitText(ChatType.Kick),
        'whole minutes, 1 minute to 1 week',
      );
      expect(
        chatTimeoutLimitText(ChatType.YouTube),
        'up to 24 hours in OBS Blade',
      );
    });
  });

  group('editing', () {
    test('add errors', () {
      expect(chatTimeoutPresetAddError(null, const []), 'Enter a duration');
      expect(chatTimeoutPresetAddError(0, const []), 'Enter a duration');
      expect(chatTimeoutPresetAddError(1209600, const []), isNull);
      expect(
        chatTimeoutPresetAddError(1209601, const []),
        'Timeouts go up to 2 weeks - longer is a ban',
      );
      expect(chatTimeoutPresetAddError(60, const [60]), 'Already in the list');
      expect(
        chatTimeoutPresetAddError(5, [
          for (var i = 1; i <= kChatTimeoutPresetsMaxCount; i++) i * 60,
        ]),
        'Up to $kChatTimeoutPresetsMaxCount presets',
      );
    });

    test('reorder takes the final index (onReorderItem)', () {
      const list = [1, 2, 3, 4];
      expect(reorderChatTimeoutPresets(list, 0, 3), [2, 3, 4, 1]);
      expect(reorderChatTimeoutPresets(list, 0, 1), [2, 1, 3, 4]);
      expect(reorderChatTimeoutPresets(list, 3, 0), [4, 1, 2, 3]);
      expect(reorderChatTimeoutPresets(list, 1, 1), list);
    });

    test('units', () {
      expect(ChatTimeoutUnit.values.map((u) => u.size), [1, 60, 3600, 86400]);
    });
  });

  group('settings', () {
    late Directory tempDir;
    late HiveTestHarness harness;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('timeout_presets');
      harness = HiveTestHarness(tempDir);
      await harness.init();
    });

    tearDown(() async {
      await harness.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('box not open = the defaults', () {
      expect(readChatTimeoutPresets(), kChatTimeoutPresetsDefault);
    });

    test(
      'an install without the key reads the defaults; write / reset',
      () async {
        final box = await Hive.openBox(HiveKeys.Settings.name);
        expect(readChatTimeoutPresets(), kChatTimeoutPresetsDefault);

        await writeChatTimeoutPresets(const [90, 60]);
        expect(box.get(SettingsKeys.ChatTimeoutPresets.name), '90,60');
        expect(readChatTimeoutPresets(), [90, 60]);

        await resetChatTimeoutPresets();
        expect(box.containsKey(SettingsKeys.ChatTimeoutPresets.name), isFalse);
        expect(readChatTimeoutPresets(), kChatTimeoutPresetsDefault);
      },
    );

    test('a value of the wrong type reads the defaults', () async {
      final box = await Hive.openBox(HiveKeys.Settings.name);
      await box.put(SettingsKeys.ChatTimeoutPresets.name, [60, 300]);
      expect(readChatTimeoutPresets(), kChatTimeoutPresetsDefault);
    });
  });
}
