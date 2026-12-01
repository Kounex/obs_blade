# Chat journey checklist

Walk this before reporting a chat change as done - new feature or a fix
to an existing one (`feature-work` skill). Every row is a place where a
change has broken something before. Code review reads code against its
intent; this list is how the *assumptions* get checked. Add a row
whenever a review, a dogfood round or a user finds a new kind of miss.

For each row: what does the user see, what does a tap do, and is that
still right? Answer from the code, a test and a widget shot
(`tool/widget_shots/`), not from memory.

## Journeys (who goes through this)

Write the 3-6 real user setups for the change first, then walk each
through the sections below. Examples:

- Solo Twitch streamer, phone in streaming mode, signed in
- YouTube streamer whose channel is a **Brand Account**
- Viewer / mod who never streams, reads a friend's chats (no own channel)
- Multi-platform on an iPad: combined chat + activity side by side
- Someone who only pasted a YouTube API key (read-only)
- Free user (no Pro) - WebView chat only

## Account states, per platform

Every state must give a correct status, a working next step and no dead
end (a button that only reopens the same failure).

| Platform | States to walk |
|---|---|
| Twitch | signed out · signed in · token from before a scope upgrade (missing scopes → "sign in again" notice) · token expired / revoked · viewing own channel vs another · mod vs not |
| YouTube | no API key · **API key only (read-only)** · key + OAuth client, not signed in · signed in with a channel · **signed in without a channel** (personal account picked for a Brand Account channel - `channels.list?mine=true` has no `items`; read-only everywhere, "Switch account") · "Testing" OAuth app: refresh token dies after 7 days - **also while the app stays open** (the next write ends the session) · quota exhausted (restarts after midnight PT) vs polled too soon (`rateLimitExceeded` - back off, not quota) · own-channel lookup failed (retries on next launch) · **signed in, channel can't stream** (`liveBroadcasts.list` 403 `liveStreamingNotEnabled` - the "You" entry says "can't go live yet", asks again every 10 min, logs once) |
| Kick | anonymous (reads need no account) · signed in · no channel picked · channel not found · build without the app client (bring-your-own setup) |
| Pro | not Pro · Pro · Pro lapsed while a native engine runs |

Status words mean one thing everywhere: "LIVE" / live green = on air.
"Offline" for YouTube / Kick is the **chat** (not live, no channel), not
the account - Twitch is the only engine where offline means signed out
(`NativeChatWindow.offlineNote`).

## Channels

| Case | Check |
|---|---|
| Own channel ("You") | appears only with a known channel; named by its title |
| Channel-id-only entries | **a bare `UC…` id is never shown as a name** (empty state, header, pickers, combined builder search) |
| Handle ≠ display name | the label the user gave / the channel title wins over the handle |
| Live / offline / between streams | empty-state copy names the channel; auto-rollover to the next stream |
| Channel entry vs pinned video | video entries don't roll over; copy says "video" |
| Multi-chat switch | per-channel history; selection persisted; switching back restores |
| Combined chat | the change behaves the same inside the combined timeline and its pickers / builder |
| Own channel in a combo / picker | resolves to the "You" entry (activity feed, owner-only tools), never a plain copy in the platform's list |
| Adding a channel | from every entry point (empty state, "can't be found", channel menu) the chat then shows the added channel |
| User card actions | highlight / ignore (and the platform's mod actions) on the card of **every** platform, never on your own card; the name written is the one that platform's rows match (Twitch login, YouTube display name, Kick username) |
| Own sent message | shows our name + badges at once and after the platform's echo (YouTube's insert answer has no authorDetails - the instant copy is filled in, the poll copy replaces it), in the platform chat **and** combined chat |
| Emotes / emojis per platform | Twitch / Kick / YouTube rows draw them (YouTube: `:codes:` from the emoji catalog, unknown ones stay text until learned), the emote button is in every writable input incl. combined chat's targets, TTS treats them as emotes |
| Add chat sheets (Twitch / YouTube / Kick) | every state: empty (signed out / in), typing < 3 chars, results (LIVE + viewers - YouTube checks each hit / subscription with visible progress, subscriptions stay A-Z with a Live now filter; a hidden count = LIVE alone; a failed check = no claim, already-listed checked off, own channel), no hits, failure (the typed handle / slug still offered), link pasted, dead session (signs out, no endless Retry), pick mode for the combo builder (nothing saved) |

