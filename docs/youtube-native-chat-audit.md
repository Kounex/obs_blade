# Native YouTube chat — feasibility audit + build plan

Companion to [`chat-native-roadmap.md`](chat-native-roadmap.md) (Twitch). Verified
against live Google docs on **2026-09-03**. Scope: how far a native YouTube live
chat engine can go, reusing the Twitch native seams, and what deliberately
won't be attempted.

Code anchors (Twitch side, reused): `lib/models/enums/chat_engine.dart`,
`lib/views/dashboard/widgets/obs_widgets/stream_chat/` (`NativeChatWindow`,
`NativeChatInput`, chrome), `lib/stores/views/twitch_*.dart` (store patterns),
`lib/utils/twitch/` (service idioms).

## TL;DR

Read + write + moderate is buildable to near-parity with the Twitch engine.
The binding constraint is **quota economics, not API surface**: quota is
**per GCP project, not per user**, and REST polling burns the 10,000-unit/day
default in ~2.8 user-hours. The gRPC `streamList` endpoint is the only
cheaper read path: **5 units per call** (quota table 2026-10-15,
confirmed in Cloud Monitoring 2026-10-19), and Google closes every call
~10.3 s after it starts - about 1,650 units an hour per chat, against
3,750-9,000 for polling at Google's 2-5 s interval. Since 2026-10-19 the
chat reads over it, with the poll as the fallback
([spec](superpowers/specs/2026-10-19-youtube-chat-quota-design.md),
measurements in § Quota reality).

## API surface (2026-09 snapshot)

### Receive

- **`liveChatMessages.list` (REST polling)** — `GET /youtube/v3/liveChat/messages`
  with `liveChatId`, `part=id,snippet,authorDetails`; follow `nextPageToken`,
  honor server-provided `pollingIntervalMillis` (faster polling →
  `rateLimitExceeded`). The interval counts from the answer ("the time the
  client should wait before polling again"), and a poll resumed by a
  channel switch / un-pause / app resume waits out the rest of it.
  `rateLimitExceeded` on this method means **"sent too quickly after the
  previous request"** (Google's errors table, checked 2026-10-03) - back
  off and retry, it is not a used-up quota; only `quotaExceeded` /
  `dailyLimitExceeded` are. The daily quota resets at **midnight Pacific
  time** (07:00 UTC in US DST, 08:00 UTC otherwise) - the app restarts a
  quota-stopped chat then (`nextYouTubeQuotaReset`). ~5 units/call (community-verified; Google removed the
  live rows from the quota table). First page returns recent history;
  `offlineAt` signals stream end; `activePollItem` carries the active poll.
  **Wire types come from the discovery doc, not the prose reference**:
  Google serializes `uint64` fields as JSON **strings** — in chat pages
  that's `userBannedDetails.banDurationSeconds` (a `uint64`; a `as num`
  cast crashed the poll on the first real timeout, 2026-10-05) and
  `concurrentViewers`; `amountMicros` (Super Chat / Sticker /
  Fan-Funding) and poll `tally` are 64-bit strings too — keep them typed
  `String?`. `pollingIntervalMillis`, super-chat `tier` etc. are
  `uint32`/`int32` and arrive as numbers. Parse 64-bit fields from
  both forms (`_uint64FromJson` in `youtube_chat_message.dart`).
