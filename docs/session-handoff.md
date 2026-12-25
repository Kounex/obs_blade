# Session handoff

**Reset this file at every handoff — see "Handoff hygiene" below before editing it.**

Read this first after `AGENTS.md`. Last reset: **2026-12-25** (4.5.0 in
review).

**Live:** 4.4.0 (build 2026120103, tag `4.4.0` on `a64b60d8`) on both
stores since 2026-12-04 (App Store `READY_FOR_SALE`, Play production
100 %). No `foss-4.4.0`: nothing in 4.4.0 reaches the FOSS build (all Pro
/ native chat, changelog 2026-12-04), so FOSS stays on `foss-4.3.0`
(`3bd0cefc`), live on F-Droid. Tag the next `foss-*` with the first
release that changes the free tier. Branch `master`. Releases run through
**store-release** (`release.yaml`); `release metadata ios` does not create
App Store versions (one `POST v1/appStoreVersions` via the tool's
`HttpApiClient`, as for 4.2.0 - 4.4.0). The MacBook is reachable away
from home: `ssh macbook` from the NAS falls back to Tailscale (it-env
`docs/machines/macbook.md`). Website: What's new 4.4 is live
(obs-blade-site `main`).

**4.4.0 contents:** 4.3.1's remote access work (quick retries after a
relay restart, pairing wait hint, Start OBS wait that survives the app
being hidden, OBS Blade Remote update prompts - need relay 0.0.15+),
YouTube Mention, the native chat batch (defect batch A/B, backlog 1-5, 8,
9 incl. stream info batch F; brief and per-item status:
`docs/superpowers/specs/2026-11-30-native-chat-batch.md`), Kick / YouTube
@mentions. Owner dogfooded the device list before submitting. Native chat
backlog items 6 / 7 stay with the owner (Threadwell 7c2ea5db).

**Watch (4.4.0, first stream tools release):** crash reports + reviews;
Pro conversions; the new scopes - Twitch `kTwitchStreamToolsScopes`
requested at every sign-in (never required), Kick `channel:read` /
`channel:write` only on demand ("Allow stream tools"; owner: enable them
on the Kick app if its settings list scopes); YouTube quota with title /
description edits and `liveBroadcasts.list` discovery. Remote access
(public since 4.3.0): relay traffic (`tool/remote_relay/relay-report.sh`),
whether the app's update prompt moves pre-0.4.2 bridges along; the 30-100
reconnects a day are the maintainer's MacBook (likely sleep wakes), and
keepalive timeouts' "quiet 0s" is still unexplained (changelog
2026-11-22). Kick's web client prefers Centrifugo - if Pusher stops being
offered, that's the next transport (`kick-chat-audit.md` § Native read).
`https://localhost/kick-callback` on the OBS Blade Kick app is for
compiled-secret dev builds only - remove it if no such build is used.

**In review: 4.5.0** (build 2026122301, submitted to both stores
2026-12-25; owner tested the beta and approved notes, texts and
screenshots): Studio Mode's preview + program pictures, Stream Destination,
Aitum Vertical stream key + server, the dashboard on large screens, dialogs
(changelog entries of 2026-12-22 / 23). App Store: manual release, App
Preview carried over. Play: internal -> production at **100 %** (owner's
choice), new listing text + images, all held by managed publishing.
- **Next: `release-publish`** once both stores approved it (the owner
  presses Publish in the Play Console).
- **Free tier, so also F-Droid:** tag `foss-4.5.0` at publish
  (`docs/foss-build.md` § Releasing). F-Droid reads its listing from the
  tagged commit, so put it on the "store: 4.5.0 screenshots" commit or a
  later one still on this version, not on the release commit `d640e3c4`
  (that one, for the `4.5.0` tag, has the old screenshots).
- **Website:** obs-blade-site branch `whats-new-4-5` is ready (What's new
  card, feature texts, app images, privacy policy). Merge + `./deploy.sh`
  only once 4.5.0 is live; set the policy's "Last updated", the sitemap's
  `lastmod` and the card's month to the go-live date.
- **After it's live:** the customers who asked for the Aitum key and for the
  two pictures were each promised a mail.
- **No `/code-review` yet** on what came after build 2026122201: PVW next to
  PGM on scene buttons, scrollbars on the edge of their card, readable names
  on streaming mode's small scene buttons, streaming mode clear of the notch.
  Findings become 4.5.1 fixes.
- Store screenshots are from this build except remote access: the dashboard
  dimmed behind its sheet is still the old layout (retaking it needs the
  relay setup in `tool/store_screenshots/README.md`).

**`/code-review high` not run yet** on: YouTube Mention (`ca2e5cb6`,
`5821f65f`), the native chat batch (`14f23e6a..a64b60d8`; each batch had
one fresh-context review), and the remote access items under "Open"
below. All shipped in 4.4.0, so findings become 4.4.1 fixes.
**Open, remote access / backend:**
- **One maintainer-only item:** `docs/private/maintainer-workflow.md` →
  "Open maintainer items".
