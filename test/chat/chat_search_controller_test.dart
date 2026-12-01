import 'package:flutter_test/flutter_test.dart';
import 'package:mobx/mobx.dart';
import 'package:obs_blade/models/enums/chat_type.dart';
import 'package:obs_blade/stores/views/chat_history.dart';
import 'package:obs_blade/stores/views/chat_mention_sources.dart';
import 'package:obs_blade/utils/chat_filter_settings.dart';
import 'package:obs_blade/utils/chat_search/chat_search_controller.dart';
import 'package:obs_blade/utils/chat_search/chat_search_scope.dart';

class Msg {
  final String id;
  final String author;
  final String text;
  final bool deleted;
  final bool first;

  const Msg(
    this.id,
    this.author,
    this.text, {
    this.deleted = false,
    this.first = false,
  });
}

/// A platform as search reads it - no store behind it.
class FakeSource extends ChatMentionSource<Msg> {
  @override
  final ObservableList<Msg> live = ObservableList<Msg>();

  @override
  ChatType get platform => ChatType.Kick;

  @override
  ChatHistoryPlatform get historyPlatform => ChatHistoryPlatform.kick;

  @override
  String? roomOfLive(Msg message) => 'room';

  /// The room on screen - a switch moves it away first
  String? selected = 'room';

  @override
  String? get selectedRoom => this.selected;

  @override
  Map<String, List<Msg>> bufferedRooms() => {'room': this.live};

  @override
  String idOf(Msg message) => message.id;

  @override
  DateTime? atOf(Msg message) => null;

  @override
  String? contentOf(Msg message) => message.text;

  @override
  List<String?> authorNamesOf(Msg message) => [message.author];

  @override
  bool isOwn(Msg message) => false;

  @override
  bool isHistorical(Msg message) => false;

  @override
  bool isFirstMessage(Msg message) => message.first;

  @override
  bool isDeleted(Msg message) => message.deleted;

  @override
  List<String?> get selfNames => const [];

  @override
  Object? identity() => null;

  @override
  String roomName(String room) => room;

  @override
  bool get signedIn => false;
}

