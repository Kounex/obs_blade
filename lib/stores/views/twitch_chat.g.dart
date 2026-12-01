// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'twitch_chat.dart';

// **************************************************************************
// StoreGenerator
// **************************************************************************

// ignore_for_file: non_constant_identifier_names, unnecessary_brace_in_string_interps, unnecessary_lambdas, prefer_expression_function_bodies, lines_longer_than_80_chars, avoid_as, avoid_annotating_with_dynamic, no_leading_underscores_for_local_identifiers

mixin _$TwitchChatStore on _TwitchChatStore, Store {
  Computed<bool>? _$isLoggedInComputed;

  @override
  bool get isLoggedIn => (_$isLoggedInComputed ??= Computed<bool>(
    () => super.isLoggedIn,
    name: '_TwitchChatStore.isLoggedIn',
  )).value;

  late final _$authStateAtom = Atom(
    name: '_TwitchChatStore.authState',
    context: context,
  );

  @override
  TwitchAuthState get authState {
    _$authStateAtom.reportRead();
    return super.authState;
  }

  @override
  set authState(TwitchAuthState value) {
    _$authStateAtom.reportWrite(value, super.authState, () {
      super.authState = value;
    });
  }

  late final _$authErrorAtom = Atom(
    name: '_TwitchChatStore.authError',
    context: context,
  );

  @override
  String? get authError {
    _$authErrorAtom.reportRead();
    return super.authError;
  }

  @override
  set authError(String? value) {
    _$authErrorAtom.reportWrite(value, super.authError, () {
      super.authError = value;
    });
  }

  late final _$pendingUserCodeAtom = Atom(
    name: '_TwitchChatStore.pendingUserCode',
    context: context,
  );

  @override
  String? get pendingUserCode {
    _$pendingUserCodeAtom.reportRead();
    return super.pendingUserCode;
  }

  @override
  set pendingUserCode(String? value) {
    _$pendingUserCodeAtom.reportWrite(value, super.pendingUserCode, () {
      super.pendingUserCode = value;
    });
  }

  late final _$pendingVerificationUriAtom = Atom(
    name: '_TwitchChatStore.pendingVerificationUri',
    context: context,
  );

  @override
  String? get pendingVerificationUri {
    _$pendingVerificationUriAtom.reportRead();
    return super.pendingVerificationUri;
  }

  @override
  set pendingVerificationUri(String? value) {
    _$pendingVerificationUriAtom.reportWrite(
      value,
      super.pendingVerificationUri,
      () {
        super.pendingVerificationUri = value;
      },
    );
  }

  late final _$userAtom = Atom(name: '_TwitchChatStore.user', context: context);

  @override
  TwitchUser? get user {
    _$userAtom.reportRead();
    return super.user;
  }

  @override
  set user(TwitchUser? value) {
    _$userAtom.reportWrite(value, super.user, () {
      super.user = value;
    });
  }

  late final _$chatConnectionAtom = Atom(
    name: '_TwitchChatStore.chatConnection',
    context: context,
  );

  @override
  TwitchChatConnectionState get chatConnection {
    _$chatConnectionAtom.reportRead();
    return super.chatConnection;
  }

  @override
  set chatConnection(TwitchChatConnectionState value) {
    _$chatConnectionAtom.reportWrite(value, super.chatConnection, () {
      super.chatConnection = value;
    });
  }

  late final _$chatErrorAtom = Atom(
    name: '_TwitchChatStore.chatError',
    context: context,
  );

  @override
  String? get chatError {
    _$chatErrorAtom.reportRead();
    return super.chatError;
  }

  @override
  set chatError(String? value) {
    _$chatErrorAtom.reportWrite(value, super.chatError, () {
      super.chatError = value;
    });
  }

  late final _$chatConnectedAtAtom = Atom(
    name: '_TwitchChatStore.chatConnectedAt',
    context: context,
  );

  @override
  DateTime? get chatConnectedAt {
    _$chatConnectedAtAtom.reportRead();
    return super.chatConnectedAt;
  }

  @override
  set chatConnectedAt(DateTime? value) {
    _$chatConnectedAtAtom.reportWrite(value, super.chatConnectedAt, () {
      super.chatConnectedAt = value;
    });
  }

  late final _$sendingChatAtom = Atom(
    name: '_TwitchChatStore.sendingChat',
    context: context,
  );

  @override
  bool get sendingChat {
    _$sendingChatAtom.reportRead();
    return super.sendingChat;
  }

  @override
  set sendingChat(bool value) {
    _$sendingChatAtom.reportWrite(value, super.sendingChat, () {
      super.sendingChat = value;
    });
  }

  late final _$sendChatErrorAtom = Atom(
    name: '_TwitchChatStore.sendChatError',
    context: context,
  );

  @override
  String? get sendChatError {
    _$sendChatErrorAtom.reportRead();
    return super.sendChatError;
  }

  @override
  set sendChatError(String? value) {
    _$sendChatErrorAtom.reportWrite(value, super.sendChatError, () {
      super.sendChatError = value;
    });
  }

  late final _$replyTargetAtom = Atom(
    name: '_TwitchChatStore.replyTarget',
    context: context,
  );

  @override
  ChatMessageEvent? get replyTarget {
    _$replyTargetAtom.reportRead();
    return super.replyTarget;
  }

  @override
  set replyTarget(ChatMessageEvent? value) {
    _$replyTargetAtom.reportWrite(value, super.replyTarget, () {
      super.replyTarget = value;
    });
  }

  late final _$selectedChannelIdAtom = Atom(
    name: '_TwitchChatStore.selectedChannelId',
    context: context,
  );

  @override
  String? get selectedChannelId {
    _$selectedChannelIdAtom.reportRead();
    return super.selectedChannelId;
  }

  @override
  set selectedChannelId(String? value) {
    _$selectedChannelIdAtom.reportWrite(value, super.selectedChannelId, () {
      super.selectedChannelId = value;
    });
  }

  late final _$selectedChannelIsLiveAtom = Atom(
    name: '_TwitchChatStore.selectedChannelIsLive',
    context: context,
  );

  @override
  bool get selectedChannelIsLive {
    _$selectedChannelIsLiveAtom.reportRead();
    return super.selectedChannelIsLive;
  }

  @override
  set selectedChannelIsLive(bool value) {
    _$selectedChannelIsLiveAtom.reportWrite(
      value,
      super.selectedChannelIsLive,
      () {
        super.selectedChannelIsLive = value;
      },
    );
  }

  late final _$selectedChannelViewerCountAtom = Atom(
    name: '_TwitchChatStore.selectedChannelViewerCount',
    context: context,
  );

  @override
  int? get selectedChannelViewerCount {
    _$selectedChannelViewerCountAtom.reportRead();
    return super.selectedChannelViewerCount;
  }

  @override
  set selectedChannelViewerCount(int? value) {
    _$selectedChannelViewerCountAtom.reportWrite(
      value,
      super.selectedChannelViewerCount,
      () {
        super.selectedChannelViewerCount = value;
      },
    );
  }

  late final _$lifecycleVersionAtom = Atom(
    name: '_TwitchChatStore.lifecycleVersion',
    context: context,
  );

  @override
  int get lifecycleVersion {
    _$lifecycleVersionAtom.reportRead();
    return super.lifecycleVersion;
  }

  @override
  set lifecycleVersion(int value) {
    _$lifecycleVersionAtom.reportWrite(value, super.lifecycleVersion, () {
      super.lifecycleVersion = value;
    });
  }

  late final _$roomChatSettingsAtom = Atom(
    name: '_TwitchChatStore.roomChatSettings',
    context: context,
  );

  @override
  TwitchChatSettings? get roomChatSettings {
    _$roomChatSettingsAtom.reportRead();
    return super.roomChatSettings;
  }

  @override
  set roomChatSettings(TwitchChatSettings? value) {
    _$roomChatSettingsAtom.reportWrite(value, super.roomChatSettings, () {
      super.roomChatSettings = value;
    });
  }

  late final _$roomShieldModeActiveAtom = Atom(
    name: '_TwitchChatStore.roomShieldModeActive',
    context: context,
  );

  @override
  bool? get roomShieldModeActive {
    _$roomShieldModeActiveAtom.reportRead();
    return super.roomShieldModeActive;
  }

  @override
  set roomShieldModeActive(bool? value) {
    _$roomShieldModeActiveAtom.reportWrite(
      value,
      super.roomShieldModeActive,
      () {
        super.roomShieldModeActive = value;
      },
    );
  }

  late final _$pinnedMessageAtom = Atom(
    name: '_TwitchChatStore.pinnedMessage',
    context: context,
  );

  @override
  TwitchPinnedMessage? get pinnedMessage {
    _$pinnedMessageAtom.reportRead();
    return super.pinnedMessage;
  }

  @override
  set pinnedMessage(TwitchPinnedMessage? value) {
    _$pinnedMessageAtom.reportWrite(value, super.pinnedMessage, () {
      super.pinnedMessage = value;
    });
  }

  late final _$banInboxLoadingAtom = Atom(
    name: '_TwitchChatStore.banInboxLoading',
    context: context,
  );

  @override
  bool get banInboxLoading {
    _$banInboxLoadingAtom.reportRead();
    return super.banInboxLoading;
  }

  @override
  set banInboxLoading(bool value) {
    _$banInboxLoadingAtom.reportWrite(value, super.banInboxLoading, () {
      super.banInboxLoading = value;
    });
  }

  late final _$banInboxErrorAtom = Atom(
    name: '_TwitchChatStore.banInboxError',
    context: context,
  );

  @override
  String? get banInboxError {
    _$banInboxErrorAtom.reportRead();
    return super.banInboxError;
  }

  @override
  set banInboxError(String? value) {
    _$banInboxErrorAtom.reportWrite(value, super.banInboxError, () {
      super.banInboxError = value;
    });
  }

  late final _$initAsyncAction = AsyncAction(
    '_TwitchChatStore.init',
    context: context,
  );

  @override
  Future<void> init() {
    return _$initAsyncAction.run(() => super.init());
  }

  late final _$startLoginAsyncAction = AsyncAction(
    '_TwitchChatStore.startLogin',
    context: context,
  );

  @override
  Future<void> startLogin() {
    return _$startLoginAsyncAction.run(() => super.startLogin());
  }

  late final _$logoutAsyncAction = AsyncAction(
    '_TwitchChatStore.logout',
    context: context,
  );

  @override
  Future<void> logout() {
    return _$logoutAsyncAction.run(() => super.logout());
  }

  late final _$connectChatAsyncAction = AsyncAction(
    '_TwitchChatStore.connectChat',
    context: context,
  );

  @override
  Future<void> connectChat() {
    return _$connectChatAsyncAction.run(() => super.connectChat());
  }

  late final _$refreshSelectedChannelLiveAsyncAction = AsyncAction(
    '_TwitchChatStore.refreshSelectedChannelLive',
    context: context,
  );

  @override
  Future<void> refreshSelectedChannelLive() {
    return _$refreshSelectedChannelLiveAsyncAction.run(
      () => super.refreshSelectedChannelLive(),
    );
  }

  late final _$addChannelAsyncAction = AsyncAction(
    '_TwitchChatStore.addChannel',
    context: context,
  );

  @override
  Future<void> addChannel(TwitchChannelRef ref) {
    return _$addChannelAsyncAction.run(() => super.addChannel(ref));
  }

  late final _$removeChannelAsyncAction = AsyncAction(
    '_TwitchChatStore.removeChannel',
    context: context,
  );

  @override
  Future<void> removeChannel(String id) {
    return _$removeChannelAsyncAction.run(() => super.removeChannel(id));
  }

  late final _$selectChannelAsyncAction = AsyncAction(
    '_TwitchChatStore.selectChannel',
    context: context,
  );

  @override
  Future<void> selectChannel(String? id) {
    return _$selectChannelAsyncAction.run(() => super.selectChannel(id));
  }

  late final _$sendChatMessageAsyncAction = AsyncAction(
    '_TwitchChatStore.sendChatMessage',
    context: context,
  );

  @override
  Future<bool> sendChatMessage(String text) {
    return _$sendChatMessageAsyncAction.run(() => super.sendChatMessage(text));
  }

  late final _$deleteMessageAsyncAction = AsyncAction(
    '_TwitchChatStore.deleteMessage',
    context: context,
  );

  @override
  Future<bool> deleteMessage(ChatMessageEvent event) {
    return _$deleteMessageAsyncAction.run(() => super.deleteMessage(event));
  }

  late final _$clearSelectedChannelChatAsyncAction = AsyncAction(
    '_TwitchChatStore.clearSelectedChannelChat',
    context: context,
  );

  @override
  Future<bool> clearSelectedChannelChat() {
    return _$clearSelectedChannelChatAsyncAction.run(
      () => super.clearSelectedChannelChat(),
    );
  }

  late final _$updateSelectedChatSettingsAsyncAction = AsyncAction(
    '_TwitchChatStore.updateSelectedChatSettings',
    context: context,
  );

  @override
  Future<bool> updateSelectedChatSettings({
    bool? emoteMode,
    bool? followerMode,
    int? followerModeDurationMinutes,
    bool? subscriberMode,
    bool? slowMode,
    int? slowModeWaitTimeSeconds,
    bool? uniqueChatMode,
  }) {
    return _$updateSelectedChatSettingsAsyncAction.run(
      () => super.updateSelectedChatSettings(
        emoteMode: emoteMode,
        followerMode: followerMode,
        followerModeDurationMinutes: followerModeDurationMinutes,
        subscriberMode: subscriberMode,
        slowMode: slowMode,
        slowModeWaitTimeSeconds: slowModeWaitTimeSeconds,
        uniqueChatMode: uniqueChatMode,
      ),
    );
  }

  late final _$setShieldModeAsyncAction = AsyncAction(
    '_TwitchChatStore.setShieldMode',
    context: context,
  );

  @override
  Future<bool> setShieldMode(bool isActive) {
    return _$setShieldModeAsyncAction.run(() => super.setShieldMode(isActive));
  }

  late final _$sendAnnouncementAsyncAction = AsyncAction(
    '_TwitchChatStore.sendAnnouncement',
    context: context,
  );

  @override
  Future<bool> sendAnnouncement(String message, String color) {
    return _$sendAnnouncementAsyncAction.run(
      () => super.sendAnnouncement(message, color),
    );
  }

  late final _$refreshRoomModStateAsyncAction = AsyncAction(
    '_TwitchChatStore.refreshRoomModState',
    context: context,
  );

  @override
  Future<void> refreshRoomModState() {
    return _$refreshRoomModStateAsyncAction.run(
      () => super.refreshRoomModState(),
    );
  }

  late final _$pinMessageAsyncAction = AsyncAction(
    '_TwitchChatStore.pinMessage',
    context: context,
  );

  @override
  Future<bool> pinMessage(ChatMessageEvent event) {
    return _$pinMessageAsyncAction.run(() => super.pinMessage(event));
  }

  late final _$unpinMessageAsyncAction = AsyncAction(
    '_TwitchChatStore.unpinMessage',
    context: context,
  );

  @override
  Future<bool> unpinMessage() {
    return _$unpinMessageAsyncAction.run(() => super.unpinMessage());
  }

  late final _$refreshBanInboxAsyncAction = AsyncAction(
    '_TwitchChatStore.refreshBanInbox',
    context: context,
  );

  @override
  Future<void> refreshBanInbox() {
    return _$refreshBanInboxAsyncAction.run(() => super.refreshBanInbox());
  }

  late final _$unbanUserAsyncAction = AsyncAction(
    '_TwitchChatStore.unbanUser',
    context: context,
  );

  @override
  Future<bool> unbanUser(String userId) {
    return _$unbanUserAsyncAction.run(() => super.unbanUser(userId));
  }

  late final _$resolveUnbanRequestAsyncAction = AsyncAction(
    '_TwitchChatStore.resolveUnbanRequest',
    context: context,
  );

  @override
  Future<bool> resolveUnbanRequest(String requestId, {required bool approved}) {
    return _$resolveUnbanRequestAsyncAction.run(
      () => super.resolveUnbanRequest(requestId, approved: approved),
    );
  }

  late final _$warnUserAsyncAction = AsyncAction(
    '_TwitchChatStore.warnUser',
    context: context,
  );

  @override
  Future<bool> warnUser(String targetUserId, String reason) {
    return _$warnUserAsyncAction.run(
      () => super.warnUser(targetUserId, reason),
    );
  }

  late final _$resolveAutoModMessageAsyncAction = AsyncAction(
    '_TwitchChatStore.resolveAutoModMessage',
    context: context,
  );

  @override
  Future<bool> resolveAutoModMessage(String messageId, {required bool allow}) {
    return _$resolveAutoModMessageAsyncAction.run(
      () => super.resolveAutoModMessage(messageId, allow: allow),
    );
  }

  late final _$_TwitchChatStoreActionController = ActionController(
    name: '_TwitchChatStore',
    context: context,
  );

  @override
  void cancelLogin() {
    final _$actionInfo = _$_TwitchChatStoreActionController.startAction(
      name: '_TwitchChatStore.cancelLogin',
    );
    try {
      return super.cancelLogin();
    } finally {
      _$_TwitchChatStoreActionController.endAction(_$actionInfo);
    }
  }

  @override
  void ensureChannel(TwitchChannelRef ref) {
    final _$actionInfo = _$_TwitchChatStoreActionController.startAction(
      name: '_TwitchChatStore.ensureChannel',
    );
    try {
      return super.ensureChannel(ref);
    } finally {
      _$_TwitchChatStoreActionController.endAction(_$actionInfo);
    }
  }

  @override
  void setReplyTarget(ChatMessageEvent event) {
    final _$actionInfo = _$_TwitchChatStoreActionController.startAction(
      name: '_TwitchChatStore.setReplyTarget',
    );
    try {
      return super.setReplyTarget(event);
    } finally {
      _$_TwitchChatStoreActionController.endAction(_$actionInfo);
    }
  }

  @override
  void clearReplyTarget() {
    final _$actionInfo = _$_TwitchChatStoreActionController.startAction(
      name: '_TwitchChatStore.clearReplyTarget',
    );
    try {
      return super.clearReplyTarget();
    } finally {
      _$_TwitchChatStoreActionController.endAction(_$actionInfo);
    }
  }

  @override
  Future<bool> timeoutUser(String targetUserId, int durationSeconds) {
    final _$actionInfo = _$_TwitchChatStoreActionController.startAction(
      name: '_TwitchChatStore.timeoutUser',
    );
    try {
      return super.timeoutUser(targetUserId, durationSeconds);
    } finally {
      _$_TwitchChatStoreActionController.endAction(_$actionInfo);
    }
  }

  @override
  Future<bool> banUser(String targetUserId) {
    final _$actionInfo = _$_TwitchChatStoreActionController.startAction(
      name: '_TwitchChatStore.banUser',
    );
    try {
      return super.banUser(targetUserId);
    } finally {
      _$_TwitchChatStoreActionController.endAction(_$actionInfo);
    }
  }

  @override
  Future<void> refreshPinnedMessage() {
    final _$actionInfo = _$_TwitchChatStoreActionController.startAction(
      name: '_TwitchChatStore.refreshPinnedMessage',
    );
    try {
      return super.refreshPinnedMessage();
    } finally {
      _$_TwitchChatStoreActionController.endAction(_$actionInfo);
    }
  }

  @override
  void applyAutoModMessageHold(AutoModMessageHoldEvent event) {
    final _$actionInfo = _$_TwitchChatStoreActionController.startAction(
      name: '_TwitchChatStore.applyAutoModMessageHold',
    );
    try {
      return super.applyAutoModMessageHold(event);
    } finally {
      _$_TwitchChatStoreActionController.endAction(_$actionInfo);
    }
  }

  @override
  void applyAutoModMessageUpdate(AutoModMessageUpdateEvent event) {
    final _$actionInfo = _$_TwitchChatStoreActionController.startAction(
      name: '_TwitchChatStore.applyAutoModMessageUpdate',
    );
    try {
      return super.applyAutoModMessageUpdate(event);
    } finally {
      _$_TwitchChatStoreActionController.endAction(_$actionInfo);
    }
  }

  @override
  void _appendMessage(ChatMessageEvent event) {
    final _$actionInfo = _$_TwitchChatStoreActionController.startAction(
      name: '_TwitchChatStore._appendMessage',
    );
    try {
      return super._appendMessage(event);
    } finally {
      _$_TwitchChatStoreActionController.endAction(_$actionInfo);
    }
  }

  @override
  void reconnectAfterResume() {
    final _$actionInfo = _$_TwitchChatStoreActionController.startAction(
      name: '_TwitchChatStore.reconnectAfterResume',
    );
    try {
      return super.reconnectAfterResume();
    } finally {
      _$_TwitchChatStoreActionController.endAction(_$actionInfo);
    }
  }

  @override
  void applyIrcFirstMessage(String messageId) {
    final _$actionInfo = _$_TwitchChatStoreActionController.startAction(
      name: '_TwitchChatStore.applyIrcFirstMessage',
    );
    try {
      return super.applyIrcFirstMessage(messageId);
    } finally {
      _$_TwitchChatStoreActionController.endAction(_$actionInfo);
    }
  }

  @override
  void debugInjectMessage(ChatMessageEvent event) {
    final _$actionInfo = _$_TwitchChatStoreActionController.startAction(
      name: '_TwitchChatStore.debugInjectMessage',
    );
    try {
      return super.debugInjectMessage(event);
    } finally {
      _$_TwitchChatStoreActionController.endAction(_$actionInfo);
    }
  }

  @override
  void _appendNotification(ChatNotificationEvent event) {
    final _$actionInfo = _$_TwitchChatStoreActionController.startAction(
      name: '_TwitchChatStore._appendNotification',
    );
    try {
      return super._appendNotification(event);
    } finally {
      _$_TwitchChatStoreActionController.endAction(_$actionInfo);
    }
  }

  @override
  void appendChatMessageForTest(ChatMessageEvent event) {
    final _$actionInfo = _$_TwitchChatStoreActionController.startAction(
      name: '_TwitchChatStore.appendChatMessageForTest',
    );
    try {
      return super.appendChatMessageForTest(event);
    } finally {
      _$_TwitchChatStoreActionController.endAction(_$actionInfo);
    }
  }

  @override
  void appendChatNotificationForTest(ChatNotificationEvent event) {
    final _$actionInfo = _$_TwitchChatStoreActionController.startAction(
      name: '_TwitchChatStore.appendChatNotificationForTest',
    );
    try {
      return super.appendChatNotificationForTest(event);
    } finally {
      _$_TwitchChatStoreActionController.endAction(_$actionInfo);
    }
  }

  @override
  void applyMessageDelete(ChatMessageDeleteEvent event) {
    final _$actionInfo = _$_TwitchChatStoreActionController.startAction(
      name: '_TwitchChatStore.applyMessageDelete',
    );
    try {
      return super.applyMessageDelete(event);
    } finally {
      _$_TwitchChatStoreActionController.endAction(_$actionInfo);
    }
  }

  @override
  void applyChannelModerate(ChannelModerateEvent event) {
    final _$actionInfo = _$_TwitchChatStoreActionController.startAction(
      name: '_TwitchChatStore.applyChannelModerate',
    );
    try {
      return super.applyChannelModerate(event);
    } finally {
      _$_TwitchChatStoreActionController.endAction(_$actionInfo);
    }
  }

  @override
  void applyModerationDelete(String messageId, String actorName) {
    final _$actionInfo = _$_TwitchChatStoreActionController.startAction(
      name: '_TwitchChatStore.applyModerationDelete',
    );
    try {
      return super.applyModerationDelete(messageId, actorName);
    } finally {
      _$_TwitchChatStoreActionController.endAction(_$actionInfo);
    }
  }

  @override
  void applyModerationTimeout(String targetUserId, Duration duration) {
    final _$actionInfo = _$_TwitchChatStoreActionController.startAction(
      name: '_TwitchChatStore.applyModerationTimeout',
    );
    try {
      return super.applyModerationTimeout(targetUserId, duration);
    } finally {
      _$_TwitchChatStoreActionController.endAction(_$actionInfo);
    }
  }

  @override
  void applyModerationBan(String targetUserId) {
    final _$actionInfo = _$_TwitchChatStoreActionController.startAction(
      name: '_TwitchChatStore.applyModerationBan',
    );
    try {
      return super.applyModerationBan(targetUserId);
    } finally {
      _$_TwitchChatStoreActionController.endAction(_$actionInfo);
    }
  }

  @override
  void applyClearUserMessages(String targetUserId, {String? broadcasterId}) {
    final _$actionInfo = _$_TwitchChatStoreActionController.startAction(
      name: '_TwitchChatStore.applyClearUserMessages',
    );
    try {
      return super.applyClearUserMessages(
        targetUserId,
        broadcasterId: broadcasterId,
      );
    } finally {
      _$_TwitchChatStoreActionController.endAction(_$actionInfo);
    }
  }

  @override
  void applyChatClear({String? broadcasterId}) {
    final _$actionInfo = _$_TwitchChatStoreActionController.startAction(
      name: '_TwitchChatStore.applyChatClear',
    );
    try {
      return super.applyChatClear(broadcasterId: broadcasterId);
    } finally {
      _$_TwitchChatStoreActionController.endAction(_$actionInfo);
    }
  }

  @override
  String toString() {
    return '''
authState: ${authState},
authError: ${authError},
pendingUserCode: ${pendingUserCode},
pendingVerificationUri: ${pendingVerificationUri},
user: ${user},
chatConnection: ${chatConnection},
chatError: ${chatError},
chatConnectedAt: ${chatConnectedAt},
sendingChat: ${sendingChat},
sendChatError: ${sendChatError},
replyTarget: ${replyTarget},
selectedChannelId: ${selectedChannelId},
selectedChannelIsLive: ${selectedChannelIsLive},
selectedChannelViewerCount: ${selectedChannelViewerCount},
lifecycleVersion: ${lifecycleVersion},
roomChatSettings: ${roomChatSettings},
roomShieldModeActive: ${roomShieldModeActive},
pinnedMessage: ${pinnedMessage},
banInboxLoading: ${banInboxLoading},
banInboxError: ${banInboxError},
isLoggedIn: ${isLoggedIn}
    ''';
  }
}
