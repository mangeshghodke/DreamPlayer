# Per-series audio/subtitle preference (quick win #22)

Date: 2026-12-07
Status: implementing

## Goal

When a user picks an audio track (or subtitle track) for one episode of a
series, every later episode of the same show opens on that language/codec -
without changing the existing per-file behavior.

## Approach

- New pure helpers `lib/utils/series_track_pref.dart`: `seriesKeyFor` (TMDB
  provider key, else `seriesName`, else the parsed show title; movies get null),
  `TrackPreference` (language/codecs/label + JSON), `TrackInfo` (portable track
  shape), `matchTrackIndex` (language must match when the pref pins one, then
  codecs, then label, then the default flag).
- New store `lib/services/series_track_store.dart`: engine-agnostic preferences
  keyed by series key in SharedPreferences (audio + subtitle separately).
- Player wiring (`lib/screens/player_screen.dart`): on a user pick, also save
  the series preference (audio for Media3 + MPV, subtitle for both). On open,
  the existing per-file restore runs first; when it does not apply and the
  series key exists, load the series preference and apply the first match
  (Media3 audio restore site, MPV audio restore site, subtitle auto-select
  site). Latched once per open; skipped for movies and for "Watch from
  beginning".

## Tasks

1. Pure helpers + store with unit tests (failing first).
2. Audio wiring: save at the two pick sites, restore fallback at the two
   restore sites (source-reading pins for the wiring, since `player_screen`
   needs a live platform view).
3. Subtitle wiring: save at the pick sites, restore fallback ahead of the
   reading-language auto-select.
4. `flutter test` + `flutter analyze` green; commit; CHANGELOG + AGENTS.md.