# OBS protocol gotchas

Facts about obs-websocket, OBS and plugins that are **not obvious from the
protocol docs** and cost a debugging round each. Read before building an
OBS-facing feature; add every new one you find (with the source location
that proves it).

The rule behind this file: **the docs say what a request is for, the
source says what it does.** Before relying on a request or event, read its
handler - `obsproject/obs-websocket` `src/requesthandler/`, `src/eventhandler/`,
`src/utils/`; OBS frontend code in `obsproject/obs-studio` `frontend/`.
A shallow clone into the scratchpad is enough (`git clone --depth 1`, or
`--filter=blob:none --sparse` + `sparse-checkout set <dirs>` for
obs-studio). Test fakes (`test/websocket/support/fake_obs_peer.dart`) must
behave like that source, not like our assumptions - note the source
location in a comment where the fake models a non-obvious behavior.

## Canvases (OBS 32.1+, obs-websocket 5.7)

- **Lookups by name are canvas-scoped.** `Request::AcquireSource` resolves
  `sceneName` / `sourceName` inside the canvas given by `canvasUuid`, the
  main canvas when absent (`src/requesthandler/rpc/Request.cpp`). A scene
  or group of another canvas addressed by name *without* `canvasUuid`
  fails - or silently hits a same-named main one. Prefer UUIDs; when only
  a name exists (groups), send `canvasUuid` along.
- **Names repeat across canvases.** Scene, group and source names are only
  unique within a canvas. Key app state by UUID (`sceneUuid`,
  `sourceUuid`, `canvasUuid`); events carry UUIDs (`sceneUuid` on scene
  item events) - match on them.
- **No event for a canvas' resolution change.** Only `CanvasCreated` /
  `CanvasRemoved` / `CanvasNameChanged` exist. A plugin can change a
  canvas' size at runtime (Aitum's dock) - re-read `GetCanvasList`
  periodically while it matters, and on any hint (an Aitum event with a
  different `width` / `height`).
