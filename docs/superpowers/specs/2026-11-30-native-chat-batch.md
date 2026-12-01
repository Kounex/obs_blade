# Native chat: defect batch + backlog build (2026-11-30)

Source: native chat review, Threadwell 7c2ea5db (decision in its close;
`threadwell show 7c2ea5db-a50e-4a63-916c-f5414d02e50d`), summarised in
`docs/chat-native-roadmap.md` § "Native chat review 2026-11-30".
Owner (2026-11-30): build all six defects and backlog features 1, 2, 3, 4,
5, 8, 9. **Not now:** 6 (OBS-aware quick sends), 7 (rewards). The
unofficial-dependency question stays open; nothing here adds or removes a
web read.

This file is the shared brief: one agent builds one item, in the order
below, one at a time (NAS: never in parallel). Each item ends in its own
commit(s) on `master`; a status line under the item says what landed.

## Rules for every item

- Read `AGENTS.md` (repo root) and `.claude/skills/feature-work/SKILL.md`
  first. Follow phases 1-6 of the skill; skip phase 0 (owner already
  decided; on a taste call pick the conventional option and note it in
  the status line) and phase 7 (the coordinator reports).
- **Clean seams, no context stuffing:** a feature gets its own
  service / store slice / widget files on the existing patterns
  (`twitch_moderation_service.dart`, `ChannelModSheet`, mod sheets). Don't
  grow the 2-3k-line stores with unrelated logic when a small
  collaborator class does it; don't thread new parameters through five
  widgets when a shared context object (§ B1) or GetIt store fits.
- Facts from the platform's **official API reference** (fetch it; don't
  rely on memory) plus `docs/*-audit.md`. Fakes under `test/chat/support/`
  start from the awkward answers (401, 403, 404, 429, empty lists,
  missing keys, Brand Account, not live).
- Failures go through `GeneralHelper.logFailure`. Copy follows
  `docs/chat-journey-checklist.md` § Copy.
- Persistence: append Hive fields / settings keys, never renumber, safe
  default for existing installs. MobX: run `build_runner` once after the
  annotated edits; commit the `.g.dart`.
- Tests: `dart tool/test_gate.dart <touched test paths>` (it retries the
  NAS flutter_tester load flake), `flutter test -j 1` only. `dart analyze`
  0 new issues (`tool/widget_shots/add_chat_shots_test.dart` has
  pre-existing `kBaseSheetMaxWidth` errors - not yours).
- New UI: a spec in `tool/widget_shots/` for each new state (phone,
  320 pt, tablet), run `tool/widget_shots/run.sh <spec>`, look at the
  PNGs, delete them afterwards (keep `/tmp` small).
- Pro gating: native chat is already Pro-gated; new actions inside it
  need no extra gate.
- Docs per item: `docs/changelog-agent.md` entry (dated 2026-11-30 or the
  actual date), the relevant audit / `docs/chat-engines.md` line, and a
  row in `docs/chat-journey-checklist.md` for any new kind of miss.
  Anything not verifiable without a live account goes into that
  changelog entry's **Device check** list - never claim it verified.
- Never touch `docs/private/`. Don't push (the coordinator pushes per
  batch). Commit message trailer:
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Report back tersely: commits, files, test counts, deviations from this
  brief, device-check items, anything you found but didn't fix.

## Scope bundles (decided here, used by A-batch features)

New scopes go into **their own bundle constant**, requested at sign-in
but **not** required by `isSignedIn` / `canWrite` (pattern:
`kTwitchManageModToolingScopes`). Older tokens keep working; only the
new rows show the existing sign-in-again CTA. Each platform's bundle
lands **once, complete**, in the first item that needs it, so users
re-consent once. Verify every name against the current reference.

- **Twitch `kTwitchStreamToolsScopes`:** `channel:manage:broadcast`
  (title / category, stream markers), `moderator:manage:shoutouts`,
  `channel:manage:raids`, `channel:manage:polls`,
  `channel:manage:predictions`, `moderator:read:chatters`. Lands with
  C3 (shoutout) - the first user.
