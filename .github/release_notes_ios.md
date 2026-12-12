# iOS release notes (App Store Connect "What's New")

**Use this file for App Store Connect What's New - NOT `CHANGELOG.md`.**

`CHANGELOG.md` is written for the Android sideload audience (GitHub Releases)
and deliberately contains things App Store review rejects. Guideline 2.3.10
("Accurate Metadata") flagged 0.5.1 (36) because the notes named another
platform and carried engine/implementation detail.

## Rules for this file

- **Never claim USB DAC high-resolution / bit-perfect output.** The iOS path sets the audio session but never requests a sample rate, so Core Audio mixes to the route's default (~44.1 kHz) and a 24-bit/96 kHz FLAC is resampled - say "decodes hi-res formats", not "hi-res output to USB DACs", until `setPreferredSampleRate` is implemented and verified on a device with a DAC.
- **Never name another platform.** No "Android", no "on Android it's...".
  Every iOS user has an Android phone; it is not a comparison they asked for.
- **No engine names.** "MPV", "libmpv", "Media3", "ExoPlayer" are Android
  implementation detail. Describe the behaviour instead: "plays", "the
  fallback player".
- **No internal identifiers.** No `SystemCodec`, `Activity`, `HTTP 400`,
  pixel widths, dB figures, class or function names, or commit details.
- **Only ship what iOS users got.** A large part of each changelog entry is
  Android-only. If it is not visible or reachable on iOS, it does not go here.
- Lead with user-visible behaviour, one line per change, ~4000 character cap.

## Which build each section describes

A section must only claim what is **actually in that build**, not what is on
`main`. TestFlight 43 was commit `9d75ae3`; build 49 (commit `a550985`) added
only the folder-first share ordering; build 50 (`51aeb6d`) carried an earlier
version of the episode label as a separate chip with its own setting, and build
51 (`5a7b47d`) replaces it with the title line shipped here. Anything committed
after the section's build belongs in the *next* section.

An earlier draft of this file advertised chapter markers in 0.5.1, which was
true of the intended build but not of the one that was reviewed. Verify with
`git log <build-commit>..main` before writing a section, not `git log v0.5.1..main`.

---

## 0.6.0 (build 2)

Fixed:
• The subscription status now appears only inside Premium, as a green Active or Trial pill, instead of being duplicated on the category list.
• Restore Purchases now lives inside Premium, so the subscription status and recovery action are together in one place.

## 0.6.0 (build 1)

Fixed:
• Settings categories no longer collapse (and unrelated ones no longer pop open) when the subscription rows appear or disappear - expanding a category and switching the free-user simulation used to close the category you were reading and open another one.
• The 7-day free trial restarts with a full week when the "simulate trial expired" debug switch is switched off again, and the remaining time now counts from the full week instead of showing an hour less than what is actually left.

## 0.5.9 (build 5)

Fixed:
• Music files now reliably show their embedded cover art, song title, artist, album and lyrics on iPhone/iPad, including files played from a network share. The previous build read the tags through a metadata key API that changed in the latest iOS, so the tags were not found; tags are now matched by their raw file keys, which is stable across iOS versions.

---

## 0.5.9 (build 2)

