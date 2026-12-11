# Two-pane Settings on tablets and iPads (design)

Date: 2026-12-11
Status: approved (user picked the threshold in conversation)

## Intent and the why

TV already has a Kodi-style two-pane Settings screen (contributor request
2026-12-09): a category rail on the left, the selected category's settings on
the right. The user wants the same layout on tablets and iPads, because a
tablet has the width for it and the accordion wastes it - expand-and-scroll
for every setting is a phone-shaped interaction.

The rule is **available width, not device type**. Orientation matters only
through the width it produces, so rotation and a Split View resize
re-evaluate on their own with no orientation listener.

## The one open question, answered

Threshold: **760dp**. That is already this app's wide-screen line - the home
grid steps from 2 to 4 columns at the same width
(`LayoutStore.autoColumnsForWidth`) - so one number covers both instead of a
second threshold that drifts.

## Goals

- A window at least 760dp wide gets the two-pane Settings, on any platform.
- Phones keep the accordion in portrait (393-430dp). A phone in landscape
  (873-950dp) crosses the limit and DOES get the two-pane - the user asked
  for exactly this ("same for phone in landscape it should show"). This
  reverses the earlier "phones never" instruction, deliberately.
- Rotation and Split View resize re-evaluate automatically.

## Non-goals

- No new tablet-specific layout variant. The existing `_tvTwoPane()` is
  reused unchanged; the category sections are already shared `_sectionX()`
  builders, so the two layouts cannot drift.
- No change to TV behaviour. TV keeps its own gate ahead of the width one.

## Why nothing else has to change

Every TV-specific behaviour inside the two-pane is separately gated and
already falls back to its native form when `isTvMode` is false:

| Behaviour | On a tablet |
|---|---|
| Rail rows (`TvTile`) | plain `ListTile` - native look and touch |
| `TvOverscan` | passes its child through - no 36px TV inset |
| Option choosers (`_OptionChooser`) | normal `RadioGroup`; tap selects |
| "Keep screen on while playing" | stays visible - tablets sleep |
| Audio passthrough rows | stay hidden - they need HDMI |
| The D-pad key handlers (LEFT to the rail, DOWN to the bottom tab) | inert on touch, useful with a keyboard |

So the change is one predicate and one line. Anything keyed on the device
check rather than the width stays keyed on the device check.

## The change

1. `lib/utils/tv_helper.dart`: add `kWideScreenWidth = 760` (documented as the
   app's single wide-screen line) and `isWideScreen(BuildContext)` reading
   `MediaQuery.sizeOf(context).width`.
2. `lib/screens/settings_screen.dart`: the layout gate becomes
   `isTvMode(context) || isWideScreen(context)`, and the comment that says
   "Phone and tablet keep the single-column accordion" is corrected.

## Tests

New cases in `test/settings_two_pane_tv_test.dart` (or a sibling file), all
at non-TV widths so `isTvMode` stays false and only the new gate fires:

- tablet portrait 800x1280 -> two-pane (rail present, no section
  `ExpansionTile` for a category header)
- iPad portrait 768 -> two-pane
- iPad Split View 1/3 (320) -> accordion
- phone portrait 393x873 -> accordion
- phone landscape 873x393 -> two-pane
- a tablet-width window keeps the touch controls: the choosers stay
  `RadioGroup` (no `TvFocusWrap`), and "Keep screen on while playing" is
  still there
- the existing TV tests at 960dp keep passing unchanged

## Left to the builder

Nothing material. Rail width stays 264dp so the category labels never
truncate; a 760dp-wide window leaves 495dp for the pane, which is
comfortable for a label + subtitle + switch row.