- **Kick `kKickStreamToolsScopes`:** `channel:write` (PATCH channel
  title / category). `kKickChatScopes` stays exactly as is -
  `kick_chat.dart:360` requires all of it. Check whether the Kick app
  registration has to enable the scope (owner action in the Kick
  developer settings - list it, don't block on it) and that the token
  proxy passes the scope list through untouched. Lands with D1.
  **Requested on demand from the stream info sheet** (coordinator,
  2026-11-30): the everyday sign-in asks for `kKickChatScopes` only;
  "Allow stream tools" in the sheet's Kick tab runs a sign-in for
  `kKickChatScopes` + `kKickStreamToolsScopes` next to the stored
  session (kept until new tokens with the chat scopes arrive) - Kick's
  docs don't say whether authorize refuses a scope the app lacks.
- **YouTube:** nothing new (`youtube` scope covers `liveBroadcasts.list`
  and `liveChatBans`).
- Test from a pre-upgrade token: chat still reads / sends, the new rows
  show the CTA.

## Batch A - small defects

**A1 Twitch pin race.** `_fetchPinnedMessage`
(`lib/stores/views/twitch_chat.dart` ~1705-1771) writes `pinnedMessage`
after the token await with no channel / generation check; pin / unpin
completions likewise. Capture broadcaster, moderator and a request
generation before the await; drop stale results. Test: switch channel
while a fetch is pending -> B never shows A's pin.

**A2 YouTube refresh single-flight.** `_validAccessToken`
(`lib/stores/views/youtube_chat.dart` ~2512) has no in-flight guard
(Twitch and Kick do). One refresh per auth session; a late
`invalid_grant` / failure from an older session must not sign out or
overwrite a newer sign-in (identity check before `auth.save()` /
sign-out). Tests: two concurrent callers -> one refresh call; sign-out +
new sign-in while the old refresh is pending -> new session intact.

**A3 Twitch user card token.** The user card reads the raw stored
token without the refresh path, and its service swallows a 401
(`catch (_)` -> null) without `logFailure`. Verify, then route through
the store's valid-token path and log failures. Test with a 401 fake.

**A4 CombinedChatStore persistence.** `advLog` where `logFailure`
belongs; Hive writes whose futures can reject unobserved. Verify each
call site, switch to `logFailure`, catch rejected futures.

**A5 Kick bring-your-own-app redirect.** Shipped FOSS hides native chat;
the defect is only in self-compiled builds with their own Kick client
id (empty `kKickOAuthClientId` path / paste flow). Verify against
`tool/foss/prepare.sh`, `kick_auth_service.dart` and
`kick_setup_sheet.dart`; fix if real (the redirect / setup copy must
match what a BYO app registers), else note "not a defect" with the
evidence.

Status: done 2026-11-30 - all five real, one commit each (`af43586e` A1,
`80c9aa78` A2, `2e641c41` A3, `53027e8e` A4, `d03181f2` A5) + two
follow-ups from the end review (A3 follower gate, A2 offline stale) + docs;
changelog 2026-11-30 "Native chat defect batch A". A3 also sends the
`user_id` Check User Subscription requires (the own card's sub row never
showed). Sibling fixes (coordinator follow-up): `0887b5f9` Twitch +
Kick refresh session guard, `0e3b6f38` add-chat sheet + combo builder
search on the refreshing token, `f1ef7004` Kick id + secret build uses
the paste flow (verified broken before).

## Batch B - shared row context + search defects

**B1 Row context.** Extract what a message row needs about its room
into one object (e.g. `ChatRowContext`: platform, source channel id /
login, broadcaster id, self display names for mention highlighting,
lifecycle / tombstone version, mod capability). Built by each store
(or a small factory beside it), consumed by the timeline views,
`NativeCombinedChatView`, `ChatSearchSheet`. Pure refactor first
(behaviour-identical, existing tests green), then:

**B2 Search defects.** `chat_search_sheet.dart` (~330, ~434) builds
`KickChatMessageRow` without `broadcasterId` (channel 7TV emotes show as
text) and without `selfDisplayNames`; standalone Twitch search doesn't
observe `lifecycleVersion` (live deletes don't dim). Fix via B1. Tests
per platform.

Only extract the shared scroll / unread widget if a later item touches
all four views anyway.

Status: done 2026-11-30 - `05e4e136` B1 (`ChatRowContext`, rows take it
as `room`; timelines + combined view), `4a9af9e5` B2 (search: Kick
broadcaster id, self names on all three platforms, Twitch mention colors
and live deletes, emote catalog pop-in), `b684f0b0` siblings (combined
Twitch notice mention color + tap, Kick user card channel emotes);
changelog 2026-11-30 "Native chat batch B". Follow-up `ee6d0c62`: rows
read room facts only from `room` (legacy parameters removed); user cards
and Twitch notices pass it (self wash, Twitch card mention colors).
Scroll / unread widget not extracted (no later item touches all four
views yet).

## Batch C - small features

**C1 Own-channel YouTube discovery.** `liveBroadcasts.list`
`?part=snippet,status&mine=true&broadcastType=all` (1 unit; filter
`lifeCycleStatus == live` / testing client-side; `mine` excludes
`broadcastStatus`). Use it for the signed-in "You" channel instead of the
`/live` page read (`youtube_live_resolver.dart`); other channels keep
the current path (owner decision pending). Brand Account: `mine=true`
returns the selected channel's broadcasts - check the audit. Several
live broadcasts -> pick the most recently started, note it. Fakes: none
live, one live, two, 401, 403 quota, 403 `liveStreamingNotEnabled`.
Signed-out keeps today's behaviour.

**C2 Configurable timeout presets.** Today a fixed list in
`dialogs/mod_action_sheet.dart:97`. Settings (per-platform limits:
Twitch 1 s-14 d, Kick minutes 1-10080, YouTube fixed 300 s only - check
`youtube_mod_action_sheet.dart` and the audit) editable from the native
chat options sheet: add / remove / reorder, reset to defaults, labels
derived from duration. Persist in settings (Hive key, safe default =
today's list). Every mod sheet reads the same presets, clamped / filtered
per platform. Note YouTube's 200 units per ban/timeout in the editor.

**C3 Twitch shoutout.** Lands `kTwitchStreamToolsScopes` (all six).
`POST /helix/chat/shoutouts` from the Twitch user card / mod sheet,
for broadcaster and mods. Must be live; cooldowns (2 min global,
60 min per target) -> map Twitch's 429 / 400 answers to clear copy;
can't shout out yourself. Pre-upgrade token -> CTA row.

Status: C1 done: `1ef336b1` - "You" (signed in) asks
`liveBroadcasts.list` instead of `/live`; picker preview too. Deviation:
`broadcastStatus=active` instead of `mine=true` (filters are exclusive;
`mine` lists every broadcast, undocumented order, 50 a page). Counts
`live`, not ended, not private; testing / scheduled don't (taste call:
the chat reads as a viewer; a waiting-room chat no longer connects on
"You"). Two live: newest `actualStartTime`. `videos.list` kept
(`snippet.liveChatId` doesn't say the chat is on, no viewer count).
403s held 10 min (Check now asks at once), `liveStreamingNotEnabled`
worded "can't go live yet", logged once. ~40 units/h while "You" waits
on screen. Not switched: the own activity poller (no token refresh
path outside the store; ~30-120 units/h). Changelog 2026-11-30 "C1".
C2 done: `98978771`, `97412a1c`,
`17e15869` - one saved list (`ChatTimeoutPresets`, seconds; unset = the
eight built-in presets), editor under options → All chats → Timeout
presets (drag reorder, remove, add amount + unit with a live "Adds … /
not on Kick" preview, Reset, YouTube 200-unit note). Labels from the
duration, a day stays "24 hours" (taste call). Per platform hidden, not
rounded: Twitch 1 s - 2 weeks, Kick whole minutes 1 min - 1 week,
YouTube <= 24 h. Deviation: the brief's "YouTube fixed 300 s only" is
Studio's UI - the API documents no limit (default 300); the 24 h cap is
the app's (longest sent so far). YouTube now also offers 30 min / 12 h
(shared list). Device checks: changelog 2026-11-30 "C2" (YouTube > 24 h
acceptance, 30 min / 12 h landing, Kick minutes, Twitch custom lengths,
editor with the keyboard). C3 done: `fdf63dc8` - `kTwitchStreamToolsScopes`
(all six, names checked) in the sign-in, never required; getters
`canShoutout`, `canManageBroadcast`, `canManageRaids`, `canManagePolls`,
`canManagePredictions`, `canReadChatters` for D1 / D2 / E2 / E3.
`09b1c563` - Shoutout row on the Twitch user card and message mod sheet
(broadcaster + mods in the selected / combined Twitch room; not on your
own or the room broadcaster's), "Sign in again for shoutouts" on older
tokens, one tap (no confirm - taste call), spinner while out, outcome
toasted; 401 refresh + one retry; 400 / 403 / 429 worded per case.
Deviation: Twitch documents no retry time for the cooldowns (no
`Ratelimit-Reset` for this limit), so the copy names the limits
instead of a countdown; no fresh-context review agent. Changelog
2026-11-30 "C3".

## Batch D - medium features

**D1 Stream info sheet.** Lands `kKickStreamToolsScopes`. One sheet
(entry: the native chat options sheet + channel mod sheet header on the
user's own channel; tablet same sheet) per platform the user owns:
- Twitch: `GET/PATCH /helix/channels` (title, game via
  `GET /helix/search/categories`), broadcaster only.
- Kick: `GET /public/v1/channels`, `PATCH /public/v1/channels`
  (`stream_title`, `category_id`; categories via
  `GET /public/v1/categories?q=`).
- YouTube: title edit is `liveBroadcasts.update` (50 units, needs the
  full snippet incl. `scheduledStartTime`) - include only if it is safe
  with the snippet round-trip; else out, noted.
- **Marker:** `POST /helix/streams/markers` (live, VOD storage on; 
  description <= 140). When OBS is connected and recording, also
  `CreateRecordChapter` (obs-websocket 5.5+, Hybrid MP4 only - check
  `docs/obs-protocol-gotchas.md` and the obs-websocket source). Report
  each result separately ("Marker set / Chapter not supported by this
  recording format").
In Combined, the sheet shows a tab per owned source.

**D2 Twitch raid.** `POST /helix/raids` (to_broadcaster_id via the
existing channel search), `DELETE /helix/raids` to cancel during the
countdown; broadcaster only, must be live. Confirm via the `channel.raid`
EventSub event if already subscribed, else a countdown hint. Fully
independent of OBS Stop Streaming. Entry: stream info sheet or channel
mod sheet on own channel.

Status: D1 done: `3f8ec75c` Kick bundle `kKickStreamToolsScopes` =
`channel:read` + `channel:write` (deviation: GET /public/v1/channels
needs `channel:read`; `kKickChatScopes` unchanged; the exchange host
passes scopes through; `KickAuth.requestedScopes` HiveField 8 tells a
dropped grant from an older token). `6185a2ea` Twitch / Kick stream info
services (Kick categories v1 `?q=`, deprecated, with a v2 `?name=`
fallback). `c6e8c672` sheet: options → platform section "Stream info"
(options-run page with Back) + "Stream info…" on the own channel's mod
panel; Combined = a tab per own Twitch / Kick source; title / category
edit with save / in-flight / error; Twitch pre-bundle token reads
read-only + CTA, Kick signs out behind a confirm (no re-consent for a
stored session). `95e697ab` marker: Twitch marker (live) + OBS chapter
(connected + recording, `GetRecordStatus` first; Hybrid MP4 **and** MOV),
two result lines. YouTube title edit left out here
(`liveBroadcasts.update` requires a future scheduled start) - **built
2026-12-01** on `videos.update` instead (whole-snippet round trip, see
the audit and the D3 line below).
Taste calls: no confirm on Save / marker, no "remove category", marker
on the Twitch tab only. No fresh-context review agent. **Owner action:**
enable `channel:read` / `channel:write` on the OBS Blade Kick app if its
registration lists scopes, for "Allow stream tools" (since the
follow-up the everyday sign-in doesn't ask for them). Changelog 2026-11-30
"D1".

D2 done: `84abda40` `TwitchRaidService` (start / cancel, 400 reasons
matched loosely with Twitch's message as fallback, 404 target vs no
pending raid, 409, 429 = 10 per 10 min), `LiveTwitchRaidBackend` (refresh
+ one retry only after a 401), `channel.raid` v1 with
`from_broadcaster_user_id` on the EventSub session for tokens with
`channel:manage:raids` (own-channel, survives channel switches).
`137acdfd` Raid part on the stream info sheet's Twitch tab: while live,
search (live first, own left out) → inline confirm → 90 s countdown
(documented) with Cancel → "Raid sent: N viewers" on `channel.raid` or
"should have gone out" when the countdown ends without it; 409 = the
waiting raid with Cancel; cancel 404 = normal end. State in an app-lived
`TwitchRaidController` (GetIt) so closing the sheet keeps Cancel.
Offline / unknown live: reason + Check again (re-reads live only).
Pre-bundle token: the panel's existing CTA (mentions raids). `f5a0bc0b`
shots spec + Done alignment fix. Taste calls: inline confirm (no dialog),
offline targets listed below live ones (Twitch documents no refusal for
them). Deviations: no fresh-context review agent; no raid status outside
the sheet. Gate `test/chat`: 2013 passed, 7 skipped, 0 failures, CLEAN. Changelog 2026-11-30 "D2".

**D3 (2026-12-01, after the batch): YouTube title** - the stream info
sheet gets a YouTube tab (options → YouTube "Stream info", the YouTube
mod panel on "You", Combined's own YouTube source): the current
broadcast's title, saved with `videos.update` and the whole snippet read
again right before (51 units). No category, no marker. Built and
reviewed in the main session.

## Batch E - large features

**E1 Mentions & Highlights view.** (Hint from B: `ChatRowContext`'s
factories describe the store's *selected* room - channel, broadcaster
id, `canModerate`. Rows from another buffered room (Kick keeps a
`channelInfo` per channel buffer; Twitch / YouTube buffers are per
channel too) need a room for that channel: add a channel argument to the
factories rather than reusing the selected room.) Cross-platform list of messages that
mention the user or match highlight keywords / highlighted users, across
the rooms the stores have buffered (no new connections, quota or
scope). Phone: sheet from the chat bar with an unread badge; tablet: the
same sheet (side pane only if it falls out cleanly). Rows use B1's
context; tapping a row switches to that room (Combined: focus the
platform) and scrolls to / flashes the message if still buffered, long
press opens the platform's sheet. Read state in memory per session (no
persistence unless trivial). Uses the shared matcher
`chat_highlight_helper.dart`.

**E2 Twitch polls, then predictions.** Broadcaster only.
`GET/POST/PATCH /helix/polls` (2-5 choices, 15-1800 s, channel points
voting optional) and `/helix/predictions` (2-10 outcomes, 30-1800 s
window, lock / resolve / cancel). Live progress via EventSub
`channel.poll.*` / `channel.prediction.*` on the existing session
(subscribe only when the scope is present). UI: a sheet from the
channel mod sheet; a compact live banner in the chat while one runs
(pattern: pinned banner). Ship polls as one commit set, predictions as a
second.

Status: E2 done: polls `705d8c47` (service, shared `TwitchVoteController`,
`channel.poll.*`), `0c856cbb` (sheet, banner), `153be1ed` (docs);
predictions `29f6b8ec` (service, controller, `channel.prediction.*`),
`1b0e5299` (sheet, banner, entry rows), `b14f4ed2` (advisor review
fixes: stable timeline mount, sheet clocks, first sync after the frame),
plus the docs commit. Broadcaster only: "Polls & predictions" (Poll… /
Prediction…) in the channel mod sheet on the own channel (standalone and
Combined's Twitch tab); sheets with Twitch's limits checked as typed,
old token -> sign-in-again row, not Affiliate / Partner (`GET /users`
`broadcaster_type`, or Create Poll's 403) -> explanation, no form. One-line
glass banners (poll, then prediction) over the own Twitch timeline and
Combined's own Twitch source, stacked above the pins (`CombinedPinStack`
got a `topOffset`): live shares, clock, End / Remove, Lock / Pick the winner
/ Cancel and refund, then the result with a ✕. State in app-lived GetIt
controllers (reads at session start, every EventSub reconnect and once
past the deadline; merge by id and stage; results only for votes seen
running). Deviations: the reference's prediction window minimum is 1 s
(brief: 30) - the check takes 1-1800, the form offers 30 s up; no 403
documented for predictions (non-Affiliate presumably gets the Channel
Points 400) and no 429 for polls (generic Helix-bucket wording); no
stream info sheet entry (taste); no fresh-context review agent. Not
done: top predictors parsed, not shown. Gate `test/chat`: 2176 passed, 7 skipped, 0 failures, CLEAN (load-flake retries
only; an earlier run with files edited mid-run doesn't count).
Changelog 2026-12-01 "E2 (1/2)" and "E2 (2/2)".

**E3 Search upgrade + chatters list.** Over `ChatHistoryStore`
(`lib/stores/views/chat_history.dart`): operators `from:`, `has:link`,
`is:first-msg`, `is:deleted`, plain text; **bounded query and lazy
results** (200k rows possible - page, never load all; check the
eviction-frozen state Codex flagged). Twitch chatters list
(`GET /helix/chat/chatters`, paged, mod or broadcaster) from the channel
mod sheet, tapping opens the user card.

Status: E3 done: `84ba9cee` (search), `4abeb21d` (chatters), `3082d81d`
(review fixes: 320 pt full page, hidden dimming, bare `from:`,
untimed merge, keyless room), plus the docs commit. Search covers the chat on screen: live buffer, then the
session history (`ChatHistoryStore.search`: rooms + predicate, newest
first, bounded, seq cursor; real cap 200,000 max / 50k default) through
`ChatSearchController` - 100 matches a page, history slices of 500 under
a 6 ms frame budget (measured: `has:link` ~11 ms per 2,000 rows), "Show
older matches". Operators in `chat_search_query.dart` (`from:` incl.
lists and quoted names, `has:link`, `is:first-msg` - Twitch only, a note
elsewhere -, `is:deleted`, text, quoted phrases) as chips, hints while
empty. Eviction-frozen state: open results keep a row's deleted state
after it leaves the buffer, a row evicted mid-search isn't listed twice,
and `markDeleted` lets later purges (all platforms) and authored Twitch
deletes reach retained rows. Tap: buffered -> jump (E1's, generalised to
`showChatMessageRoom` / `requestJumpTo`), else the user card. Chatters:
`TwitchChattersService` + controller + sheet behind "Viewers ->
Chatters…" in the channel mod sheet (CTA on old tokens, hidden for
non-mods). Also fixed: a deleted message with a link failed to build
(dimmed `WidgetSpan` lost its baseline). Taste calls: per-chat scope,
snapshot results, local chatters filter. Deviations: no 429 documented
for chatters; no fresh-context review agent. Gate `test/chat`:
2267 passed, 7 skipped, 0 failures, CLEAN (load-flake retries only; run after the review fixes). Changelog 2026-12-01 "E3".
Follow-up 2026-12-01 (`4de36a2e`, `110fad4e`): single deletes of rows
already in the history (Kick, YouTube incl. the mod sheet, Twitch
`channel.moderate`) mark that copy; a `/clear` marks open Kick results
and both platforms' older history rows deleted. Gate: 2273 passed, 7 skipped, 0 failures, CLEAN.
Review fixes 2026-12-01: `cf6faea9` (curly quotes, Unicode spaces, smart quotes
off in the search field), `28a77073` (Twitch events for another room - switch
window, own-channel `channel.moderate` - never touch the room on screen),
`583b275e` (later pages keep a row's eviction / clear state). Gate: 2282 passed, 7 skipped, 0 failures, CLEAN.

Status: E1 done: `29f47f5b`, `3b0018ff`, `66a9bb71`, `5f6ac42c`,
`9363c486`, `46cc39ee`, `05df11f6` - `ChatMentionsStore` (GetIt, attaches
via `_chatStoreCreated`, never creates a store) observes each store's live
list and matches once per row with the shared `chatHighlightMatch`
(rows refactored onto it); rooms via each store's `bufferedRooms()`
(selected room live, the rest snapshots); evictions / erasures through a
new `ChatBufferEvictionListener` on `ChatHistoryStore`. Channel-aware
factories: `ChatRowContext.twitch(store, channel:)`, `.kick(store,
slug:)`, `.youTube(store, label:)`, `forPlatform(platform, channel:)` -
another room gets its own Kick owner id, no mod sheet, no Twitch chatter
colors. @ tile + badge in the chat bar (all types; folds into the options
where the dropdown would drop under 160 pt), sheet in `chat_mentions_sheet.dart`. Tap:
Combined source -> `focus`; other room -> `CombinedChatStore.leaveFor`
(new; waits for the restore). Scroll-to: `ChatMessageJump`, one helper
in the Twitch / Kick / YouTube views (not a shared timeline widget; the
Combined view never needs it). Taste calls: newest first, history rows
listed not counted, read on open + close, no tablet side pane, no Reply
from the list, Copy-only long press off the selected room. Deviation:
no fresh-context review agent. Gate `test/chat`: 2045 passed, 7 skipped, 0 test failures; `youtube_emoji_ui_test` failed only to load (runner flake, 3 attempts) and passed alone (6) - 2051 passed in all. Changelog
2026-11-30 "E1". Follow-up 2026-12-01: a tap never writes the saved
engine (WebView asks "Open in native chat?"), @ folds into the options
at 320 pt (all platforms), `notifyChatStoreCreated` tested; Twitch
mention colors for off-screen rooms left as is (noted). Gate: 2056 passed, 7 skipped, 0 failures, CLEAN.
Review fixes 2026-12-01: `7d2b383f` (focus onto YouTube resumes it),
`5c147e3a` (open sheet follows Twitch deletes), `39800651` (Combined
dropdown keeps 160 pt). Gate: 2181 passed, 7 skipped, 0 failures, CLEAN.

## Batch F - stream info additions (2026-12-01)

Owner asked for all of these. No new OAuth scopes (Twitch
`channel:manage:broadcast`, Kick `channel:write` / `channel:read`,
YouTube `youtube` already cover them). Items run in order, one agent
each; one review for the batch.

- **F1 - OBS chapter on Kick / YouTube tabs.** Done `adbff4a7`
  (coordinator): chapter-only section while OBS is connected. Batch
  review fix: it also shows while the platform side can't load (YouTube
  not live, failed load, Kick before "Allow stream tools").
- **F2 - more fields, Twitch + Kick.** Shared infra first: the snapshot
  and the save carry optional `tags`, `contentLabels`, `brandedContent`,
  `description`, and the backends say which they support (capability
  getters, like `supportsCategory`); the controller tracks a draft +
  dirty state per field and saves only changed ones (one request per
  platform). A reusable tags editor widget (chips + add field, per-
  platform limits/validation).
  - Twitch (`GET`/`PATCH /helix/channels`, fetch the reference): `tags`
    (max 10; check per-tag length and allowed characters),
    `content_classification_labels` (toggles with Twitch's names; ids
    Twitch lets you set - `MatureGame` is set by the game, check),
    `is_branded_content` (switch).
  - Kick (`PATCH /public/v1/channels` `custom_tags`: array, maxItems 10,
    no per-tag limit documented; `GET` returns them at
    `stream.custom_tags` - check what an offline channel returns).
  - **Done `e173f3da`, `c45ea2f1`** (agent): `StreamInfoEdit` save object, capability
    getters `tagRules` / `contentLabelOptions` / `supportsBrandedContent`
    / `supportsDescription`, `StreamTagsEditor`. Taste calls: Twitch's
    label names / descriptions are the reference's en-US constants (no
    extra `GET /content_classification_labels`); labels are sent as all
    six settable ids with `is_enabled`; Twitch tags allow only letters /
    digits of any script (the reference's "special characters" read
    plainly); an unknown tag list (Kick without `stream`, or an empty one
    offline) is editable with a "replaces" note, unknown labels /
    branded hide their section; Twitch 409 maps to `invalid`. Content
    labels collapsed to a summary row by default (`4037c561`).
    Offline Kick `stream` shape and clearing via `custom_tags: []` are
    device checks.
- **F3 - more fields, YouTube.** On the existing round trip (one
  `videos.update`, still 51 units a save): `snippet.description` (5000
  bytes UTF-8, no `<` `>`; multi-line field), `snippet.tags` (500
  characters total - commas count, a tag with a space counts its
  quotes), `snippet.categoryId` as a **picker** of
  `videoCategories.list?part=snippet&regionCode=<device country, US
  fallback>&hl=<device language>` (1 unit, once per sheet, only
  `assignable`), not a search.
  - **Done `797bcd49`, `5ebb5ebc`, docs `dc6167fb`** + a follow-up
    (row reads "Loading category…" while the list is out, a new session
    re-asks after a failed list) (agent):
    `StreamCategoryInput` (none / search / list) replaces
    `supportsCategory`; `listCategories()`, `descriptionMaxBytes`,
    `descriptionProblem` on the backend; `StreamTagRules.maxTotal` /
    `totalOf` (editor shows "N characters left", typed tag counted);
    `kYouTubeTagRules` (no comma in a tag). Save replaces only the
    edit's keys on the re-read snippet (title-only keeps a missing
    `tags` key missing); clearing sends `tags: []` (explicit - an
    omitted key deletes too). Missing `tags` on load = no tags (whole
    owner snippet, not F2's unknown). Taste calls: the category list is
    asked once right after the first load, not lazily (the current
    name only exists in it; +1 unit a sheet); picker = summary row
    opening rows (content-label style); a 400 / empty list retries once
    with US + YouTube's default language; `hl` = the device's bare
    language code. Also fixed: Discard left the typed title in the
    field. Deviation: no fresh-context review agent (batch review).
    Gate (12 stream info / YouTube / mod panel files): 202 passed, 0
    failures, CLEAN (load-flake retries only; not all of `test/chat`).
- **F4 - recent and saved titles.** Local only (settings box, new key):
  the last 10 saved titles (any platform, deduped, newest first) plus
  starred ones; a picker next to the title field fills the draft (not
  saved); titles over a platform's limit are marked, not offered.
  - **Done `a38de616`** (agent): `StreamTitleHistory` (settings key
    `stream-title-history`, JSON; recent 10 + starred 20 kept apart, a
    full starred list refuses rather than evicts; unreadable = empty),
    recorded by `StreamInfoController.save` when the edit carried a
    title - also after the sheet closed mid-save (the platform took it).
    `StreamTitlePicker` wraps a title field: "Recent" button in the
    header, list inline under the field (taste call: options "pages"
    reopen the sheet and would drop drafts; inline like F3's category
    list); starred shown once; tap fills the draft; a title
    `titleProblemFor` refuses is dimmed with the reason (star / remove
    still work); hidden read-only / saving. F5 API:
    `StreamTitlePicker(field:, problemOf:, onPick:, current:, accent:,
    history:)`. Deviation: no fresh-context review agent (batch
    review). Gate (11 stream info / YouTube / title files): 185 passed,
    0 failures, CLEAN.
- **F5 - one title for all platforms (Combined).** With more than one
  platform: an "All" tab first. One title field (strictest limit and
  rules of the platforms), Save sets and saves the title on every tab
  that can (per-platform result line; a platform that can't - signed
  out, not live on YouTube - is listed with its reason). The platform
  controllers move up into the sheet so the tabs show the new title.
  Prefill: the shared title when all are equal, else empty with each
  platform's current title listed. Recent / saved titles (F4) there too.
  - **Done `3a455596`** (agent): the sheet owns one `StreamInfoController`
    per platform + its session reaction (the panel takes `controller:`);
    `StreamInfoController.saveTitle` (title-only edit, the tab's other
    drafts stay drafts and unsent); `StreamTitleAllController` +
    `StreamInfoAllPanel`: "All" tab first, opened unless `initial` names
    a platform (`ChatType.Combined` = All). Generic entry: a "Stream
    info" row in the Combined options above "Per platform" (several own
    sources) opens "All"; per-platform rows (options tab, mod panels)
    keep their tab. Taste calls: rules / counter from the **included**
    platforms (ready or loading - one that can't take a title doesn't
    cap it); prefill and "Current titles" from the ready platforms only
    (a read-only Twitch title isn't what gets saved), the list shows
    while the field is the prefill or empty; a can't row opens its tab;
    a refused platform keeps the title as its tab's draft + `saveError`;
    four tabs on a 320 pt phone: "All" narrower, a tab drops its badge
    before its name truncates (`CombinedPlatformTab`, shared). History:
    one entry per save (each platform records, F4 dedupes - tested on a
    real box). Deviation: no fresh-context review agent (batch review).
    Gate (19 stream info / title / YouTube / mod panel / options sheet
    files): 282 passed, 0 failures, CLEAN (load-flake retries only).

## Device check (collected)

_Items are appended as agents report._

- **D3 (YouTube title):** live on YouTube with a description, tags and a
  category set in Studio: change the title in the sheet - the watch page
  shows it (refresh), and description, tags, category, language and
  audio language are unchanged in Studio. Not live: "Not live on
  YouTube". A Studio preview (testing): editable only if `broadcastStatus=active`
  lists it (Google documents "current live broadcasts" only) - else the
  not-live text, which is fine. Settings → Logs'
  quota line shows `videos.update` at 50.
- **A1:** as a mod, switch channels fast while the pin banner loads, and
  unpin then switch - each channel shows only its own pin.
- **A2:** YouTube signed in, token expired (app in the background > 1 h):
  open the chat, send at once - one refresh, the send works; sign out and
  back in while the old session's refresh is out - the new session stays.
- **A3:** open a Twitch user card after the token expired (> 4 h without
  chat open) - facts load; the own card shows the sub row in a channel
  you subscribe to; Settings → Logs is quiet for a non-sub (404) and
  for the own card in the own channel (Helix's answer to checking your
  own sub there isn't documented).
- **A3:** a viewer card in a channel you don't moderate shows no "Followed
  since" row and logs nothing.
- **A5:** a build with `--dart-define=KICK_OAUTH_CLIENT_ID=` and a BYO Kick
  app registering `https://localhost/kick-callback`: sign-in via paste
  works.
- **Siblings:** Twitch / Kick: sign out and back in while a refresh is
  out (expired token) - the new session stays. Twitch Add chat sheet and
  combo builder suggestions after the token expired (> 4 h) - results
  load. Kick build with client id + secret compiled in (app registers
  the localhost callback): paste sign-in works.
- **B follow-up:** a user card (each platform) for someone who mentioned
  you - the row is washed; a Twitch card row with an @mention shows the
  chatter's color; a Twitch sub / announcement notice whose message
  mentions you is washed.
- **B2:** in a Kick channel with 7TV channel emotes, search for a message
  with one - it shows as the emote (standalone and combined), and so does
  the user card's history. Search for a message that mentions you on each
  platform - the row is washed like in the chat. Twitch: with search
  open, a mod deletes a matching message - the result dims with the
  marker; an @mention in search shows the chatter's color; in a
  combined sub / announcement notice it shows the color and tapping it
  opens their card.
- **C1:** signed in on your streaming channel, "You" selected, not live -
  "isn't live right now" (no error); start a stream from OBS - the chat
  connects within ~90 s (or at once with Check now). Two streams live at
  once (e.g. a second one from YouTube Studio): the newer one's chat.
  An unlisted stream connects; a private one and a scheduled stream's
  waiting room don't. A YouTube account that never streamed: "can't go
  live yet: live streaming isn't turned on..." and one log line in
  Settings → Logs, not one a minute. Settings → Logs shows
  `liveBroadcasts.list` in the hourly quota line. Brand Account channel
  picked at sign-in: "You" finds that channel's stream. A stream through
  OBS's own YouTube integration (event, auto-start off: testing first) -
  connects once it's live, not during the preview.
- **C3:** with a session from before the update: chat reads and sends,
  the Shoutout row says "Sign in again for shoutouts", the device flow
  asks for the six new permissions, then the row sends. Live: shout out
  from the mod sheet and the card (own channel, and as a mod in a
  friend's live channel); offline: the not-live text; a second one
  within 2 min and the same target within the hour: the two cooldown
  texts (Twitch's real 429 / 400 messages decide whether they're told
  apart). Combined chat's Twitch room has the row; your own and the
  broadcaster's messages don't.
- **C1 Android background cost (review, open):** the "You" wait loop
  isn't stopped on Android background (only iOS suspension stops it).
  Leave the app backgrounded on Android ~1 h while "You" waits, then
  check the hourly `liveBroadcasts.list` count in Settings → Logs
  (~40 units/h expected while waiting; if it keeps counting in the
  background, pause it on `AppLifecycleState.paused`).
- **D1 (owner first):** OBS Blade Kick app - enable `channel:read` +
  `channel:write` if the developer settings list scopes; then a fresh Kick
  sign-in works and Stream info loads. Pre-update sessions (Twitch,
  Kick): chat unchanged, the sheet's CTA upgrades. Twitch / Kick title +
  category save shows on the site; Kick category search (v1 still up?).
  Twitch marker live / offline / VOD off / first seconds; OBS chapter in
  Hybrid MP4 and MOV, refused for plain MP4 / MKV, paused, OBS < 30.2.
  Combined: Twitch + Kick tabs, no YouTube; mod sheet entry only on the
  own channel.
- **D2:** pre-update Twitch session: chat unchanged, the sheet's CTA,
  then the Raid part without reopening. Live: search (live first, own
  missing), Start raid -> Twitch's raid bar on twitch.tv, the ~90 s
  countdown matches; close + reopen the sheet mid-countdown, Cancel works.
  Countdown runs out -> "Raid sent: N viewers" (or "should have gone out"
  - note which); Raid Now on twitch.tv -> sent at once; a raid started on
  twitch.tv first -> "already waiting" + Cancel; cancel after Raid Now ->
  "No raid was waiting". Twitch's real 400 messages (raids off, blocked,
  offline target) and whether an offline raider is refused. OBS keeps
  streaming throughout. 11 starts / cancels in 10 min -> the limit text.
  Combined: Twitch tab has the Raid part, Kick's doesn't.
- **E1:** mentions on Twitch / Kick / YouTube raise the @ badge and list
  with channel + time; opening clears it; a new keyword lists older
  matches without a badge; switch away and back leaves list + badge as
  they were; a mention in another channel opens it and flashes the row
  (gone from the list after 500+ newer rows); Twitch own-channel mention
  from another channel lands on "You"; Combined: combo source -> focused
  platform with "↩ Combined", outside the combo -> Combined left and the
  chat stays on that channel; long press = mod sheet on screen, Copy
  elsewhere; highlighting off -> link opens Highlights; Kick anonymous
  keyword matches; signed out the pill keeps its text (where the @
  doesn't fit it is in the options); tablet.
- **E1 follow-up:** Combined with the engine on WebView: a mention tap
  asks "Open in native chat?" (Cancel stays); a 320 pt phone: channel
  names readable, mentions count on the options tile, its row at the top
  of the options.
- **E2 polls:** pre-update Twitch session: Poll… -> "Sign in again for
  polls", then the form without reopening the chat; a non-Affiliate: the
  explanation, no form; Affiliate: start (2 / 5 choices, 15 s / 30 min,
  extra votes) - shows on twitch.tv, the banner's clock and shares move as
  viewers vote; End -> "Poll ended …", Remove -> gone on twitch.tv; one
  started on twitch.tv -> banner + "already running"; kill + reopen
  mid-poll -> banner back; Channel Points off / AutoMod: note Twitch's
  real 400 wording; Combined with the own Twitch source: banner above the
  pins; another channel: no banner, no row; phone, 320 pt, tablet.
- **E2 predictions:** pre-update session -> "Sign in again for
  predictions"; non-Affiliate: explanation (if a form shows, note
  Twitch's real create answer - no 403 is documented); start (2 outcomes
  blue / pink, 3+ blue), lock on its own -> "pick the winner", Lock early,
  Pick the winner -> payout on twitch.tv, Cancel and refund -> refunds;
  leave one LOCKED, kill + reopen -> still asks for a winner; a poll and a
  prediction at once: both banners above the pin.
- **E1 review fixes:** Combined Twitch + YouTube: Twitch mention, then a
  YouTube combo mention from the Twitch bar - YouTube keeps updating; a
  Twitch delete while the sheet is open dims the row; Combined bar at
  390 pt reads "Combined".
- **E3 search:** long session - an hour-old word found below the live
  rows, "Show older matches" pages, `has:link` doesn't stutter; tap a
  recent result -> row flashes in the chat, an old one -> card over the
  results; `from:` (login, display name, quoted YouTube name);
  `is:first-msg` on Twitch, its note on Kick / YouTube; ban someone whose
  older messages left the buffer -> `from:them is:deleted` lists them;
  Combined with two platforms.
- **E3 chatters:** broadcaster and mod in a friend's channel - count near
  twitch.tv's, filter, Load more past 1,000, row -> card; pre-update
  session -> "Sign in again for the chatters list"; Combined's Twitch
  tab; just unmodded -> "Not a moderator here".
- **E3 follow-up:** a mod deletes an old (scrolled-out) message on Kick /
  YouTube - search shows it deleted; Kick `/clear` with results open -
  rows turn deleted; `/clear` then search older words (Kick, Twitch) -
  deleted.
- **E3 review fixes:** iPhone Smart Punctuation on - quoted searches work;
  full-width space between operators; ban in your own channel while
  modding a friend's - their chat unchanged; switch channels mid-clear -
  new channel untouched; "Show older matches" after a delete scrolled out
  - shows deleted.
- **F3 (YouTube description / tags / category):** live, change only the
  description (line breaks, umlaut, emoji) - watch page + Studio match,
  title / tags / category / language unchanged; tags add / remove / a
  spaced tag / remove all (`tags: []` clears, not refused); a near-500
  list of non-Latin tags (refused early = YouTube counts bytes - note
  `invalidTags`); category list in the device's language and region
  (German phone: "Spiele"), a pick saves mid-stream (or note
  `invalidCategoryId`); zh / pt-BR phone: `hl` accepted or the English
  US fallback; Settings → Logs `videoCategories.list` 1 per sheet,
  `videos.update` 50 per save; 320 pt + tablet with the keyboard up on
  the description.
- **F2:** Twitch: tags add / remove / clear all show on twitch.tv; a
  non-Latin tag saves, one AutoMod refuses - note Twitch's real 400
  wording; `_` / `-` accepted on twitch.tv itself means the local rule is
  too strict. Content labels on / off match twitch.tv; a
  Mature-rated category shows "Set by the category" and survives other
  saves; saving only tags doesn't undo labels changed on twitch.tv
  meanwhile. Branded content on / off; several fast toggles - note the
  409 / 429 text. Kick: tags live and offline (does offline `GET
  /channels` carry `stream.custom_tags`, or the "didn't send" note?),
  remove every tag (`custom_tags: []` alone: cleared or a 400 - note
  Kick's message), a tag with spaces / 30+ characters. Pre-bundle Twitch
  token: chips without x, greyed switches, no Save, CTA upgrades. 320 pt
  phone + tablet; keyboard up on the title, scroll to labels / Save - no
  jump back.
- **F5:** Combined with own Twitch, Kick and YouTube sources, all live:
  the options' "Stream info" row opens on "All" with the shared title;
  Save - each site shows it (YouTube: one `videos.update` in Settings →
  Logs); different titles: empty field + the list, tap one; a category
  picked but not saved on the Twitch tab survives an "All" save (twitch.tv
  keeps the old category, the tab still says "not saved"); YouTube not
  live / Kick without stream tools: their rows, a tap opens the tab; a
  Kick sign-out elsewhere while "All" is open - the row follows; 320 pt +
  tablet with the keyboard up; Recent has one entry per save.
- **F4:** a title saved on Twitch shows under Recent on every tab and
  after an app restart; Combined: save on one tab, the other tab's list
  has it; a starred title over 100 characters is dimmed on YouTube only;
  320 pt + tablet with the keyboard up - pick, then Save.
