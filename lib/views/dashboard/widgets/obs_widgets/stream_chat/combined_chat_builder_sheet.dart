import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';

import '../../../../../models/enums/chat_type.dart';
import '../../../../../shared/design/design.dart';
import '../../../../../shared/dialogs/confirmation.dart';
import '../../../../../shared/general/themed/cupertino_button.dart';
import '../../../../../stores/views/combined_chat.dart';
import '../../../../../stores/views/kick_chat.dart';
import '../../../../../stores/views/twitch_chat.dart';
import '../../../../../stores/views/youtube_chat.dart';
import '../../../../../types/classes/combined/combined_combo.dart';
import '../../../../../types/classes/twitch/twitch_channel_ref.dart';
import '../../../../../types/classes/twitch/twitch_channel_search_result.dart';
import '../../../../../types/enums/hive_keys.dart';
import '../../../../../types/enums/settings_keys.dart';
import '../../../../../utils/combined/combined_match_finder.dart';
import '../../../../../utils/youtube/youtube_channel_search_service.dart';
import '../../../../../utils/youtube/youtube_entry_name.dart';
import '../../../../../utils/general_helper.dart';
import '../../../../../utils/modal_handler.dart';
import '../../../../../utils/twitch/twitch_channel_service.dart';
import '../../../../../utils/youtube_target.dart';
import 'chat_type_brand.dart';
import 'chat_username_bar.dart/dialogs/add_edit_youtube_username.dart';
import 'dialogs/add_chat_sheet.dart';
import 'dialogs/kick_add_chat_sheet.dart';
import 'dialogs/youtube_add_chat_sheet.dart';
import 'native_chat_chrome.dart';
import 'native_chat_text_field.dart';

/// Opens the combined chat builder — new combo, or editing [combo].
Future<void> showCombinedChatBuilderSheet(
  BuildContext context, {
  CombinedCombo? combo,
  CombinedMatchFinder? matchFinder,
}) => ModalHandler.showBaseBottomSheet(
  context: context,
  height: BaseSheetHeight.tall,
  builder: (_) =>
      CombinedChatBuilderSheet(combo: combo, matchFinder: matchFinder),
);

/// One platform's pick in the builder.
class _Pick {
  /// Twitch: channel ref; YouTube: label + value; Kick: slug.
  final TwitchChannelRef? twitch;
  final CombinedYouTubeSource? youTube;
  final String? kickSlug;

  /// What the row shows.
  final String label;

  /// The signed-in account's own channel.
  final bool own;

  const _Pick({
    required this.label,
    this.twitch,
    this.youTube,
    this.kickSlug,
    this.own = false,
  });
}

/// Builds or edits a combined chat: one row per platform (the account's
/// own channel, channels already on that platform's list, or another one
/// by name), same-name suggestions for the empty platforms after the
/// first pick (tap to use — never added on their own), an optional name.
/// At least two sources to save.
class CombinedChatBuilderSheet extends StatefulWidget {
  final CombinedCombo? combo;
  final CombinedMatchFinder? matchFinder;

  /// Names a YouTube channel added via "Other…" (test seam)
  final YouTubeEntryNamer? youTubeNamer;

  /// Twitch's Add chat sheet behind "Other…" (test seam)
  final TwitchChannelService? twitchChannelService;

  /// YouTube's Add chat sheet behind "Other…" (test seam)
  final YouTubeChannelSearchService? youTubeSearchService;

  /// Kick's Add chat sheet "Popular live now" language (test seam)
  final String? kickLanguageCode;

  const CombinedChatBuilderSheet({
    super.key,
    this.combo,
    this.matchFinder,
    this.youTubeNamer,
    this.twitchChannelService,
    this.youTubeSearchService,
    this.kickLanguageCode,
  });

  @override
  State<CombinedChatBuilderSheet> createState() =>
      _CombinedChatBuilderSheetState();
}

class _CombinedChatBuilderSheetState extends State<CombinedChatBuilderSheet> {
  static const List<ChatType> _kPlatforms = [
    ChatType.Twitch,
    ChatType.YouTube,
    ChatType.Kick,
  ];

