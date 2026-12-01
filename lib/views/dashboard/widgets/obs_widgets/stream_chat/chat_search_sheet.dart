import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/intl.dart';

import '../../../../../models/enums/chat_type.dart';
import '../../../../../shared/design/design.dart';
import '../../../../../shared/general/base/adaptive_switch.dart';
import '../../../../../stores/views/chat_history.dart';
import '../../../../../stores/views/chat_mentions.dart';
import '../../../../../stores/views/kick_chat.dart';
import '../../../../../stores/views/third_party_emotes.dart';
import '../../../../../stores/views/youtube_chat.dart';
import '../../../../../types/classes/kick/kick_chat_message.dart';
import '../../../../../types/classes/twitch/eventsub/channel_chat_message.dart';
import '../../../../../types/classes/youtube/youtube_chat_message.dart';
import '../../../../../types/enums/hive_keys.dart';
import '../../../../../utils/chat_filter_settings.dart';
import '../../../../../utils/chat_search/chat_search_controller.dart';
import '../../../../../utils/chat_search/chat_search_scope.dart';
import '../../../../../utils/chat_search_query.dart';
import '../../../../../utils/modal_handler.dart';
import 'chat_mentions_sheet.dart'
    show confirmNativeChatEngine, showChatMessageRoom;
import 'chat_row_context.dart';
import 'chat_search_widgets.dart';
import 'dialogs/chat_user_card_sheet.dart';
import 'dialogs/kick_user_card_sheet.dart';
import 'dialogs/youtube_user_card_sheet.dart';
import 'native_chat_chrome.dart';
import 'native_chat_text_field.dart';

/// Opens the chat search sheet — the entry behind [NativeChatOptionsSheet]'s
/// "Search chat" row.
/// [back] (opened in a run of sheets, [showChatSheetRun]): a back chevron
/// that pops this sheet with it - the page it came from.
Future<T?> showChatSearchSheet<T extends Object>(
  BuildContext context, {
  required ChatType chatType,
  T? back,
}) => ModalHandler.showBaseBottomSheet<T>(
  context: context,
  height: BaseSheetHeight.tall,
  builder: (sheet) => ChatSearchSheet(
    chatType: chatType,
    onBack: back == null ? null : () => Navigator.of(sheet).pop(back),
  ),
);

/// Search over the chat on screen (one platform's room, or every room
/// Combined merges): its live buffer and the session history the cap
/// moved its older rows to ([ChatSearchController] - bounded pages,
/// newest first, the history scanned in slices). The query takes
/// operators ([ChatSearchQuery]: `from:`, `has:link`, `is:first-msg`,
/// `is:deleted`) shown as chips; while the field is empty the operators
/// are offered as hints. Matches render with each platform's own row and
/// the room the chat draws them with ([ChatRowContext]).
///
/// Tap: a row still in its buffer opens the chat there, scrolled to it
/// and flashed ([showChatMessageRoom], E1's jump); an older one opens the
/// chatter's card (which lists it with the rest of their messages).
class ChatSearchSheet extends StatefulWidget {
  final ChatType chatType;

  /// Back to where it was opened from (the options sheet) - pops this
  /// sheet with that page
  final VoidCallback? onBack;

  /// Test seam: the history scan's yield between slices.
  final Future<void> Function()? yieldSlice;

  /// The field's text when it opens (e.g. `from:name `).
  final String? initialQuery;

  const ChatSearchSheet({
    super.key,
    required this.chatType,
    this.onBack,
    this.yieldSlice,
    this.initialQuery,
  });

  @override
  State<ChatSearchSheet> createState() => _ChatSearchSheetState();
}

class _ChatSearchSheetState extends State<ChatSearchSheet> {
  final TextEditingController _text = TextEditingController();
  late final ChatSearchController _search;

  ChatHistoryStore? get _history =>
      GetIt.instance.isRegistered<ChatHistoryStore>()
      ? GetIt.instance<ChatHistoryStore>()
      : null;

  @override
  void initState() {
    super.initState();
    final settings = Hive.box(HiveKeys.Settings.name);
    this._search = ChatSearchController(
      scope: ChatSearchScope.of(this.widget.chatType),
      history: this._history,
      filters: () => ChatFilterSettings.of(settings),
      yieldSlice: this.widget.yieldSlice,
    )..addListener(this._changed);
    if (this.widget.initialQuery case final text?) {
      this._text.text = text;
      this._search.setQuery(text);
    }
  }

  void _changed() {
    if (this.mounted) this.setState(() {});
  }