- **`liveChatMessages.streamList` (gRPC server-streaming)** — documented,
  production-present, actively maintained (guide refreshed 2026-06). Service
  `V3DataLiveChatMessageService.StreamList` on `youtube.googleapis.com:443`;
  Google publishes `stream_list.proto` (proto2). Auth: **API key
  (`x-goog-api-key`) or OAuth Bearer**. Resume via last `nextPageToken`.
  **Not in the REST discovery doc → no `package:googleapis` support**; needs
  vendored proto + `package:grpc` (pure Dart, works on iOS/Android).
  Google closes every call ~10.3 s after it starts (measured, § Quota
  reality) - reconnecting is on us. **Quota: 5 units per call**
  (`list` is 5 per call too). **Shipped 2026-10-19 as the read path**
  (`lib/utils/youtube/youtube_live_chat_stream.dart`, proto vendored in
  `stream_list/`). Mapping onto the REST model: enums are
  `SCREAMING_CASE` (map by value - builds may drop enum names), a poll's
  `status` sits on `pollDetails` (REST: `pollDetails.metadata`), the
  sticker's `altTextLanguage` is REST's `language`. Errors (gRPC):
  `FAILED_PRECONDITION` = ended **or** disabled, `RESOURCE_EXHAUSTED` =
  "faster than the refresh rate" (quota may answer the same),
  `PERMISSION_DENIED`, `NOT_FOUND`. Google sends a refusal as headers
  first, then the error ~10 ms later (~150 ms after the call starts) -
  not Trailers-Only. It holds an accepted call's headers back until the
  first answer: in a quiet chat that is the empty answer it closes the
  call with, so headers don't mean "accepted" either way. A call with a
  **poll's** page token sent within that poll's `pollingIntervalMillis`
  answers `PERMISSION_DENIED` ("The caller does not have permission"; a
  poll answers `rateLimitExceeded`) - fine after the interval. Stream and
  poll page tokens work both ways.
  **grpc-dart keepalive doesn't fail a call on a dead socket**: its ping
  timeout calls `transport.finish()` (graceful GOAWAY, waits for open
  streams) - the streamer pings its own HTTP/2 connection and
  `terminate()`s it instead (`YouTubeStreamPingWatchdog`, tested through
  a freezing proxy).

### Send

- **`liveChatMessages.insert`** — `textMessageEvent` and `pollEvent` (2–4
  options; poll creation first-class since 2026-07). Scopes `youtube` /
  `youtube.force-ssl`. ~20–50 units/insert (community numbers) — cheap
  relative to reads.

### Moderation

