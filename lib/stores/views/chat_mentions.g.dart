// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'chat_mentions.dart';

// **************************************************************************
// StoreGenerator
// **************************************************************************

// ignore_for_file: non_constant_identifier_names, unnecessary_brace_in_string_interps, unnecessary_lambdas, prefer_expression_function_bodies, lines_longer_than_80_chars, avoid_as, avoid_annotating_with_dynamic, no_leading_underscores_for_local_identifiers

mixin _$ChatMentionsStore on _ChatMentionsStore, Store {
  Computed<List<ChatMention>>? _$mentionsComputed;

  @override
  List<ChatMention> get mentions =>
      (_$mentionsComputed ??= Computed<List<ChatMention>>(
        () => super.mentions,
        name: '_ChatMentionsStore.mentions',
      )).value;
  Computed<int>? _$unreadCountComputed;

  @override
  int get unreadCount => (_$unreadCountComputed ??= Computed<int>(
    () => super.unreadCount,
    name: '_ChatMentionsStore.unreadCount',
  )).value;

  late final _$highlightingEnabledAtom = Atom(
    name: '_ChatMentionsStore.highlightingEnabled',
    context: context,
  );

  @override
  bool get highlightingEnabled {
    _$highlightingEnabledAtom.reportRead();
    return super.highlightingEnabled;
  }

  bool _highlightingEnabledIsInitialized = false;

  @override
  set highlightingEnabled(bool value) {
    _$highlightingEnabledAtom.reportWrite(
      value,
      _highlightingEnabledIsInitialized ? super.highlightingEnabled : null,
      () {
        super.highlightingEnabled = value;
        _highlightingEnabledIsInitialized = true;
      },
    );
  }

  late final _$jumpRequestAtom = Atom(
    name: '_ChatMentionsStore.jumpRequest',
    context: context,
  );

  @override
  ChatJumpRequest? get jumpRequest {
    _$jumpRequestAtom.reportRead();
    return super.jumpRequest;
  }

  @override
  set jumpRequest(ChatJumpRequest? value) {
    _$jumpRequestAtom.reportWrite(value, super.jumpRequest, () {
      super.jumpRequest = value;
    });
  }

  late final _$_ChatMentionsStoreActionController = ActionController(
    name: '_ChatMentionsStore',
    context: context,
  );

  @override
  void markRead() {
    final _$actionInfo = _$_ChatMentionsStoreActionController.startAction(
      name: '_ChatMentionsStore.markRead',
    );
    try {
      return super.markRead();
    } finally {
      _$_ChatMentionsStoreActionController.endAction(_$actionInfo);
    }
  }

  @override
  ChatJumpRequest requestJumpTo({
    required ChatType platform,
    required String room,
    required String messageId,
    DateTime? now,
  }) {
    final _$actionInfo = _$_ChatMentionsStoreActionController.startAction(
      name: '_ChatMentionsStore.requestJumpTo',
    );
    try {
      return super.requestJumpTo(
        platform: platform,
        room: room,
        messageId: messageId,
        now: now,
      );
    } finally {
      _$_ChatMentionsStoreActionController.endAction(_$actionInfo);
    }
  }

  @override
  void consumeJump(ChatJumpRequest request) {
    final _$actionInfo = _$_ChatMentionsStoreActionController.startAction(
      name: '_ChatMentionsStore.consumeJump',
    );
    try {
      return super.consumeJump(request);
    } finally {
      _$_ChatMentionsStoreActionController.endAction(_$actionInfo);
    }
  }

  @override
  String toString() {
    return '''
highlightingEnabled: ${highlightingEnabled},
jumpRequest: ${jumpRequest},
mentions: ${mentions},
unreadCount: ${unreadCount}
    ''';
  }
}