  final Map<ChatType, _Pick> _picks = <ChatType, _Pick>{};

  /// The platform picked first — names the combo when no name is typed.
  ChatType? _primary;
  final TextEditingController _name = TextEditingController();

  /// Suggestions for the platforms without a pick.
  List<CombinedMatch> _matches = const [];
  bool _findingMatches = false;

  int _matchSeq = 0;

  late final CombinedMatchFinder _finder =
      this.widget.matchFinder ??
      CombinedMatchFinder(twitchSearch: _twitchSearch());

  TwitchChatStore get _twitch => GetIt.instance<TwitchChatStore>();
  YouTubeChatStore get _youTube => GetIt.instance<YouTubeChatStore>();
  KickChatStore get _kick => GetIt.instance<KickChatStore>();

  bool get _editing => this.widget.combo != null;

  @override
  void initState() {
    super.initState();

    /// Fresh live tags for the YouTube picker (quota-free, throttled).
    unawaited(this._youTube.refreshChannelLivePreviews());
    final combo = this.widget.combo;
    if (combo != null) {
      this._name.text = combo.name ?? '';
      this._primary = combo.primary;
      if (combo.twitch case final ref?) {
        this._picks[ChatType.Twitch] = _Pick(
          label: ref.displayName,
          twitch: ref,
          own: ref.id == this._twitch.user?.id,
        );
      }
      if (combo.youTube case final source?) {
        final own = this._youTube.ownChannel;
        final isOwn = isOwnYouTubeComboSource(source, own);

        /// Kept as the own source (even when another account is signed
        /// in now) - re-saving must not turn it into a list entry
        final saved = source.own || isOwn
            ? CombinedYouTubeSource(
                label: source.label,
                value: source.value,
                own: true,
              )
            : source;
        this._picks[ChatType.YouTube] = _Pick(
          label: isOwn ? own!.displayName : source.label,
          youTube: saved,
          own: isOwn,
        );
      }
      if (combo.kickSlug case final slug?) {
        this._picks[ChatType.Kick] = _Pick(
          label: slug,
          kickSlug: slug,
          own: this._kick.isOwnChannel(slug),
        );
      }
    }
  }

  @override
  void dispose() {
    this._name.dispose();
    super.dispose();
  }

  static Future<List<TwitchChannelSearchResult>> Function(String)?
  _twitchSearch() => twitchStoreSearch(
    GetIt.instance.isRegistered<TwitchChatStore>()
        ? GetIt.instance<TwitchChatStore>()
        : null,
  );

  void _setPick(ChatType platform, _Pick? pick) {
    setState(() {
      if (pick == null) {
        this._picks.remove(platform);
        if (this._primary == platform) {
          this._primary = this._picks.keys.firstOrNull;
        }
      } else {
        this._picks[platform] = pick;
        this._primary ??= platform;
      }
      this._matches = [
        for (final match in this._matches)
          if (!this._picks.containsKey(match.platform)) match,
      ];
    });
    if (pick != null) unawaited(this._findMatches(pick));
  }

  /// Look the picked name up on the platforms still empty.
  Future<void> _findMatches(_Pick pick) async {
    final empty = {
      for (final platform in _kPlatforms)
        if (!this._picks.containsKey(platform)) platform,
    };
    if (empty.isEmpty) return;
    final name =
        pick.twitch?.login ??
        pick.kickSlug ??
        switch (parseYouTubeTarget(pick.youTube?.value)) {
          /// A handle / legacy name searches as typed; a channel id is no
          /// name to search for - the entry's title is
          YouTubeChannelTarget(:final path, :final displayName)
              when !path.startsWith('channel/') =>
            displayName.startsWith('@')
                ? displayName.substring(1)
                : displayName,
          _ => pick.label,
        };
    final seq = ++this._matchSeq;
    setState(() => this._findingMatches = true);
    final matches = await this._finder.find(name, platforms: empty);
    if (!this.mounted || seq != this._matchSeq) return;
    setState(() {
      this._findingMatches = false;
      this._matches = [
        for (final match in matches)
          if (!this._picks.containsKey(match.platform)) match,
      ];
    });
  }