  @override
  void dispose() {
    this._search
      ..removeListener(this._changed)
      ..dispose();
    this._text.dispose();
    super.dispose();
  }

  void _setText(String text) {
    this._text.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    this._search.setQuery(text);
  }

  /// A hint chip: the operator at the end of the field (`from:` waits for
  /// the name, the others are complete).
  void _insert(String operator) {
    final current = this._text.text;
    final gap = current.isEmpty || current.endsWith(' ') ? '' : ' ';
    this._setText('$current$gap$operator${operator.endsWith(':') ? '' : ' '}');
  }

  @override
  Widget build(BuildContext context) {
    final textColors =
        Theme.of(context).extension<AppTextColors>() ?? AppTextColors.standard;
    final small = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: textColors.textTertiary);
    final query = this._search.query;
    final firstMessageNote = chatSearchFirstMessageNote(
      query,
      this._search.scope.platforms,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.lg,
        AppSpacing.lg,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          baseSheetDragHandle(context),
          if (this.widget.onBack case final onBack?)
            BaseSheetBackTitle(title: 'Search chat', onBack: onBack)
          else
            Text('Search chat', style: baseSheetTitleStyle(context)),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
            child: NativeChatTextField(
              key: const Key('chat-search-field'),
              controller: this._text,

              /// Quotes are syntax here (`"good game"`, `from:"Big
              /// Spender"`) - iOS's curly ones would be typed otherwise
              /// (the parser maps them too)
              smartQuotesType: SmartQuotesType.disabled,
              onChanged: this._search.setQuery,
              hintText: 'Words, names or from: has:link…',
              prefixIcon: const Icon(CupertinoIcons.search, size: 16.0),
              prefixIconConstraints: const BoxConstraints(
                minWidth: 36.0,
                minHeight: 0.0,
              ),
            ),
          ),
          if (query.operators.isNotEmpty)
            ChatSearchOperatorChips(query: query, onChanged: this._setText)
          else if (this._text.text.trim().isEmpty)
            ChatSearchOperatorHints(onInsert: this._insert),
          if (firstMessageNote != null)
            Padding(
              key: const Key('chat-search-first-msg-note'),
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(firstMessageNote, style: small),
            ),
          const SizedBox(height: AppSpacing.xs),

          /// Ignored users / muted words stay out of the results like
          /// they stay out of the chat - unless asked for
          Row(
            children: [
              Expanded(
                child: Text(
                  'Show hidden messages',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
              BaseAdaptiveSwitch(
                key: const Key('chat-search-show-hidden'),
                value: this._search.showHidden,
                onChanged: this._search.setShowHidden,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),

          /// The results take what the header leaves (the sheet hugs a
          /// short list, a full page scrolls inside it - also with the
          /// keyboard up on a 320 pt phone)
          Flexible(child: this._results(context)),
        ],
      ),
    );
  }

