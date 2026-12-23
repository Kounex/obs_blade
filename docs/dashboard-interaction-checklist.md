# Dashboard interaction checklist

Walk this before reporting OBS-facing work (new or a change, `feature-work`
skill) as done. Every row is a place where a change has broken something
before, or would have - the point is to check interactions, not just the feature on its own. Add a row
whenever a review finds a new kind of interaction.

For each row: what does the user see, what does a tap do, and is that
still right with the new feature? Answer from the code (and a widget
shot, `tool/widget_shots/`), not from memory.

## Journeys (who goes through this)

Write the 3-6 real user setups for the feature first (research how people
actually use it - plugins, platforms, guides), then walk each through the
surfaces below. Example from the canvas work:

- no extra canvas / OBS too old - nothing may change
- Aitum Vertical + separate TikTok stream
- Twitch Dual Format (vertical canvas sent with the main stream)
- landscape or 4:5 "vertical" canvas
- the plugin missing or broken (fresh-install bug)

Example from the source-color work (scene item rows tinted like OBS 32's
Sources dock):

- OBS < 32 / obs-websocket < 5.6 (no `GetSceneItemPrivateSettings`) -
  rows stay untinted, nothing else changes
- the 8 presets (white / dark grey included) and custom colors
  (translucent and opaque) on phone + tablet