- **`/code-review high` not run yet** on the backend restart work
  (`336562a8..fa2ca8fe`), the relay link-end / pairing-expiry log
  (`dd18aa11`, relay 0.0.11), the bridge quick retries (obs-blade-remote
  `c9bdcec`, released as 0.4.1), the 30 s relay -> LAN retry
  (`54c885a2`, in 4.3.0), relay 0.0.13/0.0.14 + the Start OBS wait
  (`1bee9a99..`, 2026-11-22), and the bridge's OBS-answering check
  (obs-blade-remote `be0fb6c`, released as 0.4.2; e2e green on the
  MacBook 2026-11-26), and the update hint (relay `af8fa5af`, app
  `1c4eba6d`, `8c1b524b`, obs-blade-remote `5ce6d04` = 0.4.3).
- **Bridge state file, two processes:** plugin and standalone ship since
  OBS Blade Remote 0.4.0, and `Shared::update` (`core/src/shared.rs`)
  still saves its in-memory copy without reloading `bridge.json` first.
  With both running on one PC, one can write stale `app_keys` / key pair
  over the other's (phone then gets 4904 / 4911). Fix: reload inside
  `update`.
- Device checks of the restart work (relay restart on mobile data, PC
  offline after quitting the bridge, Kick sign-in, activity catch-up after
  a kick-events restart) on 4.4.0, if the owner's pre-release dogfood
  didn't cover them.
- Backup restore (`tool/backup/README.md`) not drilled live.
- Optional: Hetzner Cloud server backups (~20 %); relay session resume
  for invisible restarts.