## Entry points (same state → same answer everywhere)

| Surface | Check |
|---|---|
| Chat bar layout (native) | the channel dropdown fills the row next to shield / options / sign-in pill on phone, 320 pt and tablet; long names + LIVE chips in the open menu; signed out without a dropdown the controls sit right; WebView keeps its columns |
| Chat bar account control | signed out: the sign-in / setup pill; signed in: **no account chip** - the account and its sign-out live in the chat header (sheet / Twitch self card), the right side is the mod shield + options on every platform, at phone width too |
| Header sheet / self card | signed in on the selected platform: **Sign out in every chat state** (live, connecting, failed, offline) and on every viewed channel; signed in + chat offline never says "connect your account" |
| Header status row → sheet | what "offline" means for this platform; actions match the state (no "Connect" while signed in) |
| Native chat options sheet | one sheet for every platform: Search chat, "All chats" (Appearance, Highlights, Mute words, Session history, Timeout presets, TTS - shared settings), then the platform's own section (Twitch: Emotes, Badges, Event messages, Chat history; Kick: Emotes, Badges, Event messages; YouTube: Chat setup); combined: platform tabs for the combo + search over the merged timeline. Account rows live in the chat header, not here |
| Sheet pages (back chevron) | every page of a sheet - options pages, Search, channel mod presets / Announce, Timeout / Warn - opens as its own sheet in the old one's place (both slide), back reopens where it came from (combined: same platform tab), an action / dismiss ends the run, the selected message stays marked until the last sheet closes |
| Third-party emotes | combined chat: every platform's channel emotes render (7TV / BTTV / FFZ), not just globals; a failed refetch keeps the last catalog; signing out of one platform leaves the others' emotes |
| Scrolled up in a busy chat | at the cap (500), reading an old message: it stays where it is while rows arrive below (nothing dropped above), the pill counts; back at the bottom the buffer trims to 500; past ~2,000 the list stops taking rows - every platform + combined |
| Rows at the buffer cap | with the buffer full, every arrival evicts the oldest row: an already-visible notice (sub / announcement) must NOT replay its entrance fade, a tombstone must not re-fade - only the genuinely new row animates (rows need stable keys + `findItemIndexCallback`; keys alone don't relocate children in a builder sliver) |
| User cards | long history: only the messages below LIVE scroll (name, facts, lists, LIVE pinned; self card: account footer pinned below); phone in landscape: all scrolls together (a history of ≤ 50 rows joins the shared scroll; a longer one stays lazy in the pinned layout); history rows show a timestamp on **every** platform (Twitch / YouTube / Kick), even with the timeline timestamps setting off; retention past the 500-row buffer: the card merges the session history (older rows behind the live ones, feed-time tombstone snapshot on history rows), shows the first 50 + a "Show X older messages" button (screen reader: "… from \<name\>"), one-way, reset on reopen; a chatter fully evicted from the buffer still has their history on the card |
| Session history erasure | `/clear` (Twitch / Kick) **keeps** the retained rows - the app's /clear UX is content-visible tombstones (cleared rows stay visible, dimmed, with the marker), so history mirrors it, and rows evicted after a /clear land in history with that tombstone snapshot; erasure is only sign-out / auth death (Twitch / YouTube - **Kick sign-out keeps them**, its buffers survive for anonymous reads), a channel leaving the user's list, and app restart; a YouTube rollover keeps the entry's rows (keyed by the entry label, not the video id); deleting a single message after it was evicted does NOT retro-update its history snapshot |
| Session history cap (Session history page) | options → "All chats" → Session history: slider 10k-200k in 10k steps, **default 50k** (persisted `ChatHistoryCap` setting), memory estimate row (1.25 KB/message → MB, green ≤ 75 MB / amber ≤ 150 MB / red above) tracks the slider; changes apply live - lowering trims the retained history (oldest first) immediately, raising just un-gates growth; a running session's cap change needs no restart, user cards see the trimmed/enlarged history accordingly |
| Timeout presets (options → All chats) | one list for every mod sheet (Twitch, Kick, YouTube, combined); unset = the built-in eight; each platform hides what its API can't take, never rounds (Kick: whole minutes ≤ 1 week; YouTube: ≤ 24 h, the app's cap); a sheet with nothing left says why + where to change them; editor rows and the add preview name where a duration won't show; the last preset can't be removed; Reset deletes the key |
| Scope-bundle rows (Twitch stream tools: Shoutout, later stream info / raid / polls / chatters) | a token from before the bundle still signs in, reads and sends; only the new row changes - to "Sign in again for …", which starts the device flow; the bundle is never part of `isSignedIn` / write / mod gates. Shoutout: broadcaster and mods in the room only, never on your own or the room broadcaster's message / card; in flight the row spins and the sheet's other actions wait; Twitch's 400 / 403 / 429 each worded (not live, not a mod any more, 2 min / 60 min cooldown) |
| Stream info sheet (options → platform section, channel mod panel on the own channel) | always the **own** channel whichever chat is on screen; one tab per own Twitch / Kick / YouTube source in Combined (YouTube: the current broadcast, "not live" otherwise); a token without the bundle: Twitch reads read-only + "Sign in again for stream info", Kick explains (no read without `channel:read`); a grant the platform **left the scope out of** (asked for, not granted - `KickAuth.requestedScopes`) is explained, not a "Sign in again" loop; a sign-in landing with the sheet open reloads it; Save only sends what changed (title, category, description, tags, content labels, branded - one request; YouTube: one `videos.update` with only those keys replaced on the re-read snippet), spins + locks every field while out, keeps the drafts on a refusal and edits made while it was out; a tag typed but not added goes along with Save (or stops it with the reason); labels the platform sets itself (Twitch `MatureGame`) are shown, never sent; the marker says before the tap what it will do (not live / OBS recording) and reports Twitch and OBS on their own lines |
| Raid (stream info sheet, Twitch tab) | only while the own channel is live (offline / unknown: the reason + Check again, no dead end); the own channel never a target; a raid's countdown + Cancel survive closing the sheet (Helix can't list a pending raid - the state can't live in the sheet); a 409 shows the waiting raid with Cancel, a cancel 404 is a normal end; Twitch's 200 is only a request - the countdown or `channel.raid` ends it, and no event isn't a failure ("only for raids that it alerts the target channel about"); a start that timed out is never retried blind; the copy says the stream keeps running - nothing stops OBS |
| Polls / predictions (channel mod sheet on the own Twitch channel, banner over the own Twitch timeline) | broadcaster only - never on another channel's sheet or chat; a token without the bundle: "Sign in again for polls" (chat untouched); not Affiliate / Partner: the explanation and **no form** (`broadcaster_type` read once per session; Create Poll's 403 flips it too); the form checks Twitch's limits as typed (counter, a line per problem, Start says what's missing); a running one started elsewhere (twitch.tv, a bot, before an app restart) shows - a `GET` at session start, on every EventSub reconnect and once past the deadline without an end event; snapshots merge by id (never back from ended, never fewer votes - a create answer or `begin` after a `progress` keeps the counts); a LOCKED prediction stays current until resolved / cancelled (it blocks a new one, survives a restart through the read; "pick the winner", each pick confirms the payout); a result shows only for one seen running this session, the second `channel.poll.end` (archived) neither replaces nor re-shows a dismissed result; "already running" / "must be ACTIVE" re-read instead of an error loop; the banner sits above the pins in Twitch and Combined at phone, 320 pt and tablet |
| Mentions & highlights (@ tile in the chat bar) | lists only what a timeline washes and shows (own messages, ignored users and hidden mute words out), across every buffered room - not only the selected one; a switch away and back changes neither list nor badge, a cap eviction / channel removal / sign-out / Kick `/clear` drops the row; the badge counts live arrivals only (no backfill, no re-match after a settings change); rows from another room take that room's facts (`ChatRowContext.forPlatform(..., channel:)`: Kick owner id, no mod sheet - mod actions act on the selected room); tap lands in that room and scrolls there - Twitch's own channel is `selectChannel(null)`, leaving Combined waits for the restore (`leaveFor`) or the restore switches the room back after the tap; empty states for highlighting off (link), signed out everywhere, nothing yet; the bar at 320 pt: the channel dropdown stays readable (>= 160 pt) and the @ folds into the options (count on the tile, a row in the sheet) - same rule on every platform and Combined; a signed-out pill keeps its full text; a tap never writes the saved engine (Combined on WebView asks first) |
| Setup sheets | full setup vs the sign-in-only part; steps match today's third-party console |
| Empty-state CTA | the next step for the actual missing piece |
| Combined sources sheet / builder | per-source state and fixes - every fix button does what it says ("Sign in" opens a sign-in) in "My chats" **and** saved combos |
| Activity feed | status banner lines per platform state (incl. API key only, live on a platform that isn't set up), Pro upsell, relay switch; collected with the chat on another platform / another channel / the WebView engine |
| Streaming mode + Chat tab + dashboard pane | same behavior in all three hosts |
| Phone vs tablet | side-by-side layouts, sheet heights |

## Shared components

A widget written for one platform carries that platform's assumptions.
When a change touches a shared one (`NativeChatWindow`, user card,
mod sheets, input / read-only strip, pickers, LIVE chips), walk it for
**every** platform that uses it, not just the one in the request.

Lists that fill in after they show (live checks, lookups): say it's
running (progress, not a silent wait), and never reorder rows the user
may be scrolling or pressing - fill in place, offer a filter / sort
instead (2026-10-04: live subscriptions jumped to the top mid-scroll).

Buttons that close their sheet / dialog after async work: either close
first and let the work finish in the background (the work's own status
shows it), or show a busy state and ignore taps until it's done - never
a silent `await` before `pop()`. A popping route ignores taps by itself;
one still waiting doesn't (2026-10-20: combined chat Save waited for
the chats to connect - tapped again, it saved the combo twice and
popped twice, to a black screen).

