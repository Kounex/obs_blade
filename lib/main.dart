import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/widgets.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:obs_blade/models/enums/dashboard_element.dart';
import 'package:obs_blade/models/hotkey.dart';
import 'package:obs_blade/models/past_record_data.dart';
import 'package:obs_blade/stores/pro_store.dart';
import 'package:obs_blade/stores/views/third_party_emotes.dart';
import 'package:obs_blade/stores/views/twitch_badges.dart';
import 'package:obs_blade/stores/views/twitch_emotes.dart';

import 'app.dart';
import 'models/app_log.dart';
import 'models/connection.dart';
import 'models/custom_theme.dart';
import 'models/enums/chat_engine.dart';
import 'models/enums/chat_type.dart';
import 'models/enums/log_level.dart';
import 'models/enums/scene_item_type.dart';
import 'models/hidden_scene.dart';
import 'models/hidden_scene_item.dart';
import 'models/kick_auth.dart';
import 'models/past_stream_data.dart';
import 'models/purchased_tip.dart';
import 'models/twitch_auth.dart';
import 'models/youtube_auth.dart';
import 'purchase_base.dart';
import 'stores/shared/network.dart';
import 'stores/shared/remote_bridge_updates.dart';
import 'stores/shared/tabs.dart';
import 'stores/views/dashboard.dart';
import 'stores/views/home.dart';
import 'stores/views/intro.dart';
import 'stores/views/canvas_view.dart';
import 'stores/views/chat_history.dart';
import 'stores/views/chat_mentions.dart';
import 'utils/chat_store_hooks.dart';
import 'stores/views/chat_tts.dart';
import 'stores/views/combined_chat.dart';
import 'stores/views/activity.dart';
import 'stores/views/youtube_emojis.dart';
import 'stores/views/kick_chat.dart';
import 'stores/views/kick_emotes.dart';
import 'stores/views/logs.dart';
import 'stores/views/statistics.dart';
import 'stores/views/stream_service.dart';
import 'stores/views/twitch_chat.dart';
import 'stores/views/youtube_chat.dart';
import 'types/enums/hive_keys.dart';
import 'utils/general_helper.dart';
import 'utils/wake_lock_helper.dart';
import 'utils/renewing_http_client.dart';
import 'utils/youtube/youtube_quota_meter.dart';
import 'utils/stream_info/twitch_raid_backend.dart';
import 'utils/stream_info/twitch_raid_controller.dart';
import 'utils/stream_info/twitch_poll_backend.dart';
import 'utils/stream_info/twitch_poll_controller.dart';
import 'utils/stream_info/twitch_prediction_backend.dart';
import 'utils/stream_info/twitch_prediction_controller.dart';

class LifecycleWatcher extends StatefulWidget {
  final Widget app;

  const LifecycleWatcher({super.key, required this.app});

  @override
  _LifecycleWatcherState createState() => _LifecycleWatcherState();
}

class _LifecycleWatcherState extends State<LifecycleWatcher>
    with WidgetsBindingObserver {
  late AppLifecycleState _lastLifecycleState;

  /// Set by paused / hidden, cleared on resume - an inactive blip (Control
  /// Center, Face ID, a system sheet) doesn't suspend the app
  bool _wasInBackground = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    applyWakeLockSetting();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lastLifecycleState = state;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      /// A session usually ends here (then a kill): the YouTube quota line
      /// is written on the next call otherwise, merged into the next
      /// session
      if (!_wasInBackground) {
        YouTubeQuotaMeter.logNow(reason: 'app in background');
      }
      _wasInBackground = true;
    }
    GeneralHelper.advLog(_lastLifecycleState);

    if (state == AppLifecycleState.resumed) {
      /// The OS may drop the wake lock while the app is in the background
      applyWakeLockSetting();

      /// iOS takes a suspended app's sockets away - after a real stay in
      /// the background (not Control Center / Face ID / a system sheet)
      /// the chat services' pooled connections start over
      final fromBackground = _wasInBackground;
      if (fromBackground) RenewingHttpClient.renewAll();
      _wasInBackground = false;

      /// A YouTube poll that failed or backed off while suspended restarts
      /// now - app-wide, the Chat tab runs without an OBS dashboard. Only a
      /// store that already runs: creating it here would start a poll
      /// nobody opened.
      final getIt = GetIt.instance;
      if (getIt.isRegistered<YouTubeChatStore>() &&
          getIt.checkLazySingletonInstanceExists<YouTubeChatStore>()) {
        getIt<YouTubeChatStore>().reconnectAfterResume(
          fromBackground: fromBackground,
        );
      }

      /// Twitch / Kick read over sockets iOS took away: a dead or
      /// backing-off connection restarts now, and each engine re-fetches
      /// the background window its socket missed (YouTube's poll cursor
      /// already makes it zero-loss). Same only-when-running guard.
      if (getIt.isRegistered<TwitchChatStore>() &&
          getIt.checkLazySingletonInstanceExists<TwitchChatStore>()) {
        getIt<TwitchChatStore>().reconnectAfterResume();
      }
      if (getIt.isRegistered<KickChatStore>() &&
          getIt.checkLazySingletonInstanceExists<KickChatStore>()) {
        getIt<KickChatStore>().reconnectAfterResume();
      }
    }
  }

  @override
  Widget build(BuildContext context) => this.widget.app;
}

