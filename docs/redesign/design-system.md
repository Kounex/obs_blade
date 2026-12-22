# OBS Blade Redesign — "On Air" Design System

Shipped on `master` as **4.0** (merged 2026-09-22; the `redesign` branch is
history) · Source audit: `docs/archive/redesign/audit-digest.md`

## Concept

**"On Air" — a broadcast control room in your hand.** OBS Blade is a mission-control
tool for streamers on **phone and tablet**; the redesign leans into that identity:
layered studio-dark surfaces, signal-precise accents, glassy translucent bars, and
physics-feeling motion everywhere. We *evolve* the existing signature (flat 12-radius
cards, hairline dividers, blurred translucent bars, red/blue accent split) into a
deliberate system — we do not reskin into something unrecognizable. 500k users must
feel an upgrade, not a new app. Large-screen layouts (side-by-side scene/audio and
chat/stats) are first-party — not a stretched phone UI.

**Zero functional change.** Every capability, flow, Hive key, timing contract, and
customisation in the audit digest §6 is preserved. This is a visual/motion overhaul only.

## Hard rules (from audit §6)

- Hive models/typeIds/SettingsKeys frozen. `CustomTheme` hex→slot semantics unchanged:
  user-forged themes must render with the same meaning (card/appBar/tabBar/accent/
  highlight/background/divider/cardBorder/logo). `textColorHex` stays dead.
- Scene-button selection animation stays bound to the real OBS transition duration.
- Overlay/modal timing contracts (`OverlayHandler` 250ms buffer, `ModalHandler` 350ms)
  and APIs unchanged.
- No new package dependencies (no Lottie/Rive/google_fonts). All motion hand-rolled
  with the framework. No new persisted keys (except: none needed).
- `DashboardStore` stays a monolith; 1s stats rebuilds must stay cheap.
- Per-tab ScrollController-via-route-arguments and NestedScrollManager contract kept.

## Tokens (`lib/shared/design/` — new)

**`app_motion.dart`**
- Durations: `instant` 80ms (press), `fast` 150ms (micro), `medium` 250ms (standard,
  matches existing overlay timing), `slow` 400ms (entrances/theme), `dramatic` 700ms
  (celebration). Stagger step 30ms, max 12 items.
- Curves: `standard` = `Curves.easeOutCubic`; `emphasized` = `Cubic(0.2, 0.0, 0.0, 1.0)`;
  `spring` = `Curves.easeOutBack` (press/selection only); exit = `Curves.easeInCubic`.
- Rule: every new animation uses these; existing ad-hoc durations migrate when touched.

**`app_spacing.dart`** — 4px grid: `xs` 4, `sm` 8, `md` 12, `lg` 16, `xl` 24, `xxl` 32.
Section labels get `lg` top rhythm. Existing layout constants (720 max width, 700
breakpoint) stay — see **Responsive layouts** below.

**`app_radius.dart`** — `sm` 8, `md` 12 (BaseCard contract), `lg` 16, `xl` 20, `pill`.

**Typography (`buildAppTextTheme`)** — platform typeface (no bundled font), defined scale:
- display 34/w700, title1 28/w700, title2 22/w600, title3 17/w600 (card titles),
  body 15/w400, callout 13/w400 (descriptions — replaces lone `grey[500]` bodySmall
  while keeping its color semantic), caption 11/w600 letterSpacing 0.8 uppercase
  (section headers), numeric readouts keep `FontFeature.tabularFigures()`.
- Mapped onto Material `textTheme` slots in `app.dart` so existing slot usages
  (headlineSmall, titleMedium, labelLarge, bodySmall…) get the scale automatically.