Anything that writes into the shared chat input (Reply, Mention, emote
picker, autocomplete): combined chat has **one** text field for every
target. Changing the target with text in it either sends that text to
the wrong platform or loses it - ask first (Cancel keeps text, target
and reply), and never clear text the user typed after a send started
(2026-11-30: YouTube Mention; `NativeChatInput` only clears what it
sent).

Names in mentions / labels: a YouTube `@handle` is only what the payload
already carries as one. Never prefix a plain display name (`@Big
Spender` tags `@Big`). Rows that carry names (`Mention @…`, `Ignore @…`)
must fit 30-char handles on a 320 pt phone.

Lists over data that can reach six figures (the session history keeps up
to 200,000 rows): query through the store (`ChatHistoryStore.search`),
page the results, scan in slices that yield a frame, never materialise
every match or hold an iterator across an await. Results stay open while
the buffers move: a row evicted, erased or purged meanwhile must still
draw right (its history entry, not the forgotten live state), and a row
must not be found twice (2026-12-01: E3 search). A dimmed / restyled copy
of a span keeps all of it - a link's `WidgetSpan` without its baseline
failed to build every deleted message with a link (2026-12-01).

Every removal (delete, purge, `/clear`) reaches every copy of the
message: the live buffer, the session history (the event may name only
the message id - find it there too) and open search results. A copy that
stays readable is a removed message that isn't removed (2026-12-01: E3
follow-up - Kick / YouTube single deletes and Kick `/clear` missed the
history and open results).

