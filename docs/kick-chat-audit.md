# Kick chat audit (2026-09-22)

Fourth chat platform next to Twitch / YouTube / Owncast: WebView embed (free)
+ native engine (Pro). Everything below was **probed live** against kick.com
on 2026-09-22 unless marked otherwise. Research sources: Kick help center,
[docs.kick.com](https://docs.kick.com) + swagger, KickDevDocs repo,
[Digital39999's Pusher event-types gist](https://gist.github.com/Digital39999/ffe7df2bfc08797c2ba19d42e8f739a0),
chatterino7 Kick fork.

## WebView embed (free tier)

- URL: `https://kick.com/popout/{channel}/chat` — **documented by Kick
  themselves** for OBS chat docks (help.kick.com article 7978574). Verified:
  HTTP 200, no `X-Frame-Options` / `frame-ancestors`, dark-only UI (fits the
  app), read works logged out.
- Ask: channel slug or any kick.com link — `extractKickChannelSlug`
  (`lib/utils/kick_channel_slug.dart`) normalizes channel pages and the
  popout-chat link.
- No embed param, no consent-wall history known (unlike YouTube); the
  generic consent-wall hint added for YouTube (`stream_chat.dart`
  `_syncWebAuthWall`) is host-scoped to Google, so Kick doesn't false-trigger
  it.

## Native read (Pro) — Pusher websocket, no auth

Kick's chat fan-out runs on hosted Pusher (unofficial but ubiquitous —
Chatterino forks, bots, overlays all ride it; tolerated ecosystem):

- Socket: `wss://ws-{cluster}.pusher.com/app/{app_key}` (protocol 7).
  **Since 2026-10-20 the app is asked per channel**, as kick.com's own
  page does: `POST web.kick.com/api/v1/realtime/channels/{channelId}/chat/connection`
  (no auth; body `{client:{id,type:"web"}, capabilities:{accepted_providers:[{provider:"pusher"}]}}`)
  → `data.connections[]` `{provider:"pusher", credentials:{app_key, cluster}}`
  (`KickRealtimeConfigService`). That day Kick moved the chat from
  `32cbd69e4b950bf97679` (stable 2023→2026; now `pusher:error` 4001 "App
  key ... not in this cluster") to `34bf7a0ff419a2a775b9` / `us2` - the
  compiled-in fallback. Offered Pusher **and** Centrifugo, Kick picks
  Centrifugo (`wss://realtime.us-west-2.platform.kick.com/connection/websocket`,
  token from `/v1/realtime/auth/connection`) - Kick's web client prefers
  it; Pusher-only clients still get the Pusher app (probed live on the new
  key: `chatrooms.{id}.v2`, same event names, 187 `ChatMessageEvent` in
  15 s on the top channel). A 4000-4099 refusal makes the next socket ask
  again.
- Subscribe `chatrooms.{chatroom_id}.v2`; ping every 30s
  (`activity_timeout: 120`).
- Slug → ids: `GET /api/v2/channels/{slug}` (no auth) — returns chatroom id,
  chat modes (slow/followers/subscribers/emotes + intervals), subscriber
  badge artwork, livestream + viewer count.
- Backfill: `GET /api/v2/channels/{channel_id}/messages` (recent buffer).
- Live `ChatMessageEvent` payload captured verbatim: sender identity with
  **name color**, legacy `badges[]` (type/text/count: broadcaster, moderator,
  subscriber+months, sub_gifter, vip, og, founder, staff, verified) AND
  `badges_v2[]` with direct artwork URLs (`ext.cdn.kick.com/chat/badges/…`),
  reply metadata (`type:"reply"` + `original_sender`/`original_message`).
- Emotes: inline `[emote:{id}:{name}]` tokens →
  `https://files.kick.com/emotes/{id}/fullsize` (verified 200).
- Lifecycle events: `MessageDeletedEvent`, `UserBannedEvent`
  (`expires_at` null = perma, set = timeout), `UserUnbannedEvent`,
  `ChatroomClearEvent`, `ChatroomUpdatedEvent` (mode changes live),
  `PinnedMessageCreated/DeletedEvent`, `PollUpdate/DeleteEvent`,
  `StreamHostEvent`, `SubscriptionEvent`, `GiftedSubscriptionsEvent`.

## Native write / mod (Pro) — official API, BYO OAuth app

`https://api.kick.com/public/v1` (swagger: `/swagger/doc.yaml`):

| Action | Endpoint | Scope |
|---|---|---|
| Send message (as user, incl. replies) | `POST /chat` (`type:"user"`, `broadcaster_user_id`, `reply_to_message_id?`) | `chat:write` |
| Delete message | `DELETE /chat/{message_id}` | `moderation:chat_message:manage` |
| Timeout (1–10080 min; shared presets that aren't whole minutes or exceed a week are hidden on Kick) / ban | `POST /moderation/bans` (`duration?`) | `moderation:ban` |
| Unban / remove timeout | `DELETE /moderation/bans` | `moderation:ban` |
| Own channel's title / category / live / tags (stream info sheet) | `GET /channels` (no params = token's channel); tags at `stream.custom_tags` - whether an offline channel's `stream` is there isn't documented (missing = unknown) | `channel:read` |
| Set title / category / tags | `PATCH /channels` (`stream_title` minLength 1, `category_id` >= 1 - can't be removed, `custom_tags` <= 10 strings, no per-tag rule documented; whether `[]` clears them isn't documented), **204** | `channel:write` |
| Category search | `GET /categories?q=` (deprecated 2026-01-15, "removed in due time"); successor `GET /public/v2/categories?name=` (3-100 chars, partial match undocumented) | any token |

**Stream tools bundle (2026-11-30, D1):** `kKickStreamToolsScopes` =
`channel:read` + `channel:write`, **requested on demand from the stream
info sheet**: the everyday sign-in asks for `kKickChatScopes` only
(unchanged - `isSignedIn` requires exactly it); the sheet's "Allow stream
tools" opens the setup sheet in a stream tools mode whose authorize URL
asks for both bundles (`beginLogin(streamTools: true)`). That sign-in runs
next to the stored session: `authState` stays signed in, its own state is
`streamToolsUpgrade` / `streamToolsUpgradeError`; a refusal, a failed
exchange or a grant without the chat scopes keeps the old session; a
grant with the chat scopes replaces it (the old access token is revoked,
the channel selection stays). The exchange host
(`tool/kick_auth_proxy/proxy.py`) never sees the scope list: the browser
sends it to `id.kick.com`, the host only adds the secret to the code
exchange and returns Kick's token JSON verbatim (`scope` included). The
session stores what it asked for (`KickAuth.requestedScopes`, HiveField
8): asked-but-missing reads as "Kick left it out"
(`streamInfoScopesNotGranted`), not as a sign-in that never asked.
**Unverified** (docs say nothing): whether a Kick app must have the
scopes enabled in its registration, and whether the authorize page then
refuses (`invalid_scope`) or silently grants less - either way only the
stream tools sign-in is affected. Not live-probed: the GET / PATCH /
categories answers (device check).

**Auth reality:** OAuth 2.1 auth-code + PKCE (S256 mandatory) at
`id.kick.com`. **No device flow** (probed: `/oauth/device/code` → 404) — so
no Twitch-style scan-a-code login. Any user can register an app
(2FA → kick.com/settings/developer), so the **BYO client id/secret**
pattern from the YouTube setup sheet applies when the build has no
app-owned client. The shipping path is one OBS Blade Kick app, compiled
in from gitignored `docs/private/kick_oauth.json`
(`--dart-define-from-file`); the secret stays out of this public repo.
Redirect handling is manual-paste (no deep-link infra) — see "open
decisions" below. Since the exchange host, the app-owned client returns
there; every other build pastes, with `https://localhost/kick-callback`:
a BYO build (empty `KICK_OAUTH_CLIENT_ID`) and a build with the client
id **and** `KICK_OAUTH_CLIENT_SECRET` compiled in (the host doesn't know
logins it didn't register; that app must register the localhost
callback). `kickUsesExchangeHost()` / `kickRedirectUri()` feed authorize,
exchange, token endpoint and the setup sheet; Kick matches the redirect
exactly against the app's registration and recommends localhost
(2026-11-30).
Numeric rate limits are unpublished; handle 429.

## Channel discovery (Add chat sheet) — verified 2026-10-03

The official API has **no channel search and no follows / "channels I
moderate" list** (checked against `/swagger/doc.yaml`). What exists:

- **Search:** `GET kick.com/api/search?searched_word=` (the website's own,
  anonymous, same Cloudflare rules as `/api/v2` — app User-Agent). 3+
  characters (shorter: 400 "Please enter at least 3 characters"); answers
  `channels[]` (top 20 by followers: `slug`, `isLive`, `followers_count`,
  `verified` object-or-null, `user.username`), plus `categories[]` /
  `livestreams[]`. Undocumented — the picker keeps a paste-the-slug row.
- **Popular live:** official `GET /public/v1/livestreams?sort=viewer_count&
  language=de&limit=25` filters by ISO 639-1 language; needs **a token**
  (any user token, no scope; or an app token). Marked deprecated; v2 has
  `language_code` but no viewer sort (oldest first, cursor). The anonymous
  website listing (`kick.com/stream/livestreams/{lang}`) **ignores the
  language** (global top 32) — not usable for "in your language". Top
  lists are dominated by `has_mature_content` casino streams; the picker
  drops those.
- **Follows:** `kick.com/api/v2/channels/followed` needs the website
  session cookie (401 with nothing else) — no list possible.

## Twitch → Kick capability map

| Twitch native feature | Kick | Notes |
|---|---|---|
| Realtime read (EventSub) | ✅ Pusher `ChatMessageEvent` | no auth, richer identity payload than Twitch IRC |
| Send (Helix) | ✅ `POST /chat` | needs user OAuth (BYO app) |
| Delete message | ✅ `DELETE /chat/{id}` + `MessageDeletedEvent` inbound | |
| Timeout / ban / unban | ✅ `POST/DELETE /moderation/bans` | `UserBannedEvent.expires_at` distinguishes timeout vs perma |
| Warn | ❌ | no endpoint/scope |
| Announce | ❌ | |
| Room modes r/w | 🔶 read only | `chatroom` object + `ChatroomUpdatedEvent`; **no write API** |
| AutoMod queue | ❌ | Kick has no AutoMod API |
| Unban requests | ❌ first-class | channel-points redemption is the idiomatic workaround — skip |
| Role badges | 🔶 partial | types+months in payload; artwork via `badges_v2` + channel `subscriber_badges`; mod/vip/broadcaster artwork not shipped → own assets or v2-only |
| First-party emotes | ✅ | inline tokens + `files.kick.com` CDN + `/emotes/{channel}` list (verified 2026-09-23: this single call bundles the channel's own set AND Kick's platform-wide `Global`/`Emojis` sets — no separate global endpoint exists, but none is needed) |
| 7TV third-party emotes | ✅ | `7tv.io/v3/users/kick/{kick_user_id}` first-class; BTTV/FFZ: no Kick support |
| Pinned messages | ✅ | `PinnedMessageCreated/DeletedEvent` |
| Replies | ✅ | `type:"reply"` + metadata; send via `reply_to_message_id` |
| Viewer count | ✅ | `livestream.viewer_count` on channel payload |
| Raids/hosts | 🔶 | `StreamHostEvent` (host = Kick's raid-ish) |
| Polls / predictions | 🔶 read-only events | no public create/vote API; predictions payload undocumented |
| Multi-chat (other channels) | ✅ | subscribe per chatroom; entries ride `KickUsernames` |

## Not planned (vapor)

Warn/announce/AutoMod/unban-requests (no API), room-mode writes (no API),
polls/predictions UI (read-only events), BTTV bridge (no Kick namespace —
7TV is Kick's only third-party emote provider).

## Open decisions / risks

- Pusher key longevity (uncontractual) — single constant + fallback comment.
- `api/v2/*` is Cloudflare-fronted. A browser User-Agent from dart:io is
  blocked by the security policy (home networks included); reads send
  `User-Agent: OBSBlade`. Datacenter IPs can still 403.
- Kick Developer Terms are gated behind app creation — review before store
  submission of the write path.

## Shipped state (from AGENTS.md)

Moved from `AGENTS.md` (2026-10 docs restructure).

A native engine (read + write/mod) ships next to the WebView
embed (`nativeChatAvailableFor` covers `ChatType.Kick`). Reads are **anonymous**
(no auth, no API key): `KickChannelService` resolves slugs +
backfills history via `kick.com/api/v2`, `KickPusherService` rides Kick's
public Pusher socket (`chatrooms.{id}.v2`, scraped-but-stable app key,
injectable connector). `KickChatStore` mirrors `YouTubeChatStore`
(per-channel buffers, tombstone/ban reconcile, `/clear` notice, Pro-gated
`connectChat`); rows render `badges_v2` artwork + `[emote:id:name]` inline
images. Writes/mod ride the **official API** (`api.kick.com/public/v1`) behind
an optional sign-in: **manual-paste PKCE OAuth** (Kick has no device flow; the
app-owned client is compiled in from gitignored
`docs/private/kick_oauth.json` via `--dart-define-from-file`, and a build
without it falls back to BYO client id/secret in the setup sheet, scope
bundle `user:read chat:write
moderation:ban moderation:chat_message:manage` (+ `channel:read
channel:write` since D1, asked only by the stream info sheet's "Allow
stream tools"), tokens in the `KickAuth` box,
refresh rotates BOTH tokens — single-flight in `KickAuthService`).
`KickApiService` sends/replies/deletes/bans/timeouts/unbans with typed
statusCode errors + 401→refresh-once→retry-once; no optimistic append (the
Pusher echo renders own messages); the mod long-press shows for any signed-in
user and 403s surface honestly (no "am I a mod" lookup exists). Sub/gift-sub/
host notification rows (`KickChatroomEventKind`) and a read-only chat-mode
awareness banner (slow/followers/subs/emote-only, `KickChatModeStrip` — Kick
exposes no write API for these) round out parity with Twitch's notice
rows; third-party (7TV) emotes render inline via the same
`ThirdPartyEmoteStore` Twitch uses, and a single Badges master toggle
(per-category values unverified) sits in the options sheet. Pins
show on the shared banner (history + live create/delete; no Kick unpin
API). The banner overlays the timeline (glass, same as the nav bars); its
✕ tucks it to a glass pin button at the top-right, and tapping the
pin brings the banner back. The scroll pills (Paused / New messages)
use that same glass. An emote picker (`KickEmoteService.fetchChannelEmotes`
— channel + Kick-wide Global + Emojis in one anonymous call, plus a
Third-party/7TV section) docks in the Kick input, mirroring Twitch's
picker mechanics. The channel list
shares `SettingsKeys.KickUsernames`/`SelectedKickUsername` with the WebView
path (slug == identity). Signed in, the account's **own channel** leads
the native list marked "You" (`KickChatStore.ownChannelSlug`, verified
against the channel's `user_id` and stored as `KickAuth.channelSlug`;
native-only — its selection persists as `SelectedKickNativeOwnChannel`,
not in the shared WebView keys).