void _initializeStores() {
  /// Shared stores used app-wide
  GetIt.instance.registerLazySingleton<NetworkStore>(() => NetworkStore());
  GetIt.instance.registerLazySingleton<TabsStore>(() => TabsStore());

  /// Each paired PC's last bridge info: the globe, the Remote Access sheet
  /// and the connect prompt all show a pending OBS Blade Remote update
  GetIt.instance.registerLazySingleton<RemoteBridgeUpdates>(
    () => RemoteBridgeUpdates(),
  );
  GetIt.instance.registerLazySingleton<ProStore>(
    /// Fire-and-forget [init] — cold-start restore must not
    /// block store creation.
    () => ProStore()..init(),
    dispose: (store) => store.dispose(),
  );

  /// View stores designated for specific views
  GetIt.instance.registerLazySingleton<IntroStore>(() => IntroStore());
  GetIt.instance.registerLazySingleton<HomeStore>(() => HomeStore());
  GetIt.instance.registerLazySingleton<DashboardStore>(
    () => DashboardStore(),
    dispose: (store) => store.disposeListeners(),
  );
  GetIt.instance.registerLazySingleton<CanvasViewStore>(
    () => CanvasViewStore(),
    dispose: (store) => store.dispose(),
  );
  GetIt.instance.registerLazySingleton<StreamServiceStore>(
    () => StreamServiceStore(),
    dispose: (store) => store.dispose(),
  );
  GetIt.instance.registerLazySingleton<StatisticsStore>(
    () => StatisticsStore(),
  );
  GetIt.instance.registerLazySingleton<LogsStore>(() => LogsStore());
  GetIt.instance.registerLazySingleton<TwitchBadgeStore>(
    () => TwitchBadgeStore(),
  );
  GetIt.instance.registerLazySingleton<ThirdPartyEmoteStore>(
    () => ThirdPartyEmoteStore(),
  );
  GetIt.instance.registerLazySingleton<TwitchEmoteStore>(
    () => TwitchEmoteStore(),
  );
  GetIt.instance.registerLazySingleton<KickEmoteStore>(() => KickEmoteStore());

  /// Session chat history beyond the 500-row buffer caps — one global
  /// store the three chat engines feed on cap eviction; the user cards
  /// read it. In-memory only.
  GetIt.instance.registerLazySingleton<ChatHistoryStore>(
    () => ChatHistoryStore(),
  );
  GetIt.instance.registerLazySingleton<TwitchChatStore>(
    /// Fire-and-forget [init] — cold-start token validation must not
    /// block store creation.
    () => TwitchChatStore()..init(),
    dispose: (store) => store.dispose(),
    onCreated: (_) => notifyChatStoreCreated(),
  );

  /// A raid's countdown outlives the stream info sheet (Helix can't list
  /// a pending raid), so its state is app-lived. Created on the first
  /// Twitch stream info panel - the Twitch store is already up then.
  GetIt.instance.registerLazySingleton<TwitchRaidController>(
    () => TwitchRaidController(
      LiveTwitchRaidBackend(GetIt.instance<TwitchChatStore>()),
    ),
    dispose: (controller) => controller.dispose(),
  );

  /// A running poll / prediction shows in the chat (banner) and its sheet,
  /// and outlives the sheet - app-lived like the raid. Created by the
  /// banner of the own Twitch chat / the sheet - the Twitch store is
  /// already up then.
  GetIt.instance.registerLazySingleton<TwitchPollController>(
    () => TwitchPollController(
      LiveTwitchPollBackend(GetIt.instance<TwitchChatStore>()),
    ),
    dispose: (controller) => controller.dispose(),
  );
  GetIt.instance.registerLazySingleton<TwitchPredictionController>(
    () => TwitchPredictionController(
      LiveTwitchPredictionBackend(GetIt.instance<TwitchChatStore>()),
    ),
    dispose: (controller) => controller.dispose(),
  );
  GetIt.instance.registerLazySingleton<YouTubeChatStore>(
    /// Fire-and-forget [init] — cold-start session pickup must not
    /// block store creation.
    () => YouTubeChatStore()..init(),
    dispose: (store) => store.dispose(),
    onCreated: (_) => notifyChatStoreCreated(),
  );
  GetIt.instance.registerLazySingleton<KickChatStore>(
    /// Fire-and-forget [init] — cold-start channel restore must not
    /// block store creation.
    () => KickChatStore()..init(),
    dispose: (store) => store.dispose(),
    onCreated: (_) => notifyChatStoreCreated(),
  );

  /// Mentions & highlights across every room the chat stores buffer
  /// (the chat bar's @ button). Follows the platform stores that exist -
  /// never creates one ([notifyChatStoreCreated]).
  GetIt.instance.registerLazySingleton<ChatMentionsStore>(
    () => ChatMentionsStore()..chatStoreCreated(),
    dispose: (store) => store.dispose(),
  );
  GetIt.instance.registerLazySingleton<ChatTtsStore>(
    () => ChatTtsStore(),
    dispose: (store) => store.dispose(),
  );

  /// YouTube chat emojis (bundled set + learned) - light, no network on
  /// its own
  GetIt.instance.registerLazySingleton<YouTubeEmojiStore>(
    () => YouTubeEmojiStore()..init(),
    dispose: (store) => store.dispose(),
  );
  GetIt.instance.registerLazySingleton<ActivityStore>(
    () => ActivityStore(),
    dispose: (store) => store.dispose(),
  );
  GetIt.instance.registerLazySingleton<CombinedChatStore>(
    /// Follows the persisted chat type on its own - created at startup
    /// (below) so a restored Combined selection re-activates.
    () => CombinedChatStore()..bindToChatType(),
    dispose: (store) => store.dispose(),
  );
}