void main() {
  late FakeSource source;
  late ChatHistoryStore history;
  late int yields;

  ChatFilterSettings filters({List<String> ignored = const []}) =>
      ChatFilterSettings(
        ignoredUsers: ignored.toSet(),
        muteWords: const [],
        muteReplace: false,
        highlightUsers: const {},
      );

  ChatSearchController controller({
    int pageSize = 3,
    int sliceSize = 1000,
    List<String> ignored = const [],
  }) => ChatSearchController(
    scope: ChatSearchScope([ChatSearchRoom(source, 'room')]),
    history: history,
    filters: () => filters(ignored: ignored),
    yieldSlice: () async => yields++,
    pageSize: pageSize,
    sliceSize: sliceSize,
    frameBudget: Duration.zero,
  );

  /// Retain [msg] as the cap would (evicted from 'room').
  void evict(Msg msg) => history.record(
    platform: ChatHistoryPlatform.kick,
    channelKey: 'room',
    authorKey: msg.author,
    message: msg,
    tombstone: ChatHistoryTombstone(isDeleted: msg.deleted),
  );

  List<String> ids(ChatSearchController c) => [for (final r in c.results) r.id];

  Future<void> settle(ChatSearchController c) async {
    for (var i = 0; i < 1000 && c.searching; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  setUp(() {
    source = FakeSource();
    history = ChatHistoryStore(cap: 1000);
    yields = 0;
  });

  test('live rows first, newest first, then the history below them', () async {
    for (var i = 0; i < 4; i++) {
      evict(Msg('h$i', 'a', 'hi $i'));
    }
    source.live.addAll([
      const Msg('l0', 'a', 'hi'),
      const Msg('l1', 'a', 'hi'),
    ]);
    final c = controller(pageSize: 3)..setQuery('hi');
    await settle(c);
    expect(ids(c), ['l1', 'l0', 'h3']);
    expect(c.hasMore, isTrue);
    expect(c.results.first.entry, isNull);
    expect(c.results.last.entry, isNotNull);

    await c.loadMore();
    await settle(c);
    expect(ids(c), ['l1', 'l0', 'h3', 'h2', 'h1', 'h0']);
    expect(c.hasMore, isFalse);
    expect(c.noMatches, isFalse);
  });

  test('the history is scanned in slices, yielding between them', () async {
    for (var i = 0; i < 50; i++) {
      evict(Msg('h$i', 'a', i == 0 ? 'needle' : 'hay'));
    }
    final c = controller(sliceSize: 10)..setQuery('needle');
    expect(c.searching, isTrue, reason: 'the first slice found nothing');
    await settle(c);
    expect(ids(c), ['h0']);
    expect(yields, 4, reason: '5 slices of 10, a yield between each');
    expect(c.historyScanned, 50);
    expect(c.hasMore, isFalse);
  });

  test('slices within the frame budget run without a yield', () async {
    for (var i = 0; i < 50; i++) {
      evict(Msg('h$i', 'a', 'hay'));
    }
    final c = ChatSearchController(
      scope: ChatSearchScope([ChatSearchRoom(source, 'room')]),
      history: history,
      filters: () => filters(),
      yieldSlice: () async => yields++,
      sliceSize: 10,
      frameBudget: const Duration(seconds: 10),
    )..setQuery('needle');
    expect(c.noMatches, isTrue, reason: 'all 5 slices in one go');
    expect(yields, 0);
  });

  test('no matches only once the whole history was looked at', () async {
    for (var i = 0; i < 30; i++) {
      evict(Msg('h$i', 'a', 'hay'));
    }
    final c = controller(sliceSize: 10)..setQuery('needle');
    expect(c.noMatches, isFalse);
    await settle(c);
    expect(c.noMatches, isTrue);
  });

  test('a new query drops the running scan', () async {
    for (var i = 0; i < 30; i++) {
      evict(Msg('h$i', 'a', 'hay $i'));
    }
    final c = controller(sliceSize: 5, pageSize: 100)..setQuery('needle');
    c.setQuery('hay 1');
    await settle(c);
    expect(ids(c), [
      'h19',
      'h18',
      'h17',
      'h16',
      'h15',
      'h14',
      'h13',
      'h12',
      'h11',
      'h10',
      'h1',
    ]);
  });

  test('a row evicted after the start is never listed twice', () async {
    evict(const Msg('h0', 'a', 'hi'));
    const live = Msg('l0', 'a', 'hi');
    source.live.add(live);
    final c = controller(pageSize: 1)..setQuery('hi');
    await settle(c);
    expect(ids(c), ['l0']);

    /// l0 leaves the buffer while the results are open
    source.live.remove(live);
    evict(live);
    await c.loadMore();
    await settle(c);
    expect(ids(c), ['l0', 'h0']);
  });

  test('an open live result takes its history entry when evicted', () async {
    const live = Msg('l0', 'a', 'hi');
    source.live.add(live);
    final c = controller()..setQuery('hi');
    await settle(c);
    var notified = 0;
    c.addListener(() => notified++);
    expect(c.results.single.entry, isNull);

    /// The stores record the row first, then take it out of the buffer
    history.record(
      platform: ChatHistoryPlatform.kick,
      channelKey: 'room',
      authorKey: 'a',
      message: live,
      tombstone: const ChatHistoryTombstone(isDeleted: true),
    );
    source.live.remove(live);
    expect(c.results.single.entry?.tombstone.isDeleted, isTrue);
    expect(c.results.single.removed, isFalse, reason: 'evicted, not cleared');
    expect(notified, 1);
  });

  test('a /clear dropping the live buffer marks open live results '
      'removed; a switch leaves them alone', () async {
    source.live.addAll([
      const Msg('l0', 'a', 'hi'),
      const Msg('l1', 'a', 'hi'),
    ]);
    final c = controller()..setQuery('hi');
    await settle(c);
    var notified = 0;
    c.addListener(() => notified++);

    /// A switch moves the selection first, then swaps the rows
    source.selected = 'other';
    source.live.removeAt(0);
    expect(c.results.any((r) => r.removed), isFalse);

    source.selected = 'room';
    source.live.clear();
    expect(
      {for (final r in c.results) r.id: r.removed},
      {'l1': true, 'l0': false},
    );
    expect(notified, 1);
  });

  /// Review 2026-12-01: page 2 comes from the snapshot taken at the start
  /// - a row that left its buffer in between must keep what happened to it
  test('a snapshot row evicted before its page is listed with its history '
      'entry', () async {
    const deleted = Msg('l0', 'a', 'hi', deleted: true);
    source.live.addAll([deleted, const Msg('l1', 'a', 'hi')]);
    final c = controller(pageSize: 1)..setQuery('hi');
    await settle(c);
    expect(ids(c), ['l1']);

    /// The store records the row (deleted as the buffer knew it), then
    /// drops it - the live delete state is gone with it
    history.record(
      platform: ChatHistoryPlatform.kick,
      channelKey: 'room',
      authorKey: 'a',
      message: deleted,
      tombstone: const ChatHistoryTombstone(isDeleted: true),
    );
    source.live.remove(deleted);
    await c.loadMore();
    await settle(c);
    expect(ids(c), ['l1', 'l0']);
    expect(c.results.last.entry?.tombstone.isDeleted, isTrue);
    expect(c.results.last.removed, isFalse);
  });

  test(
    'a snapshot row a /clear dropped before its page is listed removed',
    () async {
      source.live.addAll([
        const Msg('l0', 'a', 'hi'),
        const Msg('l1', 'a', 'hi'),
      ]);
      final c = controller(pageSize: 1)..setQuery('hi');
      await settle(c);
      source.live.clear();
      expect(c.results.single.removed, isTrue);
      await c.loadMore();
      await settle(c);
      expect(ids(c), ['l1', 'l0']);
      expect(c.results.last.removed, isTrue);
    },
  );

  test('a purge reaching retained rows redraws the results', () async {
    evict(const Msg('h0', 'troll', 'spam'));
    final c = controller()..setQuery('is:deleted');
    await settle(c);
    expect(c.noMatches, isTrue);

    final plain = controller()..setQuery('spam');
    await settle(plain);
    var notified = 0;
    plain.addListener(() => notified++);
    history.markDeleted(
      platform: ChatHistoryPlatform.kick,
      channelKey: 'room',
      authorKey: 'troll',
      tombstone: const ChatHistoryTombstone(isDeleted: true),
    );
    expect(notified, 1);
    expect(plain.results.single.entry!.tombstone.isDeleted, isTrue);

    c.refresh();
    await settle(c);
    expect(ids(c), ['h0']);
  });

  test('operators read the live and the retained state', () async {
    evict(const Msg('h0', 'a', 'old', deleted: true));
    evict(const Msg('h1', 'b', 'x.com/a', first: true));
    source.live.addAll([
      const Msg('l0', 'a', 'new', deleted: true),
      const Msg('l1', 'b', 'nothing'),
    ]);
    final c = controller(pageSize: 10)..setQuery('is:deleted');
    await settle(c);
    expect(ids(c), ['l0', 'h0']);
    c.setQuery('from:b has:link');
    await settle(c);
    expect(ids(c), ['h1']);
    c.setQuery('is:first-msg');
    await settle(c);
    expect(ids(c), ['h1']);
  });

  test('an erase drops its results', () async {
    evict(const Msg('h0', 'a', 'hi'));
    final c = controller()..setQuery('hi');
    await settle(c);
    expect(ids(c), ['h0']);
    history.clearChannel(ChatHistoryPlatform.kick, 'room');
    expect(c.results, isEmpty);
  });

  test('hidden matches are counted, shown on request', () async {
    evict(const Msg('h0', 'ignored', 'hi'));
    source.live.add(const Msg('l0', 'a', 'hi'));
    final c = controller(ignored: ['ignored'])..setQuery('hi');
    await settle(c);
    expect(ids(c), ['l0']);
    expect(c.hiddenCount, 1);
    c.setShowHidden(true);
    await settle(c);
    expect(ids(c), ['l0', 'h0']);
    expect([for (final r in c.results) r.hidden], [false, true]);
  });

  test('an empty query clears everything and scans nothing', () async {
    evict(const Msg('h0', 'a', 'hi'));
    final c = controller()..setQuery('hi');
    await settle(c);
    c.setQuery('   ');
    expect(c.results, isEmpty);
    expect(c.hasMore, isFalse);
    expect(c.noMatches, isFalse);
  });

  test('dispose stops a running scan and unhooks', () async {
    for (var i = 0; i < 30; i++) {
      evict(Msg('h$i', 'a', 'hay'));
    }
    final c = controller(sliceSize: 5)..setQuery('needle');
    c.dispose();
    await Future<void>.delayed(Duration.zero);
    expect(yields, 1, reason: 'no slice after dispose');
    evict(const Msg('x', 'a', 'hi'));
  });
}