Rows without an author (YouTube `chatEnded`, platform notices): no mod
sheet, no Ban / Timeout - there is no one to act on (2026-11-30).

A message row drawn outside its platform's timeline (search, combined
chat, a cross-platform list) gets the same room facts the timeline gives
it: pass the platform's `ChatRowContext` as `room`, built inside the
`Observer` that renders the rows - not single parameters by hand.
(The rows have no other way to get these facts since 2026-11-30.)
Hand-picked parameters drift per surface (2026-11-30: search rows
missed Kick's broadcaster id - channel 7TV emotes as text - every
platform's self names, Twitch mention colors, and Twitch live deletes,
whose only trigger is `lifecycleVersion`; combined Twitch notices had
no mention colors; the Kick user card no channel emotes).

## Copy

- Names, never ids (`UC…`, numeric user ids, slugs where a title exists).
- An error says what to do next, in the user's terms.
- Instructions for third-party consoles (Google Cloud, Kick developer
  settings, Twitch) are checked against the **current official docs**
  when written - consoles move (Google's consent screen is "Google Auth
  Platform" now) - with a deep link where one is stable.
- A value the user is told to register (redirect URL, callback) is the
  one the code sends **in that build**, and the page it lands on matches
  what the copy says happens there (2026-11-30: the Kick bring-your-own
  setup showed the exchange host's callback, the browser landed on its
  "did not approve" page while the sheet said "it won't load").

## Network-facing code

- Fakes answer like the real service, starting from the awkward cases:
  missing keys (not empty lists), no channel, error bodies, 401 / 403 /
  429. Capture a real answer (ids changed) when in doubt; a fake that
  agrees with the code proves nothing.
- Numeric model fields: check the discovery doc's wire type, not the
  prose docs - a Google `uint64` is a JSON **string** on the wire
  (`banDurationSeconds`, `concurrentViewers`, `amountMicros`, poll
  `tally`), a cast `as num` kills the poll on the first real event
  (2026-10-05: YouTube chat Failed after a timeout in the read chat).
  Parse both forms.
- A field the answer didn't send (missing key, `null`, Kick's `stream`
  object missing) is **unknown**, not empty: an editable list that
  started from "unknown" says so before a save replaces it, and a
  set of switches (Twitch content labels) isn't shown - saving "all
  off" over labels nobody saw would remove them. Value fields compare by
  value (`listEquals` / `setEquals`), not identity (2026-12-01, F2).
  The other way round: in a resource read **whole** for the owner
  (YouTube's video snippet) a missing key is the empty value - YouTube
  leaves `tags` out when there are none (F3).
- A limit is counted the way the reference counts it, not as
  `String.length`: YouTube's description is 5000 UTF-8 **bytes**, its
  tags 500 characters for the list with commas and the quotes around a
  spaced tag included; show the count in that unit ("N / 5000 bytes",
  "N characters left") (2026-12-01, F3).
- Failures go through `GeneralHelper.logFailure` (Settings → Logs,
  redacted, rate-limited) - never console-only. A dogfood bug must be
  diagnosable from the user's log export. That includes what a call
  costs: YouTube calls go through `YouTubeQuotaMeter` (a new endpoint
  gets its cost in its table), and a switch to a costlier read path
  (stream → poll) is a log line.
- Every socket has a deadline from the moment it opens: dart:io's
  `WebSocket.connect` has no timeout, and a dead socket rarely errors.
  Arm a watchdog at open (handshake / welcome), reset it on every frame,
  ping so a quiet chat still gets frames (2026-10-20: Kick stuck in
  "Reconnecting..." with an empty log).
- An unofficial constant (a scraped key, an undocumented host) needs a
  way to notice it died - log the server's refusal (a protocol error
  frame, a close code), not only transport errors - and ideally a way to
  fetch it at runtime the way the platform's own client does (2026-10-20:
  Kick moved its Pusher app; 4.1.0's compiled-in key got 4001 and the
  chat retried silently for good).