- **`GetCanvasList` includes plugin-internal canvases.** Filter
  `canvasFlags.EPHEMERAL` (OBS' own settings do the same).
- **Core has no live scene for non-main canvases** ("Canvases do not have
  any concept of a program or preview scene"). Live switching only exists
  through a plugin's vendor requests (Aitum Vertical).
- **Scene created / removed events are main-canvas only;** enable / lock
  item events fire for every canvas.
- **OBS has no UI to create canvases** (checked 2026-10-01) - plugins do
  (`obs_frontend_add_canvas`). In practice: Aitum Vertical only.

## Enhanced Broadcasting / Twitch Dual Format

- The main stream can send **one** extra canvas: profile `Stream1` /
  `EnableMultitrackVideo` + `MultitrackExtraCanvas` (canvas UUID) - read
  via `GetProfileParameter` (values are strings: `"true"`).
- OBS only builds the multitrack output when the service offers it
  (`multitrack_video_configuration_url` in the service settings, e.g.
  Twitch) or for `rtmp_custom` (`frontend/utility/BasicOutputHandler.cpp`).
- Settings changes send **no event** - re-read on profile switch and
  stream start.

## Stream targets (verified from source 2026-11-12: OBS 33.0.1, obs-websocket master, Aitum Multistream 1.0.9, obs-multi-rtmp 0.7.4.5; the stream service part probed live 2026-12-22 on OBS 33.0.3 / obs-websocket 5.7.6)

- **OBS has one stream service per profile** (`service.json` next to
  `basic.ini`, `frontend/widgets/OBSBasic_Service.cpp`). There is no list
  of targets and no native multi-destination streaming; Enhanced
  Broadcasting is several tracks to the same service.
- `GetStreamServiceSettings` answers the **current** profile's service
  only: `rtmp_common` (`service` preset name, `server`, `key`),
  `rtmp_custom` (`server`, `key`, `use_auth`, `username`, `password`) or
  `whip_custom` (`server`, `bearer_token`). Key and password come in clear
  text. No account name in it. Presets exist for Twitch, YouTube,
  Facebook, Restream.io, Trovo - **not** TikTok or Kick (custom servers).
- The linked account's name is in the profile config:
  `GetProfileParameter` `Auth` / `Type` (`Twitch`, `YouTube - RTMP`,
  ...), `Twitch` / `Name`, `YouTube` / `ChannelName`
  (`frontend/oauth/TwitchAuth.cpp`, `YoutubeAuth.cpp`). The same sections
  hold `Token` / `RefreshToken` - never read those.
- `SetStreamServiceSettings` is refused while the main stream is active,
  merges into the current service when the type is the same (else creates
  a new one) and **saves it into the profile** - it replaces what the user
  set up in OBS. It does not touch the linked account (`auth`).
- **A linked account wins over any key:** at every start
  `auth->OnStreamConfig()` (`SimpleOutput.cpp` / `AdvancedOutput.cpp`
  `SetupStreaming`) writes the account's own key into whatever service is
  set. A key sent from the app is lost, and the account's key would go to
  a server set from the app. Check `Auth` / `Type` first; obs-websocket
  can't disconnect the account.
- **Merging leaves things behind:** Twitch -> YouTube within `rtmp_common`
  keeps Twitch's `multitrack_video_configuration_url`; a new server within
  `rtmp_custom` keeps the old login. An empty string doesn't clear a field
  (`obs_data_has_user_value` still sees one). For a clean start go through
  the other service type first, both requests in one batch with
  `haltOnFailure` - that creates a new service
  (`obsStreamServiceUpdate`).
- `streamServiceSettings: {}` is refused (403 `RequestFieldEmpty`) - put
  a field in it.
- **Enhanced Broadcasting and a service switch:** OBS' own dialog turns
  `EnableMultitrackVideo` off when the new service can't do it, the request
  doesn't - the next start then stops at an error box on the PC.
- No event when the service changes. `CreateProfile` / `SetCurrentProfile`
  are answered **before** OBS is in the other profile - poll
  `GetProfileList`.
- Probe: `tool/obs_local/stream_service_probe.dart` (temporary profile,
  made-up keys). Not probed: going live after a switch.
- **YouTube-linked OBS:** `StartStream` is acked with success (the start
  is only queued, `obs_frontend_streaming_start`), but without a prepared
  broadcast OBS opens a modal "No Broadcast Configured" box on the desktop
  and nothing starts (`OBSBasic::StartStreaming`). OBS' broadcast picker
  ("Manage Broadcast": create new / select existing, auto-start,
  auto-stop) is not reachable through obs-websocket. Picking one writes
  `key`, `broadcast_id`, `stream_id` into the service settings and sets
  `broadcastReady` / `autoStartBroadcast` **in memory only**
  (`OBSBasic::YouTubeActionDialogOk`) - writing the same fields with
  `SetStreamServiceSettings` does not make a linked OBS start.
- **Other outputs:** `GetOutputList` lists every libobs output with
  `outputActive`; `GetOutputStatus` by name gives duration, bytes,
  congestion, reconnecting. Only the main stream / record / replay /
  virtual cam have state events - poll plugin outputs.
- **Aitum Multistream** (vendor `aitum-multistream`, `multistream.cpp`):
  `get_outputs` -> `outputs: [{name, vertical}]` (the user's label, no
  server, no active state; config is per profile), `start_output` /
  `stop_output` `{name}`, vendor events `output_started` /
  `output_stopped` with the **libobs** name `aitum_multi_output_<name>`.
  The output only exists while running. `start_output` clicks the dock
  button queued and answers `success: true` when the name exists - not
  when it started. An output on the main encoder (the default) started
  while the main stream is off opens a modal box in OBS.
- **obs-multi-rtmp** has no vendor requests. Frontend hotkeys
  `obs-multi-rtmp.start_all` / `.stop_all` / `.start.<target id>` /
  `.stop.<target id>` (ids, `GetHotkeyList` has no labels). All its
  outputs are named `multi-output`, so only a count of active ones can be
  read, no per-target status.
- OBS disables its profile menu while an output is active
  (`OBSBasic::OnActivate`); obs-websocket's `SetCurrentProfile` triggers
  the menu action without checking - unverified what happens live, don't
  send it while anything is on air.

## Aitum Vertical (vendor `aitum-vertical-canvas`)

- Source: `Aitum/obs-vertical-canvas`, `vertical-canvas.cpp`
  (`vendor_request_*`, `SendVendorEvent`).
- Requests pick their canvas by `width` / `height` (0 = any) - stale
  dimensions make them miss. `switch_scene` ignores the size (switches
  every dock).
- Every handler answers `success: true|false` - treat anything else as
  failure. A missing vendor is an OBS rejection of `CallVendorRequest`.
- **Known bug:** on a fresh install without a stored canvas the vendor
  isn't registered until OBS restarts.
- `status` reports streaming / recording / backtrack / virtual camera -
  **not** a recording pause, and there are no pause events. A refused
  pause / resume while recording means it already is that way.
- **`update_stream_key` / `update_stream_server`** (`{stream_key |
  stream_server, index, width, height}`, since 1.3.0; checked in 1.6.9)
  overwrite one stream output's value. Until 2026-12-22 this file called
  them unusable - they work, with limits:
  - Used from the **next** start on (`StartStream` / `StartStreamOutput`
    build the service from them), a running stream keeps its own. Written
    to the plugin's `config.json` with its other settings, on OBS exit or
    when its settings dialog closes - not right away.
  - `index` counts all of its outputs, disabled ones included, from 0.
    **The vendor can't list them** and answers `success: true` for an index
    that doesn't exist. No read of the current values either, so a wrong
    index silently destroys another platform's key. An empty value is
    refused. The service type (RTMP / WHIP) stays what it was created as.
  - The handlers only queue the change to the UI thread
    (`QMetaObject::invokeMethod`), like `start_streaming`: applied in the
    order they were *handled*. obs-websocket handles requests on a thread
    pool, so wait for each answer before sending the next.
  - Aitum Multistream's `get_outputs` (`vertical: true` entries) names them
    in `index` order. It only knows them once Aitum Vertical is up - an
    empty list isn't "no outputs". It edits the same values
    (`aitum_vertical_get_stream_settings` / `_set_stream_settings`), no
    second copy that could win.
- **`streaming_stopped` carries `code`** (libobs `OBS_OUTPUT_*`, 0 = normal)
  + `last_error` - the only place a wrong or used up key shows: -3 refused,
  -2 connection dropped (servers do either). It comes once per output and
  doesn't say which; OBS clears the output's active flag only *after* the
  signal, so a `status` read right on the event can still say streaming.
- **A start can fail without any event.** `start_streaming` answers
  `success: true` once queued; no enabled output (`StartStream` returns), an
  output without a server (`rtmp_custom_can_try_to_connect`) or an encoder
  that doesn't initialize only show a box on the PC. Check `status` a while
  later.
- `start_streaming` starts **every enabled** output. One of them alone:
  Multistream's `start_output` by name.
- **It can follow the main stream:** "Start and stop streaming when main OBS
  starts and stops streaming" (`streaming_match_main`, off by default) starts
  every enabled output once the main stream is up and stops them with it. No
  request reports the setting - the start / stop dialog can only say "may".
- **An output's `index` isn't stable:** `LoadStreamOutputs` matches by name,
  so renaming or removing one in Multistream re-orders the rest. Remember
  outputs by name.
- **Unverified:** a server that accepts a used up key and then drops the
  connection. OBS treats that as a disconnect and retries (no
  `streaming_stopped`, `status` keeps saying streaming) - whether TikTok
  does that needs a try with an old key.
- Its canvas is always named `Aitum Vertical`, whatever the resolution
  (portrait, 4:5, landscape up to 4K) - never assume "vertical" from the
  name.

## Scene transitions (verified OBS 32.2.2 / obs-websocket 5.7.4, 2026-10-06)

Details + probe output: `superpowers/specs/2026-10-06-preview-transitions-design.md`.

- **`CurrentProgramSceneChanged` fires at the END of an animated
  transition**, not its start: OBS emits `SCENE_CHANGED` from
  `TransitionStopped` on `transition_video_stop`
  (`frontend/widgets/OBSBasic_Transitions.cpp`). A 1000 ms swipe: Started
  +3 ms, VideoEnded + CurrentProgramSceneChanged +1016 ms, Ended +1032 ms.
  Only a forced switch emits it right away.
- **`GetCurrentProgramScene` at `SceneTransitionStarted` already returns
  the incoming scene** (`obs_frontend_get_current_scene`). The dashboard
  reads it there to follow switches made elsewhere at their start.
- `SceneTransition*` events carry only `transitionName` / `transitionUuid`
  - of the transition really running (per-scene overrides and quick
  transitions included; obs-websocket hooks every transition's signals).
- Transitions can't be created / removed over the websocket (no request;
  obs-websocket#1226), and `GetSourceScreenshot` rejects them (inputs and
  scenes only, `RequestHandler_Sources.cpp`) - a mid-transition frame
  can't be fetched. A stinger's video is a private source of the
  transition, never part of a scene screenshot.
- `GetCurrentSceneTransition.transitionSettings` leaves defaults out
  (`ObsDataToJson` without `includeDefault`); only the *current*
  transition's settings are readable. Settings changes send no event.
- **Studio mode shows a copy as program:** with "Duplicate Scene" on (the
  default, `SceneDuplicationMode`) the program is a private duplicate of the
  scene, and no request hands it out. A screenshot of the program scene is the
  *original*: moved / hidden items show there before they're live, when the
  same scene sits in preview. The sources themselves are shared (from source,
  2026-12-22).
- **Screenshots have a cost per request, not only per pixel:** each stops the
  renderer for a moment. Live on OBS 33 (1080p canvas, MacBook, 2026-12-22):
  ~45 full-width JPEGs a second = 2.6 ms per frame, ~215 half-width ones =
  4.6 ms and missed frames, 40 half-width ones = no difference to none. Hence
  `kStudioPairInterval`.
- **Studio mode T-bar**: a drag starts the transition (`SceneTransitionStarted`,
  and the program read already names the target), but a drag released
  near 0 cancels it - `OBSBasic::TBarReleased` only resets
  `programScene`, **no `CurrentProgramSceneChanged`**
  (`SceneTransitionEnded` does fire - live check). Never move program
  state early in studio mode.
- **The order of `SceneTransitionEnded` and `CurrentProgramSceneChanged`
  isn't fixed** in studio mode (live, OBS 33, 2026-12-22): a 300 ms fade has
  the program event 11 ms before, a cut 2 ms after. "Ended without a program
  event" is no sign of a cancel; a `GetCurrentProgramScene` at that moment
  was right each time.
- Turning studio mode on sends no `CurrentPreviewSceneChanged` - read
  `GetSceneList`.
- `GetSceneSceneTransitionOverride` answers `null` duration when the
  scene's override has none - OBS then uses **300 ms**
  (`GetOverrideTransitionDuration`).

## Source colors (OBS 32+, verified against obs-studio / obs-websocket master, 2026-10-06)

- The color from Sources dock -> right-click -> **Set Color** lives on the
  **scene item's private settings** (per placement, group children
  included): `color-preset` (int: 0 = none, 1 = custom, 2-9 = the 8
  built-in presets) and `color` (string, custom color in Qt `HexArgb`
  format `#AARRGGBB`, e.g. `#55FF0000`; may be empty / absent).
- Read them via `GetSceneItemPrivateSettings`: request `sceneName` +
  `sceneItemId`, response `sceneItemSettings` (arbitrary object). The
  request is intentionally undocumented but stable, shipped in
  obs-websocket **5.6.0** (`src/requesthandler/RequestHandler_SceneItems.cpp`).
  For **group children** `sceneName` must be the parent group's **source
  name** - the same rule the mutations follow. Gate on `availableRequests`:
  older OBS doesn't offer it.
- **No event fires when a color changes** - fetch alongside the scene-item
  list reads and cache. The cache is session- / collection-scoped: clear
  it on a new session and on a scene-collection switch (same-named scenes
  of the new collection carry their own colors).
- Presets render at **33% alpha**: 2 red (255,68,68), 3 yellow
  (255,255,68), 4 green (68,255,68), 5 cyan (68,255,255), 6 blue
  (68,68,255), 7 magenta (255,68,255), 8 dark grey (68,68,68), 9 white
  (255,255,255). Preset 1 + a valid `#AARRGGBB` maps directly onto a
  color (Qt HexArgb); preset 1 with an empty / missing `color` renders
  **untinted** (OBS builds an empty stylesheet), as do unknown / missing
  keys.
- Live check (2026-10-11, OBS 32.2.2 / obs-websocket 5.7.4): a preset
  item answers `{"color":"","color-preset":3}` - the empty `color` sits
  next to a preset too; a group answers `{"collapsed":false}`, an
  uncolored item `{}`. Read-only probes: `tool/obs_local/
  source_colors_probe.dart` (raw answers) and
  `source_colors_live_test.dart` (real DashboardStore vs OBS).

## Audio monitoring (OBS 33+, verified against obs-studio 33.0.1 / obs-websocket 5.7.6, 2026-11-06)

- OBS 33 replaced the monitor type with an on / off flag (obs-studio
  #13599, `obs_source_set_monitoring_enabled`). The obs-websocket
  requests / event didn't change: `SetInputAudioMonitorType` maps any
  type other than `OBS_MONITORING_TYPE_NONE` to **on**, and OBS stores and
  reports on as `OBS_MONITORING_TYPE_MONITOR_AND_OUTPUT` -
  `MONITOR_ONLY` is never reported back (`libobs/obs-source.c`).
- Setting a type with the same on / off state is a no-op: no
  `InputAudioMonitorTypeChanged` event (Monitor -> Both on OBS 33 does
  nothing).
- Monitoring no longer keeps a source off the stream - muting does that.
  Scene collections saved by older OBS load with `MONITOR_ONLY` as on
  (`libobs/obs.c`, `prev_ver < 33.0.0`).
- OBS 32.2.2 still treats `MONITOR_ONLY` as "monitor, not in the output"
  (`obs-audio.c`), so the three-way control stays for OBS < 33. The app
  gates on `DashboardStore.monitoringIsOnOff` (GetVersion `obsVersion`
  major >= 33).
- Also new in OBS 33: the WebSocket server doesn't start in Safe Mode
  (obs-websocket 5.7.6) - the app simply can't connect.

## Recording chapters (verified against obs-websocket / obs-studio master, 2026-11-30; not probed live)

- `CreateRecordChapter` (`?chapterName`) exists since obs-websocket
  **5.5.0** (OBS 30.2); older versions answer 204 `UnknownRequestType`
  and don't list it in `GetVersion`'s `availableRequests`
  (`src/requesthandler/RequestHandler_Record.cpp`).
- Not recording -> 501 `OutputNotRunning`. Recording **paused** -> 702
  `RequestProcessingFailed` ("Verify that the output being used supports
  chapter markers.") - the same answer as an unsupported format:
  `obs_frontend_recording_add_chapter` returns false while paused
  (`frontend/OBSStudioAPI.cpp`). Read `GetRecordStatus`
  (`outputPaused`) first to tell them apart.
- Only the hybrid muxer registers the `add_chapter` proc - **Hybrid MP4
  and Hybrid MOV** (`mp4_output` / `mov_output` share
  `mp4_output_create_internal`, `plugins/obs-outputs/mp4-output.c`); the
  doc comment's "only Hybrid MP4" predates the MOV flavor. Plain MP4 /
  MKV / FLV recordings -> 702.
- The first chapter also writes one at 0 ("Start", `mp4-mux.c`
  `mp4_mux_add_chapter`), and chapter packets are muxed "on final flush" -
  an OBS crash mid-recording likely loses them (inferred, not tested).
- Used by the dashboard's Chapter button and the chat stream info sheet's
  marker (`lib/utils/stream_info/obs_chapter_port.dart`, scoped requests
  so the dashboard doesn't double-report a failure).

## General

- Responses of scoped requests (`NetworkHelper.makeScopedRequest`) never
  reach `DashboardStore` - use them for anything that must not touch
  program state.
- `availableRequests` (GetVersion) is never cleared across reconnects -
  reactions that should re-fire per session must also track the session.
- obs-websocket v5 status fields differ from v4 (`outputActive`, not
  `isReplayBufferActive`; `imageCompressionQuality`, not
  `compressionQuality`) - check every DTO key against the generated
  `docs/generated/protocol.md`.
- Hotkeys (verified against obs-websocket master + obs-studio's
  `instant-replay.lua`, 2026-10-17): `GetHotkeyList` returns the names of
  **all** registered hotkeys, including frontend hotkeys of scripts
  (`obs_hotkey_register_frontend`, e.g. `instant_replay.trigger`).
  `TriggerHotkeyByName` without `contextName` fires the first hotkey of
  that name as a press + release on the routed callback - script
  callbacks that act on press only (`if not pressed then return`) run
  once. So script actions work through the existing Hotkeys sheet; the
  row title is only the part after the first dot (`trigger`), the full
  name is the subtitle.

## Platform event APIs (activity feed)

Not OBS, but the same kind of trap - verified 2026-10-02, details in
`superpowers/specs/2026-10-02-activity-feed-design.md`:

- Twitch EventSub: a second subscription with the same type + condition
  is a 409. The own channel's `channel.chat.notification` sub may only
  exist while ANOTHER channel is viewed - delete it before switching
  back. `channel.hype_train.*` v1 is deprecated (use v2), `channel.follow`
  is v2 with a moderator condition.
- Twitch `shared_chat_*` notices come from other channels of a shared
  chat - never count them as the own channel's subs / raids.
- Kick webhooks: one URL per app; app tokens can subscribe any channel
  (no user scope). The public key at `api.kick.com/public/v1/public-key`
  is NOT the one printed in KickDevDocs - fetch it. Failing deliveries
  for a day unsubscribes the app from that event.
- kounex.com runs Cloudflare Bot Fight Mode: anything a server must call
  (webhooks) can't live there - use obs-blade.com.
- Helix `streams` pages 20 by default (`first=100`), and its
  `started_at` is when the stream started - use it, not "when the app
  noticed".
- A grouped scene item's `SceneItemEnableStateChanged` /
  `SceneItemLockStateChanged` carry the **group's** name / uuid as
  `sceneName` / `sceneUuid` (a group is a scene; the event names the
  item's own `obs_scene_t`, `EventHandler_SceneItems.cpp`), and
  `SetSceneItemEnabled` / `SetSceneItemLocked` take the group as
  `sceneName` (`OBS_WEBSOCKET_SCENE_FILTER_SCENE_OR_GROUP`). Item ids are
  unique per scene only - a group child can share its id with a
  top-level item of the scene that holds the group.

## Plugin API and server config (verified against obs-websocket master, 2026-11-07)

- A plugin can call any request in-process: `obs_websocket_call_request`
  (`lib/obs-websocket-api.h`, since 2022-05) and receive events with
  `obs_websocket_register_event_callback` (commit `ee283c7`, first in
  obs-websocket **5.5.0**). Vendors must be registered from
  `obs_module_post_load`.
- Event callbacks don't count as a subscription: high-volume events
  (`InputVolumeMeters`, ...) only flow while a websocket client
  subscribed to them.
- The server settings, incl. the password, live in
  `<OBS config>/plugin_config/obs-websocket/config.json` (`src/Config.cpp`;
  older versions kept them in `global.ini`, migrated on first load).
- `GetSourceScreenshot` with **both** `imageWidth` and `imageHeight`
  renders exactly that size and stretches - the request's doc comment
  ("scale to inner, aspect ratio kept") is wrong, `TakeSourceScreenshot`
  only derives a missing side from the source's aspect. Send one side
  (the app does), or both already in the source's ratio. Measured on OBS
  32.2.2: 1179x493 scene, width+height 640 -> a 640x640 image.
- `--websocket_password` on OBS's command line forces auth and is never
  written to `config.json` (`Config.cpp`); a tool reading the file then
  has the wrong password.
- `BroadcastCustomEvent` reaches only clients identified at that moment
  with the General subscription; there is no delivery receipt.
- Remote relay design built on these: `docs/superpowers/specs/2026-11-07-remote-relay-design.md`.
