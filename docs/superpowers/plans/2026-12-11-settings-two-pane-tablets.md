# Two-pane Settings on tablets and iPads Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Any window at least 760dp wide gets the two-pane Settings screen, on every platform, so tablets and iPads stop using the phone accordion.

**Architecture:** The layout gate in `SettingsScreen.build` becomes `isTvMode(context) || isWideScreen(context)`, with `isWideScreen` a new width predicate in `lib/utils/tv_helper.dart`. The TV two-pane is reused unchanged; every TV-only behaviour inside it is already gated on `isTvMode` and falls back to native on touch, so nothing else changes.

**Tech Stack:** Flutter, `flutter_test` widget tests with `tester.view.physicalSize` / `devicePixelRatio` to control the window size.

**Spec:** `docs/superpowers/specs/2026-12-11-settings-two-pane-tablets-design.md`

## Global Constraints

- The threshold is **760dp**, the app's existing wide-screen line (the home grid steps from 2 to 4 columns at the same width in `LayoutStore.autoColumnsForWidth`). Document it as that one line so the number never drifts.
- Gated on **width**, never on device type or orientation - a landscape phone gets the two-pane, an iPad's Split View half does not.
- TV behaviour must not change at all.
- Row-level gates that are keyed on the device check (audio passthrough needs HDMI, "Keep screen on" is hidden on TV) stay keyed on the device check. Only the layout gate widens.
- No new layout variant - reuse `_tvTwoPane()` and the shared `_sectionX()` builders.
- Single hyphens, not em-dashes, in all prose and comments.
- Single branch `main`; commit and push after each task.

## Review Focus

- **A landscape phone (873dp wide, 393 high) must get the two-pane** and must not overflow or clip - the pane is wide but only 393dp tall, so the rail and the pane both scroll. Pin: a test at 2400x1080 @ 2.75 asserting the rail renders and every category is reachable.
- **An iPad Split View 1/3 window (~320dp wide) must keep the accordion** - a false positive there would give a phone-width window the two-pane. Pin: a test at 320x1366 asserting an `ExpansionTile` section header exists and no rail.
- **The choosers must stay touch-correct on a tablet** - `RadioGroup`, not the TV `TvFocusWrap` rows, because `RadioGroup`'s arrow keys move the selection and a tablet user has no D-pad. Pin: a tablet-width test asserting `_OptionChooser` renders `RadioListTile` and no `TvFocusWrap`.
- **Rotation must re-evaluate without a listener** - the predicate reads `MediaQuery`, so a resize is enough. Pin: one test that re-pumps the same widget at a narrow size after a wide one and asserts the layout flipped.
- **A tablet must not inherit the TV's screen inset** - `TvOverscan` must stay `isTvMode`-gated. Pin: a tablet-width test asserting the settings content is not inset by 36px (`find.byType(Padding)` with the overscan values is absent at the root).

---

### Task 1: The width predicate

**Files:**
- Modify: `lib/utils/tv_helper.dart` (add the constant and predicate near `isTvMode`)
- Test: `test/settings_two_pane_tablet_test.dart` (new file)

**Interfaces:**
- Produces: `const double kWideScreenWidth = 760` and `bool isWideScreen(BuildContext context)`, both public in `package:dream_player/utils/tv_helper.dart`.

- [ ] **Step 1: Write the failing test**

Create `test/settings_two_pane_tablet_test.dart` with a `main()` that sets
`tester.view.physicalSize` / `tester.view.devicePixelRatio` per case and
asserts `isWideScreen` directly (build a `Builder` that captures it, since the
predicate needs a `BuildContext`):

```dart
testWidgets('760dp is the line: 759 is narrow, 760 is wide', (tester) async {
  bool? at1600x2; // 800dp
  await tester.pumpWidget(Builder(builder: (c) {
    at800 = isWideScreen(c);
    return const SizedBox();
  }));
  expect(at800, isTrue);
});
```

