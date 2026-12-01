import 'dart:async';
import 'dart:collection';
import 'package:obs_blade/utils/youtube/youtube_channel_search_service.dart';

import 'package:obs_blade/types/classes/youtube/youtube_chat_message.dart';
import 'package:obs_blade/types/classes/youtube/youtube_device_code.dart';
import 'package:obs_blade/types/classes/youtube/youtube_token.dart';
import 'package:obs_blade/utils/youtube/youtube_auth_service.dart';
import 'package:obs_blade/utils/youtube/youtube_live_broadcast.dart';
import 'package:obs_blade/utils/youtube/youtube_live_chat_service.dart';
import 'package:obs_blade/utils/youtube/youtube_live_chat_stream.dart';
import 'package:obs_blade/utils/youtube/youtube_live_resolver.dart';
import 'package:obs_blade/utils/youtube_target.dart';

class FakeYouTubeAuthService extends YouTubeAuthService {
  String clientId = 'client-id';
  YouTubeAuthException? failPollWith;

  /// A [YouTubeAuthException] (HTTP answer) or any other exception
  /// (no answer at all — offline).
  Object? failRefreshWith;
  Object? failChannelTitleWith;
  String? channelTitleResult = 'My Channel';
  String channelIdResult = 'UCownchannel000000000000';
  String? revokedToken;

  /// Scopes the returned [YouTubeToken] carries (default: the YouTube
  /// scope the device flow requests).
  List<String> tokenScopes = kYouTubeChatScopes;

  static YouTubeToken token({List<String>? scope}) => YouTubeToken(
    accessToken: 'access-1',
    refreshToken: 'refresh-1',
    expiresIn: 3600,
    scope: scope ?? kYouTubeChatScopes,
  );

  @override
  String resolveClientId() => this.clientId;

  @override
  Future<YouTubeDeviceCode> requestDeviceCode() async =>
      const YouTubeDeviceCode(
        deviceCode: 'dev',
        userCode: 'ABCD-EFGH',
        verificationUrl: 'https://www.google.com/device',
        expiresIn: 1800,
        interval: 0,
      );

  @override
  Future<YouTubeToken> pollForToken(
    YouTubeDeviceCode deviceCode, {
    required FutureOr<void> Function() onPending,
    required bool Function() isCancelled,
  }) async {
    if (isCancelled()) throw const YouTubeAuthException('Login cancelled');
    if (this.failPollWith != null) throw this.failPollWith!;
    return FakeYouTubeAuthService.token(scope: this.tokenScopes);
  }

  @override
  Future<YouTubeOwnChannel?> fetchOwnChannel(String accessToken) async {
    this.fetchOwnChannelCalls++;
    if (this.failChannelTitleWith != null) throw this.failChannelTitleWith!;
    if (this.noChannel) return null;
    return YouTubeOwnChannel(
      id: this.channelIdResult,
      title: this.channelTitleResult,
    );
  }

  int fetchOwnChannelCalls = 0;

  /// The account has no YouTube channel (`channels.list?mine=true` → no
  /// items)
  bool noChannel = false;

  int refreshCalls = 0;
  String? lastRefreshToken;

  /// Access token a successful refresh hands out.
  String refreshedAccessToken = 'access-1';

  /// Holds [refreshToken] open until completed (a sign-out / new sign-in
  /// can land while a refresh is out). The outcome is decided at call
  /// time, like a request already on the wire.
  Completer<void>? refreshGate;

  @override
  Future<YouTubeToken> refreshToken(String refreshToken) async {
    this.refreshCalls++;
    this.lastRefreshToken = refreshToken;
    final failure = this.failRefreshWith;
    final accessToken = this.refreshedAccessToken;
    final gate = this.refreshGate;
    if (gate != null) await gate.future;
    if (failure != null) throw failure;
    return YouTubeToken(
      accessToken: accessToken,
      refreshToken: 'refresh-1',
      expiresIn: 3600,
      scope: this.tokenScopes,
    );
  }