**Backend facts:** relay `https://relay.obs-blade.com`, kick-auth and
kick-events as Quadlets on the VPS (running image tags: the Quadlet files
there, patched by the fleet board's 04:00 run), health checks on all
three; `/etc/remote-relay.env`, RevenueCat project / entitlement IDs:
`docs/private/backend-architecture.md`. Backups every 6 h to
`/volume1/docker/obs-blade-backups/` (NAS timer `obs-blade-vps-backups`).
Bridge = Kounex/obs-blade-remote (`~/agent/obs-blade-remote`, latest
GitHub release). Update hint: the relay reads the latest bridge release
every 6 h and tells bridges behind it (`update_available`, shown from
0.4.3 on) and the app (bridge info, any bridge version - live with
4.4.0). Sessions end-to-end encrypted (Noise IK) since relay 0.0.5.
Spec: `docs/superpowers/specs/2026-11-07-remote-relay-design.md`.

**F-Droid:** 4.3.0 live there (`fdroid-status.sh`, 2026-12-04). Updates go
automatically: `UpdateCheckMode: Tags ^foss-` + `AutoUpdateMode: Version`;
the bot's daily run (~06:00 UTC) opens the MR after a new `foss-*` tag,
F-Droid builds and must reproduce our APK (process + checks:
`docs/foss-build.md` § Releasing). Old 3.2.0 users must uninstall first
(key lost).

**Other follow-ups:**
1. **Creative assets**: v2 header + v3 search images and the 15 s "live
   image" videos (submissions `1ec1788c-…`, `58711c06-…`) - when approved:
   `release attach ios` (dry run, then --yes).
2. Upload key A6:24:44 "in review" -> after it resolves, delete
   `android/app/src/main/assets/adi-registration.properties` and discard
   Play internal-track draft `3.3.0 (2026090701)`.
3. GitHub #95: close only if the reporter confirms or doesn't answer.

**Store/Pro state:** products approved on both stores ($4.99/mo,
$49.99/yr, $99.99 lifetime); RevenueCat live (`pro`). Open: Apple Small
Business Program enrollment.

**Backlog threads (pick up as agreed):** Chatterino "medium" items
(`chatterino-comparison.md`); activity feed: StreamElements / Streamlabs
once API access is approved; Kick Centrifugo transport; intro v2
tablet/landscape check; media hub VLC mapping unprobed; Astra follow-ups.

## Handoff hygiene (read before editing this file)

- **This is a baton, not a history log.** It holds only what the *next*
  session needs to pick up work right now — current branch, immediate open
  threads, pointers to the docs with real depth. If you're about to narrate
  *what happened and why*, that belongs in `changelog-agent.md` (history) or
  a dedicated `docs/*.md` (architecture/design/strategy) — leave only a
  pointer here, not the content itself.
- **Clear and rewrite this file at every handoff**, don't accumulate on top
  of the previous version. A stale "still open" note here caused real
  confusion once already: this file kept saying a release blocker was open
  well after it had actually been resolved on the other machine, because
  nobody reset it — they just left the old narrative in place and it quietly
  went stale.
- **`git fetch --all` before trusting anything here or in `AGENTS.md`** —
  diff your branch against its remote counterpart and skim recent log. This
  file is only as current as whoever last updated it remembered to make it.
- **Non-public docs live in `docs/private/`** (gitignored — this repo is
  public; git will never sync it). The sync is **manual, mandatory, and
  same-turn**: after *any* create/edit/delete there, mirror to the other
  machine immediately — no "sync later", that's how the copies silently
  drift — and verify the mirror with checksums. At session start, confirm
  both copies are in sync *before* trusting or editing anything there.
  Exact commands + machine topology: `docs/private/maintainer-workflow.md`
  (maintainer machines only). Don't let state exist on only one machine.

## Workspace facts

| | |
|---|---|
| Remote | `Kounex/obs_blade` (**public**) |
| Branch | **`master`** (everything lands here; `feature/preview-transitions` merged 2026-10-07) |
| Users | 500k+ live — persistence + release paths are sensitive |
| Form factors | First-party **phone and tablet** — see `AGENTS.md` + `redesign/design-system.md` § Responsive layouts |
| Live version | **4.4.0** (build 2026120103, tag `4.4.0`) on both stores since 2026-12-04 |

### Machines

The maintainer works from a two-clone setup (headless analyze/test clone +
workstation simulator/device clone). Topology, paths, SDK locations, and
the dogfood handoff rule are maintainer-only and live in
`docs/private/maintainer-workflow.md` (gitignored). Contributors: ignore —
build and test from your own checkout per `AGENTS.md`.

Commit per verified unit proactively (small, logically-scoped commits).
Push when the user asks, and always at wrap-up/handoff — the remote is the
source of truth; never leave work local-only when handing over.

## Process notes (keep them)

- Default process: in-session, no plan doc; feature work (OBS, chat,
  sign-ins, UI in dashboard/chat) goes through the `feature-work` skill,
  including its end review (see `AGENTS.md` § Definition of done).
- Test gates on the NAS through **`dart tool/test_gate.dart`**
  (`--runs=N` for consecutive-clean proofs) - auto-retries the
  flutter_tester load flake. Full serial chat + persistence gate ≈ 5 min
  (~1150 tests). Don't run `flutter test` concurrently with analyze.
- Gotchas: a Hive `put` inside a `testWidgets` body hangs the file at
  teardown - wrap in `tester.runAsync` + `flush()`, or use a plain `test`.
  `test/flutter_test_config.dart` holds suite-wide network mocks.
  `/tmp` on the NAS is a 3.8G tmpfs - `flutter_tools.*` dirs filling it
  hang `flutter test` silently (`rm -rf /tmp/flutter_tools.*`). Always
  `flutter test -j 1` here; `build_runner` here re-resolves `pubspec.lock`
  to the older local SDK - `git checkout pubspec.lock` before committing.
  `pkill -f <pattern>` matching your own command kills your shell - kill
  by pid. Never answer an interactive `rm -i`/`cp -i` - use `-f`.
- Chat conventions: sheets on `BaseSheetScaffold` (every sheet in the app); mod rows from
  `dialogs/channel_mod_chrome.dart`; history rows `isHistorical` +
  `kChatHistoryOpacity` + `ChatHistoryDivider`; "LIVE"/live green = on air
  only (connection problems use markers); Kick/YouTube mod actions: always
  offer, map 403 to `chatNotModeratorText`; network-facing helpers get a
  live smoke as a throwaway `flutter test` file; Kick's `kick.com/api/v2`
  needs a browser UA.

## Verify quickly

```bash
git checkout master && git pull               # all work lands here
flutter test -j 1                            # serial on this box
dart analyze                                 # expect baseline infos, 0 errors
```

Maintainer: machine-specific verify, simulator, and visual-QA commands are
in `docs/private/maintainer-workflow.md`.

## Doc map

| Doc | Topic |
|---|---|
| [`AGENTS.md`](../AGENTS.md) | Short project rules + index |
| [`changelog-agent.md`](changelog-agent.md) | History of agent changes |
| [`redesign/2026-iteration/state-and-plan.md`](redesign/2026-iteration/state-and-plan.md) | 4.0 shipped; the doc now holds the phase-4 backlog + open decisions |
| [`chatterino-comparison.md`](chatterino-comparison.md) | Chatterino feature verdicts + YouTube channel→live design |
| [`superpowers/specs/2026-09-24-combined-chat-design.md`](superpowers/specs/2026-09-24-combined-chat-design.md) | Combined chat design (waves 1–3 shipped; plans in `archive/plans/`) |
| [`chat-native-roadmap.md`](chat-native-roadmap.md) | Native chat API roadmap — waves 1–3 shipped, Pro gate live |
| [`chat-engines.md`](chat-engines.md) | Native chat engines + shared mechanics (shipped state) |
| [`redesign-astra-audit.md`](redesign-astra-audit.md) | Astra redesign audit + ratified progressive-adoption verdict |
| [`release-playbook.md`](release-playbook.md) | Store releases; skills `release-beta` / `-promote` / `-direct` / `-publish` |
| [`revenuecat-setup.md`](revenuecat-setup.md) | Pro subscription wiring + sandbox dogfood |
| [`private/`](private/) | Gitignored — monetization / backend / maintainer workflow |