  _Pick _pickFromMatch(CombinedMatch match) => switch (match.platform) {
    ChatType.Twitch => _Pick(
      label: match.label,
      twitch: TwitchChannelRef(
        id: match.value,
        login: match.twitchLogin ?? match.label.toLowerCase(),
        displayName: match.label,
        addedAt: DateTime.now(),
      ),
    ),
    ChatType.YouTube => _Pick(
      label: match.label,
      youTube: CombinedYouTubeSource(label: match.label, value: match.value),
    ),
    _ => _Pick(label: match.value, kickSlug: match.value),
  };

  /// Choices for a platform: own channel first, then the platform's list
  /// A–Z.
  List<_Pick> _optionsFor(ChatType platform) =>
      this._unsortedOptionsFor(platform)..sort((a, b) {
        if (a.own != b.own) return a.own ? -1 : 1;
        return compareChatChannelNames(a.label, b.label);
      });

  /// Live state of [pick] as its platform store knows it (null = unknown,
  /// e.g. a channel typed via "Other…" that isn't polled).
  bool? _liveOf(ChatType platform, _Pick pick) => switch (platform) {
    ChatType.Twitch => this._twitch.liveStateForChannel(
      pick.own ? null : pick.twitch?.id,
    ),
    ChatType.YouTube => this._youTube.liveStateForChannel(
      pick.own ? kYouTubeOwnChannelLabel : pick.label,
    ),
    ChatType.Kick => switch (pick.kickSlug) {
      final slug? => this._kick.liveStateForChannel(slug),
      null => null,
    },
    _ => null,
  };

  int? _viewersOf(ChatType platform, _Pick pick) => switch (platform) {
    ChatType.Twitch => this._twitch.viewerCountForChannel(
      pick.own ? null : pick.twitch?.id,
    ),
    ChatType.Kick => switch (pick.kickSlug) {
      final slug? => this._kick.viewerCountForChannel(slug),
      null => null,
    },
    _ => null,
  };

  List<_Pick> _unsortedOptionsFor(ChatType platform) {
    switch (platform) {
      case ChatType.Twitch:
        final user = this._twitch.user;
        return [
          if (this._twitch.isLoggedIn && user != null)
            _Pick(
              label: user.displayName ?? user.login,
              own: true,
              twitch: TwitchChannelRef(
                id: user.id,
                login: user.login,
                displayName: user.displayName ?? user.login,
                addedAt: DateTime.now(),
              ),
            ),
          for (final ref in this._twitch.channels)
            _Pick(label: ref.displayName, twitch: ref),
        ];
      case ChatType.YouTube:
        final own = this._youTube.ownChannel;
        final entries = Hive.box(
          HiveKeys.Settings.name,
        ).get(SettingsKeys.YouTubeUsernames.name);
        return [
          if (own != null)
            _Pick(
              label: own.displayName,
              own: true,
              youTube: CombinedYouTubeSource(
                label: own.displayName,
                value: own.target.storageValue,
                own: true,
              ),
            ),
          if (entries is Map)
            for (final entry in entries.entries)
              if (entry.key is String && entry.value is String)
                _Pick(
                  label: entry.key as String,
                  youTube: CombinedYouTubeSource(
                    label: entry.key as String,
                    value: entry.value as String,
                  ),
                ),
        ];
      case ChatType.Kick:
        return [
          for (final slug in this._kick.nativeChannels)
            _Pick(
              label: slug,
              kickSlug: slug,
              own: this._kick.isOwnChannel(slug),
            ),
        ];
      case ChatType.Owncast:
      case ChatType.Combined:
        return const [];
    }
  }

