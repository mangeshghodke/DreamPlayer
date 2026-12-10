# Settings Two-Pane on TV - Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** On a TV/TV box, the Settings screen lists every category in a left rail and shows the selected category's settings in a right pane, so a setting is one D-pad press away instead of expand-and-scroll.

**Architecture:** Each section's rows are extracted from its `ExpansionTile` into a `_sectionX()` builder that BOTH layouts render - the accordion (phone/tablet) and the right pane (TV). The TV build wraps those builders in a `Row`: a category rail (`ListView` of focusable `TvTile` destinations) + the selected section in a `ListView`. Gated on the existing `isTvMode(context)`.

**Tech Stack:** Flutter/Dart widgets (`Row`, `ListView`, `TvTile`, `TvOverscan`), `isTvMode` gating.

**Spec:** `docs/superpowers/specs/2026-12-09-settings-two-pane-tv-design.md`

## Global Constraints

- TV/TV box only. Phone and tablet keep today's single-column accordion unchanged (the user's decision).
- The section widgets are SHARED between both layouts - never duplicated.
- Rows themselves are unchanged: the same `TvTile` / `SwitchListTile` / nested content renders in both layouts.
- In-test TV width is `Size(1920, 1080)` at `devicePixelRatio = 2.0` (960dp) - the existing TV tests already use it and `isTvMode` reports TV.
- No em-dashes in prose; no l10n changes (the section titles already exist).

## Review Focus

- **Phone behavior regression**: the accordion path renders identically at 390dp - pinned by the existing phone test in Task 3.
- **Unreachable settings**: every section that renders on TV must have a rail destination (Appearance, Support, SIMKL included - the builder check caught them missing) - pinned in Task 2.
- **Nested accordions on TV**: no sub-setting may still require an expand press on TV (Badge options, AC-3 Volume, the FAQ questions) - pinned in Task 2.
- **Section drift**: a section's rows must appear exactly once in the file, so the two layouts cannot diverge - pinned in Task 1.
- **Empty right pane**: a category whose rows are all gated off on the current platform must still render a stable pane, not break the layout - pinned in Task 2.

---

### Task 1: Extract each section's rows into a shared builder

**Files:**
- Modify: `lib/screens/settings_screen.dart` (the `ListView` children in `build`, ~lines 1259-2650; plus `_LayoutSection`)
- Test: `test/settings_sections_extracted_test.dart` (new, source-reading)

**Interfaces:**
- Consumes: nothing.
- Produces: `List<Widget> _sectionGeneral()`, `_sectionPlayer()`, `_sectionAudio()`, `_sectionSubtitles()`, `_sectionMetadata()`, `_sectionAbout()`, `_sectionHelp()`, `_sectionPremium()`, `_sectionSupport()`; `List<Widget> _badgeOptionsRows()`, `_ac3VolumeBody()`, `_faqTiles()`; and `_LayoutSection({bool bare = false})` which renders its `ExpansionTile` header only when `bare` is false.

- [ ] **Step 1: Write the failing test** - pins, per section, that `lib/screens/settings_screen.dart` contains `List<Widget> _sectionX() => [` for General/Player/Audio/Subtitles/Metadata/About/Help/Premium/Support, that `build`'s accordion passes `children: _sectionX()` for each, that the three sub-trees have their own extracted row lists (`_badgeOptionsRows()`, `_ac3VolumeBody()`, `_faqTiles()`), that `_LayoutSection` accepts a `bare` flag, and that no section's distinctive row text appears twice (`settingsDefaultEngine` occurs once).

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/settings_sections_extracted_test.dart`
Expected: FAIL (the builders do not exist).

- [ ] **Step 3: Extract the builders**

For each section, move the `ExpansionTile`'s `children:` verbatim into `List<Widget> _sectionX() => [ ... ]` as a method on `_SettingsScreenState`, and leave `children: _sectionX()` on the tile. Keep each section's `leading`/`title`/`childrenPadding` on the tile. `_sectionPremium()` holds the paywall `ListTile` + Restore Purchases; `_sectionSupport()` holds the Support tiles; `_sectionHelp()` holds the FAQ body + the `CrashReportNote`. The three nested accordions keep their `ExpansionTile(title:, children: _xRows())` in the accordion path. `_LayoutSection` gains `const _LayoutSection({this.bare = false})` and returns only its children when `bare` is true.

- [ ] **Step 4: Run test to verify it passes** + the phone tests are unaffected

Run: `flutter test test/settings_sections_extracted_test.dart test/settings_tv_player_section_test.dart`
Expected: PASS (the phone half of that test still taps its accordion).

- [ ] **Step 5: Commit**

```bash
git add lib/screens/settings_screen.dart test/settings_sections_extracted_test.dart
git commit -m "refactor: extract Settings sections into shared builders (TV two-pane prep)"
```

### Task 2: The TV two-pane layout

**Files:**
- Modify: `lib/screens/settings_screen.dart` (`build`)
- Test: `test/settings_two_pane_tv_test.dart` (new, widget)

**Interfaces:**
- Consumes: the builders from Task 1.
- Produces: `_SettingsDestination` (private class: `IconData icon`, `String label`, `bool visible`, `List<Widget> Function() rows`) plus the `Row` layout in `build`, selected by `isTvMode(context)`, and a `_selectedCategory` State field.

- [ ] **Step 1: Write the failing test** - pumping `SettingsScreen` at 960dp: the rail lists every destination that renders on TV (General, Appearance, Player, Audio, Subtitles, Metadata, About, Help - plus SIMKL when configured and Support on non-iOS) with NO tap; the right pane shows the selected category's rows; a badge-gated Player category shows the Badge options rows WITHOUT expanding anything (assert the switch rows are on screen directly); no `ExpansionTile` is tappable on TV; a category with no visible rows still renders without throwing.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/settings_two_pane_tv_test.dart`
Expected: FAIL (the screen is still the accordion).

