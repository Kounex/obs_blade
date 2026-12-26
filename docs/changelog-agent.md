# Agent changelog

Running log of upgrade/migration work. Not store release notes.

Entries before the 4.0 merge (2026-07-25 → 2026-09-21): [`archive/changelog-agent-pre-4.0.md`](archive/changelog-agent-pre-4.0.md).


## 2026-12-26 - 4.5.0 released (build 2026122301)

- **iOS:** approved, `release publish ios` -> `READY_FOR_SALE` (manual
  release, everyone at once). Run without the workstation, which was
  offline: `status` and `publish ios` only call the API (playbook § Where it
  runs).
- **Play:** the owner pressed Publish; production 4.5.0 at 100 %.
- Tags: `4.5.0` on `d640e3c4` (the build commit), `foss-4.5.0` on `84631a0b`
  - same code and version, but with the new F-Droid screenshots, which
  F-Droid reads from the tagged commit.
- Website: 4.5 card, Studio Mode / stream destination / Aitum key in the
  copy, new app images, policy: stream keys (all in obs-blade-site `main`).

## 2026-12-25 - 4.5.0 submitted to both stores (build 2026122301)

Owner tested the beta ("all looks good in my tests") and approved the notes
and screenshots. The TestFlight / Play internal build went out unchanged.

- Screenshots exported from store-shots (`84631a0b`): the same 8 slides in
  every App Store and Play set, F-Droid's 4 without Pro.
- App Store: version created with `POST v1/appStoreVersions`, notes, texts
  and 16 screenshots checked over the API before the submit, App Preview
  carried over, manual release.
- Play: listing + graphics uploaded, internal -> production at 100 %
  (owner's choice), held by managed publishing.

## 2026-12-23 - Streaming mode keeps clear of the notch

Owner's OK. On a phone in landscape the notch covered chat text, the
chat's settings button, the health pill and - in Studio Mode - part of the
PVW picture.

- Preview, overlays and chat stay inside the side insets, in line with the
  app bar. The drag strip still reaches the edge; the scene buttons start
  next to the notch and scroll under it (their row takes the insets from
  `MediaQuery`, streaming mode removes the inner side for each half).
- One picture keeps its size (its height is the limit), Studio Mode's two
  get about a tenth smaller.
- iOS insets both sides, whichever way the phone is turned.
- **Small tiles: the PGM / PVW tag covered the second line of a name**
  ("Just Chatting"). In Studio Mode the names on tiles under 80 pt leave
  room for a tag, on all of them - only on tagged ones they would jump with
  every switch (`SelectableBox.textBottomInset`).
- `test/dashboard/scrollbar_insets_test.dart`, `scene_button_tally_test.dart`,
  pictures `streaming_notch_*`.

## 2026-12-23 - Scrollbars inside cards, small scene buttons

Owner: the audio list's scrollbar floats over the content.

- **The safe area was added twice.** `CustomSliverList` pads the page by
  the side insets but left them in `MediaQuery`; Flutter's `Scrollbar` and
  `ListTile` keep clear of them again. On a phone in landscape the bar ran
  62 pt inside the card and scene item rows were cut short. The page now
  uses the insets up (like `SafeArea`), so settings rows are fixed, too.
- Lists inside cards (`NestedScrollManager`) drop all insets: in portrait
  their bar kept clear of the status bar and the tab bar mid-card. Same for
  the row of scene buttons, and for the bottom inset in sheets
  (`ModalHandler` adds that itself).
- **Android's scrollbars were black** on the dark cards: Flutter takes
  `highlightColor` and makes it opaque, ours is transparent. Now
  `scrollbarTheme`, as strong as on iOS.
- Streaming mode's 64 pt scene buttons cut words ("Just Chatti"): less
  inset, text down to 10 pt (`SelectableBox`).
- `test/dashboard/scrollbar_insets_test.dart`, pictures `scrollbar_*`.

## 2026-12-23 - Scene buttons: PGM and PVW together

Owner request. The same scene in preview and program (how Studio Mode
starts, and after each transition with OBS' scene swap off) showed only
PGM, so nothing seemed to be in preview.

- PVW now sits right of PGM, ring and fill stay the program's. Screen
  readers: "on program and in preview".
- Streaming mode's 64 pt tiles use tighter tags (`SceneTallyChip.dense`).
  Tried and dropped there: PVW in the top left corner - it covers two-line
  names.
- `test/dashboard/scene_button_tally_test.dart`, pictures
  `studio_buttons_*`.

## 2026-12-22 - 4.5.0 beta, store screenshots

- 4.5.0 (2026122201) on TestFlight + Play internal. Store notes, listing
  texts and promo text name the new free features.
- **Screenshots retaken** on all four store devices (dashboard layout of
  4.5), new Studio Mode slide. Google Play allows 8, so it replaces "Phone &
  tablet" there; the App Store has 9.
- Capture tooling: `studio_mode` shot (changes OBS, so guarded by
  `requireDemoObs`, shared with the video test now); demo events in the
  activity feed next to the tablet chat; iOS landscape through
  `sim_orientation.m` instead of the Simulator's menu - that needs a window,
  and a locked Mac has none (captures silently came out portrait); no "no
  internet" mark on Android's Wi-Fi icon; going live waits for the local
  RTMP sink and checks that the stream runs (one run was offline because the
  port was still taken).

## 2026-12-22 - Studio Mode: preview and program at the same time

A user asked for both pictures with the transition playing in the program.
Owner: free, side by side, an option to stack them. Consulted Codex and
Antigravity (Threadwell 6b697435).

- With Studio Mode on and its controls exposed, the scene preview shows
  PVW and PGM next to each other (`StudioPreviewPair`), before it showed
  only OBS' preview. Header button: on top of each other
  (`SettingsKeys.StudioPreviewStacked`, additive), only offered where the
  pictures get bigger that way. Fullscreen shows both, a tap shows one.
  Another canvas has no studio mode: one picture as before.
- **One loop, one screenshot in flight, the pictures take turns.** Same
  scene in both = one request. A newly picked preview goes first, the
  program does while a transition into it waits for its first frame. The
  studio preview's frames never touch `PreviewTransitionTracker`: even
  unanimated they would replace the base of the next transition.
- **At most 40 requests a second for both** (`kStudioPairInterval`). The
  first live run did ~215 and OBS missed frames; now its load is below the
  single picture's.
- Pictures are as wide as they're drawn (`setStudioPictureWidth`).
- Names come from the frame shown, not from the current scene names, which
  change earlier or later than the picture.
- **Cancelled T-bar drags:** nothing of the incoming scene may show
  afterwards - not a late program read, a screenshot under way or a look
  still being read. The order of events can't tell a cancel, so the app
  reads the program scene once the transition is over (facts:
  `obs-protocol-gotchas.md`). A transition or drag over 5 s keeps its scene.
- "Program may show edits before they're live" when the same scene is in
  both: facts in `obs-protocol-gotchas.md`.
- Limits: OBS' transition is recreated in the app, plugin transitions
  (Move) show as a fade. Each picture ~19 frames/s on the LAN, 2 over the
  relay.
- **Fullscreen button** (owner, after trying it): one round button, black
  disc with white ring and icon, readable on any scene. Always at the bottom
  right of the picture, with two on the program's; before it was a bare icon
  on a gradient. Next to streaming mode's insights button when the preview is
  too low for both. A light haptic when a tap brings it up and when it's
  pressed. The fullscreen view's close button looks the same.
- Streaming mode: the activity chip moves above the PVW tag as far as the
  health pill leaves room; a preview dragged very low keeps only the tags.
- Studio Mode started in OBS while the app's setting is off: the preview
  scene is read anyway, OBS doesn't announce it.
- Live check: `tool/obs_local/studio_pair_live_test.dart`.

**Older bugs found on the way, own commits**
- Switching the scene collection with the preview open froze the preview
  until a reconnect: the answer it waited for was dropped with all others
  during the switch. It asks again now; an answer is matched to its request,
  so a late one can't start a second loop.
- Removing several sources at once in OBS threw while the volumes were read
  (an answer without values) and dropped that read for all inputs. Those
  inputs are skipped now.

## 2026-12-22 - Main stream destination, dashboard on large screens, dialogs

Owner request after the Aitum key: the same for OBS' main stream, "clear
what we do and where to access"; judge the dashboard on big screens; then a
dialog sweep ("the warning icon has to go"). Consulted Codex and
Antigravity (Threadwell 1c5855ce).

**Stream Destination** (`StreamDestinationSheet`, free)
- Three ways in: the dashboard menu under Start / Stop Streaming, a
  "Destination" row in the exposed Stream box, and the start dialog names
  where the stream goes. All main stream only.
- Shows what OBS has first (never the key, only that there is one). Twitch,
  YouTube, the current other preset, or a custom RTMP server. A new key is
  one tap; another service or server needs its own key and a confirmation.
- Locked with the reason: account connected in OBS, WHIP / SRT / plugin
  services, live, or OBS didn't answer. Enhanced Broadcasting blocks a
  switch, not a new key.
- `StreamServiceStore`: reads service, account, Enhanced Broadcasting and
  profile together, again right before writing, one connection for all of
  it, then reads back. The key is never stored or logged.
- **The live probe found what the source reading missed:** OBS refuses `{}`
  as settings, so the first version's "through the other type" step failed
  and Twitch's address and a server's login stayed behind. Facts:
  `obs-protocol-gotchas.md` § Stream targets.

**Dashboard layout** (rules: `design-system.md` § Responsive layouts)
- Before: four different card widths on one tablet page, ~330 pt empty on
  each side of a 13" iPad, Scene Items / Audio below the fold with the
  preview open. Now one set of edges, paired rows from 1000 pt.
- Phones too: Exposed Controls remember being open
  (`SettingsKeys.ExposedControlsExpanded`, additive), the whole header takes
  the tap, stat tiles two per row, page dots under the card, less space
  above the scene buttons.
- Fixed on the way: an empty card when Scene Preview is off; the menu not
  updating for exposed replay controls; the preview's open state and its
  polling could drift apart, and polling went on after leaving streaming
  mode or switching the preview off.

**Dialogs**
- Material dialogs grew to the screen width (1100 pt on a tablet) and
  overflowed with the keyboard up or large text: capped, scrollable, one
  alignment per platform look.
- Preview warning: no icon, shorter copy, "Show" / "Cancel". Hide-scenes
  dialog reworded. Cancel in input dialogs isn't red anymore. The text of
  "Don't show this again" toggles it.

Follow-up the same day: the main stream's start / stop dialog says that Aitum
Vertical's own stream may go along (its "match main stream" setting can't be
read).

Fresh-context review: 5 findings, all fixed (the exposed row kept a service
changed on the PC; an address Dart can't parse made Save do nothing and
reached the app log; the sheet called its own save "changed in OBS" and hung
when the profile switched under the question; preview polling after leaving
streaming mode with Scene Preview off; "No stream key yet" on WHIP / SRT).
Not verified live: going live after a switch.

## 2026-12-22 - Aitum Vertical: stream key + server from the app

Customer request (IRL streamer, Twitch + TikTok): TikTok wants a new key for
every stream, which meant remote desktop. Free, like the other canvas
controls (owner decision). Facts + limits: `obs-protocol-gotchas.md` § Aitum
Vertical - the old note there ("not usable from the app") was wrong.

- **"Key" in the Stream row** of `CanvasOutputControls` opens
  `CanvasStreamTargetSheet`: output, server, key, "Save" / "Save & go live"
  (only Save while streaming). An empty field keeps OBS' value. Server, then
  key, then start, each after the answer to the one before.
- **Remembered per connection:** output + its server
  (`SettingsKeys.AitumStreamTargets`, plain JSON, additive). The key is
  never stored or logged, nor is a server that carries one (query / user
  info). The server is shown under the field as "Last sent from here", not
  filled in: it went out with every new key and could undo a server changed
  in OBS since (`/code-review`).
- **Which output:** names from Aitum Multistream's `get_outputs`, otherwise
  "Output 1-8" with a hint - Aitum Vertical can't list them. Remembered by
  name; when that name is gone, or several are named and none was used yet,
  nothing is preselected - nor when Multistream is there but gave no usable
  answer (timeout, not read yet; `/code-review`). Mixed up server / key are caught before anything
  is sent.
- **Failures:** `streaming_stopped` with an error code now toasts the reason
  ("... the server refused it. Check the stream key"), also for a stream
  started on the PC; a start that leads to no event at all is reported after
  20 s (also from the plain Start button). `reportCommandFailure` takes a
  `message` for that.
- **Failure toasts were cut off** on both sides when longer than the phone
  is wide (`Positioned` with only `top`: unbounded width) - they wrap now
  (`DashboardToasts`).
- **Several outputs:** the event doesn't name the output, so one failing
  used to show the whole canvas as off - `status` is re-read 1.5 s later.
  "Save & go live" says that it starts every enabled output.
- Fresh-context review: 6 findings, all fixed (silent start failure, cut off
  toast under the "Sent" overlay, index re-order after a rename, every
  output starts, secrets in the server, no error inside the sheet).
- Left out: the main stream's key (`SetStreamServiceSettings`; needs its own
  design, it overwrites the OBS profile), starting one of several outputs.
- Not tried against a real Aitum Vertical yet - device check pending,
  including a start with a used up TikTok key (gotchas: "Unverified").
- Store descriptions unchanged; mention it with the next release.

## 2026-12-04 - 4.4.0 released (build 2026120103)

- **iOS:** approved, `release publish ios` -> `READY_FOR_SALE` (manual
  release, everyone at once).
- **Play:** production 100 % under managed publishing; the owner pressed
  Publish the same day, `release status` shows production 4.4.0
  `completed`.
- Tag `4.4.0` on `a64b60d8` (the build commit).
- **FOSS: no `foss-4.4.0`.** Everything in 4.4.0 is Pro or native chat
  (stream info, Twitch stream tools, mentions / search, activity,
  remote access), all left out of the FOSS build, and since
  `foss-4.3.0` only the `pubspec.yaml` version changed (no dependency,
  `android/` or `ios/` change). A tag would only make F-Droid rebuild an
  identical app. The next release with a free-tier change gets the next
  `foss-*` tag. F-Droid has 4.3.0 live (`fdroid-status.sh`, 2026-12-04).
- **Website:** What's new 4.4 (December 2026), stream tools in the chat
  and Pro sections, policy (stream titles / presets on the device):
  branch `whats-new-4-4` merged into obs-blade-site `main` (a merge
  commit, `main` had 2 docs commits on top), sitemap `lastmod`
  2026-12-04 for `/` and `/privacy-policy`, deployed and checked live.
  Branch deleted.

## 2026-12-01 - @mentions on Kick and YouTube

Owner request after the Twitch history fix: Kick and YouTube send
mentions as plain text, so an @name was neither coloured nor tappable
anywhere (live or history). Now:
- `splitChatMentions` (`chat_mention_spans.dart`): an `@` counts only at
  the start or after whitespace, so `kick.com/@x` / `youtube.com/@x`
  links and e-mail addresses stay whole. Kick names `[A-Za-z0-9_]{1,25}`;
  YouTube handles any letters / digits / `_ - . ·`, a trailing `.` / `-`
  / `·` is the sentence's.
- `KickChatStore.mentionUserIdFor` / `chatterColorFor`: a buffered row of
  that username (or slug) gives id + colour; `resolveMentionUserId` on
  tap asks kick.com (`GET /api/v2/channels/{slug}`, anonymous, `_` also
  tried as `-`) and accepts a channel only when its username equals the
  mention - a slug guess never opens a stranger's card (with mod actions).
- `YouTubeChatStore.mentionChannelIdFor`: a buffered author whose display
  name is that @handle; `resolveMentionChannelId` on tap runs
  `channels.list?part=id&forHandle=` (1 unit, `GET channels` already
  metered) with the sign-in (401 -> one refresh + retry) or the API key;
  none of those -> no lookup.
- Both: "no such name" is cached, a failed request is not (next tap asks
  again), concurrent taps share one lookup. `ChatMentionLink` ignores a
  second tap while looking up and shows "Couldn't find @name" instead of
  doing nothing (Twitch's history mentions use it too now).
- Taps wired in the Kick / YouTube chat views and Combined, like Twitch;
  other surfaces show the mention colour only.
Bug caught by the store tests before shipping:
`whenComplete(() => map.remove(key))` returns the removed future itself,
which `whenComplete` then waits on - the lookup never finished. Block body
now. Tests: `chat_mention_spans_test.dart` (splitter incl. `/@` links,
dotted / non-Latin handles; Kick + YouTube row taps, lookup on tap,
not-found message, double tap), Kick / YouTube store mention groups,
`channelIdForHandle` service tests.
Device check: Kick - tap @someone who chatted (card at once) and someone
who didn't (card after a moment), a `kick.com/@x` link opens the link;
YouTube - @handle of a chatter, of a non-chatter (Settings -> Logs:
`channels.list` +1), a non-existent handle -> "Couldn't find".

## 2026-12-01 - Activity: choose what goes into "To thank"

Owner request while dogfooding 4.4.0: a toggle for which events land in
the to-thank queue. Activity options (the "..." in the feed header) has a
"To thank" section with one switch per `ActivityThankGroup`: Follows,
Subs and memberships, Bits / Super Chats / KICKs / tips (`money`), Raids,
Channel points. `ActivityKind.thankGroup` maps each kind; hype train and
`other` are never thanked. Defaults = the old rule, except Kick hosts
(Kick's raids), now under Raids and so in the queue by default. Stored
in `SettingsKeys.ActivityThankGroups` (list of names; missing = defaults).
`ActivityStore.isToThank` / `waitsForThanks` replace every `isBig` check
(count, "To thank" chip, seen marks, header "Mark N thanked", person
sheet, row heart / swipe via `ActivityRow.thankable`). Switching a group
off keeps its rows' thanked marks; switching follows on brings every
unthanked follow of the last 30 days into the queue (the stream headers'
"Mark N thanked" clears them). Also: tapping a row in the person sheet
toggled the hidden thanked flag on non-queue rows (same bug as the
swipe); it now only toggles queue rows.
Tests: store group tests, options-switch widget test (save injected via
`saveThankGroups`: a Hive write from the fake-async zone never finishes
and `Hive.close()` in tearDown then hangs), settings-box round trip as a
plain test, mappers host expectation updated.

## 2026-12-01 - Twitch history @mentions open the right card

Dogfood find on 4.4.0 build 2026120101: @mentions in the history rows
(recent-messages, loaded on join) were plain blue and a tap opened a
generic "Chatter" card. `parseIrcPrivmsgToChatMessage` builds mention
fragments from the text, so they carry the login but `userId: ''`; the
row passed that empty id to the card and the colour lookup. Now the row
resolves the login: `TwitchChatStore.userIdForLogin` (a buffered row of
that login, cached) for colour and tap, and on a tap with no local match
`resolveUserIdForLogin` asks Helix (`GET /users?login=`,
`TwitchUserService.fetchUserByLogin`, no new scope) before opening the
card. Twitch knowing no such login (renamed / banned): the tap does
nothing instead of an empty card. Wired through `ChatRowContext.twitch`
(`mentionUserIdFor`, `resolveMentionUserId`). Taps work where the row
gets `onMentionTap`: the Twitch chat view and Combined; search, the user
card history and the mentions sheet only get the colour (corrected in
the entry above - this line first said every surface).
Tests: three row tests in `native_twitch_chat_view_test.dart` (the first
fails on the old code: the card got ''), `fetchUserByLogin` service tests.
Device check: tap an @mention in the join history - the card of that
person; a chatter in the buffer shows in their colour.

## 2026-12-01 - Activity: no swipe on rows outside the to-thank queue

Dogfood find on 4.4.0 build 2026120101: swiping a follow in Activity
showed "Not thanked" and nothing changed. Follows (and redemptions, hosts,
hype trains, other) aren't in the to-thank queue (`ActivityKind.isBig`),
so the row has no heart / check to show, yet it was still a `Dismissible`:
the swipe flipped a hidden `thanked` flag, and the label came from
`toThank` (big && !thanked), so it read "Not thanked" for a row being
marked thanked. Now only to-thank rows swipe (`ActivityRow`, the same
rule as "Mark N thanked", which skips them too). Test: "a follow (outside
the to-thank queue) offers no swipe" (fails on the old code). Rows already
flagged by such a swipe stay flagged; nothing reads that flag for them.

## 2026-12-01 - Batch F review fix

One fresh-context review of batch F (`9e438545..7dbe1a4c`); one finding,
fixed: the Kick / YouTube OBS chapter section (F1) sat inside the loaded
info, so it was missing exactly when the platform side couldn't load -
YouTube not live or a failed load, Kick before "Allow stream tools" or
with the scopes left out of the grant - although it needs no platform
access. `_chapterOnly` now shows it in those states too; test in
`stream_info_sheet_test` (fails on the code before). Everything else the
review checked held (only changed fields sent per platform, YouTube
round trip, F5 title-only save, controller lifecycle, F4 storage).
Full suite before the fix: 3300 passed, 12 skipped, 0 failures.
## 2026-12-01 - F5: one title for all platforms (stream info "All" tab)

Batch F item F5 (`docs/superpowers/specs/2026-11-30-native-chat-batch.md`).
No new request or scope - each platform's existing title save.

- **Controllers move up**: `StreamInfoSheet` owns one
  `StreamInfoController` per platform (created once - also for a
  platform added by a rebuild - disposed with the sheet) and one MobX
  reaction each that calls `syncSession` (the reaction left the panel;
  one per controller, on whichever tab shows). `StreamInfoPanel` takes
  the controller (`controller:`, no `backend:` / `obs:`), syncs its
  fields once on attach and never disposes it. The Save pill is shared
  (`StreamInfoSaveButton`).
- **Title-only save**: `StreamInfoController.canSaveTitle(title)` /
  `saveTitle(title)` - sets the title draft and sends
  `StreamInfoEdit(title:)` alone, whatever else the tab has drafted
  (category, tags, labels, branded, description stay drafts, unsent; the
  tab's own Save sends them later, without the title). Records the
  history like `save` (also when the session changed meanwhile - the
  platform took it). Returns the refusal (also kept as the tab's
  `saveError`, the draft stays) or null.
- **"All" tab** (`dialogs/stream_info_all_panel.dart`, state in
  `lib/utils/stream_info/stream_title_all.dart` -
  `StreamTitleAllController` over the sheet's controllers): shown first
  when the sheet has more than one platform (Combined with several own
  sources); the sheet opens on it unless `initial` names a platform
  (`ChatType.Combined` = "All" explicitly; the tab reuses
  `CombinedPlatformTab` with the Combined type, key
  `stream-info-tab-Combined`). One title field + the F4 picker. Rules =
  the strictest of the **included** platforms - ready or busy (loading /
  saving), not one that can't take a title now (taste call: a signed-out
  YouTube doesn't cap a Twitch + Kick title at 100; with none included,
  all count): each one's `titleProblemFor` (first refusal names its
  platform), the counter shows the smallest `titleMaxLength` (none when
  only Kick). Prefill while untouched: the ready platforms' title when
  they all have the same one, else empty with "Current titles" (each
  platform's, tap = fill); a typed / picked title stops the following
  (taste call: ready platforms only - a read-only pre-bundle Twitch title
  isn't what gets saved). "Platforms": a row each - "Has this title",
  "Will be saved", "Ready" (field empty / refused), "Loading…" /
  "Saving…", or can't with the reason (signed out; pre-bundle Twitch
  token; Kick without stream tools / scope not granted; YouTube not live
  or a failed load - `streamToolFailureText`); a can't row opens its tab
  (the fix is there - no action of its own).
- **Save**: on every ready platform whose title differs, all at once
  (one request each, separate platforms); disabled when nothing changes,
  the title breaks a rule, or any platform's own save is out. A result
  line per platform sent to ("Saved on X" / that platform's failure
  text); the platform tabs show the new title (same controllers). An
  edit clears the lines. History: each platform records the same title,
  F4 dedupes - one entry (tested on a real settings box).
- **Generic entry**: Combined options, above "Per platform", a "Stream
  info" row ("One title for Twitch, Kick and YouTube, and each
  platform's own") while the combo has more than one own source - opens
  the sheet on "All" (tab `ChatType.Combined` through the options run;
  Back lands on the options' first platform tab). A platform's own
  "Stream info" row (options tab, mod panels) still opens that
  platform's tab.
- **Four tabs at 320 pt**: "All" takes less width (flex 2 : 3), and
  `CombinedPlatformTab` (shared with the combined mod sheet and options)
  drops its badge when badge + name don't fit, before the name would
  truncate ("Twi…", "Yo…" in the first shots).
- "Current titles" shows while the field is the prefill or empty (after
  a partial save the list next to a typed title was noise).
- Tests: `stream_title_all_test` (saveTitle: title alone + other drafts
  kept and sent later, refusal, can't cases, session change; All:
  prefill / differing, strictest rules with YouTube left out, row
  reasons, parallel save + partial failure, Save gating, history on a
  real box), `stream_info_all_tab_test` (sheet: tab order / initial /
  single platform, prefill equal / different + tap fill, strictest
  limit and `<` `>`, ready-only save + result lines + platform tabs,
  partial failure, a tab's category draft stays unsent, a sign-out on
  Kick while on All, pre-bundle / no stream tools), the options row in
  `channel_mod_panels_test`. The fake's YouTube now refuses `<` `>` in
  titles like the real backend.
- Shots: `tool/widget_shots/stream_info_all_shots_test.dart` (same /
  typed, different titles with Kick loading, can't rows with an
  over-limit title, results after a refused save; 375x667, 320 pt,
  tablet).

**Device check**

- Combined with own Twitch, Kick and YouTube sources, all live: the
  options' "Stream info" row opens on "All" with the shared title;
  change it, Save - twitch.tv, kick.com and the YouTube watch page show
  it; Settings → Logs shows one `videos.update` (50) for YouTube.
- Different titles on the three: the field is empty, the list shows each;
  tap one, edit, Save.
- On the Twitch tab pick a category (don't save), on "All" save a title -
  twitch.tv has the new title and the old category; the Twitch tab still
  says "not saved" for the category; its Save then sets it.
- YouTube not live: its row says so, the others save; Kick without
  stream tools: its row, a tap opens the Kick tab with "Allow stream
  tools".
- Sign out of Kick in another sheet while "All" is open (or let the
  token expire): the row follows.
- 320 pt phone and tablet with the keyboard up on the "All" title: Save
  and the result lines reachable.
- Recent titles: one entry per combined save.

## 2026-12-01 - F4: recent and starred stream titles

Batch F item F4 (`docs/superpowers/specs/2026-11-30-native-chat-batch.md`).
Local only - no request, no scope.

- **Store** (`lib/utils/stream_info/stream_title_history.dart`):
  `StreamTitleHistory` over the settings box, new key
  `SettingsKeys.StreamTitleHistory` (`stream-title-history`, appended;
  JSON `{"recent": [...], "starred": [...]}`, newest first). Recent =
  the last 10 titles saved on any platform (trimmed, exact repeats
  once - a re-saved title moves to the top; case and inner spaces make
  another title). Starred = up to 20, kept apart: a starred title stays
  when it falls off recent or is removed from it; the 21st star is
  refused with "Up to 20 starred titles - unstar one to star another"
  (nothing is evicted). Missing / unreadable / wrong shape = no history;
  junk entries dropped, the next save rewrites the key. No open box
  (tests) = empty reads, no-op writes. Reactive through
  `box.listenable` (`changes`) like the timeout presets - an open list
  follows a save in another tab.
- **Recorded** by `StreamInfoController.save` when the edit carried a
  title (`_edit()` sends it only when it changed after trim) and the
  platform said yes - before the stale-session check: the platform took
  it even if the sheet closed or the session changed meanwhile. Not on
  a refused save, not on a save of other fields.
- **Picker** (`dialogs/stream_title_picker.dart`): wraps the title field;
  the Title header gets a "Recent" button (clock, chevron) that opens
  the list **inline under the field** - taste call: the options sheet's
  "pages" pop and reopen the sheet, which would drop the panel's
  unsaved drafts, and no sheet stacks a second sheet; inline matches
  F3's category list and the content labels. Starred part, then Recent
  (a starred title shows once, under Starred); each row: tap = fill the
  draft (dirty, Save enables, nothing saved) and close; star / unstar;
  remove (recent rows). A title the tab's platform refuses
  (`StreamInfoController.titleProblemFor` - `titleMaxLength` +
  `titleRuleProblem`) is dimmed with the reason under it and can't be
  filled; star / remove still work. The draft's own title has a check.
  Hidden while read-only (pre-bundle Twitch token) and while saving.
  Empty state: "No titles yet - every title you save shows up here (the
  last 10). Star one to keep it."
- For F5: `StreamTitlePicker(field:, problemOf:, onPick:, current:,
  accent:, history:, label:)` - pass the "All" tab's own field as
  `field`, the strictest rule as `problemOf`, the draft setter as
  `onPick` (null hides the button).
- Shots: `tool/widget_shots/stream_title_picker_shots_test.dart`
  (closed, empty, Twitch and YouTube with starred + recent + a long and
  an over-limit title; 375x667, 320 pt, tablet).
- Tests: `stream_title_history_test` (order, dedupe, caps, star /
  unstar / remove, two instances + restart, corrupt values, no box),
  `stream_title_picker_test` (empty state, fill = dirty + Save records
  on top, over-limit row on Twitch and YouTube, star / unstar / remove,
  star cap, read-only / saving, standalone with a custom rule and a
  write from elsewhere), `stream_info_controller_test` group "title
  history" (recorded on success only, trimmed, not on refusal / other
  fields / outer-space change, recorded after the sheet closed
  mid-save).

**Device check**

- Save a title on Twitch, then open the sheet again - it is under
  Recent with a check; on Kick / YouTube the same list shows it. Kill
  and reopen the app - the list is still there.
- Combined (Twitch + Kick tabs): save on Twitch with the Kick tab's list
  open - Kick's list shows it after switching tabs.
- A starred title over 100 characters on the YouTube tab: dimmed with
  "YouTube titles are up to 100 characters", fine on Kick.
- 320 pt phone and tablet with the keyboard up: open the list, pick,
  Save reachable.

## 2026-12-01 - F3: YouTube description, tags and category in the stream info sheet

Batch F item F3 (`docs/superpowers/specs/2026-11-30-native-chat-batch.md`).
Facts fetched 2026-12-01: developers.google.com/youtube/v3/docs/videos
(snippet rules), videos/update, videoCategories/list, the videoCategory
resource and videos/list (`hl`).

- **Same round trip as the title**: load = `liveBroadcasts.list` +
  `videos.list` (2 units), save = the snippet read again + **one**
  `videos.update` with only the changed keys replaced (51 units,
  whatever changed). A title-only save leaves description, tags and
  category exactly as re-read - a snippet without `tags` stays without
  the key. An edit with nothing YouTube has (labels, branded) sends
  nothing.
- **Description** (`snippet.description`): multi-line field (3-8 lines,
  newline key), "N / 5000 bytes" - YouTube counts UTF-8 **bytes**, so
  an umlaut takes 2, an emoji 4; no `<` / `>`. Checked only once changed
  (a "<3" set in Studio doesn't block a title save).
- **Tags** (`snippet.tags`): F2's editor with `kYouTubeTagRules` - no
  count or per-tag limit documented; 500 characters for the list,
  counted as documented (`youTubeTagsLength`: commas between tags, +2
  for a tag with a space - `Foo-Baz` 7, `Foo Baz` 9; characters as code
  points). The editor shows "N characters left" with the typed tag
  counted (`StreamTagRules.maxTotal` / `totalOf`), refuses a tag that
  would go over and a comma inside a tag. A snippet without `tags` is
  "no tags" (the owner's whole snippet is there - not F2's "unknown").
  Removing every tag sends `tags: []` - explicit; leaving the key out
  would delete them too (unsent mutable fields are deleted), the empty
  list says it on purpose.
- **Category** (`snippet.categoryId`): `StreamCategoryInput` (none /
  search / list) replaces `supportsCategory`; YouTube's is a **list
  picker** - a summary row (name, "not saved", chevron, like the
  content labels) that opens the assignable categories as rows with the
  current one checked; a pick closes it. List: `videoCategories.list?
  part=snippet&regionCode=<device country, US when not two letters>&hl=
  <device language>` (1 unit, `snippet.assignable == true` only, entries
  without id / title skipped), asked **once a sheet, right after the
  first load** - taste call against "lazily": the current category's
  name only exists in that list, so lazy would show "Category 20" until
  the picker opens; while it's out the row reads "Loading category…".
  An id not in the list reads "Category <id>". A failed list: the picker
  says so with Try again (not re-asked on reload or on opening; a new
  session asks again); the rest of the sheet works. A 400 (region /
  language refused) or an empty list asks once more for US in YouTube's
  default language. Quota meter: `videoCategories.list` 1.
- Also: Discard now refills the title (and description) field - the
  title field kept the typed text before (it refilled only on a new
  snapshot); the YouTube not-live copy says "the stream info"; the
  entry row reads "Stream info: title, description, tags…".
- Shots: `tool/widget_shots/youtube_stream_info_shots_test.dart`
  (375x667, 320 pt, tablet).
- Tests: `youtube_stream_info_test` (videoCategories request / filter /
  missing keys, rules incl. multi-byte and spaced tags, load without
  keys, round trips incl. title-only keeping the rest, `tags: []`,
  invalidCategoryId, region / language and the US fallback),
  `youtube_stream_info_fields_test` (controller: list once, failure +
  retry, description gate; panel: description bytes, budget, picker
  open / pick / save, unlisted id, list failure, Discard),
  quota meter, sheet / fields / controller tests updated.

**Device check**

- Live on YouTube, change only the description (with line breaks, an
  umlaut, an emoji) - the watch page and Studio show it with the same
  line breaks; title, tags, category, language unchanged.
- Tags: add / remove, save - Studio shows them; a tag with a space; a
  list near 500 with non-Latin tags (if YouTube refuses at fewer
  characters it counts bytes there too - note `invalidTags`); remove
  every tag - cleared (`tags: []`), not refused.
- Category: the list is in the device's language (German phone:
  "Spiele") and region; pick another, save - Studio shows it mid-stream
  (or note YouTube's `invalidCategoryId` / other answer). A phone set to
  Chinese / Portuguese (Brazil) - is `hl` accepted or does the US
  fallback show English? Settings → Logs: `videoCategories.list` 1 per
  sheet open, `videos.update` 50 per save.
- 320 pt phone and tablet: description field with the keyboard up,
  scroll to Category / Tags / Save without the sheet jumping back.

## 2026-12-01 - F2: tags, content labels, branded content in the stream info sheet

Batch F item F2 (`docs/superpowers/specs/2026-11-30-native-chat-batch.md`).
Facts fetched 2026-12-01: Twitch Get / Modify Channel Information + Get
Content Classification Labels (dev.twitch.tv reference), Kick
`api.kick.com/swagger/doc.json` + docs.kick.com/apis/channels.

- **Shared infra** (`lib/types/classes/chat/stream_info.dart`):
  `StreamInfoSnapshot` gains `tags`, `contentLabels`, `brandedContent`,
  `description` (null = the answer didn't say, not empty) plus
  `withLive` / `applying`; the save is one value object,
  `StreamInfoEdit` (only changed fields; `tags: []` clears);
  `StreamTagRules` (max count / length, per-tag and whole-list rule -
  room for YouTube's 500-character total in F3); `StreamContentLabel`.
  `StreamInfoBackend` capabilities: `tagRules`, `contentLabelOptions`,
  `supportsBrandedContent`, `supportsDescription` (false everywhere;
  F3); `save(StreamInfoEdit)` replaces the named params.
- **Controller**: a draft per field, value-equality dirty checks,
  `canSave` / `discard` / "saved" over all of them, one request with
  only the changed fields, edits made while a save is out stay as
  drafts; the live re-check and a not-live marker keep the new fields.
- **`StreamTagsEditor`** (`dialogs/stream_tags_editor.dart`): chips (tap
  to remove), add field + Add, count, the rule's reason for a refused
  tag; plain values in (`tags`, `rules`, `onChanged`), read-only without
  `onChanged`. A tag typed but not added goes along with Save, or stops
  it with the reason (and scrolls the tag field into view); a session
  change drops what was typed.
- **Twitch**: `tags` (<= 10, <= 25 characters, letters / digits of any
  script only - the reference's "no spaces or special characters" read
  plainly, so `_` / `-` / emoji are refused before sending; `[]` removes
  all), `content_classification_labels` (switches
  with Twitch's en-US names / descriptions; sent as every settable label
  with `is_enabled`; `MatureGame` comes from the category, shown as
  "Set by the category" and never sent - a 400), `is_branded_content`
  (switch). 409 ("can't be changed at this time") now reads as Twitch's
  refusal with its message instead of "Couldn't reach Twitch"; 429 is
  the slow-down text. Labels / branded missing from the answer: their
  section isn't shown.
- **Kick**: `custom_tags` (<= 10, no per-tag rule documented) read from
  `stream.custom_tags`; a missing / null `stream`, or an empty list while
  not live (the schema's example `start_time` is Go's zero time - an
  offline `stream` may be a zero-valued object), leaves the tags
  unknown - the editor starts empty and says a save replaces the tags on
  Kick. No labels / branded on Kick, none of the three on YouTube.
- UI: Tags after Category, then (Twitch) Content labels and Branded
  content, all above Save. Content labels are collapsed by default to
  one summary row ("Content labels: none" / "Gambling, Profanity" /
  "3 on" from short names, "not saved" while changed, "Mature-rated game
  · set by the category" under it); a tap opens / closes the switches
  (coordinator follow-up); locked while saving; a pre-bundle Twitch
  token sees them read-only. Shots: `tool/widget_shots/
  stream_info_fields_shots_test.dart` (375x667, 320 pt, tablet);
  `stream_info_shots_test.dart` fakes now carry the fields.
- Tests: `stream_info_fields_test` (service shapes from the reference's
  answers, missing keys, empty lists, offline / no-`stream` Kick, 409,
  rules, `applying`), `stream_info_fields_sheet_test` (per platform),
  controller / backend / YouTube additions. The raid test unfocuses the
  title before scrolling (a focused field scrolled itself back into
  view on the now taller panel).

**Device check**

- Twitch: add / remove tags and save - twitch.tv shows them; a
  non-Latin one (e.g. `日本語`) saves; one AutoMod refuses: note Twitch's
  real 400 wording; removing every tag clears them. Try `_` / `-` in a
  tag on twitch.tv itself - if it's accepted there, the app's local rule
  is too strict.
- Twitch: switch content labels on / off and save - the channel's
  labels on twitch.tv match; a channel in a Mature-rated category shows
  "Mature-rated game · Set by the category" and saving other labels
  leaves it; the labels set on twitch.tv since the sheet opened aren't
  undone when only tags are saved.
- Twitch: Branded content on / off - twitch.tv's stream manager matches;
  toggle it several times fast: note Twitch's 409 / 429 text.
- Kick: tags while live and offline - what `GET /channels` returns
  offline (do the tags come back, or the "didn't send" note? an offline
  channel with no tags shows the note by design); removing every tag (`custom_tags: []` alone) - cleared, or a
  400 (note Kick's message); a tag with spaces / 30+ characters.
- Pre-bundle Twitch token: tags as chips without x, switches greyed,
  no Save; the CTA upgrades and they become editable.
- 320 pt phone: Tags, labels (long descriptions) and Branded content
  readable, Save reachable; tablet. With the keyboard up on the title,
  scroll down to the labels and Save - the sheet doesn't jump back to the
  title (the widget test needed an unfocus for that).

## 2026-12-01 - YouTube title edit in the stream info sheet

D1 left YouTube out because `liveBroadcasts.update` insists on a future
scheduled start. Editing the **video** avoids it: `liveBroadcasts.list?
broadcastStatus=active` finds the current broadcast (its id is the video
id), `videos.list?part=snippet` reads the owner's whole snippet, and
`videos.update?part=snippet` writes it back with only the title changed
(the snippet is read again right before the write, so a Studio edit made
meanwhile isn't undone; read-only fields ride along as in Google's
update_video sample). Docs checked 2026-12-01: scopes `youtube` /
`force-ssl` / `youtubepartner`, 50 units, required `title` +
`categoryId`, unsent mutable fields deleted, title <= 100 without `<>`.

- `YouTubeStreamInfoBackend` + `classifyYouTubeStreamToolError`
  (`stream_info_backend.dart`): load 2 units, save 51; title only
  (`supportsCategory` / `titleRuleProblem` added to the backend
  interface); a 401 expires the token and asks once more
  (`YouTubeChatStore.accessTokenForCall`), a dead grant ends the session
  as everywhere else; new `StreamToolFailure.quotaExceeded`; no current
  broadcast / `liveStreamingNotEnabled` = "Not live on YouTube".
- Service: `getVideoSnippet`, `updateVideoSnippet`; quota meter knows
  `PUT videos` (50). Picker `pickOwnEditableBroadcast`: any non-ended
  broadcast, private and `testing` included, `live` first.
- Entries: options → YouTube "Stream info" (signed in with a channel),
  "Stream info…" on the YouTube mod panel on "You", Combined's own
  YouTube source tab.
- Tests: `youtube_stream_info_test` (service request shapes, the round
  trip keeps every other snippet field incl. a Studio edit since the
  load, 401 retry, dead grant, quota / 400 / 404), sheet test (no
  category, not-live copy), options / Combined tests now expect the
  YouTube row.
- Device check in the batch plan (D3).

## 2026-12-01 - E3 review fixes (curly quotes, switch-window events, later pages)

Independent review of E3; each finding verified in the code, fixed, with
a test that fails on the code before.

- **iOS Smart Punctuation** (`cf6faea9`): iOS types “ ” by default; the parser
  only knew `"`, so `"good game"` and `from:"Big Spender"` matched
  nothing. The parser maps “ ” „ ‟ to `"` (one UTF-16 unit each, so the
  chips' ranges into the typed text hold) and splits on Unicode spaces
  (U+3000 from CJK keyboards, no-break, thin, ...). The search field
  turns smart quotes off (`NativeChatTextField.smartQuotesType`, opt-in -
  the chat input keeps them). Tests in `chat_search_query_test` and
  `chat_search_sheet_test`.
- **Twitch switch window** (`28a77073`): `_switchChannel` selects the new room,
  then `switchChannel` deletes the old subscriptions one by one; until
  they're gone the old channel's clear / purge / delete / AutoMod hold
  events were applied to the new room - and, since E3, marked its session
  history deleted. Found on the way: the own-channel `channel.moderate`
  sub (never re-scoped) applied the own channel's bans / deletes to any
  channel on screen. `ChatMessageDeleteEvent`, `ChatClearUserMessagesEvent`,
  `ChannelModerateEvent` and `AutoModMessageHoldEvent` now carry
  `broadcaster_user_id`; every lifecycle handler drops another room's
  events (`_isCurrentRoom`). Chat messages and notices were already
  routed by their broadcaster. New `twitch_room_guard_test` (payloads
  parsed from Twitch's shape through the store's EventSub callbacks); one
  wiring test had fired a clear for an unrelated room id - fixed to the
  room on screen.
- **Later pages** (`583b275e`): page 2+ comes from the live snapshot taken at
  the start; a row evicted (its delete state leaves with the buffer) or
  dropped by a Kick `/clear` before its page was scanned was listed as a
  normal message. The controller remembers unscanned snapshot rows'
  history entry or removal and lists them with it (`is:deleted` too).
  Tests in `chat_search_controller_test`.
- **Device check:** iPhone with Smart Punctuation on: `"good game"` and
  `from:"Some Name"` find their rows, the chat input still curls quotes;
  a Japanese keyboard's full-width space between operators; Twitch: as a
  mod in a friend's channel, ban someone in your own channel - nothing
  changes in the friend's chat; switch channels while the old one is
  busy (clears / timeouts) - the new channel's chat and search stay
  untouched; a search over a fast chat, wait, "Show older matches" - a
  message deleted before it left the chat shows deleted.
- **Gate** `test/chat`: 2282 passed, 7 skipped, 0 failures, CLEAN.

## 2026-12-01 - E3 follow-up: removed messages stay removed in search

Coordinator: two of E3's "noticed" items are the ban fix's class - a
message a mod removed stayed readable and searchable.

- **Single deletes** (`4de36a2e`): Kick `MessageDeletedEvent`, YouTube
  `messageDeletedEvent`, a YouTube delete from the mod sheet (its poll
  echo is deduped, so it marks itself) and Twitch's `channel.moderate`
  delete only looked at the live buffer. A delete of a message already
  in the session history now marks that copy
  (`ChatHistoryStore.markMessageDeleted`: the room's rows newest first,
  stops at the hit - deletes hit recent rows; an actor learnt later is
  added). Twitch `channel.chat.message_delete` already reached it via
  the author index.
- **`/clear`** (`110fad4e`): Kick's clear drops the buffer, so open
  results kept showing the cleared messages as normal (Twitch's clear
  tombstones its rows - those dimmed already). The search controller
  watches each room's live list: a live result that leaves other than
  by eviction (stores record first, then remove) is marked removed and
  drawn deleted; a channel switch moves the selection first and is left
  alone. Both platforms' `/clear` also mark the room's older history
  rows deleted (`markRoomDeleted` - not an erase; one pass over the
  history per clear), so they don't stay searchable either. The Kick
  store test that pinned "a pre-clear history row stays undeleted" now
  pins the opposite.
- **Tests** (each fails on the code before it): history store
  (`markMessageDeleted` by id / room / actor, `markRoomDeleted`), Kick
  store (delete of an evicted row, clear reaches history), YouTube store
  (poll delete + mod-sheet delete of history rows), Twitch store
  (`channel.moderate` delete of a history row with actor, `/clear`),
  controller (clear marks removed, switch doesn't, eviction isn't a
  removal), sheet (Kick clear with results open draws the row deleted).
- **Device check:** Kick and YouTube: search a word, let the chat run
  past 500 messages, have a mod delete that old message on the site -
  search again: it shows deleted. Kick: with search results open, a mod
  runs `/clear` - the listed rows turn deleted; `/clear`, then search an
  older word - deleted. Twitch: `/clear`, search an older word - deleted.
- **Gate** `test/chat`: 2273 passed, 7 skipped, 0 failures, CLEAN.

## 2026-12-01 - E3: search operators over the session history + Twitch chatters list

Brief: `docs/superpowers/specs/2026-11-30-native-chat-batch.md` E3. Code
`84ba9cee` (search), `4abeb21d` (chatters), `3082d81d` (advisor review
fixes), plus this docs commit.

- **Facts.** Search before: the selected room's live buffer only (or
  Combined's merged timeline), oldest first, every match built on every
  keystroke; `ChatHistoryStore` was read by the user cards only. Its cap
  is 10k-200k rows (default 50k, `kChatHistoryCapMax` 200,000 - verified:
  a 210k feed holds 200,000 and trims 10,000), deleted state frozen at
  eviction. Scan cost over a full 200k history (NAS, debug JIT, 2,000-row
  slices): plain text ~1.2 ms a slice / 122 ms in all, `from:` +
  `is:deleted` 32 ms, `has:link` ~11 ms a slice (17 ms worst) / 1.1 s -
  the URL pattern per row. `is:first-msg`: only Twitch carries the flag
  (IRC `first-msg` via the sidecar, `user_intro`, the recent-messages
  backfill); Kick and YouTube models have none. Get Chatters
  (dev.twitch.tv `reference/chat`, fetched 2026-12-01):
  `moderator:read:chatters` (already in `kTwitchStreamToolsScopes`),
  `moderator_id` = the token's user and the broadcaster or a mod, `first`
  1-1000 (default 100), `after` cursor, `pagination` `{}` on the last
  page, `total` "can change as you page", list updates "with a delay";
  400 incl. "the cursor is past the end of the list because users left",
  401, 403 not a mod, 404; **no 429 documented** (Helix bucket).
- **Search** (`ChatSearchSheet`): scope = the chat on screen - each room's
  live buffer, then that room's session history (`ChatSearchScope`;
  Combined merges its rooms' buffers by time, its history in eviction
  order). Operators (`lib/utils/chat_search_query.dart`, pure, tested):
  `from:` (comma list = any, `from:"Big Spender"`, `@` ignored, whole
  names), `has:link` (the chat's own URL pattern, moved to
  `chat_url_pattern.dart`), `is:first-msg`, `is:deleted`, plain words as
  one phrase (the old behaviour), quoted phrases ANDed; `https://…`,
  `12:30`, `has:emote` stay text. Chips for the operators (✕ takes one
  out of the field), operator hints while the field is empty, a note
  when `is:first-msg` can't match (Kick / YouTube, or Combined's other
  platforms). `ChatHistoryStore.search` (rooms + predicate, newest
  first, `limit` + `maxScan`, a seq cursor found again by binary search -
  survives evictions and erases) under `ChatSearchController`: live rows
  first, then history slices of 500 with a yield once 6 ms are spent,
  100 matches a page, "Show older matches", "Searching older messages… N
  looked at", the end line says when the cap dropped older rows.
  Results while the buffers move: no new rows (a ↻ searches again), the
  history part stops at the seq it started from (a row evicted after the
  start isn't listed twice), a live result that gets evicted takes its
  history entry (Twitch forgets the live delete state with the row),
  erases drop results, a later purge redraws. **Eviction-frozen state:**
  `ChatHistoryStore.markDeleted` now lets a Twitch purge (timeout / ban /
  `clear_user_messages`) and a `message_delete` of an evicted row (the
  event names its author), and Kick / YouTube bans, reach retained rows -
  for search and the user card's snapshot (Kick / YouTube cards still
  draw the model's own flag). A Kick / YouTube single delete of an
  evicted row stays as it was. Tap: a row still in its buffer (checked
  at tap time) closes the sheet and jumps there (E1's jump, generalised:
  `showChatMessageRoom` / `requestJumpTo`, Combined focuses the platform,
  the WebView ask shared as `confirmNativeChatEngine`); an older one
  opens the chatter's card over the results.
- **Chatters:** "Viewers → Chatters…" in the channel mod sheet (own
  channel and moderated ones, Combined's Twitch tab), "Sign in again for
  the chatters list" on a token from before the bundle, no row where you
  can't moderate. `TwitchChattersService` / `TwitchChattersController` /
  `LiveTwitchChattersBackend` (refreshing token, a 401 refreshes once;
  room + generation checked after the await; pages deduped by id),
  `TwitchChattersSheet`: "1,834 in chat", name filter over the loaded
  rows ("Showing the 1,000 loaded of 1,834 - the filter looks at loaded
  names only"), Load more, a row opens the user card; empty ("Nobody in
  chat right now" + the delay), 403 "Not a moderator here", 401 "Sign in
  again", 429 "Too many requests" + Try again, a stale cursor "People
  left while the list loaded" + Reload.
- **Fix found on the way:** `dimmedChatContentSpans` rebuilt a link's
  `WidgetSpan` without its baseline - every deleted message with a link
  failed to build (assert; all three platforms). Regression test in
  `kick_chat_message_row_test`.
- **Review fixes** (advisor pass, `3082d81d`): a full page with chips
  overflowed a 320 pt sheet by 29 px (results now take what the header
  leaves; shot with 130 matches, keyboard up and down); "Show hidden
  messages" lost its dimming in the rewrite (the Combined search test
  caught it); a bare `from:` from the hint chip searched the literal
  text; Combined's merge held a room back behind a row without a time;
  a room without a key (nothing selected) could call `selectChannel('')`
  - it opens the card now. Session history copy names search.
- **Behaviour change:** search reads rows through the mentions view's
  `contentOf` - YouTube membership / sticker / author-less events no
  longer match (they did by their display text before; Kick system rows
  were already left out).
- **Taste calls:** search scope is the chat on screen (not every
  buffered room - the user card, which the tap opens, is per room too);
  results are a snapshot (no rows sliding in under the reader); no long
  press on results; `from:` matches whole names; chatters filter is
  local; no chatters entry in the stream info sheet.
- **Tests:** `chat_search_query_test` (23, replaces
  `chat_search_helper_test`), `chat_search_controller_test` (14, fake
  source: paging, slices + frame budget, cancel, double listing,
  eviction / erase / purge while open, hidden counting),
  `chat_history_store_test` (+7: search paging, maxScan, rooms, cursor
  across evictions / erases, markDeleted), store wiring in the Twitch /
  Kick / YouTube store tests, `chat_search_sheet_test` (+6: hints / chips,
  live + history pages, `from:` + `is:deleted` on retained rows, Kick
  first-msg note, card for an old row, jump for a buffered one),
  `twitch_chatters_test` (19: request, last page `{}`, empty channel,
  401 retry, 403, 400 with a cursor, 429, controller paging / dedupe /
  filter / stale answers), `twitch_chatters_sheet_test` (9),
  `channel_mod_sheet_test` (+3). Shots
  `tool/widget_shots/chat_search_shots_test.dart` and
  `chatters_shots_test.dart` (phone, 320 pt, tablet) - looked at,
  deleted; the empty state sat left on tablet (fixed), the deleted-link
  crash above came from them.
- **Deviations:** no 429 is documented for chatters (generic wording);
  no fresh-context review agent (no background agents on the NAS this
  run - an advisor pass instead); the 200k timing ran once as a
  throwaway test, not in the suite; a few single test files ran with
  plain `flutter test -j 1` to read an error (the gate hides it);
  `ChatSearchSheet.initialQuery` exists for the shots (usable for a
  pre-filled search later).
- **Noticed, not fixed:** a Twitch live result keeps the instance it was
  found with if the IRC first-msg flag lands after the search (the
  FIRST MESSAGE frame shows after ↻) - left as is (coordinator).
- **Device check:**
  - Search: a long session (or Session history set to 10k and a busy
    chat) - a word from an hour ago is found below the live rows, "Show
    older matches" pages, the scan doesn't stutter the sheet (try
    `has:link`); tap a recent result - the sheet closes and the row
    flashes; tap an old one - the card opens over the results.
  - `from:` with a Twitch login and a display name, a YouTube name with
    spaces in quotes; `is:first-msg` on Twitch (a first-timer's row), the
    note on Kick / YouTube; Combined with two platforms.
  - Ban / time out someone whose older messages left the buffer -
    `from:them is:deleted` lists them, their card shows them deleted
    (Twitch; Kick / YouTube in search).
  - Results open while the chat runs fast: rows keep their deleted
    marks after they leave the buffer; a channel removed meanwhile drops
    its results.
  - Chatters: as broadcaster and as a mod in a friend's channel - count
    near twitch.tv's, filter, Load more past 1,000 in a big channel, a
    row opens the card; a session from before the update -> "Sign in
    again for the chatters list"; Combined's Twitch tab; a channel you
    were just unmodded in -> "Not a moderator here".
- **Gate** `test/chat`: 2267 passed, 7 skipped, 0 failures, CLEAN (load-flake retries only; run after the review fixes).

## 2026-12-01 - E2 review fixes (stale vote, short panes, banner slots)

Independent review of E2; each finding verified, fixed, with a test that
fails on the old code.

- **Stale vote stuck** (`49c6bce7`): a prediction locked in the app,
  resolved on twitch.tv while the socket was down, then a newer one ran
  and ended - every read saw only the newest (ended, never seen running,
  ignored), so the old one stayed current: "pick the winner", failing
  actions, no form until a restart (polls alike). Helix lists newest first
  ("descending order of start time" / "most recent prediction is first",
  re-checked) and runs one at a time, so `load()` now drops the held vote
  when the newest is another one or none - only if it's still the one held
  when the read went out (a begin / create answer meanwhile wins); not
  marked ended.
- **Banner slots keyed** (`bd6da57a`): the `Positioned` slots had no keys,
  so a prediction banner appearing or a result dismissed remounted the
  expanded poll banner collapsed.
- **Short panes** (`0734868b`): the slot was bottomless with details
  capped at 45 % of the screen - in a ~300 pt streaming-mode pane the
  prediction's Lock / Pick / Cancel under a poll fell off the clipped
  edge. The slot runs to the pane's bottom (an `Align` keeps taps outside
  the card for the timeline) and the details take what's left under the
  line (`Flexible`, scrolling) - the pane bounds it, no separate
  `LayoutBuilder` needed. Shots (streaming-mode pane, landscape, 320 pt)
  looked at, deleted.
- **Gate** `test/chat`: 2186 passed, 7 skipped, 0 failures, CLEAN.
  Analyze: 0 new issues (564 total, as before E2).
- **Device check:** streaming mode on a phone with a poll and a
  prediction running: expand the prediction - Lock / Pick the winner /
  Cancel reachable; landscape too. Leave a prediction locked, background
  the app, resolve it on twitch.tv and run + end another one there, come
  back - the banner clears and the form shows.

## 2026-12-01 - E2 (2/2): Twitch predictions

Brief: as E2 (1/2). Code `29f6b8ec` (service, controller,
`channel.prediction.*`), `1b0e5299` (sheet, banner, entry rows, shots
spec), plus this docs commit.

- **Facts** (dev.twitch.tv `docs/api/reference/predictions`, "Running a
  Prediction", EventSub `reference/prediction`, fetched 2026-12-01):
  broadcaster token only, `channel:manage:predictions` covers create /
  end / get; "partners and affiliates only". Create: title <= 45, 2-10
  outcomes <= 25, **`prediction_window` 1-1800 s** (the brief said
  30-1800; the reference says minimum 1 - the check accepts 1-1800, the
  form offers 30 s, 1, 2, 5, 10, 30 min); one at a time until resolved or
  canceled (a LOCKED one blocks). 400s: field list, too long, AutoMod,
  **"The broadcaster must have Channel Points enabled."**, one already
  running; 401; **429 listed without text**; **no 403 documented** (a
  non-Affiliate presumably gets the Channel Points 400 - worded for
  Affiliates / Partners; device check). End (PATCH): RESOLVED (requires
  `winning_outcome_id`), CANCELED (refund), LOCKED; 400 "...current status
  must be ACTIVE or LOCKED" / "...must be ACTIVE" (lock); 403 another
  broadcaster's; 404 prediction or outcome. Not resolved in 24 h: Twitch
  refunds. Helix: upper-case status / colors (BLUE / PINK - two outcomes
  blue + pink, more all blue), `winning_outcome_id` null unless RESOLVED,
  `created_at` + `prediction_window`. EventSub begin / progress / lock /
  end v1: condition `broadcaster_user_id`, `channel:read:predictions` or
  `channel:manage:predictions`, cost 0; begin has no counts; begin /
  progress `locks_at`, lock `locked_at` (its totals may miss the last
  predictions - end has the final ones); end status lower case
  `resolved` / `canceled`, `winning_outcome_id` **""** on a cancel;
  `top_predictors[].channel_points_won` null until resolved.
- **UX:** channel mod sheet on the own channel: "Polls & predictions" with
  Poll… and Prediction… (each names the running one). Sheet: same access
  states as polls (old token -> "Sign in again for predictions"; not
  Affiliate -> explanation, no form); form: question (45), 2-10 outcomes
  (25 each; with two, a blue / pink dot like Twitch), "Open for
  predictions" chips, a line on how it works; running: outcome bars in
  Twitch's colors with "65% · 182,400 pts · 48", "79 predictors · 278,650
  points · locks in 1:24", Pick the winner (outcomes turn into buttons, a
  confirm "\"X\" won? Twitch pays the Channel Points out ... can't be
  undone"), Lock (active only, no confirm - nothing is lost), Cancel and
  refund (confirm); locked: "locked - pick the winner or cancel (Twitch
  refunds after 24 h)". Chat banner under the poll's, both above the pins:
  "Prediction <question> 1:24", locked "pick the winner", then
  "Prediction ended <winner> won · N points" / "Cancelled - points
  refunded" with ✕; expanded: bars + Cancel / Lock / Pick the winner.
  Taste calls: Lock without a confirm; Resolve offered while active too
  (Twitch allows it); percentages by points (by users when no points
  were spent).
- **Code:** `TwitchPrediction` (`types/classes/twitch/`),
  `eventsub/channel_prediction_event.dart`, `TwitchPredictionService`,
  `TwitchPredictionBackend` / `LiveTwitchPredictionBackend`,
  `TwitchPredictionController` + `TwitchPredictionDraft` on the E2 (1/2)
  base; EventSub `onPredictionEvent` (four own-channel subs on the vote
  list), store `predictionEvents` (only with the scope); GetIt lazy
  singleton; `TwitchVoteBannerStack` takes both controllers;
  `dialogs/twitch_vote_entry_rows.dart` replaces the poll-only row.
- **Tests:** `twitch_prediction_service_test` (requests, the reference's
  answers verbatim, create / end 400 variants, 403, 404, 429; real store:
  scope gate, refresh + retry, Channel Points 400 not retried, only own
  events forwarded), `twitch_prediction_eventsub_test` (the four payloads
  parsed + dispatched, "" winner on cancel, malformed / non-final end
  dropped, merge order, subscription bodies, channel switch, dispose),
  `twitch_prediction_controller_test` (access, LOCKED from a read, event
  sequence, overdue lock, start / lock / resolve / cancel bodies, late
  lock re-reads, Channel Points text, stale resolve),
  `twitch_prediction_draft_test`, `twitch_prediction_ui_test` (no form
  for old token / non-Affiliate, limits, 10 outcomes, start, locked ->
  pick -> confirm pays out, cancel confirm, poll + prediction stacked two
  steps above the pins, lock clock, locked line, result + ✕): 39 passed. Shots
  `tool/widget_shots/twitch_prediction_shots_test.dart` (form, limits,
  running, locked + pick, result; poll + prediction + pin, expanded,
  locked, result at phone / 320 pt / tablet) - looked at, deleted; the
  banner's buttons stacked one per line (Wrap with full-width buttons)
  and the Start pill spanned the sheet - fixed.
- **Review fixes** (advisor pass, `b14f4ed2`): the banner stack always
  returns its Stack (a vote starting / ending swapped the root and
  remounted the timeline - scroll, pin tuck, row fades); both sheets tick
  their running clock (the controller doesn't notify on time); the first
  session sync and the sheet's read run after the frame (they notify at
  once - the closing mod sheet's rows were marked dirty mid-build, caught
  by the new mod sheet test); a poll read back as ARCHIVED says "ended"
  (Twitch archives every poll shortly after it ends); an expanded
  prediction banner stays open when it locks; the Start pill sizes to its
  label. New tests: live wiring on the real store (pre-bundle sign-in,
  sign-in again with the bundle -> poll subscriptions + the open
  controller ready after the reconnect), mod sheet rows on the own channel
  only + Poll… opens the sheet, the Twitch view's banner on the own
  channel only, a stable timeline mount, the sheet clock.
- **Deviations / not done:** no fresh-context review agent (no background
  agents on this run); an advisor pass instead. Gate `test/chat` after
  the fixes: 2176 passed, 7 skipped, 0 failures, CLEAN (load-flake
  retries only). Analyze: 0 new issues. No stream info sheet entry (taste: that sheet is
  title / category / marker / raid). Top predictors are parsed but not
  shown.
- **Device check:**
  - Pre-update session: Prediction… -> "Sign in again for predictions".
  - Non-Affiliate: the explanation, no form; if a form shows anyway
    (the type read failed), note Twitch's real answer to the create.
  - Affiliate: start (2 outcomes: blue / pink; 3+: all blue), viewers
    predict -> bars and the lock clock; let it lock on its own -> "pick
    the winner"; Lock early from the banner; Pick the winner -> payout on
    twitch.tv; Cancel and refund -> refunds on twitch.tv.
  - Start one on twitch.tv -> banner appears; leave one LOCKED, kill and
    reopen the app -> the banner still asks for a winner; try a new one
    while locked -> "already running".
  - A poll and a prediction at once: both banners above the pin, phone,
    320 pt, tablet; Combined with the own Twitch source.

## 2026-12-01 - E2 (1/2): Twitch polls

Brief: `docs/superpowers/specs/2026-11-30-native-chat-batch.md` § Batch E,
E2. Code `705d8c47` (service, vote controller, `channel.poll.*`),
`0c856cbb` (sheet, banner, shots spec), plus this docs commit.
Predictions follow as the second set.

- **Facts** (dev.twitch.tv `docs/api/reference/polls`, "Running a Poll",
  `docs/api/reference/users`, EventSub `reference/poll`, all fetched
  2026-12-01): every call's `broadcaster_id` must be the token's user -
  broadcaster only (the guide's "moderators or editors can manage polls"
  is twitch.tv; the API has no moderator variant). `channel:manage:polls`
  covers create, end and get. Create: title <= 60, 2-5 choices <= 25,
  duration 15-1800 s, optional `channel_points_voting_enabled` +
  `channel_points_per_vote` 1-1,000,000; one poll at a time. 400s: the
  field list, title / choice too long, AutoMod, Channel Points not enabled,
  "already has a poll that's running"; 401 id / token / scope / client id;
  **403 "The broadcaster is not a partner or affiliate."** End (PATCH):
  `TERMINATED` (results stay in chat a while) / `ARCHIVED` (gone from
  chat); 400 "To terminate the poll, its status must be ACTIVE."; 403
  another broadcaster's / deleted (MODERATED); 404. Get: newest first, 90
  days, `ended_at` absent while ACTIVE; statuses ACTIVE, COMPLETED,
  TERMINATED, ARCHIVED, MODERATED, INVALID. **No 429 is documented for
  polls** - a 429 is the Helix bucket (800 points / minute per user and
  client), worded generically. `GET /users` `broadcaster_type`:
  `affiliate`, `partner` or `""`. EventSub `channel.poll.begin` /
  `.progress` / `.end` v1: condition `broadcaster_user_id`; a user token
  with **`channel:read:polls` or `channel:manage:polls`** (manage is
  enough - verified); cost 0. Begin's choices carry no counts; progress
  fires as users vote; end's status is **lower case** (`completed`,
  `terminated`, `archived`) and "you can receive two notifications for the
  same poll" (completed / terminated, then archived with the same counts;
  archived alone when archived while running). `bits_voting` is "Not
  supported".
- **UX:** "Poll…" (or "Poll running: <question>") under a "Polls" header
  in the channel mod sheet, own channel only (standalone and Combined's
  Twitch tab) - opens the poll sheet on the chat view. Sheet: old token ->
  "Sign in again for polls" (chat untouched); not Affiliate / Partner ->
  "Twitch polls are for Affiliates and Partners…", no form; else the form
  (question with counter, 2-5 choice rows with counters and remove,
  duration chips 15 s - 30 min, default 2 min, "Viewers can buy extra votes
  with Channel Points" + points per vote) - Start stays dim and says what's
  missing, each problem on its line, Twitch's refusal worded under Start;
  a running poll shows its shares, "N votes · 1:35 left", End poll / Remove
  from chat (both confirm); the last result sits above a fresh form. Chat:
  a one-line glass banner over the own Twitch timeline (and Combined with
  the own Twitch source) - "Poll <question> 59% · 1:35" - stacked above
  the pinned message(s) (`TwitchVoteBannerStack`, the pins move one step
  down); tap expands to the shares + Remove / End poll; when it ends
  "Poll ended <winner> won with 59%" (or a tie / no votes) with a ✕. No
  tuck: a running poll is at most 30 min and is the thing to watch. Taste
  calls: blank choice rows are left out (like the YouTube poll form);
  lengths counted in code points (Twitch's counting is undocumented - its
  400 is worded); no stream info sheet entry (that sheet is title /
  category / marker / raid and already long).
- **Code:** `TwitchPoll` + `TwitchVote` (`lib/types/classes/twitch/`),
  EventSub parsing in `eventsub/channel_poll_event.dart`,
  `TwitchPollService` + shared `twitch_vote_common.dart` (failure kinds,
  classifier, broadcaster type), `TwitchVoteBackend` +
  `TwitchStoreVoteAccess` mixin (refreshing token, one retry after a 401,
  resync = the store's `chatConnectedAt`), `TwitchVoteController`
  (generic: session / scope bound, eligibility, merge by id and stage,
  result only for one seen running, dismissed stays dismissed, re-read on
  reconnect and once 5 s past the deadline, "already running" /
  "must be ACTIVE" / removed / not found re-read), `TwitchPollController`
  + `TwitchPollDraft` (`lib/utils/stream_info/`); GetIt lazy singleton
  created by the banner stack / the sheet (the Twitch store is up then).
  EventSub: `onPollEvent`, three own-channel subs created per session,
  untouched by a channel switch, deleted on dispose; `twitch_chat.dart`
  only routes (`pollEvents`, set only with `channel:manage:polls`). A
  sign-in again reconnects EventSub, so the subscriptions and the
  controller's scope reset follow it.
- **Tests:** `twitch_poll_service_test` (requests and the reference's
  answers verbatim, every 400 variant, 401, 403 create vs end, 404, 429,
  5xx, transport, non-JSON body, broadcaster type; real store: scope gate,
  refresh + retry, second 401 keeps the session, no retry on a 503, own
  id everywhere, only own polls forwarded), `twitch_poll_eventsub_test`
  (the reference's begin / progress / end payloads parsed and dispatched,
  malformed dropped, subscription bodies, none without callback, survives
  a channel switch, deleted on dispose, merge order),
  `twitch_poll_controller_test` (access matrix, reads, resync, overdue,
  event order, double end, Remove, new poll clears the result, foreign /
  signed-out events, write matrix incl. every refusal, stale answers),
  `twitch_poll_draft_test` (every limit at and past its edge),
  `twitch_poll_ui_test` (sheet states, form, limits, refusal, End
  confirm, banner offset / clock / expand / dismiss, other channel): 76
  passed. Shots `tool/widget_shots/twitch_poll_shots_test.dart` (form,
  limits, refused, running, last result, not Affiliate, old sign-in,
  banner over a pin, expanded, result at phone / 320 pt / tablet) - looked
  at, deleted; duration chips stretched full width and "Add choice"
  centered - fixed.
- **Deviations / not done:** no fresh-context review agent (no background
  agents on this run). Moderators can't run polls from here (the API is
  broadcaster-token only).
- **Device check:**
  - Pre-update Twitch session: chat unchanged; channel mod sheet → Poll…
    → "Sign in again for polls"; after the device flow the form shows
    without reopening the chat.
  - A non-Affiliate account: the explanation, no form.
  - Affiliate: start a poll (2 and 5 choices, 15 s and 30 min, extra
    votes on) - it shows in your chat on twitch.tv; the banner shows the
    clock and live shares as viewers vote; End -> results stay on
    twitch.tv, the banner says "Poll ended …"; Remove -> gone on twitch.tv.
  - Start one on twitch.tv (or a bot) -> the banner appears; trying to
    start another here -> "already running" and the sheet shows it.
  - Kill the app mid-poll and reopen -> the banner is back.
  - Extra votes with Channel Points off -> the Channel Points text; a
    word AutoMod blocks -> the AutoMod text; note Twitch's real 400
    wording (does the loose match catch it?).
  - Combined with your own Twitch source: banner above the pins; another
    Twitch channel on screen: no banner, no Poll row.
  - Phone, 320 pt, tablet.

## 2026-12-01 - E1 review fixes

Independent review of `42f209f9..3bf1a6f8`; each finding verified and
fixed with a test that fails on the old code.

- `7d2b383f` **YouTube stayed paused:** Combined → Twitch mention
  (`focus(Twitch)` pauses YouTube) → a YouTube mention from the combo
  (`focus(YouTube)`): `_pauseBackground(except: YouTube)` returned early
  and `selectChannel` early-exited on the same channel. It resumes YouTube
  now (Twitch / Kick are never paused).
- `5c147e3a` **Open sheet missed Twitch deletes:** the rows' rooms were
  built in the lazy item builder, untracked by the Observer - deletes /
  clears (only `lifecycleVersion`) never redrew. Built in the Observer
  body now.
- `39800651` **Combined bar dropdown:** `Flexible` + `Spacer` gave the type
  dropdown half the leftover room (~105 pt at 390 pt, not the 160 the
  follow-up claimed). `Expanded` + `Align` now; width test at 288 / 358 /
  398, shots at 320 / 390 / 430.
- Gate `test/chat`: 2181 passed, 7 skipped, 0 failures, CLEAN.
- **Device check:** Combined (Twitch + YouTube): tap a Twitch mention,
  then from the Twitch bar's @ a YouTube mention of the combo - YouTube
  chat keeps updating. With the sheet open, a mod deletes a listed Twitch
  message - the row dims. Combined bar on a 390 pt phone: "Combined"
  readable next to @ / shield / options.

## 2026-12-01 - E1 follow-up: saved engine, 320 pt bar, store wiring

Coordinator follow-up to E1's "noticed" list.

- **Saved engine:** a tap no longer writes `SelectedChatEngine`. Trace:
  the engine switch is global, so the @ tile shows with the engine on
  WebView only in Combined (native-only); a tap there lands in a
  platform's own chat, which would be the WebView. Choice: ask, don't
  switch for the session (a session-only engine would need every reader
  of the setting - bar, chat views, Combined - to know about it). The
  sheet asks "Open in native chat?" (Cancel changes nothing; the action
  sets Native - the user's own choice, undone with the bar's switch).
  `showChatMentionRoom` never touches the engine.
- **320 pt bar:** one rule for every platform and Combined: the channel
  / chat-type dropdown keeps `kChatBarDropdownMinWidth` (160 pt) and the
  @ is a tile only where it fits next to the other tiles (and a signed-out
  pill's full text); else it folds into the options - the count on the
  options tile, a "Mentions & highlights (N new)" row at the top of the
  options sheet (`chatMentionsPlacement`). Replaces the hide rule, so
  anonymous Kick readers on phones keep an entry. The shield fit is two
  tiles again. Shots 320 / 390 for Twitch, YouTube, Kick signed in and the
  options sheet looked at, PNGs deleted.
- **Wiring:** `main.dart`'s `_chatStoreCreated` moved to
  `lib/utils/chat_store_hooks.dart` (`notifyChatStoreCreated`, now
  skipping stores that aren't registered); a test registers lazy
  singletons like `main.dart` and shows the mentions store attaching to a
  chat store created after it, without creating one.
- **Left as is (noted):** rows from a Twitch channel not on screen draw
  @mentions without the chatter's color - the store keeps the selected
  room's colors only.
- **Tests:** `chat_mentions_sheet_test` (WebView: dialog, Cancel keeps
  engine / type / channel, confirm switches and shows the room; native:
  no dialog; `showChatMentionRoom` leaves the engine), `channel_mod_entry_test`
  (dropdown >= 160 pt at 288 / 320 / 400 / 800, the @ folds at 288 and the
  options sheet shows its row), `chat_mentions_store_test` (wiring).
  Touched tests 83 passed. Gate `test/chat`: 2056 passed, 7 skipped, 0 failures, CLEAN.
- **Device check:** Combined with the engine on WebView: tap a mention ->
  "Open in native chat?"; Cancel stays, the action opens it and the bar's
  switch shows Native. A 320 pt phone (iPhone SE 1st gen / small Android):
  channel names readable, the count on the options tile, Mentions row at
  the top of the options.

## 2026-11-30 - E1: Mentions & highlights view

Brief: `docs/superpowers/specs/2026-11-30-native-chat-batch.md` § Batch E,
E1. Commits `29f47f5b` (shared match rule), `3b0018ff` (buffered-room
reads, channel-aware `ChatRowContext`, eviction listener), `66a9bb71`
(`ChatMentionsStore`), `5f6ac42c` (Kick row context fix), `9363c486`
(timeline jump), `46cc39ee` (sheet, @ tile, tap / long press),
`05df11f6` (320 pt pill + empty-state polish from the shots), plus docs.

- **What:** an @ tile in the native chat bar (Twitch, YouTube, Kick,
  Combined; phone and tablet) with a badge of matches since the sheet
  was last opened. The sheet lists, newest first and across platforms,
  every buffered message that names the user or matches a highlight
  keyword / highlighted user - each in its platform's own row with its
  own room's facts, under platform icon, channel name and time. Filters
  All / Mentions / Highlights, plus a platform filter when rows come from
  more than one platform. Empty: highlighting off (link to options →
  Highlights), not signed in anywhere (keyword / user highlights still
  work), nothing yet.
- **Source:** only what the stores already buffer - no connection, quota
  or scope. Facts from the code, not the platforms: every store is live
  for its **selected** room only; other rooms are snapshots kept from the
  last switch (Twitch also files EventSub rows that land mid-switch).
  So the list covers the selected rooms live and earlier rooms as they
  were left. Own messages and what the chat hides (ignored users, mute
  words in hide mode) stay out; Kick system rows and authorless /
  non-message YouTube events too.
- **How:** `ChatHighlightRules` / `chatHighlightMatch` - one rule for the
  rows' wash and the list (rows refactored onto it, unchanged). The store
  observes each live `ObservableList` and matches a row once (switch-back
  re-adds are skipped by identity); a full rescan only on attach and on
  a highlight / filter setting or sign-in change. Removals: cap
  evictions, removed channels and sign-out wipes come through
  `ChatHistoryStore`'s new `ChatBufferEvictionListener` (also for the
  snapshots); anything else leaving a live list (Kick `/clear`) is
  checked against `bufferedRooms()` after the mutation - a switch only
  moves rows. Badge = set of unread keys (eviction can't make it drift).
- **Tap:** shows the room (Twitch own channel = `selectChannel(null)`);
  in Combined a combo source **focuses** its platform (combo kept, "↩
  Combined"), any other room leaves Combined through the new
  `CombinedChatStore.leaveFor`, which waits for the restore - switching
  the type alone let the async restore switch the room back after the
  tap (test with a 40 ms EventSub move fails without it). Then the
  timeline scrolls to the row and flashes it if it is still buffered
  (`ChatMessageJump`: one helper used by the Twitch / Kick / YouTube
  views - the Combined view never gets a jump, a tap always lands in a
  platform view; walks the lazy list from the built rows, unpins and
  holds scrollback; the request waits up to 10 s for a Twitch restore,
  dies with its row). The global engine flips to Native if it was WebView
  (a Combined user can have it on WebView). **Long press:** the
  platform's mod sheet only in the room the platform shows (mod actions
  act on the selected room), else Copy; no Reply from the list.
- **Taste calls:** newest first; history rows listed but not counted; the
  sheet marks read on open and close; signed out, the cluster takes
  the whole row when no channel dropdown shares it (the @ stays at
  320 pt); with Kick's dropdown beside the sign-in pill (anonymous Kick
  reading) the @ hides below ~412 pt - at 320 it truncated the pill to
  "Connec", at 390 shrank its text (`05df11f6` said "from 375 pt":
  wrong, corrected in the follow-up); no tablet
  side pane (the same sheet).
- **Tests:** `chat_highlight_helper_test` (match kinds),
  `chat_row_context_test` (other-room factories), `chat_mentions_store_test`
  (Twitch / Kick / YouTube arrivals with room facts, own / history /
  hidden rows, settings rescan, switch away and back keeps list and badge,
  cap eviction, removed channel, logout, Kick `/clear` drops only that
  room, tombstone swap, jump request lifecycle; a mutation that drops rows
  on any removal fails 5 of them), `chat_message_jump_test` (scrolls a row
  far up into view, leaves the bottom, the next arrival doesn't pull back,
  other room / expired requests, a request made before the view mounts), `chat_mentions_sheet_test` (mixed rows +
  filters, empty states, Copy-only long press off the selected room,
  badge count + clear, a tap through the sheet, tap → other platform, Twitch own channel, Combined
  focus and leave), `channel_mod_entry_test` (three tiles). Widget shots
  `tool/widget_shots/mentions_shots_test.dart` (sheet, three empty
  states, bar with badge, Kick signed out; phone / 320 / tablet) looked
  at, PNGs deleted. Gate `test/chat`: 2045 passed, 7 skipped, 0 test failures; `youtube_emoji_ui_test` failed only to load (runner flake, 3 attempts) and passed alone (6) - 2051 passed in all.
- **Deviations:** no fresh-context review agent (no background agents on
  the NAS); no Reply action in the list; anonymous Kick readers on
  phones under ~412 pt have no @ entry on the Kick bar (other platforms'
  bars and tablets keep it).
- **Device check:**
  - Signed in on Twitch + Kick (+ YouTube): someone writes your name in
    each → the @ badge counts them, the sheet lists them with channel
    and time; opening clears the badge.
  - Add a keyword: older buffered matches appear without raising the
    badge; remove it → they go.
  - Switch to another channel and back: list and badge unchanged. A
    mention in a channel you switched away from opens that channel and
    flashes the row; in a busy chat (500+ rows since) it's gone from the
    list.
  - Twitch own-channel mention while viewing another channel: lands on
    "You", the mod shield behaves as on your own channel.
  - Combined: a mention in a combo source → that platform's view on the
    combo channel with "↩ Combined", scrolled to it; a mention from a
    channel outside the combo → Combined is left, the chat stays on that
    channel (not the pre-combo one).
  - Long press: mod sheet for the channel on screen, Copy for another.
  - Highlighting off (no self mentions, no keywords / users): "Highlighting
    is off" → Highlight options opens the page.
  - Kick read anonymously with a keyword set: matches listed while signed
    out; phone signed out on Kick with channels: the sign-in pill keeps
  its text (no @ below ~412 pt); Twitch / YouTube signed out keep the @
  at 320 pt.
  - Tablet: same sheet, centered.

## 2026-11-30 - D1 follow-up: Kick stream tools scopes on demand

Coordinator decision after the D1/D2 review: Kick's docs don't say
whether its authorize page refuses a scope the app registration lacks -
if it does, requesting `kKickStreamToolsScopes` in every sign-in would
break every new Kick sign-in (store users until the owner enables them,
bring-your-own apps for good).

- **Change:** the everyday Kick sign-in asks for `kKickChatScopes` only
  again (records it in `requestedScopes`). The stream info sheet's Kick
  tab offers **"Allow stream tools"** (no sign-out any more): it opens
  the setup sheet in a stream tools mode ("Allow Kick stream tools") whose
  sign-in asks for both bundles next to the stored session -
  `authState` stays signed in, chat keeps working, the selected channel
  ("You" included) stays. Failure (Kick's `?error=`, exchange / host
  failure, a grant without the chat scopes): the old session is kept, the
  setup sheet shows the reason, the stream info sheet says "Allowing
  stream tools didn't finish: … You're still signed in and chat works as
  before." A grant with the chat scopes but without the stream ones is
  stored and explained ("Kick approved the sign-in but left out changing
  your stream info …", then "Allow stream tools again"). Replacing the
  session revokes the old access token. Leaving the setup sheet half way
  clears the pending state. An upgrade whose identity lookup fails
  (offline blip, Kick 5xx) keeps the stored user id / name / own slug
  instead of saving nulls (final review 2026-12-01: "You" would have
  vanished until the next full sign-in). Device check: after a full
  stream tools grant, send a message and force a refresh ~1 min later -
  the old-token revoke must not end the new session.
- **Code:** `KickAuthService.authorizeUrl(session, {scopes})`,
  `KickChatStore.beginLogin({streamTools})` + `streamToolsUpgrade` /
  `streamToolsUpgradeError` (plain MobX `Observable`s, no codegen; the
  `beginLogin` wrapper in `kick_chat.g.dart` edited by hand to the
  generator's shape - no build_runner run on the NAS),
  `showKickSetupSheet(context, {streamTools})`, stream info panel copy.
  Fixes D1's noted issue: "You" no longer moves to another channel.
- **Tests:** `kick_auth_service_test` (plain URL has no stream scopes,
  the on-demand URL has them), `kick_chat_store_test` (plain sign-in asks
  / records chat scopes only; on-demand: asks for both, session kept
  while out, replaced + old token revoked, selection kept; Kick
  `?error=invalid_scope` and a failed exchange keep the session and
  chat; dropped stream scopes stored + not granted, chat works; a grant
  without chat scopes keeps the old session), `channel_mod_panels_test`
  ("Allow stream tools" opens the setup sheet's stream tools mode, never
  signs out, leaving it clears the pending state), `stream_info_sheet_test`
  copy. Gate `test/chat` + Kick auth persistence: 2025 passed, 7 skipped, 0 failures.
- **Device check (replaces D1's Kick sign-in items):** a fresh Kick
  sign-in works and asks Kick for the chat permissions only; Stream info
  → "Allow stream tools" → approve: title / category load, chat never
  signed out, "You" still selected; with the app registration lacking the
  scopes: either Kick's error page (sheet says it didn't finish, chat
  works) or the "left out" text; cancel half way: nothing changes.

## 2026-11-30 - D2: Twitch raid (stream info sheet)

Brief: `docs/superpowers/specs/2026-11-30-native-chat-batch.md` § Batch D,
D2. Code `84abda40` (service, backend, `channel.raid`), `137acdfd`
(controller + sheet), `f5a0bc0b` (shots spec, Done alignment), plus this
docs commit.

- **Facts** (dev.twitch.tv reference + EventSub reference, fetched
  2026-11-30): `POST /helix/raids?from_broadcaster_id=&to_broadcaster_id=`
  (`channel:manage:raids`, from = token's user; 200 `data[0].created_at`,
  `is_mature` deprecated / always false). The 200 only means *requested*:
  the raid happens on **Raid Now** (Twitch's own UI pops up in the chat)
  or when the **90-second countdown** ends. 400: blocked by the target /
  target doesn't accept raids from this broadcaster / too many viewers /
  from = to / an invalid id (prose, wire wording undocumented); 401 id /
  token / scope mismatch; 404 target not found; 409 already raiding; 429
  over **10 requests in 10 minutes**. `DELETE /helix/raids?broadcaster_id=`
  - only until Raid Now / the countdown's end; 204; 404 = no pending raid.
  No documented answer for a raider who isn't live, and Helix can't list a
  pending raid. `channel.raid` v1: condition `from_broadcaster_user_id`
  **or** `to_broadcaster_user_id` (both = the request fails), no
  authorization (cost 0 for the token's own user), fires when viewers are
  sent (Raid Now or countdown) - not on create / cancel, and "only for
  raids that it alerts the target channel about"; event has the target's
  id / login / name and `viewers`.
- **UX:** Twitch tab of the stream info sheet (options → Twitch → Stream
  info, and "Stream info: title, category, markers, raid…" on the own
  channel's mod panel), broadcaster-only by construction (own channel).
  While live (D1's live state): search channels (Helix Search Channels,
  live first, own channel left out), pick, inline confirm ("Raid X?
  Twitch counts down 90 seconds … Your stream keeps running until you end
  it - a raid doesn't stop OBS"; an offline target gets "Twitch may
  refuse"), Start raid (spins, Back hidden). Pending: "Raiding X - Twitch
  sends your viewers in about 1:13" ticking, Raid Now hint, Cancel raid.
  `channel.raid` -> "Raid sent: N viewers went to X"; countdown over
  without it -> "should have gone out" (no event isn't a failure); cancel
  204 -> "Raid cancelled - nobody was sent"; cancel 404 -> "No raid was
  waiting … already went out or was cancelled on twitch.tv" (not logged).
  409 -> "A raid is already waiting on Twitch" with Cancel (works
  whoever started it). A transport failure on start says the raid may
  have started; a retry's 409 shows it. Offline / unknown live state:
  the reason + "Check again" (`StreamInfoController.refreshLive`, re-reads
  live only, drafts stay). Pre-bundle token: the panel's existing
  "Sign in again for stream info" (note now mentions raids), no raid part;
  bundle without the raids scope (not expected): its own "Sign in again
  for raids". Never touches OBS. Taste calls: inline confirm, not a
  dialog; offline targets listed (below the live ones) rather than hidden,
  since Twitch documents no refusal for them.
- **Code:** `TwitchRaidService` + `classifyTwitchRaidError`
  (`lib/utils/twitch/twitch_raid_service.dart`), `TwitchRaidBackend` /
  `LiveTwitchRaidBackend` (store's refreshing token, one retry only after
  a 401 - a 401 means no raid started) and `TwitchRaidController`
  (`lib/utils/stream_info/`): **app-lived** GetIt lazy singleton, so a
  closed sheet doesn't lose the countdown or Cancel; session-bound (sign-out
  / another account resets, stale answers dropped by epoch); no timers -
  the countdown is computed from the clock, the section ticks only while
  it shows (an iOS suspension can't leave it stale). EventSub:
  `onOutgoingRaid` (settable like `onStreamStatus`), `channel.raid` with
  `from_broadcaster_user_id` created on each session, never touched by a
  channel switch, deleted on dispose; the store sets it only with
  `channel:manage:raids` and forwards its own raids on `outgoingRaids`
  (plain stream, no MobX change). UI `dialogs/stream_info_raid_section.dart`.
- **Tests:** `twitch_raid_service_test` (requests, every 400 variant, 404
  start vs cancel, 401 / 409 / 429 / 5xx / transport; real store: refresh
  + retry, second 401 keeps the session, no retry on a 503, cancel 204 /
  404, search on the refreshing token, `channel.raid` wired only with the
  scope and only own raids forwarded), `twitch_raid_eventsub_test`
  (subscription body, none without callback, own vs other dispatch,
  survives a channel switch, deleted on dispose, malformed event),
  `twitch_raid_controller_test` (search order / own left out / stale
  query, start matrix, 409, transport then 409, event before / after the
  countdown, foreign events, cancel 204 / 404 / 429, cancel racing the
  event, sign-out mid-start, account switch, raid files import nothing
  from OBS), `stream_info_raid_test` (widget: search → confirm → start →
  countdown → close + reopen → cancel; sent / should have gone out;
  refusals, 409, cancel 404; offline + Check again keeps the draft;
  unknown live; pre-bundle and Kick have no raid part; raids scope
  missing; sign-out with the sheet open). Gate `test/chat`: 2013 passed, 7 skipped, 0 failures, CLEAN
  (load-flake retries only); after the advisor review fixes (below) the
  raid + stream info files again: 89 passed, CLEAN (+2 tests). Analyze: 0 new issues. Shots
  `tool/widget_shots/raid_shots_test.dart` (search, confirm, refused,
  pending, sent, offline at phone / 320 pt / tablet; 409) - looked at,
  deleted; "Done" was centered (Align in a stretched column) - fixed.
- **Review fixes:** a pick left on the confirm is dropped when the sheet
  closes (the live gate is checked again on reopen); a pending / ended
  raid shows even while the stream info is loading or failed to load (Cancel
  can't wait on `GET /channels`); the raid session key is the store's
  `user` id, not `isLoggedIn` (a device-flow re-sign-in leaves `loggedIn`
  for a while and would have reset a pending raid); an unused import in
  the shots spec.
- **Deviations / not done:** no fresh-context review agent (no background
  agents on this run); an advisor pass instead. The `test/chat` gate ran
  as one background shell with nothing in parallel. No raid status in the
  chat itself (only in the sheet). The 400 wire wording is matched loosely
  with Twitch's own message as the fallback - real messages unknown.
  Whether Twitch refuses an offline raider / offline target is
  undocumented (device check).
- **Device check:**
  - Pre-update Twitch session: chat reads and sends; the sheet shows
    "Sign in again for stream info" (no raid part); after the device flow
    the Raid part appears without reopening.
  - Live: search a friend's channel - live ones first, own channel
    missing; Start raid -> Twitch's raid bar appears in your chat on
    twitch.tv; countdown ~90 s matches Twitch's; close the sheet, reopen
    - still counting, Cancel works (Twitch's bar goes away).
  - Let it run out -> "Raid sent: N viewers went to X" (`channel.raid`
    arrived) - or "should have gone out" if the event never came (note
    which); Raid Now on twitch.tv mid-countdown -> sent at once.
  - Start a raid on twitch.tv first, then try here -> "A raid is already
    waiting" + Cancel cancels it.
  - Cancel after Raid Now -> "No raid was waiting…".
  - A channel with raids off / that blocked you / an offline target:
    note Twitch's real 400 message (does the loose match word it?).
  - Offline: "You're offline…" + Check again; go live from OBS, Check
    again -> search appears.
  - OBS keeps streaming through the whole raid (nothing stops).
  - 11 starts / cancels in 10 min -> the 10-per-10-minutes text.
  - Phone, 320 pt, tablet; Combined chat with own Twitch source: the
    Twitch tab has the Raid part, Kick's doesn't.

## 2026-11-30 - D1: Stream info sheet (title, category, marker + OBS chapter)

Brief: `docs/superpowers/specs/2026-11-30-native-chat-batch.md` § Scope
bundles (Kick) + Batch D, D1. Code `3f8ec75c` (Kick bundle), `6185a2ea`
(services), `c6e8c672` (sheet), `95e697ab` (marker + chapter), plus the
docs / shots commit.

- **Facts** (fetched 2026-11-30): Twitch `GET /helix/channels` (any
  token, no scope; empty `game_id` = none), `PATCH` (`channel:manage:broadcast`,
  own id only, 204; title non-empty <= 140; **missing scope = 401**, 403
  undocumented), `GET /search/categories` (prefix / word match),
  `POST /streams/markers` (live, VOD on, description <= 140; 404 for not
  live / no VOD / first seconds - prose only; 400 rerun / premiere).
  Kick swagger: `GET /public/v1/channels` without params = token's
  channel, needs **`channel:read`** with a user token; `PATCH` needs
  `channel:write` (204, `category_id` >= 1); v1 categories `?q=`
  deprecated 2026-01-15 -> v2 `?name=` fallback on 404 / 410. OBS:
  `CreateRecordChapter` since obs-websocket 5.5.0 (OBS 30.2), 501 not
  recording, 702 for an unsupported output **and** a paused recording,
  204 on older versions; Hybrid MP4 **and** Hybrid MOV (gotchas doc).
  YouTube title edit left out (`liveBroadcasts.update` overwrites unsent
  fields, "scheduled start must be in the future" - audit).
- **Kick bundle:** `kKickStreamToolsScopes` = `channel:read`,
  `channel:write` (the brief named only `channel:write`; GET needs read),
  in the authorize URL, never in `isSignedIn`; `kKickChatScopes`
  unchanged. The exchange host passes scopes through untouched (browser
  -> id.kick.com; token JSON returned verbatim). `KickAuth.requestedScopes`
  (HiveField 8) tells "Kick didn't grant it" from an older token.
- **UX:** options → Twitch / Kick section → "Stream info" (a page of the
  options run, Back returns to the same tab; Combined: on the tab of an
  own source) and "Stream info…" at the top of the channel mod panel on
  the own channel. Tabs per own Twitch / Kick source in Combined. Title
  field with counter (Twitch 140), category with debounced search,
  Discard / Save (spins and locks while out, Helix's message on a 400,
  "Saved on Twitch"). Twitch marker: optional note, hint says beforehand
  what a tap does (marker + chapter / marker only / not live - chapter
  only / disabled), results on two lines ("Twitch marker set at 4:04",
  "Chapter not supported by this recording format (Hybrid MP4 or Hybrid
  MOV only)"). Pre-bundle token: Twitch shows the info read-only +
  "Sign in again for stream info" (device flow); Kick explains and signs
  out behind a confirm, then its setup sheet (Kick can't re-consent a
  stored session). Taste calls: no confirm on Save / marker; no "remove
  category" (Kick can't; Twitch could - left out for parity); marker on
  the Twitch tab only (Kick has no marker API).
- **Code:** `TwitchStreamInfoService`, `KickStreamInfoService`,
  `lib/utils/stream_info/` (`StreamInfoBackend` per platform on the
  stores' new `accessTokenForCall`, `StreamInfoController`
  (ChangeNotifier; answers after a session / access change or a newer
  query dropped), `ObsChapterPort` (dashboard store only read once an OBS
  session exists; `GetRecordStatus` first; scoped requests so the
  dashboard doesn't toast twice)). No store grew sheet logic.
- **Tests:** `stream_info_services_test` (documented error bodies, v2
  fallback), `stream_info_backend_test` (real Twitch store: pre-bundle
  access, 401 refresh + retry, second 401, dead refresh, marker 404s),
  `stream_info_controller_test` (load / save / search / marker matrix,
  stale answers, OBS result codes), real Kick store (access states, dead
  refresh ends the session, replaced session) and a real Twitch device
  flow turning a pre-bundle session ready under a reaction, `stream_info_sheet_test` (states,
  in flight, sign-in landing with the sheet open, tabs keep edits, marker
  lines; Kick "Sign in again" closes the sheet and opens setup at once
  while the sign-out hangs - fixed after review: it awaited the revoke
  before the pop), `kick_chat_store_test` (pre-bundle token still writes, grant
  recorded, dropped grant), `kick_auth_persistence_test`, entry rows in
  `channel_mod_panels_test` / `channel_mod_sheet_test` (own channel only,
  options page with Back). Gate `test/chat` + `test/persistence`: 1990 passed, 7 skipped, 0 failures; CLEAN again after the review fixes (+5 tests).
  Analyze: 0 new issues. Shots `tool/widget_shots/stream_info_shots_test.dart`
  (Twitch ready / marker results / offline / pre-bundle, Kick not
  granted, Combined tabs + search, signed out at phone, 320 pt, tablet;
  too long, saving, refused) - looked at, deleted; added a gap under the
  sign-in-again row after the look.
- **Deviations / not done:** no fresh-context review agent (no
  background agents on this run); an advisor pass instead. YouTube out
  (above). The `KickAuth` adapter field was added by hand (no
  build_runner run on the NAS) - same shape the generator writes.
  `LiveObsChapterPort`'s record-status gate has no test against the fake
  OBS peer (the result-code mapping is tested). Kick BYO setup
  copy doesn't mention scopes (unknown whether Kick's app form has
  scope switches). Re-consent on Kick moves a user viewing "You" to the
  first added channel after the sign-out (existing `_syncOwnChannel`
  behaviour; the sign-in reselects "You" only when nothing is selected).
- **Owner action (before a build with this ships):** check the OBS Blade
  Kick app at kick.com/settings/developer - if it lists scopes, enable
  `channel:read` and `channel:write`, then do one fresh Kick sign-in.
  (Since the follow-up above only the stream info sheet's "Allow stream
  tools" sign-in depends on it.)
- **Device check:**
  - Kick: a fresh sign-in works (Kick doesn't refuse the new scopes) and
    the Stream info sheet loads (no "without permission" text). A session from before
    the update: chat reads and sends; Stream info says sign in again;
    the confirm signs out and the setup sheet's sign-in brings the info.
  - Kick: title / category load, search ("just" -> Just Chatting; also
    whether v1 `?q=` still answers), save shows on kick.com; offline and
    live.
  - Twitch, pre-update session: info read-only + CTA; device flow; the
    sheet turns editable without reopening.
  - Twitch: change title and category, check on twitch.tv; a 141-char
    title is blocked; a banned word -> Twitch's message.
  - Twitch marker: live -> "marker set at m:ss" (check in the Creator
    dashboard); offline -> hint, disabled; VOD storage off -> the "Store
    past broadcasts" text; within the first seconds of a stream.
  - OBS: recording Hybrid MP4 (and MOV) -> chapter added and visible in
    the file; plain MP4 / MKV -> "not supported by this recording
    format"; paused -> "paused"; OBS < 30.2 -> "needs OBS 30.2";
    connected, not recording -> "OBS isn't recording - no chapter"; not
    connected -> no OBS line.
  - Combined (Twitch + Kick own, YouTube in the combo): two tabs, no
    YouTube; channel mod sheet Twitch / Kick tabs show "Stream info…";
    a friend's channel doesn't.
  - Tablet: same sheet, 640 pt wide.

## 2026-11-30 - C3: Twitch shoutout + stream tools scope bundle

Brief: `docs/superpowers/specs/2026-11-30-native-chat-batch.md` § Scope
bundles + Batch C, C3. Code `fdf63dc8` (bundle), `09b1c563` (shoutout), `6d845379` (device-code
scope test).

- **Scope bundle:** `kTwitchStreamToolsScopes` = `channel:manage:broadcast`,
  `moderator:manage:shoutouts`, `channel:manage:raids`,
  `channel:manage:polls`, `channel:manage:predictions`,
  `moderator:read:chatters` (each checked against
  dev.twitch.tv/docs/authentication/scopes, 2026-11-30), spread into
  `kTwitchChatScopes` so every new sign-in asks for it once. Never
  required: sign-in, reads, writes and the mod gates don't look at it.
  One plain store getter per capability for C3 / D1 / D2 / E2 / E3:
  `canShoutout`, `canManageBroadcast`, `canManageRaids`,
  `canManagePolls`, `canManagePredictions`, `canReadChatters`.
- **Shoutout facts** (reference fetched raw 2026-11-30): `POST
  /helix/chat/shoutouts?from_broadcaster_id&to_broadcaster_id&moderator_id`
  (all required, moderator = token user), 204 no body. 400: missing /
  invalid ids, "may not give themselves a Shoutout", "is not streaming
  live" (the sender's channel). 401: token / scope / client id. 403: not
  one of the broadcaster's mods, or "may not send the specified
  broadcaster a Shoutout". 429: over the 2-minute limit, or over the
  60-minute limit for the same target. **No retry time documented** (no
  `Ratelimit-Reset` for this limit - the Helix bucket header is the
  request budget, so it isn't shown as a cooldown); the cooldown ends
  are only in the `channel.shoutout.create` EventSub event, which the
  app doesn't subscribe to.
- **UX:** "Shoutout <name>" row on the Twitch user card (under Highlight /
  Ignore) and in the message mod sheet (between Warn and Ban), for the
  broadcaster and mods in the selected room - also the combined chat's
  Twitch room. Not on your own message / card or the room broadcaster's
  (Twitch's self 400). One tap sends - no confirmation, like Twitch's own
  card and `/shoutout` (taste call). In flight: spinner + "Sending
  shoutout…", the sheet's other actions wait; then the sheet closes and
  a snackbar on the chat view says what happened: "Shoutout sent to X",
  "Shoutouts only work while you're live" / "while <room> is live", "You're
  no longer a moderator in <room>, so the shoutout wasn't sent", "Twitch
  doesn't allow a shoutout to X from this channel", "Shoutout limit
  reached: one every 2 minutes, and one per channel an hour. Try again in
  a bit.", "X already got a shoutout in the last hour. Twitch allows one
  per channel every 60 minutes.", "Sign in to Twitch again to send
  shoutouts". A token from before the bundle shows "Sign in again for
  shoutouts" in its place (starts the device flow; the existing gated
  rows look like their available state - this one says it, taste call).
- **Code:** `TwitchModerationService.sendShoutout`;
  `lib/utils/twitch/twitch_shoutout.dart` (`TwitchShoutoutResult`,
  `classifyTwitchShoutoutError` - Helix `message` matched loosely, each
  status falls back to its most common meaning);
  `TwitchChatStore.canOfferShoutoutTo` / `sendShoutout` (room and
  moderator captured before the await; a 401 refreshes once and retries,
  a second 401 = sign in again without ending the session; a token
  refresh failure is "couldn't send", never read as the shoutout's own
  400; failures `logFailure`); `dialogs/twitch_shoutout_row.dart`
  (closes only its own sheet, never a dialog opened over it).
  `chatActionRowCard` takes an optional `leading` (the spinner).
- Tests: `twitch_shoutout_test` (request shape, 429 body + header kept,
  13 classifier cases incl. header-only / non-JSON 429, copy, store
  gating incl. moderated / watched / broadcaster / self, pre-upgrade
  token sends nothing, room switch mid-call, 401 refresh + retry, 401
  twice, dead refresh, 400 / 403 / 429 mapping), `twitch_chat_store_test`
  (pre-upgrade token = today's scopes minus the bundle: signed in, sends,
  every new getter off; full scopes: all on), `twitch_channel_ref_test`
  (bundle exact + in the sign-in), `mod_action_sheet_test` (send + toast,
  in flight ignores taps and Ban, 429 per-target copy, CTA starts the
  device flow, a pre-bundle session turning into Shoutout after a sign-in
  with the sheet open, the CTA re-checking on tap, no row on your own
  message), `chat_user_card_sheet_test`
  (send from the card, CTA, no row on own card / watched channel /
  broadcaster's card). Gate `test/chat`: 1878 passed, 7 skipped, 0 failures. Shots
  `tool/widget_shots/shoutout_shots_test.dart` (mod sheet available /
  CTA at phone, 320 pt, tablet; in flight; card available / CTA) - looked
  at, deleted. A 25-char login ellipsizes on 320 pt like the other
  name rows.
  Combined chat: same store room and sheets, no own test - device check.
- **Deviations / not done:** no fresh-context review agent (no
  background agents on this run). No local cooldown timer ("try again in
  1:20") - Twitch gives no time; possible later from
  `channel.shoutout.create`. The row doesn't pre-check live state (the
  live poll can lag 10 s; Twitch's 400 is worded instead).
- **Mod sheet height (review follow-up):** the Twitch, Kick and YouTube
  message mod sheets capped their list at half the screen; with Shoutout
  (+ Reply) the Twitch list is 8 rows and on a 375 x 667 phone Ban sat
  fully below the cut with no scroll cue. The list now takes the rest of
  the sheet (`Flexible` inside the 72 % sheet body): all 8 rows fit at
  667 pt (test asserts Ban is on screen and tappable without scrolling;
  fails on the old layout); a 320 x 568 phone still scrolls, the cut row
  shows. Shots at 375 x 667 and 320 x 568 looked at, deleted.
- **Device check:**
  - Update with an existing Twitch session: chat reads and sends, the
    Shoutout row says "Sign in again for shoutouts"; tapping it runs the
    device flow and the consent page lists the six new permissions; after
    it the row reads "Shoutout <name>".
  - Live on the own channel: shout out a chatter from the mod sheet and
    from their card - the shoutout card shows in chat, the snackbar says
    sent. As a mod in a live friend's channel: same, sent from their
    channel.
  - Offline: the "only work while you're live" words (check what Twitch
    really answers; the wording is matched loosely).
  - A second shoutout within 2 minutes (other target) and the same
    target again within the hour: the two cooldown texts (check Twitch's
    real 429 messages tell the two apart; if not, both show the generic
    limit text).
  - Combined chat with a Twitch source: the row on a Twitch message /
    card there. No row on your own message or the broadcaster's.
  - Settings → Logs: one "Twitch shoutout failed" line per refused call.

## 2026-11-30 - C2: configurable timeout presets

Brief: `docs/superpowers/specs/2026-11-30-native-chat-batch.md` § Batch C,
C2. Code `98978771` (model + sheets), `97412a1c` (editor), `17e15869`
(shots).

- **What changed:** one timeout preset list for every native mod sheet
  (Twitch, Kick, YouTube, combined chat), saved as comma-separated
  seconds in the new `ChatTimeoutPresets` setting. Unset / unreadable =
  the eight presets the Twitch and Kick sheets had built in (1, 5, 10,
  30 min, 1, 12, 24 h, 1 week). Helper `lib/utils/chat_timeout_presets.dart`
  (format, parse, per-platform limits, add validation, reorder, Hive
  read / write / reset with `logFailure`); editor
  `stream_chat/timeout_presets_editor.dart`, reached from options → All
  chats → Timeout presets.
- **Editor:** rows with a drag handle, the label and where the row is
  hidden ("Not on Kick (over 1 week) or YouTube (over 24 hours)"), remove
  (the last one can't go); "Add a duration" = amount (digits) + unit
  segment (seconds / minutes / hours / days), a live preview ("Adds "45
  seconds" - not on Kick (whole minutes only)"), refused adds say why
  (empty, already in the list, over 2 weeks, more than 12). Reset in the
  header deletes the key. Note under it: each YouTube timeout uses 200
  quota units.
- **Labels** come from the duration: the largest unit that divides it
  ("90 minutes", "2 days", "2 weeks"), except a day stays "24 hours" so
  the existing labels don't change (taste call).
- **Facts** (fetched 2026-11-30): Twitch Ban User `duration` 1 -
  1,209,600 s (optional; omitted = ban). Kick `POST
  /public/v1/moderation/bans` `duration` in minutes, 1 - 10080 (omitted
  = ban), scope `moderation:ban`. YouTube `liveChatBans.insert`
  `banDurationSeconds`: no documented minimum / maximum, default 300 -
  the brief's "fixed 300 s only" is the Studio UI, not the API (the app
  has sent 60 s - 24 h since the native engine shipped). Quota table:
  `liveChatBans.insert` / `delete` 200 units each.
- **Per platform:** a preset the platform can't take is hidden there,
  never rounded (the confirm says "for <label>", so that's what goes
  out). Twitch 1 s - 2 weeks (the editor's range). Kick whole minutes,
  1 min - 1 week (sends `seconds ~/ 60`, exact). YouTube up to 24 h -
  the app's cap, not Google's (longest value sent so far; a refused
  call still costs 200 units). A Timeout step with nothing left says
  "None of your timeout presets work on Kick (whole minutes, 1 minute
  to 1 week). Change them in the chat options under Timeout presets."
- **Behaviour change / deviation:** YouTube's sheet had its own five
  presets; it now reads the shared list, so it also offers 30 minutes
  and 12 hours (1 week stays hidden by the cap). Twitch and Kick see
  exactly what they had.
- `NativeChatTextField` passes `keyboardType` / `inputFormatters`
  through.
- Tests: `chat_timeout_presets_test` (format incl. the default labels,
  parse junk / repeats / range / count, per-platform limits at both
  edges, hints, add errors, reorder, Hive read / write / reset, box
  closed, wrong type), `timeout_presets_editor_test` (fresh install,
  add + preview, refused adds incl. an overflow-sized amount, remove +
  last one stays, drag reorder, options entry + Reset),
  `timeout_presets_mod_sheets_test` (Kick / YouTube: defaults, custom
  list hides + sends minutes / seconds, nothing fits),
  `mod_action_sheet_test` (Twitch: saved order, 2 weeks in seconds).
  Gate over the touched chat files: 157 passed. Shots:
  `timeout_presets_shots_test` (editor phone / 320 pt / tablet + add
  preview + refused add, Kick Timeout step phone / 320 pt / tablet +
  nothing fits) - looked at, deleted.
- Not done here: no fresh-context review agent (no background agents on
  this run). No checklist "miss" row - new feature; the native chat
  options row and a Timeout presets row were added to
  `docs/chat-journey-checklist.md`.
- **Device check:**
  - Fresh install / update: every platform's Timeout… shows the same
    list as before (YouTube: plus 30 min and 12 h).
  - Options → Timeout presets: add 45 seconds, 90 minutes, 3 days;
    drag to reorder; remove; Reset. Keyboard is numeric; the sheet
    scrolls with the keyboard up (phone, tablet).
  - Twitch: time out with a custom preset (e.g. 90 s, 2 weeks) - the
    tombstone / ban list shows that length.
  - Kick: 45 s and 2 weeks are hidden; a 90-minute timeout lands as 90
    minutes.
  - YouTube: 30 min and 12 h timeouts land (in-stream `userBannedEvent`
    duration); whether Google accepts more than 24 h (try once from a
    debug build) decides if the cap can go.
  - Combined chat: each platform's message sheet shows its own filtered
    list.

## 2026-11-30 - C1: own-channel YouTube discovery over liveBroadcasts.list

Brief: `docs/superpowers/specs/2026-11-30-native-chat-batch.md` § Batch C,
C1. Code `1ef336b1`.

- **What changed:** the signed-in "You" entry finds its live stream with
  the official `liveBroadcasts.list` (`YouTubeLiveChatService
  .listActiveBroadcasts`, model + pick in
  `lib/utils/youtube/youtube_live_broadcast.dart`) instead of its `/live`
  page. Added channels, the WebView tracker, the Add chat sheet's live
  checks and signed-out reads keep the `/live` path (owner decision on
  the web reads still open). The picker's live preview asks the same
  call for "You" when it isn't the selected entry (at most once a
  minute).
- **Facts** (Google reference, fetched 2026-11-30): 1 unit (quota table);
  filters `broadcastStatus` / `id` / `mine` - "specify exactly one";
  `broadcastType` `all` / `event` (default) / `persistent`;
  `lifeCycleStatus` `created`, `ready`, `testStarting`, `testing` ("only
  visible to the partner"), `liveStarting`, `live`, `complete`,
  `revoked`; `snippet.liveChatId` always on the resource; `maxResults`
  0-50, default 5; 403 `liveStreamingNotEnabled` /
  `insufficientLivePermissions`.
- **Query:** `part=id,snippet,status&broadcastStatus=active&broadcastType=all&maxResults=50`.
  **Deviation from the brief** (`mine=true`): `mine` lists every
  broadcast the channel ever had in an undocumented order, so a live one
  could sit past page one; `broadcastStatus=active` is filtered by
  Google and covers the authorized channel too (Google's ListBroadcasts
  sample filters by status alone, with no `mine`). Client-side, only
  `live`, not ended, not private counts; `testing` / `liveStarting` /
  scheduled don't (the chat reads with the API key, as a viewer would).
  Several live: the most recently started wins (logged once per lookup
  as Info). The chat that just ended is skipped, so a second live
  broadcast takes over.
- **`snippet.liveChatId` doesn't replace `videos.list`:** it is there
  even while the chat is off (`activeLiveChatId` is what says it's on),
  and `videos.list` also brings the viewer count at attach. It saves 1
  unit per stream start at most - kept.
- **Errors:** 401 → the token is expired locally, refreshed once and the
  lookup asked again; a dead grant ends the session (signed out: "You"
  goes, added channels read on). `quotaExceeded` → the usual quota stop
  until midnight PT. `rateLimitExceeded` → retry with backoff.
  `liveStreamingNotEnabled` → "<channel> can't go live yet: live
  streaming isn't turned on for this channel (YouTube Studio → Create →
  Go live)..." (logged once a session - every signed-in viewer who never
  streams lands here). Other 403s → "YouTube didn't let the app check
  whether your channel is live (signing in again may help)". After
  either 403 the entry asks again only every 10 min
  (`kYouTubeOwnLiveRefusedRecheck`); Check now asks at once. No `/live`
  fallback while signed in. No answer (network, 5xx) → "Couldn't check
  whether the channel is live", rechecked on the usual schedule.
- **Quota:** "You" waiting for a stream on screen costs 1 unit per
  recheck (20 / 30 / 60 / 90 s, then every 90 s: ~40 units an hour);
  nothing while paused (combined chat focused elsewhere), in the
  background, or quota-stopped - the same loop as before. A refused
  channel: 6 units an hour. Counted in `YouTubeQuotaMeter`
  (`liveBroadcasts.list`, 1).
- **Behaviour change:** a scheduled stream's waiting-room chat no longer
  connects on "You" before the stream starts (the `/live` page could
  point at it); a private live broadcast isn't attached either (`/live`
  never showed it, and the API key can't read its chat).
- `YouTubeApiException` carries Google's `reason`; new
  `YouTubeLiveStreamingNotEnabledException`.
- Tests: `youtube_own_live_discovery_test` (new: service query +
  answers incl. the error bodies, pick matrix, store journeys: none /
  one / two live, testing-only, goes live, 401 refresh, dead grant,
  quota, not enabled + hold + Check now, refused, offline, Brand Account
  without channel, signed out, picker preview),
  `native_youtube_chat_view_test` (copy). Shot:
  `youtube_own_live_shots_test` (not enabled: phone / 320 pt / tablet,
  refused, not live).
- Not done here: no fresh-context review agent (no background agents on
  this run). The own-channel activity poller
  (`youtube_own_activity_poller.dart`) still reads `/live`: it runs
  without the chat store, so it has no token refresh path; switching it
  would cost ~30 units/h idle, ~120 units/h while OBS streams.
- **Device check** (also in the plan file § Device check):
  - Signed in on your streaming channel, "You" selected, not live:
    "isn't live right now", no error. Start a stream from OBS: the chat
    connects within ~90 s, or at once with Check now.
  - Two streams live at once (a second one from YouTube Studio): the
    newer one's chat.
  - An unlisted stream connects; a private one and a scheduled stream's
    waiting room don't.
  - OBS's own YouTube integration with auto-start off (testing first):
    connects once live, not during the preview.
  - A YouTube account that never streamed: "can't go live yet: live
    streaming isn't turned on..." and one line in Settings → Logs, not
    one a minute.
  - Brand Account channel picked at sign-in: "You" finds that channel's
    stream.
  - Settings → Logs: `liveBroadcasts.list` in the hourly quota line.

## 2026-11-30 - Native chat batch B: shared row context, search defects

Brief: `docs/superpowers/specs/2026-11-30-native-chat-batch.md` § Batch B
(Threadwell 7c2ea5db). B2 and sibling tests were run against the code
before their fix and failed there.

- **B1 row context** (`05e4e136`, behaviour-identical):
  `ChatRowContext` (`stream_chat/chat_row_context.dart`) - platform,
  source channel (Twitch broadcaster id / Kick slug / YouTube label),
  broadcaster id (Kick owner user id for 7TV, Twitch selected
  broadcaster, YouTube none), self display names, Twitch
  `lifecycleVersion`, `canModerate` (Twitch
  `canModerateSelectedChannel`, Kick / YouTube `canWrite`), Twitch
  `mentionHexFor`. One factory per platform (`.twitch/.kick/.youTube`
  from the store, `forPlatform` from GetIt - for Batch E's Mentions
  view). The three message rows take it as `room` (wins over their own
  `broadcasterId` / `selfDisplayNames` / `mentionHexFor`, which stay
  for user cards and tests; the Twitch row keeps keying emotes on the
  event's broadcaster - shared chat). The three timelines and
  `NativeCombinedChatView` pass it instead of assembling parameters.
- **B2 search** (`4a9af9e5`): `ChatSearchSheet` builds the rooms inside
  its `Observer`. Fixed: Kick rows without broadcaster id (channel 7TV
  emotes as text), no self-mention wash on any platform (YouTube
  included), Twitch rows without mention colors, standalone Twitch
  search not observing `lifecycleVersion` (a live delete didn't dim an
  open result), and search not tracking the emote catalog version (a
  catalog landing while open left emotes as text). Combined search's
  delete already rode `timeline`; a test now pins it.
- **Siblings** (`b684f0b0`): combined Twitch notice rows had no mention
  colors and no mention tap (the Twitch view has both); the Kick user
  card's history rows had no broadcaster id (channel 7TV emotes as text
  there).
- Tests: `chat_row_context_test` (new), `chat_search_sheet_test`,
  `native_combined_chat_view_test` (group "combined rows carry their
  room"), `native_kick_chat_view_test` (user card emotes). Shot:
  `options_sheet_shots_test` "combined search with self mentions".
- Not done here: no fresh-context review agent (the coordinator asked for
  no background agents).
- **One path** (`ee6d0c62`, coordinator follow-up): the rows' own
  `broadcasterId` / `selfDisplayNames` / `mentionHexFor` parameters are
  gone - `room` is the only source (null = none; tests build a
  `ChatRowContext`). The Twitch notice row takes `room` and hands it to
  its attached message. The three user cards pass their store's room:
  their rows now wash a self mention, the Twitch card colors mentions,
  and Twitch notices (both views) wash a self mention in the attached
  message. User-card tests fail on the previous code; the notice test
  can't compile against it (the notice row had no `room`).
- `b0bdbf4e`: `channel_mod_panels_test` registers `ThirdPartyEmoteStore`
  (the combined search's Kick rows now look up channel emotes).
- **Device check:** see the plan file § Device check (B2).

## 2026-11-30 - Native chat defect batch A (five small defects)

Brief: `docs/superpowers/specs/2026-11-30-native-chat-batch.md` § Batch A
(Threadwell 7c2ea5db). Each defect verified in the code; the A1 and A2
tests were run against the old code and failed there (A3-A5 tests were
written with the fix - their old-code behavior is read from the diff).

- **A1 Twitch pin race** (`af43586e`): `_fetchPinnedMessage`, `pinMessage`
  and `unpinMessage` read the channel after the token await and wrote
  the answer unchecked - A's pin showed in B, a pin / unpin could go to
  the channel switched to. They now capture broadcaster + moderator up
  front; a pin generation (bumped by every fetch, unpin, switch, reset)
  drops stale answers.
- **A2 YouTube refresh single-flight** (`80c9aa78`): concurrent callers
  each refreshed, and a refresh that came back after sign-out + new
  sign-in could sign the new session out (400) or write into the old
  record. One refresh per session now (`identical` record check, the
  in-flight future cleared only if it is still the same); a stale answer
  throws a private error no sign-out path handles, and `init` returns
  on it (any refresh failure of an ended session counts as stale, also
  offline).
- **A3 Twitch user card** (`2e641c41`): the brief was slightly off - the
  service turned every non-200 into null and the sheet's `catch (_)` hid
  the rest. The card now takes its token from the new
  `TwitchChatStore.accessTokenForRead()` (refreshes; null + log on
  failure); error answers are logged (status only), "no data" answers
  aren't (empty `data`, the subscription check's 404). The follower
  lookup runs only in the own / a moderated channel - Helix 401s
  `user_id` otherwise, which would now log like a dead token. Also: Check User
  Subscription requires `user_id` (Helix reference, 400 without it) -
  the service never sent it, so the own card's sub row could never show.
  Facts: dev.twitch.tv/docs/api/reference (users, channels,
  subscriptions), fetched 2026-11-30.
- **A4 CombinedChatStore persistence** (`53027e8e`): Hive writes in a sync
  `try` (a rejected future went unhandled), `focus()` /
  `returnToCombined()` without any `try`, load / persist failures in
  `advLog` only. All writes go through `_writeSettings` (awaited, logged
  per label), loads via `logFailure`; the settings box is injectable
  for the test.
- **A5 Kick bring-your-own redirect** (`d03181f2`): real for a build with
  an empty `KICK_OAUTH_CLIENT_ID` (shipped store / FOSS builds aren't
  affected: the store build uses the app client, FOSS hides native chat;
  `tool/foss/prepare.sh` doesn't touch the Kick id). Since 517e659b every
  build sent the exchange host's callback and the BYO sheet told users to
  register it; the browser then landed on the host's "Kick did not
  approve the login" page while the sheet said the page "won't load".
  `kickRedirectUri()` now feeds authorize, exchange and the sheet:
  `https://localhost/kick-callback` for a BYO app (Kick's docs recommend
  localhost and require an exact match). A BYO app registered with the
  old URL must add the localhost one. BYO-build tests:
  `dart tool/test_gate.dart --dart-define=KICK_OAUTH_CLIENT_ID= test/chat/kick_byo_redirect_test.dart`.
- Checklist: Copy (registered value = what the build sends) and
  Network-facing code (stale answers after an await, store token path
  for one-off reads, Hive write futures).
- Not done here: no fresh-context review agent (the coordinator asked for
  no background agents); no widget shots (no new UI state - the A5 copy
  change is the BYO branch only, which a default build can't render).
- **Siblings, fixed after the coordinator's follow-up:**
  - `0887b5f9` Twitch + Kick refresh: the A2 session guard (record
    identity, private stale error, init / connect return on it); Kick's
    service shares an in-flight refresh only for the same refresh token.
    Tests start from sign-out + new sign-in while the old refresh is out
    (the dead-refresh tests failed on the old code).
  - `0e3b6f38` Twitch add-chat sheet + combo builder search use
    `accessTokenForRead()`, log failures (401 tests; builder search is
    the testable `twitchStoreSearch`).
  - `f1ef7004` Kick build with client id + compiled-in secret: verified
    broken (exchange host's callback for a login it never registered, no
    poll, paste field hidden). `kickUsesExchangeHost()` is now the one
    rule; every non-host build pastes with the localhost redirect.
    Tests in all three builds.
- **Device check:** see the plan file § Device check (A1 fast switch +
  unpin, A2 expired token + re-sign-in, A3 card after expiry + sub row,
  A5 BYO build sign-in, sibling fixes).

## 2026-11-30 - YouTube chat: Mention @handle, safer long-press

User: a YouTube live screenshot - Super Chats pinned at the top with a
timer, 👍 and replies on them; "check how we handle it", then "go ahead
with your recommendation" after a Threadwell round (e9cb13a1: Codex +
Antigravity; facts in `youtube-native-chat-audit.md` § Super Chat
ticker, reactions, replies).

- **Mention** on YouTube rows, native view and combined chat
  (`YouTubeModActionSheet.onMention`, `insertChatMention`,
  `mentionYouTubeInCombinedInput`). Only with an `@handle` display name
  (`YouTubeChatMessage.mentionHandle`), not on own messages, only when
  YouTube is writable. Combined: into the draft when YouTube is the
  target; switches when nothing is typed; else "Discard draft?". YouTube
  @ autocomplete uses the same handle rule. Hidden while the target
  is sending (fresh-context review: the sent text is still in the locked
  field, a mention would join it and survive the clear).
- `NativeChatInput` clears only the text it sent.
- Author-less rows (`chatEnded`) never open the mod sheet; Timeout / Ban
  need an author channel id. Combined's YouTube long-press gate matches
  the YouTube view.
- `chatActionRowCard` labels ellipsize (30-char handles on 320 pt).
- Ticker parked, reactions / replies cut (no API) - see the audit.
- Tests: `native_youtube_chat_view_test`, `native_combined_chat_view_test`
  (YouTube Mention group), `native_chat_input_test`,
  `youtube_mention_handle_test`, `chat_autocomplete_test`. Shots:
  `tool/widget_shots/youtube_mention_shots_test.dart`.
- **Device check (open):** that live YouTube payloads carry `@handle`
  display names (else Mention never shows).

## 2026-11-26 - Maintainer-only items out of the public handoff

- The RevenueCat project / entitlement IDs and one open maintainer action
  moved from `docs/session-handoff.md` into `docs/private/`
  (`backend-architecture.md`, `maintainer-workflow.md` → "Open maintainer
  items"); the handoff points there. The old text stays in git history.

## 2026-11-26 - App: the update experience for a paired PC

User: the app should show an OBS Blade Remote update on the paired PC in
the Remote Access sheet, and when connecting to a PC with an older
version a modal or similar - "come up with a good experience".

- `RemoteBridgeUpdates` (GetIt, app-wide): the last bridge info per
  bridge id - the sheet's store dies with the sheet. Filled by every read
  (sheet refresh, the connect prompt, the Start OBS path).
- Sheet: a card under the PC ("Update available" blue / "Update
  required" amber, both versions, plugin or app named), "Share Link to
  Your PC" + the page link. Share first: the installers are for the PC.
- Globe: a warning dot while an update is pending (+ semantics label) -
  the reminder after the prompt was dismissed.
- Connect prompt: dashboard, after the route animation, LAN or relay
  (on the LAN is where a PC stuck on an old version still connects).
  Once per PC and release: Settings `remote-update-prompted` {bridge id:
  release}; deliberately not a "dont-show" key (the data reset would
  bring it back). Share Link / Later. Never holds the connect up, silent
  when the relay can't be read, Pro + paired only, not in FOSS.
- "OBS isn't running" (4901): when the relay says OBS runs and the PC is
  before 0.4.2, the update dialog replaces Start OBS (which looped there
  for the external user); otherwise Start OBS keeps the update note.
- Not done: the Home list's saved connections (would need a relay read
  per saved PC on the home screen).
- Tests: `test/remote/remote_update_test.dart` (update model, version
  compare, once-per-release, copy, holder, the prompt with a fake relay:
  shown / remembered / shown for the next release / silent), sheet card
  + globe dot per state. Gates: remote + home 125, chat/websocket/
  persistence 1881 clean. Shots (`remote_access_shots_test.dart`,
  `remote_update_*`, dark + light + narrow) looked at: first layout put a
  red accent button beside the link (address wrapped in four lines) -
  now a full-width button in the card's color, link below.
- Device check list (next app build, paired with a PC on an older
  release): the dialog after connecting once, not again on reconnect;
  globe dot; sheet card; Share Link opens the share sheet (iPad: anchored
  popover); a current PC shows none of it.

## 2026-11-26 - Telling people about a newer OBS Blade Remote

User: people need to hear about a new bridge version - in the bridge and
in the app when pairing. 0.4.2 (the process-check fix) only helps the
external user once they install it, and nothing told them.

- **Relay** (`af8fa5af`): reads Kounex/obs-blade-remote's latest GitHub
  release every 6 h (first 5 s after start; `RELAY_LATEST_BRIDGE_VERSION`
  fixes it for local tests). Bridge info gets `latest_version` +
  `update_available` (only for a plain release version below it); a
  bridge behind it gets `update_available {version}` after its welcome
  and when a release comes out while it's connected. Log line "latest
  bridge release X | N connected bridge(s) told to update". 59 tests
  (MacBook venv). GitHub's API answers from the VPS (checked).
- **Bridge 0.4.3** (obs-blade-remote PR 3): panel hint with the download
  link, standalone tray item "Download OBS Blade Remote X...". Bridges
  before 0.4.3 ignore the message - they're reached through the app only.
- **App** (`1c4eba6d`): the Remote Access sheet says "OBS Blade Remote X
  is available - this PC has Y" + download link (also right after
  pairing - the store refreshes then); the Start OBS dialog and its
  "Couldn't confirm" result add the update with the address. That's the
  path the external user hit: a pre-0.4.2 standalone answers 4901 while
  the relay says OBS runs, so the Start OBS wait succeeds at once and the
  next connect fails again. Failed pairings unchanged (`noConfirmation`
  already says "update", `noBridge` has no version to compare).
- **Device**: MacBook reachable again. OBS 32.2.2 (plugin moved out of
  OBS's plugins folder for the run, put back): `e2e_relay.py` plain and
  with `--obs-running-false --latest-bridge 9.9.9 --stop-obs-cmd` all
  green - 0.4.2's fix verified on a device, and the offer reaches the
  bridge info and the bridge's state. App: sheet / dialog copy covered by
  widget and unit tests, not seen on a phone.
- Device check list (next app build): paired with a bridge older than the
  latest release, the sheet shows the update line + link; the Start OBS
  dialog shows the note; a current bridge shows neither.

## 2026-11-22 - Relay traffic 11-20 -> 11-22: Start OBS wait, relay 0.0.13/0.0.14, report fixes

- Report reading: the first external bridge (standalone 0.4.1, paired
  from iOS 11-20) had 5 relay connects, all 4901 (OBS not running) after
  0 s, each followed by Start OBS -> 202, and no relay session since.
  After each Start OBS the app read the bridge once at +2 s, then nothing,
  in 3 of 5 one more read minutes later - consistent with the wait's
  timers pausing while the app was hidden and the first read after the
  return ending it. Not proven: the 03:05 attempt read twice and then the
  phone reconnected 11 s later (got 4901 again), which also fits the
  wait returning true. A second candidate is on the bridge: a standalone
  answers 4901 from its OS process check (`obs_process::running()`,
  `obs64.exe` / `pgrep -ix obs`) without trying OBS, while the relay's
  "running" comes from its OBS websocket - if the check misses this
  user's OBS, every connect is 4901 although OBS runs (pairing on the LAN
  worked 9 min before the first 4901). Whether OBS really started isn't
  in the log. The other bridge, the maintainer's MacBook (0.4.0), made 18
  of 20 link ends: 46-47 s / 71-72 s links about hourly, keepalive
  timeouts (30 s without a frame + 15 s for the pong) - looks like sleep
  with periodic wakes (not confirmed, the Mac didn't answer SSH). Those
  are the "30-100 reconnects a day", not the PC.
- **App (next version):** `startObsAndWait` counts only visible time
  toward its 60 s, doesn't poll while hidden, and checks at once on
  return (`AppVisibility`, injectable; default `AppLifecycleListener`
  onHide / onShow). The progress overlay stays until the wait ends instead
  of its own 60 s timer and closes on every exit (an unexpected error
  too); failure copy "Couldn't confirm OBS started on <PC>." (OBS may
  still load, or wait on a dialog on the PC). Peer consult
  (Codex, Threadwell) picked the lifecycle-scoped wait over a poll-gap
  heuristic. Store tests: foreground success / timeout, hidden (no reads,
  no time used) -> back -> failed read + still loading -> running,
  refused request.
- **Relay 0.0.13 + 0.0.14** (0.0.14 adds the session-end OBS state;
  published, rolls out with the fleet board's 04:00 patch run): logs each
  bridge's OBS state changes (real changes only, also across reconnects),
  Start OBS asked / "running N s after" / "no OBS start seen 120 s
  later", phones refused before a session with their code,
  the last frame's kind on every link end, and each session end with the
  bridge's own OBS state (the report counts "4901 while the bridge says
  running" - the process-check candidate above). Open question it answers:
  every keepalive timeout so far said "quiet 0s", which can't be (aiohttp
  3.14 restarts the keepalive on any frame) and doesn't reproduce in
  tests - the next report shows quiet + last frame for them.
- **Bridge 0.4.2** (obs-blade-remote PR 2, its `docs/changelog.md`):
  the process-check candidate fixed on the bridge side - no early 4901
  while the bridge's own OBS connection is identified, a warning in the
  bridge log when the two disagree, no second OBS start for a phone's
  Start OBS. CI green on all three platforms; not tried on a device (all
  dev machines unreachable). Helps only once that user installs it.
- `relay-report.sh`: routes keep their shape with `{id}` (Start OBS was
  "POST /v1/bridges 202"), new sections for OBS / Start OBS / refused
  phones, relay (re)starts from the podman journal.
- Device check (dogfood, next master build): remote-only (mobile data),
  quit OBS on the PC, connect -> "OBS isn't running" -> Start OBS, lock
  the phone right away for ~1 min, unlock -> connects (or the overlay is
  still up and connects once OBS is ready); with OBS Blade Remote quit
  on the PC -> "Couldn't confirm OBS started"; Start OBS with the app
  open the whole time still connects.

## 2026-11-20 - Pairing: early hint while the PC doesn't answer (next app version)

- Relay data: all 13 real pairings were redeemed within 1 s; two Pro
  users on 11-17 waited out / closed a pairing no PC took, and only the
  2-minute expiry ever said why (closing the sheet cancels silently).
- `RemoteAccessStore.waitHint` (`615b25df`): 5 s (`kRemotePairHintAfter`)
  without a redeem -> `noBridge` ("Nothing on your PC has answered yet.
  OBS Blade Remote needs to be installed and running on the PC with OBS -
  the app, or the OBS plugin." + download link); 5 s after a redeem
  without the bridge's key -> `noConfirmation` (update hint). The wait
  still runs to expiry; the hint clears when the PC answers, on cancel /
  failure, and stays off while collects fail on the network (not the
  PC's fault). User's choices: 5 s, both hints, the longer copy.
- MobX atom for `waitHint` written by hand in `remote_access.g.dart`
  (same shape as `failure`; no build_runner run on the NAS).
- Shots `remote_waiting_hint_{noBridge,noConfirmation}` (phone / narrow /
  tablet); store tests for each transition, a sheet test for the copy +
  link. Fresh-context review: no findings.
- Device check (dogfood): on the LAN, quit OBS Blade Remote on the PC,
  Set Up Remote Access -> hint + link at ~6 s, Cancel still there; start
  OBS Blade Remote while waiting -> hint goes, pairs; Turn Off, set up
  again with it running -> pairs with no hint flashing; tap the link ->
  page opens, pairing keeps waiting behind it.

## 2026-11-20 - Relay 0.0.11: why bridges reconnect, pairings that went nowhere

- Checked relay use since 4.3.0 (11-16 -> 11-20): no phone session, no
  new bridge. Two pairings from Pro users on 11-17, neither code reached a
  PC (no redeem): one polled the full 2 min, one stopped after ~10 s
  (closing the sheet cancels silently). The only live bridge (the user's
  PC, standalone 0.4.0) reconnected 30-100x a day, often around :03, and
  the relay didn't log why.
- **Relay 0.0.11** (deployed through the fleet board's updater): one line
  per bridge link end (close code / replaced / unpaired / aiohttp error,
  how long it held, seconds quiet before, sessions dropped) and one per
  expired pairing (no bridge redeemed / app never collected; also the ones
  `create_pairing` cleans up inline). 0.0.10 was Dependabot's Python bump.
- `tool/remote_relay/relay-report.sh` sums the journal up; NAS transient
  timers `relay-report-2026-11-22` and `-27` (13:00) push it via ntfy.
  Deploy went through the updater's inbox (check, then update to 0.0.11);
  no bridge was connected at the restart, so the new lines aren't seen
  live yet.
- **0.0.12** is the same relay code: the script sat in the image folder
  and triggered a build; its tag push was refused (the workflow commit
  that now ignores `*.sh` landed on master mid-build), tag
  `remote-relay-v0.0.12` pushed by hand on `004a2703`.
- Measured: all 13 successful pairings since 11-13 were redeemed within
  1 s of the code being created.
- App: the pairing failure copy exists ("OBS Blade Remote didn't answer
  ..." + download link) but only after the code's full 2 min; nothing
  during the wait. Built right after (entry above).

## 2026-11-16 - 4.3.0 released (build 2026111304)

- **iOS:** approved, `release publish ios` -> `READY_FOR_SALE` (manual
  release, everyone at once).
- **Play:** production 100 % under managed publishing; the user pressed
  Publish the same day. Play listed the app icon / feature graphic as
  changed: `release metadata android` (2026-11-14, new screenshots +
  description) re-uploads every image, the files are byte-identical to
  4.2.0's.
- Tag `4.3.0` on `279887d8` (the build commit; master already had the
  unreleased quick retries `f8534538`).
- **FOSS:** the CI `foss` job had been red since `6d829759` (2026-11-09):
  `device_info_plus` was added without regenerating `pubspec-foss.lock`.
  Regenerated (`3bd0cefc`, + `device_info_plus`, its platform interface,
  `win32_registry`); `foss-4.3.0` tagged there, GitHub release
  `obs-blade-foss-4.3.0.apk` published. Remote access is out of the FOSS
  build: the globe (only way to pair) is hidden, `ProStore.isPro` is
  always false and every relay path needs Pro + a pairing.
- **Website:** What's new 4.3 merged + deployed; it gained the build 2
  items it was missing (120 Hz on Android, Settings -> Theme -> Bars &
  Sheets). Branch `whats-new-4-3` deleted.
- The MacBook was away from home: the NAS joined the tailnet (node
  `june`) and `ssh macbook` falls back to Tailscale (it-env).

## 2026-11-15 - Backend: backups, restarts users barely notice (after 4.3.0)

- Measured (VPS): a relay restart = ~1.5 s with no relay; the bridge came
  back after its 2 s backoff (4 s, 8 s if that try was early); the app
  noticed the drop at once (`onDone`), tried once into the restarting
  relay, then waited 3 s: ~3.5 s of "reconnecting", worse when the bridge
  backed off further. Kick services ignored SIGTERM (Podman killed them
  after 10 s: ~13 s down per update / reboot).
- **Relay 0.0.9** (deployed): a phone whose bridge was seen in the last
  6 s is held until the bridge is back (`BRIDGE_GRACE_SECONDS`, from
  `last_seen`, so a PC that really went away costs a retrying phone ~6 s
  once - 4.3.0 retries 5x 3 s apart). Shutdown marks connected bridges
  seen. No protocol change: 4.3.0 works unchanged (hold < its 10 s
  handshake timeout), it just doesn't get faster.
- **Kick services** (kick-auth 1.0.5, kick-events 1.0.5, deployed): stop
  on SIGTERM (kick-auth: handler, in-flight exchanges finish, and
  `Connection: close` + 5 s socket timeout - review found cloudflared's
  idle keep-alives (90 s) still held the stop; kick-events: shutdown ends
  app streams - the app reconnects in 2 s by cursor). Restart now
  ~3.5 s, also right after tunnel traffic (checked live).
- **Quadlets**: `/health` every 30 s (busybox `wget`; a nested-quote
  Python probe got mangled by the Quadlet generator), 3 misses kill the
  container, `Restart=on-failure` brings it back.
- **Bridge** (OBS Blade Remote 0.4.1, released 2026-11-15): a link
  that held over 60 s and dropped retries every 0.5-1.5 s for 15 s, then
  the old backoff.
- **App** (next app version): a relay session that ended with 1001 /
  1006 / 4908 gets 3 quick retries 1 s apart before the usual 3 s ones
  (not counted in the 5 tries; `relayQuickRetryDelay`,
  `kRelayQuickRetries`). Target with all three: ~2 s per relay restart.
  Cost: a PC that really went away mid-session shows "PC offline" ~3 s
  later than without them (the quick tries get 4900 at once).
  Tests: `route_switch_test.dart` group "relay restart" (2 of 3 fail
  without the change).
- **Backups**: `tool/backup/` (NAS timer every 6 h, retention 48 h /
  daily / weekly / monthly, space guards). See its README.

## 2026-11-13 - Relay -> LAN: periodic check (4.3.0 build 4)

- User question after build 3: Wi-Fi back fired one switch attempt, and
  nothing else ever moved a relay session back (no timer) - a PC still
  waking or Wi-Fi up before the LAN routes kept the whole session on the
  relay. `DashboardStore._retryLan` every 30 s (`lanRetryInterval`,
  started in `init`, cancelled in `stopTimers`): relay session, Pro +
  paired, LAN-only host, on Wi-Fi / ethernet (`settledConnectivity`),
  OBS's port answers -> `_reconnect(force: true, keepOnFailure: true)`.
- `_lanRetryBlocked`: set when OBS answered on the LAN and refused the
  session (or the relay leg won again), cleared by any network change -
  no failed login every 30 s with a wrong saved password.
- Tests: `test/remote/route_switch_test.dart` group "periodic LAN check"
  (the block test fails without the block).

## 2026-11-13 - Remote access: review fixes (4.3.0 build 3)

- `/code-review high` over `4.2.0..HEAD`, four findings, all in remote
  access (unreleased, so no store note):
- Edit Connection over the relay cleared the saved OBS password: the
  bridge strips `authentication` from OBS's Hello (`split_hello`), so
  `challenge == null` said nothing. Only cleared on LAN sessions now.
- Relay -> LAN on Wi-Fi back: a LAN refusal that isn't "unreachable"
  (auth, stall) ran the full reconnect loop (5 tries, forever with
  Unlimited Reconnects) and then closed the working relay session.
  `_reconnect(keepOnFailure: true)`: one try, then the relay session
  stays (NetworkStore's pump re-attached, stats + preview resumed).
  Test in `test/remote/route_switch_test.dart` (fails without the fix).
- 'Turn Off on This Device' confirms first (ends a live relay session;
  pairing again needs the home network).
- Deleting a paired connection (edit dialog, Data Management delete-all)
  now removes the device on the relay too, best effort
  (`releaseRemoteDevice`) - the PC listed a phantom device before.

## 2026-11-13 - Settings: Bars & Sheets (Glass / Clear / Solid)

- Issue #106 follow-up (user request): one setting for every floating
  surface the app draws - Settings -> Theme -> Bars & Sheets, a segmented
  control under the title (`BlockEntry.below`: it doesn't fit next to the
  title on 320 pt). `SettingsKeys.SurfaceStyle` ('surface-style', enum
  name, default glass on every platform) -> `AppGlass.style` (built in
  `App.buildTheme`; `blurs`, `surface(color)`).
- Glass = blur + glass alpha (as before); Clear = no blur, alpha floor 0.9
  (the pre-4.0 Android bars); Solid = no blur, opaque.
- Covered: `GlassBar` (all top bars, tab bar, the chat pill / banners that
  use it), sheets (`ModalHandler` - Glass now blurs on Android too, user
  decision; Android sheets were solid), toasts (`FullOverlay`). Left out:
  iOS system components with a built-in blur Flutter can't switch off
  (`CupertinoActionSheet` for the iOS '...' menu, `CupertinoAlertDialog`
  via `AlertDialog.adaptive`) - they keep the native look.
- Found on the way: the tab bar blurred twice on every platform -
  `CupertinoTabBar` adds its own `BackdropFilter` whenever its background
  isn't opaque, under the `GlassBar`'s. `GlassCupertinoTabBar` reports
  opaque (only read by that blur and `CupertinoTabScaffold`, not used).
- Tests: `test/shared/design/surface_style_test.dart` (blur count per
  style for tab bar incl. the old double blur, sheets on iOS + Android,
  toasts), `app_glass_test.dart`, `test/settings/surface_style_entry_test.dart`;
  shots `tool/widget_shots/surface_style_shots_test.dart`. Fresh-context
  review: no findings.

## 2026-11-13 - Android: 120 Hz on high refresh rate screens

- Issue #106 (Nothing Phone 4a: "jittery and sluggish" everywhere, even
  offline). Flutter never asks Android for a frame rate - the engine only
  follows the display's current one (`VsyncWaiter.java`, Flutter 3.47.2) -
  and several OEM skins keep apps that don't ask at 60 Hz on 120 Hz
  screens; flutter/flutter#160952 (open, P2) names Nothing 2a / CMF,
  Xiaomi, Redmi, Infinix, with `flutter_displaymode`
  (`preferredDisplayModeId`) fixing it on Nothing.
- `MainActivity` prefers the display's fastest mode at the current
  resolution on every resume (what `flutter_displaymode`'s
  `setHighRefreshRate` does, no plugin); battery saver still lowers it.
- Manifest `android:appCategory="productivity"`: HyperOS classifies apps
  without a category that render graphics as games and caps them at 60 Hz
  below anything the app can request (same issue, decompiled system
  services); other skins may do the same.
- iOS: nothing to do - `CADisableMinimumFrameDurationOnPhone` has been in
  Info.plist since 2021 (the engine reads it; iPad ProMotion needs no key).
- Verified on the Pixel 7 API 36 emulator: window attrs carry
  `preferredDisplayMode`, APK manifest `appCategory=7` (productivity), no
  crash. The emulator has a single 60 Hz mode - the actual 60 -> 120 switch
  needs a real 120 Hz Android phone (Developer options -> Show refresh
  rate). Still open from #106: the cost of the two glass bar blurs on
  mid-range Android, never profiled on hardware - measure together with
  120 Hz (half the frame budget).

## 2026-11-13 - Studio Mode: double tap a scene to transition

- User report "double-tap scene transition no longer works in 4.2.0". Not
  a regression: no OBS Blade version had it - a Studio Mode tap always sent
  only `SetCurrentPreviewScene` (checked back to 2024) - and OBS'
  "Transition to scene when double-clicked" (`BasicWindow`
  `TransitionOnDoubleClick` in OBS' user config, off by default) is wired
  only to a double-click in its own scene list
  (`OBSBasic::on_scenes_itemDoubleClicked`); a repeated preview request
  changes nothing (`OBSBasic::SetCurrentScene`). obs-websocket can't read
  that option, so the app has its own.
- New (user decisions): the tap stays instant (Preview), a second tap on
  the same tile within 400 ms sends `TriggerStudioModeTransition` (OBS'
  transition + duration, Studio Mode stays on) - no double-tap recognizer,
  which would delay every single tap. Settings -> Studio Mode -> Double Tap
  to Transition, on by default. Screen readers get a "Transition to
  program" custom action. `DashboardStore.studioSceneTapped`, the
  Transition button shares `transitionStudioMode`. Tests:
  `test/websocket/studio_double_tap_test.dart` (fake OBS).

## 2026-11-13 - 4.3.0 prepared: remote access in the Pro story

- Paywall: sixth card "Control OBS From Anywhere" (teal, globe) second
  after chat (user: chat stays the lead); hero line and Welcome to Pro
  name it; locked panes list it. Same name and place in the store
  descriptions, the promo text, the site's Pro list and the FAQ.
- The OBS Blade Remote **app** is the recommended PC side (it can start
  OBS; the plugin goes down with OBS): the sheet leads with it, a plugin
  PC whose OBS was closed points to it.
- Store screenshots: slide 5/8 "Your OBS. Anywhere." from real captures -
  the capture test pairs through the live relay with a demo bridge
  (`obb --name STREAM-PC`) and reconnects with the LAN port refused. The
  same capture is the landing page's new remote row (site branch).
- 4.3.0 version, notes (both stores, 429 chars), TestFlight checklist,
  F-Droid changelog without Pro. Release order in the handoff.
- Seen while capturing, not fixed (pre-existing, debug-only assertion):
  "The Scrollbar's ScrollController has no ScrollPosition attached" when
  the dashboard opens.

## 2026-11-13 - Remote access sheet: where to download the PC side

- The sheet's setup step and the "didn't answer" / "didn't confirm"
  failures link `obs-blade.kounex.com/remote` (a site page with the
  latest downloads from Kounex/obs-blade-remote) - short, because it's
  read on the phone and typed on the PC. The page goes live with the app
  release that ships remote access, together with the `v0.4.0` tag
  (handoff "Release day").
- AppImage tested on SteamOS 3.9 with Flatpak OBS 33.0.1, end to end
  through the relay (obs-blade-remote `core/tests/flatpak_start.py`).

## 2026-11-09 - OBS Blade Remote moved to its own repo

- User decision: the desktop side doesn't belong in the mobile app's repo.
  `desktop/` went to **`Kounex/obs-blade-remote`** (public, local
  `~/agent/obs-blade-remote`) with its history (`git subtree split`),
  with its own CI and releases (tag `v<version>`, the built-in token).
  Reason it surfaced: the FOSS APK holds this repo's "Latest" release
  (F-Droid), so desktop downloads here couldn't have stable
  `releases/latest/download` links, and publishing across repos needed a
  token.
- Here: `desktop/` and `.github/workflows/desktop.yml` removed, its macOS
  signing secrets deleted (set on the new repo); references point there
  (relay README + `protocol.py`, `noise_ik.dart`, the spec, AGENTS.md
  quick map + Related). The relay and its protocol contract stay here.
  Entries above about "OBS Blade Remote" describe work that now lives
  there; its log continues in that repo's `docs/changelog.md`.

## 2026-11-09 - OBS Blade Remote: signed + notarized macOS builds in CI

- Developer ID Application + Installer certificates made on
  developer.apple.com with CSRs (Xcode refused: it shows the role as
  Admin, App Store Connect says Account Holder); the 2022 Developer ID
  key was lost. Notarization uses the existing App Store Connect team key.
- `desktop.yml` macOS job: universal core / plugin / standalone, a
  temporary keychain from the secrets, the plugin `.pkg` productsigned,
  the standalone `.dmg` from `standalone/macos/package.sh` (QtCore / Gui /
  Widgets + cocoa + mac style, rpaths into the bundle, signed inside out),
  both notarized + stapled (`desktop/notarize.sh`). The template's
  package no longer ships the dSYM into the user's plugins folder.
- Verified: CI artifacts downloaded with a quarantine flag pass
  Gatekeeper as "Notarized Developer ID" (pkg, dmg, app).
- `core.fileMode` is off in this checkout: new scripts need
  `git update-index --chmod=+x`.

## 2026-11-09 - OBS Blade Remote: portable OBS installs; Windows CI build

- Asked: the plugin knows OBS's config path, the standalone guessed the
  default folders - a portable OBS (Windows zip + `portable_mode.txt`, or
  `--portable`) had its WebSocket password unfound, Start OBS and the
  crash-mark cleanup aimed at the regular install, and the panel said
  "the WebSocket server is off".
- Facts (OBS source, frontend/OBSApp.cpp + obs-main.cpp): portable config
  is `BASE_PATH/config` relative to the working dir (`../..` from
  `bin/64bit` on Windows, `..` on Linux builds with
  `ENABLE_PORTABLE_CONFIG`; macOS has no portable mode); marker files
  `portable_mode(.txt)` / `obs_portable_mode(.txt)` or `--portable`.
- The standalone reads the running OBS's executable (Windows
  `QueryFullProcessImageName`, Linux `/proc/<pid>/exe`, not a Flatpak's)
  and the core stores it (`obs_exe`): its portable config is read, Start
  OBS starts it from its folder (`--portable` when there is no marker),
  its crash marks are cleared. Settings found nowhere: OBS's default port
  without a password is tried and the panel says so and opens Advanced
  (the Advanced note no longer says it's only for command-line flags).
- `.github/workflows/desktop.yml`: Windows (core tests, plugin, standalone
  with obs-deps' Qt, unsigned artifacts) and a Linux compile check.
  First Windows build: one MSVC warning-as-error in the panel (fixed).
- Verified on the Windows PC (`desktop/core/tests/portable_start.py`):
  the standalone found the portable OBS on port 4466 with its own
  password, paired, a hard kill + phone start brought up the portable
  copy without the Safe Mode question, end to end through the relay.
  Steam Machine was off - Linux only compile-checked.

## 2026-11-09 - Remote access: relay sessions on mobile data

- Dogfood: Wi-Fi off -> long "Reconnecting", scene switches late or lost,
  again "Reconnecting" every so often. Logs (phone, relay, OBS): relay
  sessions ended after 28-30 s or 60-70 s, over and over; the bridge link
  itself stayed up, no plugin / standalone fighting. Twitch DNS and Kick
  TLS failed on the phone at the same time - a full line.
- Cause: the preview loop requests the next screenshot as soon as one
  arrives (fine on the LAN) - over the relay that is as much as the line
  carries, audio meters on top. dart:io's ping closes a socket whose pong
  is 15 s late even while data flows (only a pong resets it); on a full
  mobile line pongs queue behind screenshots -> closed at ~30 s, and every
  reconnect reloads the whole dashboard on top. A 2-minute load probe from
  the Mac (`desktop/core/tests/load_probe.py`, live relay, plugin bridge):
  pongs 0.02 s, ~140 KB/s down for a simple scene - relay and bridge keep
  up; the line is the limit.
- Fixes: the preview over the relay at most 4 frames/s
  (`remote_pacing.dart`, both preview loops); relay sockets without
  dart:io's ping, `RemoteE2eChannel` closes after 20 s without any frame
  (`RemoteSilent` 4998) instead; "Lost active connection" logs the close
  code and route; the relay logs each session's end (who, code, length,
  KB down / up, peak queue - sizes only).

## 2026-11-09 - Remote access: telling paired devices apart

- Phones paired as "iPhone" / "Android phone" - two looked the same on
  the PC. Now the model ("iPhone 17 Pro", `device_info_plus` 13.3 - its
  table answers "Unknown device" for newer ids: the generic label then)
  or on Android the device name from the settings
  (`Settings.Global.DEVICE_NAME`, the model unless renamed; no
  permission). The user's own iOS name needs Apple's
  `user-assigned-device-name` entitlement since iOS 16 - not requested.
- Rename: this device's row in the Remote Access sheet (others keep
  Remove); relay `PATCH /v1/devices/{id}` (any device of the same bridge,
  like DELETE; trimmed, 64 chars; the bridge gets a fresh devices push).
  Pairings still named a generic label are renamed to the model the first
  time the sheet sees them.
- Panel: two-line rows - the name over "connected now · added Nov 8".
- Desktop panel: Advanced reworked from the real macOS look (the preview
  tool rendered Fusion only and never opened Advanced): text port field,
  left-aligned fields, plain disclosure, dimmed secondary text; windows
  keep the content height (`fitWindowToContent`).
- Standalone while the plugin runs ("deferred"): it listed the devices
  from its own brief link at startup, never updated (a phone unpaired in
  the app stayed listed). Now it shows only the status and **Open in
  OBS** (vendor `OpenPanel`; macOS brings OBS to the front) - settings
  and devices live in one place at a time; the running plugin wouldn't
  follow changes made in the standalone anyway. The standalone also waits
  for the plugin check before its first relay connect (max 8 s): starting
  it replaced the plugin's link (4906) every time. Replaced itself (4906 -
  the plugin starting in OBS), it checks for the plugin again before
  reconnecting (up to 30 s; an OBS still starting refuses the websocket,
  which no longer counts as "no plugin" while the process runs) - it
  kicked the plugin back once at every OBS start.
- Failover (plugin + standalone): OBS killed -> the standalone takes the
  link in ~2 s, a phone starts OBS, the plugin is back ~4 s later
  (`desktop/core/tests/failover.py`, live relay). After a crash OBS 32
  asks "Launch in Safe Mode?" (a `run_*` mark left in
  `obs-studio/.sentinel`, no flag to skip it; Safe Mode turns the
  WebSocket off) - a phone-requested start now clears those marks first;
  the tray's Start OBS keeps the question (someone is at the PC).
- Panel windows: fixed width, the height always exactly the content;
  Advanced opens / closes animated (220 ms, `Collapsible` clips the full
  content, the window follows frame by frame) - instant before, and the
  window kept the open height after closing.
- `InputDialog.inputCheck`: valid is null, not '' (the doc said '' - a
  Save that never closed).

## 2026-11-09 - Sheets: dogfood round 1

- Remote access stuck on "Checking" after dragging the sheet: the store
  was created inside the sheet builder, which Flutter's BottomSheet runs
  again on every drag start / end (`setState` for the drag handle state;
  `modal_bottom_sheet` didn't) - the sheet then showed a fresh store
  nobody refreshed. Created once in `GeneralActions.openRemoteAccess`;
  the user card's fallback `TwitchUserService` hoisted the same way;
  `ModalHandler.showBaseBottomSheet` documents the rule. Test drags the
  real sheet (`test/remote/remote_access_sheet_test.dart`).
- Remote access: only the store-driven states sit in an Observer (the
  free / unsaved ones watched nothing - "No observables" warning).
- Filters sheet: no pop during build (and no unassigned item crashing
  that frame) when its item disappears; the OBS-quit reaction is disposed
  with the sheet (it popped on a dead context after the sheet closed);
  the 500 ms filter poll skips when the session is gone
  (`test/dashboard/filter_list_sheet_test.dart`).

## 2026-11-08 - One sheet app-wide

- Audit: four kinds of sheet - chat (Material sheet, handle, pinned
  title, 720 requested / 640 effective), dashboard + settings
  (`modal_bottom_sheet` Cupertino card with page-shrink, X button, title
  scrolled away, **full width on tablets**), pickers (date / color /
  Android menu: no tap-out, no drag) and iOS action menus (near full
  width on an iPad in portrait).
- Now one: `ModalHandler.showBaseBottomSheet` + `BaseSheetScaffold`
  (moved from the chat chrome to `lib/shared/general/base/sheet.dart`,
  `NativeChatSheet*` -> `BaseSheet*`). Handle only - X, Close, Done and
  the pickers' Cancel are gone (tap outside / drag cancels); frosted glass
  on Apple for every sheet; `BaseSheetHeight` compact / standard / tall
  replaces seven fractions (user cards 2/3 -> 0.72); 640 pt cap; iOS
  action sheet capped through a narrower MediaQuery. `modal_bottom_sheet`
  and `ThemedCupertinoScaffold` removed (no page-shrink).
- Converted: Hotkeys, Audio settings, Media transport, Arrange media,
  Edit text, Filters, Quick Connect QR, Credits (+ a package's licenses
  as a sheet on top), Add / Edit theme, color picker, date picker,
  Remote access, Android action menu. 24 pt side padding -> 16 like chat.
- Fixes on the way: ListTile ink in sheets (Material now above the sheet
  color), color picker `reset ? ...` on a null result (Save already threw
  it unhandled), picker wheels don't drag the sheet, double keyboard inset
  in Edit text, blur clipped to the rounded corners.
- `pubspec-foss.lock` regenerated (also picks up `cryptography` +
  `connectivity_plus_platform_interface` from the relay work, which had
  left it stale).
- Shots: `tool/widget_shots/sheets_shots_test.dart`, `ShotsHarness.inSheet`.
- Review round: `useSafeArea: true` - with the keyboard up a sheet's
  header went up behind the status bar (the cap left it the whole space
  above the keyboard; the chat setup sheets had it too); Credits' logo
  scrolls with the package list (a landscape phone had 0 pt for it);
  Scrollbars in Hotkeys / Filters / Credits / licenses get their list's
  controller (the thumb couldn't be dragged).
- Dogfood: Home -> Dashboard slid in see-through - `CupertinoScaffold`
  also painted the page background. Home, Dashboard, About and Custom
  theme (the four it wrapped without a `Scaffold`) get a `ColoredBox` in
  the scaffold color; every other routed view has its own `Scaffold`.

## 2026-11-08 - Remote access: dogfood round 2

- Saved card 192 x 292 (was 172 x 268; the phone carousel squeezed it to
  ~249 - pages now follow the card width, 264 on 320 pt phones); header,
  info lines and Connect spread evenly; clock on "Last used"; pill amber
  "OBS closed" / "OBS blocked" while the PC answers through remote access,
  red "Offline" only when nothing is reachable.
- Remote Access sheet: free users get the setup content with "Unlock
  Pro"; PRO flag (shared `ProBadge`) after the title - the sheet's close
  button covers the far right; end-to-end note with a lock.
- Relay 0.0.5 / bridge 0.3.1: websocket pings from the relay never reach
  the bridge through the Cloudflare tunnel - idle bridges went "relay
  silent" and reconnected every ~77 s (69x in one evening). The bridge
  now sends `{type: ping}` every 25 s, the relay answers `pong`.
- At home the LAN comes first again: connectivity_plus answered `none`
  right after the dashboard's listener left (fresh iOS NWPathMonitor) and
  the plan went relay-only - `settledConnectivity()` waits for the real
  answer, only "mobile data for sure" skips the LAN; plan + network type
  are logged.
- Mid-session route switch on the network change itself (was: only after
  iOS timed out the dead LAN socket, up to ~30 s): Wi-Fi gone -> relay at
  once, Wi-Fi back + OBS answering on the LAN -> back to the LAN. The
  reconnect toast names the route. Remaining switch time is the cold
  cellular link (log: 3.2 s to the relay socket, 2.9 s to OBS's Hello;
  the handshake crypto itself is ~15 ms).

## 2026-11-08 - Remote access: end-to-end encryption

User decision: the relay (and Cloudflare in front) could read every OBS
frame - scene / source names, previews, the stream key
(`GetStreamServiceSettings`). Done before the first release, so no
migration beyond re-pairing the dogfood phone. Spec section "End-to-end
encryption", protocol in `tool/remote_relay/README.md`.

- `Noise_IK_25519_ChaChaPoly_SHA256`, prologue `obs-blade-remote/1`; app =
  initiator (pins the bridge key), bridge checks the phone's key. Frames
  are Noise transport messages; messages over 64 KB as `[fin][chunk]`.
- Keys only through OBS: `{code, app_key}` to the bridge, CustomEvent
  `obs-blade-pair-ack {code, bridge_key}` back; the relay assigns the
  device id at redeem so the bridge files the key under it.
- Bridge 0.3.0 (`snow`), relay 0.0.4 (binary only, refuses bridges <
  0.3.0, pairings.device_id migrated in place - DB backup
  `/root/fleet-backups/remote-relay-db-before-0.0.4.db`), app: own Dart
  Noise on `cryptography` 2.9.0 (cacophony vector, both roles),
  `RemoteE2eChannel`, Connection HiveFields 12/13, close code 4911,
  failure "PC didn't confirm".
- Verified: e2e through Cloudflare against OBS 32.2.2 with
  `noiseprotocol` (independent) as the phone - key exchange via OBS,
  plaintext refused (1003), unknown phone key 4904, 195 KB message both
  ways over 4 frames, 4901 after OBS quit.
- Gotcha (again): `build_runner --build-filter` deleted ~30 committed
  `.g.dart` files - restored from git, the Hive adapter edited by hand
  (round-trip test added).

## 2026-11-08 - Remote access: dogfood round 1

- Saved card: paired Pro connections also ask the relay (alongside the
  LAN check, 6 s cap). "Online" when Connect would reach OBS through the
  relay; the "Remote access" line names what blocks it (OBS not running,
  OBS not reachable, PC offline). A 401 forgets the pairing, as on
  connect. Was: "Offline" on 5G while Connect worked.
- Dashboard bar: a globe next to the actions menu opens Remote Access
  (muted: not set up, regular: set up, highlight blue: through the
  relay); replaces the globe before the title and the ⋯ menu entry.
  User's pick, 2026-11-08 - the menu entry alone was too hidden.
- "Save this connection first" continues into setup once saved.

## 2026-11-07 - Remote access (Pro): relay, bridge core, app side

Reach OBS from anywhere: spec
`docs/superpowers/specs/2026-11-07-remote-relay-design.md`.

- Relay `tool/remote_relay/` (Python/aiohttp, VPS, `relay.obs-blade.com`):
  pairing codes, one outbound bridge socket carrying every phone
  session, Pro via RevenueCat REST v2 (pairing, connect, every 30 min;
  24 h grace while RevenueCat is down), close codes 4900-4910.
- Bridge core `desktop/core/` (Rust): one local OBS websocket per phone
  session with local auth (password read from obs-websocket's
  `config.json`), lighter preview (never adds a screenshot dimension -
  OBS stretches when both are given), OBS monitor (state, status
  snapshot, CustomEvent pairing), C ABI + `obb` CLI.
- App: `NetworkStore` routes paired Pro connections (Wi-Fi: LAN 3 s then
  relay; mobile data: relay), relay close codes with copy, revoked
  pairings forgotten; `RemoteAccessStore` + dashboard sheet; card line;
  globe on relay sessions; Start OBS for the standalone. Connection
  HiveFields 7-11 (additive). Plugin and standalone shells still to come.

## 2026-11-06 - OBS 33: audio monitoring is Off / On

OBS 33 turned audio monitoring into on / off (obs-studio #13599): the
Audio Settings sheet's "Monitor" jumped to "Both" after the tap (OBS
reports `MONITOR_AND_OUTPUT`), Monitor while on Both did nothing, and
the helper text promised "without sending it to the stream".

- `DashboardStore.obsVersion` (from GetVersion, replaced on every
  session) + `monitoringIsOnOff` (major >= 33; unknown keeps the old
  control).
- Sheet: Off / On on OBS 33+ (On sends `MONITOR_AND_OUTPUT`, what OBS
  reports back), helper text "...still goes to the stream unless you mute
  it"; Off / Monitor / Both unchanged for older OBS (32.2.2 still honors
  Monitor Only). User's choices: segments, not a switch; mention muting.
- Facts: `docs/obs-protocol-gotchas.md` § Audio monitoring. Checklist row
  for "newer / older OBS behind the same request".
- Tests: GetVersion -> obsVersion via the fake peer (33.0.1 then 32.2.2),
  version-string matrix, both sheet variants. Shots:
  `tool/widget_shots/audio_monitoring_shots_test.dart`.
- Not done: modelling OBS 33's coercion in `FakeObsPeer` (it holds no
  monitor state; the sheet sends the value OBS reports, so there's
  nothing to coerce in the app's path).

## 2026-10-22 - FOSS build revived from master (GitHub APK + F-Droid)

The `foss` branch (3.2.0, May 2023) was 1,150 commits behind and its
strip commit couldn't follow master. Now master builds the FOSS APK:
`docs/foss-build.md`.

- **Audit:** only `in_app_purchase` (Play Billing 8.0) and
  `purchases_flutter` (RevenueCat on Play Billing) are non-free; every
  other Android plugin is clean (QR scanner = ZXing). Six `lib/` files
  import them. Every Pro surface already sat behind `ProStore.isPro`.
- **Signing key lost:** 3.2.0 (GitHub + F-Droid, reproducible) was signed
  by the CI runner's throwaway debug key (`CN=Android Debug`,
  `9183c56b…`); no copy on the Mac, NAS, MEGA or NASync. 3.2.0 users
  have to uninstall + reinstall. New dedicated FOSS key (`dacd5fe5…`),
  backup locations in `docs/private/maintainer-runbooks.md`.
- **Build:** `kFoss` (`lib/utils/build_flavor.dart`); `tool/foss/prepare.sh`
  strips both SDKs and swaps in stand-ins from `tool/foss/overlay/`,
  `verify` checks lockfile + APK dex. Pro left out, not locked (user's
  call): no native engines / Combined / activity / TTS / custom themes /
  Pro row; Tip Jar opens Buy Me a Coffee; FAQ without Pro.
- **Release:** tag `foss-<version>` -> `foss-release.yml` (F-Droid's
  layout: `/tmp/build`, `.flutter` submodule at 3.47.2, JDK 17, NDK
  `27.0.12077973` now pinned - it was AGP's default, Flutter's own 28.2
  isn't used). APKs drop Google's dependency-metadata block.
  `flutter-analyze.yml` failed on every push (unpinned SDK, warnings
  fatal): pinned, errors-only, plus a FOSS job.
- **Listing:** fdroidserver reads `fastlane/metadata/android/` of the
  tag and merges screenshots across locations (checked in
  `fdroidserver/update.py`), so the Play listing (Pro copy + Combined /
  native-chat / themes shots) moved to `fastlane/metadata/play/`
  (`release.yaml`, release-promote, playbook, store-shots project);
  `fastlane/metadata/android/` is the FOSS listing (shots 2, 3, 5 of the
  Play set - the others show Pro).
- **Verified:** FOSS UI tests (`--dart-define=OBS_BLADE_FOSS=true
  test/foss/`), regular Pro/chat/settings/activity suites (293), FOSS
  tree `analyze lib` (same 5 warnings as master, 0 errors), widget shots
  (`foss_shots_test.dart`), MacBook build in F-Droid's layout (unsigned,
  signing stripped like fdroidserver's `remove_signing_keys`): 76 MB,
  no billing / RevenueCat classes, permissions INTERNET / network /
  Wi-Fi state / CAMERA, two clean builds byte-identical.
- **Released:** `foss-4.2.0` on GitHub (Latest). The first tag build
  died in Jetifier with "Java heap space" (Gradle heap was the Flutter
  2.5 template's 1.5G) - raised to 4G, tag moved before anything was
  published. F-Droid: fdroiddata MR !53709 - pipeline green, F-Droid's
  build matched our APK. First pipeline failed: F-Droid's build server
  is Debian trixie (no OpenJDK 17 - now from bookworm, `JAVA_HOME` set)
  and rewritemeta wants `ndk:` after `build:`.
- **Review round 1 (!53709):** F-Droid enforces lockfiles - the strip
  changes `pubspec.yaml`, so `pubspec-foss.lock` is committed and moved in
  place by `prepare.sh` (regenerate: `prepare.sh lock`; the `foss` CI job
  runs `lock --check`; the release workflow uses `--enforce-lockfile`).
  Recipe: `commit:` as a hash (`9722799a`, the lockfile commit - not the
  tag, which stays put; rebuilt APK byte-identical to the released one),
  3.2.0 disabled, old signing key removed. The reviewer noted 3.2.0 users
  never see the changelog (no update offered across signers; client 2.0
  lists it under Issues), so the uninstall-first note is also a line in
  the F-Droid description.

## 2026-10-21 - 4.2.0 released (build 2026102003)

- **iOS:** approved, `release publish ios` -> `READY_FOR_SALE` (no
  phased release, everyone at once).
- **Play:** production 100 % under managed publishing; the user pressed
  Publish in the Play Console the same day - live on both stores.
- Tag `4.2.0` on `cd695955`. The website's What's new already had the
  4.2 tab (published ahead on 2026-10-20).
- Ships the Kick chat fix (Kick's new Pusher app) - native Kick chat
  was down on 4.1.0 until now.

## 2026-10-20 - Combined chat Save / Delete: no silent wait (build 2026102003)

Dogfood (build 4): New combined chat → Save looked like nothing
happened; tapping again saved the combo several times and popped
several times, to a black screen.

- **Cause:** `_save` awaited `CombinedChatStore.saveCombo`, which
  switches each platform to the combo's channels (Twitch awaits the
  EventSub switch - seconds). No busy state, Save still tappable, a new
  id per tap. Delete (after its dialog) awaited `deleteCombo` the same
  way. (`81c283db`)
- **Fix:** both close the sheet at once, like the combined chat picker
  already did; the combo is stored before `saveCombo`'s first await
  (store test pins it), the chats show their own connecting state.
  Widget tests with a store whose save / delete hang: one combo, one
  pop, even when Save is tapped again - both fail on the old code.
- **Sweep** (every async handler with an `await` before a `pop`, every
  async tap handler): the text source editor, Kick setup Connect, the
  YouTube add sheet / add dialog, the mod / bans / AutoMod sheets
  already guard with a busy flag; the Twitch / Kick add sheets and the
  activity "Clear" pop first (a popping route ignores taps - Flutter's
  `ModalRoute` `IgnorePointer` while reversing). Only the builder was
  affected.
- Checklist (Shared components): no silent `await` before `pop()`.

## 2026-10-20 - Chat catches up after a mid-session reconnect (build 2026102002)

From the dogfood log (16:49, build `31139f46`): "Kick chat socket stalled
- no frame within 60 s", "Twitch IRC socket stalled", and a YouTube live
lookup "Connection closed while receiving data" at the same moment (a
resume or a network drop). The watchdogs recovered the sockets; two gaps
behind it:

- **Rows lost across a reconnect** (Kick, Twitch): neither platform
  replays a dead session, and only the app-resume path re-fetched the
  missed window. A store now runs the same catch-up when its socket goes
  reconnecting -> connected (`a32c115e`) - watchdog, backoff, and
  Twitch's own `session_reconnect` (nothing missed there; the fetch
  dedupes). The first connect keeps its join backfill only.
- **The gap divider fired in quiet chats** (review, pre-existing on
  resume too): it measured the pause to the first *missed* row, so a
  chat with a row every 10 s got "Some messages while away are missing"
  after every reconnect. It now checks whether the fetched history
  reaches back to the row the catch-up follows.
- **Raw exception as the YouTube status** (`d267b951`):
  `YouTubeLiveResolveException.userMessage` ("Couldn't check whether the
  channel is live", the 404 copy unchanged) on screen, the cause in the
  log - the WebView tracker logs through `logFailure` now (it was
  console-only, review).
- Checklist: mid-session reconnects catch up; retry copy for users.
- Not done: a widget shot of the new YouTube copy (shorter than the raw
  text it replaces, same wrapping text); a device check before the beta
  (the user asked for the beta right away).

## 2026-10-20 - /code-review high on 4.1.0..HEAD (second pass, after `b5978aa4`)

Reviewer returned 8; checked one by one against the code (and the
library / Pusher where it mattered), 2 kept, each fixed with a test that
fails on the old code:

- **A watchdog reopen hung on a socket still connecting**: with
  `web_socket_channel` 3.0.1 the sink's `close()` of a socket whose
  connect never finished never completes - even after the connect fails
  later (checked: pending -> hangs, already failed -> closes, connected
  but silent -> closes). The Twitch IRC sidecar's teardown awaited it, so
  the 90 s watchdog's reopen stopped for good (first-message badges dead
  until the chat reconnects; Android's connect outlasts 90 s on a
  dropping network). Kick's `disconnect()` the same (a store disposed
  mid-connect never closed its streams). Both close unawaited now, as
  Kick's `_dropSocket` already did.
- **The YouTube quota line lost the end of every session**: the meter
  writes on the next call, so a 40-min chat wrote nothing and a longer
  one's last stretch landed in the next day's first line. Now also
  written when the app goes to the background, the chat stops (pause,
  sign-out, dispose) and the activity poller stops.
- **Dropped:** Kick 4001 without a `pusher:error` (Pusher sends the
  frame before the close - checked live with the old key); IRC reopen
  racing dispose (a microtask window); a config lookup per Kick connect
  (the design; weak refs, no leak); unpaced GET repeat (decided, rare,
  5 units); fast device clock dims streamed rows (needs a clock tens of
  seconds off); three watchdog copies (refactor).
- Not checked: the meter's ban / moderator costs against Google's page
  (log line only).

## 2026-10-20 - Dogfood: renewed clients, socket watchdogs, YouTube quota in the log

From the user's Settings → Logs on Kounex iOS (build 2026101701):

- **"Connection attempt cancelled" ×4 (Kick previews)**: one refresh
  failed on a stale socket ("Connection closed before full header was
  received"), `RenewingHttpClient` renewed and closed the old
  `HttpClient` - and `close()` cancels connections still being set up
  even without force (dart:io `_ConnectionTarget.close`), failing the
  four previews running beside it. The old client now closes once its
  sends have their answers (app resume's `renewAll` the same). Every
  chat service shares the class - Twitch / YouTube / Kick requests
  running beside a failure or a resume failed the same way.
- **"Connection closed before full header was received" after resume**
  (14:52, the next dogfood log): back from the background, a Kick
  refresh timer fired before the app heard it resumed (`renewAll`) and
  went out on a socket iOS had taken away. A GET / HEAD failing at the
  connection now goes out once more on fresh connections (as browsers
  retry on a reused connection); POSTs still aren't repeated.
- **Kick chat dead since 2026-10-20 ~midday: Kick moved its Pusher app.**
  The next dogfood log named it - `Kick chat socket closed - code 4001
  App key 32cbd69e4b950bf97679 not in this cluster`. kick.com now asks
  `POST web.kick.com/api/v1/realtime/channels/{id}/chat/connection` which
  realtime app to use (read from its JS bundle); offered Pusher only it
  names `34bf7a0ff419a2a775b9` / `us2` for every channel probed.
  `KickRealtimeConfigService` asks the same on connect (fallback: that
  key), a `pusher:error` 4000-4099 is logged and makes the next socket
  ask again. Live smoke through the real service: 114 chat messages in
  10 s on the top channel. Kick's web client itself prefers Centrifugo
  now - if Pusher stops being offered, that's the next transport (audit
  § Native read). **4.1.0 in the stores has the old key compiled in: its
  native Kick chat (Pro) is down until 4.2.**
- The watchdog below was the first guess at the same symptom - the
  reopens were being refused (4001, a clean close, so no line), not
  hanging. Kept: it is still the only deadline on those sockets.
- **Kick chat "Reconnecting..." for good** (combined chat, glorious_e;
  nothing in the log): the Pusher socket closed cleanly (no error, so no
  line), and the reopen never connected - dart:io's `WebSocket.connect`
  has no timeout, and `KickPusherService` waited for
  `pusher:connection_established` without one, a connected socket had no
  pong check either. Now: 15 s for `connection_established`, then 60 s
  without a frame (we ping every 30 s) reopens the socket; both log
  "Kick chat socket stalled", a clean close logs its code, and the
  server's `pusher:ping` gets its `pusher:pong` (Pusher protocol). Not
  caused by the client fixes above - the socket doesn't use
  `RenewingHttpClient`. Sibling: the Twitch IRC sidecar (first-message
  badges) had no watchdog either - pings every 60 s, reopens after 90 s
  of silence. Twitch EventSub already had one (75 s).
- **YouTube quota in the log** (`YouTubeQuotaMeter`): the YouTube
  services' default clients and the stream's accepted calls are counted
  at Google's costs (determine_quota_cost, read 2026-10-20 - `search.list`
  has its own bucket now); one line an hour while calls go out
  ("YouTube API: ≈1,720 units in 60 min since 13:20 - …") and one when
  the quota ran out. A quota report can be read from the user's log now.
- The chat's stream / poll switches reach the log (were debug-console
  only): "reads over the stream" once per read, the poll window with its
  end, a dead zone's probe (once per 5 min), a rate-limited poll.
- Not changed: "YouTube sign-in without a channel" (13:33) is the
  designed warning for an account without a channel.

## 2026-10-19 - YouTube chat reads over streamList, quiet-chat polling

A Pro user ran out of their API key's 10,000 daily units after ~2 h of
IRL streaming. Cause: polling `liveChatMessages.list` (5 units) at
Google's 3-5 s interval is 3,600-6,000 units an hour, as designed; no
runaway calls. Spec:
[`superpowers/specs/2026-10-19-youtube-chat-quota-design.md`](superpowers/specs/2026-10-19-youtube-chat-quota-design.md).

- **Reads stream** over gRPC `streamList` (5 units per call, held open):
  `lib/utils/youtube/youtube_live_chat_stream.dart`, with Google's proto
  vendored in `lib/utils/youtube/stream_list/` (deps `grpc`, `protobuf`,
  `fixnum`). It reconnects from the page token, falls back to polling for
  10 min on answers only the poll explains or on three calls in a row
  under 10 s, pings its own HTTP/2 connection every 30 s (grpc's
  keepalive only finishes a dead connection gracefully), and opens a new
  call after a real stay in the background.
- Review (fresh-context agent) fixes: `FAILED_PRECONDITION` (ended **or**
  disabled) asks the poll instead of marking the video ended; calls that
  never open probe with one poll and only fall back to polling when gRPC
  can't connect while REST can; no "reconnecting" flash for a long call's
  drop; resume restarts the call only after the background, not after
  Control Center; a refused page token makes the poll start over once.
- **Poll fallback paces a quiet chat**: Google's interval is the floor;
  each empty page stretches the wait ×1.5 up to 10 s, and a page with
  rows snaps back (`youTubePollDelay`).
- No timing settings (decided with the user).
- The stream-or-poll rules live in `YouTubeStreamPolicy`
  (unit-tested). The activity feed streamed for a day too, then went
  back to its 30 s poll after the measurement below (~1,700 units/h
  streaming vs 600 polling - the user's call). Sibling fix kept: the
  poller no longer takes a 403 / 404 (chat turned off) as "ended for
  good"; it looks again after 5 min, doubling to 60 min.
- **Measured** on the obs-blade key (three live chats, 30 min, Cloud
  Monitoring): 5 units per call, Google closes every call ~10.3 s after
  it starts → ~1,700 units/h per chat vs 3,750-9,000 polling. Fixes from
  it: short calls count from the call's start and under 5 s (the 10 s
  threshold sat on Google's close; a quiet chat's late headers made each
  call look instant); a call opens on its first page, clean end or 2 s
  without a refusal (headers come ahead of refusals and late in quiet
  chats); the chat and the activity poller wait out a poll's interval
  before streaming again (sooner: `PERMISSION_DENIED`, which kept the
  stream from ever coming back after a fallback). Numbers in the audit
  § Quota reality. Review of these: the viewer count timer now spans the
  calls (per call it never reached its 30 s tick), and a call still open
  after 30 s ends as dropped (a dead socket showed "connected" for up to
  50 s). iOS dogfood build on Kounex iOS; Android release builds.

## 2026-10-17 - /code-review high on 4.1.0..HEAD (4.2)

10 findings, verified one by one; fixed with a test that fails on the
old code each:

- **Quick double tap snapped back** (`cdb345df`): tap B, then C while
  B's early `GetCurrentProgramScene` (transition start) is out - the read
  applied B (B -> A -> B flicker, C's frame cut). `setActiveSceneName`
  now `noteEvent(program)`s. New in 4.2.
- **Studio preview animated** (`cdb345df`): with exposed studio
  controls the preview shows OBS' studio preview, where OBS plays no
  transition; a Transition tap's context (target never reached that
  preview) animated a preview pick of the same scene within 3 s. Frames
  there always cut now, and the transition reads skip it (also while a
  non-main canvas is shown). A tracker-level fix (drop the context on a
  frame of another scene) was tried and **reverted**: it broke the quick
  double tap's animation - guarded by a tracker test now.
- **Edit Visibility pill semantics** (`d00ae5ea`): one node with
  "<name>, visible / hidden in OBS Blade", toggled state and a hint.
- **Not changed:** OBS-side switches read the item list twice (start +
  `CurrentProgramSceneChanged`) - the end read is also the only refresh
  of OBS source colors (no event), 8 tests rely on it; a fix was tried
  and reverted. Colors re-read with every list (incl. after a toggle) -
  one batch per scene/group, cost only. Visibility pane keys hidden
  items on `activeSceneName` - pre-existing, deliberately left (moves
  saved entries for exposed-studio users; 2026-10-11 entry). Three
  simplification notes (duplicate displayed-scene rule, nested
  HiveBuilders, stamping the scene on `SceneItem`) - refactors, not for
  a release in test.

## 2026-10-17 - 4.2 additions: Search on Start (#93), iOS QR landscape (#95)

Added to 4.2.0 after build 2026101101 (that build is superseded - the
test round starts again with the next build).

- **#93 Search on Start** (`4cb078c9`): the home screen's autodiscovery
  connects to the port on all 254 addresses of the Wi-Fi /24 on every
  home open - networks with intrusion detection flag it as a port scan.
  Settings -> General -> Search on Start (`SettingsKeys.AutodiscoverOnStart`,
  default **on**, so nothing changes for existing users). Off: the
  Autodiscover card shows a Search button instead of a spinner, pull to
  refresh still searches, and reopening home drops an earlier result
  (it may be stale). The saved-connection reachability check (one probe
  per saved host) is not a scan and still runs. `HomeStore.autodiscoverOnStart`
  is the single entry for the automatic triggers (home open, after the
  "OBS terminated" dialog). Tests: `test/home/autodiscover_on_start_test.dart`;
  shots: `tool/widget_shots/autodiscover_prompt_shots_test.dart`.
- **#95 QR preview in landscape** (`c40cef0c`): reported Sept 2025 on
  3.x (old `qr_code_scanner`). Since 4.0 the app uses
  `qr_code_scanner_plus` 2.2.0, whose iOS preview maps
  `UIInterfaceOrientation` -> `AVCaptureVideoOrientation` with left /
  right swapped (only `UIDeviceOrientation` needs that swap) - an iOS
  scanner opened in landscape showed the feed upside down. 2.3.0 fixes it
  (upstream #29 / PR #31); its other changes: UIScene lifecycle
  registration (our Runner uses UIScene) and a virtual rear camera that
  can switch to ultra-wide for close codes. Android is unchanged in
  2.3.0: zxing's `CameraPreview` reads the display rotation when the
  camera opens and re-opens on rotation - no defect found in the source,
  **not reproduced on a device** (none available this session); ask the
  reporter after 4.2.
- **#96 Replay Buffer status after reopening**: already fixed in 4.1.0
  (`e65f3aaf` - the DTO read the v4 key `isReplayBufferActive`; 3.2.0
  had the same bug). Nothing to build; close with the 4.2 replies.
- **User email (trigger `instant-replay.lua` from the app)**: already
  supported by the Hotkeys sheet (`instant_replay.trigger`) - facts in
  `obs-protocol-gotchas.md` § General. Not verified against a live OBS
  with the script loaded (MacBook offline).

## 2026-10-12 - App Store header + search results as videos (submitted)

Both creative-asset slots take videos (Apple's live `videoSpecs`: header
exactly 3840x1646, search 3:2, 30/60 fps, 5-30 s by the duration field -
the spec names say 10 / 15 s, so 15 s; audio optional, <= 500 MB). Built
as a capability across both repos:

- **store-shots**: `apple-creative` video profile + `creative` layout - a
  "live image" of the still slide (same layout code as the PNG), real
  recordings on the device screens (`rect` for a part of a still screen,
  `wrap` for seamless loops), device float, backdrop drift, accent sweep,
  seamless loop. The recommended approach is documented there and in the
  `store-screenshots` skill: a live image, not a feature video.
- **Release tool**: `release assets ios` takes mp4 / m4v / mov (ffprobe
  facts vs `videoSpecs`, `--poster`, `appAssetLibraryVideos`, video review
  items; waits out Apple's post-processing - first try hit 409
  ASSET_IN_POST_PROCESSING), `attach` picks the newest approved image or
  video per slot. Spec matching now checks `aspectRatio` too (a 21:9
  header fit the search box bounds).
- **obs-blade cuts**: the approved header v2 / search v3 stills, the
  iPhone playing the streaming-mode recording (0.91x to fill 15 s), the
  iPad's scene preview playing the OBS Game scene loop (gameplay +
  facecam + overlay, 16/15x = two laps in 15 s). Rendered videos are
  gitignored (`fastlane/assets/**/*.mp4`), handed straight to the tool.
- Submitted 2026-10-12: `eec00005-…` header + `2cc00005-…` search,
  submission `58711c06-…` (WAITING_FOR_REVIEW). Next: `release attach ios`
  after approval, then check playback on a device.

## 2026-10-11 - Scene switch tinted old rows with the next scene's color

Dogfood: tapping another scene colored a row of the old list before the
new list showed up. Cause (class: rows keyed by the *active* scene
instead of the scene their list belongs to): a tap moves
`activeSceneName` (studio: the preview name) at once, the old rows stay
until the next `GetSceneItemList` answer, and item ids repeat across
scenes - the row's color key `<new scene>|<old id>` hit the next scene's
item. Same key fed the row's eye / lock: a tap in that window sent
`SetSceneItemEnabled` / `Locked` for the next scene's item with that id
(another source, possibly live).

- Fix: `SceneItemTile._sceneName` resolves `parentGroupName` >
  `DashboardStore.sceneItemsSceneName` (set together with the list) >
  the old active / preview fallback. Steady state is unchanged; only the
  switch window differs.
- Tests: `test/dashboard/scene_item_tile_switch_test.dart` - untinted
  old row while a switch is in flight + tinted after the list lands,
  exposed studio preview pick, and the eye's `SetSceneItemEnabled`
  targeting the row's own scene (fake peer); all three fail on the old
  code.
- Also reported in the same session, not a bug: a color missing on the
  phone didn't reproduce (live store test + the real app on the
  simulator tint the MacBook OBS item); the gotchas doc has the live
  answers and probes.
- Left out: the Edit Visibility pane's hidden-item lookup also keys on
  the active scene (`visibility_slide_wrapper.dart`) - same window, but
  it needs id **and** name to match, and switching its key would move
  saved hidden entries for exposed-studio-mode users.

## 2026-10-11 - Edit Visibility pane as a pill, iOS mute speaker

User: the Edit Visibility buttons that slide in from the left of each
scene item looked awful. Cause: the pane stacked an 18 pt icon over a
label inside a 48 pt row - the content didn't fit, so "Hidden" spilled
past the box's border - and `CustomSlidableAction` aligns (not
stretches) its child, so the box shrank to a 43 pt blob. The eye was a
Material glyph next to iOS lock / filter glyphs everywhere it appears.

- **Pane** (`visibility_slide_wrapper.dart`, scene items + audio +
  canvas items): one 28 pt pill, icon + label side by side, status-pill
  grammar - visible lit (onSurface 14% fill / 45% border), hidden the
  neutral hairline pill; max 104 pt, pinned left (tablet panes are
  wide), content scales down on 320 pt phones.
- **Glyphs**: audio mute speaker_2_fill / speaker_slash (same as the TTS
  toggle). An iOS eye (eye_fill / eye_slash) everywhere was tried and
  **reverted after dogfood** - the user prefers the Material eye; it stays
  app-wide, the pill included.
- **Splash** (dogfood): `CustomSlidableAction` wraps its child in an
  `OutlinedButton`, which painted a Material ink splash across the pane on
  tap. The pane is now an `Expanded` > `Pressable` (haptic, press scale /
  dim like the row toggles) over the full pane, so the hit area is
  unchanged.
- **Verified**: `tool/widget_shots/visibility_toggle_shots_test.dart`
  (pane on phone / 320 pt / tablet, row eyes beside the lock, audio rows
  + audio pane) looked at; neighbors re-rendered (source colors, canvas
  badge). The Filters sheet polls OBS on a timer, so it has no headless
  shot.

## 2026-10-11 - Header asset v2: the first iPhone crop model was wrong

The header + search assets from 2026-10-10 were approved and live. On
the user's iPhone 17 Pro Max (440pt) the search card matched the mockup.
The header felt roomy: everything was ~23% smaller than designed and
the text sat further in. `measure.py` on the live screenshot shows iOS
handles a **21:9 header differently from the 16:9 universal**. It fits
the image to the header box minus the 60pt status bar + buttons row,
fills that row with a blurred mirror of the image's top edge, and shows
**94% of the width** (x 109-3716; ~86% on a 402pt iPhone, computed). We
had designed for the universal's "cover" crop (73% visible). Fixed:
`engine/creative/check.py` now models this, and its mockup reproduces
the live screenshot. The `header` layout is v2 (headline 245 px, larger
devices). The search card got slightly bigger copy and devices too. The
store-shots AGENTS.md table + lesson and the `store-screenshots` skill
are corrected. `release assets ios` now treats a file as already uploaded
only when its name *and* byte size match, so a re-render can keep its
name.

Same day: the search card was zoomed in further (v3: headline 272 px, sub
128 px, copy from x 400, tablet bleeding off the right edge) after the
user found v2 still roomy. Header v2 + search v3 submitted (`1ec1788c-…`).
The first try failed with 409 DUPLICATE, because Apple wants unique
asset reference names; the tool now timestamps them. The store-shots
layouts now also work for iPhone-only apps (no `shot2`) and take
`copyScale` for longer headlines. The any-app recipe is in store-shots
AGENTS.md.

## 2026-10-10 - App Store header + search results: one image per slot

The approved universal creative asset (5244×2950, live since 2026-10-09)
looked wrong on the user's iPhone. The header cut off most of the
headline, and the search card showed everything with lots of empty space.
Measured from the user's screenshots (template-matching the universal
image into them, score 0.98):

- **Header on iPhone 6.9″** (*wrong for a 21:9 header, see 2026-10-11 -
  this is how the 16:9 universal behaved*): the header is shown at full
  height, but only the centre **72.7%** of its width is visible (header px x 524-3316),
  as 1320×778 screen px under the status bar and the back/share buttons
  (header px x 651-930 / 2911-3190, y 394-673). Below that comes a hard
  edge, then the app icon row.
- **Search card on iPhone**: the whole 3:2 image, about 400pt wide.
- Apple publishes no safe area in pixels. Its PSD templates
  (devimages-cdn `creative_assets-*-template-static.psd`) have an "Art
  Safe Area" layer: header 1646×661 @ (1097,493), search 2168×1030 @
  (836,765), universal 1402×962 @ (1921,660).
- Live spec (`appAssetLibraryRefData`): header-only `i3840x1646a0` (PNG),
  search-only `i3x2w1920~3840a0` (1920×1280 to 3840×2560, JPG/PNG),
  universal `i5244x2950a0`. One asset per slot (`maxCount` 1).

Done:
- Composer: new `header` + `search` layouts and `apple-header` /
  `apple-search` sets (store-shots). The header puts the headline left of
  centre below the back button, and the devices right of centre, clear of
  the share button. The search card fills the frame with bigger copy and
  devices.
- `release assets ios [files...]`: default `header.png` + `search.png`.
  Apple's spec matched to each file's size picks its slot, and both go in
  one review submission. `release attach ios`: places the newest approved
  asset per slot, deleting the previous placement first.
  `assetPlacements` now passes `include=appStoreVersionLocalization`.
  Without it Apple returns no relationships, and attach could not see
  what was already placed.
- Submitted both for review (see handoff).

## 2026-10-07 - Pricing: 2026-10-05 batch confirmed live; tool misread fixed

The scheduled App Store price changes DID take effect on 2026-10-05 as
planned - `inspect_products.dart`'s "(N via scheduled price changes not
yet in effect)" (29 monthly / 33 yearly, constant for two days) was a
tool artifact, not Apple being stuck. Ground truth via the public
storefront pages (`apps.apple.com/<region>/app/obs-blade/id1523915884`,
In-App Purchases JSON): CA $6.99/$70.99, JP ¥860/¥8,700, TR ₺294.99/₺2,949.99
- all the NEW prices. Apple's ASC API keeps both records after activation:
the grandfathered old price (`startDate` null, `preserved: true`) and the
scheduled record with its now-past start date. Both
`inspect_products.dart` and `audit_prices.dart` treated only
`startDate == null` as current; fixed to pick the latest record with
`startDate <= today` as live and only future-dated records as scheduled
(`23e82509`). Re-run: 175/175 parity OK on both subs, no pending lines.
The ASC web UI groups those territories under their effective date
(Subscription Prices → View All: "Oct 5, 2026 — 33 Countries or Regions").

## 2026-10-07 - Release: 4.1.0 live on both stores

4.1.0 build 2026100501 (release commit `4c0c3e28`, approved on both
stores after the 2026-10-05 promote) published: App Store via
`release publish ios` (`READY_FOR_SALE`, manual release to everyone),
Play by the user in the Console (managed publishing, production at 100%).
Tag `4.1.0` pushed.

The Play publish surfaced a **stale-language trap**: the store listing had
two languages - en-GB (the listing's *default*, with the pre-4.0
screenshots + text) and en-US (everything the tooling ever pushed). Every
`metadata android` run only updated en-US, so the queued 4.1.0 changes
previewed the old screenshots and the user held the publish. Fixes:

- Synced en-GB = en-US (text + all images, SHA-verified server-side
  against the repo) via a throwaway `fastlane/metadata/android/en-GB`
  copy + the metadata lane, then removed en-GB: the Console's default
  switch needed **en-US translations on all in-app products** first -
  tip_1/2/3 + blacksmith only had en-GB; added en-US copies via
  `oneTimeProducts:batchUpdate` (the legacy `inappproducts` PATCH 400s on
  full/partial bodies, and tip_1 was already migrated to the new model,
  which the legacy API refuses outright). After publish the listing reads
  `languages: en-US` via the edits API.
- New preflight guard (`f77e9167`): `release preflight` fails when the
  Play listing has languages beyond `fastlane/metadata/android`, so this
  drift can't come back.
- Full both-store listing audit before publish (throwaway ASC + Play
  reads): App Store 4.1.0 fully matches the repo (text, URLs, 14
  screenshot md5s, App Preview present); Play matches byte-for-byte
  (text, video URL, 21 screenshots + feature graphic + icon sha1s).

Watch: crash reports / reviews for 4.1.0.

Same session, after the publish:

- **Website 4.1 copy live** - `pending-4.1/` → `site/index.html` +
  `deploy.sh`, verified "OBS Blade 4.1" on https://obs-blade.kounex.com,
  `pending-4.1/` deleted (its AGENTS.md section removed too).
- **iOS 27 creative asset designed** (user asked about the new Header /
  Search results slots): one **universal** 5244×2950 composition via a new
  `universal` layout in the store-shots composer (`apple-universal` set) -
  mark + headline left, iPad + iPhone right, all focal content inside the
  centre safe zone; simulated header/search crops checked. User approved
  it; canonical copy now versioned at `fastlane/assets/ios/universal.png`.
- **Creative asset shipped via new tooling** (`0785d265`): `tool/release`
  learned the App Store Connect **Asset Library API** (OpenAPI spec:
  `appAssetLibraries`, `appAssetLibraryImages`, `appAssetLibraryPlacements`,
  standalone review via `reviewSubmissions` + `reviewSubmissionItems` with
  an `appAssetLibraryImage` item). `release assets ios` validates the PNG
  against Apple's live spec ref data (`appAssetLibraryRefData` - the spec
  serving both PRODUCT_PAGE_HEADER_ASSET + APP_STORE_SEARCH_RESULTS_ASSET),
  uploads (reserve → chunks → commit → poll), and submits for review on
  its own; `release attach ios` places the approved asset on the live
  version's header + search placements (the Console "Publish" equivalent -
  unprobed until the first approval). First run: asset `aa400005-…` from
  `fastlane/assets/ios/universal.png`, standalone submission
  `5e6df008-…` → WAITING_FOR_REVIEW. Play has no equivalent slots (its
  feature graphic already exists), so this is Apple-only.
- **Review gallery hosted:** https://obs-blade-gallery.kounex.com -
  nginx `obs-blade-gallery` container (:8460,
  `/volume1/docker/obs-blade-gallery/`) serves the composer's `out/`
  read-only (re-renders live), Cloudflare tunnel ingress + CNAME +
  Access app behind the same Authentik "Password Protected" policy as
  fleet.kounex.com; on the fleet board via it-env catalog.

## 2026-10-06 - Scene item rows show OBS' source colors (branch `feature/preview-transitions`)

User-facing: OBS 32 lets streamers color-code sources (Sources dock ->
right-click -> Set Color) to scan a busy Sources list; the dashboard's
Scene Items list now tints its rows the same way (read-only - setting
colors stays OBS-side).

- **Facts first** (obs-studio + obs-websocket master, added to
  `obs-protocol-gotchas.md` § Source colors): the color lives on the scene
  item's **private settings** (`color-preset` 0/1/2-9 + custom `color` in
  Qt `HexArgb`), read via `GetSceneItemPrivateSettings` (5.6+,
  undocumented-but-stable, gated on `availableRequests`); group children
  are looked up by the parent group's source name; **no event** fires on a
  color change, so the fetch rides the scene-item list reads (one batch
  per applied list) and a change in OBS appears with the next read.
- **Color math** (`lib/utils/scene_item_color.dart`): presets render at
  33% alpha in OBS' exact palette; custom `#AARRGGBB` maps directly;
  preset 1 with an empty / missing color renders untinted like OBS.
- **Store** (`DashboardStore.sceneItemColors`, keyed
  `<sceneName>|<sceneItemId>`): batch answers set / drop entries; items
  removed from a scene get reconciled out; a failed read keeps the cached
  color; old OBS gets no color requests at all.
- **UI**: the tile wraps its row in the tint inside the Slidable, so it
  travels with the row and slide actions stay behind; no color = the
  exact previous rendering.
- **Verified**: 5 helper unit tests (full preset / custom / garbage
  matrix), 4 fake-peer websocket tests (batch sceneNames incl. group
  children, unsupported OBS, color cleared, item removed), widget shots
  of every state (untinted baseline, presets, custom translucent /
  opaque, tinted group + indented child, locked + hidden tinted row,
  tablet) - looked at, tints full-width with readable icons / text.
- **Left out**: setting colors from the app, canvas scene items (the
  extra-canvas item list), light-theme contrast tuning beyond what the
  33% alpha gives.

## 2026-10-06 - Scene preview plays OBS' scene transitions (branch `feature/preview-transitions`)

User request: the preview cut instantly while OBS faded / swiped. The
preview is a `GetSourceScreenshot` loop of the program *scene*, so OBS
can't hand us mid-transition frames (transitions aren't screenshottable) -
the app plays the transition itself. Experiment branch, not on master.

- **Facts first** (probe on the MacBook's OBS 32.2.2 / obs-websocket 5.7.4
  + source reads, added to `obs-protocol-gotchas.md` § Scene transitions):
  `CurrentProgramSceneChanged` only fires once the transition ENDED;
  `GetCurrentProgramScene` at `SceneTransitionStarted` already names the
  incoming scene; settings come without defaults; override duration
  defaults to 300 ms.
- **Tracker** (`lib/utils/preview_transition/`): frames are tagged with
  their scene; a pure `PreviewTransitionTracker` shows / holds (≤ 400 ms) /
  starts a transition. Contexts come from app switches
  (`setActiveSceneName`) and `SceneTransitionStarted`, which also triggers
  the early program read - **side effect: switches made elsewhere now move
  the scene tiles + items at the transition's start** (before: at its
  end, so the tile highlight ran a full duration late).
- **Look** = OBS' own math (`plugins/obs-transitions`): fade, fade to
  color (switch point, ABGR color), swipe (in/out, 4 directions), slide,
  luma wipe (OBS' 34 masks bundled in `assets/luma_wipes/`, GPL-2.0+, +
  `shaders/luma_wipe.frag`), stinger = hold, cut at its transition point
  (its video is a private source of the transition), plugin kinds
  (Move, ...) = crossfade. Duration: override > current > measured
  Started→VideoEnded > current.
- **UI**: `ScenePreviewImage` (inline + fullscreen) keeps the live frame
  underneath and paints the transition on top; reduce motion cuts.
  Settings → Dashboard → **Preview Transitions** (on by default).
- **Verified**: 25 tracker/spec unit tests, 12 store tests on the fake
  peer, 5 widget tests, widget shots of every kind mid-way (+ 4:3 canvas,
  settings row), and `tool/obs_local/preview_transition_live_test.dart`
  against the real OBS: dashboard follows a switch from elsewhere after
  ~5-20 ms, the preview transition starts 20-65 ms after the switch with
  the right kind / duration / direction (override Fade 1200 ms while
  Swipe is current; a settings change without event picked up).
- **Review round** (fresh-context reviewer, 9 findings, 6 real): studio
  mode no longer moves tiles early (a cancelled T-bar drag sends no program
  event - verified live, tiles stay, preview returns 26 ms after release);
  Cut resolves at once, app taps resolve alongside the program read (live:
  transition 14-17 ms after the tap); a spec only applies to its target;
  stingers without readable settings cut mid-video (measured); caches
  cleared on reconnect / collection change; widget decode races closed.
  Not real: stale replay after a canvas view (the suspend resets the
  transition), cache-evicted "from" frame (it's the frame on screen).
- **Left out**: manual T-bar timing (plays over the configured duration),
  fade to black, other canvases, settings of non-current transitions (kind
  defaults), quick transitions reusing the current transition's name (run
  at its duration).

## 2026-10-05 - Release: 4.1.0 promoted to review (both stores)

Beta build **2026100501** (release commit `4c0c3e28`) went out in the
morning (TestFlight `VALID` + Play internal; store notes unchanged from
2026100402, TestFlight "What to Test" = build-8 list). The user's dogfood
verdict on the session-history wave was "looks very very good", so the same
build was promoted in the afternoon: `metadata ios` created App Store
version 4.1.0 (notes, 14 committed screenshots; the App Preview carried
over from 4.0.1 - verified `COMPLETE` via the ASC API with a throwaway
script riding the release tool's `AppStore` client), `metadata android`
pushed the regrouped Play description + graphics (managed publishing holds
them), `submit ios` (manual release) and `promote android --rollout 1.0`
(user picked 100% over a staged 20%). State: App Store 4.1.0
`WAITING_FOR_REVIEW`, Play production 4.1.0 [2026100501] in review at 100%.
Next: both approved → `release-publish` (`publish ios` + the Play Console
**Publish** button, tag `4.1.0`), then the website's `pending-4.1/` copy
goes live.

## 2026-10-05 - Chat: session-history cap is user-configurable (default 50k)

The `ChatHistoryStore` cap (messages kept beyond the 500-row live
buffers for the viewer cards) was a hardcoded 200k const
(`kChatHistoryCap`). It's now a setting with a UI:

- `lib/stores/views/chat_history.dart`: the const split into
  `kChatHistoryCapMin` (10k) / `kChatHistoryCapDefault` (**50k** - down
  from 200k, ~64 MB worst case at the capacity spike's ~1.25
  KB/message) / `kChatHistoryCapMax` (200k). The store's `cap` is
  settable at runtime: lowering trims the oldest entries (author index
  included) immediately, raising un-gates growth; values clamp into
  range. The persisted value (new additive `SettingsKeys.ChatHistoryCap`
  int, `chat-history-cap`) wins at construction; a constructor `cap:`
  seam (verbatim, unclamped) keeps tests free of the settings box and
  small-numbered. `chatHistoryEstimatedMb` pins the estimate (13/64/128/
  256 MB at 10k/50k/100k/200k).
- Options sheet (`native_chat_options_sheet.dart`): new "Session
  history" entry in "All chats" → own sheet page (back-chevron pattern):
  explainer (session-scoped, cleared on sign-out/app close), 10k-200k
  slider in 10k steps ("50,000 messages" readout), and a "Memory usage"
  row with the worst-case estimate colored by `AppStatusColors` -
  `reachable` ≤ 75 MB (the 50k default reads green), `warning` ≤
  150 MB, `destructive` above. Writes persist and apply to the live
  store at once; Reset restores 50k. `_AppearanceSlider` gained
  optional `divisions` / `valueText`.
- Tests: store cap defaults/persistence/clamping/live-trim/growth +
  the options page (slider steps, estimate colors at low/mid/max, box
  persistence, live-store apply); widget shots
  (`options_sheet_shots_test.dart`) at default/100k/max (the three
  color states), phone + 320 pt.
  The old 201k-fill eviction test now runs at cap 1000 via the seam
  (same mechanics, much faster).

## 2026-10-05 - Chat: resume catch-up for Twitch + Kick (background window no longer lost)

Spec: [`superpowers/specs/2026-10-05-chat-resume-catch-up-design.md`](superpowers/specs/2026-10-05-chat-resume-catch-up-design.md).
Dogfood report: after a longer iOS background stay, combined chat showed
only YouTube catching up (its cursor poll is zero-loss) while Twitch
"flooded" back live with the whole background window missing - EventSub
does not replay a lost session and the connect-time history backfill runs
once per session; Kick's backfill only ever filled an empty buffer.

- Both native stores gained `reconnectAfterResume()`, hooked in
  `main.dart`'s lifecycle observer next to the existing YouTube one
  (`_AppLifecycleObserver`, `AppLifecycleState.resumed`). Twitch
  restarts via `connectChat()` when `chatConnection` is `reconnecting` /
  `failed` (guarded by `_eventSub != null` so a never-connected session
  isn't started); Kick via `_restartConnection()` on `reconnecting` /
  `error` (guarded by a channel selection). The EventSub backoff sleep
  is a non-cancellable `Future.delayed`, so "immediate" is a store-level
  restart - both services re-subscribe on a fresh welcome anyway, no
  service-level `reconnectNow()` needed.
- On resume both stores re-fetch history for the background window and
  merge it **mid-buffer**: timestamp-sorted insert, deduped by message
  id, **not** flagged historical (join-history styling stays a connect
  thing), and TTS-silent (the TTS feed only sees live appends). Twitch
  uses `recent-messages.robotty.de` with limit **800** and honors the
  existing `TwitchChatLoadHistory` setting (a user who disabled
  join-history gets no fetched resume history either); Kick uses the
  channel service backfill (~50 rows, all Kick keeps).
- Gap marker: when the fetched window's oldest row postdates the buffer
  row it ACTUALLY lands after by more than **2 s** (epsilon - judged
  against the insertion predecessor, not the stale pre-fetch tail, so
  live rows bridging the window mid-fetch don't raise a false marker),
  that row's id lands in the new `resumeGapBoundaries` observable set.
  Native Twitch / Kick timelines prepend a `ChatResumeGapDivider`
  ("Some messages while away are missing", `native_chat_chrome.dart`,
  platform-brand color) on those rows; combined chat inserts a synthetic
  `ChatResumeGapMarker` item (key `<platform>:resume-gap:<id>`) into the
  merged timeline, rendered full-width without the source wash and
  borrowing its boundary row's zebra-parity slot so the striping below
  it doesn't flip.
- Boundary ids die with their row: `_trimMessages` (Twitch + Kick), the
  Twitch mid-switch buffer trim, and Kick `releaseScrollback` / `/clear`
  / `reloadChannels` retirement evict them; nothing is persisted. The
  Twitch channel-switch buffer SWAP deliberately keeps them - the
  divider correctly reappears on switch-back. Cap trims during catch-up
  keep feeding `ChatHistoryStore` (the eviction feed point is
  unchanged).
- Mid-buffer inserts don't touch `_arrivalSeq` itself, but growing the
  buffer shifts the position-derived seqs of every row below the insert
  (base = `_arrivalSeq - length + 1` moves with the length) while
  notices keep absolute `afterSeq` - the catch-up decrements the anchors
  in the shifted region, so a /clear banner stays glued to its row
  instead of hopping down by the insert count. Twitch catch-up is
  skipped while `chatConnection == connecting` (a resume mid-initial-
  connect is covered by the join backfill; an interleaved insert could
  mis-order against its prepend), and Kick's hook explicitly no-ops
  `connecting` / `idle` (the in-flight connect flow owns the window; the
  Pro-gate idle is no-connection-by-design, not a dead socket).
- Unread pills: deliberately no special-casing for catch-up rows (left
  as-is after review) - a resume catch-up counts as new arrivals like
  any insert (timeline-length delta), and combined chat's gap-marker row
  adds +1 to that delta while the native timelines render their divider
  inside a message row. Either counting is defensible: the rows ARE new
  to the reader vs. they were said while the app was away, not while the
  reader watched.
- Known limitation: a stale-`live` socket after iOS suspend can't be
  distinguished from a healthy one (services expose no liveness probe),
  so it's left to the watchdog / keepalive (self-heals in seconds); the
  catch-up fetch covers the window regardless - same philosophy as the
  YouTube hook. The symmetric gap case is deliberately unhandled too:
  when the fetch window sits inside live coverage (a hole in live
  DELIVERY, not in the history), nothing is fetched and no gap is
  marked - too narrow to chase.
- Widget shots: `tool/widget_shots/chat_resume_gap_shots_test.dart`
  (Twitch / Kick, phone + 320 px narrow, combined phone + tablet).

## 2026-10-05 - Chat: user cards remember the session beyond the 500-row buffer cap

Follow-up to the same-day capacity spike: messages evicted at the
500-row buffer cap were gone from the user card entirely. The card now
merges a session-only history with the live buffer, so a chatty
channel's evicted rows still show on a chatter's card. In-memory only -
nothing is persisted, an app restart starts empty.

- New `ChatHistoryStore` (`lib/stores/views/chat_history.dart`): one
  global FIFO cap of **200,000** messages across all three platforms
  (per the spike, full freezed models ≈ 1.0-1.4 KB → worst case ~250 MB,
  accepted for a session store; per-platform caps were considered and
  dropped - one chatty channel shouldn't eat another platform's room
  less, the card query is what matters). A per-(platform, channel,
  author) queue index keeps the card lookup microsecond-cheap; global
  eviction pops the index front (per-author order is the filtered global
  order, so that's O(1) and correct).
- Fed **only** at cap-eviction points (Twitch `_trimMessages` incl. the
  channel-switch buffer trim, YouTube page trim / `releaseScrollback` /
  send echo trim, Kick `_trimMessages` / `releaseScrollback`) - history
  and live buffer never overlap. Twitch snapshots the tombstone state
  (deleted / marker / actor) at feed time, before `_forgetEvicted` wipes
  the live records; YouTube / Kick freeze the model's own tombstone
  flag.
- Erasure is only: a channel leaving the list wipes that channel's rows;
  Twitch / YouTube sign-out, dead session and auth reset wipe the
  platform's; an app restart starts empty. **`/clear` (Twitch, Kick)
  deliberately keeps the history** (ratified after review): the app's
  /clear UX is content-visible tombstones - cleared rows stay visible,
  dimmed, with the marker - so the history mirrors it, and rows evicted
  after a /clear carry that tombstone into their snapshot. **Kick
  sign-out deliberately keeps them** - Kick keeps its buffers on
  sign-out (anonymous reads), so the history follows suit. YouTube keys
  by the channel **entry label**, so the auto-rollover to the next
  stream keeps the history (test in
  `youtube_channel_rollover_test.dart`). Known limit, deliberate: a
  message deleted after it was already evicted keeps its feed-time
  snapshot - the delete event can't find it anymore.
- `messagesForChatter` (all three stores) now returns
  `List<UserCardMessage<T>>` (message + nullable tombstone snapshot;
  null = still live), everything retained, newest first as before - the
  old 20-row cap is gone, the card bounds the display instead. Stores
  take a `chatHistoryResolver` ctor seam (default: GetIt, guarded -
  absent in tests that don't register it); `ChatHistoryStore` is a lazy
  singleton in `main.dart`.
- Card UX (all three sheets, shared `UserCardHistoryList`): the retained
  rows render in a lazy `ListView` inside `NativeChatSheetScaffold`
  (new `bodyIsScrollable` - the scaffold slots it with bounded height
  instead of wrapping it in another scroll view; pinned name / facts /
  LIVE / footer unchanged). First **50** rows shown, then a "Show X
  older messages" button (X = remaining retained; hidden at ≤ 50;
  screen-reader label "Show X older messages from \<name\>"; one-way,
  resets when the card reopens).
- Scaffold edge case: the short-sheet fallback (phone in landscape -
  everything scrolls together) can't host a lazy list. Small histories
  (≤ 50) join the shared scroll as before (`bodySharesScrollWhenShort`;
  the list goes shrink-wrap + non-scrolling when the height constraint
  is unbounded); a longer one keeps the pinned layout, whose slots
  scroll on their own.
- Tests: `chat_history_store_test.dart` (incl. a 201k-fill global
  eviction + index consistency), per-store history integration groups
  (eviction / scrollback / wipes / merge order / Kick keeps-on-logout /
  YouTube rollover), card tests (fully-evicted chatter, merge order,
  50-row button + semantics + lazy build on scroll, no button at ≤ 50).
  Two existing card tests updated for lazy rows (offscreen rows aren't
  built anymore).

## 2026-10-05 - Chat: user-card history timestamps on YouTube/Kick + history-capacity spike

User report: the user card's message history shows no timestamps for
YouTube (Kick had the same gap). Plus a sizing question: messages
evicted at the 500-row buffer cap are gone entirely - how much history
could a separate retention list keep?

- Fix (`6e015a6b`): `YouTubeChatMessageRow` / `KickChatMessageRow` got
  Twitch's `showTimestamp` param (forced `formatChatMessageTime` span
  regardless of the timeline setting, semantics label included), and both
  user-card sheets pass it on their history rows. Reviewer-approved.
- Capacity spike (`test/chat/chat_history_capacity_test.dart`, skipped
  by default - run with `--run-skipped`): realistic generated messages,
  RSS-slope memory + churn + query + JSON sizing. Findings: full freezed
  models cost **~1.0-1.4 KB/message** (Twitch/YouTube/Kick alike -
  strings dominate) → 100k ≈ 120 MB, 500k ≈ 600 MB; a slim history
  record (id, author, timestamp, text) costs **~0.5-0.6 KB** → 100k ≈
  55 MB, 1M ≈ 550 MB. Eviction-path churn is ~5 µs/msg *including*
  generation (append + per-user index insert alone is sub-µs); a
  per-user `Map<authorId, List>` makes the card's last-20 query
  microsecond-cheap (full scan: ~0.5 ms at 100k, ~6 ms worst case at
  500k). JSON for persistence: ~160 B/entry → 100k ≈ 15 MB, encode
  ~200-400 ms / decode ~140-390 ms (load lazily / per platform if
  persisted). The full models declare `toJson: false` - persisting them
  would need new serializers; slim records are trivially persistable.
  Sweet spot: slim records, per-platform lists, ~100k/platform
  (≈55 MB each) - full-fidelity rows stay viable for a small recent
  window via the live buffer. Not built (user is deciding).

## 2026-10-05 - Chat: YouTube poll died on a timeout/ban event (uint64 as string)

User report (dogfood, after the background-recovery work): a YouTube
chat in combined chat went to Failed after backgrounding, Retry and even
an app restart failed again at once; Settings → Logs showed
`YouTube chat poll failed - _CastError: type 'String' is not a subtype
of type 'num' in type cast`.

- Root cause: `userBannedEvent` messages carry
  `userBannedDetails.banDurationSeconds`, a YouTube **`uint64`** - and
  Google serializes 64-bit fields as JSON **strings** (discovery doc:
  `type: string, format: uint64`, same rule as `concurrentViewers`,
  which the code already parsed defensively). The model cast
  `as num?` threw on the first timeout/ban in the read chat; the poll
  loop treats an `Error` as a bug, not a network state, so the chat went
  terminal-Failed. A restart failed again because the first page of a
  poll is recent history - the offending event was still in it. The
  docs-built fixture encoded the wrong assumption (`300` as a number),
  so tests passed against a body YouTube never sends.
- Fix: `banDurationSeconds` parses from both forms
  (`_uint64FromJson` in `lib/types/classes/youtube/youtube_chat_message.dart`);
  the fixture now carries the wire-realistic `"300"` string; a
  service-level test parses a banned-event page end to end. Checked the
  whole YouTube layer against the discovery doc: the other numeric chat
  fields (`pollingIntervalMillis`, super-chat `tier`, `memberMonth`,
  `giftMembershipsCount`) are `uint32`/`int32` = JSON numbers, correctly
  cast as-is. Rule + sibling list noted in
  `docs/youtube-native-chat-audit.md` (§ Receive) and a checklist row in
  `docs/chat-journey-checklist.md` § Network-facing code.
- Open (verify on device): the ban *request* sends the duration as a
  JSON number - Google accepts both forms for `uint64` inputs, but a
  live timeout via the mod sheet is still unproven (handoff's
  unverified list).

## 2026-10-04 - Chat: notice rows re-faded on every arrival at the buffer cap

User report (dogfood): in combined chat, social rows (subs,
announcements) replayed their fade-in entrance on every new message -
suspected correctly that it starts once the buffer is full and drops
the oldest row.

- Cause: the Twitch and Combined timeline `ListView.separated`s built
  rows **without keys**. At the 500-row cap every arrival evicts the
  oldest row, shifting every row one index up; unkeyed sliver children
  rematch by index, and wherever the row type at an index flipped
  (message ↔ notice ↔ history-divider wrapper), the subtree - including
  the notice row's one-shot `StaggeredEntrance` controller - was
  discarded and rebuilt, replaying the entrance for rows already on
  screen. Kick / YouTube keyed only the *inner* row widget, which the
  zebra-tint / divider wrappers defeat at the sliver-child level.
- Fix: all four native timelines wrap the outermost row in a
  `KeyedSubtree` with a stable per-item key (Twitch view uses the
  combined store's scheme: `twitch:<id>` / `twitch:notice:<id>` /
  `twitch:system:<kind>:<seq>`; combined uses `CombinedItem.key`) **plus
  `findItemIndexCallback`** on the `ListView.separated` - keys alone do
  nothing in a builder-backed sliver: `SliverChildBuilderDelegate`
  relocates keyed children only via `findIndexByKey`, which returns null
  without the callback (verified against SDK `sliver.dart` /
  `scroll_view.dart`; `ListView.separated` maps item index → child index
  ×2 itself). New row in `chat-journey-checklist.md`.
- Tests: regression tests in `native_twitch_chat_view_test.dart` +
  `native_combined_chat_view_test.dart` (500-row cap, settle a notice's
  entrance, one more arrival → same `StaggeredEntrance` State instance;
  a genuinely new notice still animates) - both failed pre-fix (state
  defunct/recreated), pass now; each half of the fix is pinned
  separately. Full chat gate clean (1508 tests).
- Known leftover: a row that gains / loses the history-divider `Column`
  wrapper rebuilds once (wrapper type changes below the key) - rare,
  only when the first-live row itself is evicted.
- Not on a device yet - on-device check: busy capped Twitch / combined
  chat, watch a sub or announcement stay put when new messages arrive.

## 2026-10-04 - Docs restructure: archive moves, deletions, changelog split

New `docs/archive/` holds concluded records: the three one-shot audits
(hive-ce-source, dashboard-store-websocket, websocket-connect), all 20
shipped SDD plans (`archive/plans/`), 25 shipped-feature specs
(`archive/specs/`), the redesign process docs (`archive/redesign/`), and
the pre-4.0 half of this changelog (pointer above). Deleted:
`superpowers/specs/2026-09-08-ui-iteration-4.0-design.md`,
`redesign/2026-iteration/token-discipline.md` + `dashboard-composition.md`
(wrong since the chat pane removal, `d63e9bdc`), and the unreferenced
`docs/fixtures/pre-hive-ce-adapters/`. Parallel pass trimmed the 12 living
docs; AGENTS.md slimming follows.

## 2026-10-04 - Combined chat: each platform keeps its channel emotes

User report: in ohnePixel's Twitch chat, lines like "SunflowerJam Dance"
showed as text while other emotes rendered. Checked live: SunflowerJam
is in ohnePixel's 7TV set (since 2022-02), Dance in his BTTV channel
set - both channel emotes, neither global; the user watched the
channel in a combined chat with Kick.

- Cause: `ThirdPartyEmoteStore` is shared by Twitch and Kick, and its
  "a superseded fetch must not apply" guard was one counter for the
  whole store - in a combined chat the first platform's connect fetch
  was discarded when the second started, so only the globals rendered.
  Now each source (FFZ / BTTV / 7TV) of each scope (global, a
  broadcaster) remembers the fetch it came from; a result applies only
  over an older one, and a source that fails on a refetch keeps its last
  good catalog (the background network failures used to blank a scope).
- Twitch sign-out no longer clears the shared catalogs (public data;
  it wiped Kick's channel emotes too).
- Not covered (known gaps): 7TV personal emotes (EventAPI), a shared
  chat's source channel's emotes (rows use the viewed channel's set).
- Tests: `third_party_emote_store_test` (two channels at once both land,
  a failed source keeps its catalog - both fail on the old store; the
  same channel's superseded fetch still can't overwrite),
  `twitch_chat_store_test` (logout keeps the shared catalogs).

## 2026-10-04 - Chat after the background; grouped scene item toggles

User reports: (1) after a while in the background, a combined chat with
YouTube failed and the header's Retry kept failing until the app was
fully closed; (2) the eye / lock of a scene item inside a group did
nothing.

- (1) Dogfood Settings → Logs (`app-log.hive` pulled with `devicectl
  device copy from`): `YouTube chat poll failed - ClientException: Write
  failed` (and Kick once) right after the resume; repeats are rate-
  limited out of the log. The poll treats it as transient and retries -
  on the same long-lived `dart:io` client whose pooled connections iOS
  took away; a restart (new client) fixed it. `RenewingHttpClient`
  (`lib/utils/`): a connection-level failure (SocketException /
  HttpException / ClientException) swaps in a fresh client, so the
  caller's own retry goes out on new connections (nothing is resent -
  a POST may have arrived); `renewAll()` on app resume, before
  `reconnectAfterResume`. Default client of every YouTube / Kick /
  Twitch service (21) + the YouTube emoji store. Related:
  flutter/flutter#116101 (iOS sockets defunct after ~5 min in the
  background). The log shows the same long-lived clients failing with
  `Bad file descriptor` again and again for minutes - a dead pool, not a
  one-off; still to be confirmed on the device.
- Review fix: `IOClient.close()` always closes with force (http 1.6.0),
  so renewing aborted requests still running (a send, a device-code
  token poll, a refresh). The client now owns its `HttpClient` and
  closes it without force - idle connections go, running requests
  finish. Resume renews only after a real paused / hidden (not Control
  Center, Face ID, a system sheet).
- (2) obs-websocket names a grouped item's change by its group (a group
  is a scene - source checked, see the gotchas), and the dashboard -
  which confirms a toggle only through that event - dropped every event
  not about the displayed scene. Events of a shown group now patch its
  children; the displayed scene's events only its top level (a child
  sharing a top-level id used to flip along).
- Tests: `renewing_http_client_test` (renew on connection failures only,
  renewAll, the YouTube poll's retry after "Write failed" reads again),
  `state_ordering_test` group case (fails on the old code).

## 2026-10-04 - Busy chat: what you read while scrolled up stays put

User report: in a very busy chat, an old message read while scrolled
up kept "scrolling away". Cause: every view is a top-down list at a
fixed offset, and at the 500-row cap each arrival dropped the oldest
row above the reader - the content shifted up by that row's height,
several times a second. Decision (user): keep the old rows and keep
adding below; past ~2,000 rows the view stops taking new ones.

- `ChatBufferCap` (`lib/stores/shared/`): a buffer's cap, 500 normally,
  2,000 while held. Twitch / Kick / YouTube hold the selected channel's
  buffer (`holdScrollback` / `releaseScrollback`; background buffers keep
  500), the combined store holds its merged cut and all three. The rows
  stay in the store, so deletes / bans / tombstones keep reaching them;
  Twitch keeps the delete records of rows dropped past 2,000 until
  release. Release trims back to 500 (the reader is at the bottom then).
- `ChatScrollback` (view side, all four native views): holds while not
  pinned to the newest row, releases on the way back (and on dispose);
  500 rows before the held cap the list stops taking rows - same rows,
  same order, each drawn from the store's latest copy (Kick / YouTube
  deletes swap the row object), a cleared chat empties it; the unread
  pill keeps counting the live ones.
- Combined: the merged cut is anchored at the row that was oldest when
  the hold began - raising its cap used to bring ~500 cut-off rows back
  above the reader (a jump, and a fake "500 new messages").
- Known limit: a Twitch row that dropped out of the store (past 2,000)
  can't be tombstoned anymore - the store ignores deletes for ids it no
  longer has.
- Review fix of the previous entry: the user card's pinned / body /
  footer column is a measuring layout (`_PinnedSheetLayout`) - the
  history keeps at least a third next to a tall footer (small phone,
  large text), instead of vanishing with Sign out overflowing.
- Tests: Twitch view (the read row's position is unchanged across 60
  arrivals at the cap, pill count, trim on return, freeze past the held
  cap), Twitch / Kick / combined store hold + release; user card at 1.6x
  text on a 375x667 screen, Sign out unscrolled at 1.0x.

## 2026-10-04 - Sheet pages hop like Search; user cards pin all but the history; clear platform tabs

User feedback: Search chat's transition (the options slide down, the
search sheet slides up) felt good, every other sub-page swapped content
in the same sheet and jumped to the new height. Decisions: that hop for
every sheet with a back chevron; on user cards only the messages below
LIVE scroll, the self card's account footer pinned under them; the
selected platform tab must read at a glance.

- `showChatSheetRun` (`native_chat_chrome.dart`): a run of sheets that
  replace each other. A sheet pops with the page to show next (its back
  chevron with the page it came from), null ends the run; the returned
  future waits for the last sheet (message selection chrome stays while
  Timeout / Warn is open). `NativeChatSheetBackTitle` is the shared
  chevron + title.
- Runs: native chat options (every page + Search; coming back restores
  the combined chat's platform tab), channel mod sheet (presets,
  Announce; an applied preset returns to the root), combined Moderate (a
  Twitch step opens standalone, back reopens Moderate on the Twitch
  tab), message mod sheets on Twitch (Timeout, Warn), Kick and YouTube
  (Timeout). The in-sheet `AnimatedSwitcher` step swaps and
  `chatSheetPaneTransition` are gone. Swiping a page down closes the run
  (as Search did).
- `NativeChatSheetScaffold` takes `pinned` (between header and body)
  and `footer`: user cards (Twitch / Kick / YouTube) pin facts,
  Highlight / Ignore and LIVE; the Twitch self card pins its account
  footer. Under 320 pt of room (phone in landscape) all of it scrolls
  together; a pinned block taller than half the room scrolls on its own.
- `CombinedPlatformTab`: selected = solid brand fill, glyph + label in
  the color that reads on it (dark on Kick's green); others neutral
  outline, muted label, brand badge.
- Tests: options pages / combined tab restore / channel mod steps /
  mod action steps (mid-hop both sheets, back, opener future), user
  cards (LIVE + footer stay while the history scrolls, landscape
  fallback); shots `options_page_{midway,sheet}`,
  `user_card_youtube_chatty_{scrolled,narrow,tablet,landscape}`,
  `user_card_twitch_self_chatty`.

## 2026-10-04 - Gray headings; YouTube subscriptions never reorder

User feedback on the previous two: the 17 pt headings read like one more
entry; and live subscriptions jumping to the top (after a 15-30 s check
with no sign of it running) hid channels the user was scrolling to.
Decisions: gray bold headings with more room above; A-Z stays put with
a "Live now" filter.

- `nativeChatSheetSectionStyle`: 17/w700 on the secondary text level;
  section headers get `AppSpacing.lg` above (was `sm`).
- YouTube Add chat: the subscriptions list is A-Z, always - LIVE chips
  fill in place. Under the heading: "Checking who's live 48/200" with a
  spinner while the check runs (`YouTubeLiveStatusService.check(
  onProgress:)`), then All / "Live now N" pills (only when someone is
  live) - Live now lists the live ones, most viewers first. Both take
  the same height, so the rows don't shift when one turns into the
  other. The check runs 10 pages at a time (was 6), 30 per videos.list.
- Shot harness: `MaterialApp` keyed per shot - the route was generated
  once per test, so a second `harness.shot` in the same test showed the
  first shot's widget (older multi-shot specs were affected too).
- Tests: `youtube_add_chat_sheet_test` "LIVE + viewers" (A-Z kept,
  Live now order, progress then pills with rows unmoved, no pills when
  nobody is live), service progress; shots
  `add_chat_youtube_{checking_narrow,subscriptions_narrow,live_only}`.

## 2026-10-04 - YouTube Add chat: LIVE + viewers, live subscriptions first

User request: show whether a channel is live and how many watch, in
the YouTube Add chat search. Decisions: search hits + subscriptions;
subscriptions live first, most viewers on top, the rest A-Z.

- `YouTubeLiveStatusService` (`lib/utils/youtube/`): per channel the
  quota-free `/live` page, then one `videos.list?part=liveStreamingDetails`
  per 24 channels (1 unit) - live only when started and not ended (a
  scheduled stream isn't), `concurrentViewers` when not hidden. Answers
  fill in chunk by chunk, are remembered 1 min, stop when the sheet
  closes; failures leave a row as it was (logged via `logFailure`).
- The sheet's rows show `LIVE · 23.5k` (the chip Twitch / Kick rows
  use); a fresh /live answer overrides the search index's LIVE both ways.
- Review fixes: subscriptions reorder once, when the whole list is
  checked (chips fill in place before) and rows are keyed by channel -
  a press during a reorder used to land on whichever channel moved into
  its slot; without an API key `videos.list` reads with the sign-in
  token (`YouTubeChatStore.accessTokenForRead`), with neither nothing is
  read; a `/live` read gives up after 8 s.
- Tests: `youtube_live_status_service_test` (live / scheduled / ended /
  hidden / offline, failures uncached, TTL, chunks + cancel, token
  fallback), `youtube_add_chat_sheet_test` group "LIVE + viewers"
  (ordering, search override, a press across the reorder); shots
  `add_chat_youtube_*` use a fake service.

## 2026-10-04 - Native chat sheets: Search chat back, headings above rows

User report: Search chat (opened from the options sheet) had no way
back; section headings ("All chats", TTS's Who / What / How) were
smaller than the rows under them, in every native chat sheet.

- `showChatSearchSheet(onBack:)`: from the options sheet a back chevron
  (like the options pages') closes the search and reopens the options
  sheet on the chat view (`showNativeChatOptionsSheet`, now shared with
  the bar button).
- `nativeChatSheetSectionStyle` is title3 (17/w600, sentence case)
  instead of the 11 pt caption - every user of it (options sheet, mod /
  bans / combined mod sheets, Add chat sheets, emote pickers) plus TTS's
  own section labels, which now use it.
- Removed leftovers the analyzer flagged from earlier 4.1 commits
  (unused imports / getter / variable).
- Tests: `native_chat_options_sheet_test` back chevron; picker tests read
  the sentence-case group names; shots `tts_settings`,
  `search_combined_hidden_*` (chevron), `options_*`.

## 2026-10-05 - Native chat options: All chats + per platform, combined search

User request: the platform sheets offered more than the combined chat's.
Decisions: "All chats" + platform tabs in combined (like the combined
mod sheet), the same split without tabs per platform, one search over
the whole combined timeline, account rows stay in the chat header.

- `NativeChatOptionsSheet` for every platform: Search chat, "All chats"
  (shared settings), the platform's section; combined: a
  `CombinedPlatformTab` per platform in the combo (shared with the mod
  sheet), pages (Emotes / Badges / Event messages) follow the tab.
- YouTube's own wrapper sheet (whose "Appearance" row opened the whole
  sheet, plus a sign-out row) and the YouTube / Kick option buttons are
  gone - every platform uses `NativeChatOptionsButton`; YouTube's
  "Chat setup" sits in its section.
- `ChatSearchSheet(Combined)` searches `CombinedChatStore.timeline`
  (time order, each match in its platform's row with the badge).
- Review fixes: every search (Twitch / YouTube / Kick / combined) hides
  what the chat hides (ignored users, mute words in hide mode) - with a
  "Show hidden messages" switch (user request; off by default, a line
  counts the left-out matches, shown ones are dimmed) - and draws
  deleted Twitch messages with their marker; the combined row says "in
  the combined chat" (it reaches back as far as that timeline, 500).
- Tests: `native_chat_options_sheet_test` (rows scroll into view now),
  `channel_mod_panels_test` "combined options sheet"; shots `options_*`.

## 2026-10-05 - Highlight / ignore on the YouTube and Kick user cards

User question: why only on Twitch's user card? The lists were shared
and honored by every platform's rows (and the YouTube / Kick long-press
message sheets had the rows) - only the YouTube and Kick cards never got
`ChatUserListActions`. Both cards now show them (not on your own card),
writing YouTube's display name / Kick's username - what those rows are
matched by. Every user card (Twitch too) stops at 2/3 of the screen
(`kChatUserCardMaxHeightFraction`, was 85%); a long history scrolls
under the pinned name. Tests `user_card_list_actions_test` (incl. a
20-message viewer); shots `user_card_*`.
Review fix to the entry below: the instant copy's owner crown follows
the chat the message went to (`isOwnChannel(label)`), not the selection.

## 2026-10-05 - YouTube: own sent message read "Unknown"

User report (dogfood, combined chat of another streamer): a message
sent via YouTube showed "Unknown" as author; the user card had the name.
Root cause: `liveChatMessages.insert` (part=snippet) answers without
`authorDetails`; that answer was appended at once and the poll's full
copy skipped as a duplicate id. Fix: the instant copy carries our
channel id + title (`isChatOwner` when it's our chat), and the poll copy
replaces it (real badges). Twitch / Kick don't append locally - checked.
Test: `youtube_chat_store_test` "own message in someone else's chat".
Checklist row "Own sent message".

## 2026-10-04 - YouTube chat emojis: drawn + emote picker

User request: a YouTube chat showed "Thanks Remy
:medal-yellow-first-red:" as text - render those and add an emote
button for YouTube. Decisions: bundled set + learned live; member
emojis rendered and in the picker ("Members only"); YouTube emojis only
(regular emoji stay on the keyboard); combined chat too.

- Facts (audit § YouTube emojis): the Data API sends only `:code:`;
  images only in the web chat page's data; no public complete list.
- `YouTubeEmojiStore`: bundled standard set (33, `tool/youtube_emoji_harvest`)
  + learned from `/live_chat?v=` on attach and on unknown codes (4 s
  debounce, max every 2 min per stream, quota-free), persisted in the
  untyped `youtube-emojis` box (member emojis capped at 1,500).
- Rendering in `YouTubeChatMessageRow` (chat, combined, search, user
  card, Super Chat / milestone comments) via `youTubeEmojiTextSpans`;
  rows watch the catalog only when they hold a code.
- Picker (`YouTubeEmotePickerSheet`) in the native YouTube input and
  for a YouTube target in combined chat; Kick's dock button became the
  shared `EmotePickerDockButton`.
- `videos.list` asks `snippet,liveStreamingDetails` (still 1 unit) for
  the broadcasting channel (member section).
- TTS: `:codes:` are emote parts.
- Review fixes: member codes resolve only in their own channel's chat
  (`:_omg:` exists in many channels; standard codes stay global); the
  picker's Recent is a snapshot (no grid moving under the finger); a
  code a page read didn't resolve never triggers another read of that
  stream (hand-typed `:skull:` was ~7 MB/h); a page without chat data is
  logged; YouTube input + picker + send stop at 200 characters
  (YouTube's chat limit - not in the API reference).
- Bundle: 65 of YouTube's public set, harvested from the busiest live
  chats' full Live chat view (member emojis are never bundled - the app
  learns them per chat); missing ones are learned at runtime.
- Tests: `youtube_emoji_test`, `youtube_emoji_ui_test`, store + TTS
  additions; shots `youtube_emoji_*` (placeholder circles - no YouTube
  artwork in the repo).

## 2026-10-04 - 4.0.1 live on both stores

4.0.1 build 2026093001 (the `ws://` domain-mode hotfix + connection
review, see 2026-09-30) released: App Store via `release publish ios
--version 4.0.1` (new option - `publish` used pubspec's version, which
was already 4.1.0), Play by the user in the Play Console (managed
publishing), production at 100%. Tag `4.0.1` on `35a0040f`. Nothing odd
on either store. Watch: crash reports and reviews for 4.0.1; 4.1.0
build 2026100401 is on TestFlight + Play internal for testing.

## 2026-10-04 - activity filters: hidden rows stay new, honest empty state

Filter chip check after the status banner work. Leaving the feed marked
*everything* seen, also rows the chip / "To thank" hid - with "Money"
picked in the Chat tab, the streaming "N new" chip's sheet showed only
money and the hidden follows / subs were gone from the badge unseen.
Now only what the view could show is seen (per-channel high-water mark
stops below the oldest hidden unseen row; "Mark all as seen" stays the
full reset). The To-thank empty state no longer says "All thanked" under
a chip while others wait ("Nothing to thank here - N more under All").
Checked fine: every kind's chip (Power-ups / KICKs / stickers / charity
= Money, YouTube member kinds = Subs, Kick host = Raids, hype trains =
Points), "Mark N thanked" marks only the rows the chip shows, gap
markers and the banner under filters. Tests in `activity_store_test`
(matrix + seen) and `activity_ui_test`; shots `activity_feed_subs_gap`,
`activity_feed_filter_empty`.

## 2026-10-04 - one Pro story: paywall, locked panes, store, website

User request: the shared Pro locked pane, the paywall and the marketing
side tell the same "what Pro does" story. Decisions: 5 grouped paywall
cards, hero line names supporters + TTS, locked panes list the same
group titles (max 4, minus their own), website Pro list grouped (text
only, stays in `obs-blade-site/pending-4.1/`).

- Groups (`ProFeature`, `kProBenefits` order = importance): Every Chat,
  One Place (native + combined + emotes, badges, highlights, search) ·
  Never Miss a Supporter (activity feed) · Hear Your Chat (TTS) ·
  Moderate From Your Pocket · Your Own Themes (renamed from "Make It
  Yours", which the intro and website use for the free customisation).
  `proBenefitTaste(except:)` feeds `ProLockedPane`.
- Store descriptions (iOS + Play) group the Pro list under the same
  names; promo text and FAQ no longer claim "tips" (no tip source is
  built - StreamElements / Streamlabs are still waiting on API access).
- Tablet benefit grid: an odd last card lines up with the column above.
- Privacy policy (live site, deployed 2026-10-04): the activity feed line
  lists what is really kept (follows, subs, raids, cheers, Super Chats,
  KICKs) instead of "tips"; "Last updated" 4 October 2026.
- Tests: `test/pro/pro_story_test.dart`; shots `pro_locked_*`,
  `pro_benefits_*`.

## 2026-10-04 - activity feed: status banner, own YouTube, gaps

From the 2026-10-03 activity review (six findings, all built; spec
`superpowers/specs/2026-10-04-activity-feed-status.md`). User decisions:
own-YouTube detection by OBS + quota-free check, own chat always polled
while live, gaps in the banner + a list marker, banner tucked when calm.

- **Status banner** floating over the feed list (pinned-banner style):
  tucked button (dot = news since last opened), a new action line pops
  it out as one line, tap expands every line with its fix, X tucks;
  seen lines persist (`activity-meta` `statusSeen`). Pure builder
  `lib/utils/activity/activity_status.dart`, matrix-tested; replaces the
  old notices row.
- **Own YouTube without the chat** (`YouTubeOwnActivityPoller`): signed
  in with a channel + Pro; `/live` check (~3 KB with the mobile UA) every
  2 min in the foreground, 30 s while OBS streams to YouTube or somewhere
  unknown; once live `liveChatMessages.list` every 30 s (~600 units/h);
  stands by while the YouTube chat reads the own chat. API key only:
  the banner says sign-in is needed (the key can't tell which channel is
  yours). Sessions start at `actualStartTime`.
- **OBS destination** (`GetStreamServiceSettings`, key never kept):
  "You're live on YouTube / Twitch - set up / sign in" lines.
- **Power-ups**: `channel.bits.use` replaces `channel.cheer` (same
  `bits:read`, no new sign-in).
- **Honest coverage**: a kill closes windows at the last heartbeat (was:
  the next launch, claiming the downtime); a tick lagging > 75 s (iOS
  suspension) splits open windows - except YouTube, whose page token
  catches up. `gapsOf(session)` → banner lines + "Not listening on …"
  rows. YouTube attaches count 2 min back (first page = recent history).
- **Mark N thanked** per stream / day header; the empty state follows
  sign-ins (it read them outside an Observer - stale on a tablet).

Fresh-context review fixes: the poller attaches only to a started
broadcast (`actualStartTime`; an upcoming stream's waiting-room chat
made a fake session and burned quota), ignores answers that land after
it was switched off; the coverage cap (500 windows, seam merge) records
where history was cut so old streams get no invented gaps; "signed in
without a channel" is mirrored to the settings box so the banner knows
it after a restart; the banner's YouTube "Sign in" starts Google's
sign-in instead of opening the OAuth client form.

Tests: `youtube_own_activity_poller_test.dart`, `activity_status_test.dart`,
store gap / freeze / kill tests; shots in `activity_shots_test.dart`
(`activity_status_*`). Gate: activity + chat + persistence 1,640 clean.

## 2026-10-03 - native chat bar: the channel dropdown fills its row

User request: with sign-out in the header sheet, the native bar's right
side is only options (+ the mod shield), yet the channel dropdown stayed
in the left column (max 256 pt, about half the bar) - long names and the
menu's LIVE / OFFLINE chips were cut. Native mode is now two rows:
platform dropdown + engine switch, then the channel dropdown filling all
the width the right cluster leaves (the menu matches the button, so the
chips get it too). User decisions: fill on tablets too (no cap), WebView
mode keeps its two columns. Signed out: the cluster is capped at 60% of
the row and the sign-in pills hug their content (their full-width
`Align` left a gap next to the options button); without a dropdown
(Twitch signed out) options + pill sit right. Tests:
`channel_mod_entry_test.dart` (row geometry at 320 / 400 / 800 pt, the
signed-out pill); shots: `chat_bar_shots_test.dart` (long names, phone /
narrow / tablet, open Kick menu, signed out). Review fix: native and WebView
build different trees, which rebuilt the engine switch on every swap (a
tap jumped instead of sliding) - a per-bar `GlobalKey` keeps it.

## 2026-10-03 - YouTube + Kick Add chat sheets (search, suggestions)

User request: native YouTube (with an API key) and Kick get an Add chat
sheet like Twitch's instead of the plain dialog. Decisions: Kick sheet
always (its search needs no sign-in), YouTube type-ahead search, Kick
shows "Popular live now" when empty, native chat + combo builder only
(WebView keeps the dialogs; YouTube without a key keeps the dialog).

- Shared sheet pieces (`dialogs/add_chat_sheet_chrome.dart`), Twitch's
  sheet moved onto them unchanged.
- YouTube (`youtube_add_chat_sheet.dart`, `YouTubeChannelSearchService`):
  subscriptions when signed in with a channel; `search.list` type-ahead
  (700 ms, 3+ chars, cached; its own 100/day bucket, never chat quota) with
  LIVE, `@handle` + subscribers via one `channels.list`; links / handles /
  video ids taken as is; used-up searches say so and offer `@<word>`.
  Picks stored by `UC…` id under the channel title; native only (the
  WebView selection is left alone).
- Kick (`kick_add_chat_sheet.dart`): anonymous website search (LIVE,
  verified, followers); signed in: official live listing in the device
  language (falls back to all, mature streams dropped); links taken as is;
  the typed slug offered when search fails / finds nothing. No follows API
  exists (website session only).
- Journey walk fixes: a dead session while loading subscriptions / the
  live listing signs out (no endless Retry); a pasted `UC…` id isn't shown
  as a name; YouTube search failures reach Settings → Logs.
- Fresh-context review fixes: `@handle` vs `UC…` forms of one channel
  never matched (a subscription already listed by handle came back as a
  second entry, an own `@handle` added a plain copy) - picks carry the
  other form as an alias (search hit handle / `forHandle` lookup); names
  with "." or "/" ("Mr. Beast") are searched, not taken as links; search
  cache expires after 10 min (stale LIVE).
- Facts: `kick-chat-audit.md` § Channel discovery,
  `youtube-native-chat-audit.md` § Channel discovery. Shots:
  `tool/widget_shots/add_chat_shots_test.dart`.
- Not verified live: YouTube search / subscriptions (no key on the
  maintainer machine) - documented shapes; check on device.

## 2026-10-03 - combo builder "Other…" reuses the platforms' own pickers

User request: adding a channel that isn't listed yet in the combined chat
builder opened a bare text dialog. "Other … channel…" now opens what the
platform's own chat uses (user decisions): Twitch's Add chat sheet in a
pick mode (follows, moderated, live tags, search; the tapped channel is
the pick, nothing greyed out, nothing added to the Twitch list until the
combo is saved - signed out: "Sign in to Twitch to find channels"), the
YouTube / Kick add dialogs (they add to their list as on the platform;
the WebView chat's selection they also set is put back). The dialogs now
return what they saved. Kick has no follow / mod list API and YouTube no
"channels I moderate" one - their dialogs stay what the platform uses.

## 2026-10-03 - chat bar: no account chip, the mod shield fits on phones

Dogfood (TestFlight build 2026100304): the signed-in YouTube chat had no
mod shield and no Moderation entry in its options, while Twitch in the
same space had one. The fit check reserved a fixed 140pt for the YouTube /
Kick account chip (Twitch measured its name), so on phones the shield was
always dropped - and only Twitch folds Mod into its options.

User decision: drop the signed-in account chip on every platform (the
chat header already shows the account). Signed in, the right side is
shield + options (~96pt, fits a 320pt phone); signed out keeps the sign-in
/ setup pills. Sign-out moved: the header sheet's healthy state has a
Sign out row (YouTube, Kick - Kick's sheet now shows the account; Twitch's
header opens the self card); the degraded state no longer shows a dead
Log out row without a session. Dogfood (build 5): the Twitch self card
only offered sign-out while degraded - it has Sign out while live now too. A
state matrix over both sheets found one more: signed in with the Twitch
chat offline, the self card said "connect your Twitch account" with no
Sign out - it offers Reconnect + Sign out now; the header sheet shows Sign
out whenever signed in (no longer only with an offline note). Widget test at phone width
reproduces the missing shield; shots in `tool/widget_shots/chat_bar_shots_test.dart`.

## 2026-10-03 - chat review fixes (`/code-review high` + journey walk)

A `/code-review high` plus a walk of every chat journey against
`chat-journey-checklist.md` and the platforms' current docs turned up 8
verified findings; all fixed (`5e72ca18..`). Not on a device yet (the
dogfood phone was offline) - device check list in the session report.

- **YouTube quota vs throttle:** `rateLimitExceeded` on
  `liveChatMessages.list` means "polled too soon" (Google's errors table),
  not a used-up quota - it backs off now instead of stopping the chat for
  the day. Polls wait the full interval from the answer; a resumed poll
  (switch back, un-pause, app resume) waits out the rest. A real quota
  stop restarts after midnight PT (timer + app resume), says so, and is
  logged. The resume hook moved app-wide (`LifecycleWatcher`) - the Chat
  tab runs without an OBS dashboard.
- **No chats started at launch:** `CombinedChatStore` (created at app
  start) read its sources in a reaction, which created all three platform
  stores - Pro users got a hidden YouTube poll on their API quota and a
  Kick socket + polls, whatever chat was open. The reaction now reads only
  while Combined is active.
- **Own YouTube channel in saved combos** resolves to "You" (activity
  feed rows, session tracking, owner-only moderators) instead of a plain
  copy; copies older builds added for combos are removed once the own
  channel is known (user decision), selection / restore point move to "You".
- **Names, never ids:** the WebView waiting panel (free users) names the
  entry; the combo builder's "Other…" YouTube pick is named by the channel
  title (`YouTubeEntryNamer`); `/live` lookup errors carry no id.
- **Activity empty state** counts a signed-in YouTube channel.
- **Adding a channel shows it** (Kick "can't be found" → Add, Kick /
  YouTube channel menus).
- **YouTube session edges:** a dead refresh token on a write ends the
  session (was "Could not send" forever); a Data API 401 expires the token
  and isn't "not a moderator". A Google account without a channel is
  read-only everywhere with "Switch account" (input strip, header sheet,
  chip, options, combined sources / mod sheets - user decision).
- **Siblings:** combined mod sheet "Sign in to YouTube / Kick" for saved
  combos only retried - opens sign-in now; the shared read-only strip
  overflowed narrow phones - wraps; the combo builder's "Other…" dialog
  disposed its controller mid-animation.
- **Logs:** Kick socket, Twitch EventSub (token refresh, chat subscription,
  dropped events, revocations), IRC sidecar and combined restore failures
  reach Settings → Logs.
- Checklist rows added (throttle ≠ quota, stores start chats, own channel
  in combos, adding shows it, fix buttons in saved combos); facts in
  `youtube-native-chat-audit.md`.
- **Fresh-context review** of the above found 4 more, fixed: combo YouTube
  sources carry `own: true` (signed out / another account → "Sign in",
  never a list copy; older combos get the flag once the own channel is
  known) and a non-own channel removed from the list is re-added when the
  combo is used (was a "Set up" button that did nothing); the copy cleanup
  keeps the entry the WebView engine has selected; the builder's "Other…"
  YouTube lookup shows progress, holds Save, drops a late result after a
  newer pick, says "not found" for a handle without a channel page and
  never overwrites another entry's label; a Data API 401 with no refresh
  token ends the session.

## 2026-10-03 - `feature-work` skill, chat journey checklist, chat logs

Six chat / sign-in misses reached the user past two `/code-review high`
runs (entries below). None was wrong code - each was a wrong assumption,
shared by the code and its tests - so the process changed, not the review
count:

- **`obs-feature` → `feature-work`** (`.claude/skills/feature-work/`):
  generic - OBS, dashboard, chat, sign-ins - and for changes / fixes to
  existing features too (reproduce with real data, name the class of the
  miss, fix its siblings). New phase 0: clarify the request with the
  user (states, platforms, scope, taste) instead of assuming; new last
  phase: a device check list, store test builds only after the user's
  on-device OK. `AGENTS.md` § Definition of done follows it.
- **`docs/chat-journey-checklist.md`:** account states per platform
  (incl. API-key-only, Brand Account without channel, Testing-mode 7-day
  tokens), channel cases (never a `UC…` id as a name), entry points that
  must agree, shared components walked per platform, console steps
  against current docs, honest fakes, logging, device check, release.
- **Logs:** `GeneralHelper.logFailure` - the chat / activity / TTS
  stores' 106 console-only failure logs now reach Settings → Logs
  (message + HTTP status only, tokens / secrets / long opaque strings
  masked, each kind at most once per 5 min). The YouTube no-channel
  sign-in is logged too.
- **Fakes:** real `channels.list?mine=true` answer shapes (no `items`
  key for an account without a channel), and an account-variant matrix
  over sign-in (title / no title / Brand Account / failed lookup) that
  checks state and that no name is a bare `UC…` id.

## 2026-10-03 - YouTube own chat: brand accounts, channel names, header sheet

Dogfood (Kounex iOS), three findings around the signed-in YouTube chat:

- **No "You" after sign-in:** the token was fine (scope `youtube`), but
  `channels.list?mine=true` returned 0 items - the user picked the
  personal Google account, the channel is a **Brand Account**. Picking
  the channel at Google's account step fixed it. The app now says so:
  `YouTubeChatStore.signedInWithoutChannel` (set only when the lookup
  answered with no channel, not on a failed lookup; cleared on sign-in /
  sign-out), and the sign-in dialog stays open with the explanation +
  "Sign in again" (signs out, restarts the device flow) / "Keep".
  Diagnosed by pulling `youtube-auth.hive` with `devicectl device copy
  from --domain-type appDataContainer` (Documents) and replaying the call
  - `GeneralHelper.advLog` only prints, it never reaches the app log.
- **"UCKp5… isn't live right now":** the empty-chat copy used the
  target's form (a bare `UC…` id for the own entry); it now uses the
  entry's name (own entry: channel title). Same slip in the combined
  builder's cross-platform name search (a `UC…` id falls back to the
  pick's label).
- **Header sheet said "Not connected" while signed in:** the sheet read
  the chat state as the account state - right for Twitch (offline =
  signed out), wrong for YouTube / Kick, which read without an account.
  `NativeChatWindow.offlineNote` / `connectLabel`: YouTube explains the
  chat ("<name> isn't live right now…", no channel picked, video without
  chat), shows "Signed in as …" + Sign out when signed in, and "Sign in
  to write and moderate" when read-only; Kick: channel not found / no
  channel picked + "Add Kick channel".
- Test fixes on the way: widget tests that sign in need real time
  between pumps (Hive writes) and an `isProResolver` (no ProStore in
  GetIt) - the earlier Save & connect test had silently ended in the
  error state.

## 2026-10-03 - Kick client secret rotated

The old secret shipped in store builds (entry below). 4.0.x builds could
not complete a Kick sign-in anyway (secret compiled in = no exchange-host
registration and no polling; the paste field is hidden for the app
client), so rotating cost released users nothing.

- The user rotated it in Kick's developer settings; new value in
  `docs/private/kick_oauth_server.json` (synced, checksums match).
- Checked with Kick before the swap (secrets over stdin, never argv):
  new secret → client credentials 200, old → 401 `invalid_client`.
- Hetzner `/etc/kick-auth.env` (shared by `kick-auth` and
  `kick-events`) updated in place, both units restarted; the temporary
  backup holding the old value deleted.
- Verified: both kick-auth hosts pass Kick's client check (dummy refresh
  token → `invalid_grant`, not `invalid_client`); the events relay's
  health is ok, no reconcile failures, and the app's 7 webhook
  subscriptions list fine with the new secret.
- Runbook for next time: test the new secret with client credentials
  from Hetzner, swap the one line, restart both units, probe as above.
- Slip: a probe printed 43 of 48 characters of one app access token
  (client credentials, valid 60 days) into the local session output -
  the redaction ran after a truncation. App-level only (webhook
  subscriptions, public reads), not a user token. Redact before
  truncating.

## 2026-10-03 - YouTube read-only setups: explain, then the sign-in part only

Dogfood report (4.1.0 TestFlight): with only an API key, "Connect
YouTube" (setup sheet, chat bar pill, options "Sign in with Google")
started the device flow and failed straight into "No Google OAuth client
id configured"; the bar pill kept reopening that.

- `YouTubeChatStore.canSignIn` (OAuth client id resolved).
  `startYouTubeLogin` without it shows `YouTubeReadOnlyDialog` (reading
  works with the key; writing, moderating and the own "You" chat need a
  Google sign-in with the user's own OAuth client) with "Add sign-in".
- `showYouTubeSignInSheet`: the setup sheet with `signInOnly` - steps
  (consent screen + test user, "TVs and Limited Input" client), console
  link, client id / secret, Save / Save & connect (needs a client id).
  The bar's Connect pill opens it directly while read-only. The full
  sheet stays in the YouTube chat options ("Chat setup").
- The own "You" chat needs the sign-in: an API key identifies a Cloud
  project, not a YouTube account (`channels.list?mine=true` is OAuth-only).
- Tests in `youtube_setup_sheet_test.dart`, shots
  `tool/widget_shots/youtube_sign_in_shots_test.dart`.
- Follow-up (first real setup hit "configure your consent screen
  first"): the steps now follow today's console - the API's own
  Credentials page (`kYouTubeApiCredentialsUrl`), consent screen via
  Google Auth Platform "Get started" (External), Audience → Test users,
  then the "TVs and Limited Input devices" client; the API key steps link
  the API's library page (Enable). Same steps in the full sheet's advanced
  section. Tip: "Testing" apps get 7-day refresh tokens (Google OAuth
  docs) - "Publish app" avoids weekly sign-outs. Verified: the `youtube`
  scope is on Google's device-flow allow list; the token poll needs the
  client secret.

## 2026-10-03 - Kick sign-in: client secret was compiled into store builds

The 4.1.0 TestFlight build (2026100301) ended Kick sign-in on
`kick-auth.obs-blade.com`'s "Kick did not approve the login" page.
Cause: `docs/private/kick_oauth.json` (since 2026-09-22) held the client
**secret** next to the id, and `tool/release` compiles that file in. With
a secret compiled in, the app skips the exchange host (no
`/oauth/session` registration, paste flow), so the host saw an unknown
state on Kick's redirect (400 page). Checked: the secret is in plain text
in the 4.1.0 ipa (`App.framework/App`) and aab (`libapp.so`, all ABIs).
The release tool passed the same file for 4.0.0 / 4.0.1, so those store
builds very likely carry it too.

- `kick_oauth.json` now holds the client id only; the secret moved to
  `docs/private/kick_oauth_server.json` (host env only, never a define).
- `release preflight` refuses a defines file with any non-empty
  `*SECRET*` key (`Project.forbiddenDefines`, tests).
- Host flow verified with curl: register 204 → poll 202 → callback 302 →
  Kick exchange → poll result; unknown state → the 400 page.
- 4.1.0 rebuilt as 2026100302 without the secret.
- Open: rotating the Kick client secret (it is extractable from the
  shipped binaries) - user decision, see handoff.

## 2026-10-03 - 4.1.0 beta: Pro copy, store listings, release notes

4.1.0 (2026100301) built for dogfooding: TestFlight internal + Play
internal. Nothing submitted for review; 4.0.1 is still in review on iOS.

- **Paywall:** two new benefit cards - "Never Miss a Supporter"
  (activity feed, amber `ProPalette.activity`, black glyph 9.8:1) and
  "Hear Your Chat" (TTS, blue `ProPalette.speech`, white 5.0:1), placed
  2nd/3rd so the native-chat upsell (`kProBenefits.skip(1).take(3)`)
  now names them. Six cards: phone carousel, 3x2 tablet grid. Shot spec
  `tool/widget_shots/pro_shots_test.dart`. Welcome-to-Pro + FAQ "What
  does Pro unlock" name both.
- **Store listings:** description (both stores) gets the two Pro
  bullets + a free canvas bullet; iOS promo text announces 4.1. They
  go up with `release metadata ios|android` at promote (the promote
  skill now covers the Play listing too).
- **Release notes:** store text in the usual two files (486/500).
  New: TestFlight "What to Test" from `fastlane/testflight_notes.txt`
  (Fastfile falls back to the iOS notes) - a tester checklist that never
  reaches the listing. Rewrite it each beta (playbook § Release notes).
- **Website (maintainer):** privacy policy now covers the Kick events
  relay (`kick-events.obs-blade.com`: token used once, channel id/name,
  hashed session keys, events 7 days, 30-day idle removal, method/path/
  status logs), `kick-auth.obs-blade.com`, on-device activity data and
  Android network TTS voices - deployed. The landing page's 4.1 feature
  copy waits for the store release.
- Build machine: a stale pre-SPM `macos/Podfile` (Aug) failed the
  clean-tree preflight; moved out of the clone.

## 2026-10-03 - Activity feed review fixes (`/code-review high`)

Fixes from a high-effort review of the activity feed + Kick relay:
- **Relay client:** a failed WebSocket upgrade counts as "unknown
  session" only on a real 401 status (`WebSocketException.httpStatusCode`).
  The old check matched "401" in the error text, which holds the URL, so
  a cursor like `after=14017` plus any 502/429 dropped a valid session and
  replayed the whole 7-day backlog.
- **Relay server (needs a redeploy):** `reconcile()` read the registered
  channels before its ensure loop and deleted the fresh subscriptions of
  a channel that signed in meanwhile. `subscribed` now means *every*
  event is subscribed, and open sockets get a `status` frame when that
  changes.
- **Ownership:** the relay owns Kick sub / gift / redemption rows only
  while it reports full subscriptions (`ActivityStore.relaySubscribed`,
  shown in the options sheet), so Pusher's copies are no longer dropped
  for kinds Kick never delivers by webhook.
- **Sessions:** a replayed relay status from before the newest session
  is ignored (it reopened today's session and moved its start days back);
  reaching back never crosses into the previous session; a killed
  session ends at the heartbeat only if that heartbeat is from this
  session, and opening a session writes one right away.
- **History / delete:** clearing history moves the follower-backfill
  floor so cleared follows don't come back; a relay sign-in still in
  flight when the user deletes all data, signs out or turns the relay off
  unregisters its new session instead of storing it.
- **UI:** the feed list builds rows lazily (`ListView.builder`, up to
  5,000 rows); day labels count calendar days (DST days read
  "Yesterday" correctly); `gift_paid_upgrade` names the gifter.
- Not a bug: `endVisit()` in the feed's `dispose()` - flutter_mobx defers
  an Observer's rebuild past the frame, so no locked-tree assert.

## 2026-10-03 - Global Pro pricing overhaul (both stores re-priced)

A Turkish buyer got Pro monthly for ~0.80 EUR. Root cause chain, found by
auditing every live price on both stores against Google's conversion table
and independent FX rates (`tool/provisioning/bin/audit_prices.dart`):
1. `asc-products`' nominal-parity rule was currency-blind — a literal 4.99
   in TRY/EGP/ZAR/... (~12 weak currencies).
2. Apple's equalized-tier matrix (the fallback that priced TRY at ~$0.90)
   deviates >20% from FX+tax reality in ~30 currencies in BOTH directions
   (DKK yearly came out at ~$153 for a $49.99 sub).
3. Play inherited Apple's matrix via `--price-source apple`.

Fix: both stores now price from ONE checked-in, reviewed table
(`tool/provisioning/lib/src/pricing_targets.dart`) generated from Google's
`convertRegionPrices` (table version 2026/01 — FX-current, tax-aware,
market-rounded; `bin/generate_pricing_targets.dart`). Anchors USD/EUR/GBP
stay at the nominal 4.99/49.99/99.99; CNY keeps Apple's China pricing (no
Play there); CHF is split per territory (CH/LI price differently on
Google). Over-priced markets (DKK/NOK/SEK/HKD/TWD/COP/ILS/THB) were
corrected DOWN, under-priced ones (TRY/EGP/JPY/...) up. The iOS lifetime
IAP stays on Apple's auto-equalized schedule (that one IS FX-current).
`asc-products` snaps table values to the nearest App Store price point
(>2% deviations are called out); `play-products` pins exact values per
region with the table's regionsVersion.

Live-run gotcha: Apple rejects immediate price POSTs on an APPROVED
subscription (409 STATE_ERROR "Initial price cannot be created again
after subscription is approved") — those territories get a scheduled
price change instead (startDate +2 days, the soonest Apple schedules;
`preserveCurrentPrice: true` — existing subscribers grandfathered, only
new buyers see the new price; the response marks the CURRENT price
record `preserved: true`). Also verified live: the API allows only ONE
future price per territory (a second POST 409s with "You cannot create
more than one future prices" — re-scheduling means DELETE +
re-POST, so the startDate can't be moved earlier cheaply). The single
existing subscriber (Turkish, Play monthly at the old cheap price)
keeps their price. Play takes base plan price updates on ACTIVE plans
directly.

Refresh cadence: re-run the audit + generator when FX moves
(quarterly-ish); workflow in `tool/provisioning/README.md` § Pricing
table. Verification: post-run audit + `inspect_products.dart` parity.

## 2026-10-03 - Kick services on obs-blade.com

The first webhook test delivered nothing: kounex.com runs Cloudflare
Bot Fight Mode (Free plan, zone-wide, no per-host exception), which
answers datacenter clients - Kick's webhook servers - with a 403 JS
challenge. Browsers and phones on home / mobile networks pass, so Kick
sign-in kept working. Moved to the new obs-blade.com zone (no such
check, verified from Hetzner):
- `kick-events.obs-blade.com` is the relay host (the kounex.com one is
  gone - no released app used it). Kick's webhook URL:
  `https://kick-events.obs-blade.com/kick/webhook`.
- `kick-auth.obs-blade.com` serves the token exchange next to
  `kick-auth.kounex.com`, which stays for app versions in the stores.
  New builds post there (`kKickTokenProxyUrl`). The proxy accepts both
  callback URLs (`KICK_OAUTH_REDIRECT_URIS`) and picks the one matching
  the callback's Host header (cloudflared passes it through - checked
  with a temporary echo route). Both callbacks are registered on the
  Kick app (it allows several); new builds use the obs-blade.com one.
  Kick only checks the redirect after the login form, so the first real
  sign-in with a new build is the proof.
- Delivery verified with temporary subscriptions on a big live channel
  (removed after): 1,143 deliveries in a minute, all signature-checked.
  Fixed on the way: the webhook handler read the body with
  `content.read(n)`, which returns only what has arrived - deliveries
  split over network chunks failed their signature (regression test).
  The KickDevDocs key stays as a fallback after the live one. An
  off-by-default `KICK_EVENTS_DEBUG_DIR` keeps the first 10 rejected
  deliveries for diagnosis.

## 2026-10-03 - Activity feed v1 + Kick events relay

Everything that happens on the user's own channels in one feed, with
seen + thanked tracking. Spec:
`superpowers/specs/2026-10-02-activity-feed-design.md`, background and
the third-party plan: `activity-feed-idea.md`. Pro (the native engines
behind it are).

- **Surfaces:** Chat tab gets a Chat | Activity segment (phone; the chat
  stays mounted offstage, the choice persists in
  `ActivityChatTabSegment`), tablet Pro shows both side by side; a bell
  with the unseen count in every native chat header (switches the
  segment in the Chat tab, opens a sheet elsewhere, hidden when the feed
  is beside it); "N new" chip on the streaming-mode preview.
- **Feed:** grouped by stream session ("Live now" / past streams, totals
  per currency / bits / KICKs, never converted) and by day outside
  sessions; filters All / Money / Subs / Follows / Raids / Points;
  "To thank" toggle; swipe = thanked; tap = the person's history with
  "mark all thanked"; "New since you last looked" divider (frozen while
  on screen, everything shown is seen on leave). Options: mark all seen,
  Kick relay switch, clear history.
- **Store:** `ActivityStore` + `ActivityLedger` (`lib/utils/activity/`).
  Two untyped JSON boxes (`activity-events`, `activity-meta`) - no new
  TypeID or adapter. 30 days / 5,000 rows. Sessions from Twitch / YouTube
  / Kick / relay / OBS live signals, start at the platform's own stream
  start (Helix `started_at`, relay `started_at`), 10 min grace, a killed
  app's open session ends at the last heartbeat.
- **Dedup:** each (platform, kind) has a source priority (native, Kick
  relay, StreamElements, Streamlabs - the last two are seams only, ready
  for their API approval). Same id → update; same person + kind + amount
  within 2 min from another source → merge (better source's payload
  wins); a better source covering the channel at that time → drop.
- **Twitch:** own-channel EventSub `channel.follow` v2, `channel.cheer`,
  points redemption add, hype train v2 begin/progress/end - each only
  with its scope. New `kTwitchActivityScopes` (bits:read,
  channel:read:redemptions, channel:read:hype_train) in the device flow;
  older tokens get a "sign in again" notice in the feed. Own chat notices
  (subs, gifts, raids, charity) also while another channel is viewed:
  an own-scoped `channel.chat.notification` sub, created only while away
  (same condition = 409) and dropped before switching back; those
  notices never land in the viewed channel's chat. Follower backfill
  (Helix `channels/followers`, never older than the feed's first run).
  Pro + signed-in users get the Twitch / Kick stores at launch so the
  feed collects without opening chat (YouTube stays lazy - quota).
- **YouTube:** super chats / stickers / memberships / milestones /
  gifting of the own broadcast.
- **Kick:** Pusher sub / gift / host on the own channel (lowest
  priority), plus the relay below for follows, KICKs, subs, gifts,
  redemptions and stream status.
- **Kick events relay** (`tool/kick_events_relay/`, deployed at
  `kick-events.kounex.com` on the Hetzner host, quadlet next to
  `kick-auth`): verifies Kick's RSA signatures (the live public key
  differs from the one printed in KickDevDocs - fetched at start and
  every 6 h), dedupes on message id, keeps 7 days for channels with an
  app session, WebSocket + catch-up GET with a cursor, app-token
  subscriptions (no new user scope), reconcile every 15 min, channels
  without a check-in for 30 days are unsubscribed and deleted. The
  user's Kick token is only used once to look up their channel. 21
  Python tests run in the image (`podman build --target test`). On the
  fleet board with kick-auth. Kick's developer settings must point the
  webhook URL at `https://kick-events.kounex.com/kick/webhook` (user
  action).

Tests: `test/activity/` (ledger, mappers, store, EventSub routing, relay
client, UI), shots in `tool/widget_shots/activity_shots_test.dart`.

Fresh-context review (same day) - 11 findings, all real, all fixed:
the relay session was dropped on every launch (the Kick store's own
slug is null until its async auth restore - sign-out is now read from
the auth box); relay backlog stream status now ends sessions at the
reported end and a restart during the same broadcast continues its
session; feed visits are counted and follow the active tab + app
lifecycle (tabs stay mounted in an `IndexedStack`); "Delete all data"
clears the activity boxes and the relay session; switching Kick
accounts stops the old relay socket; feed sub-widgets got their own
Observers; stores attach only after the boxes loaded; hype trains left
the to-thank queue; relay: stream loop no longer drops an item when two
futures finish together, sessions per channel capped at 10. Not changed:
a re-follow stays one row (follows key on the follower).
Not built: StreamElements / Streamlabs clients (API approval pending),
push notifications while closed, end-of-stream recap.

## 2026-10-02 - Native chat review fixes

A `/code-review high` of native chat (Twitch / YouTube / Kick stores,
sockets, settings, mod sheets, combined chat) reported 10 issues; 8 were
real and are fixed, each with a test that fails on the old code:
- **Twitch overlapping switches:** `selectChannel` runs one switch at a
  time and the latest pick wins (`_activeChannelSwitch`). Two at once
  filed one channel's messages under the other and leaked an EventSub
  subscription (fast dropdown taps, leaving Combined mid-switch).
- **Twitch room mod state:** a switch drops chat settings / Shield Mode /
  ban inbox of the previous channel; reads that come back for another
  channel are ignored, so the mod sheet never shows or patches channel
  A's modes on channel B.
- **Twitch live status:** `/streams` asks for `first=100` - Helix pages 20
  by default, so live channels past 20 read OFFLINE.
- **Cold start offline:** Twitch and Kick keep the stored session on a
  transient failure (offline, 5xx) instead of a login prompt. Twitch:
  EventSub retries the socket on its own, a failed refresh offers retry,
  the moderated-channel list refetches on connect. Kick: an offline
  refresh used to throw out of `init`, so even anonymous reads never
  started.
- **Kick socket:** one socket at a time - a failure fired both onError
  and onDone (two reconnects, notices doubled, an older socket + ping
  timer leaked), and a reconnect pending from before `disconnect` opened
  a second socket after the next `connect` (`_session`).
- **Combined restore race:** leaving drops each restore point only after
  its platform is back, and a new `activate` stops the old restore loop.
  Before, coming back mid-restore saved the combo's channel as the
  channel to return to.
- **YouTube after sign-out:** logout / dead token / wiped box restart
  reading an added channel (only the API key is needed); it stayed idle.
- **Silent sends:** Kick sends no longer wait for the socket (REST); Kick
  and YouTube say why a send can't go out (not resolved / not attached /
  no live stream) and clear that once the chat connects.
Not real: the Kick refresh race (`KickAuthService.refreshToken` already
shares one refresh), and the Twitch dead-session chat wipe (the auth-box
watcher already wipes it; the wipe is now also explicit).

## 2026-10-02 - Chat TTS review fixes

A `/code-review high` of the whole TTS feature (Dart + both bridges + the
sheet) found 10 issues, all fixed:
- **Numbers:** the spam-run rule (4+ same character -> 3) skips digits -
  "10000 bits" was read as "1000".
- **One-word spam combined:** "KEKW KEKW KEKW" combines as "KEKW" with
  its repeats counted (`ChatTtsSpoken.combineText` / `repeats`) - it read
  "KEKW 3 times 4 times"; a count inside a longer message isn't combined.
- **Audio taken (phone call):** `ChatTtsSpeaker.speak` returns false when
  the audio is taken; the queue keeps the message and retries every 2 s
  (`ChatTtsQueue.busyRetry`). Android: the focus request result is
  checked and a focus-change listener cuts off on loss; iOS: an
  interruption blocks `speak` until it ends (or the app comes back from
  the background), and a session that can't be activated counts as busy.
- **Android `stop` during detection / init:** a per-call generation makes
  stale speaks answer without reading (they were read after TTS was off).
- **Voice preview:** `ChatTtsQueue.hold` pauses reading while the sample
  plays; Android's `QUEUE_FLUSH` cut it off with the next chat message.
- **Switching chat:** type / engine changes stop reading (settings
  watch); queued messages of a channel no longer on screen are skipped
  (`ChatTtsQueueItem.isCurrent`).
- **Picker vs bridge:** a voice pick for another region applies only when
  the tag has no voices of its own (first by tag, not dictionary order);
  `voices` marks the voice the default language reads with (`default`) -
  the sheet's voice row and the filler-word language follow it (Android
  reads in the engine's default language, not the phone's; the option is
  "Text-to-speech default" there). Older `voices` answers arriving late
  are dropped.
- **Startup:** TTS no longer creates the Twitch / YouTube / Kick stores
  (their `init` started sign-in / polling); it attaches to existing ones
  and to new ones via GetIt `onCreated`.
Not run on a device yet - both native compiles checked on the
workstation.

## 2026-10-02 - Definition of done for OBS-facing features

Retro on canvas v2 (~5 follow-up "test it again" rounds, each finding
real bugs discoverable from the start): the code was checked against
assumptions (docs + a fake OBS encoding the same assumptions), the scope
stopped at the literal request, and real-world use (Twitch Dual Format)
wasn't researched up front. Now:
- `AGENTS.md` § Definition of done + `.claude/skills/obs-feature/`
  (research -> source-verified facts -> build -> journey sweep -> widget
  shots -> fresh-context review -> report; tier M minimum) and the
  reminder to run `/code-review high` in a fresh session after a feature.
- `docs/obs-protocol-gotchas.md` (facts paid for once) and
  `docs/dashboard-interaction-checklist.md` (journeys x surfaces x state
  changes x form factors).
- `tool/widget_shots/` (headless renders, real theme via the now-public
  `App.buildTheme`).

## 2026-10-02 - Canvas user-flow sweep (final)

Walked the canvas journeys (no extra canvas, Aitum + TikTok, Twitch Dual
Format, landscape Aitum canvas, hiding, groups, reconnect / profile /
collection switches, streaming mode) against the code and
obs-websocket's source; rendered the new states as throwaway goldens.
Fixed:
- **Group lookups were main-canvas only:** obs-websocket resolves names
  inside the given `canvasUuid` (main when absent) - canvas group
  children loaded / toggled against main. Requests carry the canvas,
  child events match the group by `sourceUuid` (new optional
  `SceneItem.sourceUuid`).
- **Canvas resized in Aitum's dock** (no OBS event): stale dimensions
  misdirected Aitum requests and dropped its events. Size-mismatched
  Aitum event → canvas re-read; the 10 s viewed-canvas refresh re-reads
  the canvas list (chains scenes, Aitum state, Dual Format).
- Scene collection switch → canvas re-read; `EPHEMERAL` canvases hidden.
- Dual Format card: status line instead of a caption next to "Start";
  Aitum's own row reads "Separate stream".
Known limits (unchanged): Dual Format on OBS 32.0 (no canvas API in its
websocket) shows nothing extra; shared don't-ask-again for stream /
recording confirmations.

## 2026-10-02 - Twitch Dual Format awareness + shape-aware canvas labels

Research (any-size canvases): OBS has the canvas API (libobs, frontend
`obs_frontend_add_canvas`, multitrack "additional canvas" - one only)
but still **no UI to create canvases** (checked OBS master 2026-10-01);
the only creator in the wild is Aitum Vertical, whose canvas can be any
size (720×1280, 1080×1920, 1080×1350, 1280×720 … 3840×2160, editable)
and is always named "Aitum Vertical". Twitch Dual Format (GA June 2026)
uses Aitum's canvas but sends it with the **main** Start Streaming via
Enhanced Broadcasting.

- Store reads `Stream1/EnableMultitrackVideo` + `MultitrackExtraCanvas`
  (`GetProfileParameter`) and the stream service (`GetStreamServiceSettings`;
  counts only with a `multitrack_video_configuration_url` or
  `rtmp_custom` - OBS's own condition in `BasicOutputHandler`) on
  connect, profile switch, stream start, viewed-canvas refresh.
- Outputs card: Stream row caption "Goes live / Live with the main
  stream (Dual Format)"; starting Aitum's own stream on that canvas asks
  first ("Separate Stream").
- App bar pill → `ExtraCanvasOnAirPill` (Dual Format while main is live,
  or Aitum's own outputs); phone glyph only for portrait canvases.
- `ObsCanvas.outputLabel`: "vertical" for portrait, the canvas name
  otherwise (failure toasts etc.).
- Tests: Dual Format cases in `aitum_vertical_test.dart`, pill / caption
  / dialog / label cases in `canvas_switcher_test.dart`.

## 2026-10-02 - Canvas v2 follow-ups: vertical pill, groups, hiding, more Aitum

- **Vertical on-air pill** in the app bar status row while Aitum's own
  stream / recording runs (phone glyph, LIVE / REC in their signal
  colors, no timer - the plugin reports none). Hidden otherwise and while
  reconnecting; tap = show the Aitum canvas (not in streaming mode, only
  with the picker on). The row is in a scale-down `FittedBox` so three
  pills never overflow narrow phones. Checked as a rendered golden at
  390 pt (throwaway, not committed).
- **Canvas groups** expand like the main items: children via
  `GetGroupSceneItemList` by the group's source name (unique across OBS),
  toggles in the group's scene, patches keyed by (group, id).
- **Hiding on canvases:** Edit Scene Visibility hides canvas scenes /
  items (never switches live). `HiddenScene` HiveField 3 /
  `HiddenSceneItem` HiveField 7 `canvasName` - additive, existing entries
  read null = main; committed persistence fixtures still open.
- **Same-name cross-patch fixed:** `Scene.sceneUuid` + event `sceneUuid`;
  main scene-item enable/lock events must match the displayed scene's
  UUID (name-only fallback without UUIDs).
- **Aitum:** virtual camera row; recording pause / resume (no pause
  events or status in the vendor - the answers are the truth: applied or
  refused-because-already = requested state; caught a real inversion bug
  in the first cut via test); chapter marker (Hybrid MP4 only, refusal
  toast says so). **Not wired: stream key / server** - the vendor only
  overwrites an in-memory setting at an output index it can't list,
  answers success even for an invalid index, nothing to read back.
- Gotcha: `cp` is aliased to `cp -i` on the NAS shell - a restore `cp`
  sat on the overwrite prompt; use `\cp -f`.

## 2026-10-02 - Canvas v2: Aitum Vertical live control

The v2 follow-up of the canvas switcher (`docs/private/feature-requests-2026-10.md`
§ 4). Vendor API read from the plugin source (`Aitum/obs-vertical-canvas`,
`vertical-canvas.cpp`): vendor `aitum-vertical-canvas`, requests pick their
canvas by `width`/`height` (0 = any), every handler answers
`success: true|false`, events carry the canvas size too.

- **Detection:** `CallVendorRequest` `version` after every canvas-list
  read (connect, reconnect, canvas events) when a non-main canvas exists.
  Only an OBS rejection (no such vendor) or a non-`success` answer counts
  as missing; a timeout keeps the old verdict; any Aitum `VendorEvent`
  flips it to available.
- **Which canvas:** the plugin finds its canvas by the fixed name
  `Aitum Vertical` (`CANVAS_NAME`), so the app does too.
- **Live scene:** `current_scene` / `switch_scene` (names - unique within
  a canvas) + the `switch_scene` vendor event. With control, scene taps
  switch live (optimistic, re-read on failure), the live scene gets the
  program tally and the shown scene follows it.
- **Outputs:** `CanvasOutputControls` under the picker - stream /
  recording / backtrack (+ save), explicit start/stop vendor requests,
  confirmation dialogs reused (they now name the canvas, same don't-show
  settings), state from `status` (read on detect + the 10 s refresh while
  viewed) and `streaming_*` / `recording_*` / `backtrack_*` events. Not
  wired: virtual camera, record pause, chapters, stream key/server.
- **Gating:** without control the rows stay visible but muted with a
  "View only - live controls need Aitum Vertical" line; a tap shows why
  (`aitumBlockedReason`: plugin missing / restart OBS - the plugin's
  fresh-install bug, Aitum PR #30 / only the Aitum canvas / still
  checking). The first view-only scene tap per session says the pick is
  "Shown in the app only".
- Plugin refusals go through the command-failure toast
  (`DashboardStore.reportCommandFailure`).
- Tests: `test/websocket/aitum_vertical_test.dart` (fake OBS + fake
  vendor), Aitum / gating cases in `canvas_switcher_test.dart`; the canvas
  reconnect test was de-raced (event vs in-flight item re-read). Gates:
  websocket + dashboard suites clean, analyze 0 errors. **Not verified
  against a real OBS 32.1 + Aitum Vertical yet.**
- `docs/private/feature-requests-2026-10.md` status updated (and
  mirrored) later the same day, once the workstation was reachable.
- **User-flow review (same day)** - walked every dashboard path with a
  canvas viewed; fixed: Settings → Canvases help still said "view only";
  the studio-mode Transition button (main canvas) now hides while another
  canvas is shown; "Take OBS Screenshot" captured the main program scene
  while a canvas was shown - it now saves the shown canvas scene (by
  UUID); Edit Scene Visibility (main-only) let a tap switch the Aitum
  canvas live - canvas taps now explain instead; the outputs card gained
  a "<canvas> outputs" title so it can't be mistaken for the main
  output's exposed Stream / Recording controls.

## 2026-10-02 - Replay buffer connect fix + OBS↔app sync audit

From a store review: connecting to a running OBS never detected an
already-running replay buffer (Save button greyed out until the buffer
was toggled in OBS). Root cause + a full sync-state audit against the
obs-websocket v5 spec:

- **The reported bug:** `GetReplayBufferStatusResponse` read a v4-era
  `isReplayBufferActive` key - v5's field is `outputActive`, so the
  initial read always landed `false` and only the
  `ReplayBufferStateChanged` event (correct key) fixed the state.
  Regression tests drive the initial burst against the loopback fake OBS
  (`test/websocket/replay_buffer_status_test.dart`).
- **Audit result:** no other wrong-key DTO in any live path (every
  response/event/batch DTO checked against generated `protocol.md`).
  Found and fixed instead:
  - **Canvas view broke after a reconnect** - the `CanvasViewStore` init
    reaction only tracked `availableRequests.contains(GetCanvasList)`,
    which never flips across a reconnect (the set is never cleared), so
    the store kept listening on the dead socket: no canvas events, stale
    list, until the dashboard was re-entered. The reaction now tracks the
    session identity too.
  - **Inputs created/removed outside a scene** (global audio devices,
    unplaced sources) never refreshed `allInputs` - `InputCreated` /
    `InputRemoved` are now in `EventType` and re-read the input list.
  - **Structural filter changes** (add/remove/rename/reorder/settings)
    went stale until the next scene-item re-read - those events now
    re-read the shown scene's filters.
  - **Profile switch** only updated the name - video settings and the
    record directory are per-profile in OBS and are now re-read.
  - Screenshot requests sent a nonexistent `compressionQuality` key
    (v5: `imageCompressionQuality`) - silently ignored, default happened
    to match; aligned.
  - Dropped the dead initial `GetStreamStatus`/`GetRecordStatus` sends
    (responses discarded by design since the 1s stats batch owns
    stream/record state).
- **Known, not fixed (protocol limits):** record directory / video
  settings / hotkey list / transition list have no change events in v5
  (initial-read only; profile switch now covered); `SceneListChanged`
  doesn't fire on reorder (spec's own TODO); main-canvas item events
  match by scene name, so a same-named non-main canvas scene could
  cross-patch (canvas view itself matches by UUID).
- Tests: `replay_buffer_status_test.dart`, `event_driven_refresh_test.dart`,
  canvas reconnect case in `canvas_view_store_test.dart` - each verified
  to fail against the pre-fix code. Gates: websocket + dashboard suites
  clean, analyze 0 errors.

## 2026-10-01 - Canvas switcher v1, chat text-to-speech, app-wide Wake Lock

From a user's feature request (report + decisions:
`docs/private/feature-requests-2026-10.md`). Not verified against a real
OBS 32.1 / device yet - analyze + unit/widget tests only.

- **Wake Lock** applies app-wide (`lib/utils/wake_lock_helper.dart`,
  startup + resume + Settings), **default off** now (was on, dashboard
  only). Release note: users who never touched it lose the dashboard
  default - "turn it on in Settings".
- **Canvases** (OBS 32.1+): `CanvasViewStore` + `makeScopedRequest`
  (ack `responseData`, DashboardStore skips scoped responses - a test
  proves the guard), canvas picker / scene buttons / preview (canvas
  aspect, clamped) / items (visibility + lock) for a non-main canvas,
  view-only. `ExposeCanvasSwitcher` (Dashboard customisation, default on);
  streaming mode resets to main. OBS only emits enable/lock item events
  for non-main canvases (created/removed are main-only) - 10 s re-read
  while viewing.
- **Chat TTS**: `liveMessages` streams on the three native stores, pure
  `chatTtsUtterance` + `ChatTtsQueue`, `ChatTtsStore` (Pro, persisted
  on/off), speaker in the `NativeChatWindow` header (tap / long press /
  waiting chip), settings sheet + options-sheet page, one-off hint.
  Speech is the app's own platform channel (`com.kounex.obsBlade/tts`:
  `AVSpeechSynthesizer` in `AppDelegate.swift` - playback, voicePrompt,
  mix + duck, session released after each message; `TextToSpeech` in
  `MainActivity.kt`; Android `TTS_SERVICE` `<queries>` entry).
  `flutter_tts` was tried first and dropped: it's CocoaPods-only, the
  iOS project is SPM-only (`81a41a27`) - the dogfood build regenerated a
  Podfile and failed `pod install` (stale `RunnerTests` target). Check new
  iOS plugins for `Package.swift` before adding them.
- TTS bridge hardened after a `flutter_tts` source comparison: per-message
  watchdog in `ChatTtsQueue` (10 s + 150 ms/char → stop + move on), iOS
  stops on `AVAudioSession` interruptions and picks the best installed
  voice (premium > enhanced > default, no novelty / Personal Voice),
  Android ducks other audio (transient focus) and restarts a dead engine
  with one retry, input capped at `getMaxSpeechInputLength`. New
  `voices` channel method + "Voices on this phone" section in the TTS
  sheet (groundwork for per-message language detection, next).
- TTS language: a default language picker (installed languages, best
  voice each, "Phone language" default) + an opt-in "Detect each
  message's language" toggle - native detection on the message body
  (no username), ≥3 words / ≥12 letters, ≥60% confidence, same base
  language as the default keeps the default voice, no installed voice →
  default. iOS prefers the phone's region for a detected language,
  Android too, offline voices first.
- TTS sheet polish: the language list is a "Read in" dropdown (new
  optional `BaseDropdown.menuMaxHeight`), new Volume slider (10-100 %,
  iOS `utterance.volume`, Android `KEY_PARAM_VOLUME`), and the first-enable
  hint is a speech bubble anchored above the speaker (tail on it, right
  edges aligned) instead of the fullscreen status overlay. Test gotcha:
  `DropdownButton` reports a pick after its close animation on the fake
  clock - a Hive write from `onChanged` then never finishes and teardown
  hangs; pick through `onChanged` inside `runAsync`.
- Spammy chat: repeated words collapse ("KEKW 5 times"), identical short
  messages waiting in the queue are combined ("Viewer, ModName and 13
  others: KEKW"; one person → "Viewer: KEKW 5 times"; on by default,
  only ever merges what's already waiting), "Skip emote-only messages"
  toggle. Filler words from `ChatTtsPhrases` (en, de, es, fr, pt, it,
  nl, pl, tr, ru, ja, ko, zh; by the default TTS language) - a
  translation service was considered and rejected for four fixed
  phrases (offline, instant, no keys, no chat content leaves the phone).
  The non-English phrases are my translations - worth a native check.
- Crawled the real iPhone voice list (dogfood-only export
  `Documents/tts-voices.json`, pulled with `devicectl device copy from
  --domain-type appDataContainer`): 178 voices, 49 locales, 39 base
  languages, **all quality 1** (no enhanced/premium downloaded), 112 of
  them Eloquence (Eddy, Grandpa, … - robotic, not flagged novelty).
  Tie-break on iOS now Siri > Apple regular > Eloquence; the bridge
  marks its pick (`preferred`) so the sheet shows exactly that voice.
  Phrase table grown from 13 to all 39 languages (+ `no`/`iw`/`in`
  aliases).
- Voice per language: "Voice" dropdown (Automatic + the language's
  voices, readable labels - Siri / Enhanced / Premium / robotic on iOS,
  "Voice DEB · high quality · needs internet" for Android ids) with a ▶
  preview reading a per-language sample; "Voices for other languages"
  sheet when detection is on; per-platform help (iOS directions,
  Android buttons for the TTS settings / voice data install).
- Sheet freeze fixed at the source: listing voices resolved each
  voice's "preferred" flag through the best-voice lookup, which re-read
  the system voice list per uncached language (iOS
  `speechVoices()` ~49x, Android `engine.voices` IPC per call) on the
  main thread - and detection re-read it per message. Both bridges now
  cache the list (iOS: refreshed on `availableVoicesDidChange`; Android:
  on engine restart / each listing) and build the listing on a
  background queue. Help text no longer hard-codes menu paths ("search
  Settings for Voices" / "text-to-speech" - Apple moved it to Live
  Speech on iOS 27).
- Process slips this round (caught by the build, fixed): the iOS bridge
  rewrite dropped `ManageSubscriptions` (spliced to EOF), and a
  `dart format lib` touched 5 unrelated files (reverted before commit -
  happened twice; format the changed files by path only).
  Splice native files by exact class boundaries; format changed files
  only.
- Gotcha: `build_runner build --build-filter` right after a pubspec
  change deleted ~30 committed `.g.dart` files (restored from git) - run
  it without the filter, or check `git status` after.

## 2026-10-01 - Test suite de-flaked + sped up, test_gate wrapper

Goal-driven pass over the whole suite (baseline: 368s wall, 4 consistent
failures, several timing races). All changes test/-only plus the tool; no
lib/ changes.

- **mod_action_sheet_test.dart**: the 4 long-standing hit-test failures were
  the login pin fetch leaving the sample pin banner over the first chat row
  (the banner overlays the timeline), so `longPress()` hit the banner. Fixed
  via a shared `pumpChatView` helper that clears the pin after the fetch
  flushed.
- **state_ordering_test.dart** (the intermittent one): rewritten off
  wall-clock sync (300ms ackDelays, 400-500ms settles, 1s waitFor caps) onto
  deterministic gates - `FakeObsPeer` can now hold/release acks
  (`heldRequestTypes`, `holdRequestFor`, `releaseOne`/`releaseAll`,
  closeSockets purges held acks; it also ignores stray non-WebSocket
  upgrades), and a `flushPeer()` round-trip
  (`NetworkHelper.makeRequest(GetVersion)`) proves a released response was
  processed (single-socket in-order delivery). 10.7s -> ~1s, 15/15 stable.
- **9 more wall-clock sites hardened** across websocket/home/settings/chat/
  dashboard (condition-polling with 5s caps replaces fixed settles; two more
  files onto the hold/flush pattern). 90/90 repeat runs green. Benign sites
  (real-time ack-timeout test, prove-a-negative drains) documented as left.
- **twitch_chat_store_test.dart 75s -> ~1s**: all 14 `TwitchChatStore(`
  sites now inject `FakeSilentIrcSidecar` - every connect had been making a
  REAL WebSocket attempt to irc-ws.chat.twitch.tv (~600ms, swallowed). Same
  one-liner applied to the 11 other chat test files that constructed the
  store without the override (suite rule: no real network in tests). Chat
  suite 2:58 -> 2:19. native_chat_options_sheet_test ~12s -> ~5s (shorter
  Hive-close windows).
- **tool/test_gate.dart** (new, `dart tool/test_gate.dart [--runs=N]
  [targets]`): serial json-reporter runner that detects the NAS runner load
  flake ("Unable to connect to flutter_tester process: WebSocketException"
  on a file's `loading` test), retries just those files (3 attempts), and
  fails only on real test failures. `--selftest` covers the classifier.
  Documented in AGENTS.md.
- Proof: 3 consecutive full-suite gate runs clean (1627/1627 each); the
  runner flake fired in runs 2 and 3 and was auto-recovered both times.
  Full suite ~368s -> ~215s per run.

## 2026-09-30 - 4.0.1 submitted to both stores, release skills

4.0.1 (2026093001, release commit `35a0040f`) carries today's fixes (entries
below). Built on the workstation over SSH: TestFlight (processed, internal
testers) + Play internal, then `metadata ios` (created the 4.0.1 version:
notes, the committed screenshots; the App Preview carried over from 4.0.0,
checked via the ASC API), `submit ios` (manual release) and
`promote android` at 100% (managed publishing holds it). Same notes on both
stores, 444/500 chars on Play. The Mac slept between the uploads and the
submit - SSH timed out until it woke; the release-over-SSH recipe now uses
`caffeinate`. Also: `docs/release-playbook.md` + project skills
`release-beta` / `-promote` / `-direct` / `-publish`, tag `4.0.0` added on
`57af832f` (releases are tagged with the bare version from now on).

## 2026-09-30 - iOS body text without Material letter spacing

User decision after a side-by-side on the simulator: on iOS / macOS the body
slots (bodyLarge / bodyMedium / bodySmall) set letterSpacing 0 so SF Pro
keeps its own spacing; Android keeps Material's (+0.5 / +0.25 / +0.4) for
Roboto. Keyed on the device font (`defaultTargetPlatform`), not the
ForceNonNativeElements widget platform. Note: Material's spacing is merged
by `Theme.of` from the typography geometry wherever the theme leaves it
null - `ThemeData.textTheme` itself carries none. Titles / labels unchanged.

## 2026-09-30 - FAQ list sizing, log legend dots

FAQ answers read in two sizes: `EnumerationBlock` set its lead-in in
`titleSmall` (13/w500) while entries and plain answers are body (15). Title,
markers and entries (custom ones too) now share `bodyMedium`.
`EnumerationEntry.marker` replaces the bullet, centered on the first line via
a middle-aligned `WidgetSpan`; the log explanation used a `LevelDot` inside a
custom entry next to the default bullet (two dots per type). Nested entries
get `◦`. FAQ iOS path updated to "Privacy & Security". Checked on the iPhone
17 Pro simulator (throwaway integration test, removed). Not changed: body
text keeps Material's letterSpacing (0.25) - on SF Pro it reads airy next
to the tight headings; app-wide typography call.

## 2026-09-30 - Connection setup review (autodiscover, modes, saved cards)

Follow-up to the domain-mode bug below: a pass over every connect path. All
of these predate 4.0 (same code in 3.2):
- Quick Connect: OBS percent-encodes the password in the Connect QR
  (`QUrl::toPercentEncoding`, verified in obs-websocket `ConnectInfo.cpp`);
  it was used encoded, so passwords with special characters failed. Parser
  moved to `lib/utils/obs_connect_uri.dart` + tests.
- Saved cards: `ReachableBuilder` read the box once, so deleted cards stayed
  and edited endpoints kept their old dot. Now follows every box change,
  re-checks only on new/changed endpoints, drops stale overlapping checks,
  comparator fixed (0 -> -1). Widget test `test/home/reachable_builder_test.dart`.
- Edit dialog trimmed the password on save (a rename broke `" pw "`).
- Autodiscover results inherited the Manual IP/Domain toggle ("Hostname" label,
  domain validation for a discovered IP).
Left as is (efficiency is fine): isolates for the scans (async I/O, cheap),
the saved check waits for all hosts (unreachable ones hold every dot up to
5s), autodiscover is WLAN + /24 only and doesn't verify the peer is OBS.
`test/chat/mod_action_sheet_test.dart` + `channel_mod_sheet_test.dart` fail
already on the 4.0 release commit - unrelated, not investigated.

## 2026-09-30 - Saved domain-mode connections always read offline (4.0 bug)

First 4.0 user report: a saved `ws://<IP>` connection (domain mode) connects
fine but its card says offline; fine on 3.2. Cause: the card probe for domain
mode read `channel.closeCode` after 5s and counted a *closed* socket as
reachable. That only worked by accident with web_socket_channel 2.4 - the
dart:io socket stayed unlistened, pongs were never processed and dart:io
closed it (1001) after the 500 ms ping. 3.x listens immediately, a live
socket stays open, closeCode stays null -> offline. Second bug in the same
path: an unreachable domain host left `ready`'s error unhandled, which killed
the scan isolate, so every card stayed on "checking". Now the probe awaits
`ready` (bounded by the 5s connect timeout). Regression test:
`test/websocket/saved_connection_reachability_test.dart` (local WS server).

## 2026-09-30 - 4.0 released on both stores

Pre-release check against the live stores first: 4.0.0 PENDING_DEVELOPER_RELEASE
with every review item APPROVED (version, both subscription versions, the
group version), subscriptions priced 175/175 territories, Apple server
notifications V2 pointing at RevenueCat, RevenueCat offering `pro` current
on iOS and Android (Play packages map to `pro` + base plans), Play
production 4.0.0 (2026092805) at 100% with all products ACTIVE, Play RTDN
test notification received by the user, and nothing but
`integration_test/`, docs, fastlane and tooling changed since the build.
Then `release publish ios --yes` (4.0.0 READY_FOR_SALE) and the user
published the held Play changes. ASC still listed `pro_monthly` /
`pro_yearly` with state IN_REVIEW right after the release although their
subscription versions were ACCEPTED - expected to follow the version.

## 2026-09-29 - 4.0 submitted to both stores (manual release)

`submit ios` no longer uses deliver: a first subscription can't go through
`subscriptionSubmissions` (409 "no pending version for submission", also
with the version in a draft). The ASC review submission takes items: the
app version, each subscription's `subscriptionVersion`, and - while the
group was never approved - its `subscriptionGroupVersion`
(SUBSCRIPTION_SUBMISSION_REQUIRES_GROUP_VERSION, only visible in
`meta.associatedErrors`, which the API client prints now). ASC added the
subscription versions to the draft on its own with the app version; item
relationship ids only come back with `include`. Release type pinned MANUAL,
`publish ios` releases an approved version. Play: promoted internal ->
production at 100%, managed publishing holds it. Age rating: the new
2025 questions answered (UGC + messaging yes, rest no) - still 4+.

## 2026-09-29 - Store preview videos on the 4.0 listings

The user approved the v2 video cuts (store-shots `out/video/`, rendered
2026-09-29). App Store: `release preview ios <mp4>` (new; fastlane's
deliver can't upload previews) uploaded `appstore-iphone.mp4` to 4.0.0's
en-US `IPHONE_67` set through the ASC API, poster `00:00:05:00` - Apple
processed it (COMPLETE). deliver's `overwrite_screenshots` leaves
previews alone. Play: the listing takes a YouTube link only - the user uploaded
`play-phone.mp4` unlisted (YouTube made it a Short; Play Console rejects
`/shorts/` links, so `video.txt` holds the `watch?v=` form of the same id),
pushed with `release metadata android`, read back from the listing. The
YouTube API can't do the upload for us: videos.insert from unaudited
projects created after 2020-07-28 is locked private.

## 2026-09-29 - Store captures: OBS safety review fixes

Review of the video mode found a stray test could go live on the user's
real OBS profile: record_watch.py dying left the app running the test
while record.sh's teardown restored the user's profile. Fixed in depth
(README "OBS safety"): the wrappers stop the app/flutter/recorders
before the teardown (cleanup trap installed first, runs once, also on
HUP/TERM); missed acks fail the tests; the video test checks over its
own obs-websocket connection that OBS is on the demo profile +
collection with a 127.0.0.1 stream server before every OBS-changing
step; obs_demo.dart verifies each switch before destructive calls,
teardown/offline only stop outputs on the demo profile (safe twice,
before setup, next to a live user stream) and restore Studio Mode;
record_watch.py stops recorder + test process group when interrupted;
the sink loop is found by pidfile + name; media loops are renamed into
place only after the seam check.

## 2026-09-28 - Store captures: video mode for app previews

App Store previews (2.3.4: app captures only) and the Play preview need
real recordings. `tool/store_screenshots/record.sh` (README "Video mode")
records `integration_test/store_video_test.dart` per clip on the store
devices: REC_START / REC_STOP / CUE markers, cues.json, constant 30 fps
H.264 per clip; seeding shared with the screenshot test
(`store_capture_support.dart`, `common.sh`; screenshot flow unchanged).
Findings: the live binding must be `fullyLive` (~4 fps otherwise);
`tester.tap` paints a crosshair (device pointer events don't); a scene
tile's label never hit-tests (its ring is stacked on top); iOS keyboard
is region-specific with a first-use sheet - the reply is typed with the
fake text input. Android: debug JIT + in-guest `screenrecord` gave ~20
fps; profile build (`flutter drive`) + the emulator's host-side recorder
give ~40-49. The demo "Game Capture"/"Webcam" play seamless 8 s loops
rendered from `render(t)` pages. Clips: store-shots
`projects/obs-blade/recordings/`.

## 2026-09-28 - Delayed state after scene switches: OBS freezes, two app fixes

Dogfood: after a scene switch / pad tap, scene items, media state and
even the audio meters arrived seconds late. Measured instead of guessed:
- App stores (NetworkStore + DashboardStore in a throwaway flutter test)
  against the real OBS on the workstation, no network hop: scene items
  apply ~225 ms after the tap, also for a quick switch back - the ack
  layer and ordering guards add nothing.
- Raw WebSocket clients on loopback (MacBook) and from the wired NAS at
  the same time: both saw the same ~13 s silence (no InputVolumeMeters,
  requests answered in one burst after), about once a minute. OBS had
  been running 8 days with Mic/Aux "Shure MV7" disconnected, retried
  every 2 s (4230x `coreaudio_get_device_name failed`). Not proven as the
  cause, strongest lead. The old 3 s keepalive turned such freezes into
  reconnects; since f9732f03 (15 s) they show as late state.
App fixes: the in-program read right at CurrentProgramSceneChanged /
SceneTransitionEnded raced OBS's next-frame deactivation (~55 ms later)
- a follow-up read 250 ms later (`kMediaInProgramSettle`); and
`mediaInputs` is a custom-equality `Computed` so meter ticks (allInputs
replaced ~20x/s) no longer rebuild the whole media hub.

## 2026-09-28 - Manage subscription: StoreKit sheet in the app

The App Store web page (`apps.apple.com/account/subscriptions`) doesn't
list sandbox / TestFlight subscriptions, so testers couldn't cancel.
Neither `purchases_flutter` 10.11 nor `in_app_purchase_storekit` 0.4.11
exposes `AppStore.showManageSubscriptions(in:)`, so a small method
channel `com.kounex.obsBlade/subscriptions` lives in `AppDelegate.swift`
(iOS 15+ = deployment target; answers false for the iPad app on a Mac
-> web page fallback). Dart side: `lib/utils/manage_subscriptions.dart`.
After the sheet closes `ProStore.refreshPlan(fresh: true)` invalidates
RevenueCat's CustomerInfo cache first (a cancel is no transaction, the
SDK wouldn't notice). Android: Play's documented deep link to the Pro
subscription (`?sku=pro&package=com.kounex.obsBlade`). RevenueCat
Customer Center (`purchases_ui_flutter`) was considered and skipped:
heavy native UI dependency, overlaps the plan switch, plan requirement
unclear. Installed on Kounex iOS (development-signed = sandbox); the
TestFlight case itself needs the next TestFlight build.
Dogfood follow-up: lifetime + a still-renewing subscription showed the
cancel notice's "Open subscriptions" next to "Manage subscription" (same
action) - lifetime now never shows "Manage subscription".

## 2026-09-28 - Media outside the live scene, per source (corrects "On hold")

User report: after switching away from a playing clip's scene, the hub
showed it locked / "On hold" while its time kept running. Probed OBS 32
over WebSocket (ffmpeg source, audio file):

| `restart_on_activate` | leaves program | while not live | goes live |
|---|---|---|---|
| off | keeps PLAYING, cursor runs (unheard) | pause, resume, stop work; play-from-stopped ends at once; restart parks at 0:00; seek ends the clip | carries on |
| on (OBS default) | stops (ENDED) | play is queued (PLAYING, cursor frozen) | always plays from the start, even after a manual stop |

So the earlier "On hold" model was wrong for "off" and the frozen-cursor
observation belonged to "on". The hub now reads each media input's
settings (`GetInputSettings`; OBS omits defaults, so a missing
`restart_on_activate` = on) into `DashboardStore.mediaLiveBehavior`, and
`MediaPlayback` (`media_status.dart`) decides time, label and enabled
buttons for pads, rows and the transport sheet: "off" keeps the clock
running with pause/stop/resume enabled; "on" reads "Restarts when live";
VLC `pause_unpause` reads "On hold at 0:07 · resumes when live" (VLC
mapping `stop_restart` / `pause_unpause` / `always_play` is from the OBS
source, **not probed** - no VLC on the workstation). "Stop all" stays
enabled for clips playing unheard (they really play). No settings event
exists in OBS WS v5 - re-read on hub open, input list reload and sheet
open.

## 2026-09-28 - Pro plan switch, Android subscriptions, media outside the live scene

From the TestFlight sandbox test (monthly bought fine once the RevenueCat
offering `pro` was made current - the empty `default` offering had
made the paywall say "Not live yet"):

- **Android paywall:** RevenueCat names Play subscriptions
  `pro:pro-yearly` / `pro:pro-monthly`; the exact-id filter dropped them,
  so Play users would only have seen Lifetime. `canonicalProProductId`
  (pro_ids.dart) maps store ids to plan ids everywhere.
- **Tiered plan switch** (user design): `ProPlanState` from CustomerInfo
  (active subscriptions + renewal, lifetime owned). Monthly -> yearly or
  lifetime, yearly -> lifetime, lifetime -> nothing (and no "Manage
  subscription"). Monthly -> yearly is a Play product change
  (`StoreProductChangeInfo`, time proration); the App Store switches
  within the group at the next renewal (both subscriptions are level 1).
  Lifetime next to a still-renewing subscription shows a cancel notice
  with the store's subscription page.
- **Media hub:** OBS accepts play for a media source outside the live
  scene and reports PLAYING, but the cursor never moves (checked against
  OBS 32). Starting (play/restart/prev/next/seek) is locked there in
  list, pads and transport sheet; stop/pause stay; label "Not in the
  live scene".

## 2026-09-28 - Legal pages live on the website

The bundled privacy policy still said the app sends no data anywhere -
wrong for 4.0 (RevenueCat, the Kick sign-in relay, chat platforms). The
website (obs-blade.kounex.com, relaunched by the user with privacy
policy + imprint) is now the single source of truth: Settings → Misc
"Privacy Policy" and a new "Imprint" row, and the paywall's Terms /
Privacy links open the pages in the in-app browser (`openLegalPage` in
`lib/utils/legal_links.dart`, snackbar when nothing can open them).
`PrivacyPolicyView` and its route are gone. Neither store requires an
offline copy - only a link in the app and in the listing.

## 2026-09-27 - Store screenshots: capture tooling, stats detail on tablet

Redesign of the App Store / Play screenshots (user ask: automated, real
app, intro style, 5-8 per size). Composition lives outside the repo (the
maintainer's store-shots composer); the repo holds the capture side.

- **Capture tooling** (`tool/store_screenshots/`, README there): a
  separate "OBS Blade Store Demo" OBS profile + scene collection with
  fictional content (synthwave racer, illustrated facecam, overlays,
  audio beds), streaming to a local ffmpeg RTMP sink; `capture.sh` runs
  `integration_test/store_screenshots_test.dart` per device with clean
  status bars. The test seeds stats, a saved connection and combined
  chat (fake-backed stores, fictional viewers) and prints `SHOT:` /
  `CROP:` markers. Must run on dedicated sims/AVDs - it writes app data.
  Gotcha: the chat stores have to be swapped while the intro is the root
  route; the tab shell (all tabs built eagerly) and a fresh
  `CombinedChatStore` bind their observers to whatever GetIt returns at
  that moment.
- **Statistic detail on tablet** (user report): chart cards had a fixed
  350 width inside a 640 column (~608 usable), so two never fit a row.
  `StatsChartGrid` sizes them from the available width (2 per row on
  tablet, 1 on phone, min 300). New wide tier `kWideContentMaxWidth`
  1040 for the detail; reading measure `kBaseConstrainedMaxWidth`
  640 -> 720 (every `BaseCard`, user decision).
- **Autodiscover without WLAN**: the scan's `NotInWLANException` was an
  unhandled async error when nothing listened yet (fresh install behind
  the intro); the stored future is now marked handled.

## 2026-09-27 - YouTube chat recovers on its own after background / restart

User report: combined chat, all three platforms live, app backgrounded
or restarted - Twitch and Kick came back, YouTube sat on "Failed" until
it was connected again by hand with the key already in place.

- **Poll loop:** any error other than quota / rate limit / chat ended
  was terminal, including the socket iOS kills while the app is
  suspended. Transient failures (no HTTP answer, 408, 5xx) now retry:
  a dropped `liveChatMessages.list` backs off in place on the same
  cursor, a failed `videos.list` resolve backs off 2s → 60s. The chat
  shows `connecting` with the reason meanwhile. A 4xx (bad key, chat
  disabled, not found) is still terminal.
- **Cold start:** a token refresh that failed without an HTTP answer
  escaped `init`, leaving the store `unconfigured` ("Needs setup") with
  no poll - exactly what re-saving the setup sheet fixed. Offline / 5xx
  refresh failures now keep the session (the next write refreshes
  again), and a dead refresh token still starts the API-key reads.
- **Resume nudge:** `reconnectAfterResume` (called from the dashboard's
  lifecycle hook, only when the store already exists) restarts a failed
  or backing-off poll and rechecks a channel waiting for its stream.
  Paused (combined focus elsewhere) and quota-exhausted polls stay put.

## 2026-09-27 - Chat sign-ins survive an overnight close

User report: after a night the app asked to connect Twitch again, and
Kick showed "signed in" with a read-only chat whose Sign in button
opened a sheet that showed the account as signed in. Not an install
issue - access tokens (Twitch ~4h, Kick/YouTube shorter) had expired.

- **Kick / YouTube:** `canWrite` required an unexpired access token, but
  the token is only refreshed when a write runs, and the input stays
  locked while `canWrite` is false - so after expiry nothing ever
  refreshed it. It now accepts an expired token that has a refresh
  token. A write whose refresh comes back 400/401/403 signs out Kick
  (`_endSessionIfDead`) instead of leaving a signed-in account that
  cannot write.
- **Twitch cold start:** `init` validated the stored access token as is,
  so an expired one got a 401 and wiped the session. It now refreshes an
  expired token first, and a token that validate rejects gets one
  forced refresh before sign-out. A 400 from the token endpoint
  (Twitch's "invalid refresh token") also counts as a dead session.
- **Twitch refresh is single-flight** (`_refreshInFlight`), like Kick's.
- **Twitch EventSub + IRC reconnects** take a fresh token from
  `tokenProvider`. Before, they reused the token given to `connect`, so
  a reconnect more than 4h later got a 401 on the subscription POST, and
  that read as a revoked session and logged the user out.

## 2026-09-27 - Media hub (soundboard)

A third surface next to Scene Items / Audio for every media source.
Spec: `superpowers/specs/2026-09-27-media-hub-design.md`.

- Phone: a **Media** tab in the Scene Items / Audio card. Tablet: a
  full-width Media card under the pair. When the user's order splits
  the two, the hub card follows the later one.
- **Pads** (default): tap = play from the start (soundboard), long
  press = transport sheet; accent ring, progress bar and remaining time
  while playing. **List**: time `0:12 / 1:05` + restart / play-pause /
  stop. Transport sheet: seek (`SetMediaInputCursor`), VLC previous /
  next. Toolbar: Pads|List (persisted `MediaHubViewMode`), Stop all,
  Arrange (reorder + hide per connection).
- **Not in program** marker (speaker-slash, dimmed): `GetSourceActive`
  per media input, re-read on program switch, `SceneTransitionEnded`
  and any eye toggle - only once the hub has asked. The empty state
  explains the nested "Soundboard" scene tip.
- Progress is extrapolated from the last `GetMediaInputStatus` (OBS
  sends no cursor events); `MediaClock` ticks only for playing rows.
- Persistence: settings keys only (`ExposeMediaHub` default true,
  `MediaHubViewMode`, `MediaHubLayouts` JSON keyed `name:`/`host:` like
  hidden scenes) - no Hive type changes. Malformed layout JSON reads as
  the default layout.
- Scene item rows drop their media transport (lock returns) while the
  hub is on; hub off → rows keep it.
- Tests: `test/media/media_hub_layout_test.dart`,
  `test/dashboard/media_hub_test.dart`, store test in
  `command_ack_dashboard_store_test.dart`. Not yet run on a device or
  against a real OBS.

## 2026-09-27 - Intro v2: short welcome with live mockups

The old intro (Getting Started stage + 5 slides, WebSocket setup
screenshots behind a 5 s lock, icon tile + paragraph per slide) was
rebuilt from scratch. Spec: `superpowers/specs/2026-09-27-intro-v2-design.md`.

- One swipeable flow, 4 screens: Welcome (vortex mark turning inside
  sweeping accent rings + wordmark, open-source / obs-websocket small
  print), Dashboard (device mockup: LIVE/REC timers running, scenes
  switching with press + PGM, moving meters; morphs phone → tablet
  side-by-side), Make it yours (Settings → Customisation: switches flip
  on and light up Studio Mode tallies / Transition / record / replay /
  hotkey controls, then Elements Order drags Audio to the top), Stats
  (real `StatTile`s ticking, bitrate sparkline drawing, past sessions).
- Mockups are code, not screenshots: real tokens / leaves
  (`OnAirPill`, `SceneTallyChip` made public for this, `StatTile`,
  `BaseAdaptiveSwitch`, `DecorativeIconTile`), authored at a fixed size
  and scaled as a whole; loops run only on the visible page, park on a
  representative frame under reduced motion, ignore text scaling (copy
  clamps at 1.3x). Light, dark and custom themes follow automatically.
- Navigation: free swipe, Back · expanding dots · Next, Skip top-right
  (Close from Settings), last page stretches into "Get started".
  No slide lock. Tablets: visual + copy side by side, larger type.
- New seen-key `HasUserSeenIntro202609` gates launch - every existing
  user sees v2 once. `HasUserSeenIntro202208` is kept, no longer read.
  Skip / Get started persist it; the Settings entry writes nothing.
- WebSocket setup help left the intro (FAQ covers it); the three
  `assets/images/intro/*.png` screenshots are deleted. `IntroStore`
  shrank to `currentPage`.
- Tests: `test/intro/intro_view_test.dart` (swipe/Next/Back, Skip +
  Get started persist, Settings entry doesn't, reduced motion).
  Screenshot walk updated (40-43). Visually checked headless at
  phone / small phone / tablet, dark + light; not yet run on a device.

## 2026-09-27 - Android: glass bars blur like iOS

Dogfood: Android nav/tab bars were only see-through (0.9 alpha, no
blur) - `GlassBar` gated `BackdropFilter` on `isApple`. The gate
predates today's WebView setup: `webview_flutter_android` 4.x renders
through texture-layer composition by default (no
`displayWithHybridComposition`), which a backdrop filter samples like
any layer. Blur now runs on every platform. Follow-up: the True Dark
no-blur rule is gone too - one glass everywhere. Verified on the Pixel 7 API 36 emulator (Settings
nav bar, tab bar). Still open: blur over a *live* chat WebView on a
real Android device (the jank concern token-delta §3 flagged).

## 2026-09-27 - Android: links open again, intro links on the baseline

First Android emulator dogfood (Pixel 7, API 36): every `SocialBlock`
link showed "Couldn't open link".

- Cause: Android 11+ package visibility. With targetSdk >= 30 the
  manifest must declare `<queries>` for the intents it probes, otherwise
  `canLaunchUrl` sees no handler and returns false. Not emulator-only -
  the manifest never had the block, so real devices are affected too.
  Added VIEW http/https + SENDTO mailto queries.
- Intro slide inline links (`WidgetSpan` + `SocialBlock`) used the
  default bottom placeholder alignment and sat above the line; now
  `PlaceholderAlignment.baseline` / alphabetic.
- Verified on the emulator: the WebSocket link opens Chrome, links
  render on the text baseline.

## 2026-09-27 - Dashboard: Stats unwrapped on tablet too

Dogfood: in tablet mode the Stats element still sat inside a titled
"Stats" card with a fixed 650px frame. It now uses the phone
composition on both form factors - no wrapping card (the stat
containers are cards already), auto height from the tallest page.

## 2026-09-27 - Scene switch: stale item lists, fade on every switch

Dogfood: a scene switch occasionally kept showing the previous scene's
items; items only animated when coming from an empty scene.

- Cause (not the ack layer): obs-websocket processes requests on a
  thread pool, so responses can arrive out of send order. After a quick
  A -> B switch, A's GetSceneItemList response could land after B's and
  replace B's items. GetSceneItemList now applies only when its request
  body's scene is the displayed scene (the per-scene ordering tag is
  still popped so the FIFO stays aligned). GetGroupSceneItemList skips
  when the group's children are already present (no double splice).
- New observable `sceneItemsSceneName` (set with the item list). The
  scene-item rows key their `StaggeredEntrance` on (scene, parent group,
  item id), so every switch replays the entrance; `rise: 0` - fade only.
- Tests: `FakeObsPeer.ackDelayFor` / `responseDataFor` (per-request delay
  and payload, i.e. out-of-order answers); ordering test for the late
  item list (fails without the guard); widget test for the fade-only
  replay on a switch between two populated scenes (fails without the key).

## 2026-09-27 - Pro paywall: colour pass (calmer, readable)

Dogfood feedback on the overhaul: too colourful, halo has to go, should
not look AI-generated, colours must stay readable.

- Hero back to the pre-overhaul version (no platform halo, no chips).
- Benefit cards: neutral liquid cards; colour only in one solid icon
  tile per card (platform card: Twitch / Kick / YouTube brand tiles +
  neutral combined tile). Dropped radial washes, tinted borders, glow
  tiles, action chips, theme swatches, tag pills and hue-tinted page
  dots (back to the neutral worm dots).
- Plan card: plain `BaseButton` CTA (no gradient / glow), no per-plan
  icons, no gold Lifetime; badges as caption text in neutral levels.
- Contrast checked against every built-in theme's real card colour:
  tile glyphs >= 4.3:1 on their fills (YouTube fill deepened to #E00000,
  Kick carries a black glyph); accent-as-text removed from the selected
  plan row (Pure Indigo was 2.4:1); low-contrast tiles get a hairline.

## 2026-09-26 (night) - Pro paywall overhaul: fewer cards, more colour

- Benefits 8 -> 4 themed cards: Every Chat, One Place (Twitch/Kick/YouTube
  marks in brand colours -> combined mark), Moderate From Your Pocket,
  Chat, Supercharged, Make It Yours (built-in theme swatches). Each card
  has an identity hue (radial wash, hairline, glow tile, tags); the page
  dots take the current card's hue. Carousel height = tallest card
  (invisible sizing pass), so copy / text scale can't overflow; tablet
  grid rows equalise via IntrinsicHeight.
- Pricing 3 cards -> 1 plan card: selectable rows (radio, icon, badge,
  price; Lifetime in gold), Yearly preselected, one gradient CTA
  ("Get Pro <plan>") + a plan-specific fine-print line.
- Hero: blurred platform-hue halo turning behind the vortex (static under
  reduced motion) + Twitch / Kick / YouTube chips.
- Legal links wrap instead of overflowing at large text sizes.
- Design system: paywall colour exception written down (§ Per-surface
  direction). `ProPalette` holds the hues.
- Tests: plan selection retargets CTA + buy; benefit titles from
  `kProBenefits`.

## 2026-09-26 (evening) - Spacing: nav-bar top gap + full-bleed Pro carousel

- Pushed pages (translucent nav bar) now start content `AppSpacing.lg`
  below the bar instead of ad-hoc 0/12: `DataBlock` gets the same `xl`
  section rhythm as `ActionBlock` (Data Management's first caption sat
  flush under the bar), dense `ActionBlock` keeps an `lg` gap to the card
  edge, About / FAQ / Privacy / log detail / Elements Order / Chat tab
  move 12 -> 16.
- Pro paywall: the sales column drops its shared gutter so the benefits
  carousel runs to the screen edges (neighbour cards peek in from the
  edge instead of being clipped at 16 px); every other section pads
  itself, max width grows by the gutter so tablet width is unchanged.
  `viewportFraction` 0.88 -> 0.94 keeps the centered card aligned with
  the hero and pricing cards.

## 2026-09-26 (later) - Ack layer: survive WLAN stalls, no false failures

Dogfood: a scene switch OBS applied showed "Scene switch failed" and put
the app into reconnect. Cross-read of the device app log and OBS's own
log: a multi-second WLAN stall hit the 3 s ping keepalive (dart:io closes
after ping + 3 s without pong), the app reset a socket that would have
recovered, and every in-flight ack was failed as connectionLost -> toast.
Each reconnect's first attempt then died with 4007 because the stats poll
wrote to the not-yet-identified socket.

- Keepalive `NetworkHelper.socketPingInterval` 15 s; `requestAckTimeout`
  35 s (> 2x keepalive, so a stall ends as ack or connection loss); a
  timeout on a dead socket resolves as connectionLost.
- connectionLost / notSent are "unconfirmed": log only, no toast, no
  resync - the reconnect burst re-reads. No session -> notSent.
- `NetworkStore.setOBSWebSocket` publishes `activeSession` only after
  Identified; a failed reconnect keeps the old (dead) session as target.
- Reconnect loop pauses the stats poll, tries once immediately, resumes
  polls + the preview loop; the dashboard stream's onDone triggers
  `checkConnectionNow`.
- `sendRequest` / `sendBatchRequest` (untracked) for reads, polls and
  slider ticks; `makeRequest` / `makeBatchRequest` only where awaited.
- Preview screenshots carry `imageWidth` (device short side, capped at the
  canvas from new `GetVideoSettings`) - was full canvas (3440 px here).
- Maintainer setup finding: the OBS Mac's Tailscale exit node had LAN
  access off, so replies to the phone went via the exit node (~5x RTT);
  enabled `--exit-node-allow-lan-access`.

## 2026-09-26 - 4.0: base-app pass (dashboard + OBS control)

Audit of the non-chat app (dashboard controls, OBS v5 coverage, connect /
stats / settings), then everything but the "bigger" items shipped:

- **Safety / feedback:** start confirms no longer red; stream/record
  confirms send explicit `Start*`/`Stop*` (a race can't invert the
  confirmed intent); hotkeys fire immediately + "Fired: X" overlay on ack;
  screenshot via new `sendBatchMutation`; scene collection / profile
  switch confirm (`DontShowSwitchCollectionProfileMessage`); one reconnect
  signal (inline stale badges; `ReconnectToast` = tokenized "Reconnected"
  flash only); `checkConnectionNow()` on app resume + connectivity back.
- **OBS features:** split file + chapter markers (gated on GetVersion
  `availableRequests` → `DashboardStore.supportsRequest`), scene item lock
  (+ `SceneItemLockStateChanged`), per-input audio sheet (balance +
  monitoring, loaded on open, live via Input* events), media transport on
  ffmpeg/VLC rows (`mediaStates`, MediaInput* events → re-read), text
  source editing (`GetInputSettings` / `SetInputSettings` overlay).
- **A11y:** scene tiles collapse to one node ("Gameplay, on program" +
  mode hint); labelled eye/lock/filter/media/text/mute buttons; volume
  slider reads a percentage.
- **Settings:** "Kick Chats" data row; FAQ entries for Quick Connect, chat
  engines, Pro.
- Dropped dead `PlayPauseMedia` / `TransitionToProgram`. Stale notes in
  `dashboard-store-websocket-audit.md` and `state-and-plan.md` marked.
- Deferred (post-4.0): Live Activity / ongoing notification, home widget,
  Shortcuts, filter create/edit, stats export, connection sort, `ssid`.

## 2026-09-25 (evening) - 4.0: Pro copy refresh + version bump

- **Pro benefits** (`kProBenefits`) rewritten for what 4.0 actually
  ships: new **Combined Chat** and **Custom Themes** cards (Pro already
  unlocked themes, it just wasn't said), "Multi-Chat" became **Every
  Channel** (combos + live-at-a-glance), moderation copy is honest about
  what's Twitch-only (AutoMod, unban requests, chat modes). Eight cards
  now; the tablet grid is already count-agnostic.
- Paywall hero line, the "Welcome to Pro" thank-you and the locked native
  chat pane follow the same copy (the pane no longer says "Native Combined
  Chat" - Combined is native-only).
- `pubspec.yaml` → **4.0.0+2026092501**. Store metadata / README carry no
  Pro copy - untouched.

## 2026-09-25 (afternoon) - Combined chat wave 3: writing

- **Wave 3** (`08bef57e`): combined-view input dock with a target chip
  (platform badge, chevron when more than one source is writable, "Send
  to" sheet, pick persisted as `CombinedChatSendTarget`). The emote picker
  (Twitch / Kick), autocomplete and accent follow the target. Long-press
  routes to the row platform's own sheet (Twitch mod or Copy+Reply,
  YouTube mod or Copy, Kick reply/mod or Copy); a reply locks the chip to
  its platform, and picking another target drops it. Twitch mods can unpin
  from the combined pin stack.
- **Dogfood feedback:** the source-strip dots only said "chat
  connected", not "streamer live". Each chip now adds a LIVE · viewers tag
  (`CombinedChatStore.liveSources`, read off the platform stores: Twitch
  `selectedChannelIsLive`, YouTube connected = live, Kick
  `channelInfo.isLive`). The strip also stays visible above the "Waiting
  for messages" placeholder.
- **Channel pickers (dogfood ask):** every channel dropdown (Twitch /
  YouTube / Kick native, the WebView username dropdown, the combined
  builder's pickers) lists own first, then A–Z
  (`compareChatChannelNames`), and caps the open menu at
  `kChatChannelMenuMaxHeight` (scrolls beyond). Rows show
  `NativeChatLiveTag`: LIVE · viewers / OFFLINE once known, nothing while
  unknown. Twitch now tracks which ids the batch poll answered
  (`liveCheckedIds`), so a channel added since the last poll isn't
  called offline. YouTube got a picker-only live preview
  (`channelLivePreview`, quota-free `/live` page check per channel entry,
  run on menu open / builder open, throttled to 1/min; pinned videos stay
  unknown). The WebView dropdown has no live data (no API there).
- **Channel mod sheets for Kick + YouTube, tabbed in Combined** (dogfood
  ask). Verified against the live API docs (2026-09-25): Kick's public
  API only has send / delete / ban-timeout-unban (no modes, clear,
  announce, ban list, moderators); YouTube adds polls (`pollEvent`
  insert + `liveChatMessages.transition` close) and owner-only
  `liveChatModerators` list/insert/delete, no modes/clear/announce/ban
  list. Kick panel: modes read-only, bans seen this session (own + other
  mods' `UserBannedEvent` echoes, `ChatBanEntry`) with Unban, unban by
  username (anonymous slug → `user_id`). YouTube panel: start/end poll,
  bans seen (liftable only when issued here — `ban()` now returns the
  ban id `liveChatBans.delete` needs), moderators on the own channel +
  "Make moderator" in the message sheet. Both shields show whenever
  signed in with write access (no mod lookup exists); a 403 sets
  `modActionForbidden` / `moderationForbidden` and toasts
  `chatNotModeratorText` instead of a raw error. Combined: shield →
  `CombinedChannelModSheet`, one tab per moderatable source (Twitch when
  it moderates the combo channel), each tab the platform's own panel
  (`ChannelModSheet(embedded: true)` for Twitch). Shared rows:
  `dialogs/channel_mod_chrome.dart`. Poll creation is untested live.
  Dogfood follow-up: the combined sheet always shows one tab per source
  (the shield too, whenever the combo has sources). A tab that can't be
  moderated (`combinedModBlock`: not set up / signed out / old Twitch
  scopes / not a Twitch mod / unavailable) dims with a lock and explains
  why, offers the fix (reusing `combinedSourceFix`) and lists what that
  platform's mods could do (`kCombinedModCapabilities`).
- **Live vs connected, disambiguated** (dogfood: "x/y live" counted
  connections and the green dots read as on air). Rule now: "LIVE" and
  the live green mean only *streamer on air*; a healthy chat connection
  is quiet. `CombinedSourceStatus.live` → `connected`. Combined card:
  on-air ring + "LIVE" pip on the badge, `CombinedLiveSummary` (LIVE ·
  n · viewers, or "Offline"), a red ⚠ `CombinedIssueMarker` count for
  sources that need the user. Badge stack: ring = on air, corner marker
  = connecting (amber spinner) / needs attention (red !), plain = fine.
  Source strip: `LIVE · viewers` / issue + label / "Offline". Sources
  sheet: two lines ("On air · 850 viewers" + "Chat connected"). Platform
  window headers: connected = neutral dot, no label (only connecting /
  reconnecting / failed / offline print).
  Follow-up: the LIVE pip is 6pt without an outline (merges with the
  ring, fits the 26px switcher badge), and the switcher shows on-air
  rings + a LIVE summary for every combo, not only the selected one
  (`CombinedChatStore.liveSourcesOf` over the platforms' per-channel
  live data; `refreshLivePreviews` when the sheet opens). With several
  sources live the card stays one chip: "LIVE · 3 · 12.4k".
  Dogfood bug: viewer counts froze after the connect. Kick resolved the
  selected channel's `channelInfo` (live + viewers) once per connect —
  the minute-interval preview round now carries fresh `livestream` data
  into it (`_applyLiveInfo`). YouTube read `concurrentViewers` once per
  stream — the poll loop now re-reads it every
  `kViewerRefreshInterval` (2 min, 1 quota unit each). Twitch already
  re-polls every minute.
- **Faster live data + instant on/off air** (dogfood: "the faster the
  better"). Intervals sized to each platform's limits: Twitch batch poll
  10 s (`kTwitchLivePollInterval`; one Helix request covers ≤100 ids),
  Kick 15 s for the channel on screen (`kKickSelectedLiveInterval`, one
  anonymous request) + 60 s for the list, YouTube viewers 30 s
  (`kViewerRefreshInterval`, ~120 units/h ≈ 3% over the chat poll).
  Push instead of poll for the flip itself: Twitch EventSub
  `stream.online` / `stream.offline` v1 (no scope; wired via
  `TwitchEventSubService.onStreamStatus` so the store's factory seam
  stays put), Kick `channel.{id}` Pusher channel (`StreamerIsLive` /
  `StopStreamBroadcast` — community-documented, subscription verified
  live 2026-09-25, events not yet captured on a real go-live).
- Gotcha: a Hive `put` inside a `testWidgets` body (here: the target pick)
  hangs the whole file at teardown with "Cannot close sink while adding
  stream". Wrap the tap in `tester.runAsync` and `flush()` the box.

## 2026-09-25 - Combined chat wave 2 + dogfood polish

- **Dogfood polish on wave 1** (`e7c597fa`, `580fe8d3`): combined rows
  got a full-width platform tint, a brand stripe on the window's left
  edge and an inline 16px square platform badge (rows' new `leading`
  slot); the "My chats" sheet uses `BaseAdaptiveSwitch` /
  `ThemedCupertinoButton`; "You" in all three channel dropdowns is a
  solid `NativeChatYouChip`.
- **Wave 2** (plan `docs/superpowers/plans/2026-09-25-combined-chat-wave2.md`):
  saved combos + builder + suggestions + combo dropdown + source strip
  focus jump + YouTube background pause. See AGENTS.md § Combined chat.
  Live smoke of the suggestions confirmed "suggest, never auto-add":
  YouTube `@xqc` is a different creator, Kick `ice_poseidon` and
  `ice-poseidon` are two accounts.
- End self-review (reviewer subagent still rate-limited) caught a
  status-change reaction re-activating during a focus jump (would
  resume YouTube while the user is on another platform).

## 2026-09-24 (night) - Combined chat wave 1 + full-buffer scroll fix

- **Likely cause of the announcement "stall"** (`c8c48713`): the native
  views re-pinned to the bottom only when the timeline LENGTH changed. At
  the 500-row cap every arrival evicts one row, so the length stays flat
  and a taller new row (announcement banner, long message) left the list
  stranded above the bottom. All three views now also key on the newest
  item. Regression test fails on the old code.
- **Combined chat, wave 1** (`8175d7a6`, `4ec2fcfb`; spec + plan
  `docs/superpowers/{specs,plans}/2026-09-24-combined-chat*`): see
  AGENTS.md § Combined chat. Brainstorm decisions: chat-type entry, one
  channel per platform, no same-streamer verification (suggest-only
  matching in wave 2), platform icon per row, target picker for writing
  (wave 3), status strip → sources sheet, stacked per-platform pins with
  their own tuck, shared store coupling with "restore on type switch" +
  "focus shortcut keeps the combo" (wave 2).
- End review (done in-session: the reviewer subagent hit the secondary
  model's rate limit) fixed three store bugs: restore point lost across
  an app restart (now persisted as `CombinedChatRestore`), leaving
  Combined mid-activation, unstable Twitch notice keys.
- Gotcha: a YouTube store with an instant `sleep` and an offline channel
  entry spins its recheck loop on microtasks and starves Hive I/O in
  unit tests — give such tests a real 1 ms sleeper.

## 2026-09-24 (evening) - Own "You" chat on Kick + YouTube, centered placeholders

- **Own channel entry on Kick + YouTube** (`dd4f4f1a`): signing in natively
  lists the account's own channel first, marked "You" (Twitch already had
  it). Native-only: never written into the WebView username lists. Kick
  derives the slug from the username (`_` → `-` candidate) and verifies
  it against the channel's `user_id`; the official `GET /channels` (own)
  would need an extra `channel:read` scope, so it was avoided. YouTube
  reads the `UC…` id off the existing `channels?mine=true` call. New
  nullable Hive fields: `KickAuth.channelSlug` (7), `YouTubeAuth.channelId`
  (5) — persistence tests read the exact pre-change frames. Old sessions
  backfill on restore. All three stores expose `isViewingOwnChannel`, the
  groundwork for the merged timeline (`chatterino-comparison.md`).
- **Centered chat placeholders** (`ba5190e5`): empty states, Pro upsell and
  the YouTube waiting state center in the chat viewport (they were
  top-aligned for the old dashboard-scroll host, which no longer exists).
- **Twitch announcement stall — not reproduced.** Widget tests with a
  saturated 500-row buffer, an announcement (+ its twin chat.message,
  link, emote, badge), alternate rows + timestamps on/off, then 8 more
  messages: every row rendered, list stayed pinned to the bottom, no
  layout exceptions. So the widget path is probably not the cause; the
  store/EventSub side (or a real-payload difference) is the next suspect.
  Needs a device repro with logs.

## 2026-09-24 (later) - Dogfood follow-ups: pinned sheet headers, "New messages" divider, optional YouTube entry name

Same session, after the first dogfood install of the Chatterino wave
(release build + Pro test-unlock define, "Kounex iOS"):

- **Pinned sheet headers** (`40d3e3ff`): scrolling the native chat
  options sheet (e.g. Appearance) scrolled the handle / back chevron /
  title away. New `NativeChatSheetScaffold` (`native_chat_chrome.dart`)
  pins handle + header and scrolls only the body; used by the options
  sheet (root + every sub-page), Kick setup sheet and all three user
  cards. The other chat sheets already kept headers outside the scroll.
  **Rule going forward:** sheets with a handle / title / back chevron
  never put those inside the scroll view. Guarded by
  `test/chat/sheet_pinned_header_test.dart` (verified red on the old
  sheet: header moved 160 px).
- **"── New messages ──" divider** (`6ec38e0d`): between the last
  backfilled history row and the first live one, lines in the platform
  brand color (label contrast-nudged), vertical padding, only once a
  live row exists. `isHistorical` now exists on all three engines:
  Twitch recent-messages, Kick join backfill, YouTube's first poll page
  (no page token yet) — all dimmed.
- **YouTube entry name optional** (`51346da1`, `7f61c351`): the dialog
  leads with channel / stream; an empty name is derived on save by
  `YouTubeEntryNamer` — always the channel's display name, never an
  `@handle` (user correction): `@handle`/`c/`/`user/` → channel page
  `og:title` (streamed), `UC…` → RSS feed title, video → oEmbed
  `author_name`; 4 s timeouts, offline fallback = handle without `@`,
  collisions → `Name (2)`. Live-verified (Lofi Girl, NASA, Marques
  Brownlee, nonexistent handle).

Gates: `test/chat/` 1009 pass / 4 known `mod_action_sheet_test` flakes;
analyze at baseline. Deployed to Kounex iOS after each change.

## 2026-09-24 - Chatterino comparison + YouTube channel-follow + six Chatterino ports

Research session (Chatterino2 / Chatterino7 source + multi-platform
YouTube tools) → `docs/chatterino-comparison.md`, then the YouTube fix and
every "cheap, high-value" port from that doc, all on `master`, tier S:

- **YouTube channel entries** (`1db0701c`): entries may be `@handle` /
  `UC…` / channel URL (`lib/utils/youtube_target.dart`) instead of a
  per-stream video id. `YouTubeLiveResolver` scrapes the channel's `/live`
  page canonical (quota-free) → existing 1-unit `videos.list`; the store
  re-checks on `kYouTubeLiveRecheckSchedule` after a stream ends and
  reattaches to the next one (rows of the old stream stay as history).
  WebView follows via `YouTubeWebLiveTracker`. **Live-verified gotchas:**
  Dart's `http` gets the ~1.2 MB desktop page regardless of UA, the
  canonical moves ~30 KB → ~700 KB deep with `Accept-Language`, and
  offline channel pages emit it *after* `</head>` — hence the streaming
  sliding-window scan with no head cutoff (the first two versions failed
  the live smoke, unit tests alone didn't catch it). Unknown handle → 404
  → terminal error. No Hive shape change.
- **Twitch history backfill** (`5d6f8bbf`): `recent-messages.robotty.de`
  (Chatterino's service) on join, IRC lines parsed into
  `ChatMessageEvent` (`isHistorical`, dimmed), once per channel per
  session, toggle `TwitchChatLoadHistory`. `test/flutter_test_config.dart`
  now mocks that service's default client suite-wide. Live smoke: 180
  real messages parsed, 0 fragment/text mismatches.
- **Autocomplete** (`6ede3edf`): `@user` / `:emote` / bare-word chip strip
  over `NativeChatInput` (`completionSource` seam, per-engine feeds in
  `chat_completion_sources.dart`).
- **Readability** (`895148bd`): timeline timestamps, stable zebra rows
  (`ChatRowParity` — index parity strobes on eviction), readable name
  colors (HSL lightness nudge to 3:1 contrast, default on).
- **Emotes** (`8b4c9e73`): FFZ global + Twitch room sets (lowest tie
  precedence), zero-width overlays (7TV `flags & 1`, BTTV fixed list, FFZ
  image modifiers) stacked on the preceding emote.
- **Highlights / ignores** (`7fb905fb`): highlighted + ignored user lists
  (options sheet + long-press rows + Twitch user card), `/regex/` entries,
  censor-to-`***` mute mode (`ChatFilterSettings`). The Twitch *mod*
  sheet deliberately doesn't get the rows — adding them pushed its
  existing rows off the 600px test viewport.

Gates: `test/chat/` 1005 pass / 4 fail (the known pre-existing
`mod_action_sheet_test.dart` hit-test flakes — reproduced identically on a
stash of the pre-change tree); websocket/persistence/utils/pro pass (the
known `state_ordering_test.dart` flake hit once, passed on rerun);
`dart analyze lib` at the 143-info baseline. Not run on a device/sim.

## 2026-09-24 - Pro revert gesture + the sheet drag-back saga (3 debugging rounds) + connect-box sequential crossfade

Follow-on dogfood feedback from the second polish batch, all on `master`,
each round installed to the physical device and re-tested before the next:

- **Pro** revert gesture (`faa1b87b`): the paywall's long-press could only
  turn the debug/test unlock *on* (from the sales view) - once `isPro`
  flipped true there was no way back short of reinstalling. Added the
  mirror long-press on `ProUnlockedView`'s result icon, wired to
  `setDebugOverride(false)`, same `kDebugMode`/`kProReleaseTestUnlock` gate.
- **Sheet drag-back - three real, distinct bugs found in sequence,
  each only surfacing after the previous fix shipped and got tested on a
  real sheet:**
  1. (`943b37e3`) The recovery-tracking only handled a reversal that
     produces a `ScrollUpdateNotification` (scrollable content moving off
     the boundary). A sheet whose content fits without scrolling at all
     (min == max extent, e.g. the YouTube chat setup sheet's short form)
     has no valid scroll direction either way, so its reversal is *still*
     an `OverscrollNotification` - just positive instead of negative,
     which nothing handled. This is the one the user could actually
     reproduce; the generic scrollable-list test case in the prior
     session's fix had passed but didn't match the real sheet's shape.
  2. (`6e6ecf41`) Fixing (1) surfaced a worse bug on real hardware: the
     recovery path called `ScrollPosition.jumpTo()` to stop the
     underlying list from visibly scrolling during recovery.
     `jumpTo()` replaces whatever activity owns that position - including
     the drag activity the user's own still-down finger was actively
     driving. Result: the first reversal step snapped the sheet straight
     back to full size, and the same touch produced zero further
     notifications until lifted and restarted. Dropped the `jumpTo` call
     entirely; the list may drift a few pixels during recovery now, a
     minor cosmetic tradeoff for a drag that actually works.
  3. (`499c37af`) Fling-to-dismiss still felt unreachable, and lowering
     the velocity threshold three times (300 → 150 → 100, `a75aceef`/
     `3debe865`) never fixed it. Root cause, found by reading Flutter's
     own `bottom_sheet.dart`: dragging from a handle area outside any
     `Scrollable` goes through the framework's *own* native drag-to-
     dismiss, which reads **raw pointer velocity** - that's why it "just
     worked" there. Dragging from inside a sheet's content went through
     this app's custom overscroll tracking instead, which read velocity
     from `ScrollEndNotification.dragDetails.primaryVelocity` - the
     scroll view's own *physics-filtered* number, reading far lower for
     the same physical flick. Fixed by tracking raw pointer velocity with
     a `VelocityTracker` (fed from `Listener.onPointerDown`/
     `onPointerMove`) and adopting Flutter's own threshold (700,
     `_kMinFlingVelocity`) instead of continuing to guess against the
     wrong signal.
  Each round added/extended a widget test in
  `test/utils/modal_handler_bottom_sheet_test.dart` that failed against
  the previous state and passes now - six sheet-drag tests there in total.
- **Home** connect-mode crossfade made sequential (`9c96b5ce`): was a
  simultaneous cross-dissolve (outgoing 1→0 and incoming 0→1 over the same
  window); wanted a full fade-out then a full fade-in instead. Both
  AnimatedSwitchers' fade curve is now `Interval(0.5, 1.0)` - applied to a
  forward (incoming) animation it stays at 0 until the midpoint then ramps
  to 1; applied to the same switch's own reverse (outgoing) run it ramps 1
  to 0 by the midpoint then stays at 0. Same curve object, no direction
  branching needed. Pane sizing keeps its own full-duration curve so
  content below the card doesn't jump.
- **Home** refresh icon fade-in start tuned twice more (`a88fff81` →
  `58bfd455` → `de21d285`): 10% → 20% → 25% before the icon starts
  appearing (full opacity still lands at 80% of the arm threshold).

Full gate at wrap-up: `dart analyze lib/ test/` 0 errors (388 pre-existing
baseline infos, same count as every prior wave); `flutter test test/chat/
test/websocket/ test/persistence/` 996/1000 - only the 4 known
`mod_action_sheet_test.dart` hit-test-offset flakes (documented below,
unrelated to this wave).

## 2026-09-23 - Second polish batch (chat search alignment, sheet drag-back, haptics, paywall vortex mark, refresh icon timing)

User feedback on the first batch (dogfooded), 5 more independently
committed units:

- **Chat** search results left-aligned (`1bb5e6df`): the results `Column`
  relied on default center cross-axis alignment, so a message row with no
  flex child (no reply line) shrink-wrapped to its own text width and
  centered instead of spanning the sheet like the live feed. `stretch`
  fixes it.
- **Sheets** drag-to-dismiss can grow back mid-gesture (`750435a9`): the
  overscroll tracker only listened for `OverscrollNotification` (pulling
  further), but a reversed drag doesn't produce more overscroll - the
  scroll view reports a normal `ScrollUpdateNotification` once pixels
  move off the boundary, which the tracker never handled, so a sheet
  could shrink but never grow back before release. Fixed by redirecting
  that notification into growing the sheet and snapping the scroll
  position back to the boundary. Root-caused via print-instrumenting the
  actual notification stream during a reversal (an initial pointer-event-
  based rewrite was tried and reverted - it depended on pointer/frame
  interleaving that doesn't hold up against batched test gestures, and
  likely not against real fast drags either). Regression test drives a
  drag-then-reverse without releasing.
- **Haptics** extended to more state-changing actions (`5ef02599`): every
  dialog confirm/cancel app-wide (one fix in `BaseAdaptiveDialog`),
  stream/record start-stop, record pause/resume, replay buffer
  start-stop/save, studio-mode Transition, hotkey trigger. Audited via a
  subagent survey of existing `HapticFeedback`/`Pressable(haptic:)` call
  sites first to match the established vocabulary (light = state toggle,
  medium = a heavier/destructive action).
- **Pro paywall** vortex mark + badge (`f103e44c`): swapped the generic
  bolt icon for the actual OBS Blade vortex glyph (extracted from the
  app's own icon asset via luminance-based alpha keying against its solid
  navy backdrop - no separate transparent source existed) tinted to the
  theme accent, with a stacked gradient "PRO" badge at the bottom-right
  corner. Verified via a throwaway `RenderRepaintBoundary.toImage()`
  screenshot test (not a real device) - caught two real layout bugs this
  way: the image needs `precacheImage`/`runAsync` in tests to actually
  decode before capture, and `Positioned` (not `Align`) must anchor the
  badge or it inflates the whole Stack's size.
- **Home** pull-to-refresh icon fades in earlier (`6dc5e40c`): the old
  exponential opacity curve didn't fully show until ~85% of the (now
  longer, /8) arm threshold. Replaced with a directly-tunable eased ramp
  that's fully visible by 80%, leaving the last 20% as the pre-existing
  haptic+scale arm window.

Full gate at wrap-up: `dart analyze lib/ test/` 0 errors (388 pre-existing
baseline infos, same count as before this batch); `flutter test test/chat/
test/websocket/ test/persistence/` 994/999 - the 4 known
`mod_action_sheet_test.dart` flakes plus one instance of the known
`state_ordering_test.dart` flake (both already documented below, confirmed
unrelated).

## 2026-09-23 - Five-item polish batch (crossfade fix, scene preview sizing, release Pro-test unlock, benefit copy, em dash sweep)

User-reported/requested batch, 5 independently committed units:

- **Home** connect-mode crossfade dedupe (`09ce1e53`): `AnimatedSwitcher`
  only compares an incoming child's key against the current entry, not the
  whole outgoing list, so revisiting a mode (e.g. Autodiscover) while its
  own previous pane was still fading out rendered two panes on top of each
  other instead of a clean crossfade - reproduced and verified via a
  widget test driving rapid mode switches, not by eyeballing it. Fix: a
  `connectModeSwitchGeneration` counter folded into the pane/title keys so
  every switch is unique regardless of mode reuse.
- **Dashboard** scene preview fixed-aspect fix (`2768c54a`): the preview
  sized itself via `IntrinsicHeight` around the fetched screenshot's own
  decoded dimensions, so opening the pane visibly grew from the "fetching"
  placeholder's arbitrary 150px up to the real image's natural size once
  it decoded. Two direct repro attempts (image swap mid-crossfade; stale
  cached image on re-open) showed a smooth monotonic climb, not a literal
  overshoot-then-correct - the fix (pin to `AspectRatio(16:9)`, matching
  the already-16:9 `ScenePreviewMock`) removes the resize regardless of
  the precise mechanism. Also null-guards the inner `Observer`'s
  `Image.memory` read against a same-frame race with the outer
  `_imageAvailable` gate.
- **Pro** release-build test unlock (`c7eb2979`): store products aren't
  purchasable yet (ASC review pending), so there was no way to exercise
  Pro-gated paths on a release/TestFlight build. Extended the existing
  `kDebugMode`-only paywall long-press override to also work when compiled
  with `--dart-define=PRO_RELEASE_TEST_UNLOCK=true`
  (`kProReleaseTestUnlock` in `pro_ids.dart`) - defaults false, ordinary
  release builds unaffected.
- **Pro** benefit copy rewrite (`0967b065`): the 4 benefit cards predated
  the native chat gap-audit wave and never mentioned Kick chat, multi-chat,
  the wave-3 mod tooling, emotes/badges, or search/highlight/mute. Now 6
  cards (platform card consolidated to cover Twitch+Kick+YouTube, plus
  Multi-Chat, Full Moderation Toolkit, Emotes & Badges, Smarter Chat,
  What's Next); the tablet grid builds rows from the list length instead
  of 4 hardcoded indices; the in-chat locked-pane upsell skips the
  (redundant, given its own headline) platform card.
- **Style** em dash sweep (`ddb96d4e`): every string literal in `lib/`
  that reaches the user (UI text, chat notices, dialog copy, in-app Logs
  viewer messages) had its em dash replaced with a regular hyphen; doc/
  line comments and generated files are untouched. Updated the chat tests
  asserting the exact (now-changed) marker/notice strings.

Full gate at wrap-up: `dart analyze lib/ test/` 0 errors (388 pre-existing
baseline infos across the whole project); `flutter test test/chat/
test/websocket/ test/persistence/` 1000/1004 - only the 4 known
pre-existing `mod_action_sheet_test.dart` hit-test-offset flakes (already
documented in the entry below, confirmed via stash/standalone re-run to
predate and be unrelated to this batch).

## 2026-09-23 — Native chat gap audit: Twitch-parity + general enhancements (17 commits)

User asked for an audit of Twitch's native chat (the most advanced engine)
against Kick/YouTube, plus general cross-engine enhancements — approved
whole-report ("everything", tier S) via `AskQuestion`. Shipped in priority
order, each unit gated (format/analyze/test) and committed on its own:

- **YouTube** live viewer count in the chat header — free field
  (`liveStreamingDetails.concurrentViewers`) on the same `videos.list` call
  already made for `activeLiveChatId`, zero extra quota (`3febe6de`).
- **General** new-message count on the pause/scroll chip, all 3 engines
  (`fae9146a`).
- **Kick** read-only chat-mode banner (slow/followers/subs/emote-only —
  Kick has no write API for these, informational only), sub/gift-sub/host
  notification rows (`KickChatroomEventKind` — these were previously
  dropped as `unknown`), a defensive fix for the live `ChatroomUpdatedEvent`
  nested `{enabled: bool}` shape, options-sheet Event-messages page, 7TV
  third-party emotes, options-sheet Emotes page, a channel emote picker
  (discovered live that the per-channel endpoint bundles Kick's Global +
  Emojis sets too — `docs/kick-chat-audit.md`'s "no verified global-emote
  endpoint" claim was stale, corrected in `04a3566e`), a Badges master
  toggle (per-category `badge_type` values unverified, so one toggle not
  Twitch's per-category set), and LIVE/viewer preview on unselected
  channels in the multi-chat dropdown (`42436442`…`5264e8f7`).
- **General** self-mention/keyword row highlighting (`ChatHighlightSelfMention`
  + `ChatHighlightKeywords`, shared matcher) and a client-side mute-word
  filter, both across all 3 engines (`10c05bad`, `6900f62f`).
- **General** chat search/filter over each engine's buffered history
  (`ChatSearchSheet`, `9a0258e9`) — fixed a MobX "no observables detected"
  warning by reading a cheap observable unconditionally before the
  `Observer` builder's early-return branch (precedent: `AddChatSheet`).
- **General** "Copy message" long-press action, generalizing Twitch's
  lightweight non-mod `MessageActionSheet` (nullable `onReply`, always-on
  Copy) so fully read-only viewers — previously with zero long-press
  affordance at all — get a Copy-only sheet instead of nothing (`5a379e7d`).
- **General** screen-reader semantics on all 3 message row widgets — each
  row collapses into one `Semantics(container: true, excludeSemantics:
  true, label: ...)` node built from raw model fields (not the rendered
  span tree, since the author name flips between a plain `TextSpan` and a
  `WidgetSpan`-wrapped `Pressable`), with `onTap`/`onLongPress` as the two
  surviving explicit actions (`22085b0f`).

New Flutter testing gotcha found along the way: `tester.ensureSemantics()`'s
`SemanticsHandle` must be `.dispose()`d as the literal last statement in
the test body, not via `addTearDown` — Flutter's own end-of-test handle
check runs before the `test` package's `addTearDown` queue, so an
`addTearDown`-registered dispose is always reported as "still active".

Full gate at wrap-up: `flutter analyze` clean (0 errors, only pre-existing
`tool/*` info-lints and a handful of pre-existing warnings unrelated to
this diff); `test/chat/ test/websocket/ test/persistence/` — only the 4
known pre-existing hit-test-offset flakes in `mod_action_sheet_test.dart`
plus one instance of the known pre-existing `state_ordering_test.dart`
timing flake (both confirmed via stash/standalone re-run to predate and be
unrelated to this wave).

Explicitly out of scope (flagged, not built): on-disk scrollback
persistence across app restarts — touches persistence, which AGENTS.md
calls out as needing its own careful pass.

## 2026-09-23 — Kick token exchange proxy

Kick requires a client secret and will not accept a public PKCE client
(probed: omitting the secret is HTTP 400, a wrong secret is 401, including
for client id `01M356MAT9Z4YB9HBESV9ZQN6S`). The phone now posts the code
and PKCE verifier to `https://kick-auth.kounex.com/oauth/token`. Kick's
browser redirect is `https://kick-auth.kounex.com/oauth/callback`: the host
exchanges it and the app polls with a token that never appears in that URL,
so the user does not paste the address bar. The secret stays in
`/etc/kick-auth.env` on the exchange host. `tool/kick_auth_proxy/` is the
localhost-only forwarder.

## 2026-09-23 — Kick sign-in can use an app-owned OAuth client

Pro users should not register their own Kick developer app. The client id
and secret compile in from gitignored `docs/private/kick_oauth.json`
(`KICK_OAUTH_CLIENT_ID` / `KICK_OAUTH_CLIENT_SECRET`). A build without
that file keeps the bring-your-own setup sheet. The browser paste step
stays: Kick has no device flow.

## 2026-09-23 — Kick native read: don't spoof a browser User-Agent

`GET kick.com/api/v2/channels/{slug}` from dart:io with a Safari/Chrome
User-Agent is rejected by Cloudflare ("Request blocked by security policy")
even on a home network — the same call with a plain `OBSBlade` agent
returns 200. The native pane was showing "Could not resolve the Kick
channel" for slugs the WebView opened fine. Reads now send `OBSBlade`.

## 2026-09-23 — Native Kick chat write/mod (W3)

Follows the read engine (`bc29c40f`). Optional sign-in is manual-paste
PKCE (Kick has no device flow; BYO client id/secret in the Kick setup
sheet). Tokens live in a new `KickAuth` Hive box (`TypeIDs.KickAuth` =
16). Send, reply, delete, timeout, and ban go through `api.kick.com`;
refresh rotates both tokens (single-flight). The mod long-press is
offered to any signed-in user — a non-mod's action 403s into a snackbar.
Unban is a store method only (no row). Widget tests that persist a
session use `tester.runAsync` so the Hive write doesn't hang the
fake-async zone.

## 2026-09-22 — WebView chat URL hardening (Twitch darkpopout, YouTube popout form)

Audit of the legacy WebView chat path (verdict + probes in
`chat-webview-audit.md`): it still works today (live-probed, EU IP), but the
YouTube URL rode the bare embed form without `embed_domain` — Google's docs
require one and call mobile-web embedding unsupported, so an enforcement flip
would break every user at once. User-ratified fixes:

- **YouTube** WebView URL → YouTube's own popout form
  `live_chat?is_popout=1&v={id}&embed_domain=localhost` (chat-only chrome;
  `embed_domain` present but unverifiable without a parent frame).
- **Twitch** popout URL gains `?darkpopout` — the bare popout rendered as a
  white card inside the dark app.
- **Per-video YouTube entries stay** (ratified): `@handle/live` auto-resolution
  probed and rejected — mobile UAs don't resolve, EU consent redirects break
  the chain without cookies; reliable resolution = native engine's API-key
  territory. Dialog copy now says any watch/live/share/pop-out link works.
- **Consent-wall detection**: `onUrlChange` watches for bounces onto
  `consent.youtube.com` / `accounts.google.com` (GDPR regions, bot
  heuristics — per-IP/session, not per-country) and floats a hint pill over
  the chat ("tap through it below") instead of looking broken; the wall page
  stays fully interactive and WebView cookies persist (verified: nothing in
  the app clears them), so it's a one-time tap. Detection is AppLog'd for
  support traces.

## 2026-09-22 — `4.0-liquid-glass` merged into `master` (branch closed)

User dogfood-approved the 4.0 UI rework ("happy with the ui rework") →
fast-forward merge `23070815..df1437d9` (**211 commits**, 474 files,
+34k/−18.5k), branch deleted locally/remotely/on the workstation clone —
all clones now track `master`. Pre-merge gate: full suite + analyze; only
failure was the documented pre-existing `state_ordering_test.dart` flake
(passes on re-run, passes on the workstation clone). Dogfood-fix batches
that landed between the polish wave and the merge:

- **Settings/home/dashboard** (`f3dbc40f`…`892159a8`): "Command Failure
  Alerts" shortened to "Failure Alerts" (ellipsis on phones — standing
  rule: settings labels stay short); saved-connection card header
  realigned on one line via the OverflowBox idiom (44pt hit target kept
  invisible, row not inflated); connect-mode switcher (autodiscover /
  scan / manual) is a clean crossfade now — translate animation removed
  per user direction; scene-tile selection ring animates with the fill
  (`boxAnimation`) instead of snapping off instantly.
- **Chat bar YouTube side** (`07a81c4a`): "Set up YouTube" pill uses
  AutoSizeText mirroring the Connect pill (was wrapping to two lines);
  ChatType dropdown overflow fixed — label is Flexible + ellipsizes, the
  superscript beta marker pinned to 10pt (was inheriting body size),
  dead trailing spacer removed (was a 6px paint overflow).
- **Chat header alignment** (`df1437d9`): the username bar stacked three
  horizontal insets (page `md` + `usernameRowPadding` `xs` + the bar's
  own `sm`) over the chat window's single page margin — controls sat
  visibly inboard of the chat card. Bar is inset-agnostic now (hosts own
  the margin), `usernameRowPadding` removed with both call sites;
  streaming-mode floating header keeps uniform panel padding (was
  doubled horizontally).

## 2026-09-22 — Custom theme cleanup on `4.0-liquid-glass`

Theme-system audit against the now-stable token layer (full map: model
fields, presets, editor knobs, wiring) + user-ratified direction (rebuild
the preset lineup, merge the bar knobs, rename labels to the token grammar,
status colors stay fixed). 3 commits:

- **Preset lineup retuned** (`built_in_themes.dart`): Bright Star's accent
  was a 7-char typo (`34bafff` → decoded to a wrong, 95%-alpha sky since it
  shipped) — now `0284c7`; Red Underdog was semantically inverted under the
  two-group grammar (brand blue, controls red) — now brand red `cc0000` +
  blue controls `0a84ff` (YouTube's actual grammar); Pure Indigo gets a
  differentiated readable control violet `a78bfa` (was accent=highlight);
  Snowstorm's accent deepened `7391d1`→`4a6fd1` for filled-CTA contrast;
  highlight pins the correct variant per brightness (`0a84ff` dark /
  `007aff` light — the token layer assumes the dark variant on dark
  themes). UUIDs/createdMS pinned, so active selections survive.
- **Editor** (`add_edit_theme.dart` + `theme_colors_row.dart`): AppBar +
  TabBar merged into one **Navigation Bars** knob (writes both Hive fields;
  presets now ship equal bar values); labels renamed — App Background,
  Cards & Sheets, Navigation Bars, Brand Accent, Controls & Links; "kinda
  the primary color" legacy copy gone; color-dot strip matches the new
  slots/order.
- **Wiring fixes** (`app.dart`): Material slots' highlight fallback is now
  the dark-variant `#0A84FF` the token layer assumes — the default dark
  theme no longer ships two blues (slots baked `#007AFF` from
  `CupertinoColors.systemBlue` while `highlightText` derived from
  `#0A84FF`; the Cupertino override keeps the dynamic color); `surface`
  unifies on the card wash for light themes too (was hardcoded white);
  `hightlightColor` typo renamed; dead `StylingHelper.primary_color`
  removed. `CustomTheme.basic()` seeds new themes with `0a84ff`; dead Hive
  fields (`starred`, `textColorHex`, write-only `dateUpdatedMS`) documented
  as reserved — never reused (field-number stability).

Gates: analyze at baseline, settings + persistence + design suites green.
Known leftovers: the color picker's `useAlpha`/`editableColorValues` paths
are unreachable (no caller enables them) — candidate for removal; user
themes saved with divergent appBar/tabBar values collapse to one value on
next edit (intended merge behavior).
