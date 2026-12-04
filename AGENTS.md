# OBS Blade

Flutter remote for OBS Studio via **OBS WebSocket v5**, for iOS and Android,
**phone and tablet / large screen both first-party**: great UI on both form
factors is a product requirement, not an afterthought. Repo `Kounex/obs_blade`
(**public**), active branch `master` (details under [Git](#git)).

## Start here — every session, no exceptions

Run this checklist before **any** other work — fresh session, resumed
session, and after a context compaction alike ("I'm just continuing the
TODO list" is exactly how this gets skipped; a continuation is still a
session start):

1. **`git fetch --all`** — diff your branch against its remote counterpart
   and skim recent log. This file and the handoff doc are only as current
   as whoever last updated them.
2. **Maintainer machine check:** if `docs/private/` exists in your
   checkout, read **[`docs/private/maintainer-workflow.md`](docs/private/maintainer-workflow.md)**
   (gitignored, maintainer machines only: machine topology, SDK locations,
   dogfood handoff rule, private-doc sync duties) and verify the private
   docs are in sync (checksum commands in that file).
   If `docs/private/` is absent, you're in an external contributor clone —
   skip this step entirely.
3. **Read [`docs/session-handoff.md`](docs/session-handoff.md)** — reset
   at every handoff, holds only current state + immediate next steps.
   Read it before trusting anything below to still be current.

## Rules

- **Docs hygiene (public repo):** no credentials, personal absolute paths,
  device IDs, or LAN/WAN addresses in tracked files. Write docs and tooling
  so any contributor's agent can follow them; mark maintainer-specific setup
  notes as such. **Non-public content** (business strategy, infra/security
  architecture) goes in `docs/private/`: gitignored, never committed. How it
  stays in sync across machines: `docs/session-handoff.md`'s hygiene section.
- **500k+ live users:** treat persistence and release paths carefully.
- **Layouts:** use `ResponsiveWidgetWrapper` when phone and tablet need a
  different composition (e.g. tabs vs side-by-side). Don't phone-optimize the
  dashboard in a way that regresses tablet. Details:
  [`docs/redesign/design-system.md`](docs/redesign/design-system.md) § Responsive layouts.
- **OBS control:** official WebSocket **v5** only, typed subset under
  `lib/types/` (see the architecture doc). `DashboardStore` is a large
  intentional monolith; don't split it unless asked.
- **Pro gate:** native chat engines sit behind the **Pro entitlement**
  (`ProStore.isPro`); WebView chat stays free forever. Mechanics:
  [`docs/revenuecat-setup.md`](docs/revenuecat-setup.md).
- **FOSS build** (GitHub APK + F-Droid, `master` with `kFoss` on): a new
  store-SDK import needs a stand-in in `tool/foss/overlay/`; a new Pro surface
  must hide when `isPro` is false; any `pubspec.yaml` / `pubspec.lock` change
  needs `tool/foss/prepare.sh lock` (commits `pubspec-foss.lock`, F-Droid
  enforces it). Details: [`docs/foss-build.md`](docs/foss-build.md).
- **No agent-side simulator verification** (user directive 2026-09-10,
  confirmed 2026-09-30): ship best-effort code + analyze/test gates; the user
  runs the simulator. Where a simulator check or screenshot would really help
  (e.g. a visual fix), ask the user first; never start one unasked.
- **Process (default: in-session):** size it to the change. By default
  implement directly in-session: no subagents or plan doc, TDD, gates once at
  the end. Only when the user flags risk (persistence/protocol/release paths)
  or the work is really multi-day: write a short prose plan, run it against
  `docs/superpowers/plan-defect-checklist.md` §0, get one independent review
  at the end, and append new ratified defect classes to the checklist at
  wave wrap-up.
- **Format:** the tree is `dart format`-clean on the SDK tall style (since
  2026-09-10); format changed files freely. The `tool/*` standalone packages
  are excluded.
- Keep this file short; deeper notes live in [`docs/`](docs/).

## Definition of done — feature work

Feature work - new **or** a change / fix to an existing feature - that
talks to OBS (requests, events, plugin vendor calls), to a chat platform
(chat, sign-ins, activity feed, TTS) or changes the dashboard / chat UI
goes through the **`feature-work` skill** (`.claude/skills/feature-work/`;
agents without skills: read it as a runbook), including its end review,
whatever the handoff's default. Not done before:

1. the request clarified with the user where it leaves room (states,
   platforms, scope, taste) - ask, don't assume;
2. real-world use researched (who uses it, which plugins / platforms /
   account setups);
3. facts checked against the **source** (obs-websocket / OBS / plugin
   source, the platform's API reference + a real answer), noted in
   [`docs/obs-protocol-gotchas.md`](docs/obs-protocol-gotchas.md) or the
   chat audits, and the test fakes behaving like that source - awkward
   cases first;
4. the journeys walked through the area checklist:
   [`docs/dashboard-interaction-checklist.md`](docs/dashboard-interaction-checklist.md)
   (OBS / dashboard), [`docs/chat-journey-checklist.md`](docs/chat-journey-checklist.md)
   (chat, sign-ins, activity);
5. every new UI state rendered and looked at (`tool/widget_shots/`);
6. a fresh-context review done and its findings handled;
7. a device check list handed over - store test builds only after the
   user's on-device OK.

**After building a feature, remind the user to run `/code-review high` in
a fresh session** - an independent pass without this session's
assumptions. Put the reminder at the end of the final report.

## Docs index

| Doc | Read when |
|---|---|
| `docs/session-handoff.md` | **Every session** (Start here): current state, next steps |
| `docs/obs-websocket-architecture.md` | How OBS WebSocket is modeled/used |
| `docs/obs-protocol-gotchas.md` | **Before any OBS-facing feature**: obs-websocket / OBS / plugin behavior the docs don't tell (canvas-scoped lookups, missing events, Aitum, Dual Format) |
| `docs/dashboard-interaction-checklist.md` | **Before reporting a feature done**: journeys × dashboard surfaces × state changes × form factors |
| `docs/chat-journey-checklist.md` | **Before reporting a chat feature done**: chat, sign-ins, activity journeys |
| `docs/canvases.md` | Canvases (OBS 32.1+): view-only switch, Aitum Vertical control, Twitch Dual Format |
| `docs/chat-engines.md` | Native chat, shipped state: Twitch engine, chat tab, shared all-engine mechanics, combined chat, add-chat sheets |
| `docs/youtube-native-chat-audit.md` | Native YouTube chat: API feasibility, quota reality, shipped state |
| `docs/kick-chat-audit.md` | Native Kick chat: API surface, OAuth/write path, shipped state |
| `docs/chat-tts.md` | Chat TTS (Pro): queue, voices, language detection |
| `docs/chat-webview-audit.md` | Twitch/YouTube/Owncast WebView chat strategy |
| `docs/chat-native-roadmap.md` | Native chat: unexploited Twitch API surface + build order (waves 1–3 shipped; wave-4 item selection open) |
| `docs/chatterino-comparison.md` | Chatterino feature comparison, adapt list + YouTube channel→live resolution |
| `docs/activity-feed-idea.md` | Activity feed (own-channel events): concept + design |
| `docs/revenuecat-setup.md` | Pro subscription: products, RevenueCat wiring, gate mechanics, sandbox dogfood |
| `docs/foss-build.md` | FOSS build: what's stripped, releasing via `foss-<version>` tags, signing, F-Droid recipe |
| `docs/release-playbook.md` | Store releases: versioning, release notes, TestFlight/Play internal → review → publish (entry points: `release-*` skills, see Commands) |
| `docs/upgrade-plan.md` | Flutter / package upgrade status |
| `docs/persistence-risk.md` | Hive CE, typeIds, shipping data safety |
| `docs/changelog-agent.md` | History of agent changes (the handoff doc is current-state only) |
| `docs/local-obs-e2e.md` | Local OBS ↔ simulator E2E loop (macOS) |
| `docs/superpowers/plan-defect-checklist.md` | Before a risky or multi-day plan (§0 sets how much process; see Process under Rules): plan-verification pass, codegen checklist, named defect probes. Written for the earlier subagent-driven (SDD) waves, no longer the workflow |
| `docs/superpowers/visual-companion-gotchas.md` | Historical: the 4.0 mockup phase's brainstorm companion server (no longer part of the workflow): framing ban, session keys, real-browser verification |
| `docs/superpowers/specs/2026-09-24-combined-chat-design.md` | Combined chat design (living spec; wave plans in `docs/archive/plans/`) |
| `docs/redesign/` | "On Air" redesign (shipped as 4.0). Living: `design-system.md` + `2026-iteration/` (`state-and-plan.md`, `token-delta.md`); process docs archived |
| `docs/redesign-astra-audit.md` | Astra first-principles redesign (branch `redesign-astra`): audit + ratified progressive-adoption verdict, verified master defects, harvest list |
| `docs/archive/` | Historical: shipped SDD plans/specs, redesign process docs, pre-4.0 changelog, and audits: `websocket-connect-audit.md` (connect/handshake gaps + remediation), `dashboard-store-websocket-audit.md` (DashboardStore events/responses/batches), `hive-ce-source-audit.md` (classic Hive vs Hive CE on-disk) |

**Private docs** (gitignored, maintainer machines only; contributors can ignore):

| Doc | Read when |
|---|---|
| `docs/private/maintainer-workflow.md` | Every session (Start here): machine setup, dogfood and private-doc sync duties |
| `docs/private/maintainer-runbooks.md` | Dogfood device builds / store releases over SSH, Android emulator dogfood |
| `docs/private/monetization-strategy.md` | Business model: pricing tiers, power-user/Studio revenue plan |
| `docs/private/backend-architecture.md` | Infra plan for paid backend features: hosting, build order, open decisions |
| `docs/private/feature-requests-2026-10.md` | User requests 2026-10 (chat TTS, in-app web pages, TikTok chat, OBS canvases): feasibility, store-rating impact, decisions + plan |

## Commands

- **Flutter:** plain `flutter` from PATH (machine-local install; put it on
  PATH on every machine, e.g. add `~/flutter/bin` where the SDK isn't
  PATH-installed). Read the version with `flutter --version`; both
  maintainer machines must run the same one (`docs/upgrade-plan.md`).
- **Test selection (scale the run to the change):** run what the change can
  break, widening as you get closer to shipping:
  1. **While iterating:** only the test file(s) covering the code in flight,
     e.g. `flutter test test/chat/twitch_chat_store_test.dart` (seconds).
  2. **Before committing a unit:** the suite directory for the area touched.
     Chat (`lib/utils/twitch/`, `lib/stores/views/twitch_*`,
     `lib/views/**/stream_chat/`) → `test/chat/`; websocket/protocol
     (`lib/stores/shared/network.dart`, `lib/types/`) → `test/websocket/`;
     persistence (`lib/models/`, `TypeIDs`, hive registrar) →
     `test/persistence/`; shared widgets/utils → their matching
     `test/shared/` / `test/utils/` files. Cross-cutting changes (design
     system, DI/`main.dart`, routing) → all affected suites.
  3. **Wrap-up, before push/handoff:** the full gate once,
     `flutter test test/chat/ test/websocket/ test/persistence/` + analyze.
     Store cut: full gate + integration tests.
- **Test gate wrapper:** `dart tool/test_gate.dart [test targets...]`
  (default `test/`) wraps `flutter test -j 1 --reporter json`, re-runs files
  that fail to *load* with the flutter_tester `WebSocketException` runner
  flake (up to 3 attempts per file) and exits non-zero only on real
  failures. Use it for full-suite gates. `--runs=N` repeats the whole gate
  N times, failing fast. Prefers `~/flutter/bin/flutter`, falls back to
  `flutter` on PATH.
- **Widget shots (headless, any machine):** `tool/widget_shots/run.sh`
  renders widget states with the real theme + fonts to
  `build/widget_shots/*.png`, no simulator / OBS. Specs are
  `tool/widget_shots/*_shots_test.dart` (template: `canvas_shots_test.dart`,
  guide: `tool/widget_shots/README.md`). Part of the definition of done.
- **Visual-QA screenshots (macOS, booted sim):**
  `tool/visual_qa/capture_screenshots.sh` runs
  `integration_test/screenshot_walk_test.dart` and writes PNGs to
  `/tmp/obs_shots/`. The OBS ws password is read from the local OBS config
  at runtime, never from the repo. Phone width by default; for a
  large-screen smoke, enable Settings → **Force Tablet Mode** (or use a wide
  / iPad sim) and re-check dashboard Scene Items/Audio + Chat/Stats
  side-by-side.
- **Local OBS E2E (macOS):** `tool/obs_local/obs_test_env.sh start` →
  `ws_smoke.dart` → `flutter run -d <sim-id>` → `… stop`. Exact commands:
  `docs/local-obs-e2e.md`.
- **Store releases:** store-release (`github.com/Kounex/store-release`) from
  `release.yaml`; every store write is a dry run without `--yes`. Agents
  start from the `release-beta` / `release-promote` / `release-direct` /
  `release-publish` skills in `.claude/skills/` (agents without skill
  support: read those `SKILL.md` files as runbooks). Process:
  `docs/release-playbook.md`.
- **Provisioning automation:** `tool/provisioning/` (standalone package,
  creds by path, `--dry-run`, idempotent): `gcp-youtube`, `asc-products`,
  `play-products` create the GCP/YouTube key and the store products with
  pricing. Both stores price from one reviewed table
  (`tool/provisioning/lib/src/pricing_targets.dart`; `bin/audit_prices.dart`
  cross-checks the live stores). Usage, creds, pricing refresh:
  `tool/provisioning/README.md`.
- **YouTube chat quota spike:** `tool/youtube_spike/` (standalone package;
  run `setup.sh` first) measures REST-poll vs gRPC `streamList` read cost
  against a real chat with a throwaway API key. Protocol:
  `tool/youtube_spike/README.md`.

## Quick map

**Stack:** MobX + GetIt · **Hive CE** · freezed for nested OBS API objects.

| Area | Where |
|---|---|
| Entry / DI / Hive init | `lib/main.dart` |
| Tabs + routes | `lib/tab_base.dart`, `lib/utils/routing_helper.dart` |
| WebSocket session | `lib/stores/shared/network.dart`, `lib/utils/network_helper.dart` |
| Dashboard state | `lib/stores/views/dashboard.dart` |
| Protocol DTOs | `lib/types/classes/stream/` |
| Persisted models | `lib/models/` + `TypeIDs` |
| Chat (WebView + native Twitch/YouTube/Kick + Combined; dedicated tab, dashboard pane removed) | `lib/views/dashboard/widgets/obs_widgets/stream_chat/` |
| Media hub (soundboard) | `lib/views/dashboard/widgets/dashboard_content/scene_content/media_hub/` (behind `ExposeMediaHub`; spec `docs/superpowers/specs/2026-09-27-media-hub-design.md`) |
| Activity feed (own-channel events, seen / thanked, status banner, gaps) | `lib/stores/views/activity.dart`, `lib/utils/activity/` (own-YouTube poller, status builder), `lib/views/chat/widgets/activity/`; Kick webhook relay `tool/kick_events_relay/` |
| Remote access (Pro): relay + app side | Relay `tool/remote_relay/` (protocol contract in its README), app `lib/utils/remote/`, `lib/stores/views/remote_access.dart`. The desktop side lives in **`Kounex/obs-blade-remote`** (see Related); a protocol change touches both |
| YouTube video id helper | `lib/utils/youtube_video_id.dart` |
| Shared design system ("On Air") | `lib/shared/design/` |
| Responsive phone↔tablet swap | `lib/shared/general/responsive_widget_wrapper.dart` (width > `StylingHelper.max_width_mobile` **700**, or Settings → **Force Tablet Mode**) |
| Content column max width | `BaseConstrainedBox` / `kBaseConstrainedMaxWidth` **720** (text/list screens) · `kWideContentMaxWidth` **1040** (charts / data grids, e.g. statistic detail) |
| Sheets (all of them) | `ModalHandler.showBaseBottomSheet` + `BaseSheetScaffold` (`lib/shared/general/base/sheet.dart`): handle only, glass on iOS, `BaseSheetHeight`, **640** max width - rules in `docs/redesign/design-system.md` § Surface language |

## Gotchas

- **Visual-QA keeps `--no-uninstall`** in its `flutter test` call: the
  default uninstalls the app afterwards and wipes the simulator's data
  container.
- Don't run `flutter test` concurrently with analyze or other Flutter
  processes: they starve each other and can look hung.
- Never do real I/O (e.g. a Hive `save()`) inside `testWidgets`' fake-async
  zone: it never completes and hangs the suite at shutdown.

## Git

- Remote `Kounex/obs_blade` (**public**). Branches: `master` (active, includes
  the "On Air" redesign), `redesign`, `legacy`, `foss` (retired 3.2.0 FOSS
  branch; FOSS now builds from `master`). Pull/fetch before editing; the
  handoff doc says how current each machine's clone is.
- **Commit per verified unit:** after each finished, tested/analyzed piece
  of work, commit it as a small, logically scoped commit without waiting to
  be asked. **Push when the user asks, and always at wrap-up/handoff**: the
  remote is the source of truth; never leave work local-only when handing
  over.
- Not tracked: `docs/private/` (non-public docs, synced between maintainer
  machines by hand, see `maintainer-workflow.md`), `.superpowers/` (local
  agent brainstorm / SDD scratch), `build/`.

## Related

- `Kounex/obs-blade-remote` (local `~/agent/obs-blade-remote`, own AGENTS.md):
  the desktop side of remote access (bridge core, OBS plugin, standalone
  app, installers and releases); moved out of `desktop/` on 2026-11-09.
- `Kounex/obs-blade-site` (private): marketing site + privacy policy, live
  at `obs-blade.kounex.com`. `Kounex/obs_blade_page` is the old site (last
  change 2021).
- `Kounex/obs_station_server`: separate Twitch-era backend (historical; no
  longer on GitHub).