- [ ] **Step 3: Implement the layout**

When `isTvMode(context)`, `build` renders a `Row`: the rail (`SizedBox(width: 260)` + `ListView` of `TvTile` destinations, `selected: dest == _selected`, `onTap` setting `_selected`) and `Expanded(child: ListView(key: ValueKey(_selected.label), children: [_selected.rows(), footer]))`. Off TV, today's `ListView` is unchanged. The first visible destination starts selected and holds focus; selecting a destination moves focus to the right pane's first row. `_LayoutSection(bare: true)` renders Appearance's rows.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/settings_two_pane_tv_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/screens/settings_screen.dart test/settings_two_pane_tv_test.dart
git commit -m "feat: Settings two-pane layout on TV (category rail + settings pane)"
```

### Task 3: Migrate the existing TV tests + focus behavior

**Files:**
- Modify: `test/settings_tv_player_section_test.dart` (the `openPlayerSection` helper)
- Test: `test/settings_two_pane_focus_test.dart` (new, widget)

**Interfaces:**
- Consumes: Task 2's layout.
- Produces: a rail-tap helper the TV tests use; focus assertions.

- [ ] **Step 1: Write the failing test** - at 960dp: the first rail destination holds focus after the pump; DOWN moves focus to another rail destination; selecting a destination moves focus into the right pane; LEFT from the right pane returns to the rail; the swipe-gestures row is absent on TV and present on phone.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/settings_two_pane_focus_test.dart`
Expected: FAIL (no rail yet / focus not set).

- [ ] **Step 3: Implement any missing focus behavior** (focus on the selected destination, nothing else if default traversal already crosses panes), and update `openPlayerSection` in `test/settings_tv_player_section_test.dart` to select the rail's Player destination instead of tapping the accordion header; the phone half of that test stays on the accordion.

- [ ] **Step 4: Run the settings-related tests**

Run: `flutter test test/settings_tv_player_section_test.dart test/settings_two_pane_focus_test.dart test/settings_two_pane_tv_test.dart test/settings_sections_extracted_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add test/settings_tv_player_section_test.dart test/settings_two_pane_focus_test.dart lib/screens/settings_screen.dart
git commit -m "test: migrate the TV settings test to the rail + pin D-pad focus flow"
```

### Task 4: Docs pass and full verification

**Files:**
- Modify: `CHANGELOG.md` (`## 0.6.0` Added), `AGENTS.md` (TV settings shape + the test trap), `docs/features.md` (Android TV section)

**Interfaces:**
- Consumes: Tasks 1-3.

- [ ] **Step 1: CHANGELOG + AGENTS + docs** - one bullet under `## 0.6.0` -> `### Added`; AGENTS.md: the two-pane shape, the `isTvMode` gate, the full destination list, and the trap that the TV settings tests now tap the RAIL (the old accordion-tap helper is gone on TV); docs/features.md: one line in the Android TV section.

- [ ] **Step 2: Full verification**

Run: `flutter analyze && flutter test`
Expected: clean; full suite green.

- [ ] **Step 3: Commit and push**

```bash
git add CHANGELOG.md AGENTS.md docs/features.md
git commit -m "docs: CHANGELOG/AGENTS/website for the TV settings two-pane layout"
git push origin main
```