  @override
  Future<void> revoke(String accessToken) async {
    this.revokedToken = accessToken;
  }
}

class FakeYouTubeLiveChatService extends YouTubeLiveChatService {
  /// handle (no `@`, as asked) → channel id; missing = no such handle
  final Map<String, String?> handleIds = <String, String?>{};
  final List<({String handle, String? accessToken, String? apiKey})>
  handleCalls = [];
  Object? handleThrows;

  @override
  Future<String?> channelIdForHandle(
    String handle, {
    String? accessToken,
    String? apiKey,
  }) async {
    this.handleCalls.add((
      handle: handle,
      accessToken: accessToken,
      apiKey: apiKey,
    ));
    if (this.handleThrows != null) throw this.handleThrows!;
    return this.handleIds[handle];
  }

  /// videoId → activeLiveChatId; a missing key resolves to null (not
  /// live / no active chat).
  final Map<String, String?> liveChatIds = <String, String>{};

  /// videoId → concurrentViewers; a missing key resolves to null.
  final Map<String, int?> viewerCounts = <String, int?>{};
  int resolveCalls = 0;
  Object? resolveThrows;

  /// Scripted poll responses — each entry is a [YouTubeLiveChatPage] or
  /// an [Exception] to throw. When empty, [listMessages] parks on a
  /// completer (the poll loop then idles until the test tears down or
  /// [pushPollResponse] delivers the next response).
  final Queue<Object> pollResponses = Queue<Object>();
  int listCalls = 0;

  Completer<YouTubeLiveChatPage>? _parked;

  /// Whether the poll loop is currently parked inside [listMessages].
  bool get isParked => this._parked != null;

  /// Deliver a poll response — completes the parked [listMessages] call
  /// when the loop is waiting, queues it otherwise.
  void pushPollResponse(Object response) {
    final parked = this._parked;
    if (parked == null) {
      this.pollResponses.add(response);
      return;
    }
    this._parked = null;
    if (response is Exception) {
      parked.completeError(response);
    } else {
      parked.complete(response as YouTubeLiveChatPage);
    }
  }

  /// Page tokens per [listMessages] call — asserts token threading.
  final List<String?> listPageTokens = <String?>[];

  int insertCalls = 0;
  String? lastInsertMessage;
  Object? insertThrows;
  YouTubeChatMessage Function(String message)? insertResult;
  Completer<YouTubeChatMessage>? insertGate;
  String? lastInsertChatId;

  final List<String> deletedMessageIds = <String>[];
  Object? deleteThrows;

  final List<({String channelId, int? durationSeconds})> banCalls =
      <({String channelId, int? durationSeconds})>[];
  Object? banThrows;
  String? banId = 'ban-1';

  final List<({String question, List<String> options})> pollCalls =
      <({String question, List<String> options})>[];
  Object? pollThrows;
  final List<String> closePollCalls = <String>[];

  final List<YouTubeChatModerator> moderators = <YouTubeChatModerator>[];
  Object? moderatorsThrows;
  final List<String> addModeratorCalls = <String>[];
  final List<String> removeModeratorCalls = <String>[];

  final List<String> unbanCalls = <String>[];
  Object? unbanThrows;

  final List<String> fetchChannelCalls = <String>[];
  YouTubeChannelInfo? fetchChannelResult;
  Object? fetchChannelThrows;

  /// Scripted `liveBroadcasts.list` answers (the "You" entry's live
  /// lookup): each call takes the next one - a `List<YouTubeLiveBroadcast>`
  /// or an exception to throw - and the last one repeats. Default: no
  /// broadcast on air (Google answers `items: []`).
  List<Object> broadcastAnswers = <Object>[const <YouTubeLiveBroadcast>[]];
  int _nextBroadcastAnswer = 0;

  /// Access token per `liveBroadcasts.list` call
  final List<String> broadcastTokens = <String>[];

