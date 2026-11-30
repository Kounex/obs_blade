import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mobx/mobx.dart';
import 'package:obs_blade/stores/views/youtube_chat.dart';
import 'package:obs_blade/utils/youtube_target.dart';
import 'package:obs_blade/views/dashboard/widgets/obs_widgets/stream_chat/native_youtube_chat_view.dart';

import 'support/shots_harness.dart';

/// The "You" entry between streams, as `liveBroadcasts.list` answers it
/// (C1, 2026-11-30): live streaming not turned on, a refused lookup, and
/// plain "not live" for comparison - phone, 320 pt, tablet.
void main() {
  final harness = ShotsHarness();

  setUpAll(ShotsHarness.loadFonts);
  setUp(harness.setUp);
  tearDown(harness.tearDown);

  YouTubeChatStore ownStore({bool notEnabled = false, String? error}) {
    final store = YouTubeChatStore(isProResolver: () => false);
    GetIt.instance.registerSingleton<YouTubeChatStore>(store);
    addTearDown(GetIt.instance.reset);
    runInAction(() {
      store.ownChannel = YouTubeChatChannel(
        label: kYouTubeOwnChannelLabel,
        target: parseYouTubeTarget('UCKp5ownchannel000000000')!,
        isOwn: true,
        title: 'Brand Channel',
      );
      store.selectedChannelLabel = kYouTubeOwnChannelLabel;
      store.chatConnection = YouTubeChatConnectionState.offline;
      store.awaitingLiveStream = true;
      store.ownLiveStreamingNotEnabled = notEnabled;
      store.chatError = error;
    });
    return store;
  }

  const view = Material(child: NativeYouTubeChatView());

  for (final (name, size) in [
    ('', kShotPhone),
    ('_narrow', const Size(320, 640)),
    ('_tablet', kShotTablet),
  ]) {
    testWidgets('live streaming not turned on$name', (tester) async {
      ownStore(notEnabled: true);
      await harness.shot(
        tester,
        'youtube_own_not_enabled$name',
        view,
        size: size,
      );
    });
  }

  testWidgets('lookup refused', (tester) async {
    ownStore(
      error:
          'YouTube didn\'t let the app check whether your channel is live '
          '(signing in again may help)',
    );
    await harness.shot(tester, 'youtube_own_refused', view);
  });

  testWidgets('not live', (tester) async {
    ownStore();
    await harness.shot(tester, 'youtube_own_not_live', view);
  });
}
