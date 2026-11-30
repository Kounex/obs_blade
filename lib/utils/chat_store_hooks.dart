import 'package:get_it/get_it.dart';

import '../stores/views/activity.dart';
import '../stores/views/chat_mentions.dart';
import '../stores/views/chat_tts.dart';
import 'get_it_helper.dart';

/// A platform chat store (Twitch, YouTube, Kick) was just created - every
/// platform store's `onCreated` in `main.dart`. The listeners that follow
/// the chat stores attach to it here; none of them creates a platform
/// store itself (that would start its sign-in / polling for a chat nobody
/// opened).
///
/// Mentions follow every chat from its first row, so their store is
/// created here; text-to-speech and the activity feed only when they
/// exist already.
void notifyChatStoreCreated() {
  final getIt = GetIt.instance;
  if (getIt.isRegistered<ChatMentionsStore>()) {
    getIt<ChatMentionsStore>().chatStoreCreated();
  }
  if (lazySingletonCreated<ChatTtsStore>()) {
    getIt<ChatTtsStore>().chatStoreCreated();
  }
  if (lazySingletonCreated<ActivityStore>()) {
    getIt<ActivityStore>().chatStoreCreated();
  }
}