Future<void> _initializeHive() async {
  await Hive.initFlutter();

  /// Classes which represent models which therefore get persisted
  Hive.registerAdapter(ConnectionAdapter());
  Hive.registerAdapter(PastStreamDataAdapter());
  Hive.registerAdapter(PastRecordDataAdapter());
  Hive.registerAdapter(CustomThemeAdapter());
  Hive.registerAdapter(HiddenSceneItemAdapter());
  Hive.registerAdapter(HiddenSceneAdapter());
  Hive.registerAdapter(AppLogAdapter());
  Hive.registerAdapter(PurchasedTipAdapter());
  Hive.registerAdapter(HotkeyAdapter());
  Hive.registerAdapter(TwitchAuthAdapter());
  Hive.registerAdapter(YouTubeAuthAdapter());
  Hive.registerAdapter(KickAuthAdapter());

  /// Enums which can also be persisted as part of the models
  Hive.registerAdapter(ChatTypeAdapter());
  Hive.registerAdapter(ChatEngineAdapter());
  Hive.registerAdapter(SceneItemTypeAdapter());
  Hive.registerAdapter(LogLevelAdapter());
  Hive.registerAdapter(DashboardElementAdapter());

  /// Open Hive boxes which are coupled to HiveObjects (models)
  await Hive.openBox<Connection>(
    HiveKeys.SavedConnections.name,
    compactionStrategy: (entries, deletedEntries) => deletedEntries > 50,
  );
  await Hive.openBox<PastStreamData>(
    HiveKeys.PastStreamData.name,
    compactionStrategy: (entries, deletedEntries) => deletedEntries > 50,
  );
  await Hive.openBox<PastRecordData>(
    HiveKeys.PastRecordData.name,
    compactionStrategy: (entries, deletedEntries) => deletedEntries > 50,
  );
  await Hive.openBox<CustomTheme>(
    HiveKeys.CustomTheme.name,
    compactionStrategy: (entries, deletedEntries) => deletedEntries > 50,
  );
  await Hive.openBox<HiddenSceneItem>(
    HiveKeys.HiddenSceneItem.name,
    compactionStrategy: (entries, deletedEntries) => deletedEntries > 50,
  );
  await Hive.openBox<HiddenScene>(
    HiveKeys.HiddenScene.name,
    compactionStrategy: (entries, deletedEntries) => deletedEntries > 50,
  );
  await Hive.openBox<AppLog>(
    HiveKeys.AppLog.name,
    compactionStrategy: (entries, deletedEntries) => deletedEntries > 50,
  );
  await Hive.openBox<PurchasedTip>(
    HiveKeys.PurchasedTip.name,
    compactionStrategy: (entries, deletedEntries) => deletedEntries > 50,
  );
  await Hive.openBox<Hotkey>(
    HiveKeys.Hotkey.name,
    compactionStrategy: (entries, deletedEntries) => deletedEntries > 50,
  );
  await Hive.openBox<TwitchAuth>(
    HiveKeys.TwitchAuth.name,
    compactionStrategy: (entries, deletedEntries) => deletedEntries > 50,
  );
  await Hive.openBox<YouTubeAuth>(
    HiveKeys.YouTubeAuth.name,
    compactionStrategy: (entries, deletedEntries) => deletedEntries > 50,
  );
  await Hive.openBox<KickAuth>(
    HiveKeys.KickAuth.name,
    compactionStrategy: (entries, deletedEntries) => deletedEntries > 50,
  );

  /// Open Hive boxes which are not bound to models
  await Hive.openBox(
    HiveKeys.Settings.name,
    compactionStrategy: (entries, deletedEntries) => deletedEntries > 50,
  );
}