New:
• Music files played from a network share (SMB, WebDAV, Jellyfin, DLNA) now show their embedded cover art on the player's disc, plus the song's title, artist and album from the file's own tags - no online lookup needed. FTP and self-signed servers are supported too.
• While playing a music file, the player now looks like a music app: one codec badge (AAC, Lossless, Hi-Res) at the top, the controls (shuffle, previous, play/pause, next, repeat) at the bottom under the progress bar, and the notification and lock screen show the song's own title and cover art instead of the file name. The info panel lists full audio properties: title, artist, album, format, sample rate, bitrate, channels, file size and location. In landscape, the disc moves to the right half of the screen and the song details stay on the left.
• A button in the top bar switches between the vinyl disc and a plain cover-art display.
• Music files always use the built-in audio engine, which also supports true high-resolution output to USB DACs.
• Tapping a music file now plays it right away instead of opening an empty details page. Movies and series still open their details page first.
• While playing music, the codec badge (AAC, Lossless, Hi-Res) moved below the video area, just above the progress bar, and is smaller - it shows only the codec in use.
• The info panel while playing music is now a tidy "Audio info" sheet: song title, artist, album, format, sample rate, bit depth, bitrate, channels, file size and location, each on its own card. It shows one title only (the song's own tag), and the picture settings button is hidden for music.

Fixed:
• Files in plain PCM/WAV format no longer show an unreadable "RAW" codec badge - they show PCM or WAV and count as lossless.
• Music files on a network share (SMB) now show their song title, artist, album and cover art on iPad too - the share's streaming link previously hid the file's own tags.
• The info panel while playing music no longer says "Media3" as the engine on iPhone/iPad - it now correctly names the built-in player engine used on this device.
• Music files in FLAC, WAV and MP3 format now show their embedded song title, artist, album and cover art on iPhone/iPad too (previously only MP4/M4A showed tags there), including files on network shares.
• Songs with embedded synced lyrics now show them while playing: the current line is highlighted under the song title and follows the playback position. The info panel lists whether lyrics are synced.
• Fixed: the progress bar now works on music files that are reported as non-seekable (for example some Dolby Atmos .m4a files) - seeking no longer restarts the song.
• Music playback now uses one dedicated engine on this device, so seeking in music files always works, including formats that report as non-seekable.
• The music info panel shows only the essentials (title, artist, album, format, quality, duration, lyrics, file location) instead of repeating bitrate, channels and sample rate.
• A lyrics button in the top bar swaps the cover art for the full lyric sheet in the middle of the screen, over a blurred full-screen copy of the album art. Words fade in one by one as they are sung (karaoke style), long lines wrap instead of being cut off, the list opens at the line you are currently at and glides smoothly to each new line, lines you have passed fade out while upcoming lines fade in, the song title hides while lyrics are shown, and tapping any line jumps the song to that line. In landscape the lyrics sit on the left and the album art on the right; the blurred album art now fills the background of the whole music screen, and long song titles scroll automatically instead of being cut off.
• If a song has no lyrics embedded in the file, the app now looks them up online automatically (free LRCLIB service, no account needed), and the lyrics button appears whenever lyrics are found.

---

## 0.5.9

New:
• **On-screen badges are now two tidy lines during playback**: resolution (8K, 4K, QHD, FHD, HD or SD), HDR format, video codec and audio codec on the first line; the video and audio decoder (hardware or software) below them on the second line. Resolution, codec and decoder badges are on by default now, so they no longer go missing on phones.
• **The playback stats panel moved to the right side of the screen** and now also shows the audio decoder next to the video decoder, so you can see at a glance whether audio is decoded in hardware or software. Speed and position were removed from it - the seek bar already shows the position.
• **The info (i) panel is now a full media details view**: exact resolution, duration, video and audio codecs, frame rate, bitrates, sample rate, channel layout and both decoders.

Fixed:
• Audio channel layouts now display correctly for every layout - Dolby Atmos shows 7.1.4 instead of 16.0, and 7-channel audio shows 6.1 instead of 7.0.
• Dolby Vision titles now keep their video codec badge visible instead of it disappearing once playback starts.
• Audio codec names render cleanly (TrueHD shows as TrueHD, not a raw internal label).
• The info panel no longer shows 0 kbps when a file has no reported bitrate, and channel counts show just the layout (5.1, 7.1) without a redundant number.

---

## 0.5.8

New:
• Pick a subtitle font file from device storage: the subtitle font picker (CC → Subtitle settings → Font) has a "Pick a font file from this device…" row - choose any `.ttf` / `.otf` / `.ttc` / `.woff` from Files, iCloud Drive, Downloads or any provider. The font is copied into the app and its own name is read from the file, so it works offline and shows correctly in the preview and during playback.
• **Extras on the details page**: "Behind the scenes", featurettes, clips and bloopers from the movie/TV database now show as their own section on the details page, and extra files saved next to a video with names like `-deleted`, `-featurette` or `-trailer` are pulled out of the file list into a playable Extras section.
• **Hide spoilers** (Settings → Appearance): when on, artwork for episodes you have not watched yet is blurred and their description and still photos stay hidden until you watch them.
• **"Keep screen on while playing"** (Settings → Player): the screen no longer auto-locks while the player is open - it used to follow the system's auto screen-off time.
• **Music playback got a proper look**: playing an `.mp3`/`.m4a`/`.flac`/`.wav`… file now shows a spinning vinyl disc (the file's own embedded cover art when it has one) instead of a black screen, with the track's format underneath - codec, sample rate, bit depth, channels, bitrate - and **Lossless / Hi-Res** badges when it qualifies.
• **Music files now play too**: `.m4a`, `.flac`, `.wav`, `.mp3`, `.aac`, `.ogg`, `.opus`, `.wma` and more open in the player from Files, any network share, the transfer page, or the share sheet ("Open in…"). Dolby Atmos in an `.m4a` is passed through to your TV or soundbar untouched.

Fixed:
• The "Skip intro / recap / credits" button now appears on the first watch of a new episode or movie, not only on the second play - the lookup waited for title metadata that arrives a moment after playback starts on a fresh title, and now re-checks as soon as it lands.
• The "Skip intro / recap / credits" button now hides itself 5 seconds after the scene starts, so a long recap no longer keeps a button on the screen for its whole length. It still shows a few seconds before the scene, and it returns if you jump back into the scene - the same skip commands stay in the player menu the whole time.
• **Send photos / Send files / Send folder** transfers now arrive complete on your computer - a single photo or video no longer fails with a truncated "file could not be read", and multiple photos or videos again send as one zip archive instead of the page appearing to hang while preparing them. A progress bar under the buttons shows while the items are being prepared, and the three buttons stack vertically on a phone and sit side by side on a tablet so their labels never clip on a small screen.

---

## 0.5.7

New:
• Files deleted on your network storage are now cleaned up automatically: they disappear from Continue Watching and from any bookmarked folder on the home screen. Nothing is ever removed unless the server itself confirms the file is gone - if the server is just offline, everything stays.

Fixed:
• Using a swipe gesture (brightness/volume) no longer greys out the screen or stops the video - the swipe indicator was crashing the player frame on the first swipe.

Changed:
• The default app icon is now the logo only; the logo with the "DreamPlayer" text is still available as a second choice in Settings.
• The brightness/volume swipe pill now matches the app's look - a semi-transparent pill on the side opposite your swipe, sized to the video so it never covers what you're watching.
• Swiping up on brightness no longer shows a warning; only pushing volume past 100% flashes the short battery warning.
• Unlocking the iPad no longer shows a stretched screen for a moment: you now see a brief soft reload - your app icon centred on the same colour as the selected tab at the bottom (it follows the accent colour you picked in Settings) - then the UI comes back the right size and playback continues where you left off.
• Ready for the foldable iPhone: the app adapts to the folded cover screen, the large open inner screen, and Split View - no stretched or overflowing layout at any size, scroll position survives folding, and the inner display runs at its full 120 Hz refresh rate.

---

## 0.5.6

New:
• A Shortcuts app action, "Play URL in DreamPlayer": run it from the Shortcuts
  app - or share a video link to it - and the address opens straight into
  playback.
• Play .strm shortcut files and M3U/M3U8 playlists. A .strm file that holds a
  video link is followed automatically, and a playlist plays its entries in
  order.
• Plex servers can be browsed in the app. Add a Plex Media Server from the +
  menu under Network sources and sign in once with your Plex account; the
  server's movie and show libraries then appear with posters, and tapping an
  item plays it directly over your network.
• Skip intro and skip credits now appear while the playhead is inside an
  opening or closing chapter - matched from the chapter names, or from the
  optional online intro database - as a row in the player's menu and as an
  on-screen pill.
• Network servers (shared folders, WebDAV, Jellyfin) can now keep two
  addresses, one for your home network and one for when you are away, and the
  app switches to the other automatically when one stops answering.
• The player's three-dot menu has a "Playback stats" toggle: a small live
  overlay in the corner of the video shows the video and audio format, the
  playback speed and the current position while you watch.

---

## 0.5.5

New:
• Night mode. It compresses the dynamic range so quiet dialogue comes up
  without the loud moments getting louder. It is part of the subscription;
  switching it off is always free.
• This version requires iOS 18.0 or newer (iPadOS 18.0). Devices on older
  versions can keep using the previous release.
• List or Grid view in the shared-folder browsers. The three-dot menu at the
  top right of the SMB, WebDAV, FTP, DLNA and Jellyfin browsers now has a
  View entry: List for the familiar rows, Grid for tiles with artwork -
  folders, films and episode images. The choice applies to every one of those
  browsers at once and is remembered.

• Pushing the screen brightness past 80% now flashes a short warning that it
  drains the battery faster, the first time you cross that point.

• Another key-free film catalogue is available in Settings → Metadata. It
  matches a film by its catalogue code - SVFLA-012 and SVFLA012 are the same
  film - and brings the poster, cast, release date, studio and genres.
• Press and hold the picture to play at double speed; lift your finger to
  return to the speed you had set. A small "2x" badge appears at the top while
  the boost is active. It is part of the subscription, like the other
  playback-speed changes; switching back is always free.

Fixed:
• A subscription or lifetime unlock no longer has to be restored by hand
  after an app update or a reinstall. The app now picks the purchase up on
  its own - the subscription screen steps out of the way by itself if it is
  open - and the Restore button no longer reports "No previous purchase
  found" for a purchase that is still on its way.
• The Restore button now reports the store's own answer. It could say
  "Purchase restored!" based on what the app already knew in memory, even
  when the store reported nothing, and could close the sheet without having
  waited for the store. A half-finished or unreadable answer is no longer
  treated as "no purchase", and a store that cannot be reached says so
  instead of claiming success.
• Signing out of Media & Purchases now ends premium access. A purchase
  belongs to the Apple Account, so at the sign-in prompt the Restore button
  raises, an empty purchase history afterwards now ends the entitlement -
  premium features stop and the subscription screen returns.
• The subscription screen no longer flashes up in front of someone who has
  already paid.
• After an update, the unlock button no longer appears at all for someone
  who is already subscribed. The app now knows the purchase the moment it
  starts, so there is nothing to restore and nothing to tap. A brand-new
  install still asks the store as usual.
• The "Restore Purchases" sheet no longer closes itself the instant it opens.
  Opened on purpose, it now stays up so the Restore button can be used.
• After an update, the app now waits for the store to answer before it
  decides you have no purchase - so the unlock button no longer sits there
  for a few seconds at someone who is already subscribed.
• A subscription that has expired while the app was in the background no
  longer unlocks the premium features, and a purchase made elsewhere (the App
  Store tab, a redemption code) starts unlocking them without restarting the
  app.
• The volume swipe no longer goes past 100% on iPhone and iPad, and the
  "Volume boost" setting is gone there. Pushing it past 100% had to rebuild
  the audio session, which reloaded the picture on every step of the swipe.
• Bass boost is gone. It had the same problem - switching it rebuilt the
  audio session and reloaded the picture - and it was only offered while
  spatial audio was switched on. Night mode and spatial audio are
  unchanged.
• After unlocking the iPad - or coming back to the app - the interface no
  longer looks stretched for a moment.
• A file on a network share keeps playing after the iPad has been locked: the
  app reconnects to the share on its own, and the audio track you had chosen
  is restored instead of the file's default one.
• The Get info and Fix match dialogs now search the key-free catalogues
  alongside the others, so a film can be matched even without a key for the
  catalogues that need one.
• A film matched through one of those catalogues keeps its own details. The
  poster and synopsis could previously be fetched from a different catalogue
  and show an unrelated film.

---

## 0.5.4

New:
• Search your library from the Home screen. A search button matches shows,
  seasons, episodes and films by title, file name or episode code as you type -
  accents and capitals do not matter - and works without a connection. Every
  result opens the same page as the matching card on the Home screen.
• Keyboard shortcuts when a hardware keyboard is attached: K or Space to play
  and pause, J and L to skip back and forward ten seconds, F for fullscreen,
  and the left and right arrows to skip while the controls are hidden.
• A system AirPlay button in the player, so a speaker or TV can be picked
  without leaving the app. Audio always follows the chosen route; for some
  file types only the sound can be sent and the picture stays on this device.
• The Now Playing card on the lock screen and in Control Center now shows the
  matched poster instead of a blank tile, and its skip-back and skip-forward
  buttons jump ten seconds, stopping cleanly at either end. The card now also
  shows the resolved title - with the season and episode (e.g. S02E05 · The
  Long Way Home) - instead of the raw file name.
• The 4:3, 16:9, 1.85:1 and 2.39:1 choices in the aspect-ratio menu now give
  the video exactly that frame instead of approximating it on the full screen.
  Fit, Crop and Stretch are unchanged.
• Subtitles now look the way you want them to. Settings → Subtitles covers the
  font, size, text colour and opacity, background colour and opacity, edge
  style (outline, drop shadow or none), vertical position and sync delay, with
  a live preview that updates as you go. Every text subtitle format follows the
  style; image-based subtitles keep their own artwork. The same screen is one
  tap away from the player's subtitle menu.
• The subtitle font list now includes the full Google Fonts catalogue, with
  search and every name previewed in its own typeface, plus nine families that
  are built into the app and work with no connection at all. A chosen family
  applies to the video itself, not only to the preview - including while
  watching something from a shared folder.

Fixed:
• A font downloaded from the catalogue could be ignored by the player and the
  subtitles would fall back to the default typeface. Families whose names
  contain a space were the most likely to hit this.
• Chapter markers on the seekbar and the previous/next chapter buttons now
  stay visible after changing the audio track.
• Changing the audio track no longer plays the default track for a moment
  before switching to the one you chose.

---

## 0.5.2

New:
• Five app icons to choose from in Settings → Appearance. Pick the original logo
  and wordmark, the logo on its own, or the logo in red, green or cyan; the
  change applies straight away, with no reinstall. The wordmark-free logo is
  handy when your device already prints the app name underneath the icon.
• An optional second metadata catalogue in Settings → Metadata, for titles the
  main catalogue does not carry. It needs no account, key or sign-in and matches
  films by name, release code or numeric ID, with poster art and details like
  any other match. It is off until you switch it on, covers films only, and
  titles that already match are unaffected.
• The player now names the episode you are watching: the show title is
  followed by the season and episode, such as S02E05 · The Long Way Home, on
  the same line. The code appears for every episode, and the episode name
  whenever one is available. Films are unchanged.

Fixed:
• The icon picker could fail to open on smaller screens.
• The file browser no longer offers a Delete option on iPhone and iPad, where it
  had no effect.
• Pulling down to refresh the list of shared folders no longer reports that the
  folder could not be read.
• Every shared folder on the server now appears in the list, not just folders
  with common names.
• Restoring a purchase now asks the App Store directly and re-reads what your
  account owns, instead of relying on a delayed notification.
• Folders now come before files when you browse a shared folder, each in
  alphabetical order.

---

## 0.5.1

• In-app SMB on iPhone and iPad - browse shares, pin folders to Home and
  play, without leaving the app.

• Fixed a freeze that could make a title's details page hang for up to a
  minute on iPhone and iPad.

• Chapter markers now appear on the seekbar, with previous/next chapter
  buttons either side of play/pause. They now work on network shares and
  in-app SMB as well as local files.

• Browsing an SMB share is faster and more reliable: files open first
  time, bookmarked folders reconnect to the right share, printer and
  parent-folder entries no longer appear in listings, and saved servers
  show green when reachable. Servers saved without a name now show their
  address.

• Resume position and audio track selection now survive switching audio
  track, so playback no longer restarts from the beginning.

• Episode and movie artwork appears in more places and loads faster.

• Adjustable episode-list thumbnails (Settings → Layout), and titles stay
  readable offline.

• Changing a poster or backdrop now applies everywhere that title appears.

• Fixed artwork and layout issues on larger iPad screens.