Add cases: 800x1280 @ 2.0 (800dp) is wide; 1440x3120 @ 2.75 (523dp) is narrow;
1600x1080 @ 2.0 (800dp) is wide; 320x1366 @ 2.0 (160dp) is narrow.

- [ ] **Step 2: Run the test to verify it fails**

Run: `flutter test test/settings_two_pane_tablet_test.dart`
Expected: FAIL - `isWideScreen` is not defined.

- [ ] **Step 3: Implement the predicate**

In `lib/utils/tv_helper.dart`, after `isTvMode`:

```dart
/// Width (logical pixels) at which a window counts as WIDE.
///
/// 760 is the app's single wide-screen line: the home grid steps from 2 to 4
/// columns at the same width (`LayoutStore.autoColumnsForWidth`), so one
/// number covers both instead of two thresholds that drift apart.
const double kWideScreenWidth = 760;

/// Whether the current window is at least [kWideScreenWidth] wide.
///
/// Width, not device type: a phone in landscape crosses it and gets the
/// two-pane Settings, an iPad's Split View half falls below it and keeps the
/// accordion. Reads [MediaQuery], so rotation and a Split View resize
/// re-evaluate on their own.
bool isWideScreen(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= kWideScreenWidth;
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `flutter test test/settings_two_pane_tablet_test.dart`
Expected: PASS (all four cases).

- [ ] **Step 5: Commit**

```bash
git add lib/utils/tv_helper.dart test/settings_two_pane_tablet_test.dart
git commit -m "feat: isWideScreen width predicate at the app's 760dp line"
```

---

### Task 2: Wire it into the Settings layout gate

**Files:**
- Modify: `lib/screens/settings_screen.dart:1437` (the `isTv` local) and `:1451` (the comment above the gate)
- Test: `test/settings_two_pane_tablet_test.dart` (extend)

**Interfaces:**
- Consumes: `isWideScreen` from Task 1.

- [ ] **Step 1: Write the failing test**

In the same test file, add a group that pumps `SettingsScreen` (copy the
`wrap` / `pumpTv` helpers from `test/settings_two_pane_tv_test.dart`, but
parameterise the view size). Cases:

| View (px @ dpr) | dp | Expected |
|---|---|---|
| 1600x2560 @ 2.0 | 800x1280 | two-pane: `find.text('Player')` is a rail row, and no `ExpansionTile` holds a category header |
| 1536x2048 @ 2.0 (iPad) | 768x1024 | two-pane |
| 640x2732 @ 2.0 (Split View 1/3) | 320x1366 | accordion: `find.byType(ExpansionTile)` finds widgets |
| 786x1732 @ 2.0 (phone portrait) | 393x866 | accordion |
| 1732x786 @ 2.0 (phone landscape) | 866x393 | two-pane |

Assert "two-pane" by the rail: every category label is visible without
expanding anything (`find.text('Audio')` findsOneWidget before any tap).
Assert "accordion" by the presence of an `ExpansionTile`.

- [ ] **Step 2: Run the test to verify it fails**

Run: `flutter test test/settings_two_pane_tablet_test.dart`
Expected: FAIL - the tablet and phone-landscape cases get the accordion.

- [ ] **Step 3: Change the gate**

In `lib/screens/settings_screen.dart`, replace the local and its use, and
correct the comment:

```dart
final isTv = isTvMode(context) || isWideScreen(context);
```

```dart
// Any wide window gets the two-pane: TV, tablets, iPads, and a phone in
// landscape (user request 2026-12-11 - the accordion is a phone-shaped
// interaction). A narrow window keeps the single-column accordion. The TV-only
// behaviour inside the two-pane is separately gated on isTvMode, so a tablet
// gets a native rail and touch choosers, not TV chrome.
child: isTv ? _tvTwoPane() : ListView(
```

Keep the local named `isTv` (it feeds only this gate; renaming it would touch
nothing else and is not needed).

- [ ] **Step 4: Run the test to verify it passes**

Run: `flutter test test/settings_two_pane_tablet_test.dart`
Expected: PASS.

- [ ] **Step 5: Verify nothing else moved**

Run: `flutter test test/settings_two_pane_tv_test.dart test/settings_two_pane_focus_test.dart test/settings_sections_extracted_test.dart`
Expected: PASS - the TV layout is untouched at 960dp.

- [ ] **Step 6: Commit**

```bash
git add lib/screens/settings_screen.dart test/settings_two_pane_tablet_test.dart
git commit -m "feat: two-pane Settings on any window 760dp or wider"
```

---

### Task 3: Pin the tablet keeps touch behaviour, not TV chrome

**Files:**
- Test: `test/settings_two_pane_tablet_test.dart` (extend)

**Interfaces:**
- Consumes: the gate from Task 2.

- [ ] **Step 1: Write the failing tests**

Four cases, each at a wide non-TV size (800x1280 @ 2.0):

1. `RadioGroup` reachable: open a chooser (Player -> Default playback engine
   is `_OptionChooser`; assert `find.byType(RadioListTile)` finds widgets and
   `find.byType(TvFocusWrap)` finds nothing inside it).
2. "Keep screen on while playing" is visible on a tablet (it is hidden on TV
   because a TV never sleeps): assert the localised label is found.
3. No TV overscan inset: `find.byType(TvOverscan)` finds a widget but the root
   content is NOT padded by 36 - assert the first `Padding` in the tree does
   not have `EdgeInsets.symmetric(horizontal: 36, vertical: 20)`. (Simplest
   honest check: `tester.getTopLeft` of a known row equals its expected
   position without a 36px inset.)
4. Rotation re-evaluates: pump at 800x1280 (two-pane), then re-pump the same
   widget at 393x866 (accordion) and assert the layout flipped - no listener
   was added.

- [ ] **Step 2: Run to verify the expected state**

Run: `flutter test test/settings_two_pane_tablet_test.dart`
Expected: PASS immediately if the separate gates are already correct (they
are, per the design) - the point of these cases is to pin that the widened
gate did not drag TV chrome along.

- [ ] **Step 3: Commit**

```bash
git add test/settings_two_pane_tablet_test.dart
git commit -m "test: a wide tablet keeps touch controls, not TV chrome"
```

---

### Task 4: Full verification and docs

**Files:**
- Modify: `CHANGELOG.md` (add to `## 0.6.0` -> Added)
- Modify: `AGENTS.md` (one line under the TV settings work)

- [ ] **Step 1: Run the whole suite**

Run: `flutter analyze && flutter test`
Expected: no issues, all tests pass.

Run: `cd android && ./gradlew :app:testDebugUnitTest`
Expected: BUILD SUCCESSFUL.

Run: `python3 tool/ios_native_check.py`
Expected: PASS.

- [ ] **Step 2: Docs**

CHANGELOG `## 0.6.0` -> Added:

```markdown
- **Settings is a two-pane screen on tablets and iPads too** (user request 2026-12-11): the category rail + right-pane layout that TV got is now used by any window at least 760dp wide, not just TV boxes. Because the gate is width, a phone in landscape gets it and an iPad's Split View half keeps the accordion - and rotating or resizing switches between them on its own. 760dp is the app's existing wide-screen line (the home grid steps from 2 to 4 columns there), so one number covers both. A tablet keeps native controls: the rail is a plain list and the option choosers are normal radio groups, not the TV focus-ring rows. Pinned by `test/settings_two_pane_tablet_test.dart`.
```

AGENTS.md: append to the "Settings is a two-pane screen on TV" bullet that the
gate is now `isTvMode(context) || isWideScreen(context)` with the 760dp line,
and that the row-level TV gates (passthrough needs HDMI, keep-screen-on hidden
on TV) are deliberately still device-keyed.

- [ ] **Step 3: Commit and push**

```bash
git add CHANGELOG.md AGENTS.md
git commit -m "docs: two-pane Settings on tablets/iPads"
git push origin main
```