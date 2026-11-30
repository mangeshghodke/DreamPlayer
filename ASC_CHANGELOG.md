# App Store Connect - "What's New"

Paste-ready release notes for the **What's New** field in App Store Connect
(App Store Connect → your app → the version → *What’s New*).

- One section per version, newest first.
- Plain language, no jargon, no internal filenames, no bug numbers. The App
  Review guidelines expect release notes a user can act on.
- **Hard limit: 4000 characters.** Each block below is well under that; the
  character count is noted per version so you can check after editing.
- Anything you are unsure of shipping should be left out - you cannot walk a
  note back once the build is live.

Character counts are kept in a table here rather than inside a version block, so
that copying a block for App Store Connect can never pick up a stray note:

| Version | Build | Characters (limit 4000) |
|---|---|---|
| 0.5.9 | 10 | 488 |
| 0.5.9 | 2 | 2874 |
| 0.5.9 | 1 | 1346 |
| 0.5.8 | 15 | 732 |
| 0.5.8 | 14 | 1672 |
| 0.5.7 | 7 | 1446 |
| 0.5.6 | 15 | 2607 |
| 0.5.5 | 71 | 3761 |
| 0.5.4 | 56 | 1756 |
| 0.5.2 | 51 | 1549 |
| 0.5.1 | 36 | 3833 |

A count is the length of the text you would paste - the block from its "New:"
or "Fixed:" line down to its last character, including the final newline - so
it can be reproduced with a plain character count after any edit.

---

## 0.5.9 (build 10)

Fixed:
• Playing a music file from a network share (SMB) no longer crashes the app.
• Embedded cover art now appears on the player's disc for FLAC and other music files played from a network share - previously only some formats showed art.
• Song title, artist and album now appear for MP4/M4A music files played from a network share - previously only the file name was shown.
• The app no longer freezes briefly at launch when the library contains many music files from a network share.

---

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

## 0.5.9 (build 1)

New:
• On-screen badges during playback are now two tidy lines: resolution (8K, 4K, QHD, FHD, HD or SD), HDR format, video codec and audio codec on the first line; the video and audio decoder (hardware or software) below them on the second line. Resolution, codec and decoder badges are on by default now, so they no longer go missing on phones.
• The playback stats panel moved to the right side of the screen and now also shows the audio decoder next to the video decoder, so you can see at a glance whether audio is decoded in hardware or software. Speed and position were removed from it - the seek bar already shows the position.
• The info (i) panel is now a full media details view: exact resolution, duration, video and audio codecs, frame rate, bitrates, sample rate, channel layout and both decoders.

Fixed:
• Audio channel layouts now display correctly for every layout - Dolby Atmos shows 7.1.4 instead of 16.0, and 7-channel audio shows 6.1 instead of 7.0.
• Dolby Vision titles now keep their video codec badge visible instead of it disappearing once playback starts.
• Audio codec names render cleanly (TrueHD shows as TrueHD, not a raw internal label).
• The info panel no longer shows 0 kbps when a file has no reported bitrate, and channel counts show just the layout (5.1, 7.1) without a redundant number.

---

## 0.5.8 (build 15)

New:
• Music files now play too: `.m4a`, `.flac`, `.wav`, `.mp3`, `.aac`, `.ogg`, `.opus`, `.wma` and more open in the player from Files, a network share, the WiFi transfer page, or the share sheet. Dolby Atmos in an `.m4a` is passed through to your TV or soundbar untouched.
• **"Keep screen on while playing"** (Settings → Player): the screen no longer auto-locks while the player is open - it used to follow the system's auto screen-off time.
• Playing a music file (`.mp3`, `.m4a`, `.flac`, `.wav`, …) now shows a spinning vinyl disc with the file's own cover art instead of a black screen, plus its format details - codec, sample rate, bit depth, channels, bitrate - and **Lossless / Hi-Res** badges for high-quality audio.

---

## 0.5.8 (build 14)

New:
• Photos and videos now send from the phone the same way as files - tap **Send files**, **Send folder** or **Send photos**, pick what to push, and it arrives on your computer's transfer page. On iOS, **Send photos** opens the Photos picker and keeps each item's original format (.heic photos, .mov videos); a progress bar shows while the items are being prepared so nothing looks frozen.
• **Extras on the details page**: behind-the-scenes videos, featurettes, clips and deleted scenes now appear as their own section on a movie or episode's details page, and extra files saved next to a video (names like `-deleted`, `-featurette`, `-trailer`) show up as a playable Extras list instead of mixed into the file list.
• **Hide spoilers** (Settings → Appearance): when enabled, the artwork for episodes you have not watched is blurred and their description and still photos stay hidden until you watch them.

Fixed:
• Sending a single photo or video no longer fails with "file could not be read" - the transfer page now receives it complete instead of cutting it short partway through.
• Multiple photos or videos again send as one zip archive instead of the page appearing to hang while preparing them.
• The three send buttons now stack vertically on a phone and sit side by side on a tablet, so their labels never clip on a small screen.