  int get broadcastCalls => this.broadcastTokens.length;

  @override
  Future<List<YouTubeLiveBroadcast>> listActiveBroadcasts({
    required String accessToken,
  }) async {
    this.broadcastTokens.add(accessToken);
    final answers = this.broadcastAnswers;
    final answer =
        answers[this._nextBroadcastAnswer < answers.length
            ? this._nextBroadcastAnswer
            : answers.length - 1];
    this._nextBroadcastAnswer++;
    if (answer is Exception) throw answer;
    return answer as List<YouTubeLiveBroadcast>;
  }

  @override
  Future<String?> getActiveLiveChatId(
    String videoId, {
    String? apiKey,
    String? accessToken,
  }) async {
    this.resolveCalls++;
    if (this.resolveThrows != null) throw this.resolveThrows!;
    return this.liveChatIds[videoId];
  }

  @override
  Future<YouTubeLiveStreamingDetails> resolveLiveStreamingDetails(
    String videoId, {
    String? apiKey,
    String? accessToken,
  }) async {
    this.resolveCalls++;
    if (this.resolveThrows != null) throw this.resolveThrows!;
    return YouTubeLiveStreamingDetails(
      liveChatId: this.liveChatIds[videoId],
      concurrentViewers: this.viewerCounts[videoId],
    );
  }

  @override
  Future<YouTubeLiveChatPage> listMessages(
    String liveChatId,
    String? pageToken, {
    String? apiKey,
    String? accessToken,
  }) async {
    this.listCalls++;
    this.listPageTokens.add(pageToken);
    if (this.pollResponses.isEmpty) {
      // Idle — the store cancels the loop via its generation guard.
      final parked = Completer<YouTubeLiveChatPage>();
      this._parked = parked;
      return parked.future;
    }
    final next = this.pollResponses.removeFirst();
    if (next is Exception) throw next;
    return next as YouTubeLiveChatPage;
  }

  /// Scripted `streamList` calls - each call opens the next one. None
  /// queued: the stream isn't served ([YouTubeStreamFallbackException],
  /// like a key or network gRPC can't use), so the chat polls - what
  /// every test that doesn't script a stream relies on.
  final Queue<FakeChatStream> streams = Queue<FakeChatStream>();
  int streamCalls = 0;

  /// Page tokens per [streamMessages] call — asserts resume threading.
  final List<String?> streamPageTokens = <String?>[];

  @override
  Stream<YouTubeLiveChatPage> streamMessages(
    String liveChatId,
    String? pageToken, {
    String? apiKey,
    String? accessToken,
    void Function()? onOpen,
  }) {
    this.streamCalls++;
    this.streamPageTokens.add(pageToken);
    if (this.streams.isEmpty) {
      return Stream.error(
        const YouTubeStreamFallbackException('No stream scripted'),
      );
    }
    return this.streams.removeFirst().openForTest(onOpen);
  }

  @override
  Future<YouTubeChatMessage> insert({
    required String accessToken,
    required String liveChatId,
    required String message,
  }) async {
    this.insertCalls++;
    this.lastInsertMessage = message;
    this.lastInsertChatId = liveChatId;
    if (this.insertThrows != null) throw this.insertThrows!;
    if (this.insertGate != null) return this.insertGate!.future;
    if (this.insertResult != null) return this.insertResult!(message);
    return YouTubeChatMessage(
      id: 'sent-${this.insertCalls}',
      snippet: YouTubeChatMessageSnippet(
        type: YouTubeChatMessageType.textMessage,
        publishedAt: DateTime.utc(2026, 9, 3),
        authorChannelId: 'self',
        displayMessage: message,
        textMessageDetails: YouTubeTextMessageDetails(messageText: message),
      ),
    );
  }

  @override
  Future<void> delete({
    required String accessToken,
    required String messageId,
  }) async {
    this.deletedMessageIds.add(messageId);
    if (this.deleteThrows != null) throw this.deleteThrows!;
  }

