# Quick wins #7, #16, #20 - design

Date: 2026-12-08
Status: DRAFT (awaiting approval)

## Intent and the why

Three remaining competitor-gap features from the iOS competitive gap
analysis in AGENTS.md, chosen by the user on 2026-12-07 to be built next.
The fourth remaining item, #13 sidecar audio tracks, is dropped by user
decision: "currently not needed". This batch keeps the same workflow as the
first quick-wins batch: TDD (failing test first), `main` branch only, push
immediately after each feature.

The why, per feature:

- **#7 Jellyfin transcode quality picker** - on a weak link or a codec the
  device cannot decode, playback stalls or fails. Infuse exposes the choice
  (1080p / 720p / low bitrate) at play time; we silently fall back to
  transcode only after a failure. The user should be able to ask for a
  smaller stream up front.
- **#16 Screenshot during playback** - to grab a frame for a chat, a bug
  report or a subtitle timing note. Competitors (VidHub, Outplayer) offer a
  one-tap capture.
- **#20 Rename / move / create folder** - organizing a media library from
  inside the player instead of a file manager. The browser has delete only
  today.

## Goals / non-goals / anti-goals

Goals:

- A quality choice reachable before playback starts (details screen) and
  during playback (player sheet), on Jellyfin sources only (the only server
  we own the URL for).
- A screenshot that works on both engines and both platforms for normal
  viewing, and reports honestly where a capture is impossible.
- File operations that never destroy data: rename refuses to clobber, move
  never overwrites, delete-style destructive flows keep their confirmations.
- Local (internal storage / USB / SD / SAF tree) scope for #20, matching the
  existing delete behavior.

Non-goals for this batch:

- #13 sidecar audio tracks (dropped by user decision 2026-12-07; MPV has
  `--audio-file`, Media3 would need MergingMediaSource muxing, iOS engine
  support unknown - planned as a future spike at most).
- Rename/move/create on SMB, WebDAV, FTP, Jellyfin, UPnP.
- Persisting the transcode quality choice.
- A screenshot gesture (three-finger swipe). Button only.
- Jellyfin Plex-style transcoding; Jellyfin only.

Anti-goals (failure even if it technically works):

- A screenshot that silently produces a black or blank image without saying
  so.
- A rename that overwrites an existing file.
- Transcode engaged without the user asking for it (the existing automatic
  fallback stays exactly as it is).
- The screenshot row appearing where pressing it can never work (PiP, TV
  is fine; PiP is not).

## Constraints found in the codebase

- Both engines render into real SurfaceViews (`ExoPlayerView` /
  `MpvSurfaceView`, hybrid composition), which is what makes PixelCopy a
  viable capture path on Android.
- `MediaMetadataRetriever.getFrameAtTime` is banned for DV/HDR content
  (documented: uniform ~1.5 KB black JPEGs on Qualcomm). The capture must
  not use it.
- The Jellyfin transcode URL builder already exists
  (`JellyfinClient.transcodeUrl`, `defaultTranscodeBitrateBps`), HLS
  playback and the "Transcoding" badge are already wired
  (`transcodeFallbackFor`, `stopActiveEncoding`).
- Jellyfin items reach `TmdDetailsScreen` (built via `JellyfinClient
  .videoItem`), so the details screen covers Jellyfin playback starts.
- The file browser already has long-press selection with a ⋮ menu
  (Download, Delete - Android only) and a rescan on resume; delete guards
  with `isDeletableTarget` and refuses network paths.
- iOS native changes must pass `tool/ios_native_check.py`; every new Swift
  file must be registered in `project.pbxproj`.
- All user-visible strings go in the 5 ARB files.

## Approaches and picks

### #7 Jellyfin transcode quality picker

Approaches considered:

1. **Long-press Play on the details screen only.** Cheapest, Infuse-like,
   but unreachable once playback has started - exactly when the user
   notices a stall.
2. **Details long-press + player sheet row.** The picker is available
   before and during playback; mid-playback changes reopen the stream at
   the current position via the existing reopen machinery. Slightly more
   wiring.
3. **Quality as a persisted per-server setting.** Fewer taps, but silently
   re-encoding every future playback of that server, which nobody asked
   for.

Pick: **2**. Session-only, explicit, both entry points. Non-goal 3 keeps
the transcode opt-in honest.

Details (my calls):

- Quality tiers: **Original** (direct play, the default, unchanged),
  **1080p** (8 Mbps, height 1080), **720p** (4 Mbps, height 720),
  **480p** (1.5 Mbps, height 480). Names are the output the user sees;
  they map to `VideoBitrate`, `MaxStreamingBitrate` and `Height` on the
  existing `master.m3u8` URL.