- `liveChatMessages.delete` (204; cannot delete other mods' messages),
  `liveChatBans.insert/delete` (`type=temporary` + `banDurationSeconds`, or
  permanent), `liveChatModerators.list/insert/delete` (list is owner-only).
- Deletions/bans arrive **in-stream** as `tombstone` / `userBannedEvent`
  (with `banType`, duration, acting mod id) → local reconcile + echo dedup
  pattern from the Twitch store transfers directly.

### Auth

- Read of public chats works with a plain **API key** (no OAuth).
- Send/delete/ban need OAuth scope `youtube` (or `youtube.force-ssl`).
- All YouTube Data API scopes are **sensitive, not restricted**: production
  needs OAuth app verification (consent screen, brand, scope verification —
  free, plan weeks) but **no paid CASA assessment**.
- **Device flow exists** and explicitly allows `youtube` / `youtube.readonly`
  (not `force-ssl`) → Twitch-style device-code login UX is implementable
  (`twitch_device_code_dialog.dart` as the template). Google steers phones to
  the installed-app flow; device flow is off-label but functional.

### Quota reality (the crux)

- 10,000 units/day per project, midnight PT reset. Since ~2025-12:
  `search.list` / `videos.insert` are separate 100-calls/day buckets;
  everything else shares the 10k pool.
- Polling math: 5 units × 720 calls/hr ≈ **3,600 units/user-hour** → ~2.8 h
  of one user on one chat per day at the default quota.
- **`streamList` measured 2026-10-19** (obs-blade key, Mac,
  `tool/youtube_spike/` reconnecting at once like the app, 30 min, three
  live chats at once: Inoxtag ~busy, a 4k-viewer IRL stream, a
  100-viewer IRL stream):
  - Google closes every call: median **10.3 s** after it starts (min
    10.2 s, max 25 s during a Google-side stall); 424 calls, 0 errors,
    no GOAWAY. Not an idle timeout - busy and quiet chats alike.
  - Cloud Monitoring (`serviceruntime.googleapis.com/quota/rate/net_usage`,
    per minute) bills **5 units per call**: 15 calls a minute = 75 units.
  - So **~1,650-1,730 units/h per chat** streaming. Google's poll interval
    on the same chats: 2.0 s (100 viewers), 3.1 s, 4.8 s (busy) =
    9,000 / 5,800 / 3,750 units/h polling; the quiet-chat pacing
    (10 s cap) brings an empty chat's poll to ~1,800/h.
  - A chat on screen all day (+120/h viewer count): ~5.5 h on 10,000
    units, up from ~1.1-2.7 h.
  - Headers delay (call start → headers): median 0.6 s busy, 1.1 s at
    4k viewers, **10.3 s** in the quiet chat (held until the closing
    answer).
  - The 30 s keepalive ping never fires on a ~10 s call - it only matters
    for a call that stalls, so `too_many_pings` is moot.
  - Every call is a fresh TLS connection (`YouTubeLiveChatStreamer`):
    ~350 handshakes an hour per chat. Reusing one connection across calls
    would save the handshakes - not done (iOS takes suspended sockets).
- Quota is charged to **the project whose key/client makes the call** —
  per-user OAuth tokens do **not** give per-user quota. 500k users on one
  OBS Blade project is a non-starter without a mitigation:
  1. `streamList` (measured: ~1,700 units/h per chat - 2-5× cheaper than
     polling, not unlimited),
  2. **BYO API key** (power-user path — shipped in this build),
  3. server-side fan-out relay (backend decision — out of scope here),
  4. quota extension form (sized for server analytics, not per-user polling).
- Stream binding: `videos.list?part=liveStreamingDetails&id=…` →
  `liveStreamingDetails.activeLiveChatId` (1 unit). Entries are channels or
  pinned videos (`lib/utils/youtube_target.dart`); a channel's current
  video id comes from the quota-free `/live` page scrape
  (`YouTubeLiveResolver`, 2026-09-24), so binding stays one cheap call per
  stream — see [`chatterino-comparison.md`](chatterino-comparison.md).
- **Own channel ("You", signed in) - `liveBroadcasts.list`** (2026-11-30,
  C1; reference fetched that day): 1 unit, OAuth (`youtube` /
  `youtube.readonly` / `force-ssl`). Filters `broadcastStatus` / `id` /
  `mine` are exclusive ("specify exactly one"); the app sends
  `broadcastStatus=active&broadcastType=all&maxResults=50` (`mine` lists
  every broadcast ever, undocumented order, 50 a page max; Google's
  ListBroadcasts sample filters by status alone for the authorized
  channel). `broadcastType` defaults to `event` - `all` adds persistent
  ("Stream now"). `lifeCycleStatus`: `created`, `ready`, `testStarting`,
  `testing` (owner-only), `liveStarting`, `live`, `complete`, `revoked`;
  the app counts `live`, not ended, not private, newest
  `actualStartTime` of several. Broadcast id = video id;
  `snippet.liveChatId` is on the resource even with the chat off, so
  `videos.list`'s `activeLiveChatId` (+ viewer count) still binds the
  chat. Errors: 403 `liveStreamingNotEnabled` (the channel can't stream -
  every signed-in viewer who never streamed), 403
  `insufficientLivePermissions`; both held 10 min. Brand Account: the
  token is the channel picked at sign-in, so the list is that channel's;
  signed in as the personal account there is no "You" and no call.
  Waiting costs ~40 units/h on screen (90 s rechecks). Not verified with
  a live account (device check): the `active` filter's exact set, a
  persistent broadcast's status while streaming, the error bodies.

### Channel discovery (Add chat sheet, 2026-10-03)

- `search.list?type=channel&q=` works with an API key; 1 unit from the
  **separate 100-calls/day bucket** (quota table, updated 2026-09-15), so
  it never eats chat polling. Channel hits carry `id.channelId`, `title`,
  `liveBroadcastContent` (`live` / `upcoming` / `none` — documented for
  channels too), **no handle**. The picker debounces 700 ms, needs 3+
  chars and caches per query; `quotaExceeded` = the day's 100 are gone.
- `channels.list?part=snippet,statistics&id=a,b,…` (1 unit / 50 ids) adds
  `snippet.customUrl` (`@handle`) and `statistics.subscriberCount`
  (`hiddenSubscriberCount` → don't show it).
- `subscriptions.list?mine=true&order=alphabetical` (1 unit / 50, scope
  `youtube` covers it): `snippet.title` + `snippet.resourceId.channelId`.
  A Google account without a channel answers 404 `subscriberNotFound`.
- A channel can be stored as `@handle` or `UC…` id - different target
  keys. Picks carry the other form as an alias (a search hit's handle; a
  pasted channel's `channels.list?forHandle=@x` / `?id=` lookup, 1 unit,
  `@` accepted) so an already listed channel / the own channel is found
  either way (`youTubeEntryLabelFor`).
- Search answers are cached 10 min (LIVE chips must not go stale).
- LIVE + viewers on search hits and subscriptions (2026-10-04,
  `YouTubeLiveStatusService`): `liveBroadcastContent` is the search
  index's view (can lag, and subscriptions have none), so each listed
  channel's `/live` page is read (quota-free, 6 at a time) and the
  candidates go into one `videos.list?part=liveStreamingDetails` per 24
  (1 unit). Live = `actualStartTime` set and no `actualEndTime` (`/live`
  also points at a scheduled stream); `concurrentViewers` is a string and
  missing when the owner hides it (→ LIVE without a number). A failed
  read leaves the channel unknown (the search's own LIVE stays), nothing
  cached; answers are remembered 1 min. Subscriptions stay A-Z (any
  reorder moved channels away from where the user was scrolling); a
  progress line runs while checking, then a "Live now" filter lists the
  live ones by viewers. Rows are keyed by channel. Without an API key `videos.list` reads with the sign-in
  token; a `/live` read gives up after 8 s.
- Not verified with a live key on the maintainer machine (none there):
  shapes are from Google's reference; check on device.

## Feature parity vs the Twitch native engine

| Feature | YouTube | Verdict |
|---|---|---|
| Text timeline + history | `list` first page = recent history | ✅ parity |
| Send (with read-only lock strip pre-auth) | `insert` | ✅ parity |
| Delete / timeout / ban | `delete`, `liveChatBans` + in-stream echo | ✅ parity - timeouts from the shared presets (options → Timeout presets), capped at 24 h by the app: Google documents no limit for `banDurationSeconds` (default 300), 24 h is the longest sent so far; 200 units each |
| Super Chat | amount/currency/tier; tier→color fixed & derivable | ✅ |
| Super Sticker | amount/tier/stickerId/altText; **no image URL** (CSV mapping only) | ✅ alt-text rendering |
| Memberships / milestones / gifting | full detail incl. received-gift | ✅ |
| Polls | read (`pollEvent`, `activePollItem`) + create; tallies owner-only | ⚠️ partial |
| Badges | booleans only (`isChatOwner/Moderator/Sponsor/Verified`) — no artwork | ⚠️ icon-based badges |
| Tombstones / ban events | `tombstone` (content-free), `userBannedEvent` | ✅ |
| YouTube emojis (standard set + channel member emojis) | API sends only the `:code:` text; images come from the web chat page `/live_chat?v=` (quota-free, see § YouTube emojis) | ✅ 2026-10-04 (render + picker) |
| 7TV / BTTV | not exposed | ❌ cut |
| Pinned messages (mod pins) | not exposed (Innertube only) | ❌ cut |
| Super Chat ticker (the timed chips at the top) | not exposed as such; derivable from `superChatDetails.tier` + `publishedAt` | ⏸ parked - § Super Chat ticker, reactions, replies |
| Replies / reactions on a message (👍, 💬 on Super Chats) | no parent id, no reaction count, `insert` takes text or poll only | ❌ cut - "Mention @handle" instead (2026-11-30) |
| AutoMod queue / warn / unban requests / shield / chat modes | **no API surface at all** | ❌ cut (wave-3 Twitch features have no YouTube analog) |
| Multi-chat (multiple videos) | per-video `liveChatId` buffers | ✅ same store pattern |

## What we build (this wave) — **SHIPPED 2026-09-03**

Plan: [`archive/specs/2026-09-03-youtube-native-chat-plan.md`](archive/specs/2026-09-03-youtube-native-chat-plan.md).
All five items landed (see `changelog-agent.md` 2026-09-03 entry for commits):
spike tool (pending a real-key measurement run), core layer,
`YouTubeChatStore`, UI + setup sheet, gates. Remaining before any
default-on/app-owned-key rollout: run the spike on a busy chat and record
the streamList quota numbers here.

**Getting the GCP key is scripted** (2026-09-04): `tool/provisioning/`
`gcp-youtube` — `gcloud auth login`, then one command creates the project,
enables YouTube Data API v3, and writes a restricted API key (chmod 600).
Console-only remainder: OAuth consent screen + "TVs and Limited Input"
client (no Google API exists for those). Then run the spike per
`tool/youtube_spike/README.md`.

1. **Spike tool** (`tool/youtube_spike/`) — Dart CLI: takes API key + video
   id, runs `streamList` and/or REST polling against a busy chat, prints
   quota deltas measured from the GCP quota side + message counts/latency.
   Decides the default-read-path question.
2. **Core layer** (`lib/utils/youtube/`) — hand-rolled REST services
   (http-client-injectable, same idiom as `lib/utils/twitch/`): live chat
   list/insert/delete, bans, videos.list binding, Google OAuth **device
   flow** auth service (scope `youtube`), token refresh/revoke, persisted
   auth model (Hive, mirroring `lib/models/twitch_auth.dart`).
3. **`YouTubeChatStore`** — mirrors `TwitchChatStore` structure: auth state
   machine, adaptive poll loop honoring `pollingIntervalMillis` (generation-
   guarded), per-video buffers + switch, send, delete/timeout/ban with local
   reconcile + echo dedup, tombstones.
4. **UI** — engine gate extended (`nativeChatAvailableFor`), native branch of
   `stream_chat.dart` parameterized, `YouTubeChatMessageRow` (icon badges,
   Super Chat tiers, sticker alt text, poll rows, gift/milestone notices),
   account control + device-code dialog modeled on the Twitch ones, chat-bar
   dropdown over the stored YouTube video ids.
5. **Configuration UX** — Settings/native-setup sheet: WebView (default) vs
   Native; native read needs an API key (guided BYO-key entry; app-owned key
   slot as a constant for later once quota story is proven); sign-in
   (device flow) unlocks send/mod. WebView fallback untouched.

## Super Chat ticker, reactions, replies (2026-11-30)

Decided in Threadwell e9cb13a1 (Claude, Codex, Antigravity). Checked
against the live docs that day:

- `liveChatMessage` has no reply / parent / thread field, no reaction or
  like count, no pinned flag. `liveChatMessages.insert` takes only
  `textMessageEvent` and `pollEvent`. YouTube Help (answer 9178363):
  likes "appear in the live stream, but [are] not saved or kept".
- The ticker: `superChatDetails.tier` sets "the amount of time that the
  message is pinned [in] the ticker" - the duration itself is not in the
  API, and YouTube Help (7277005) doesn't list it; under $5 never shows
  in the ticker.
- `superChatEvents.list` (OAuth, the authorised channel's last 30 days,
  `messageType` = tier, `createdAt`) has **no video / liveChat id** and
  no guaranteed id parity with `liveChatMessage.id` - a billing ledger,
  not chat state (deleted Super Chats stay in it).
- **Shipped:** "Mention @handle" on YouTube rows (native + combined) -
  only when `authorDetails.displayName` already is an `@handle`. That
  the live payload carries handles there is **unverified on device**
  (fixtures use plain names; `chat_autocomplete.dart` assumed it since
  2026-09-24). If it doesn't, Mention never shows; the follow-up is a
  lazy, cached `channels.list` `snippet.customUrl` lookup on tap.
- **Parked - Super Chat ticker** in the native YouTube view: a retained
  list of tier ≥ 3 items per video buffer, kept apart from the 500-row
  buffer (a busy chat evicts a 1-hour pin in minutes), reconciled on
  tombstone / ban / filters; a chip opens the retained card (Mention /
  Copy / mod), no scroll-to-row; zero height when empty. Combined at
  most a `· 2 $` badge on the YouTube source chip. **Gate:** a live check
  that tier → duration is fixed, and a real need from mods of other
  channels (own channel: the Activity Feed's To thank queue already
  covers every tier).
- **Rejected:** `superChatEvents.list` catch-up (above), a ticker strip
  in combined chat (phone streaming mode has no room; To thank is the
  cross-platform answer), seeding from the web chat page (YouTube's
  developer policy prohibits scraping), reply chips from `@handle`
  guesses (false positives on ordinary mentions).

## Vapor / cut list — do not plan on these

- Innertube (unofficial internal API): no quota, full badge art/pins — but
  ToS-risky, schema-churny, no Dart client. Wrong foundation for 500k users.
- PubSubHubbub: push only for video uploads/metadata — **no chat push**.
- Pinned messages, AutoMod, warn, unban requests, shield mode, chat-mode
  setters, real badge artwork, custom/third-party emotes — no official API.
- Moderator enumeration for non-owners (`liveChatModerators.list` owner-only).
- Embedding an app-owned API key as the default read path before the
  streamList quota measurement exists.
- **Stream info (title, description, tags, category): built 2026-12-01
  on `videos.update`, not `liveBroadcasts.update`.** The latter (50 units) requires
  `snippet.scheduledStartTime`, and its error table says
  `invalidScheduledStartTime`: "must be in the future" - a live broadcast's
  start is in the past (why D1 left YouTube out on 2026-11-30). The video
  path has no such field: `liveBroadcasts.list?broadcastStatus=active`
  (1 unit, the current broadcast; its id is the video id) →
  `videos.list?part=snippet` (1 unit; the owner gets `tags`, `categoryId`,
  `defaultLanguage`, description) → `videos.update?part=snippet` (50
  units, the `youtube` scope we already hold) with the snippet read
  **again** right before the write and sent back whole, only `title`
  changed - Google's update_video sample does the same; YouTube deletes
  any mutable snippet field left out. Read-only fields in the body are
  ignored. `YouTubeStreamInfoBackend` (`stream_info_backend.dart`): title
  (100 chars, no `<` / `>`), **description** (F3: 5000 **UTF-8 bytes**,
  no `<` / `>`), **tags** (500 characters for the whole list: commas
  between items count, a tag with a space counts its two quotes -
  `Foo-Baz` 7, `Foo Baz` 9; no count or per-tag limit documented; the
  owner's snippet leaves `tags` out when there are none = no tags;
  clearing sends `tags: []` explicitly) and **category** (`categoryId`,
  required by `videos.update` - a pick from `videoCategories.list?part=
  snippet&regionCode=..&hl=..`, 1 unit, `snippet.assignable` only, once
  a sheet after the load; `regionCode` and `id` are exclusive filters,
  `hl` must be an `i18nLanguages` code, default `en_US`; a 400 / empty
  list falls back to US in English). Only the changed keys are replaced
  on the re-read snippet; one `videos.update` whatever changed (51
  units a save). The categories are YouTube's broad video categories,
  not the game. No markers. Picks any non-ended broadcast, private and
  `testing` included, `live` first, then newest start. **Unverified
  until a live stream:** the live page shows the new title right away;
  `snippet.defaultAudioLanguage` survives (the update doc doesn't list
  it as writable - it is sent back as read); categoryId change accepted
  mid-stream; `tags: []` clears; whether the tag budget counts bytes for
  non-Latin tags; `hl` values for zh / pt-BR devices. Scraping was not an option:
  the write still has to go through the API, and YouTube's developer
  policy forbids it.

## YouTube emojis (2026-10-04)

Captured from public live chats (`tool/youtube_emoji_harvest/`):

- YouTube's own emojis (`:yt:`, `:face-blue-smiling:`,
  `:medal-yellow-first-red:`, ...) are custom emojis of channel
  `UCkszU2WH9gy1mb0dV-11UJg`, usable by everyone. Channel member emojis
  are owned by the channel (`UC<channel>/<id>`) with several codes each
  (`:_addiOmg:`, `:addiOmg:`, `:_omg:`, `:omg:`).
- The Data API's `textMessageDetails.messageText` carries only the code
  (seen in our native chat: "Thanks Remy :medal-yellow-first-red:").
- The web chat page's `ytInitialData` message runs hold
  `{emojiId, shortcuts, image.thumbnails (yt3.ggpht.com ...=w48-h48-c-k-nd),
  isCustomEmoji: true}`; unicode emoji have no `isCustomEmoji` (Noto
  images; the text already has the character). ggpht scales via
  `=w<n>-h<n>`.
- No public, complete list exists (Emojipedia lists an old 27-item set);
  the anonymous page carries only the emojis of its recent messages - a
  page saved while signed in carries the full picker.
- App: bundled set + learned on chat attach / unknown code (max every
  2 min per stream, ~250 KB, no quota), kept on device
  (`YouTubeEmojiStore`, box `youtube-emojis`).
- **Unverified:** that `liveChatMessages.insert` with `:code:` shows the
  emoji (typing the code on the web does) - device check.

## Sources

- [LiveChatMessages: list](https://developers.google.com/youtube/v3/live/docs/liveChatMessages/list)
- [LiveBroadcasts: list](https://developers.google.com/youtube/v3/live/docs/liveBroadcasts/list) · [liveBroadcast resource](https://developers.google.com/youtube/v3/live/docs/liveBroadcasts)
- [LiveChatMessages: streamList](https://developers.google.com/youtube/v3/live/docs/liveChatMessages/streamList)
- [Streaming Live Chat guide](https://developers.google.com/youtube/v3/live/streaming-live-chat)
- [liveChatMessage resource](https://developers.google.com/youtube/v3/live/docs/liveChatMessages)
- [LiveChatMessages: insert](https://developers.google.com/youtube/v3/live/docs/liveChatMessages/insert) · [delete](https://developers.google.com/youtube/v3/live/docs/liveChatMessages/delete)
- [LiveChatBans: insert](https://developers.google.com/youtube/v3/live/docs/liveChatBans/insert) · [LiveChatModerators: list](https://developers.google.com/youtube/v3/live/docs/liveChatModerators/list)
- [OAuth scopes (devices guide)](https://developers.google.com/youtube/v3/guides/auth/devices) · [Limited-input device flow](https://developers.google.com/identity/protocols/oauth2/limited-input-device) · [App verification](https://support.google.com/cloud/answer/10311615)
- [Quota costs](https://developers.google.com/youtube/v3/determine_quota_cost) · [Audit & quota extension](https://developers.google.com/youtube/v3/guides/quota_and_compliance_audits)
- [Live API revision history](https://developers.google.com/youtube/v3/live/revision_history)
- Community quota measurements: [SO liveChatMessages.list cost](https://stackoverflow.com/questions/67232262/how-much-quota-cost-does-the-livechatmessages-list-method-incur), [willusher.io](https://www.willusher.io/general/2020/11/13/vis2020-streaming-infrastructure/)

## Shipped state (from AGENTS.md)

Moved from `AGENTS.md` (2026-10 docs restructure).

A native engine ships next to the WebView embed
(`nativeChatAvailableFor` covers `ChatType.YouTube`).
Chat reads (`YouTubeStreamPolicy`; the own-channel activity poller
polls every 30 s - cheaper) stream `liveChatMessages.streamList` (gRPC; falls back to polling
`liveChatMessages.list`, paced slower in a quiet chat - see the
[quota spec](superpowers/specs/2026-10-19-youtube-chat-quota-design.md))
with a **user-supplied API key**
(Settings → YouTube setup sheet — quota is per-GCP-project, so no app-owned
default key until the `streamList` spike says otherwise); writes/mod
(delete/timeout/ban) ride Google OAuth **device flow** (BYO OAuth client
id/secret in the setup sheet's advanced section). `YouTubeChatStore`
mirrors `TwitchChatStore` (per-video buffers, tombstone/ban reconcile, echo
dedup). No badge artwork/pins/AutoMod/emotes — the API doesn't expose
them. Entries are a **channel** (`@handle` / `UC…` / channel URL —
`parseYouTubeTarget` in `lib/utils/youtube_target.dart`) or a pinned
video; channel entries resolve their current stream via
`YouTubeLiveResolver` (quota-free `/live` page scrape → 1-unit
`videos.list`; the signed-in "You" entry uses `liveBroadcasts.list`
instead, 1 unit a check) and **auto-roll over** to the next stream
(`kYouTubeLiveRecheckSchedule`); the WebView follows via
`YouTubeWebLiveTracker`. The entry name is optional — left empty, it's
the channel's display name (`YouTubeEntryNamer`, never an `@handle`). Signed in, the account's **own channel**
leads the native list marked "You" (`YouTubeChatStore.ownChannel`,
reserved label `kYouTubeOwnChannelLabel`, id from `YouTubeAuth.channelId`;
native-only, not in `YouTubeUsernames`).
Design: `docs/chatterino-comparison.md` § YouTube. Spike tool: `tool/youtube_spike/` measures the gRPC `streamList`
quota question before any default-on rollout.
