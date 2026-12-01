# Chat engines — shipped state

Moved from `AGENTS.md` (2026-10 docs restructure): the native chat engines
(Twitch, and the shared all-engine mechanics), the combined chat, and the
add-chat sheets. YouTube and Kick engine state live in
[`docs/youtube-native-chat-audit.md`](youtube-native-chat-audit.md) and
[`docs/kick-chat-audit.md`](kick-chat-audit.md); strategy and backlog in
[`docs/chat-native-roadmap.md`](chat-native-roadmap.md) and
[`docs/chatterino-comparison.md`](chatterino-comparison.md).

## Twitch native chat

**Chat:** Twitch has a native engine (device-code login + EventSub chat +
Helix send input — reads AND writes) next to the WebView embeds; a manual
WebView↔Native switch lives in the chat bar (`SelectedChatEngine`, default
WebView; availability seam: `nativeChatAvailableFor` in
`lib/models/enums/chat_engine.dart`). The native side renders in
`NativeChatWindow` (optional `input` slot docks the generic, Twitch-free
`NativeChatInput`; silent `user:write:chat` scope upgrade — pre-upgrade
sessions get a read-only lock strip). **Multi-chat** lets users add other
channels (search / moderated / followed), switch via the chat-bar dropdown
(connect-on-switch, per-channel history), and run delete/timeout/ban in
modded channels (local reconcile + EventSub echo dedup). Timeout durations
come from one preset list shared by every engine (options → All chats →
Timeout presets, `lib/utils/chat_timeout_presets.dart`), each platform
hiding what its API can't take. Room-level mod
actions (`ChannelModSheet` — clear, chat modes, shield, announce) ship via
the chat-bar shield button and native options sheet when moderating. Role badges +
per-category toggles ship via `TwitchBadgeStore` + the native chat options
sheet (per-platform seam); third-party (7TV/BTTV) emotes render inline via
`ThirdPartyEmoteStore` (toggle in the native chat options sheet); an emote
picker (first-party Get User Emotes via `TwitchEmoteStore` + the
third-party catalogs) docks in the native input (`user:read:emotes` silent
upgrade); message lifecycle rides the same session
(`message_delete`/`clear_user_messages`/`clear` → content-visible
tombstones (dimmed content + ` —Deleted` marker) + `/clear` banner,
best-effort subs; a `channel.moderate` v2 sub (gated on the
`kTwitchModerationScopes` 8-scope bundle, pre-upgrade tokens skip it)
supplies the deleting mod for the tap reveal) and scrolled-up chat shows a
pause chip. On join, recent history backfills (dimmed, once per channel per
session) from the community `recent-messages.robotty.de` service
Chatterino uses (`TwitchRecentMessagesService` parses the IRC lines into
`ChatMessageEvent`s; toggle `TwitchChatLoadHistory` → options "Chat
history"; `test/flutter_test_config.dart` mocks its default client
suite-wide). Mod tooling (wave 3): Warn… compose in the mod action sheet,
unban-request Approve/Deny in the ban inbox, and a live AutoMod queue sheet
(`automod.message.hold/.update` v2 → `TwitchChatStore.autoModQueue`) behind
the channel mod sheet — one `kTwitchManageModToolingScopes` scope-upgrade
bundle, pre-upgrade tokens get the re-login CTA on the gated rows.
Stream tools (native chat batch C-E) ride one more such bundle,
`kTwitchStreamToolsScopes` (broadcast, shoutouts, raids, polls,
predictions, chatters; one store getter each - `canShoutout` & co.):
**Shoutout** (`POST /helix/chat/shoutouts`, `TwitchShoutoutRow`) on the
user card and the message mod sheet for the broadcaster and mods, never
on your own or the room broadcaster's - "Sign in again for shoutouts" on
older tokens; Twitch's 400 / 403 / 429 answers (not live, not a mod,
2 min / 60 min cooldowns) are worded per case. **Stream info sheet**
(D1, `dialogs/stream_info_sheet.dart` + `stream_info_panel.dart`,
`lib/utils/stream_info/`): the own channel's title (<= 140) and category
(`GET/PATCH /helix/channels`, `GET /search/categories`), tags (<= 10,
each <= 25, letters / digits only; reusable `StreamTagsEditor`), content
classification labels (a switch per settable label with Twitch's
names; `MatureGame` shown, never sent) and the branded-content switch
(F2, same PATCH - the controller drafts each field and sends only the
changed ones in one request, `StreamInfoEdit`), and a marker
(`POST /helix/streams/markers`, live only, note <= 140) that also sets a
chapter in a running OBS recording (`CreateRecordChapter`, Hybrid MP4 /
MOV, `ObsChapterPort`); Kick's title / category / tags (`custom_tags`,
<= 10) ride
`kKickStreamToolsScopes` (`channel:read` + `channel:write`,
`KickStreamInfoService`). Entries: options → platform section "Stream
info" (Twitch / Kick / YouTube, signed in; Combined: the tab of an own
source) and "Stream info…" at the top of the channel mod panel on the
own channel; Combined opens one tab per own source. YouTube's tab is
the current broadcast's title, description (<= 5000 UTF-8 bytes), tags
(500 characters for the list, budget shown) and video category (F3; a
list picker over `videoCategories.list`, 1 unit once a sheet -
`StreamCategoryInput.list`) (`YouTubeStreamInfoBackend`: `videos.list`
+ one `videos.update` with the whole snippet, only changed keys
replaced, 51 units a save; "not live" when no broadcast is current -
audit). Every tab's title has a "Recent" list (F4, local only,
`StreamTitleHistory` in the settings box + `StreamTitlePicker`): the
last 10 titles saved on any platform plus up to 20 starred ones; a tap
fills the draft (not saved), a title the tab's platform refuses (limit,
YouTube `<` `>`) is dimmed with the reason. With more than one tab
(Combined) an **"All" tab** comes first (F5,
`dialogs/stream_info_all_panel.dart` + `StreamTitleAllController`; the
sheet owns the per-platform `StreamInfoController`s and their session
reactions, the tabs share them): one title under the strictest rules of
the platforms that can take it, prefilled when they agree (else each
one's title listed), a row per platform (ready / loading / can't with
the reason, a tap opens its tab), Save = `saveTitle` on each ready one
whose title differs, in parallel - title only, a tab's other drafts stay
drafts - with a result line each; the Combined options' "Stream info"
row above the platform tabs opens it. A pre-bundle
Twitch token reads the info and offers "Sign in again for stream info";
Kick signs out behind a confirm first. **Raid** (D2, Twitch tab of that
sheet, `dialogs/stream_info_raid_section.dart`,
`TwitchRaidController` app-lived in GetIt so a closed sheet keeps the
countdown + Cancel): while live, Helix channel search (live first, own
left out) → confirm → `POST /helix/raids` → ~90 s countdown with Cancel
(`DELETE /helix/raids`, 404 = already gone) until `channel.raid`
(`from_broadcaster_user_id`, subscribed only with `channel:manage:raids`)
confirms it or the countdown ends ("should have gone out"); 409 shows
the waiting raid with Cancel. Never touches OBS. **Polls** (E2,
broadcaster only: "Poll…" in the channel mod sheet on the own channel,
`dialogs/twitch_poll_sheet.dart`; `TwitchPollController` app-lived in
GetIt over the shared `TwitchVoteController`): `POST / PATCH / GET
/helix/polls` (2-5 choices, title <= 60, choice <= 25, 15-1800 s,
optional Channel Points extra votes; End = TERMINATED, Remove =
ARCHIVED), live through own-channel `channel.poll.begin/progress/end`
(subscribed only with `channel:manage:polls`), a one-line banner over
the own Twitch timeline (and Combined's own Twitch source) stacked above
the pins (`TwitchVoteBannerStack`, `twitch_poll_banner.dart`) with the
leading share, the clock, End / Remove, then the result until dismissed.
A channel that isn't Affiliate / Partner (`GET /users` `broadcaster_type`,
or Create Poll's 403) gets an explanation and no form. **Predictions**
(E2, "Prediction…" next to Poll…, `dialogs/twitch_prediction_sheet.dart`,
`TwitchPredictionController` on the same base): `POST / PATCH / GET
/helix/predictions` (2-10 outcomes, title <= 45, outcome <= 25, window
1-1800 s documented - the form offers 30 s up; LOCKED / RESOLVED with
`winning_outcome_id` / CANCELED), live through own-channel
`channel.prediction.begin/progress/lock/end`; a locked one stays in the
banner ("pick the winner") until resolved or cancelled (Twitch refunds
after 24 h); its banner sits under the poll's. **Chatters** (E3, "Viewers
→ Chatters…" in the channel mod sheet where you can moderate,
`dialogs/twitch_chatters_sheet.dart`, `TwitchChattersController` per
sheet): `GET /helix/chat/chatters` (`moderator:read:chatters`, mods and
the broadcaster, 1,000 a page with "Load more", total, a name filter over
the loaded rows - Helix has no search there), a row opens the user card;
older tokens get "Sign in again for the chatters list". Chat is
also a **dedicated tab** (`Tabs.Chat` — usable without an OBS session; the
dashboard pane is removed) and the **streaming-mode dashboard** embeds chat
as its live co-display surface (floating header overlay via the
`StreamChat.hideUsernameBar` seam). Wave 4 (2026-11-30 → 12-01):
shoutout, raid, polls + predictions, chatters list and the stream info
sheet shipped (`docs/superpowers/specs/2026-11-30-native-chat-batch.md`);
still open: channel-points redemption rows and OBS-aware quick sends -
see `docs/chat-native-roadmap.md`.