- tinted group rows and tinted, indented children (they look their color
  up under the group's source name)
- a color assigned / cleared in OBS while connected - no event, so it
  shows only with the next item list read
- tinted rows in the visibility edit mode: slide actions and the
  lock / hidden states must still read
- a scene switch in flight (tap a scene tile, or pick a studio preview
  scene): the old rows stay until the new list lands and must keep their
  own scene - no tint from the next scene's item with the same id, and
  their eye / lock still act on the row's own source
  (`sceneItemsSceneName`, not the active scene)

Example from the stream key work (Aitum Vertical's stream output, write-only):

- one TikTok output, a new key (sometimes a new server) before each stream -
  a server changed on the PC in between must survive a key-only update
- several outputs, with Aitum Multistream (names) and without (numbers) -
  the wrong one overwrites another platform's key for good. No answer about
  the names isn't "no Multistream"
- away from the PC over remote access: a refused key must show in the app,
  nobody sees OBS
- already streaming, or one of several outputs failing while another runs
- server and key pasted the wrong way round
- Twitch Dual Format on the same canvas (the key is the separate stream's)

Example from the main stream destination (`StreamDestinationSheet`):

- a new key for the same service - the common case, no extra question
- another service or server - needs its own key, a confirmation that names
  the OBS profile and old -> new; the old key can't be brought back. Same
  for a custom server without a key: its address and login are lost, too
- an account connected in OBS, WHIP / SRT, live - says why, no fields
- the profile switched or the PC reconnected while the sheet is open:
  nothing typed for the old setup may reach the new one
- viewing another canvas: the sheet says it's the main stream

Phone in landscape (notch): the page's side insets are used up once - a
scrollbar or row inside a card, row or sheet must not add them again
(`MediaQuery.removePadding`, as in `CustomSliverList` /
`NestedScrollManager`). Nothing to read or tap under the notch, on either
side - streaming mode has no page insets and adds its own.

Row toggles: `onSurface` when on, `disabledColor` when off. The eye
stays the Material `visibility` / `visibility_off` glyph (user preference,
2026-10-11 - an iOS eye was tried and reverted); lock and audio mute are
iOS glyphs (lock_fill / lock_open, speaker_2_fill / speaker_slash). The
Edit Visibility slide pane is a 28 pt status pill (LIVE / REC grammar)
with Pressable feedback, no Material ink splash - check it on a 320 pt
phone (content scales, no clipping), on tablet (pinned left, not floating
mid-pane) and on the tall audio rows.

## Surfaces that depend on "the current scene / canvas / output"

| Surface | Check |
|---|---|
| Scene buttons | tap meaning (live switch / preview / view only), tally colors, studio mode PGM/PVW |
| Edit Scene Visibility | taps hide instead of acting; hidden state keyed correctly (scene names repeat across canvases) |
| Scene items + groups | toggles reach the right scene (group children live in the group's scene); hidden items; events patch the right row - a group child's events name the group, and its id can repeat a top-level id (visibility **and** lock confirm through the event) |
| Audio mixer | inputs are global - must not follow a canvas / scene by accident |
| Scene preview + fullscreen | follows what the scene buttons show; aspect ratio; scene changes play the OBS transition only with a transition context (no animation on reconnect / collection switch / canvas switch); goes on after a collection switch |
| Scene preview in Studio Mode (controls exposed, main canvas) | preview and program next to each other: transitions play in the program picture only, the preview cuts; each name belongs to the picture shown; one screenshot in flight for both; a cancelled T-bar brings the program picture back; same scene in both says that edits may not be live |
| Optimistic app switches | an app tap counts as a newer event than every read already in flight - a quick second tap must not snap back to the first scene |
| Studio mode | transition / preview controls act on the main canvas only |
| App bar actions | screenshot source, stream / record / replay / virtual cam entries |
| Status pills (LIVE / REC / extra canvas) | only what's really on air; neutral while reconnecting |
| Exposed controls | main output only - nothing new may read as theirs; open / closed is remembered |
| Stream destination (menu, exposed Stream box, start dialog) | main stream only; no event, so re-read when shown, every 10 s while its row is visible, after a profile switch and a reconnect; the key never leaves the parser |
| Streaming mode | fixed layout, main canvas; app bar still shows status |
| Media hub | "in program" markers |
| Dashboard customisation | toggles hide the feature cleanly; no way to get stuck |

## State changes the feature must survive

| Change | Check |
|---|---|
| Reconnect | listeners re-attached to the new socket, state re-read (see `docs/obs-protocol-gotchas.md` § General) |
| Profile switch | per-profile settings re-read (video, stream service, record dir) |
| Scene collection switch | scenes / canvases / items re-read |
| Something changed in OBS with no event | periodic re-read where it matters (canvas size, profile settings) |
| A write OBS / a plugin can't confirm or read back | say "sent", not "saved"; surface the later event that shows it failed; never prefill a value as if it were OBS' (2026-12-22: Aitum stream key) |
| Plugin installed / removed / not answering | feature degrades with an explanation, never dead buttons |
| Newer / older OBS behind the same request | OBS can change what a request *does* without changing the protocol (OBS 33: audio monitoring is on / off only) - check the behavior per OBS major against libobs, gate on `DashboardStore.obsVersion`, keep the old behavior for older OBS |
| Leaving / re-entering the dashboard | store lifetime, timers stopped |

## Form factors + presentation

| Check | |
|---|---|
| Phone 390 pt and narrow 320 pt | no overflow (shot it) |
| Tablet / Force Tablet Mode | layout still makes sense side by side |
| Whole page | `tool/widget_shots/dashboard_layout_shots_test.dart` renders the page per device and set of optional widgets, with the fold marked - cards share the column's edges (no own side margins or width caps), paired rows from 1000 pt (2026-12-22) |
| Dialogs | through `ConfirmationDialog` / `InfoDialog` / `InputDialog` / `BaseAdaptiveDialog`: text only (no icon), body widgets `stretch` and don't align their text, Cancel is never red; shots in both looks: `dialogs_shots_test.dart` (2026-12-22: 1100 pt wide on Android tablets, overflow with the keyboard up) |
| Copy | names the thing the user knows (canvas name, platform), no internal jargon; never contradicts itself (status vs button) |
| Color grammar | live green = on air only, red = recording / program, amber = paused |
| Accessibility | one semantics node per control with a state + hint |
| Page transitions | every routed view paints its own background (`Scaffold`, or `ColoredBox` in the scaffold color) - the Cupertino page slide shows the previous route through a transparent page; look at the push mid-slide (2026-11-08: Home -> Dashboard after `CupertinoScaffold` went) |
| Hit areas | every control takes taps on its whole 44 pt area - an overlapping sibling painted later (Stack order, content padding) steals them; test a tap off-center, not just `tester.tap` (2026-11-08: sheet close button) |
| Floating surfaces | a new bar / sheet / toast / pill goes through `GlassBar` or `appGlassOf(context)` (`blurs`, `surface(color)`) so Settings -> Bars & Sheets (Glass / Clear / Solid) reaches it - no own `BackdropFilter`; a framework bar inside a `GlassBar` must not blur on its own (`CupertinoTabBar` does whenever its background isn't opaque - use `GlassCupertinoTabBar`) (2026-11-13: tab bar blurred twice, #106) |
| Sheets in their frame | shot a sheet inside the real sheet (`ShotsHarness.inSheet`: handle, 640 pt cap, glass by default), not its content alone - the chrome around it is part of the layout (2026-11-08: PRO flag) |
| Sheets (every one) | opened with `ModalHandler.showBaseBottomSheet`, built on `BaseSheetScaffold` (handle + pinned title, only the body scrolls); no close / Done / Cancel button (tap outside or drag closes - a result-returning sheet treats `null` as cancel); no own bottom safe area / keyboard inset (the helper adds both); a centered card at most 640 pt on tablets; a picker wheel or reorder list inside still works (2026-11-08: one sheet app-wide); **nothing stateful is created in the sheet's builder** - it re-runs whenever a drag starts / ends, so a store made there is a fresh, empty one each time (2026-11-09: Remote access stuck on "Checking" after a drag); drag the sheet a little and let go - the state must survive |
| Network type | connectivity_plus on iOS answers "none" right after the last listener left (the dashboard's) - read it through `settledConnectivity()`, never treat an unclear answer as "mobile data" (2026-11-08: relay at home) |
| Toasts | place `DashboardToasts` with a bounded width and test a long message in that placement, on 320 pt - in a plain `Center` it looked fine while the dashboard cut it off on both sides (2026-12-22). A status overlay or an open sheet covers it: no success overlay over something that can still fail, errors of a sheet's own action inside the sheet |
| Theme accent | `accentText` is red in some themes - a status color for "through the relay" etc. uses `highlightText` (2026-11-08) |
