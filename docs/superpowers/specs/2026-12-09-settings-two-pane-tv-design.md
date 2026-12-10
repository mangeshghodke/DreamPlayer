# Settings two-pane layout for TV - design

Date: 2026-12-09
Status: DRAFT (awaiting approval)

## Intent and the why

Contributor report (2026-12-09, from a TV/TV box): the Settings screen is
hard to navigate with a D-pad. Today it is one long accordion - a section
must be expanded before its rows exist, so reaching a setting is expand,
scroll, expand, scroll, with no view of where anything is. Kodi's settings
(and the Android TV design guide's "two-pane layout") put the category list
on the left and the selected category's settings on the right, so a section
is one D-pad press away and everything in it is on one screen.

Scope decided by the user: **TV / TV box only. Phone and tablet keep the
existing single-column accordion.**

## Goals / non-goals / anti-goals

Goals:

- On a TV, the Settings screen is a two-pane layout: a left rail listing
  every category, and the selected category's settings on the right, fully
  expanded - no accordion at all on TV.
- D-pad flow that matches how every other TV screen in this app behaves:
  focus lands on the left rail, LEFT/RIGHT moves between the panes,
  UP/DOWN moves within a pane.
- Phone / tablet layouts are byte-for-byte today's behavior (the accordion),
  so this cannot regress the touch experience or its many tests.

Non-goals for this change:

- Two-pane on phones or tablets (the user deferred it; the accordion stays).
- A visual redesign of the rows themselves - the existing `TvTile` /
  `SwitchListTile` / `_tvListTile` rows render unchanged.
- Changing which settings exist, or their grouping into sections.
- Removing the bottom `NavigationBar` the app shell puts under Settings.

Anti-goals (failure even if it technically works):

- A rail that duplicates the section bodies in two places (they would drift).
- A TV layout where a setting is harder to reach than before (e.g. the rail
  steals focus, or the right pane cannot scroll).
- Phone-only logic leaking into the TV path or vice versa: the section
  widgets must be shared, not copied.

## Constraints found in the codebase

- `settings_screen.dart` is ~3,500 lines: one `ListView` of `ExpansionTile`s
  (General, Player, Audio, Subtitles, Metadata, About) plus FAQ and the
  crash-report form at the very bottom, wrapped in `TvOverscan`, inside the
  app shell's `IndexedStack` under a bottom `NavigationBar`.
- Rows are already focusable (`TvTile` / `TvFocusWrap`), and the app already
  has a TV focus idiom (`TvTile`, `TvOverscan`, `isTvMode(context)`).
- The Premium block at the top of the list renders only when
  `Entitlements.instance.effectivePaywallEnabled` is true, which on Android
  requires the debug "simulate free user" override - so on a real TV build it
  never renders (TV is Android-only). It therefore needs no rail entry on
  release builds; in a debug build it appears as a `Premium` entry.
- Existing tests pump the screen at both 960dp and 390dp
  (`test/settings_tv_player_section_test.dart` taps the ExpansionTile header
  at 960dp) - the TV test must move to the rail interaction, the phone test
  must not change.

## Approaches and picks

- **A (picked): two-pane on TV, accordion elsewhere.** Each section's body
  becomes a private widget builder (`_sectionGeneral()`, `_sectionPlayer()`,
  ...) that BOTH layouts render - the accordion inside an `ExpansionTile`
  today, and as the right pane's `ListView` on TV. The left rail is a
  `ListView` of focusable destinations (icon + label, selected state). Gated
  on `isTvMode(context)`.
- **B: two-pane at every width.** Rejected - on a 360dp phone the rail takes
  ~100dp and every row clips; the user explicitly deferred phones.
- **C: auto-expand the accordion on TV.** Rejected - cheapest, but the user
  still has to scroll to *find* the section, which is the complaint.

## The design

**Gate.** `isTvMode(context)` (already used throughout) decides the layout.
Nothing else changes for phone/tablet.

**Left rail.** A `ListView` of destinations in the screen's existing visual
order, each rendered only when its condition holds: `Premium` (paywall
effective), `Support` (non-iOS), `General`, `Appearance`, `Player`, `Audio`,
`Subtitles`, `Metadata`, `SIMKL` (`simklClientId` non-empty), `About`,
`Help`. Each destination is a `TvTile` with the section's existing leading
icon, `selected:` for the active category, `onTap` selecting it. The rail
gets a fixed width (~260dp) and its own scroll view.

**Right pane.** The selected category's widgets in a `ListView`, ending with
the "Made with ... / DreamPlayer" footer. **Nested accordions are flattened
here**: the three sub-trees (Player -> "Badge options", Audio -> "AC-3
Volume Amplification & Channels", Help -> the FAQ questions) get their
children extracted into shared `_xRows()` lists; the accordion path keeps
`ExpansionTile(children: _xRows())` and the TV pane renders a small
sub-header `Text` followed by `_xRows()`. One source of truth, no accordion
left on TV.

**Appearance** is a separate `_LayoutSection` StatelessWidget; it takes a
`bare` flag and renders its children alone on TV, so its rows stay shared
rather than copied.

**Focus / entry.** The first visible category is selected on entry and holds
focus, so the first D-pad press lands on something useful. Selection lives in
the State only (not persisted across sessions), which matches the shell's
`IndexedStack` keeping the screen alive across tab switches. Tapping /
pressing SELECT on a rail destination moves focus into the right pane's
first row; switching categories resets the right pane's scroll offset.

**Focus.** Default directional traversal handles the two panes: UP/DOWN
moves within a pane, LEFT/RIGHT crosses between them (the panes are adjacent
columns).

**Anti-goal guard.** Because both layouts call the same `_sectionX()`
builders, a section's rows cannot drift between the two.

**What is left to the builder.** The exact extraction (each
`ExpansionTile`'s `children:` becomes a `List<Widget>` builder method), the
rail's width value, and which existing section rows the TV gate should now
show or hide (today the Player section hides the swipe row on TV; that logic
stays inside the section builders and is unaffected).

## Risk

Low. No behavior changes on phone/tablet; the TV path reuses existing
widgets. The only moving part is the section extraction, which the existing
tests pin from both widths.