Changed:
• The skip intro / recap / credits button now hides itself 5 seconds after the scene starts, so a long recap no longer keeps a button on the screen for its whole length. It still appears just before the scene and returns if you jump back into it - and the same skip commands stay in the player menu the entire time.

---

## 0.5.7 (build 7)

New:
• Files deleted on your network storage are now cleaned up automatically: they disappear from Continue Watching and from any bookmarked folder on the home screen. Nothing is ever removed unless the server itself confirms the file is gone - if the server is just offline, everything stays.

Fixed:
• Using a swipe gesture (brightness/volume) no longer greys out the screen or stops the video - the swipe indicator crashed the player on the first swipe.

Changed:
• The default app icon is now the logo only; the logo with the "DreamPlayer" text is still available as a second choice in Settings.
• The brightness/volume swipe pill now matches the app's look - a semi-transparent pill on the side opposite your swipe, sized to the video so it never covers what you're watching.
• Swiping up on brightness no longer shows a warning; only pushing volume past 100% flashes the short battery warning.
• Unlocking the iPad no longer shows a stretched screen for a moment: you now see a brief soft reload - your app icon centred on the same colour as the selected tab at the bottom (it follows the accent colour you picked in Settings) - then the UI comes back the right size and playback continues where you left off.
• Ready for the foldable iPhone: the app adapts to the folded cover screen, the large open inner screen, and Split View - no stretched or overflowing layout at any size, and the inner display runs at its full 120 Hz refresh rate.

---

## 0.5.6 (build 10)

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
• Skip intro, recap and credits: an on-screen "Skip …" button appears near
  the segment, and the player's menu lists all three. Timestamps come from
  the file's own chapter names plus free community databases (TheIntroDB
  for movies and TV shows, AniSkip for anime) and are remembered, so they
  also work offline. Choose Off, a skip button, or automatic skipping in
  Settings → Player.
• Network servers (shared folders, WebDAV, Jellyfin) can now keep two
  addresses, one for your home network and one for when you are away, and the
  app switches to the other automatically when one stops answering.
• The player's three-dot menu has a "Playback stats" toggle: a small live
  overlay in the corner of the video shows the video and audio format, the
  playback speed and the current position while you watch.
• If the app froze or closed on its own, the "App crashed?" note in Settings
  now opens a report form right in the app: tick the debug log files to
  attach, write what happened, and tap Submit - no email app needed.
• Optional video upscaling (Settings → Player → Video upscaling) for SD,
  720p and 1080p videos on iOS 26+ Apple Silicon devices, using Apple's
  MetalFX to upscale to the display in real time. 4K and HDR/Dolby Vision
  video always play at native quality. An "Upscaled" chip in the player
  shows while it is active.
• Media servers (Jellyfin, Plex) now open with a library view: each library
  is an artwork card using the server's own images, and items inside show
  server posters instead of plain rows.
• Jellyfin: resume position and watched marks now sync with the server, so
  playback continues where you left off on any device signed into the same
  account, and watched checks match across devices.

Fixed:
• A brief stretched-UI flash right after unlocking the device.
• The "Skip intro/recap/credits" button now sits above the control bar and
  responds to taps (it previously overlapped the seekbar on iPhone/iPad and
  taps landed on the bar instead).

---

## 0.5.5 (build 71)

New:
• Night mode. It compresses the dynamic range so quiet dialogue comes up
  without the loud moments getting louder. It is part of the subscription;
  switching it off is always free.
• This version requires iOS 18.0 or newer (iPadOS 18.0). Devices on older
  versions can keep using the previous release.
• Press and hold the picture to play at double speed; lift your finger to
  return to the speed you had set. A small "2x" badge appears at the top while
  the boost is active. It is part of the subscription, like the other
  playback-speed changes; switching back is always free.
• List or Grid in the network browsers. The three-dot menu at the top right of
  the SMB, WebDAV, FTP, DLNA and Jellyfin browsers now has a View entry: List
  for the familiar rows, Grid for tiles with artwork - folders, films and
  episode stills. The choice applies to every network browser at once, takes
  effect straight away and is remembered.
• A second optional catalogue for titles the main one does not carry. It needs
  no account, key or sign-in. Switch it on in Settings → Metadata and films are
  matched from the catalogue code in the file name. What it brings is the same
  as any other match: poster, cast, release date, studio and genres.
• The Get info, Fix match and Group poster dialogs now search that optional
  catalogue too, alongside the ones already built in. They previously knew
  only about the main catalogue, so a key-less setup was told to add a key by
  the very dialog that could have done the job.
• A warning when the screen is pushed past 80% brightness, saying that it
  drains the battery faster. It appears once, at the moment you cross the line,
  and never blocks playback.

Fixed:
• A subscription or lifetime unlock no longer has to be restored by hand
  after an app update or a reinstall. The app now picks the purchase up on
  its own - the subscription screen steps out of the way by itself if it is
  open - and the Restore button no longer reports "No previous purchase
  found" for a purchase that is still on its way.