- A failure must not fail the requests beside it: renewing / closing a
  shared HTTP client cancels connections still being set up (2026-10-20:
  one Kick failure logged four "Connection attempt cancelled").
- A list a sheet loads with the session token (subscriptions, live
  listing) ends a dead session like a write does - otherwise its Retry
  is a dead end.
- Quota per hour of a chat on screen: count every call the read loop
  makes in an hour (YouTube: 5 units per `list` poll **or** per
  `streamList` call, 1 per `videos.list`) against the 10,000 a day; an
  IRL streamer runs the chat for hours. A server stream never writes:
  check it notices a dead socket (keepalive) and is closed when the loop
  is superseded (2026-10-19: polling at Google's interval ate the quota
  in ~2 h). Measure how often the server ends a stream call before
  assuming it's cheaper than the poll it replaces (YouTube: every
  ~10 s), and pace reads across transports - a stream call within a
  poll's interval is refused (`PERMISSION_DENIED`).
- An error answer that describes a normal state (YouTube's
  `liveStreamingNotEnabled` for every signed-in viewer who never
  streamed) is a status, not a failure loop: worded for the user, asked
  again rarely (each check costs quota), logged once (2026-11-30: C1).
- Throttle answers are not quota: map each error `reason` per method
  from the platform's errors table. A stop that promises to resume
  ("after the daily reset") must resume on its own (timer + app resume).