bool _isLogNew(List<LogLevel> level, String entry) =>
    !List<AppLog>.from(
          Hive.box<AppLog>(
            HiveKeys.AppLog.name,
          ).values.where((log) => level.contains(log.level)),
        ).reversed
        .take(5 * level.length)
        .any(
          (prevLog) =>
              DateTime.now().millisecondsSinceEpoch - prevLog.timestampMS <
                  10000 &&
              prevLog.entry == entry,
        );

void _logging(String line, [LogLevel? fixedLevel]) {
  String? stack;

  LogLevel level = LogLevel.Info;
  bool shouldLog = true;
  bool manually = false;

  Iterable<LogLevel> lineLevel = LogLevel.values.where(
    (level) => line.startsWith(level.prefix),
  );

  if (fixedLevel != null || lineLevel.isNotEmpty) {
    manually = true;
    level = lineLevel.first;
    line = line.split(level.prefix)[1];

    shouldLog = line.startsWith('[ON]');

    line = line.split(shouldLog ? '[ON]' : '[OFF]')[1].trim();

    if (line.contains('[STACK]')) {
      List<String> temp = line.split('[STACK]');
      String stack = temp[1].trim();

      if (stack.length > 1024) {
        stack = '${stack.substring(0, 1024)}...';
      }

      line = temp[0].trim();
      stack = stack;
    }
  }

  if (shouldLog &&
      _isLogNew([LogLevel.Info, LogLevel.Warning, LogLevel.Error], line)) {
    Hive.box<AppLog>(HiveKeys.AppLog.name).add(
      AppLog(
        DateTime.now().millisecondsSinceEpoch,
        level,
        line,
        stack,
        manually,
      ),
    );
  }
}

void main() async {
  await runZonedGuarded(
    () async {
      FlutterError.onError = (FlutterErrorDetails details) {
        FlutterError.dumpErrorToConsole(details);
      };
      WidgetsFlutterBinding.ensureInitialized();

      /// Initialize Date Formatting - using European style
      await initializeDateFormatting('de_DE');

      /// Create all store objects and make them available in the app (DI)
      _initializeStores();

      /// Create all hive objects with references to the persistant boxes
      await _initializeHive();

      /// Combined chat follows the persisted chat type from the start (a
      /// restored Combined selection re-activates its sources) - after
      /// Hive, it watches the settings box.
      GetIt.instance<CombinedChatStore>();

      /// Chat text-to-speech resumes when it was left on
      GetIt.instance<ChatTtsStore>().init();

      /// Activity feed: restores its rows and starts collecting for Pro
      /// users who are signed in (fire-and-forget, never blocks start)
      unawaited(GetIt.instance<ActivityStore>().init());

      runApp(const LifecycleWatcher(app: PurchaseBase(child: App())));
    },
    (Object error, StackTrace stack) =>
        _logging('[ERROR][ON] $error\n[STACK]\n$stack'),
    zoneSpecification: ZoneSpecification(
      // handleUncaughtError: (self, parent, zone, error, stackTrace) =>
      //     _logging('$error\n[STACK]\n$stackTrace'),
      print: (self, parent, zone, line) {
        /// First print it out to see them while debugging
        parent.print(zone, line);

        _logging(line);
      },
    ),
  );
}