  /// "Other … channel…": the same picker the platform's own chat uses -
  /// each platform's Add chat sheet in pick mode (nothing saved until the
  /// combo is: saving registers each source in its platform's list).
  Future<void> _pickOther(ChatType platform) async {
    switch (platform) {
      case ChatType.Twitch:
        if (!this._twitch.isLoggedIn) {
          return this._toast('Sign in to Twitch to find channels');
        }
        final ref = await showAddChatSheet(
          this.context,
          channelService: this.widget.twitchChannelService,
          pickOnly: true,
        );
        if (ref == null || !this.mounted) return;
        this._setPick(
          platform,
          _Pick(
            label: ref.displayName,
            twitch: ref,
            own: ref.id == this._twitch.user?.id,
          ),
        );
      case ChatType.YouTube:
        if (!this._youTube.isConfigured) return this._pickYouTubeByDialog();
        final pick = await showYouTubeAddChatSheet(
          this.context,
          searchService: this.widget.youTubeSearchService,
          namer: this.widget.youTubeNamer,
          pickOnly: true,
        );
        if (pick == null || !this.mounted) return;
        this._setPick(
          platform,
          _Pick(
            label: pick.label,
            own: pick.own,
            youTube: CombinedYouTubeSource(
              label: pick.label,
              value: pick.value,
              own: pick.own,
            ),
          ),
        );
      case ChatType.Kick:
        final slug = await showKickAddChatSheet(
          this.context,
          pickOnly: true,
          languageCode: this.widget.kickLanguageCode,
        );
        if (slug == null || !this.mounted) return;
        this._setPick(
          platform,
          _Pick(
            label: slug,
            kickSlug: slug,
            own: this._kick.isOwnChannel(slug),
          ),
        );
      case ChatType.Owncast:
      case ChatType.Combined:
        break;
    }
  }

  /// Without an API key there is no YouTube search: the add dialog adds
  /// the channel to the list (as on the platform) but must not switch the
  /// WebView chat's selection - that is put back.
  Future<void> _pickYouTubeByDialog() async {
    final settings = Hive.box(HiveKeys.Settings.name);
    final selected = settings.get(SettingsKeys.SelectedYouTubeUsername.name);
    final label = await ModalHandler.showBaseDialog<String>(
      context: this.context,
      dialogWidget: AddEditYouTubeUsernameDialog(
        settingsBox: settings,
        namer: this.widget.youTubeNamer,
      ),
    );
    if (label == null) return;
    _restoreSetting(settings, SettingsKeys.SelectedYouTubeUsername, selected);
    this._youTube.reloadChannels();
    final entries = settings.get(SettingsKeys.YouTubeUsernames.name);
    final value = entries is Map ? entries[label] : null;
    if (value is! String || !this.mounted) return;
    this._setPick(
      ChatType.YouTube,
      _Pick(
        label: label,
        youTube: CombinedYouTubeSource(label: label, value: value),
      ),
    );
  }

  static void _restoreSetting(Box settings, SettingsKeys key, Object? value) {
    if (value == null) {
      settings.delete(key.name);
    } else {
      settings.put(key.name, value);
    }
  }