## General native chat (all 3 engines)

Every store answers
`isViewingOwnChannel` (the "You" entry — groundwork for the merged
timeline, see `chatterino-comparison.md`); self-mention/keyword row
highlighting (`ChatHighlightSelfMention` + `ChatHighlightKeywords`, shared
matcher in `chat_highlight_helper.dart`), a client-side mute-word filter,
chat search over the chat on screen - its live buffer plus the session
history the cap moved older rows to (`ChatSearchSheet`, E3:
`ChatSearchController` pages 100 matches newest first and scans
`ChatHistoryStore.search` in slices under a 6 ms frame budget; operators
`from:` / `has:link` / `is:first-msg` (Twitch only) / `is:deleted` / text,
ANDed, parsed by `chat_search_query.dart` and shown as chips; a tap jumps
to a still-buffered row like the mentions view, else opens the chatter's
card), Chatterino-style extras (`docs/chatterino-comparison.md`:
`@user`/emote autocomplete strip, timestamps / zebra rows / readable name
colors, FFZ + zero-width emotes, highlighted/ignored users, `/regex/`
entries, censor mode via `ChatFilterSettings`; backfilled history is
dimmed with a platform-colored "New messages" divider on all engines),
and a "Copy message"
long-press action available even
to fully read-only viewers (`MessageActionSheet`, generalized from
Twitch's non-mod sheet) all ship uniformly. Message rows get their room's facts
(platform, channel, broadcaster id, self names, Twitch lifecycle version,
mod capability, Twitch mention colors) as one `ChatRowContext`
(`stream_chat/chat_row_context.dart`, one factory per platform, built in
the rendering `Observer`) - the rows' only source of these facts; the
timelines, the combined chat, chat search, the user cards and Twitch
notice rows all pass it, so a row looks the same on every surface. Message
rows carry
screen-reader semantics — each row collapses into one
`Semantics(container: true, excludeSemantics: true, label: ...)` node
(raw-field label, not the rendered span tree) with `onTap`/`onLongPress`
as the two exposed actions.

**Mentions & highlights (E1, 2026-11-30):** the native chat bar's @ tile
(every platform and Combined; where it doesn't fit next to a readable
dropdown it folds into the options - count on the tile, a row in the
sheet; a tap never changes the saved engine - WebView asks first) opens one cross-platform list of buffered messages that
mention the user or match a keyword / highlighted user - the rows the
timelines wash (`chatHighlightMatch` / `ChatHighlightRules`, own messages
and what the chat hides left out). `ChatMentionsStore` (GetIt, follows
the platform stores via `_chatStoreCreated`, never creates one; per-
platform `ChatMentionSource`s) observes each live list and matches a row
once on arrival, rescans only on rule / sign-in changes; rooms come from
each store's `bufferedRooms()` (the selected room's live list + the
snapshots of rooms switched away from - only the selected room receives
rows). Rows leave with their buffer (cap / erase signals via
`ChatBufferEvictionListener` on `ChatHistoryStore`, other removals
checked against the buffers). Badge = live matches since the sheet was
last opened (not backfill), in memory. Rows draw with
`ChatRowContext.forPlatform(platform, channel: room)` (another room: its
own Kick owner id, no mod sheet, no Twitch chatter colors). Tap:
`showChatMentionRoom` (Combined source -> `focus`, other room ->
`CombinedChatStore.leaveFor` then select), then a
`ChatJumpRequest` the Twitch / Kick / YouTube timelines consume through
`ChatMessageJump` (scroll to + flash; one helper, not a shared timeline
widget). No new connections, quota or scopes.

