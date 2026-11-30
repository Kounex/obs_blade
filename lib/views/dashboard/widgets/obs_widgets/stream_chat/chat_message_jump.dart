import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:get_it/get_it.dart';

import '../../../../../models/enums/chat_type.dart';
import '../../../../../stores/views/chat_mentions.dart';

/// "Scroll to this message and flash it" for a native platform timeline
/// (Twitch, Kick, YouTube) - what a tap in the mentions sheet asks for
/// ([ChatMentionsStore.jumpRequest]). One helper instead of the same
/// scroll code in every view; the views keep their own lists.
///
/// The timelines are lazy lists of rows with different heights, so the
/// target may not be built: the helper jumps to an estimate, then walks
/// towards it from the rows that are built ([wrap] registers them while
/// a jump runs) until the row exists, and lets
/// [Scrollable.ensureVisible] finish. The view leaves "pinned to the
/// newest row" first ([onUnpin] - else the next arrival scrolls back
/// down) and keeps its scrollback held like any reader scrolled up.
///
/// Use: read [pendingFor] in the view's `Observer` (the tracked read),
/// pass it with the rows' message ids to [handle] where the rows are
/// known, and run each row through [wrap].
class ChatMessageJump {
  /// The view leaves its stick-to-bottom state (setState + scrollback
  /// hold) - called once a jump starts, after the frame.
  final VoidCallback onUnpin;

  /// The view's `setState` - redraws the rows for the probes / flash.
  final void Function(VoidCallback) setState;

  final ScrollController controller;

  ChatMessageJump({
    required this.controller,
    required this.onUnpin,
    required this.setState,
  });

  /// Attempts before giving up on a row that never gets built.
  static const int maxSteps = 12;

  /// How long the row's flash fades.
  static const Duration flashDuration = Duration(milliseconds: 1400);

  ChatJumpRequest? _running;
  String? _targetId;
  List<String?> _rowIds = const [];

  /// Rows built while a jump runs: message id -> its element.
  final Map<String, BuildContext> _built = {};

  String? _flashId;
  int _flashSerial = 0;
  bool _disposed = false;

  bool get _active => this._running != null;

  /// The mentions store's request for [platform]'s room [room], if one
  /// waits - read inside the view's `Observer` so a new one rebuilds it.
  static ChatJumpRequest? pendingFor(ChatType platform, String? room) {
    final getIt = GetIt.instance;
    if (room == null || !getIt.isRegistered<ChatMentionsStore>()) return null;
    final request = getIt<ChatMentionsStore>().jumpRequest;
    if (request == null ||
        request.platform != platform ||
        request.room != room) {
      return null;
    }
    return request;
  }