  @override
  Future<String?> ban({
    required String accessToken,
    required String liveChatId,
    required String channelId,
    int? durationSeconds,
  }) async {
    this.banCalls.add((channelId: channelId, durationSeconds: durationSeconds));
    if (this.banThrows != null) throw this.banThrows!;
    return this.banId;
  }

  @override
  Future<YouTubeChatMessage> createPoll({
    required String accessToken,
    required String liveChatId,
    required String question,
    required List<String> options,
  }) async {
    this.pollCalls.add((question: question, options: options));
    if (this.pollThrows != null) throw this.pollThrows!;
    return YouTubeChatMessage(
      id: 'poll-1',
      snippet: YouTubeChatMessageSnippet(
        type: YouTubeChatMessageType.poll,
        publishedAt: DateTime.utc(2026, 9, 25),
        pollDetails: YouTubePollDetails(
          metadata: YouTubePollMetadata(
            questionText: question,
            options: [
              for (final option in options)
                YouTubePollOption(optionText: option),
            ],
            status: 'active',
          ),
        ),
      ),
    );
  }

  @override
  Future<void> closePoll({
    required String accessToken,
    required String pollMessageId,
  }) async {
    this.closePollCalls.add(pollMessageId);
  }

  @override
  Future<List<YouTubeChatModerator>> listModerators({
    required String accessToken,
    required String liveChatId,
  }) async {
    if (this.moderatorsThrows != null) throw this.moderatorsThrows!;
    return List.of(this.moderators);
  }

  @override
  Future<YouTubeChatModerator?> addModerator({
    required String accessToken,
    required String liveChatId,
    required String channelId,
  }) async {
    this.addModeratorCalls.add(channelId);
    final moderator = YouTubeChatModerator(
      id: 'mod-$channelId',
      channelId: channelId,
      displayName: 'Mod $channelId',
    );
    this.moderators.add(moderator);
    return moderator;
  }

  @override
  Future<void> removeModerator({
    required String accessToken,
    required String moderatorId,
  }) async {
    this.removeModeratorCalls.add(moderatorId);
    this.moderators.removeWhere((m) => m.id == moderatorId);
  }

  @override
  Future<void> unban({
    required String accessToken,
    required String banId,
  }) async {
    this.unbanCalls.add(banId);
    if (this.unbanThrows != null) throw this.unbanThrows!;
  }

  @override
  Future<YouTubeChannelInfo?> fetchChannel(
    String channelId, {
    String? apiKey,
  }) async {
    this.fetchChannelCalls.add(channelId);
    if (this.fetchChannelThrows != null) throw this.fetchChannelThrows!;
    return this.fetchChannelResult;
  }
}

/// Scripted `channel → live video id` answers for [YouTubeLiveResolver].
/// Each call pops the next scripted answer (a video id, `null` for "not
/// live", or an [Exception] to throw); once the script is exhausted the
/// last answer repeats.
class FakeYouTubeLiveResolver extends YouTubeLiveResolver {
  final List<Object?> answers;
  final List<String> calls = <String>[];
  int _next = 0;

  FakeYouTubeLiveResolver([List<Object?>? answers])
    : answers = answers ?? <Object?>[null];

  @override
  Future<String?> resolveLiveVideoId(YouTubeChannelTarget channel) async {
    this.calls.add(channel.path);
    final answer =
        this.answers[this._next < this.answers.length
            ? this._next
            : this.answers.length - 1];
    this._next++;
    if (answer is Exception) throw answer;
    return answer as String?;
  }
}

/// The YouTube Add chat sheet's reads, scripted: [results] per query,
/// [subscriptions], optional throws. No cache (each query reaches it).
/// `/live` answers per channel path: a video id, null (not live) or an
/// exception (no clear answer); paths not in [answers] get [fallback]
class KeyedLiveResolver extends YouTubeLiveResolver {
  final Map<String, Object?> answers;
  final Object? fallback;
  final List<String> calls = [];