- Creating a platform store starts its chat (YouTube polls on the user's
  API quota, Kick opens a socket). Nothing may read a store that isn't on
  screen - watch computeds / reactions created at app start
  (`lazySingletonCreated` before `GetIt.instance<…>()`).
- "Listening" state (activity coverage, connection flags) must not
  survive what the app can't see: a kill (close at the last heartbeat)
  and an iOS suspension (timers stop, sockets die) - check what the
  user is told after both.
- App resume: a socket-based chat (Twitch, Kick) reconnects a dead /
  backing-off socket immediately and re-fetches the background window
  merged into the buffer (sorted, deduped, TTS-silent); when the
  history window didn't reach the pre-suspend tail, a "Some messages
  while away are missing" divider marks the gap instead of silently
  pretending completeness. Poll-based chat (YouTube) is zero-loss by
  cursor.
- A socket that reconnects **mid-session** (watchdog, backoff - not only
  after a resume) catches up the window it missed the same way: Kick and
  Twitch replay nothing, a quiet socket death loses up to its watchdog's
  window of rows (2026-10-20: Kick "stalled - no frame within 60 s",
  rows gone without a divider).
- A transient failure shown while the chat retries is worded for the
  user; the raw exception (`ClientException: … uri=…`) goes to the log
  only (2026-10-20: the YouTube live lookup showed it as the status).
- An answer that comes back after an await belongs to the channel /
  session it was asked for: capture channel, user and a request
  generation before the await and drop a stale answer - a channel
  switch, a newer fetch, a local change (unpin) or a sign-out + new
  sign-in can land meanwhile (2026-11-30: Twitch showed A's pin in B; a
  late YouTube `invalid_grant` from an old session could sign out the
  new one). Token refresh: one in flight per session, never shared
  across sessions.
- A socket event names its room (`broadcaster_user_id`): check it
  against the room on screen before touching any state. A switch selects
  the new room before the old subscriptions are gone, and an own-channel
  subscription keeps delivering while another channel is viewed
  (2026-12-01: an old channel's /clear marked the new one's history
  deleted; own-channel bans hit a friend's chat).
- Text a field parses (search operators): iOS Smart Punctuation types
  “ ” and CJK keyboards a full-width space - turn smart quotes off on
  that field and accept both anyway (2026-12-01: quoted searches found
  nothing on iPhone).
- One-off reads outside a store (user cards, pickers) get their token
  from the store's refresh path, never the raw stored token (it 401s
  after expiry), and log their failures - no bare `catch (_)` (2026-11-30:
  Twitch user card).
- Hive `put` / `delete` return futures that can reject after the
  in-memory update: await or observe them; a sync `try` around an
  unawaited write catches nothing (2026-11-30: combined chat settings).
- Live smoke for new endpoints: a throwaway `flutter test` file; the
  Kick / Cloudflare user-agent notes are in the handoff § Chat
  conventions.

## Device check (before any store test build)

End the report with a short tap list for the user's dogfood install:
the journeys and states the change touches, including once from a fresh
state (signed out, nothing configured). Store test builds
(`release-beta`) only after the user's on-device OK.

## Release

- No secret in a build: `release preflight` refuses `*SECRET*` defines;
  app-owned secrets live on the exchange host only.