  /// [rowIds]: the message id of every row the list shows, in order (null
  /// for rows that aren't messages). Starts the jump once the target is
  /// among them; until then the request waits (a Twitch switch restores
  /// the room's rows after an await) - the store drops it when the row
  /// leaves its buffer, the view when it is too old.
  void handle(ChatJumpRequest? request, List<String?> rowIds) {
    this._rowIds = rowIds;
    if (request == null || identical(request, this._running)) return;
    if (request.isExpired(DateTime.now())) {
      SchedulerBinding.instance.addPostFrameCallback(
        (_) => _store()?.consumeJump(request),
      );
      return;
    }
    if (!rowIds.contains(request.messageId)) return;
    this._running = request;
    this._targetId = request.messageId;
    this._built.clear();
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (this._disposed) return;
      _store()?.consumeJump(request);
      this.onUnpin();
      this._jumpToEstimate();
      SchedulerBinding.instance.addPostFrameCallback((_) => this._step(1));
    });
  }

  /// [row] as the list draws it: registered while a jump runs, flashed
  /// when it is the jump's target. Same widget shape either way, so rows
  /// keep their state.
  Widget wrap(String? messageId, Widget row) => _ChatJumpRow(
    messageId: messageId,
    registry: this._active ? this._built : null,
    flashSerial: messageId != null && messageId == this._flashId
        ? this._flashSerial
        : null,
    child: row,
  );

  void dispose() {
    this._disposed = true;
    this._built.clear();
  }

  static ChatMentionsStore? _store() =>
      GetIt.instance.isRegistered<ChatMentionsStore>()
      ? GetIt.instance<ChatMentionsStore>()
      : null;

  int get _targetIndex => this._rowIds.indexOf(this._targetId);

  void _jumpToEstimate() {
    if (!this.controller.hasClients) return;
    final position = this.controller.position;
    if (!position.hasContentDimensions) return;
    final target = this._targetIndex;
    if (target < 0) return;
    final fraction = this._rowIds.length <= 1
        ? 1.0
        : target / (this._rowIds.length - 1);
    position.jumpTo(
      (fraction * position.maxScrollExtent).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      ),
    );
  }

  void _step(int attempt) {
    if (this._disposed || !this._active) return;
    final target = this._targetId!;
    final context = this._built[target];
    if (context != null && context.mounted) {
      final reduceMotion =
          MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      Scrollable.ensureVisible(
        context,
        alignment: 0.35,
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 250),
        curve: Curves.easeOutCubic,
      );
      this._finish(flash: target);
      return;
    }
    final index = this._targetIndex;
    if (attempt >= maxSteps ||
        index < 0 ||
        !this.controller.hasClients ||
        !this.controller.position.hasContentDimensions) {
      this._finish();
      return;
    }

    /// Walk from the built rows towards the target by their mean height
    final position = this.controller.position;
    final builtIndexes = <int>[];
    var heights = 0.0;
    var measured = 0;
    for (final MapEntry(key: id, value: element) in this._built.entries) {
      final at = this._rowIds.indexOf(id);
      if (at < 0 || !element.mounted) continue;
      builtIndexes.add(at);
      final size = element.size;
      if (size != null) {
        heights += size.height;
        measured++;
      }
    }
    if (builtIndexes.isEmpty) {
      this._jumpToEstimate();
    } else {
      final mean = measured == 0 ? 24.0 : heights / measured;
      final first = builtIndexes.reduce(math.min);
      final last = builtIndexes.reduce(math.max);
      final rows = index < first ? index - first : index - last;
      position.jumpTo(
        (position.pixels + rows * mean).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
    }
    SchedulerBinding.instance.addPostFrameCallback(
      (_) => this._step(attempt + 1),
    );
  }

  void _finish({String? flash}) {
    this._running = null;
    this._targetId = null;
    this._built.clear();
    if (this._disposed) return;
    this.setState(() {
      if (flash != null) {
        this._flashId = flash;
        this._flashSerial++;
      }
    });
  }
}

/// A timeline row under [ChatMessageJump]: tells the jump it is built
/// (while [registry] is set) and plays the flash when [flashSerial]
/// changes to a new value.
class _ChatJumpRow extends StatefulWidget {
  final String? messageId;
  final Map<String, BuildContext>? registry;
  final int? flashSerial;
  final Widget child;

  const _ChatJumpRow({
    required this.messageId,
    required this.registry,
    required this.flashSerial,
    required this.child,
  });

  @override
  State<_ChatJumpRow> createState() => _ChatJumpRowState();
}

class _ChatJumpRowState extends State<_ChatJumpRow>
    with SingleTickerProviderStateMixin {
  AnimationController? _flash;
  int? _playedSerial;

  @override
  void initState() {
    super.initState();
    this._maybeFlash();
  }

  @override
  void didUpdateWidget(_ChatJumpRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.registry != null &&
        !identical(oldWidget.registry, this.widget.registry)) {
      this._unregister(oldWidget);
    }
    this._maybeFlash();
  }

  void _maybeFlash() {
    final serial = this.widget.flashSerial;
    if (serial == null || serial == this._playedSerial) return;
    this._playedSerial = serial;
    final controller = this._flash ??= AnimationController(
      vsync: this,
      duration: ChatMessageJump.flashDuration,
    );
    controller.forward(from: 0.0);
  }

  void _unregister(_ChatJumpRow widget) {
    final id = widget.messageId;
    final registry = widget.registry;
    if (id != null &&
        registry != null &&
        identical(registry[id], this.context)) {
      registry.remove(id);
    }
  }

  @override
  void dispose() {
    this._unregister(this.widget);
    this._flash?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (this.widget.messageId case final id?) {
      this.widget.registry?[id] = context;
    }
    final wash = Theme.of(context).colorScheme.primary;
    return AnimatedBuilder(
      animation: this._flash ?? kAlwaysDismissedAnimation,
      builder: (context, child) {
        final controller = this._flash;
        final t = controller == null || !controller.isAnimating
            ? 0.0
            : 1.0 - Curves.easeIn.transform(controller.value);
        return DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(color: wash.withValues(alpha: 0.3 * t)),
          child: child,
        );
      },
      child: this.widget.child,
    );
  }
}