  void _toast(String message) {
    ScaffoldMessenger.maybeOf(this.context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// Closes the sheet right away, like the combined chat picker: the combo
  /// is stored before [CombinedChatStore.saveCombo] first awaits, and its
  /// chats connecting (seconds - Twitch waits for EventSub) shows in the
  /// chat. Awaiting it here left Save tappable with no feedback; each tap
  /// added another combo and popped once more, down to a black screen
  /// (dogfood 2026-10-20).
  void _save() {
    final name = this._name.text.trim();
    final combo = CombinedCombo(
      id:
          this.widget.combo?.id ??
          DateTime.now().microsecondsSinceEpoch.toString(),
      name: name.isEmpty ? null : name,
      twitch: this._picks[ChatType.Twitch]?.twitch,
      youTube: this._picks[ChatType.YouTube]?.youTube,
      kickSlug: this._picks[ChatType.Kick]?.kickSlug,
      primary: this._primary,
    );
    unawaited(GetIt.instance<CombinedChatStore>().saveCombo(combo));
    Navigator.of(this.context).pop();
  }

  void _confirmDelete() {
    final combo = this.widget.combo;
    if (combo == null) return;
    ModalHandler.showBaseDialog(
      context: this.context,
      dialogWidget: ConfirmationDialog(
        title: 'Delete combined chat?',
        body:
            '"${combo.displayName}" is removed. Its channels stay in each '
            'platform\'s own list.',
        okText: 'Delete',
        isYesDestructive: true,

        /// The dialog is closed by now; the sheet goes right away too (see
        /// [_save]) - "My chats" connecting can take seconds.
        onOk: (_) {
          unawaited(GetIt.instance<CombinedChatStore>().deleteCombo(combo.id));
          if (this.mounted) Navigator.of(this.context).pop();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canSave = this._picks.length >= 2;
    return BaseSheetScaffold(
      headerGap: AppSpacing.sm,
      header: Row(
        children: [
          Expanded(
            child: Text(
              this._editing ? 'Edit combined chat' : 'New combined chat',
              style: baseSheetTitleStyle(context),
            ),
          ),
          ThemedCupertinoButton(
            key: const Key('combined-builder-save'),
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
            text: 'Save',
            onPressed: canSave ? this._save : null,
          ),
        ],
      ),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Pick one channel per platform - yours, a streamer you mod, or '
            'anyone you watch. The app can\'t tell whether channels belong '
            'to the same person, so check the suggestions before using them.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: AppSpacing.md),
          for (final platform in _kPlatforms)
            _PlatformRow(
              platform: platform,
              pick: this._picks[platform],
              options: this._optionsFor(platform),
              liveOf: (pick) => this._liveOf(platform, pick),
              viewersOf: (pick) => this._viewersOf(platform, pick),
              onPick: (pick) => this._setPick(platform, pick),
              onOther: () => this._pickOther(platform),
              onClear: () => this._setPick(platform, null),
            ),
          if (this._findingMatches || this._matches.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Same name on other platforms',
              style: Theme.of(context).textTheme.labelMedium,
            ),
            const SizedBox(height: AppSpacing.xs),
            if (this._findingMatches && this._matches.isEmpty)
              const Align(
                alignment: Alignment.centerLeft,
                child: CupertinoActivityIndicator(),
              ),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final match in this._matches)
                  _SuggestionChip(
                    match: match,
                    onTap: () => this._setPick(
                      match.platform,
                      this._pickFromMatch(match),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          NativeChatTextField(
            controller: this._name,
            hintText: switch (this._primary) {
              final primary? when this._picks[primary] != null =>
                'Name (optional) - "${this._picks[primary]!.label}"',
              _ => 'Name (optional)',
            },
          ),
          if (!canSave) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Pick at least two channels to save.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          if (this._editing) ...[
            const SizedBox(height: AppSpacing.lg),
            ThemedCupertinoButton(
              isDestructive: true,
              text: 'Delete combined chat',
              onPressed: this._confirmDelete,
            ),
          ],
        ],
      ),
    );
  }
}

class _PlatformRow extends StatelessWidget {
  final ChatType platform;
  final _Pick? pick;
  final List<_Pick> options;

  /// Live state / viewer count of an option (read inside an Observer).
  final bool? Function(_Pick pick) liveOf;
  final int? Function(_Pick pick) viewersOf;
  final ValueChanged<_Pick> onPick;
  final VoidCallback onOther;
  final VoidCallback onClear;

  const _PlatformRow({
    required this.platform,
    required this.pick,
    required this.options,
    required this.liveOf,
    required this.viewersOf,
    required this.onPick,
    required this.onOther,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    final pick = this.pick;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Row(
        children: [
          Icon(this.platform.icon, color: this.platform.brandColor, size: 20.0),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: PopupMenuButton<Object>(
              key: Key('combined-builder-${this.platform.name}'),
              tooltip: 'Pick a ${this.platform.text} channel',

              /// Long lists scroll instead of filling the screen; a bit
              /// wider than the default 280 so names keep room next to
              /// the LIVE tag.
              constraints: const BoxConstraints(
                minWidth: 112.0,
                maxWidth: 320.0,
                maxHeight: kChatChannelMenuMaxHeight,
              ),
              onSelected: (value) =>
                  value is _Pick ? this.onPick(value) : this.onOther(),
              itemBuilder: (_) => [
                for (final option in this.options)
                  PopupMenuItem<Object>(
                    value: option,

                    /// Observer: live tags land while the menu is open.
                    child: Observer(
                      builder: (context) {
                        final live = this.liveOf(option);
                        return Row(
                          children: [
                            Flexible(
                              child: Text(
                                option.label,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (option.own) ...[
                              const SizedBox(width: AppSpacing.xs),
                              NativeChatYouChip(
                                color:
                                    this.platform.brandColor ??
                                    Theme.of(context).colorScheme.secondary,
                              ),
                            ],
                            if (live != null) ...[
                              const SizedBox(width: AppSpacing.sm),
                              NativeChatLiveTag(
                                key: Key(
                                  'combined-builder-${live ? 'live' : 'offline'}'
                                  '-${this.platform.name}-${option.label}',
                                ),
                                live: live,
                                viewerCount: this.viewersOf(option),
                              ),
                            ],
                          ],
                        );
                      },
                    ),
                  ),
                PopupMenuItem<Object>(
                  value: 'other',
                  child: Text('Other ${this.platform.text} channel…'),
                ),
              ],
              child: Container(
                constraints: const BoxConstraints(
                  minHeight: kMinInteractiveDimensionCupertino,
                ),
                alignment: Alignment.centerLeft,
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        pick?.label ?? 'No ${this.platform.text} channel',
                        overflow: TextOverflow.ellipsis,
                        style: pick == null
                            ? Theme.of(context).textTheme.bodySmall
                            : null,
                      ),
                    ),
                    if (pick?.own ?? false) ...[
                      const SizedBox(width: AppSpacing.xs),
                      NativeChatYouChip(
                        color:
                            this.platform.brandColor ??
                            Theme.of(context).colorScheme.secondary,
                      ),
                    ],
                    const SizedBox(width: AppSpacing.xs),
                    const Icon(CupertinoIcons.chevron_down, size: 14.0),
                  ],
                ),
              ),
            ),
          ),
          if (pick != null)
            ThemedCupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
              onPressed: this.onClear,
              child: const Icon(CupertinoIcons.xmark_circle_fill, size: 18.0),
            ),
        ],
      ),
    );
  }
}

