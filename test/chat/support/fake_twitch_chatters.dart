import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:obs_blade/utils/twitch/twitch_chatters_controller.dart';
import 'package:obs_blade/utils/twitch/twitch_chatters_service.dart';

/// `GET /chat/chatters` 200 as the reference shows it (Get Chatters,
/// fetched 2026-12-01): `data[]`, `pagination` - `{}` on the last page,
/// not a missing key - and `total`.
http.Response chattersPage(List<String> logins, {String? cursor, int? total}) =>
    http.Response(
      json.encode({
        'data': [
          for (final login in logins)
            {
              'user_id': 'id-$login',
              'user_login': login,
              'user_name': login == 'smittysmithers' ? 'SmittySmithers' : login,
            },
        ],
        'pagination': cursor == null ? <String, Object?>{} : {'cursor': cursor},
        'total': total ?? logins.length,
      }),
      200,
    );

/// A Helix error body as Twitch sends it.
http.Response chattersError(int status, String message) => http.Response(
  json.encode({'error': 'x', 'status': status, 'message': message}),
  status,
);

TwitchChattersPage fakeChattersPage(
  List<String> logins, {
  String? cursor,
  int? total,
}) => TwitchChattersPage(
  chatters: [
    for (final login in logins)
      TwitchChatter(userId: 'id-$login', login: login, displayName: login),
  ],
  cursor: cursor,
  total: total ?? logins.length,
);

/// A scriptable [TwitchChattersBackend]: [answers] answer the calls in
/// order (a [TwitchChattersPage] or a [TwitchChattersException] to
/// throw), each after [gate] when set.
class FakeTwitchChattersBackend implements TwitchChattersBackend {
  @override
  TwitchChattersRoom? room;

  @override
  bool canRead;

  FakeTwitchChattersBackend({
    this.room = (broadcasterId: 'b1', moderatorId: 'me'),
    this.canRead = true,
  });

  final List<Object> answers = [];
  Completer<void>? gate;
  final List<String?> calls = [];

  @override
  Future<TwitchChattersPage> fetch(
    TwitchChattersRoom room, {
    String? after,
  }) async {
    this.calls.add(after);
    final gate = this.gate;
    if (gate != null) await gate.future;
    final answer = this.answers.removeAt(0);
    if (answer is TwitchChattersException) throw answer;
    return answer as TwitchChattersPage;
  }
}