  Widget _results(BuildContext context) {
    final textColors =
        Theme.of(context).extension<AppTextColors>() ?? AppTextColors.standard;
    final small = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: textColors.textTertiary);
    final search = this._search;
    if (search.query.isEmpty) {
      final history = this._history;
      return Padding(
        key: const Key('chat-search-prompt'),
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
        child: SizedBox(
          width: double.infinity,
          child: Text(
            history == null
                ? 'Type a word or a name, or tap a filter above.'
                : 'Type a word or a name, or tap a filter above. Searches '
                      'this chat and the older messages this session keeps '
                      '(up to ${NumberFormat.decimalPattern().format(history.cap)}).',
            textAlign: TextAlign.center,
            style: small,
          ),
        ),
      );
    }
    if (search.noMatches) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
        child: SizedBox(
          width: double.infinity,
          child: Column(
            key: const Key('chat-search-empty'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Icon(
                CupertinoIcons.search,
                size: 28.0,
                color: textColors.textOrnament,
              ),
              const SizedBox(height: AppSpacing.xs),
              Text('No matches', style: small),
              if (search.hiddenCount > 0 && !search.showHidden)
                Padding(
                  key: const Key('chat-search-hidden-hint'),
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: Text(
                    chatSearchHiddenText(search.hiddenCount, soFar: false),
                    textAlign: TextAlign.center,
                    style: small,
                  ),
                ),
            ],
          ),
        ),
      );
    }
    return Observer(builder: (context) => this._list(context, small));
  }

  /// The results. Built in an [Observer]: the rooms ([ChatRowContext],
  /// Twitch's lifecycle version - live deletes) and the Kick / YouTube
  /// buffers (a delete replaces the row's model there) are read here, in
  /// the body it tracks - not in the lazy item builder.
  Widget _list(BuildContext context, TextStyle? small) {
    final search = this._search;
    final settingsBox = Hive.box(HiveKeys.Settings.name);

    /// Rows resolve third-party emote tokens at build time - this read
    /// redraws them when a catalog lands (same as the timelines)
    if (GetIt.instance.isRegistered<ThirdPartyEmoteStore>()) {
      GetIt.instance<ThirdPartyEmoteStore>().catalogVersion;
    }

    /// The scope's rooms are the selected ones - the factories' default
    final rooms = <String, ChatRowContext?>{
      for (final room in search.scope.rooms)
        '${room.platform.name}|${room.room}': ChatRowContext.forPlatform(
          room.platform,
        ),
    };
    final current = <String, Object>{
      if (search.scope.platforms.contains(ChatType.Kick) &&
          GetIt.instance.isRegistered<KickChatStore>())
        for (final message in GetIt.instance<KickChatStore>().messages)
          'Kick|${message.id}': message,
      if (search.scope.platforms.contains(ChatType.YouTube) &&
          GetIt.instance.isRegistered<YouTubeChatStore>())
        for (final message in GetIt.instance<YouTubeChatStore>().messages)
          'YouTube|${message.id}': message,
    };
    final results = search.results;
    final count = results.length;
    final showPlatform = this.widget.chatType == ChatType.Combined;
    final trimmed = this._history?.trimmedCount ?? 0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (count > 0)
          Row(
            children: [
              Expanded(
                child: Text(
                  '$count ${count == 1 ? 'match' : 'matches'}'
                  '${search.hasMore || search.searching ? ' so far' : ''}'
                  ' · newest first',
                  key: const Key('chat-search-count'),
                  style: small,
                ),
              ),
              Semantics(
                button: true,
                label: 'Search again',
                excludeSemantics: true,
                child: Pressable(
                  key: const Key('chat-search-refresh'),
                  haptic: true,
                  onTap: search.refresh,
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.xs),
                    child: Icon(
                      CupertinoIcons.arrow_clockwise,
                      size: 16.0,
                      color: small?.color,
                    ),
                  ),
                ),
              ),
            ],
          ),
        Flexible(
          child: ListView.builder(
            key: const Key('chat-search-results'),
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            itemCount: count + 1,
            itemBuilder: (context, index) {
              if (index == count) {
                return ChatSearchListFooter(
                  controller: search,
                  trimmed: trimmed,
                );
              }
              final result = results[index];
              final room = rooms['${result.platform.name}|${result.room.room}'];
              if (room == null) return const SizedBox.shrink();
              final message = result.entry == null
                  ? (current['${result.platform.name}|${result.id}'] ??
                        result.message)
                  : result.message;
              return ChatSearchResultTile(
                key: ValueKey('search-${result.key}'),
                result: result,
                message: message,
                room: room,
                settingsBox: settingsBox,
                showPlatform: showPlatform,
                onTap: () => this._open(result),
              );
            },
          ),
        ),
      ],
    );
  }

  /// Still in its buffer (checked now - it may have left since it was
  /// found): the chat, scrolled to it. Otherwise the chatter's card.
  Future<void> _open(ChatSearchResult result) async {
    final source = result.room.source;

    /// A room without a key (nothing selected yet) can't be switched to
    final buffered =
        result.room.room.isNotEmpty &&
        result.entry == null &&
        source.live.any((message) => source.idOfAny(message) == result.id) &&
        GetIt.instance.isRegistered<ChatMentionsStore>();
    if (buffered) {
      if (!await confirmNativeChatEngine(this.context, result.platform)) {
        return;
      }
      if (!this.mounted) return;
      Navigator.of(this.context).pop();
      await showChatMessageRoom(
        platform: result.platform,
        room: result.room.room,
        messageId: result.id,
      );
      return;
    }
    if (!this.mounted) return;
    switch (result.message) {
      case final ChatMessageEvent event:
        showChatUserCardSheet(this.context, userId: event.chatterUserId);
      case final KickChatMessage message:
        if (message.sender?.id case final userId?) {
          showKickUserCardSheet(
            this.context,
            userId: userId,
            fallbackName: message.sender?.username,
          );
        }
      case final YouTubeChatMessage message:
        if (message.authorChannelId case final channelId?) {
          showYouTubeUserCardSheet(
            this.context,
            channelId: channelId,
            fallbackName: message.authorName,
          );
        }
    }
  }
}