  KeyedLiveResolver(this.answers, {this.fallback});

  @override
  Future<String?> resolveLiveVideoId(YouTubeChannelTarget channel) async {
    this.calls.add(channel.path);
    final answer = this.answers.containsKey(channel.path)
        ? this.answers[channel.path]
        : this.fallback;
    if (answer is Exception) throw answer;
    return answer as String?;
  }
}

class FakeChannelSearchService extends YouTubeChannelSearchService {
  final Map<String, List<YouTubeChannelSuggestion>> results = {};
  final List<String> searchCalls = [];
  Object? searchThrows;

  List<YouTubeChannelSuggestion> subscriptions = const [];
  int subscriptionCalls = 0;
  Object? subscriptionsThrows;

  @override
  List<YouTubeChannelSuggestion>? cached(String query) => null;

  /// Pasted channel path → its other form's target keys (the real lookup
  /// is `channels.list?forHandle=` / `?id=`); missing = lookup failed.
  final Map<String, Set<String>> aliases = {};

  @override
  Future<Set<String>> aliasKeysFor(
    YouTubeChannelTarget target, {
    required String apiKey,
  }) async => this.aliases[target.path] ?? const {};

  @override
  Future<List<YouTubeChannelSuggestion>> searchChannels(
    String query, {
    required String apiKey,
  }) async {
    this.searchCalls.add(query);
    if (this.searchThrows != null) throw this.searchThrows!;
    return this.results[query] ?? const [];
  }

  @override
  Future<List<YouTubeChannelSuggestion>> listSubscriptions({
    required String accessToken,
    String? apiKey,
  }) async {
    this.subscriptionCalls++;
    if (this.subscriptionsThrows != null) throw this.subscriptionsThrows!;
    return this.subscriptions;
  }
}

/// One scripted `streamList` call: [open] = Google accepted it (billed),
/// [add] a page, [end] = the server closed it, [fail] = an error answer.
/// Like the real streamer, a page and a clean end open the call too.
class FakeChatStream {
  final StreamController<YouTubeLiveChatPage> _controller =
      StreamController<YouTubeLiveChatPage>();
  void Function()? _onOpen;

  /// The read loop closed it (superseded / switched away)
  bool cancelled = false;

  /// The store subscribed (the call went out)
  bool listened = false;

  /// The call going out (a fake service's `streamMessages`)
  Stream<YouTubeLiveChatPage> openForTest(void Function()? onOpen) {
    this._onOpen = onOpen;
    this._controller.onListen = () => this.listened = true;
    this._controller.onCancel = () => this.cancelled = true;
    return this._controller.stream;
  }

  bool _opened = false;

  void open() {
    if (this._opened) return;
    this._opened = true;
    this._onOpen?.call();
  }

  void add(YouTubeLiveChatPage page) {
    this.open();
    this._controller.add(page);
  }

  Future<void> end() {
    this.open();
    return this._controller.close();
  }

  Future<void> fail(Object error) {
    this._controller.addError(error);
    return this._controller.close();
  }
}

/// A `liveBroadcast` as `liveBroadcasts.list` returns it (status from
/// Google's lifeCycleStatus list; a `live` one carries actualStartTime)
YouTubeLiveBroadcast fakeBroadcast(
  String videoId, {
  String status = 'live',
  String privacy = 'public',
  DateTime? startedAt,
  DateTime? endedAt,
}) => YouTubeLiveBroadcast(
  id: videoId,
  lifeCycleStatus: status,
  privacyStatus: privacy,
  liveChatId: 'chat-$videoId',
  channelId: 'UCownchannel000000000000',
  actualStartTime:
      startedAt ?? (status == 'live' ? DateTime.utc(2026, 11, 30, 18) : null),
  actualEndTime: endedAt,
);