- The player sheet row reopens the same Jellyfin item with the chosen
  tier at the current playhead; it appears only for Jellyfin
  (`VideoItem.jellyfinServerId != null`). Original back to direct play is
  offered too.
- Transcoding costs DV/HDR and switches on the HLS live path (the existing
  "Transcoding" chip already tells the truth); the sheet shows the same
  warning so the choice is informed.

### #16 Screenshot during playback

Approaches considered:

1. **`MediaMetadataRetriever.getFrameAtTime`.** Ruled out by the
   documented DV/HDR black-frame trap.
2. **PixelCopy on the video SurfaceView (Android) / frame grab from the
   engine (iOS).** Captures what is actually on screen, works for both
   engines on Android, needs per-platform native methods.
3. **Per-engine software decode of a frame at the playhead.** Real frame
   data, HDR-accurate even, but a second decode of a 4K DV file for a
   500 KB image is absurd. Ruled out.

Pick: **2** with an honest failure surface.

Details (my calls):

- New channel method `captureFrame`: Android on `dreamplayer/exo_<id>`
  (PixelCopy the PlayerView's SurfaceView) and on `dreamplayer/mpv_player`
  (PixelCopy the MpvSurfaceView), iOS on `dreamplayer/exo_<id>` in
  `AvPlayerView` (native AVPlayer path via `AVAssetImageGenerator` at the
  current time). Answer: PNG bytes, or null/error when unsupported.
- Android HDR is expected: PixelCopy yields the composite as displayed
  (SDR conversion if the source is HDR/DV). Documented in the sheet copy.
- iOS software path: if the engine exposes no frame API, the row reports
  "not available for this playback path" rather than failing silently.
- After capture: a small sheet with **Save to Photos** and **Share**.
  Save on Android via MediaStore into `Pictures/DreamPlayer`; on iOS via
  the photo library. Share reuses the platform chooser (Android:
  FileProvider + ACTION_SEND, iOS: `UIActivityViewController`), mirroring
  the existing crash-log share helpers.
- Entry: the player ⋮ sheet row only (not PiP; TV gets the same row).

### #20 Rename / move / create folder

Approaches considered:

1. **Wrap the system file manager / SAF picker for "move".** Lowest code,
   but the user asked for in-browser management; an external picker for
  the destination is acceptable, but re-implementing move in a foreign
  app is worse.
2. **Native methods + in-browser move banner.** `renameFile`,
   `createFolder`, `moveSelection` in `FileBrowser.kt` +
   `FileBrowser.swift`; the destination is picked by navigating the
   browser itself (a "Move here" banner). More code, but the whole task
   happens in-app, matching the request.
3. **Local + SAF only, skip network.** Network move is a protocol each
   (SMB/WebDAV/FTP/Jellyfin) would need separately; delete already
   refuses them, so refusing keeps one behavior.

Pick: **2 scoped by 3** (local + tree only; network sources refuse with the
same honest `unsupported` message as delete).

Details (my calls):

- Android native: `File.renameTo` / `mkdirs` for file paths,
  `DocumentsContract.renameDocument` / `createDocument` /
  `moveDocument` for `content://`(tree) paths. Same safety guard as delete
  (`isDeletableTarget`, All Files Access check). Refuse when the
  destination name already exists - never clobber.
- iOS native: `FileManager` equivalents, with security-scoped bookmark
  re-resolution the same way playback paths already do it. Documented as
  local/files-bookmarks only.
- UI: the existing selection ⋮ menu gains **Rename** (enabled for exactly
  one selection, Android + iOS where native supports it) and **Move to
  folder** (any selection). Move flow: picking it arms a pending-move
  state; the user navigates; a banner at the destination offers "Move N
  items here" with a cancel. A **New folder** action in the folder view
  (non-root, non-selection) creates a directory after a name prompt.
- Pure helper `lib/utils/file_name_rules.dart`: valid name (no empty, no
  `/`, no dot-only), collision-safe suggestion. Unit-tested.

## What is left to the builder

- Exact native signatures on each platform (the picks above fix the
  method names).
- Where the screenshot bytes are cached before save/share (app cache dir).
- L10n key names and the sheet copy.
- Per-feature test files and the AGENTS.md / CHANGELOG.md / website updates.
- Update `docs/features.md` briefly for #7 and #16 (user-visible), and note
  #13 as "not planned for now" in the AGENTS.md roadmap list.