**Color** — slot semantics preserved; defaults refined in `styling_helper.dart` only
where they don't change saved-theme meaning: scaffold `#212123` stays, card `#101823`
stays, accent red `#FF4654` stays, highlight systemBlue stays. New `AppStatusColors`
`ThemeExtension`: live/stream green, recording red, warning amber, reachable states —
replaces ~69 hardcoded status colors (theme-aware derivation: on custom themes, status
colors stay constant, they're semantic not brand).

## Responsive layouts

OBS Blade is a **first-party phone and tablet** app. Prefer great UI on both; never
“ship phone and hope tablet stretches.”

| Mechanism | Where | Rule |
|---|---|---|
| Breakpoint | `StylingHelper.max_width_mobile` **700** | Width **>** 700 → tablet composition |
| Override | Settings → **Force Tablet Mode** (`EnforceTabletMode`) | Forces tablet branch even on narrow widths (QA + power users) |
| Swap widget | `ResponsiveWidgetWrapper` | Pass `mobileWidget` + `tabletWidget`; respects breakpoint + Force Tablet Mode |
| Content column | `BaseConstrainedBox` / `kBaseConstrainedMaxWidth` **720** (every `BaseCard`) | Keeps readable measure on very wide screens (text, lists, forms) |
| Wide column | `kWideContentMaxWidth` **1040** (`BaseCard(maxWidth:)`, `StatsContainer(maxWidth:)`) | Data-dense tablet screens (charts, stat grids) — statistic detail lays charts 2 per row via `StatsChartGrid` |
| Sheets | `kBaseSheetMaxWidth` **640** (`ModalHandler.showBaseBottomSheet`, iOS action menus) | Every sheet is a centered card on tablets, never full width |

**Composition patterns (dashboard, `dashboard_element_layout.dart`):**
- **One column owns the edges:** side margins, gaps and the maximum width (1400) live in the composer. Cards on the dashboard have no side margins or width caps of their own, so everything ends at the same edges.
- **Phone:** adjacent Scene Items + Audio compose into one **tabbed** block to save scroll. Separating them in Elements Order stacks them independently.
- **Tablet (from 700):** the same pair sits **side by side**; everything else is one column.
- **Large (from 1000 available width, `kDashboardWideMinWidth`):** the default order in paired rows - profile, canvas, scenes, transition | Exposed Controls, preview; Scene Items | Audio; Media | Stats. A side with nothing on it gives its room away. Not for an order the user arranged (that stays top to bottom), and Force Tablet Mode doesn't trigger it.
- Exposed Controls use two columns from 500 pt inside the card; the preview is at most 480 pt tall on tablets. Studio Mode's two pictures: side by side by default; the button in the header stacks them, only where that makes them bigger (`studioPairLayout`). Streaming mode and fullscreen take the bigger arrangement by themselves. Buttons on a scene picture (`_RoundPictureButton`): black disc, white ring and icon - a scene can be any color.

When editing dashboard layout or the order feature, route through `ResponsiveWidgetWrapper` — do not collapse tablet to the mobile tab UI. Intro may portrait-lock phones only; tablets keep landscape.

## Motion language

- **Feedback everywhere**: new `Pressable` wrapper (scale 0.97 + opacity 0.88, 80–150ms,
  optional light haptic) replaces dead `GestureDetector` taps. Global splash stays off —
  feedback is physical, not ink.
- **Entrances**: `StaggeredEntrance` — one-shot fade + 12px rise, 30ms stagger,
  MobX-rebuild-safe (plays once per list identity, not on every Observer rebuild).
- **Transitions**: `pageTransitionsTheme` (keep Cupertino slide everywhere — it IS the
  app's feel; add subtle parallax via `CupertinoPageTransition` defaults — no change
  needed, just don't regress). Tab switches ride the motion tokens
  (`AppMotion.medium` + `AppMotion.emphasized`, 12px rise — token-delta §4.4 wins
  over the older fixed-200ms note here) via AnimatedSwitcher around the
  IndexedStack body (keeps per-tab navigators alive).
- **Theme change**: whole-app re-skin crossfades on `AppMotion.slow` with a
  reduced-motion gate (`AnimatedTheme` already implicit; ensure the MaterialApp
  subtree isn't rebuilt by key changes so the fade actually plays).
- **Signature moments**:
  1. `BaseResult` animated stroke-draw check/cross (caps every connect/purchase flow).
  2. Scene-button fill synced to OBS transition (existing — polish border + press).
  3. LIVE/REC status cluster: animated pill morph + elapsed timers with soft digit roll.
  4. Statistics charts: draw-in line animation + gradient area fill + scrub guide.
  5. Audio mixer: gradient dB meters, peak-hold ticks, smooth decay, mute crossfade.
  6. Connect overlay → success morph (FullOverlay spring scale 0.96→1.0, keep timing).
  7. Intro: fix 700ms dead gap; staggered entrances; real CTA hierarchy; celebration.
  8. Home pull-to-refresh stays (signature) — indicator themed, not hardcoded white/black.

## Surface language

- Cards: radius 12, elevation 0 (contract), hairline border from theme slot, subtle
  top-luminance step for raised surfaces (derived, not hardcoded).
- Bars: translucent blur on Apple (0.75/σ10 contract), opaque elsewhere.
- Section headers: caption style, uppercase, letterspaced, theme-aware grey.
- Status: pill clusters (LIVE/REC) with `TagBox` lineage; semantic colors via extension.
- Dialogs: text only, no decorative or warning icons (owner, 2026-12-22) - the
  title says what happens, the body what it costs, the button names the action.
  Material ones are at most 440 pt wide (`kDialogMaxWidth`), long content scrolls.
- Dialogs/sheets: unified radius (12 sheets / 16 dialogs), entrance fade+scale 250ms;
  keep `BaseAdaptiveDialog` API + adaptive semantics + `onOk(bool)` signature.
- Sheets (since 2026-11-08, one kind app-wide - chat, dashboard, settings,
  pickers): `ModalHandler.showBaseBottomSheet` + `BaseSheetScaffold`
  (`lib/shared/general/base/sheet.dart`). Drag handle is the only close
  control (tap outside / drag / pull past the top of the body closes);
  title pinned, body scrolls; frosted glass on Apple (bar 0.75 / σ10),
  solid card elsewhere; heights `BaseSheetHeight` compact 0.5 / standard
  0.72 / tall 0.88 (caps - short content stays short). No page-shrink
  behind the sheet. iOS action menus stay `CupertinoActionSheet`
  (`AppBarActions.showActions`), capped to the same width.

## Per-surface direction

The per-surface implementation plan shipped with 4.0 (see the changelog +
`docs/archive/redesign/` for the historical detail). Living design rules:

- **Pro paywall — colour (2026-09-27).** Colour lives only in solid
  squircle icon tiles (iOS settings-icon idiom): platform brand fills
  (Twitch / Kick / YouTube) and one fill per benefit card (`ProPalette`,
  `lib/views/pro/widgets/pro_palette.dart`), each with a white or black
  glyph that clears 4.3:1 on its fill. Everything else follows the normal
  rules: neutral liquid cards, neutral text levels, neutral page dots, the
  filled CTA as the one accent moment. No gradients, glows, tinted card
  washes or coloured tag pills (v2 had them - user: too colourful, reads
  AI-generated). Tiles whose fill sits close to the card (Kick green on
  light themes) get a hairline edge. Plan-row badges use text levels, not
  accent text - accent-as-text drops under 3:1 on the selected row in
  several built-in themes.

## User calibrations (ratified — do not reopen)

From the 2026-09-21 full-app polish wave (detail:
`docs/archive/redesign/ui-polish-audit-2026-09-21.md`):

1. **Green for online/reachable/connected is wanted** — saved-card Online
   pill, chat "connected" state keep green. Use the tokens
   (`AppStatusColors.reachable` / `.live`), never framework swatches; hue
   kept. Don't gatekeep.
2. **Hit-target fixes must be visually invisible** — visual size/padding of
   an element never changes; reach 44pt via transparent hit padding,
   un-clamped `BaseIconButton`, or `HitTestBehavior.translucent`. If a fix
   would bloat the element, skip it.
3. **`destructive` / `destructiveText` / `info`** on `AppStatusColors` are
   the canonical error/action reds; `unreachable` is for reachability
   states only.
4. Chat brand-text fixes landed (accent grammar); the **brand-fill strategy
   is deferred** to the Phase-4 chat-bar frame.
5. Paywall hero keeps the bolt glyph + "OBS Blade Pro" headline (the v12
   wordmark change was deliberately not ratified).

## Verification

`flutter analyze` clean for touched files (infos OK pre-existing),
`dart tool/test_gate.dart test/chat test/websocket test/persistence` green,
plus a manual
simulator pass on: intro, connect flow, dashboard (studio mode, hide mode), statistics
detail, custom theme forge + activate, settings toggles — **and** one wide / Force
Tablet Mode check that Scene Items/Audio and Chat/Stats stay side-by-side when adjacent.