## Combined chat (waves 1-3 shipped)

`ChatType.Combined`
(HiveField 4, native-only — `isNativeOnly`, no engine switch) merges the
signed-in "You" channels ("My chats") into one Pro-gated timeline.
`CombinedChatStore` binds to the persisted chat type app-wide (created
after Hive init in `main.dart`): selecting Combined points each platform
store at its own channel, leaving restores the previous selections
("shared" coupling — no extra connections). `timeline` = stable k-way
merge by platform timestamp (`mergeCombinedStreams`, per-platform order
never changes). `NativeCombinedChatView` reuses each platform's row
widget behind a platform icon; pins stack per platform
(`CombinedPinStack`); sources sheet = status + sign-in/retry + toggles.
Spec: `docs/superpowers/specs/2026-09-24-combined-chat-design.md`; plans:
`docs/archive/plans/2026-09-24-combined-chat-wave1.md` (wave 1),
`docs/archive/plans/2026-09-25-combined-chat-wave2.md` (wave 2).
Wave 2: saved combos of any channels (`CombinedCombo`, settings JSON;
saving registers each source in its platform's own list — the stores
only show what they list), builder sheet with confirm-only same-name
suggestions (`CombinedMatchFinder`: Kick slug, YouTube `@handle` page,
Twitch exact login — quota-free), combo dropdown in the chat bar, a
source strip whose chips jump into one platform
(`CombinedChatStore.focus` → "↩ Combined" strip on that window, no
restore; YouTube `pausePolling` meanwhile). Wave 3 (writing):
`CombinedChatInput` sends to `CombinedChatStore.sendTarget` — a pending
reply's platform, else the target chip's pick (`CombinedChatSendTarget`),
else the first writable source; the emote picker / autocomplete / accent
follow the target. Long-press opens the row platform's own sheet (mod
sheet where allowed, else Copy + Reply; YouTube has no replies - its
sheet offers "Mention @handle", which switches the target to YouTube and
asks before dropping a draft); the platform store is already on
the row's channel (shared coupling), so its sheets act on the right
channel as-is. `setReplyTarget` keeps one reply across stores.
Channel mod sheets: Twitch (full Helix), Kick (`KickChannelModPanel`:
modes read-only, session bans + unban, unban by name), YouTube
(`YouTubeChannelModPanel`: polls, session bans, owner-only moderators);
Kick/YouTube shields show whenever signed in (no mod lookup) and 403s
toast `chatNotModeratorText`. Combined: `CombinedChannelModSheet` —
always one tab per source; a tab that can't be moderated
(`combinedModBlock`) explains why + offers the fix. Kick/YouTube have no
ban-list APIs — the `recentBans` lists are what the session saw.
Status language: "LIVE" / the live green = streamer on air only;
connection health is quiet when fine and only surfaces as a problem
marker (`CombinedIssueMarker`) or label.
Channel pickers everywhere: own first then A–Z, menu capped at
`kChatChannelMenuMaxHeight`, `NativeChatLiveTag` (LIVE / OFFLINE /
nothing when unknown) from each store's `liveStateForChannel`; the
combo switcher shows on-air state for every combo
(`CombinedChatStore.liveSourcesOf`). Live data cadence: Twitch Helix
batch 10 s + EventSub `stream.online/offline`; Kick 15 s for the
selected channel (60 s list) + Pusher `channel.{id}` on/off-air events;
YouTube viewers 30 s (quota) — constants `kTwitchLivePollInterval`,
`kKickSelectedLiveInterval` / `kKickListLiveInterval`,
`kViewerRefreshInterval`.

## Add chat sheets (all 3 engines)

The native channel menus and the
combo builder's "Other…" open a searchable picker per platform on shared
chrome (`stream_chat/dialogs/add_chat_sheet_chrome.dart`): Twitch (Helix
search + moderated / followed), YouTube (`search.list`, own 100/day
bucket, + subscriptions when signed in; keyless keeps the dialog), Kick
(the website's anonymous search + the official live listing when signed
in - Kick has no follows API). WebView mode keeps the add dialogs. Facts:
the audits' § Channel discovery.