• The Restore button now reports the store's own answer. It could say
  "Purchase restored!" based on what the app already knew in memory, even
  when the store reported nothing. A half-finished or unreachable answer is
  no longer treated as "no purchase" or as success.
• Signing out of Media & Purchases now ends premium access. A purchase
  belongs to the Apple Account, so after signing in at the prompt an empty
  purchase history now ends the entitlement - premium features stop and the
  subscription screen returns.
• The subscription screen no longer flashes up in front of someone who has
  already paid, and after an update the unlock button no longer appears at
  all for an existing subscriber. The app knows the purchase the moment it
  starts; a brand-new install still asks the store as usual.
• Playing a file from a shared folder could stop after the iPad was locked,
  and could come back on the wrong audio track. The connection is now rebuilt
  after unlock, and the audio track you had chosen is restored.
• The whole screen could look stretched for a moment after unlocking the
  iPad or returning to the app. It now redraws at the correct size straight
  away.
• Picking a match from the optional catalogue could load the wrong film. The
  poster and description were fetched from the main catalogue instead, which
  answered with an unrelated title. The details now come from the catalogue
  that matched.
• A catalogue code written without its separator found nothing. The
  separator-less spelling is now tried as well, so both forms work.
• Some titles showed stray characters in their original name, because the
  optional catalogue leaves them in the text it returns.

---

## 0.5.4 (build 56)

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

---

## 0.5.2 (build 51)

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

## 0.5.1 (build 36)


Chapter navigation, made visible. Files that carry chapter markers - anime
openings, endings and previews are the common case - now show a tick on the
seekbar at every boundary, so you can see where they are instead of hunting.

New:
• Previous/next chapter buttons either side of play. The previous button
  restarts the chapter you are in when you are more than three seconds into it
  and steps back when you are not, so pressing it twice walks back rather than
  sticking - the same as a CD player.
• Double-tapping the seekbar jumps to the next chapter.
• Each jump names the chapter it landed on ("Next chapter · Opening").

The buttons appear only for files that actually have chapters. Plenty of films
have no chapter data at all, and those show nothing, as before.

• Chapters now work on network shares. Previously they only appeared for videos
  stored on the device, so a film on your NAS showed no markers and no buttons at
  all even though the very same file played with chapters from local storage.
  SMB, WebDAV and FTP sources all behave like local storage now.

In-app SMB for iPhone and iPad. Connect to a NAS or any SMB share from inside
the app instead of bouncing out to the system file picker: add a server,
browse its shares and folders, pin a folder to your home screen, and play
straight from the browser.

Also new:
• LAN server discovery - DreamPlayer sweeps your network for reachable SMB
  servers and shows each one's SMB version, so you can tell what you are
  looking at before connecting.
• Reachability dots - a saved server shows green when it is online and red when
  it is not. Previously the indicator was always red on iPhone and iPad.
• Remembered share names - a share with an unusual name can be added by hand once
  and will still be found the next time you open the server.
• Cleaner folder listings - Samba's "print$" printer share and the "." and ".."
  parent-directory entries no longer clutter the file list.
• Server named for you - add a server without typing a name and it is listed as
  its IP address.

Artwork, everywhere:
• One poster per film - change a poster or backdrop once and it now shows
  everywhere that title appears: the SMB page, the home card and Continue
  Watching. For series, a show or season pick reaches its episodes, while
  different seasons can still have their own artwork.
• Full artwork on iPad - a title's header image now shows the whole picture in
  portrait on any screen size, rather than a narrow cropped strip on a tablet.

Fixed:
• Opening a title's details screen could leave the app unresponsive for up to a
  minute - the loading spinner stopped dead and touches did nothing - before the
  page finally appeared. It was worst on a large library, and most likely when
  opening a title you had not opened before. Playback itself was never affected.
• 4K films were sometimes labelled "2K". Many 2160p releases are trimmed to a
  wide cinematic shape to save space, which leaves the picture a couple of pixels
  under the usual 4K width; those are correctly shown as 4K now. The resolution
  shown on a title's details page and in the player now always agree.
• Opening a file from an SMB share could fail the first time with "could not
  open the file". This is resolved.
• Bookmarked SMB folders could reconnect to the wrong share, which prevented
  resuming files inside them. If a folder still misbehaves, remove it from your
  home screen and add it again.
• Resuming a video that had a non-default audio track selected started from the
  beginning. Resume now lands where you left off.
• Resuming a video no longer plays a moment of the default audio track before
  switching to the one you chose.
• Series artwork no longer changes a few seconds after opening an episode, which
  left it out of step with the card it was opened from.

---

## How to use this file

1. Copy the block for the version you are submitting.
2. Paste it into the *What's New* field.
3. Start a new section at the top for the next version.

Keep the "Fixed" items phrased from the user's point of view ("opening a file
could fail") rather than as a changelog entry ("fixed the SMB open path"). Users
do not know or care which path is broken, only what they saw.