class _SuggestionChip extends StatelessWidget {
  final CombinedMatch match;
  final VoidCallback onTap;

  const _SuggestionChip({required this.match, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final brand =
        this.match.platform.brandColor ??
        Theme.of(context).colorScheme.secondary;
    return Pressable(
      haptic: true,
      onTap: this.onTap,
      child: Container(
        key: Key('combined-suggestion-${this.match.platform.name}'),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.xs,
        ),
        decoration: BoxDecoration(
          color: brand.withValues(alpha: 0.12),
          borderRadius: AppRadius.pill,
          border: Border.all(color: brand.withValues(alpha: 0.5)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(this.match.platform.icon, size: 14.0, color: brand),
            const SizedBox(width: AppSpacing.xs),
            Text('Use ${this.match.label}'),
            const SizedBox(width: AppSpacing.xs),
            const Icon(CupertinoIcons.add, size: 14.0),
          ],
        ),
      ),
    );
  }
}

/// Twitch channel search for the combo builder's suggestions, with the
/// store's refreshing token (the raw stored one 401s after expiry) — null
/// when logged out (no Twitch suggestions, no "Other…" lookup). A failed
/// search is logged and yields no results.
@visibleForTesting
Future<List<TwitchChannelSearchResult>> Function(String)? twitchStoreSearch(
  TwitchChatStore? store, {
  TwitchChannelService? service,
}) {
  if (store == null || !store.isLoggedIn) return null;
  final channels = service ?? TwitchChannelService();
  return (String query) async {
    try {
      final token = await store.accessTokenForRead();
      if (token == null) return const [];
      return await channels.searchChannels(accessToken: token, query: query);
    } catch (e) {
      GeneralHelper.logFailure(
        'Combined chat builder: Twitch search failed',
        e,
      );
      return const [];
    }
  };
}
