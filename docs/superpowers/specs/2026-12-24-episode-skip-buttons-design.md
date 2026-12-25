# Design: Previous / Next Episode buttons in the player (issue #77)

Date: 2026-12-24
Issue: https://github.com/mangeshghodke/DreamPlayer/issues/77
Status: approved (short design, agreed in conversation 2026-12-24)

## Intent and why

A viewer watching a series or a multi-file folder has no quick way to switch
episodes from the player HUD. The center cluster's skip buttons jump between
CHAPTERS, which is useful for MKVs with embedded chapters but says nothing
about episodes. Switching manually today means backing out to the folder list
or scrubbing to the end to trigger auto-play next. Issue #77 asks for
dedicated Previous / Next Episode buttons beside the chapter buttons.

## Goals

- Two new center-transport buttons: Previous Episode and Next Episode.
- Placed OUTSIDE the chapter buttons (left and right); chapter buttons and
  play/pause keep their current order and behavior.
- Distinct look: slightly larger (48 vs the chapters' 40) with double-arrow
  icons, so episode navigation reads differently from chapter navigation.
- Ordering identical to auto-play next (`_orderedSiblings`).
- Visible only when the current folder lists more than one playable video.
  Standalone movies (and sources with no listing) show nothing.
- Edge states: Previous dimmed on the first sibling, Next dimmed on the last.
  Manual episode navigation does NOT wrap (unlike the audio transport row).

## Non-goals

- No change to the audio-only transport row (it already has wrapping track
  prev/next in the bottom bar).
- No auto-play, repeat or paywall interaction. Navigation is table-stakes.
- No new sources: buttons appear wherever `_orderedSiblings` can already
  list (local, SMB, content://, Jellyfin). WebDAV/FTP/UPnP stay without
  them, same as auto-play next is sequential-only there.

## Approaches considered

1. **Reuse `_orderedSiblings` + extend `_pickSibling` with a `wrap` flag, and
   load a sibling snapshot (count + index) at every video open.** CHOSEN.
   The navigation code exists and is verified on both engines; this only adds
   a video-path load and edge-awareness.
2. Keep the full siblings list in a field and compute edges from it. More
   memory held per playback for no benefit; the list is refetched on every
   open anyway.
3. Always-enabled buttons that no-op at the ends. Simpler, but the issue
   explicitly asks for dimming, and a dead tap reads as a bug.

## Design

- New state: `_siblingsTotal` / `_siblingsIndex` (nullable ints), loaded
  fire-and-forget at open for VIDEO (and the existing audio path keeps
  working; both write the same fields). Loading resets to null so buttons
  hide until known.
- `_pickSibling(int delta, {required bool wrap})`: wrap=false returns null at
  the ends instead of wrapping. Audio call sites pass wrap: true.
- `_episodeButton()` mirrors `_chapterButton`'s platform split: real
  `_TvControlButton` on TV (with ValueKey), bare GestureDetector + Icon on
  touch. Enabled only when `ready && sibling data known && not at the edge`.
- Row order: prev episode · prev chapter · [TV ±10s] · play/pause ·
  [TV ±10s] · next chapter · next episode. With no chapters the episode
  buttons sit directly beside play/pause.
- `FittedBox(scaleDown)` around the transport Row so a narrow phone with
  chapters AND a multi-video folder cannot overflow.
- Icons: `Icons.keyboard_double_arrow_left` / `Icons.keyboard_double_arrow_right`,
  size 48 (chapters 40, play 72).
- ValueKeys: `transport_prev_episode`, `transport_next_episode` (the TV
  control-key rule from the 2026-12-10 focus fix).

## Left to the builder

- Exact loading point for the video-path snapshot (inside `_openCurrent`'s
  flow, after `_current` is final for the open).
- Whether the index refresh after `_playSibling` rides the natural
  `_openCurrent` reload (it should).
- Test file naming and any additional pins beyond the listed ones.
