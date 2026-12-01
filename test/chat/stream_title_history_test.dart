import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:obs_blade/types/enums/hive_keys.dart';
import 'package:obs_blade/types/enums/settings_keys.dart';
import 'package:obs_blade/utils/stream_info/stream_title_history.dart';

import '../persistence/support/hive_test_harness.dart';

void main() {
  late Directory tempDir;
  late HiveTestHarness harness;

  Box settingsBox() => Hive.box(HiveKeys.Settings.name);
  final key = SettingsKeys.StreamTitleHistory.name;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('stream_title_history');
    harness = HiveTestHarness(tempDir);
    await harness.init();
    await Hive.openBox(HiveKeys.Settings.name);
  });

  tearDown(() async {
    await harness.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('a fresh install has no history', () {
    expect(StreamTitleHistory().read().isEmpty, isTrue);
    expect(settingsBox().get(key), isNull);
  });

  test('recorded titles: trimmed, newest first, a re-saved one moves to '
      'the top, exact repeats only once, the last 10 kept', () async {
    final history = StreamTitleHistory();
    await history.record('  First  ');
    await history.record('Second');
    await history.record('First');
    expect(history.read().recent, ['First', 'Second']);

    /// Case and inner spacing make another title
    await history.record('first');
    expect(history.read().recent, ['first', 'First', 'Second']);

    await history.record('   ');
    expect(history.read().recent, hasLength(3), reason: 'blank: nothing');

    for (var i = 0; i < 12; i++) {
      await history.record('Title $i');
    }
    expect(history.read().recent, [for (var i = 11; i >= 2; i--) 'Title $i']);
    expect(history.read().recent, hasLength(kStreamTitleRecentMax));
  });

  test('a starred title stays when it falls off the recent ones or is '
      'removed from them; unstarring keeps it in recent', () async {
    final history = StreamTitleHistory();
    await history.record('Keeper');
    expect(await history.star('Keeper'), isTrue);
    expect(history.read().starred, ['Keeper']);
    expect(history.read().recentUnstarred, isEmpty, reason: 'shown once');

    for (var i = 0; i < kStreamTitleRecentMax; i++) {
      await history.record('Title $i');
    }
    expect(history.read().recent, isNot(contains('Keeper')));
    expect(history.read().starred, ['Keeper']);

    await history.record('Again');
    await history.star('Again');
    await history.removeRecent('Again');
    expect(history.read().recent, isNot(contains('Again')));
    expect(history.read().starred, ['Again', 'Keeper']);

    await history.record('Title 5');
    await history.star('Title 5');
    await history.unstar('Title 5');
    expect(history.read().starred, ['Again', 'Keeper']);
    expect(history.read().recent.first, 'Title 5');
    expect(history.read().recentUnstarred.first, 'Title 5');
  });

  test('starring twice keeps one; the 21st star is refused and nothing '
      'is dropped', () async {
    final history = StreamTitleHistory();
    expect(await history.star('A'), isTrue);
    expect(await history.star(' A '), isTrue);
    expect(history.read().starred, ['A']);
    for (var i = 1; i < kStreamTitleStarredMax; i++) {
      expect(await history.star('Star $i'), isTrue);
    }
    expect(history.read().starredFull, isTrue);
    expect(await history.star('One more'), isFalse);
    expect(history.read().starred, hasLength(kStreamTitleStarredMax));
    expect(history.read().starred, isNot(contains('One more')));
    expect(history.read().starred.last, 'A');

    /// Already starred is fine while full
    expect(await history.star('A'), isTrue);
  });

  test(
    'every instance on the box shares it, and it survives a restart',
    () async {
      final a = StreamTitleHistory();
      final b = StreamTitleHistory();
      var changes = 0;
      void count() => changes++;
      final listenable = b.changes..addListener(count);
      await a.record('From the Twitch tab');
      await a.star('Starred one');
      expect(b.read().recent, ['From the Twitch tab']);
      expect(b.read().starred, ['Starred one']);
      expect(changes, 2);
      listenable.removeListener(count);

      await harness.close();
      await harness.init();
      await Hive.openBox(HiveKeys.Settings.name);
      final reopened = StreamTitleHistory().read();
      expect(reopened.recent, ['From the Twitch tab']);
      expect(reopened.starred, ['Starred one']);
    },
  );

  test('an unreadable value is no history - and the next save replaces '
      'it', () async {
    for (final raw in <Object?>[
      42,
      'not json',
      '[1, 2]',
      '{"recent": "x", "starred": 5}',
      ['a', 'b'],
    ]) {
      await settingsBox().put(key, raw);
      expect(StreamTitleHistory().read().isEmpty, isTrue, reason: '$raw');
    }

    /// Partly usable: the strings are kept, junk and repeats dropped
    await settingsBox().put(
      key,
      '{"recent": ["ok", 3, "", " ok ", null, "two"], '
      '"starred": [true, "s"], "other": 1}',
    );
    final mixed = StreamTitleHistory().read();
    expect(mixed.recent, ['ok', 'two']);
    expect(mixed.starred, ['s']);

    await settingsBox().put(key, 'garbage');
    await StreamTitleHistory().record('Fresh');
    expect(StreamTitleHistory().read().recent, ['Fresh']);
    expect(settingsBox().get(key), isA<String>());
  });

  test('a stored list longer than the caps is cut', () async {
    await settingsBox().put(
      key,
      encodeStreamTitleHistory(
        StreamTitles(
          recent: [for (var i = 0; i < 15; i++) 'r$i'],
          starred: [for (var i = 0; i < 25; i++) 's$i'],
        ),
      ),
    );
    final titles = StreamTitleHistory().read();
    expect(titles.recent, hasLength(kStreamTitleRecentMax));
    expect(titles.recent.first, 'r0');
    expect(titles.starred, hasLength(kStreamTitleStarredMax));
  });

  test(
    'without an open settings box: empty reads, writes do nothing',
    () async {
      await harness.close();
      final history = StreamTitleHistory();
      await history.record('Lost');
      await history.star('Lost');
      await history.removeRecent('Lost');
      expect(history.read().isEmpty, isTrue);
      void never() => fail('no box, no changes');
      history.changes
        ..addListener(never)
        ..removeListener(never);
    },
  );
}
