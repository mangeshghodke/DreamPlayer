import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/hdr_format.dart';
import '../models/video_item.dart';
import '../services/continue_watching.dart';
import '../services/app_debug_log.dart';
import '../services/badge_prefs.dart';
import '../services/audio_track_store.dart';
import '../services/series_track_store.dart';
import '../services/anime4k_shader_store.dart';
import '../services/hdr_toys_shader_store.dart';
import '../services/default_engine_store.dart';
import '../services/exo_player.dart';
import '../services/media_probe.dart';
import '../services/thumbnail_store.dart';

import '../services/image_cache_service.dart';
import '../services/file_browser.dart';
import '../services/jellyfin_client.dart';
import '../services/playback_modes.dart';
import '../services/auto_play_store.dart';
import '../services/decoder_mode.dart';
import '../services/smb_client.dart';
import '../services/http_stream_proxy.dart';
import '../services/resume_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/tmdb_client.dart';
import '../services/simkl_client.dart';
import '../services/watched_store.dart';
import '../services/sidecar_subtitle_service.dart';
import '../services/spatial_audio_store.dart';
import '../services/audio_art_style_store.dart';
import '../services/audio_downmix_store.dart';
import '../services/audio_transcode_store.dart';
import '../services/ios_upscale_store.dart';
import '../services/mpv_pip.dart';
import '../services/mpv_surface_view.dart';
import '../services/mpv_downmix_store.dart';
import '../services/mpv_interpolation_store.dart';
import '../services/mpv_user_config.dart';
import '../services/tone_map_store.dart';
import '../services/picture_profile_store.dart';
import '../services/subtitle_fonts.dart';
import '../services/subtitle_style.dart';
import '../services/downloaded_subtitles_store.dart';
import '../services/opensubtitles_client.dart';
import '../services/open_intent.dart';
import '../services/download_manager.dart';
import '../services/intro_db.dart';
import '../utils/chapter_nav.dart';
import '../services/aniskip_client.dart';
import '../services/aniskip_store.dart';
import '../services/skip_pill_autohide_store.dart';
import '../services/introdb_client.dart';
import '../services/introdb_app_client.dart';
import '../services/skip_segment_prefetch.dart';
import '../utils/skip_segment_prefetch.dart' show episodeNumbersForPrefetch;
import '../utils/skip_segments.dart';
import '../utils/episode_label.dart';
import '../utils/series_track_pref.dart';
import '../utils/gesture_safety.dart';
import '../utils/screen_orientation.dart';
import '../utils/mpv_audio_select.dart';
import '../utils/mpv_hdr_mode.dart';
import '../utils/mpv_interpolation.dart';
import '../utils/mpv_http_headers.dart';
import '../utils/os_version.dart';
import '../utils/mpv_volume.dart';
import '../utils/subtitle_text_style.dart';
import 'download_screen.dart';
import '../services/subtitle_languages.dart';
import '../services/subtitle_prefs.dart';
import '../services/keep_screen_on_store.dart';
import '../services/system_controls.dart';
import 'subtitle_settings_screen.dart';
import 'opensubtitles_sheet.dart';
import '../utils/codec_info.dart';
import '../utils/vc1_codec.dart';
import '../utils/file_info_extractor.dart';
import '../utils/tv_helper.dart';
import '../widgets/tv_tile.dart';
import '../widgets/tv_text_field.dart';
import '../utils/thermal_policy.dart';
import '../services/thermal_monitor.dart';
import '../widgets/airplay_button.dart';
import '../widgets/format_chip.dart';
import '../widgets/gesture_warning_pill.dart';
import '../widgets/stats_hud.dart';
import '../widgets/tv_mouse_pointer.dart';
import '../widgets/vinyl_disc.dart';
import '../widgets/screenshot_sheet.dart';
import '../services/screenshot_capture.dart';
import '../widgets/ac3_volume_controls.dart';
import '../utils/audio_format_info.dart';
import '../services/lrclib_client.dart';
import '../utils/lrc_lyrics.dart';
import '../utils/media_extensions.dart';
import '../utils/screen_flip.dart';
import '../utils/stream_quality.dart';
import '../utils/playback_stats.dart';
import '../utils/remote_head_fetch.dart';
import '../utils/audio_head_parse.dart';
import 'player_error.dart';
import '../services/entitlements.dart';
import 'paywall_sheet.dart';
import '../l10n/app_localizations.dart';

/// Whether the app is running under `flutter test`.
const bool _inTests = bool.fromEnvironment('FLUTTER_TEST');

enum _SwipeType { brightness, volume }

enum _PanAxis { horizontal, vertical }

const double mpvPictureAdjustmentMin = -100;
const double mpvPictureAdjustmentMax = 100;

double normalizeMpvPictureAdjustment(double value) =>
    value.clamp(mpvPictureAdjustmentMin, mpvPictureAdjustmentMax).toDouble();

/// Heuristic for deciding whether an mpv playback-error string is really a
/// video-decode failure (vs. an IO/network error that a software retry would
/// never fix). mpv's mid-stream codec deaths typically surface as
/// "Could not open codec." - with the given error messages reaching the app as
/// free text, we treat any message mentioning a codec/decoder/hardware/pixel
/// format as a candidate for the automatic software-decode retry.
bool mpvErrorLooksLikeCodec(String msg) {
  final lower = msg.toLowerCase();
  return lower.contains('codec') ||
      lower.contains('decoder') ||
      lower.contains('decod') ||
      lower.contains('pixfmt') ||
      lower.contains('pixel format') ||
      lower.contains('hardware');
}

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({
    super.key,
    required this.video,
    this.startFromBeginning = false,
    this.initialEngine = PlayEngine.media3,
  });

  final VideoItem video;

  /// When true, ignore any saved resume position and play from the very
  /// beginning of the video (the "Watch from beginning" entry point).
  final bool startFromBeginning;

  /// Which playback engine to start with: the native ExoPlayer/Media3
  /// platform view (hardware-first, software fallback, DV/HDR) or the bundled
  /// libmpv engine (hardware-first via `hwdec=mediacodec`, its own
  /// internal software fallback, hybrid-composition SurfaceView - SDR by
  /// design until a libplacebo build lands).
  final PlayEngine initialEngine;

  /// Push route for the player. Fades in over solid black instead of the
  /// default Material slide - the slide left the details/folder route fully
  /// visible in the uncovered half (and through any platform-view gap), which
  /// read as "opacity none" behind the player.
  static Route<void> route({
    required VideoItem video,
    bool startFromBeginning = false,
    PlayEngine initialEngine = PlayEngine.media3,
  }) {
    return PageRouteBuilder<void>(
      pageBuilder: (_, _, _) => PlayerScreen(
        video: video,
        startFromBeginning: startFromBeginning,
        initialEngine: initialEngine,
      ),
      transitionDuration: const Duration(milliseconds: 200),
      reverseTransitionDuration: const Duration(milliseconds: 160),
      transitionsBuilder: (_, animation, _, child) {
        return FadeTransition(
          opacity: animation,
          child: ColoredBox(color: Colors.black, child: child),
        );
      },
    );
  }

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

/// The active playback engine. Media3 is the default (and handles DV/HDR);
/// libmpv (media_kit) is the user-pickable second engine - chosen up front on
/// the details screen ("Play with MPV") or from the Media3 error surface
/// ("Try with MPV"). Media3 never auto-switches to mpv.
enum PlayEngine { media3, mpv }

class _PlayerScreenState extends State<PlayerScreen>
    with WidgetsBindingObserver {
  /// Native playback backend: the in-app ExoPlayer platform view (the same
  /// hybrid-composition SurfaceView on phones and Android TV / Fire TV).
  PlaybackController? _exo;
  StreamSubscription<ExoPlayerEvent>? _exoSub;

  /// libmpv second engine, engaged only by explicit user choice -
  /// `PlayEngine.mpv` from the details screen or "Try with MPV" on the Media3
  /// error surface. It replaces the [ExoPlayerView] in the video slot and
  /// drives the SAME player UI. Video renders on a hybrid-composition
  /// [MpvSurfaceView] (real SurfaceFlinger layer - NO Flutter texture, so no
  /// dual-layer stack with Media3). Control stays on media_kit's [Player].
  /// Hardware-first (`hwdec=mediacodec`) with FFmpeg software fallback.
  Player? _mpvPlayer;
  MpvSurfaceViewController? _mpvSurface;
  bool _mpvActive = false;
  bool _mpvFailed = false;
  String? _mpvError;
  bool _autoFallbackTried = false;
  /// Pinned Settings default. Explicit Media3 / libmpv disables silent
  /// auto-fallback to the other engine ([DefaultEngine.allowFallback]).
  DefaultEngine _defaultEngine = DefaultEngine.auto;
  ToneMapMode _toneMapMode = ToneMapMode.sdr;
  MpvInterpolationConfig _mpvInterpolation = const MpvInterpolationConfig();
  ThermalTier _thermalTier = ThermalTier.normal;
  double _thermalHeadroom = -1;
  /// Cached from the first successful [_mpvGpuNextAvailable] probe on this
  /// player - drives the HDR badge (Native can show real DV/HDR only when
  /// libplacebo/gpu-next is present).
  bool? _mpvGpuNext;
  final List<StreamSubscription<Object?>> _mpvSubs = [];
  StreamSubscription<String>? _mpvSpatialSub;
  Future<void>? _mpvSpatialSyncChain;
  bool _mpvAudioOutputObserved = false;
  /// Forced aspect ratio applied in mpv mode for the 16:9 / 4:3 aspect modes
  /// (a `Center`-box wraps the SurfaceView; panscan fills inside that box).
  double? _mpvAspect;
  // mpv-track state for the chips / info sheet / audio+subtitle pickers -
  // mirrors the Media3 `_audioTracks`/`_subtitleTracks` fields so the mpv mode
  // shows identical UI.
  Tracks _mpvTracks = const Tracks();
  String? _mpvResolution;
  int? _mpvAudioChannels;
  bool _mpvSubtitleOn = false;
  /// Secondary (top-edge) subtitle track id on the MPV engine, session-only.
  String? _mpvSecondarySubId;
  /// MPV video toggles from the picture panel (session-only).
  bool _mpvDeband = false;
  bool _mpvDither = false;
  // Playback stats HUD (live performance overlay). Session-only:
  // the toggle lives in the ⋮ sheet, the snapshot is re-polled every second.
  bool _statsHudVisible = false;
  PlaybackStats? _statsSnapshot;
  Timer? _statsTimer;
  final RenderedFpsMeter _exoStatsFpsMeter = RenderedFpsMeter();
  /// Current subtitle lines from mpv, rendered by our own overlay instead of
  /// media_kit's built-in SubtitleView (which lands in the letterbox bar).
  List<String> _mpvSubtitleLines = [];
  /// Cached subtitle style (size/color/background/outline) shared with Media3.
  SubtitleStyle _subtitleStyle = const SubtitleStyle();
  double _mpvBrightness = 1.0;
  double _mpvPictureBrightness = 0;
  double _mpvPictureContrast = 0;
  double _mpvPictureSaturation = 0;
  double _mpvPictureGamma = 0;
  Anime4kMode _mpvAnime4kMode = Anime4kMode.a;
  bool _mpvAnime4kEnabled = false;
  bool _mpvAnime4kApplied = false;
  bool _mpvAnime4kApplying = false;
  String? _mpvAnime4kError;
  bool _mpvAnime4kHwdecCopy = false;
  String? _mpvHdrModeNotice;
  VideoParams? _mpvVideoParams;
  Future<void>? _mpvAnime4kApplyChain;
  bool _mpvPictureControlsOpen = false;

  /// Position to restore after an audio-track switch reset playback to the
  /// start. Cleared as soon as it has been applied (or once the safety-net
  /// timer fires). Null when no switch is in flight.
  Duration? _pendingTrackSwitchResume;

  /// The track index that was selected before the in-flight switch, so the
  /// track event can tell "the switch landed" from "no change yet".
  int _selectedAudioTrackBeforeSwitch = -1;
  Future<void>? _mpvPictureApplyChain;
  double _mpvZoomScale = 1.0;
  // ---- Media3 (native engine) picture controls + profiles ----
  /// Media3 picture adjustments (-100…100, 0 = neutral), session-only, applied
  /// via GL video effects (Android only). The panel is shared with profiles.
  double _exoPictureBrightness = 0;
  double _exoPictureContrast = 0;
  double _exoPictureSaturation = 0;
  bool _picturePanelOpen = false;
  /// False when the current content is HDR/DV (GL effects would strip the
  /// native HDR/DV layer) or on iOS (no engine filter hook) - the panel then
  /// shows a note instead of sliders.
  bool _media3PictureAvailable = false;
  /// Last hwdec value applied to the mpv instance ('mediacodec',
  /// 'no'). Displayed in the ⓘ info sheet so the user can see
  /// whether mpv is using hardware or software decoding.
  String _mpvHwdecMode = 'mediacodec';
  /// Resume key of the file currently forced into software decode after a
  /// mid-stream hardware-decoder failure (see [_maybeMpvSoftwareRetry]).
  /// Non-null only for that file - a later file opens with hardware first.
  String? _mpvSwRetriedKey;
  /// Active SMB loopback-bridge token (see [SmbHttpProxy] / `startLoopback`);
  /// null when the fallback's current source isn't served through the bridge.
  String? _mpvProxyToken;
  /// Active http(s) loopback-bridge token (see [HttpStreamProxyClient]).
  String? _mpvHttpProxyToken;
  /// The loopback URL the current http(s) source is served from, once the
  /// bridge has been engaged. Null = the direct URL is used.
  String? _mpvHttpBridgeUrl;
  /// The ORIGINAL (remote) source the bridge is serving. Paired with
  /// [_mpvHttpBridgeUrl] so a bridge left over from another file is never
  /// used for a different source, and so error messages can show the real URL
  /// instead of the loopback one.
  String? _mpvHttpBridgeSource;
  /// Resume key of the file whose http(s) source has already been retried
  /// through the bridge - one retry per file, so a permanently broken link
  /// does not spin.
  String? _mpvHttpBridgeTriedKey;
  /// Serializes wid attaches - surfaceReady/surfaceChanged can fire back-to-back
  /// and each vo=null→wid→vo=gpu swap reconfigures MediaCodec. Overlapping
  /// attaches leave the decoder bound to a NULL surface (black video).
  Future<void>? _mpvAttachChain;
  int _mpvAttachGen = 0;
  int _mpvLastWid = 0;
  int _mpvLastW = 0;
  int _mpvLastH = 0;

  /// The video currently on screen; follows [PlayerScreen.video] on first
  /// load, and is replaced by the server-transcoded variant when the Jellyfin
  /// transcode fallback fires.
  late VideoItem _current = widget.video;

  /// TMDB metadata for the current video (resolved on open) - the top bar
  /// shows the TMDB title when available, falling back to the raw file name.
  TmdMeta? _tmdbMeta;

  /// Engine chosen by the user on the details screen ("Play" = Media3,
  /// "Play with MPV" = libmpv). Media3 is the default and is also used for
  /// every non-details entry point (intents, "Open with", play-next).
  ///
  /// Audio-only files are ALWAYS on Media3: Media3 has proper IEC61937
  /// AudioTrack passthrough (Dolby Atmos / AC3 / DTS bitstream to HDMI) which
  /// mpv's bundled libmpv on Android (`ao=audiotrack`, PCM-only) cannot do.
  /// mpv seeks by byte offset and works on unseekable containers (fragmented
  /// m4a) that make Media3's `seekTo` snap to 0 - that is a Media3 container
  /// limitation, not something Dart can work around. For seekable audio
  /// containers Media3's `seekTo` works normally; for unseekable fragmented
  /// m4a playback starts from 0 (resume position can't be restored).
  /// (Media3 remains the audio engine on iOS, where it IS AetherEngine and
  /// there is no mpv.) Video is unaffected.
  late final PlayEngine _engine = isAudioFile(
          widget.video.path ?? widget.video.uri ?? widget.video.title,
        )
        ? PlayEngine.media3
        : widget.initialEngine;

  bool _controlsVisible = true;
  bool _fullscreen = false;

  /// Controls shown when the SurfaceView went away (rotation). Restored on
  /// [surfaceReady] so the center play button does not flash over the black
  /// shutter gap.
  bool _controlsBeforeSurfaceLoss = false;

  /// Focus node for the screen-level [Focus] wrapper. On TV the wrapper owns
  /// focus by default (autofocus); the key handler compares
  /// `FocusManager.instance.primaryFocus` against this node to tell whether a
  /// control button is focused (then `select` should activate it) or nothing
  /// is (then `select` toggles play/pause).
  final FocusScopeNode _playerFocusScopeNode = FocusScopeNode();
  final FocusNode _playPauseFocusNode = FocusNode();
  /// The 10-second-back button in the centre transport row. It takes the
  /// DEFAULT focus when the file has chapters (the next/previous buttons
  /// share that row and are the reason the cluster is visible) - issue #40
  /// follow-up: a viewer who just opened a chaptered file is one D-pad press
  /// away from "back 10 s", not from pause.
  final FocusNode _seekBackFocusNode = FocusNode();

  Timer? _hideTimer;

  /// Transient "Next chapter · Opening" confirmation, shown by the chapter
  /// buttons and by a double-tap on the seekbar (issue #40).
  String? _chapterToast;
  Timer? _chapterToastTimer;

  /// Flash warning shown when the brightness / volume gesture reaches a risky
  /// threshold: volume above 100% (the boost band) or full brightness.
  String? _gestureSafetyWarning;
  Timer? _gestureSafetyWarningTimer;

  /// Bumped per open so a slow MPV chapter poll from the previous file cannot
  /// land on this one.
  int _mpvChapterProbeToken = 0;

  bool? _lastLandscape;
  static const Duration _autoHideAfter = Duration(milliseconds: 3500);

  Duration _position = Duration.zero;

  /// True while the video plays on a Cast receiver instead of on the phone.
  Duration _duration = Duration.zero;

  /// False when the current Media3 item is unseekable (fragmented MP4 without
  /// sidx, some live streams) - seeks then reopen at the target position
  /// instead of `seekTo`, which snaps to 0 on those (user report 2026-11-29:
  /// eac3 m4a seekbar restarted the song).
  bool _seekable = true;
  Duration _buffered = Duration.zero;
  bool _playing = false;
  bool _buffering = false;
  bool _completed = false;

  // The 7-day free trial (wall-clock, persisted) replaced the old 30-minute
  // HDR countdown - no per-playback meter, nothing to reset on seek/resume.
  // `_hdrPaywallShowing` guards the #9 post-trial paywall against stacking;
  // it re-arms when the sheet closes so the next play attempt is re-gated.
  bool _hdrPaywallShowing = false;

  /// Which on-screen badge categories the user wants to see during playback.
  /// Loaded once from [BadgePrefs] at init; the settings screen writes the
  /// prefs and the player reads them fresh on each open.
  bool _badgeEnabled = true;
  bool _badgeHdr = true;
  bool _badgeAudio = true;
  // Issue #71: the badge row reads "4K HDR HEVC DTS 5.1" with the decoders
  // below, so resolution / video codec / decoder default ON (they match
  // the BadgePrefs defaults).
  bool _badgeResolution = true;
  bool _badgeVideoCodec = true;
  bool _badgeSpatialAudio = true;
  bool _badgeServerTranscode = true;
  bool _badgeDecoder = true;

  /// Saved audio track to restore after the next open (index for Media3,
  /// track id string for MPV). Set from [AudioTrackStore] in [_openCurrent]
  /// (Media3) or [_startMpvPrimary]/[_startMpvFallback]/[_reloadMpv] (MPV)
  /// and consumed when the first track event arrives.
  dynamic _pendingAudioTrackRestore;

  /// Series-level audio/subtitle preferences loaded at open, applied only when
  /// no per-file pick was restored (per-series memory, quick win #22). [Async]
  /// because the store reads SharedPreferences; consumed once per open.
  TrackPreference? _pendingSeriesAudioPref;
  TrackPreference? _pendingSeriesSubtitlePref;
  bool _seriesAudioRestoreTried = false;
  bool _seriesSubtitleRestoreTried = false;

  /// Session-only screen flip (mirror the video surface - a TV mounted upside
  /// down, a projector behind glass, a mirrored feed). Quick win #15.
  ScreenFlip _screenFlip = ScreenFlip.off;

  /// One-shot latch so we pin the container-default audio track once per
  /// MPV open (tracks can re-fire after sub-add / reload).
  bool _mpvAudioDefaultApplied = false;

  /// True while [_pinMpvDefaultAudio] is running so overlapping tracks
  /// events (libmpv can emit several back-to-back during demux) don't race
  /// two concurrent probes/sets.
  bool _mpvAudioPinInFlight = false;

  /// True once a media has loaded on this screen (video size/codecs/duration
  /// seen). Survives a native state reset (IDLE event after the platform view
  /// is recreated on unlock) so [didChangeAppLifecycleState] can detect that
  /// the media was lost and reopen it.
  bool _hadMedia = false;

  /// Latches the VC-1 warning so it is offered at most once per open
  /// (issue #51). The position event fires ~4x/s, so an unlatched check would
  /// re-show the SnackBar continuously. Reset in [_openCurrent].
  bool _vc1Warned = false;
  String? _error;

  bool _dragging = false;
  double _dragValue = 0;

  /// Auto-retry on transient IO errors (network blip).
  int _ioRetries = 0;
  static const int _maxIoRetries = 5;
  bool _retrying = false;

  /// Jellyfin transcode fallback: tried at most once per video, and only
  /// while the current URI is still a direct stream.
  bool _transcodeRetried = false;
  bool _transcodeActive = false;
  String? _transcodeServerUrl;

  /// Video-decode auto-fallback to the software codec: tried at most once per
  /// video. Some devices' hardware H.265/HEVC decoders advertise 10-bit
  /// Main10 capability but fail at runtime (`ERROR_CODE_DECODING_FAILED`),
  /// while FFmpeg/software decode plays the same file fine (mpv does).
  /// When that happens we transparently reopen in software and restore the
  /// user's decoder mode after the file closes.
  bool _swRetried = false;
  /// Whether we already tried forcing FFmpeg video decode for this file
  /// (DecoderMode.ffmpegVideo) - before escalating to mpv.
  bool _ffmpegVideoRetried = false;
  DecoderMode? _decoderOverride;

  String? _liveVideoCodec;
  String? _liveVideoCodecRaw;
  String? _liveVideoMimeRaw;
  String? _liveAudioCodec;
  int? _liveAudioChannelCount;
  String? _liveAudioLanguage;
  bool _liveAudioPassthrough = false;
  String _liveSpatial = '';
  bool _liveUpscaleActive = false;
  String _liveUpscaleLabel = '';
  int _liveBass = 0;
  String? _liveResolution;

  /// Native video dimensions, used to size the swipe slider to the actual
  /// video content rect (BoxFit.contain) rather than the full screen - in
  /// portrait the letterboxed video is much shorter than the screen, so a
  /// screen-relative slider would look oversized.
  int _videoW = 0;
  int _videoH = 0;

  /// False when the current file has no video track (audio-only: mp3/m4a/
  /// flac/…) - seeded from the extension in `_openCurrent`, flipped to true
  /// by the first real video-size event. Drives the vinyl disc overlay.
  bool _hasVideoTrack = true;

  /// True when the file's extension says audio-only at open. mpv exposes an
  /// m4a's embedded cover art as an attached-picture "video" track, which
  /// would otherwise flip [_hasVideoTrack] back to true and hide the whole
  /// audio UI (vinyl/lyrics/transport) - the seed wins (2026-11-29).
  bool _audioSeeded = false;

  /// True when the file's extension says VIDEO at open - a video container
  /// always wins over transient track states during demux startup (a real
  /// video track or a known video container always wins). 2026-11-29.
  bool _videoSeeded = false;

  /// A real mpv video track = a video track that is NOT album art (an m4a's
  /// embedded cover art shows up as an attached-picture video track).
  bool get _mpvHasRealVideoTrack {
    if (_videoSeeded) return true;
    return _mpvTracks.video.any(
        (t) => t.id != 'no' && t.id != 'auto' && t.albumart != true);
  }

  /// True when the current file is audio-only and the backend is up. When the
  /// extension seed already says audio ([_audioSeeded]), the audio UI is shown
  /// from the FIRST frame - before the backend reports ready - so an audio
  /// file never flashes the video surface first ("opens as video then audio"
  /// on TV, 2026-11-30). The seed wins over the m4a album-art video track.
  bool get _isAudioOnly => !_hasVideoTrack && (_backendReady || _audioSeeded);

  /// Display name of the active playback engine. Media3/libmpv exist only on
  /// Android - iOS plays through AetherEngine and must never be labeled
  /// "Media3" there (user report 2026-11-28: the audio info sheet showed
  /// "ENGINE · Media3" on the iPad).
  String get _engineDisplayName {
    if (_mpvReady) return 'libmpv';
    return Platform.isIOS ? 'AetherEngine' : 'Media3';
  }

  /// Embedded cover art for the vinyl disc (audio-only playback).
  Uint8List? _audioArt;

  /// True once the player is being closed (back pressed, route popping). The
  /// audio overlay stops taking late artwork while the exit transition runs:
  /// a cover-art fetch that lands mid-transition used to flash the blurred
  /// album-art backdrop over the sliding route and made the exit read as
  /// "not smooth" (user report 2026-12-10).
  bool _leaving = false;

  /// One-shot format probe of an audio-only file (sample rate / bit depth /
  /// bitrate shown under the disc). Null until the probe lands.
  MediaProbeResult? _audioProbe;

  /// Whether now-playing title/art has been pushed to the notification /
  /// lock screen while mpv owns playback. Reset per open; set true whenever
  /// title/art lands, and re-pushed once the mpv engine is live, so a probe
  /// or art that arrived before the engine was ready is not lost.
  bool _nowPlayingPending = false;

  /// Parsed embedded lyrics (LRC) of the playing audio file, if any.
  List<LrcLine> _lyrics = const [];

  /// True when [_lyrics] came from time-synced LRC (embedded or LRCLIB).
  bool _lyricsSynced = false;

  /// Unsynced (plain) lyrics lines - embedded or fetched online - shown in
  /// the lyrics view without a highlight when there is no synced LRC.
  List<String>? _lyricsPlain;

  /// Probes [video]'s audio format via the native MediaExtractor
  /// (`dreamplayer/mediaProbe`). Best-effort - a failure leaves
  /// [_audioProbe] null and the metadata line simply omits.
  Future<void> _probeAudioFile(VideoItem video) async {
    AppDebugLog.mark('probeAudioFile: path=${video.path} uri=${video.uri} '
        'resumeKey=${video.resumeKey} temp=${video.uri != null && needsTempDownload(video.uri, video.allowSelfSigned)}');
    MediaProbeResult? r;
    try {
      final uri = video.uri;
      // ftp(s) and self-signed https cannot be opened by the native metadata
      // readers - download a head+tail window to a temp file and probe that.
      // Everything else (local, content, smb://, plain http(s)) is probed
      // natively so embedded tags work from SMB/WebDAV/Jellyfin/UPnP too.
      if (uri != null && needsTempDownload(uri, video.allowSelfSigned)) {
        r = await MediaProbe.instance.probeViaTempDownload(
          uri,
          headers: video.httpHeaders,
          allowSelfSigned: video.allowSelfSigned,
        );
      } else {
        r = await MediaProbe.instance.probe(
          path: video.path,
          uri: uri,
          headers: video.httpHeaders,
          allowSelfSigned: video.allowSelfSigned,
          resumeKey: video.resumeKey,
        );
      }
      // Header fallback: the native probe reports bit depth only on some
      // routes (Android's KEY_PCM_ENCODING is PCM-only, iOS's AVFoundation
      // cannot demux FLAC, and the http(s) probe paths parse no header on
      // either platform) - a 24-bit FLAC over WebDAV/Jellyfin or on iPad then
      // showed "LOSSLESS" instead of "HI-RES LOSSLESS" (user report
      // 2026-12-03). Parse the file head in pure Dart and fill the gaps.
      r = await _enrichAudioHead(r, video);
      if (mounted && r != null) {
        final probe = r;
        AppDebugLog.mark('probeAudioFile: result title=${probe.audioTitle} '
            'artist=${probe.audioArtist} album=${probe.audioAlbum} '
            'lyricsLen=${probe.audioLyrics?.length ?? 0} '
            'mime=${probe.audioMime} rate=${probe.audioSampleRate} '
            'bits=${probe.audioBits}');
        final raw = probe.audioLyrics;
        setState(() {
          _audioProbe = probe;
          // Embedded (LRC) lyrics - shown in the in-place lyrics view
          // (user request 2026-11-28).
          _lyrics = parseLrcLines(raw);
          _lyricsSynced = isSyncedLrc(raw);
          _lyricsPlain = (!_lyricsSynced && (raw ?? '').trim().isNotEmpty)
              ? raw!
                  .split('\n')
                  .map((e) => e.trimRight())
                  .where((e) => e.isNotEmpty)
                  .toList()
              : null;
        });
        // The probe carries the embedded tag title (song title) - push it to
        // the notification / lock screen even when there is no cover art.
        _pushNowPlayingMetadata();
        // No embedded lyrics: fall back to an online LRCLIB lookup keyed on
        // the embedded tags (else the file name), cached per track - embedded
        // first, then online, user request 2026-11-28.
        if ((raw ?? '').trim().isEmpty) {
          unawaited(_maybeFetchOnlineLyrics(video, probe));
        }
      }
    } catch (e) {
      // probe is best-effort
      AppDebugLog.mark('probeAudioFile: EXC $e');
    }
    if (r == null) AppDebugLog.mark('probeAudioFile: result null');
  }

  /// Reads up to [_headProbeBytes] bytes of the file's head (local path or
  /// http(s) with the saved auth headers) and parses the container header in
  /// pure Dart (`parseAudioHeadInfo`). Fills ONLY the probe's missing sample
  /// rate / bit depth / channels. Best-effort: any failure returns the probe
  /// unchanged. SMB/WebDAV handled natively already; this closes the
  /// http(s) + iOS-FLAC bit-depth gap for the HI-RES badge.
  Future<MediaProbeResult?> _enrichAudioHead(
      MediaProbeResult? probe, VideoItem video) async {
    if (probe != null && probe.audioBits != null && probe.audioSampleRate != null) {
      return probe;
    }
    try {
      List<int>? head;
      final uri = video.uri;
      final path = video.path;
      if (path != null && !path.contains('://')) {
        final f = File(path);
        if (f.existsSync()) {
          head = await f.openRead(0, 65536).first;
        }
      } else if (uri != null && uri.startsWith('http')) {
        final tmp = await fetchHeadTailTempFile(
          uri,
          headers: video.httpHeaders,
          allowSelfSigned: video.allowSelfSigned,
          tailBytes: 0,
        );
        if (tmp != null) {
          head = await tmp.openRead(0, 65536).first;
          try {
            tmp.deleteSync();
            tmp.parent.deleteSync();
          } catch (_) {}
        }
      }
      if (head == null) {
        AppDebugLog.mark('probeAudioFile: head parse skipped - no readable '
            'head (path=$path uri=${uri?.substring(0, uri.length.clamp(0, 40))})');
        return probe;
      }
      final info = parseAudioHeadInfo(head, path ?? uri);
      if (info == null || info.isEmpty) {
        AppDebugLog.mark('probeAudioFile: head parse found nothing in '
            '${head.length}B (compressed codec or unusual container)');
        return probe;
      }
      AppDebugLog.mark(
        'probeAudioFile: head parse rate=${info.sampleRate} bits=${info.bits} '
        'ch=${info.channels}',
      );
      return (probe ?? const MediaProbeResult()).copyWith(
        audioSampleRate: info.sampleRate,
        audioBits: info.bits,
        audioChannels: info.channels,
      );
    } catch (e) {
      AppDebugLog.mark('probeAudioFile: head parse EXC $e');
      return probe;
    }
  }

  HdrFormat _liveHdr = HdrFormat.sdr;

  /// The transfer the native codec ACTUALLY output (3 = SDR, 6 = PQ). Set
  /// when the "hardware SDR tone-mapping" setting made the decoder tone-map
  /// an HDR stream down to SDR (issue #55). Null = unknown.
  int? _liveOutputTransfer;

  /// True when the hardware SDR tone-map request was injected into the
  /// current codec (issue #55).
  bool _liveHwSdrToneMap = false;

  /// True when the decoder really produced standard SDR for an HDR source
  /// (the request was made AND the codec confirmed an SDR output transfer).
  bool get _toneMappedToSdr =>
      !_mpvReady &&
      _liveHwSdrToneMap &&
      _liveOutputTransfer == 3 &&
      _effectiveHdr != HdrFormat.sdr;

  String? _liveDecoderName;
  bool? _isHwDecoder;
  /// Audio decoder component name (issue #71: shown in the stats HUD and as
  /// the "a decode" chip under the audio codec badge).
  String? _liveAudioDecoderName;
  bool? _isHwAudioDecoder;
  /// Source URI scheme, used to label the source in the ⓘ info sheet
  /// (Local / SMB / WebDAV / FTP / HTTP / etc.).
  String _liveSourceScheme = '';
  List<ExoAudioTrack> _audioTracks = const [];
  int _selectedAudioTrackIndex = -1;

  bool _subtitleOn = false;
  List<ExoSubtitleTrack> _subtitleTracks = const [];

  /// Container chapters (MKV, local files) - populated from the native event
  /// once parsed. Empty hides the chapters button.
  List<ExoChapter> _chapters = const [];

  /// Remote skip segments (AniSkip community timestamps, issue #60; the
  /// optional IntroDB fallback compiles in only with
  /// --dart-define=INTRODB_BASE_URL). Used for the kinds no chapter NAME
  /// covers. Cached in AniskipStore, so SMB/USB/offline playback reuses them.
  List<SkipSegment> _remoteSegments = const [];
  bool _remoteSkipLookedUp = false;
  // Issue #65: on a cold cache the lookup must be allowed to re-fire when the
  // TMDB match / seasons land, so the "looked up" latch only sticks on a
  // definitive decision. These two latches keep the re-fires cheap: at most
  // one remote fetch in flight, at most one legacy-IntroDB fallback.
  bool _remoteSkipInFlight = false;
  bool _introDbFallbackFired = false;

  /// Show+season pairs whose folder-scoped skip-segment prefetch already ran
  /// on this player screen (issue #75), so re-opening an episode does not
  /// re-fetch a season that is already cached.
  final Set<String> _skipPrefetchLatch = <String>{};

  /// Skip intro/recap/credits mode (Settings → Player), loaded per open.
  SkipMode _skipMode = SkipMode.prompt;

  /// Segment starts already auto-skipped this open (auto mode fires once per
  /// segment, not on every position tick).
  final Set<int> _autoSkippedStarts = {};

  /// Skip-pill auto-hide (user request): the "Skip intro/recap/credits" pill
  /// disappears 5 s after the playhead ENTERS a segment, so a 1-2 minute
  /// recap no longer pins the button to the picture for its whole length.
  /// The timer starts on ENTRY, not on appearance - the 5 s pre-roll lead
  /// (the pill shows up to 5 s before a segment starts) must not consume the
  /// hide window. Leaving and re-entering the segment, or a new segment
  /// starting, re-shows the pill for another 5 s. The player menu's skip
  /// rows stay as the always-available manual path.
  static const Duration _skipPillVisibleFor = Duration(seconds: 5);
  Timer? _skipPillTimer;
  SkipSegment? _skipPillSegment;
  bool _skipPillExpired = false;
  bool _skipPillWasInside = false;

  /// Issue #68: when false, the skip pill is never auto-hidden and stays up
  /// for the whole segment (loaded from [SkipPillAutoHideStore]).
  bool _skipPillAutoHide = true;

  /// Guard so an ended video is marked watched exactly once per session.
  bool _markedWatched = false;
  bool _autoPlayFired = false;
  int _selectedSubtitleTrack = -1;
  bool _autoFetchFired = false;
  bool _readingAutoSelected = false;

  /// True while the activity floats in picture-in-picture mode: every overlay
  /// (bars, transport pill, gestures) hides so the pip window shows only the
  /// video.
  bool _inPip = false;

  /// Format chips stay visible under the title while controls are showing.
  /// Pip hides them (floating window = video only). The ⓘ top-bar button
  /// opens a richer info sheet for the full decoder / network details.

  VideoFitMode _fitMode = VideoFitMode.fit;

  /// Persisted playback speed, re-applied on every (re)open.
  double _playbackSpeed = 1.0;

  /// Volume boost (1.0–3.0) and Night Mode - persisted and re-applied on open.
  ///
  /// iOS has no boost: it is engine DSP there, and every DSP change rebuilds
  /// the audio session at the playhead - a video reload - so the boost is
  /// clamped off and the gesture stops at 100%. Android keeps it (a PCM
  /// gain in the sink, applied live).
  double _audioBoost = 1.0;

  /// Whether the volume gesture may run past 100% (Settings -> Audio ->
  /// Volume boost). When false the gesture is clamped to the stock 100% and
  /// this behaves exactly like any other player's volume swipe. Always
  /// false on iOS.
  bool _volumeBoostEnabled = false;

  /// System volume when this video opened, and the last value the volume
  /// gesture pushed. Both exist so a session cannot leave the phone's volume
  /// changed: the gesture runs 0-200% and the top half raises the OS volume to
  /// max on the way past 100%, which would otherwise stick for the whole
  /// device. Restoring is skipped when the last pushed value no longer matches
  /// what is actually set, because that means the user changed it themselves
  /// (notification shade, headset keys) and clobbering that would be worse.
  double? _systemVolumeAtOpen;
  double? _lastPushedSystemVolume;
  bool _nightMode = false;
  bool _audioDownmix = false;
  bool _audioTranscodeEnabled = false;
  bool _audioTranscodeAllFormats = false;
  Ac3VolumeConfig _ac3Volume = Ac3VolumeConfig.defaults;

  int _subtitleDelayMs = 0;
  bool _autoPlayNext = false;

  /// Repeat + shuffle (Phase 2). Persisted via [PlaybackModesStore]; repeat
  /// one loops the current file, repeat all loops the folder (with shuffle
  /// randomizing the order).
  LoopMode _repeat = LoopMode.off;
  bool _shuffle = false;

  /// A-B repeat loop points (milliseconds), or null when unset. Both set →
  /// the position ticker seeks back to A whenever playback passes B.
  int? _abA;
  int? _abB;

  /// Manual A/V sync (Android): audio shifted relative to video, ±5 s.
  /// Positive = audio later. Session-only (not persisted).
  int _audioDelayMs = 0;

  /// Sleep timer: absolute deadline for minute-based timers, a flag for
  /// "end of current video", and the periodic ticker driving the countdown.
  DateTime? _sleepUntil;
  Duration? _sleepOption;
  bool _sleepAtEnd = false;
  Timer? _sleepTicker;
  StateSetter? _sheetSetSheet;
  DecoderMode _decoderMode = DecoderMode.auto;

  /// Whether the app is running on a TV (set once on first build).
  bool _isTv = false;

  /// Swipe gesture state (brightness / volume).
  bool _swipeEnabled = true;

  /// Swipe-gesture type (null = no gesture in progress).
  _SwipeType? _swipeType;

  /// Last non-null swipe type, kept for positioning during fade-out.
  /// Prevents the HUD from jumping sides when [_swipeType] becomes null.
  _SwipeType? _lastSwipeType;

  /// True between drag-start and drag-end. [_swipeType] deliberately stays
  /// set during the 800ms pill fade-out (so the icon doesn't flip to the
  /// other type mid-fade); this flag gates actual gesture work instead.
  bool _swipeGestureActive = false;
  double _swipeCurrentValue = 0;

  /// The LIVE platform value fetched when the gesture started. Deltas apply
  /// on top of this, so a swipe always begins where the system actually is.
  double _swipeBase = 0;

  /// Accumulated finger movement for the current gesture. Buffered until the
  /// base value arrives so an early drag never applies a wrong absolute value.
  double _swipeDragDelta = 0;
  double _iosOriginalBrightness = -1;
  Timer? _swipeOverlayTimer;

  /// Horizontal-swipe seek preview state.
  bool _seekPreviewActive = false;
  int _seekBaseMs = 0;
  double _seekDragPx = 0;
  int _seekTargetMs = 0;

  /// Pinch-to-zoom crop scale (1.0 = fit, up to 3.0). Transient per session.
  double _zoomScale = 1.0;

  /// Base scale at the start of the current pinch gesture.
  double _pinchBaseScale = 1.0;

  /// Touch lock: when on, taps/swipes/pinch are ignored (accidental-touch
  /// guard). Toggled from the bottom bar; auto-cleared on player close.
  bool _touchLocked = false;

  /// Seconds covered by a full-screen-width horizontal drag.
  static const double _seekDragSpanSeconds = 90;

  /// Last time the resume position was persisted (throttled while playing).
  DateTime _lastResumeSave = DateTime.fromMillisecondsSinceEpoch(0);

  /// Stable per-video key for the resume store: an explicit [VideoItem.resumeKey]
  /// wins (sources whose path/URI rotate), otherwise
  /// path then URI.
  String get _resumeKey =>
      _current.resumeKey ?? _current.path ?? _current.uri ?? '';

  /// True when a playback backend (Media3 or mpv) is alive and can accept
  /// transport commands (play/pause, seek). The center buttons use this to
  /// decide whether they are enabled or greyed out.
  bool get _backendReady => _exo != null || _mpvReady;

  /// True while the mpv engine owns the video slot (player alive, not failed).
  /// Surface readiness is separate ([MpvSurfaceViewController.isReady]) -
  /// transport works as soon as the [Player] exists.
  bool get _mpvReady =>
      _mpvActive && _mpvPlayer != null && !_mpvFailed;

  @override
  void initState() {
    super.initState();
    // Release the home screen's in-memory artwork caches before playback
    // starts. The home screen stays in the nav stack while the player is
    // open, so its prefetched posters/backdrops/stills/cast (30-100MB on a
    // big library) would otherwise stay resident in the Dart heap during
    // 4K playback and push total RSS past the lowmemorykiller watermark
    // on memory-constrained TVs (Sony BRAVIA, 3GB RAM).
    ImageCacheService.instance.clearMemoryCache();
    ThumbnailStore.clearMemoryCache();
    WidgetsBinding.instance.addObserver(this);
    // Keep the system UI mode constant (immersive) for the whole player
    // screen. Toggling immersive/edgeToEdge during the rotation transition
    // fights the system's own rotation animation and makes the video jitter.
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    // TMDB title for the top bar - resolve on open (cache hit when the home
    // screen pre-fetched) and refresh live when metadata arrives.
    TmdService.instance.addListener(_onTmdbChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncOrientationFromPlatform();
    });
    // Seed audio/video detection from the widget BEFORE the first frame, so
    // an audio file never flashes the video UI then switches (user report
    // 2026-11-29: "opens as video file and then audio ui - should be smooth").
    final seedName =
        (widget.video.path ?? widget.video.uri ?? widget.video.title)
            .split('?').first.split('#').first;
    _audioSeeded = isAudioFile(seedName);
    _videoSeeded = isVideoFile(seedName);
    _hasVideoTrack = !_audioSeeded;
    if (_audioSeeded) {
      // Warm the embedded-art read NOW, before the engine starts. The audio
      // extras (art / tag probe / siblings) used to start only after the mpv
      // path had resolved external subtitles, the resume position and the
      // saved audio track - several async hops - so on a network source the
      // cover art landed a second or more after the disc painted, and leaving
      // the player before it arrived flashed the blurred art during the exit
      // transition (user report 2026-12-10). `artFor` dedupes through its
      // in-flight map, so `_loadAudioExtras` later joins this same fetch
      // instead of starting a second one.
      unawaited(ThumbnailStore.artFor(widget.video));
    }
    if (!_inTests) {
      _init();
      // Picture profiles are shared by the MPV and Media3 panels.
      unawaited(PictureProfileStore.instance.load());
      // Keep the display awake while the player is open (user report
      // 2026-11-24: the screen followed auto-off on 0.5.7/0.5.8). Set on the
      // ACTIVITY window via the system channel - a platform view's own
      // keepScreenOn does not reliably reach the screen in hybrid
      // composition, and the MPV surface view had none at all. Cleared in
      // dispose().
      unawaited(SystemControls.instance
          .setKeepScreenOn(KeepScreenOnStore.instance.enabled));
    }
  }

  void _onTmdbChanged() {
    if (!mounted) return;
    final fresh = TmdService.instance.metaFor(_resumeKey);
    if (fresh != _tmdbMeta) {
      setState(() => _tmdbMeta = fresh);
      _pushNowPlayingMetadata();
      // Issue #65: on a cold-cache first play the first playback event fired
      // _maybeRemoteSkipLookup before this match existed, so it bailed without
      // latching. Re-fire now that metadata (and possibly seasons) landed.
      _maybeRemoteSkipLookup();
    }
  }

  /// Mirrors the resolved metadata into the Now Playing card / media
  /// notification. Called whenever `_tmdbMeta` changes; the controller queues
  /// it until the platform view attaches, so a cached hit at open is safe.
  ///
  /// Title goes before artwork: [PlaybackManager.setTitle] drops the previous
  /// poster when the title changes (a new video resolved), so the poster has
  /// to be pushed after it. Both commands are queued in order on the channel.
  void _pushNowPlayingMetadata() {
    // Remember that title/art now needs to reach the notification / lock
    // screen; re-push once the mpv engine is live if it isn't yet.
    _nowPlayingPending = true;
    final exo = _exo;
    if (exo != null) {
      unawaited(exo.setNowPlayingTitle(_nowPlayingTitle));
      if (_isAudioOnly && _audioArt != null) {
        // Audio file: the embedded cover art IS the artwork - push the bytes
        // (notification large icon + lock-screen card), no TMDB poster.
        unawaited(exo.setNowPlayingArtworkData(_audioArt));
      } else {
        unawaited(
          exo.setNowPlayingArtwork(_tmdbMeta?.movie.posterUrl(width: 500)),
        );
      }
      return;
    }
    // mpv engine (audio on Android since 2026-11-29): no Media3 session, so
    // drive the notification / lock-screen card through the pip bridge -
    // otherwise audio has no notification panel or lock-screen controls.
    // Title goes before artwork: [PlaybackManager.setTitle] drops the previous
    // poster when the title changes, so the poster has to be pushed after it.
    // Both commands are queued in order on the channel.
    if (_mpvReady) {
      unawaited(MpvPipService.instance.setNowPlayingTitle(_nowPlayingTitle));
      if (_isAudioOnly && _audioArt != null) {
        unawaited(MpvPipService.instance.setNowPlayingArtworkData(_audioArt!));
      }
    }
  }

  /// Top-bar title: the TMDB-fetched title when a match resolved, else - for
  /// audio-only files - the embedded tag title (user report 2026-11-27: the
  /// top bar / notification / lock screen showed the raw file name for songs),
  /// else the raw video title with its extension stripped ("cocktail 2.mkv" →
  /// "cocktail 2").
  String get _displayTitle {
    final tmdb = _tmdbMeta?.movie.title;
    if (tmdb != null && tmdb.isNotEmpty) return tmdb;
    if (_isAudioOnly) {
      final tag = _audioProbe?.audioTitle;
      if (tag != null && tag.isNotEmpty) return tag;
    }
    final raw = _current.title.trim();
    final dot = raw.lastIndexOf('.');
    if (dot > 0) {
      final ext = raw.substring(dot + 1).toLowerCase();
      if (ext.isNotEmpty && ext.length <= 4) return raw.substring(0, dot);
    }
    return raw;
  }

  /// Lock-screen / media-notification title: the resolved provider title
  /// (TMDB, TheTVDB, AVDb, or a Jellyfin item name) instead of the raw file
  /// name, with the episode identity appended when this is an episode.
  String get _nowPlayingTitle {
    final episode = _episodeLine;
    if (episode == null) return _displayTitle;
    final name = episode.name;
    return name == null
        ? '$_displayTitle · ${episode.code}'
        : '$_displayTitle · ${episode.code} · $name';
  }

  Future<void> _init() async {
    if (!Platform.isAndroid && !Platform.isIOS) {
      if (mounted) {
        setState(() {
          _error = 'Playback is not yet supported on this platform.';
        });
      }
      return;
    }
    // Resolve the backend before any awaits: the in-app ExoPlayer platform
    // view is used on every platform (phones, tablets, Android TV / Fire TV).
    if (Platform.isAndroid) {
      await Permission.videos.request();
      // Background-playback notification needs POST_NOTIFICATIONS on 13+.
      // Fire-and-forget: denial only hides the notification, playback and
      // the foreground service keep working.
      unawaited(Permission.notification.request());
    }
    try {
      // Persisted prefs shared by both engines (fit, speed, gestures,
      // play-next / repeat / shuffle) - resolve before choosing a backend.
      try {
        _fitMode = await FitModeStore.load();
        _playbackSpeed = await PlaybackSpeedStore.load();
        _subtitleStyle = await SubtitleStyle.load();
        _swipeEnabled = await areSwipeGesturesEnabled();
        if (_swipeEnabled && Platform.isAndroid) {
          // Best effort; a failure here just means nothing is restored, which
          // is the same as the pre-session behaviour.
          _systemVolumeAtOpen = await SystemControls.instance.getSystemVolume();
        }
        _autoPlayNext = await isAutoPlayNextEnabled();
        _repeat = await PlaybackModesStore.loadRepeat();
        _shuffle = await PlaybackModesStore.loadShuffle();
        _defaultEngine = await DefaultEngineStore.load();
        _toneMapMode = await ToneMapStore.load();
        _mpvInterpolation = await MpvInterpolationStore.load();
        await AudioArtStyleStore.instance.load();
        _audioPlainArt = AudioArtStyleStore.instance.plainArt;
      } catch (_) {
        // Persistence unavailable; keep the defaults.
      }

      // Audio/settings state, loaded for BOTH engines.
      //
      // This block used to sit BELOW the MPV early-return below, which meant
      // "Play with MPV" started with none of it applied: the boost toggle read
      // false, the volume gesture was clamped to 100%, night mode was off and
      // `_audioBoost` was 1.0. #41 read as "MPV ignores volume boost" and was
      // chased through the engine and the filter chain when the real cause was
      // one `return` in the wrong place. Anything the two engines share must
      // be loaded BEFORE either engine branches.
      try {
        // `_audioBoost` is deliberately NOT loaded: volume boost is session
        // state, not a preference. It is reached with the swipe gesture and
        // starts back at 1.0 (100%) every time a video is opened, so returning
        // to a film never reopens at 200% of its own accord. Only the toggle
        // that permits going past 100% is a real setting.
        _audioBoost = 1.0;
        // The iOS DSP trio is paywall-gated (spatial-audio precedent): a
        // saved ON survives a restart while entitled, but a lapsed trial or
        // subscription must not keep shaping audio from the stored pref.
        //
        // iOS has NO volume boost: the boost is engine DSP there, and every
        // DSP change rebuilds the audio session at the playhead - a video
        // reload. A boost that rides the volume gesture therefore reloaded
        // the picture on every step, so the gesture stays at 100% on iOS.
        // (Android's boost is a PCM gain and applies live - it stays.)
        _volumeBoostEnabled = !Platform.isIOS &&
            effectiveDspSetting(await VolumeBoostToggleStore.load());
        _nightMode = effectiveDspSetting(await NightModeStore.load());
        // Not paywall-gated: downmix applies to any 5.1/7.1 file, including
        // free SDR playback, so the saved value is used uncorrected.
        _audioDownmix = await AudioDownmixStore.load();
        _audioTranscodeEnabled = Platform.isAndroid && await AudioTranscodeStore.load();
        _audioTranscodeAllFormats = Platform.isAndroid && await AudioTranscodeAllStore.load();
        _ac3Volume = await Ac3VolumeStore.load();
        _subtitleDelayMs = (await SubtitleStyle.load()).delayMs;
        _decoderMode = await DecoderModeStore.load();
      } catch (_) {}

      // The user chose the libmpv engine on the details screen ("Play with
      // MPV"): start it directly - no ExoPlayer platform view, and no auto
      // jump to mpv later. libmpv itself runs hardware-first
      // (`hwdec=mediacodec`, MediaCodec) and falls back to its bundled
      // FFmpeg software decode when the hardware can't decode a stream.
      if (_engine == PlayEngine.mpv) {
        await _startMpvPrimary();
        unawaited(LastEngineStore.save(_resumeKey, 'mpv'));
        return;
      }

      _liveSpatial = '';
      unawaited(SystemControls.instance.clearSpatialAudioStatus());
      final exo = ExoPlayerController();
      _exo = exo;
      _exoSub = exo.events.listen(_onExoEvent);
      // Repeat one loops natively on Android (no ended event); iOS handles
      // the restart from the Dart ended-handler.
      try {
        unawaited(exo.setRepeatMode(_repeat.index));
      } catch (_) {}
      // Push the saved subtitle appearance (size/color/background/outline +
      // cue delay) so native rendering matches Settings from frame one.
      try {
        final style = await SubtitleStyle.load();
        await exo.setSubtitleStyle(style);
        _subtitleStyle = style;
      } catch (_) {}
      try {
        await exo.setAudioBoost(_audioBoost);
        await exo.setNightMode(_nightMode);
        await exo.setAudioDownmix(_audioDownmix);
        await exo.setAc3VolumeConfig(_ac3Volume);
        // iOS: push the effective bass level too. The native side reads the
        // pref itself (Android parity), but a lapsed entitlement has to reach
        // the engine as 0 - the push also persists that correction. Android
        // skips this: its BassBoost FX attaches with the audio session, which
        // does not exist yet this early.
        if (!Platform.isAndroid) {
          final prefs = await SharedPreferences.getInstance();
          final saved =
              (prefs.getInt('dreamplayer.bassBoost') ?? 0).clamp(0, 3).toInt();
          await exo.setBassBoost(effectiveDspSetting(saved > 0) ? saved : 0);
          // iOS MetalFX upscale: the native side reads the
          // dreamplayer.iosUpscale pref itself when building LoadOptions, so
          // no channel push is needed here - it applies on this open.
        }
      } catch (_) {}
      if (mounted) setState(() {});
      await _openCurrent();
      unawaited(LastEngineStore.save(_resumeKey, 'media3'));
      // Save the original screen brightness so we can restore it on dispose.
      // On Android this is automatic (Window brightness reverts when the
      // activity closes); on iOS UIScreen.main.brightness persists within
      // the app so we must reset it.
      if (Platform.isIOS) {
        try {
          _iosOriginalBrightness = await exo.getBrightness();
        } catch (_) {}
      }
    } catch (e) {
      if (mounted) {
        _setTerminalError('Playback unavailable: $e');
      }
    }
  }

  /// Loads the audio-only extras (embedded cover art, format/tag/lyrics
  /// probe, sibling count for prev/next). Called at open when the extension
  /// seeds audio-only AND again if the mpv track list later reveals the file
  /// is audio-only (unknown extension), so art/lyrics still appear
  /// (2026-11-29: on mpv they only loaded at open and never fired).
  bool _audioExtrasLoaded = false;
  void _loadAudioExtras() {
    if (_audioExtrasLoaded || _hasVideoTrack) return;
    _audioExtrasLoaded = true;
    // Embedded cover art for the disc face + a one-shot format probe for
    // the metadata line under it. Best-effort: a failed probe just leaves
    // the line out.
    unawaited(ThumbnailStore.artFor(_current).then((a) {
      if (mounted && !_leaving) {
        setState(() => _audioArt = a);
        // The embedded art also feeds the notification / lock screen.
        _pushNowPlayingMetadata();
      }
    }));
    unawaited(_probeAudioFile(_current));
  }

  Future<void> _openCurrent() async {
    final video = _current;
    // A chapter toast from the previous file must not linger into this one.
    _dismissChapterToast();
    // Same for a gesture safety warning.
    _gestureSafetyWarningTimer?.cancel();
    _gestureSafetyWarning = null;
    // A press-and-hold 2x boost never survives an open; the open itself
    // re-applies the persisted speed on both engines.
    _speedHoldActive = false;
    // The stats HUD's snapshot belongs to the previous file; the toggle
    // itself stays on. Also reset the rendered-fps baseline so the first
    // sample for the new video is not compared against the old file's
    // counter.
    _statsSnapshot = null;
    _exoStatsFpsMeter.fromCounters(-1, DateTime.now());
    // Invalidate any in-flight MPV chapter poll for the previous file.
    _mpvChapterProbeToken++;
    // A new video means a previous software-decode fallback was for the last
    // file only - restore the user's original decoder mode now.
    await _restoreDecoderOverride();
    // Load on-screen badge preferences so the chip row reflects the user's
    // Settings choice without a restart.
    try {
      final bf = await BadgePrefs.load();
      _badgeEnabled = bf.enabled;
      _badgeHdr = bf.hdr;
      _badgeAudio = bf.audio;
      _badgeResolution = bf.resolution;
      _badgeVideoCodec = bf.videoCodec;
      _badgeSpatialAudio = bf.spatialAudio;
      _badgeServerTranscode = bf.serverTranscode;
      _badgeDecoder = bf.decoder;
    } catch (_) {}
    _markedWatched = false;
    _autoPlayFired = false;
    _autoFetchFired = false;
    _readingAutoSelected = false;
    _vc1Warned = false;
    // New file: drop the previous video dimensions so the swipe slider sizes
    // from the new file's aspect (not the old one's) until the first event.
    _videoW = 0;
    _videoH = 0;
    // Audio-only detection (vinyl disc, user request 2026-11-24): seed from
    // the extension - an audio-only file never emits a video size, so the
    // first size event flips this to false for real videos.
    // Strip query/fragment - stream URIs carry ?api_key=... and would defeat
    // the extension check (2026-11-29: seeded=false for such a uri, so the
    // audio UI never engaged).
    final name = (_current.path ?? _current.uri ?? '')
        .split('?').first.split('#').first;
    _audioSeeded = isAudioFile(name);
    _videoSeeded = isVideoFile(name);
    _hasVideoTrack = !_audioSeeded;
    _audioArt = null;
    // A new file also re-arms the closing latch set by the exit path.
    _leaving = false;
    _audioProbe = null;
    _nowPlayingPending = false;
    _lyrics = const [];
    _lyricsSynced = false;
    _lyricsPlain = null;
    _showLyrics = false;
    _audioExtrasLoaded = false;
    if (!_hasVideoTrack) _loadAudioExtras();
    // Sibling snapshot for the episode prev/next buttons (issue #77) -
    // loaded for VIDEO and AUDIO alike, per open.
    _loadSiblingSnapshot();
    // PiP is video-only: tell the native side so HOME-swipe auto-pip is
    // refused for audio (user request 2026-11-29).
    unawaited(_exo?.setAudioOnlyPip(!_hasVideoTrack));
    if (_mpvActive || _engine == PlayEngine.mpv) {
      unawaited(MpvPipService.instance.setState(
        active: _mpvActive,
        playing: _playing,
        audioOnly: !_hasVideoTrack,
      ));
    }
    // TMDB title for the top bar - cache hit when the home screen
    // pre-fetched this file; a miss resolves fire-and-forget (intent-opened
    // files never hit the home prefetch).
    final cachedMeta = TmdService.instance.metaFor(_resumeKey);
    _tmdbMeta = cachedMeta;
    if (cachedMeta == null) {
      unawaited(TmdService.instance
          .resolve(video)
          .then((m) {
            if (m != null && mounted) {
              setState(() => _tmdbMeta = m);
              _pushNowPlayingMetadata();
              // Issue #65: the in-flight resolve landing is what unblocks the
              // skip-segment lookup on a first (cold-cache) play.
              _maybeRemoteSkipLookup();
            }
          })
          .catchError((_) {}));
    }
    // A-B loop points are per-video.
    _abA = null;
    _abB = null;
    _hdrPaywallShowing = false;
    _remoteSegments = const [];
    _remoteSkipLookedUp = false;
    _remoteSkipInFlight = false;
    _introDbFallbackFired = false;
    _autoSkippedStarts.clear();
    _resetSkipPill();
    unawaited(AniskipStore.loadMode().then((m) {
      if (mounted) setState(() => _skipMode = m);
    }));
    // Issue #68: whether the skip pill auto-hides 5 s after entering a
    // segment (default) or stays for the whole segment.
    unawaited(SkipPillAutoHideStore.load().then((v) {
      if (mounted) setState(() => _skipPillAutoHide = v);
    }));
    // Seed chapters from the VideoItem (e.g. Jellyfin `MediaSources[].Chapters`);
    // native MKV parsing (`e.chapters`) will override once available.
    _chapters = video.chapters
        .map((c) => ExoChapter(title: c.title, startMs: c.startMs, endMs: c.endMs))
        .toList();
    if (_chapters.isNotEmpty && mounted) setState(() {});
    if (video.path == null && video.uri == null) {
      if (mounted) {
        setState(() => _error = 'No video source provided.');
      }
      return;
    }
    // "Watch from beginning" clears the saved position so the details screen
    // stops showing the resume button for this engine.
    if (widget.startFromBeginning) {
      await _clearResume();
      final engine = (_engine == PlayEngine.mpv || _mpvActive) ? 'mpv' : 'media3';
      await AudioTrackStore.clear(_resumeKey, engine: engine);
    }
    Duration? resume;
    if (!_inTests && !widget.startFromBeginning) {
      // Read the resume position for the ACTIVE engine (not hardcoded to
      // 'media3' - MPV saves under 'mpv' and would be missed).
      final engine = (_engine == PlayEngine.mpv || _mpvActive) ? 'mpv' : 'media3';
      resume = await ResumeStore.positionFor(_resumeKey, engine: engine);
      // Jellyfin media-server sync: the server-side resume position
      // (UserData.PlaybackPositionTicks, kept current by our progress
      // reports) wins when it is further along than the local one.
      if (_current.jellyfinItemId != null) {
        final serverPos = await _jellyfinServerPosition();
        if (serverPos != null && (resume == null || serverPos > resume)) {
          resume = serverPos;
        }
      }
      // Skip trivial positions and "basically finished" ones.
      if (resume != null && resume < const Duration(seconds: 10)) resume = null;
      if (resume != null &&
          video.duration > Duration.zero &&
          video.duration - resume < const Duration(seconds: 5)) {
        resume = null;
      }
    }
    // Load the saved audio track to restore after tracks arrive.
    // Skip when "Watch from beginning" - the user wants the default track.
    _pendingAudioTrackRestore = widget.startFromBeginning
        ? null
        : await AudioTrackStore.load(
            _resumeKey,
            engine: (_engine == PlayEngine.mpv || _mpvActive) ? 'mpv' : 'media3',
          );
    // Per-series fallback (quick win #22): only when no per-file pick exists,
    // the file belongs to a series, and this is not "Watch from beginning".
    await _loadSeriesTrackPrefs(video);
    // Sidecar discovery is best-effort and MUST NOT gate open(): a full SMB
    // listDirectory of a Movies folder can take hundreds of ms, and Media3
    // needs every millisecond for the first frame. Cap the wait at 250ms -
    // a warm LAN listing usually lands inside that; a cold/slow one falls
    // through to embedded subs (native open() still pairs local siblings).
    final externalSubsFuture = _resolveExternalSubtitles(video);
    final externalSubs = await externalSubsFuture.timeout(
      const Duration(milliseconds: 250),
      onTimeout: () => video.externalSubtitles,
    );
    final readingLang = await SubtitlePrefs.loadReadingLanguage();
    // iOS: re-grant security-scoped access before the native player touches
    // the file. Files inside a bookmarked folder (Files-app picker /
    // external SMB drive) lose their grant between launches - without this,
    // AVPlayer hits a provider file with no access scope and either errors
    // ("Operation not permitted") or crashes the process. Cover the case
    // where the video has no `path` but a file:// uri instead.
    if (!_inTests && Platform.isIOS && !_mpvActive) {
      try {
        final fsPath = video.path ??
            (video.uri != null && video.uri!.startsWith('file://')
                ? Uri.decodeComponent(
                    video.uri!.substring('file://'.length))
                : null);
        if (fsPath != null && fsPath.isNotEmpty) {
          await FileBrowserService.instance.resolvePath(fsPath);
        }
      } catch (_) {}
    }
    // The native side reads the spatial-audio preference straight from the
    // prefs (it is the only way it learns it without a channel round trip),
    // so an expired trial or a lapsed subscription has to be corrected
    // BEFORE the open - otherwise the paid feature stays on for free.
    if (!_inTests && Platform.isIOS) {
      try {
        await SpatialAudioStore.effectiveEnabled();
        // Same for the MetalFX upscale pref, which the engine reads straight
        // from UserDefaults when building LoadOptions.
        await IosUpscaleStore().effectiveEnabled();
      } catch (_) {}
    }
    // Media3 picture controls: session-only values, reset per open; profiles
    // (PictureProfileStore) are what persist across sessions. The effect
    // pipeline is armed only for SDR content - HDR/DV keeps the direct
    // decoder→SurfaceView passthrough (the GL pipeline would strip it).
    _exoPictureBrightness = 0;
    _exoPictureContrast = 0;
    _exoPictureSaturation = 0;
    _media3PictureAvailable =
        Platform.isAndroid && video.hdrFormat == HdrFormat.sdr;
    try {
      await _exo?.open(
        video.path ?? '',
        uri: video.uri,
        subtitleUri: video.subtitleUri,
        startPositionMs: resume?.inMilliseconds,
        httpHeaders: video.httpHeaders,
        allowSelfSigned: video.allowSelfSigned,
        resumeKey: _resumeKey,
        title: video.title,
        externalSubtitles: externalSubs,
        decoderMode: _decoderMode.storageString,
        readingLanguage: readingLang,
        pictureEffectsArmed: _media3PictureAvailable,
        pictureBrightness: _exoPictureBrightness,
        pictureContrast: _exoPictureContrast,
        pictureSaturation: _exoPictureSaturation,
      );
      // Re-apply the user's persisted fit mode + speed + audio filters.
      _exo?.setFitMode(_fitMode);
      _exo?.setSpeed(_playbackSpeed);
      _exo?.setAudioBoost(_audioBoost);
      _exo?.setNightMode(_nightMode);
      _exo?.setAc3VolumeConfig(_ac3Volume);
      // After `open`, so the lock-screen title and artwork change together.
      // A cached miss deliberately clears the previous title/poster.
      _pushNowPlayingMetadata();
      // Announce playback to the Jellyfin server (media-server sync).
      if (!_inTests) unawaited(_reportJellyfinStart(resume));
    } catch (e) {
      _setTerminalError('Playback unavailable: $e');
    }
  }

  void _saveResume(Duration position) {
    if (_inTests) return;
    final key = _resumeKey;
    if (key.isEmpty || position <= Duration.zero) return;
    final engine = _mpvActive ? 'mpv' : 'media3';
    debugPrint('saveResume: key=$key, pos=$position, engine=$engine, mpvActive=$_mpvActive');
    ResumeStore.save(key, position, engine: engine);
    // Keep the home "Continue watching" list in sync (skip trivial positions).
    if (position >= const Duration(seconds: 10)) {
      ContinueWatchingStore.save(_withLiveDuration, position);
    }
    // Media-server sync: report progress so the server-side resume position
    // (shown on other devices) stays current.
    unawaited(_reportJellyfinProgress(position));
  }

  // -------------------------------------------------------------------------
  // Jellyfin media-server sync: pull the server resume
  // position on open, push playback progress while playing, and mark the
  // item played on the server when it ends. All best-effort.
  // -------------------------------------------------------------------------

  Future<JellyfinServer?> _jellyfinServerForCurrent() async {
    final sid = _current.jellyfinServerId;
    if (sid == null || sid.isEmpty) return null;
    try {
      return await JellyfinClient().serverForUrl(sid);
    } catch (_) {
      return null;
    }
  }

  /// Server-side resume position for the current Jellyfin item, if any.
  Future<Duration?> _jellyfinServerPosition() async {
    final iid = _current.jellyfinItemId;
    if (iid == null) return null;
    final server = await _jellyfinServerForCurrent();
    if (server == null) return null;
    try {
      final item = await JellyfinClient().getItem(server, iid);
      final pos = item?.serverPosition ?? Duration.zero;
      return pos > Duration.zero ? pos : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _reportJellyfinStart(Duration? resume) async {
    final iid = _current.jellyfinItemId;
    if (iid == null) return;
    final server = await _jellyfinServerForCurrent();
    if (server == null) return;
    await JellyfinClient().reportPlaybackStart(
      server,
      iid,
      positionTicks: (resume ?? Duration.zero).inMicroseconds * 10,
    );
  }

  Future<void> _reportJellyfinProgress(Duration position) async {
    final iid = _current.jellyfinItemId;
    if (iid == null || position <= Duration.zero) return;
    final server = await _jellyfinServerForCurrent();
    if (server == null) return;
    await JellyfinClient().reportPlaybackProgress(
      server,
      iid,
      position.inMicroseconds * 10,
    );
  }

  Future<void> _reportJellyfinStopped() async {
    final iid = _current.jellyfinItemId;
    if (iid == null) return;
    final server = await _jellyfinServerForCurrent();
    if (server == null) return;
    await JellyfinClient()
        .reportPlaybackStopped(server, iid, _position.inMicroseconds * 10);
  }

  Future<void> _setJellyfinPlayed(bool played) async {
    final iid = _current.jellyfinItemId;
    if (iid == null) return;
    final server = await _jellyfinServerForCurrent();
    if (server == null) return;
    await JellyfinClient().setPlayed(server, iid, played);
  }

  /// The current video, but with a real duration when the player already knows
  /// it (WebDAV/stream URLs start with `Duration.zero`, and the card needs the
  /// duration to draw its progress bar).
  VideoItem get _withLiveDuration =>
      _duration > Duration.zero && _current.duration <= Duration.zero
      ? _current.withPlaybackInfo(duration: _duration)
      : _current;

  /// Resolves the external subtitle track list for the current video.
  ///
  /// **Priority: sidecar files in the same folder > server-supplied
  /// external subs (Jellyfin DeliveryUrls) > embedded container tracks.**
  /// If the source already provides external subs (e.g. the WebDAV / SMB /
  /// FTP browser screens), they're used as-is. Otherwise, when the video
  /// is opened from a network share that supports directory listing
  /// (Android only), the parent folder is probed for matching `.srt` /
  /// `.ass` / `.vtt` / `.sub` / `.ttml` / `.smi` / `.mpl2` files and the
  /// best match is auto-selected (with the rest still reachable in the CC
  /// sheet).
  ///
  /// Falls through to the existing external list when no sidecars are
  /// found; the player then falls back to the container's embedded track.
  /// Errors are swallowed (sidecar discovery is best-effort and must never
  /// block playback).
  Future<List<VideoExternalSub>> _resolveExternalSubtitles(VideoItem video) async {
    final existing = video.externalSubtitles;
    List<VideoExternalSub> resolved;
    // Source already attached its own external subs (Jellyfin, folder
    // bookmark, etc.) - use them as-is, but enforce the
    // "external > embedded always" priority by promoting the first
    // external to default when none is flagged. Without this, the
    // engine falls back to the container's embedded PGS/ASS track on
    // any media server that didn't mark an external as default
    // (Jellyfin only does so for explicitly-flagged sidecars; most DLNA
    // servers never fill the field).
    if (existing.isNotEmpty) {
      resolved = promoteFirstExternalAsDefault(existing);
    } else if (_inTests) {
      return const [];
    } else {
      final sidecars = await SidecarSubtitleService.instance.find(video);
      // `SidecarSubtitleService.find` already marks the first match
      // `isDefault: true`, so no promotion needed here.
      resolved = sidecars;
    }
    if (_inTests) return resolved;
    // Copy any remotely-streamed sidecar (SMB/FTP/HTTP external
    // subs) to a local cache file so the engine reads it locally rather than
    // re-streaming the remote URL (AVP issue #1605). Best-effort: a failing
    // download (e.g. a Jellyfin server that's slow to answer a subtitle GET)
    // must NEVER abort playback - keep the remote URIs and play on.
    try {
      return await SidecarSubtitleService.instance.ensureLocal(video, resolved);
    } catch (e) {
      // ignore: avoid_print
      print('[player] subtitle localize failed, keeping remote tracks: $e');
      return resolved;
    }
  }

  /// When the hardware video decoder fails (e.g. HEVC Main10 that MediaCodec
  /// claims to support but can't actually decode), try three fallback steps:
  ///
  ///  1. **FFmpeg video**: force empty video decoder list so Media3 uses its
  ///     bundled FfmpegVideoRenderer extension (NextLib). Fast, stays in the
  ///     Media3 pipeline.
  ///  2. **libmpv**: if FFmpeg video also fails, hand off to mpv's own
  ///     bundled FFmpeg decode path.
  ///  3. **Terminal error**: neither engine can play the file.
  ///
  /// The original decoder mode is saved and restored on the next open.
  Future<void> _trySoftwareDecodeFallback(String fallbackError) async {
    debugPrint('sw-fallback: called, swRetried=$_swRetried, ffmpegVideoRetried=$_ffmpegVideoRetried, decoderMode=$_decoderMode, error=$fallbackError');
    // Step 1: If we haven't tried FFmpeg video yet, force empty video decoder
    // list so Media3 uses the FfmpegVideoRenderer extension (NextLib FFmpeg).
    // This is faster than mpv and stays in the Media3 pipeline.
    if (!_ffmpegVideoRetried && !_mpvActive && Platform.isAndroid) {
      _ffmpegVideoRetried = true;
      _decoderOverride = _decoderMode;
      _decoderMode = DecoderMode.ffmpegVideo;
      final pos = _position;
      final dur = _duration;
      debugPrint('sw-fallback: forcing FFmpeg video decode at ${pos.inMilliseconds}ms');
      _error = 'Hardware decoder failed - retrying with FFmpeg…';
      setState(() {});
      try {
        await _reopenAt(pos, dur);
        _decoderMode = _decoderOverride!;
        _decoderOverride = null;
        debugPrint('sw-fallback: FFmpeg video decode succeeded');
        return;
      } catch (_) {
        // FFmpeg video also failed - restore mode and fall through to mpv.
        _decoderMode = _decoderOverride ?? _decoderMode;
        _decoderOverride = null;
        debugPrint('sw-fallback: FFmpeg video decode also failed, trying mpv');
      }
    }
    // Step 2: Try mpv as the final fallback - only when the user hasn't
    // pinned Media3 (explicit default = no silent engine switch).
    if (!_autoFallbackTried &&
        !_mpvActive &&
        Platform.isAndroid &&
        _defaultEngine.allowFallback &&
        _mpvSourceFor(_current).isNotEmpty) {
      _autoFallbackTried = true;
      _error = 'Media3 cannot play this file - trying libmpv…';
      setState(() {});
      debugPrint('sw-fallback: auto-fallback to mpv');
      unawaited(LastEngineStore.save(_resumeKey, 'mpv'));
      await _startMpvFallback(automatic: true);
      return;
    }
    debugPrint('sw-fallback: auto-fallback NOT tried (tried=$_autoFallbackTried, mpvActive=$_mpvActive, allowFallback=${_defaultEngine.allowFallback}, source=${_mpvSourceFor(_current)})');
    _setTerminalError(fallbackError);
  }

  /// Manual engine switch from the Media3 error surface ("Try with MPV"
  /// button). Also used for auto-fallback when both HW and SW Media3 decode
  /// fail - the player tries mpv automatically before showing the error.
  Future<void> _startMpvManual() async {
    if (_mpvActive || _inTests) return;
    if (!Platform.isAndroid) return;
    if (_mpvSourceFor(_current).isEmpty) return;
    debugPrint('mpv: engaging by user choice');
    unawaited(_startMpvFallback(automatic: false));
  }

  /// Offers the MPV engine when Media3 reports VC-1 (issue #51).
///
/// Advisory only - it never switches engines on its own and never blocks
/// playback. [Platform.isIOS] is excluded because mpv is Android-only, so on
/// iOS there is nothing to offer and the warning would be noise.
Future<void> _offerVc1Mpv() async {
  if (_inTests || !Platform.isAndroid || !mounted) return;
  // Nothing to hand off to if this source has no mpv-readable URI.
  if (_mpvSourceFor(_current).isEmpty) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  final advanced = isVc1AdvancedProfile(_liveVideoCodecRaw) ||
      isVc1AdvancedProfile(_liveVideoMimeRaw);
  debugPrint('vc1: detected${advanced ? ' Advanced' : ''} - offering MPV '
      '(codecs=$_liveVideoCodecRaw mime=$_liveVideoMimeRaw)');
  messenger.showSnackBar(
    SnackBar(
      duration: const Duration(seconds: 12),
      content: Text(
        advanced
            ? 'VC-1 Advanced has no hardware or Media3 software decoder on '
                'Android, so this track may show black. Play it with MPV.'
            : 'VC-1 may show black on the default engine. Play it with MPV.',
      ),
      action: SnackBarAction(
        label: 'Play with MPV',
        onPressed: () => unawaited(_startMpvManual()),
      ),
    ),
  );
}

/// Sets a terminal backend error. Media3 does NOT auto-fallback to mpv
  /// anymore - the error surface shows a "Try with MPV" button instead, and
  /// the details screen offers both engines up front.
  void _setTerminalError(String message) {
    if (mounted) setState(() => _error = message);
  }

  /// Opens the video in an external player app via Android ACTION_VIEW.
  /// For SMB, builds a real smb://user@host/share/path URI.
  /// For FTP/SFTP, builds a real ftp://user@host/path URI.
  /// For HTTP/WebDAV/Jellyfin/UPnP, passes the streaming URL directly.
  Future<void> _openInExternalPlayer() async {
    final video = _current;
    final path = video.path;
    if (path == null && video.uri == null) return;

    String targetUri;
    if (path?.startsWith('smb://') ?? false) {
      targetUri = await _buildExternalSmbUri(video) ?? video.uri ?? path!;
    } else {
      targetUri = video.uri ?? path!;
    }

    try {
      await OpenIntentService.launchExternalPlayer(
        uri: targetUri,
        title: video.title,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$e'),
            duration: const Duration(seconds: 3),
          ),
        );
      }
    }
  }

  /// Returns true if the gated feature is allowed, or shows the paywall.
  /// Use before any gated action (speed ≠1×, A-B, sleep timer, subtitle
  /// styling, download, OpenSubtitles search).
  Future<bool> _gate() async {
    // Wait for the first entitlement read before deciding: the StoreKit query
    // is asynchronous, and deciding on a half-read state would put the
    // paywall in front of a paying user right after launch or an app update.
    await Entitlements.instance.awaitReady();
    final gate = checkGate(
      gateEnabled: true,
      advanced: Entitlements.instance.isEntitled,
      paywallActive: Entitlements.instance.effectivePaywallEnabled,
    );
    if (gate != GateResult.paywallNeeded) return true;
    if (!mounted) return false;
    final purchased = await showPaywall(context);
    return purchased;
  }

  /// HDR (#9) is trial-gated: after the 7-day trial expires, a free
  /// non-subscriber playing Dolby Vision / HDR10 / HDR10+ / HLG content gets
  /// paused + the paywall. No countdown - the trial is wall-clock based, so
  /// nothing resets on seek/resume. Returns true if playback may proceed
  /// (entitled / not gated), false if it must stay paused.
  Future<bool> _checkHdrGate() async {
    final ent = Entitlements.instance;
    if (!ent.effectivePaywallEnabled || ent.isEntitled) return true;
    final isHdr = _liveHdr == HdrFormat.hdr10 ||
        _liveHdr == HdrFormat.hdr10plus ||
        _liveHdr == HdrFormat.dolbyVision ||
        _liveHdr == HdrFormat.hlg;
    if (!isHdr) return true;
    _exo?.pause();
    if (!mounted) return false;
    if (_hdrPaywallShowing) return false; // already up - don't stack
    _hdrPaywallShowing = true;
    final purchased = await showPaywall(context);
    _hdrPaywallShowing = false;
    if (purchased) return true; // just bought → allow playback
    return false; // dismissed without buying → keep it paused
  }

  Future<void> _downloadToDevice() async {
    final video = _current;
    if (video.uri == null && video.path == null) return;
    try {
      await DownloadManager.instance.startDownload(video);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context).playerDownloadingTitle(video.title)),
            duration: const Duration(seconds: 3),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context).playerDownloadFailed(e.toString())),
            duration: const Duration(seconds: 3),
          ),
        );
      }
    }
  }

  Future<void> _openDownloads() async {
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const DownloadScreen()),
    );
    // If a file path was returned, play it.
    if (result != null && mounted) {
      final video = VideoItem(
        id: 'local',
        title: result.split('/').last,
        path: result,
        duration: Duration.zero,
      );
      Navigator.of(context).push(
        PlayerScreen.route(
          video: video,
          startFromBeginning: true,
          initialEngine: _defaultEngine == DefaultEngine.mpv
              ? PlayEngine.mpv
              : PlayEngine.media3,
        ),
      );
    }
  }

  /// Resolves DreamPlayer's internal SMB path to a real
  /// smb://user@host/share/path using the saved server details.
  /// The serverId is extracted from resumeKey (smb:serverId/share/path).
  Future<String?> _buildExternalSmbUri(VideoItem video) async {
    try {
      final rk = video.resumeKey;
      if (rk == null || !rk.startsWith('smb:')) return null;
      final afterSmb = rk.substring(4); // <serverId>/<share>/<path>
      final firstSlash = afterSmb.indexOf('/');
      if (firstSlash < 0) return null;
      final serverId = afterSmb.substring(0, firstSlash);
      final shareAndPath = afterSmb.substring(firstSlash); // /<share>/<path>

      final servers = await SmbClient.instance.listServers();
      final server = servers.where((s) => s.id == serverId).firstOrNull;
      if (server == null || server.host.isEmpty) return null;

      final userInfo = server.username.isNotEmpty
          ? '${Uri.encodeComponent(server.username)}@'
          : '';
      final port = server.port == 445 ? '' : ':${server.port}';
      return 'smb://$userInfo${server.host}$port$shareAndPath';
    } catch (_) {
      return null;
    }
  }

  /// Starts the libmpv engine as the user's chosen PRIMARY player (details
  /// screen "Play with MPV"): no ExoPlayer backend is created at all. Mirrors
  /// the Media3 open-flow - resolve external subtitles (sidecar auto-pairing)
  /// and the resume position - then hand the file to mpv, which decodes
  /// hardware-first (`hwdec=mediacodec`) with its own internal FFmpeg
  /// software fallback.
  Future<void> _startMpvPrimary() async {
    if (_inTests) return;
    // Load the device WebView UA once - used as the default User-Agent for
    // every http(s) open on this engine (direct + bridge).
    unawaited(_loadMpvDefaultUserAgent());
    try {
      final subs = await _resolveExternalSubtitles(_current);
      if (subs.isNotEmpty) _current = _current.withExternalSubtitles(subs);
      Duration? resume;
      if (!widget.startFromBeginning) {
        debugPrint('mpv-primary: resumeKey=$_resumeKey, path=${_current.path}, uri=${_current.uri}, rk=${_current.resumeKey}');
        resume = await ResumeStore.positionFor(_resumeKey, engine: 'mpv');
        debugPrint('mpv-primary: resume from store = $resume (engine=mpv)');
        // Skip trivial positions and "basically finished" ones.
        if (resume != null && resume < const Duration(seconds: 10)) {
          debugPrint('mpv-primary: discarding trivial resume ($resume < 10s)');
          resume = null;
        }
        if (resume != null &&
            _current.duration > Duration.zero &&
            _current.duration - resume < const Duration(seconds: 5)) {
          debugPrint('mpv-primary: discarding near-end resume ($resume, dur=${_current.duration})');
          resume = null;
        }
        if (resume != null) _position = resume;
        debugPrint('mpv-primary: _position after resume logic = $_position');
      }
      // Restore the same audio track the user was listening to last time.
      // This path never runs _openCurrent, so without this the saved MPV
      // track id was never loaded and every resume fell back to auto/first.
      if (widget.startFromBeginning) {
        await AudioTrackStore.clear(_resumeKey, engine: 'mpv');
        _pendingAudioTrackRestore = null;
      } else {
        _pendingAudioTrackRestore =
            await AudioTrackStore.load(_resumeKey, engine: 'mpv');
      }
      await _loadSeriesTrackPrefs(_current);
      _mpvAudioDefaultApplied = false;
      _mpvAudioPinInFlight = false;
      // This path never runs _openCurrent, so load the audio extras (cover
      // art, tag/lyrics probe, siblings) here when the file is audio-only -
      // 2026-11-29: audio moved to mpv and art/lyrics vanished because the
      // extras were only loaded in _openCurrent.
      _audioExtrasLoaded = false;
      _leaving = false;
      if (!_hasVideoTrack) _loadAudioExtras();
      // Sibling snapshot for the episode prev/next buttons (issue #77) -
      // this path never runs _openCurrent, so it loads here too.
      _loadSiblingSnapshot();
      await _startMpvFallback(automatic: false);
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Could not start the MPV engine: $e');
      }
    }
  }

  /// Quick win #22: load the per-series audio/subtitle preferences for [video],
  /// applied later only when no per-file pick was restored. A movie (or an
  /// unparseable title) has no series key and keeps per-file picks only.
  Future<void> _loadSeriesTrackPrefs(VideoItem video) async {
    _seriesAudioRestoreTried = false;
    _seriesSubtitleRestoreTried = false;
    _pendingSeriesAudioPref = null;
    _pendingSeriesSubtitlePref = null;
    if (_pendingAudioTrackRestore != null || widget.startFromBeginning) return;
    final seriesKey = seriesKeyFor(
      providerKey: _tmdbMeta?.movie.providerKey,
      seriesName: video.seriesName,
      fileTitle: video.title,
    );
    if (seriesKey == null) return;
    _pendingSeriesAudioPref = await SeriesTrackStore.loadAudio(seriesKey);
    _pendingSeriesSubtitlePref = await SeriesTrackStore.loadSubtitle(seriesKey);
  }

  /// Remembers the per-series audio preference from a user pick (quick win #22).
  /// A preference with no language and no codec would match the first track of
  /// every later episode, so it is never saved.
  void _saveSeriesAudioPref({String? language, String? codecs, String? label}) {
    final lang = language?.trim();
    final codec = codecs?.trim();
    if ((lang == null || lang.isEmpty) && (codec == null || codec.isEmpty)) return;
    final key = seriesKeyFor(
      providerKey: _tmdbMeta?.movie.providerKey,
      seriesName: _current.seriesName,
      fileTitle: _current.title,
    );
    if (key == null) return;
    unawaited(SeriesTrackStore.saveAudio(
      key,
      TrackPreference(language: lang, codecs: codec, label: label),
    ));
  }

  /// Remembers the per-series subtitle preference from a user pick (quick win
  /// #22). Only a language is worth matching across files - a bare label or
  /// format would fire on the wrong track.
  void _saveSeriesSubtitlePref({String? language}) {
    final lang = language?.trim();
    if (lang == null || lang.isEmpty) return;
    final key = seriesKeyFor(
      providerKey: _tmdbMeta?.movie.providerKey,
      seriesName: _current.seriesName,
      fileTitle: _current.title,
    );
    if (key == null) return;
    unawaited(SeriesTrackStore.saveSubtitle(
      key,
      TrackPreference(language: lang),
    ));
  }

  Future<void> _startMpvFallback({bool automatic = true }) async {
    // The fallback is Android-only - iOS uses AetherEngine and its own
    // codec/error paths. Belt-and-braces: never instantiate libmpv on iOS.
    if (_mpvActive || _inTests) return;
    if (!Platform.isAndroid) return;
    unawaited(_loadMpvDefaultUserAgent());
    // Always re-read the MPV-engine audio pick here: auto/manual fallback
    // after a Media3 open leaves `_pendingAudioTrackRestore` as a Media3
    // int, which the MPV tracks listener ignores.
    if (widget.startFromBeginning) {
      await AudioTrackStore.clear(_resumeKey, engine: 'mpv');
      _pendingAudioTrackRestore = null;
    } else {
      _pendingAudioTrackRestore =
          await AudioTrackStore.load(_resumeKey, engine: 'mpv');
    }
    await _loadSeriesTrackPrefs(_current);
    // A pending track-switch restore belongs to the file we are leaving.
    _pendingTrackSwitchResume = null;
    _selectedAudioTrackBeforeSwitch = -1;
    _mpvAudioDefaultApplied = false;
    _mpvAudioPinInFlight = false;
    // Reset VO attach cache - new session gets fresh wid; otherwise a reused
    // global ref pointer value (MediaKitAndroidHelper) would be treated as
    // "wid unchanged" and we'd skip the critical vo=null/wid/vo=gpu attach,
    // leaving mpv with no surface and discardFps=100%.
    _mpvLastWid = 0;
    _mpvLastW = 0;
    _mpvLastH = 0;
    // A fresh MPV session: drop any http(s) bridge left over from a previous
    // file and re-arm the one-shot bridge retry for this file.
    await _stopMpvHttpBridge();
    _mpvHttpBridgeTriedKey = null;
    try {
      // Idempotent: loads the bundled libmpv native library.
      MediaKit.ensureInitialized();
      // NEVER two video surfaces: tear Media3 down before mpv's SurfaceView
      // mounts (hard constraint - prior attempt left both layers stacked).
      await _teardownExoForMpv();
      final player = Player();
      if (!mounted) {
        unawaited(player.dispose());
        return;
      }
      final surface = MpvSurfaceViewController()
        ..onSurfaceReady = _onMpvSurfaceReady
        ..onSurfaceLost = _onMpvSurfaceLost;
      _mpvPlayer = player;
      _mpvSurface = surface;
      _mpvActive = true;
      _mpvFailed = false;
      _mpvError = null;
      // The engine is live: push any now-playing title/art that landed while
      // mpv was starting (audio notification / lock screen).
      if (_nowPlayingPending) _pushNowPlayingMetadata();
      _liveSpatial = '';
      _mpvVideoParams = null;
      _mpvAnime4kApplied = false;
      _mpvAnime4kError = null;
      _mpvAnime4kHwdecCopy = false;
      // Thermal headroom: the GPU-heavy picture features (Anime4K, frame
      // interpolation) are the ones that heat the phone, so the device's
      // temperature decides how far they may go.
      ThermalMonitor.instance.removeListener(_onThermalChanged);
      ThermalMonitor.instance.addListener(_onThermalChanged);
      ThermalMonitor.instance.start();
      _mpvSpatialSub ??= SystemControls.instance.spatialAudioChanges.listen((status) {
        if (!mounted || !_mpvActive || _liveSpatial == status) return;
        setState(() {
          _liveSpatial = status;
        });
      });
      unawaited(SystemControls.instance.clearSpatialAudioStatus());
      _buffering = true;
      // Picture-in-picture: the native Media3 pip path can't serve the
      // fallback (idle ExoPlayer), so the Activity-level bridge takes over
      // while mpv owns playback.
      MpvPipService.instance
        ..onPipChanged = _onMpvPipChanged
        ..onPipDismissed = _onMpvPipDismissed
        ..onPlayPause = _onPipPlayPause
        ..onRewind = _onPipRewind
        ..onForward = _onPipForward
        ..onSeek = _onPipSeek
        ..onStop = _onPipStop;
      _syncMpvPipState();
      setState(() => _error = null);
      // Mirror AndroidVideoController.create video-output defaults without
      // creating a Flutter texture (vo stays null until --wid attaches).
      await _initMpvVideoOutput(player);
      _listenMpv(player);
      unawaited(player.setRate(_playbackSpeed));
      // 1. Wait for SurfaceView to exist and report valid size.
      // 2. Attach VO to that wid (vo=null → size → wid → force-window=yes →
      //    vo=gpu → vid=auto) - BaseMPVView.surfaceCreated order.
      // 3. NOW set hwdec - decoder inits with a live ANativeWindow.
      // 4. open() / play().
      // This avoids "Both surface and native_window are NULL" on mediacodec.
      try {
        await surface.waitUntilReady(timeout: const Duration(seconds: 8));
        if (surface.isReady) {
          await _attachMpvWid(surface.wid!, surface.width, surface.height);
          await _applyMpvHwdec(player); // decoder sees live surface now
        } else {
          debugPrint('mpv: surface not ready before open - open will wait');
        }
      } catch (e) {
        debugPrint('mpv: surface not ready before open: $e (will wait in open)');
      }
      if (automatic && mounted) {
        // Brief, honest signal that playback continued in a different engine.
        final messenger = ScaffoldMessenger.of(context);
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(
            content: Text(AppLocalizations.of(context).playerVideoNotSupported),
            duration: Duration(seconds: 3),
          ));
      }
      await _mpvOpen(player, _current, _position.inMilliseconds);
    } catch (e) {
      _markMpvFailed('The MPV engine couldn\'t start: $e');
    }
  }

  /// Disposes the Media3 controller so its platform view unmounts before the
  /// mpv SurfaceView mounts - one video surface only.
  Future<void> _teardownExoForMpv() async {
    _exoSub?.cancel();
    _exoSub = null;
    final exo = _exo;
    _exo = null;
    if (exo != null) {
      try {
        await exo.dispose();
      } catch (e) {
        debugPrint('mpv: exo dispose during switch: $e');
      }
      if (!mounted) return;
      // Rebuild without ExoPlayerView, then wait for a post-frame callback
      // to guarantee the native view is detached from the hierarchy.
      setState(() {});
      final completer = Completer<void>();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!completer.isCompleted) completer.complete();
      });
      await completer.future;
      // Extra margin for BLAST buffer return.
      await Future<void>.delayed(const Duration(milliseconds: 200));
    } else if (mounted) {
      setState(() {});
    }
  }

  /// Video-output properties media_kit's VideoController used to set - without
  /// registering a Flutter texture. `vo=null` until --wid is attached.
  /// MPV audio passthrough/transcode decision, shared by _initMpvVideoOutput
  /// (pre-open), _configureMpvAudio and applyMpvDownmixSetting (runtime).
  ///
  /// On Android/mpv this ALWAYS returns `('', '')` — `ao=audiotrack` (the only
  /// output media_kit's bundled libmpv ships on Android) is PCM-only and cannot
  /// take IEC61937 bitstream frames. Setting `audio-spdif` here makes mpv try
  /// passthrough, the AO can't take it, and playback stalls with no audio
  /// (the m4a/Atmos stall on the TV, 2026-11-30). Media3 is the passthrough
  /// engine on Android (it has proper IEC61937 AudioTrack support); mpv
  /// decodes everything to PCM on `ao=audiotrack`. `af` is likewise left empty
  /// — mpv's bundled libmpv does not include an AC3 encoder either.
  Future<(String, String)> _mpvSpdifAndAf() async => ('', '');

  Future<void> _initMpvVideoOutput(Player player) async {
    final platform = player.platform;
    if (platform is! NativePlayer || _inTests) return;
    // ctx starts as nullptr until async _create() finishes - setProperty with
    // waitForInitialization:false skips that wait and SIGSEGVs in
    // mpv_set_property_string. media_kit's AndroidVideoController always
    // awaits player.handle first for the same reason.
    try {
      await player.handle;
    } catch (e) {
      debugPrint('mpv: wait for player init failed: $e');
      return;
    }
    // force-window starts NO (BaseMPVView.initialize) - set YES only after
    // wid attaches in _attachMpvWidInner, so mpv never tries to render into
    // a not-yet-created surface.
    const props = <String, String>{
      'vo': 'null',
      'vid': 'auto',
      'opengl-es': 'yes',
      'force-window': 'no',
      'gpu-context': 'android',
      'ad': 'ffmpeg',
      'ao': 'audiotrack',
      'audio-channels': 'auto',
      'sub-use-margins': 'no',
      'sub-font-provider': 'none',
      // Must stay 'no'. With 'yes' mpv scales subtitles against the subtitle
        // file's own canvas rather than the video, so a 1920x1080 VobSub on a
        // 3840x2160 4K video renders at 2x and swallows half the picture
        // (issue #44). With 'no', sub-scale is relative to video height.
        'sub-scale-with-window': 'no',
      'hwdec-codecs': 'h264,hevc,mpeg4,mpeg2video,vp8,vp9,av1',
      // yt-dlp must NEVER run for a direct media link. The bundled mpv loads
      // ytdl_hook, and on 2026-12-09 an ordinary https .mkv made it fork a
      // yt-dlp subprocess that died of an fdsan abort (and a URL is never a
      // video-site link here - every source is already a direct file). The
      // fork is also what carries a poisoned descriptor table into a child.
      'ytdl': 'no',
      'script-opts': 'ytdl_hook-enable=no',
    };

    // https: mpv's bundled FFmpeg cannot read Android's per-user CA store, so
    // a direct https open failed TLS verification ("SSL peer certificate...
    // not OK"). mpv's own option pair - tls-verify + tls-ca-file pointed at a
    // real PEM bundle - is the fix used here; the bundle is an asset copied
    // next to the app's files. A missing path leaves mpv's default alone.
    final caFile = await cacertPath();
    if (caFile != null && caFile.isNotEmpty) {
      try {
        await platform.setProperty('tls-verify', 'yes');
        await platform.setProperty('tls-ca-file', caFile);
      } catch (err) {
        debugPrint('mpv: tls-ca-file unavailable: $err');
      }
    }

    for (final e in props.entries) {
      try {
        await platform.setProperty(e.key, e.value);
      } catch (err) {
        debugPrint('mpv: init prop ${e.key} failed: $err');
      }
    }
    // Audio passthrough is Media3's job (IEC61937 AudioTrack). MPV's
    // `ao=audiotrack` is PCM-only and cannot take IEC61937 bitstream frames,
    // so `audio-spdif` is never set and `af` is never touched. MPV decodes
    // everything to PCM.
    try {
      await _mpvSpdifAndAf(); // always returns ('', '')
    } catch (e) {
      debugPrint('mpv: audio config unavailable: $e');
    }
  }

  /// Native SurfaceView created / resized - attach `--wid` (media_kit order).
  void _onMpvSurfaceReady(int wid, int width, int height) {
    final player = _mpvPlayer;
    if (player == null || _mpvFailed) return;
    unawaited(_attachMpvWid(wid, width, height));
    if (mounted) {
      setState(() {
        if (_controlsBeforeSurfaceLoss) {
          _controlsBeforeSurfaceLoss = false;
          _controlsVisible = true;
        }
      });
      if (_controlsVisible) _restartHideTimer();
    }
  }

  /// Surface destroyed (rotation / activity recreate) - clear `--wid` so mpv
  /// does not write into a dead Surface. Re-attaches on the next ready event.
  void _onMpvSurfaceLost() {
    // Drop chrome for the shutter gap - otherwise the center play button
    // paints on black and reads as a flash / stacked surface.
    _controlsBeforeSurfaceLoss = _controlsVisible;
    if (_controlsVisible) {
      _hideTimer?.cancel();
      if (mounted) setState(() => _controlsVisible = false);
    }
    final platform = _mpvPlayer?.platform;
    if (platform is! NativePlayer) return;
    // Bump the attach generation so any in-flight attach aborts before it
    // re-sets wid against a surface that no longer exists.
    _mpvAttachGen++;
    _mpvLastWid = 0;
    _mpvLastW = 0;
    _mpvLastH = 0;
    unawaited(() async {
      try {
      // BaseMPVView.surfaceDestroyed order: vo=null → force-window=no → wid=0.
      await platform.setProperty('vo', 'null');
      await platform.setProperty('force-window', 'no');
      await platform.setProperty('wid', '0');
      await platform.setProperty('vid', 'no');
      } catch (e) {
        debugPrint('mpv: surface clear failed: $e');
      }
    }());
    if (mounted) {
      setState(() {
        if (_mpvPictureControlsOpen) _mpvPictureControlsOpen = false;
        _picturePanelOpen = false;
      });
    }
  }

  /// Sets mpv `--wid` to the SurfaceView's JNI global ref. Property order
  /// matches media_kit `AndroidVideoController.widListener` (critical:
  /// `vo=null` first, size before wid, re-init `vo` after size).
  /// Serialized: overlapping surfaceReady/surfaceChanged must not interleave
  /// vo/wid swaps (that is what leaves MediaCodec with a NULL surface).
  Future<void> _attachMpvWid(int wid, int width, int height) {
    final prev = _mpvAttachChain ?? Future<void>.value();
    final next = prev.then((_) => _attachMpvWidInner(wid, width, height));
    _mpvAttachChain = next.catchError((_) {});
    return next;
  }

  Future<void> _attachMpvWidInner(int wid, int width, int height) async {
    final player = _mpvPlayer;
    if (player == null || wid <= 0 || width <= 0 || height <= 0) return;
    // Debounce: surfaceChanged fires continuously (even without rotation).
    // Full vo=null/wid/vo=gpu re-init mid-playback leaves mediacodec with
    // NULL surface -> "Both surface and native_window are NULL" + black video
    // but subtitles (OSD) still show. Only re-init when wid actually changed;
    // size-only changes just update android-surface-size.
    if (wid == _mpvLastWid && width == _mpvLastW && height == _mpvLastH) {
      return;
    }
    final isSizeOnlyChange = wid == _mpvLastWid && wid != 0;
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    final gen = ++_mpvAttachGen;
    // ctx is nullptr until _create() completes - never skip the init wait.
    try {
      await player.handle;
      if (gen != _mpvAttachGen || _mpvPlayer != player) return;
      if (isSizeOnlyChange) {
        // Size-only (rotation layout): no VO reset, just tell mpv new size.
        // Full VO reset here would pause audio and produce black frames.
        debugPrint('mpv: surface size update ${width}x$height (wid unchanged)');
        await platform.setProperty('android-surface-size', '${width}x$height');
        _mpvLastW = width;
        _mpvLastH = height;
        await _applyMpvFitProps();
        // REX-Player surfaceChanged: while paused mpv's render loop is idle
        // and never draws at the new geometry - the compositor stretches the
        // old buffer and leaves black/uninitialized regions. A zero-distance
        // exact seek forces one frame at the new size without advancing.
        try {
          final paused = !player.state.playing;
          if (paused) {
            await platform.command(['seek', '0', 'relative+exact']);
            debugPrint('mpv: paused size-change repaint seek 0 relative+exact');
          }
        } catch (e) {
          debugPrint('mpv: paused repaint seek failed: $e');
        }
        if (mounted) setState(() {});
        return;
      }
      // Full VO re-init for new wid (BaseMPVView.surfaceCreated order):
      // wid (attachSurface) → force-window=yes → vo=gpu.
      // size is set before wid so the first frame has correct geometry.
      await platform.setProperty('vo', 'null');
      await platform.setProperty('android-surface-size', '${width}x$height');
      await platform.setProperty('wid', '$wid');
      // Forces mpv to render video/subs/OSD into OUR surface (BaseMPVView
      // comment: even if it would ordinarily not). Must be YES after wid
      // attaches - init leaves it NO so VO never opens a phantom window.
      await platform.setProperty('force-window', 'yes');
      // Prefer gpu-next when the custom libmpv (libplacebo) is present;
      // stock rejects it silently (media_kit ignores return) - probe once.
      if (_mpvAnime4kEnabled && _mpvAnime4kEligible) {
        await platform.setProperty('vo', 'gpu');
        await platform.setProperty('gpu-api', 'opengl');
        await platform.setProperty('profile', 'gpu-hq');
      } else if (await _mpvGpuNextAvailable(player)) {
        await platform.setProperty('vo', 'gpu-next');
        if (_toneMapMode == ToneMapMode.native) {
          await platform.setProperty('target-colorspace-hint', 'yes');
        }
      } else {
        await platform.setProperty('vo', 'gpu');
      }
      await platform.setProperty('vid', 'auto');
      if (gen != _mpvAttachGen || _mpvPlayer != player) return;
      _mpvLastWid = wid;
      _mpvLastW = width;
      _mpvLastH = height;
      // Keep current frame visible after surface recreate (rotation).
      final pos = player.state.position;
      if (pos > Duration.zero) {
        await player.seek(pos);
      }
      if (gen != _mpvAttachGen || _mpvPlayer != player) return;
      debugPrint('mpv: surface attached wid=$wid ${width}x$height');
      await _applyMpvFitProps();
       await _applyMpvPictureAdjustments(
         player: player,
         waitForAttach: false,
       );
       if (_mpvAnime4kEnabled && _mpvAnime4kEligible) {
         await _applyMpvAnime4kProperties(
           player,
           enabled: true,
           manageHwdec: false,
         );
       }
       if (mounted) setState(() {});

    } catch (e) {
      debugPrint('mpv: surface attach failed: $e');
    }
  }

  /// Maps the current fit mode onto mpv `keepaspect` / `panscan` (the Flutter
  /// [Video] widget is gone - the SurfaceView fills its parent).
  Future<void> _applyMpvFitProps() async {
    final player = _mpvPlayer;
    final platform = player?.platform;
    if (player == null || platform is! NativePlayer) return;
    try {
      await player.handle;
      switch (_fitMode) {
        case VideoFitMode.fit:
          await platform.setProperty('keepaspect', 'yes');
          await platform.setProperty('panscan', '0.0');
        case VideoFitMode.fullscreen:
        case VideoFitMode.stretch:
          await platform.setProperty('keepaspect', 'no');
          await platform.setProperty('panscan', '0.0');
        case VideoFitMode.crop:
        case VideoFitMode.ratio4x3:
        case VideoFitMode.ratio16x9:
        case VideoFitMode.ratio185:
        case VideoFitMode.ratio239:
          await platform.setProperty('keepaspect', 'yes');
          await platform.setProperty('panscan', '1.0');
      }
    } catch (e) {
      debugPrint('mpv: fit props failed: $e');
    }
  }

  Future<void> _configureMpvAudio(Player player, {bool skipHwdec = false}) async {
    final platform = player.platform;
    if (platform is! NativePlayer || _inTests) {
      // Logged rather than returned in silence. Every `setProperty` below is
      // gated on this same check, so a failing test here means NO mpv option
      // is being set at all - `volume-max` never rises above mpv's default of
      // 100, and `af` is never touched. That is invisible from the outside:
      // no exception, and our own logs cheerfully report the values we
      // *asked* for rather than the ones mpv accepted.
      debugPrint('mpv: _configureMpvAudio SKIPPED '
          'platform=${platform.runtimeType} isNativePlayer='
          '${platform is NativePlayer} inTests=$_inTests');
      return;
    }
    if (!skipHwdec) await _applyMpvHwdec(player);
    // Explicit OpenGL ES context + fast profile - required on some low-powered
    // MediaTek SoCs (G81 etc.) where mpv's auto-detection fails and the video
    // layer never attaches to the SurfaceView, resulting in audio-only
    // playback with a black screen. `profile=fast` reduces decode overhead on
    // budget chips.
    try {
      await platform.setProperty('gpu-context', 'android');
      await platform.setProperty('opengl-es', 'yes');
      await platform.setProperty('profile', 'fast');
      debugPrint('mpv: gpu-context=android, opengl-es=yes, profile=fast');
    } catch (e) {
      debugPrint('mpv: gpu context config unavailable: $e');
    }
    // Enable hardware decoding for ALL supported codecs.
    try {
      await platform.setProperty('hwdec-codecs', 'all');
      debugPrint('mpv: hwdec-codecs = all');
    } catch (e) {
      debugPrint('mpv: hwdec-codecs=all unavailable: $e');
    }
    // hwdec-software-fallback MISS on this build - skip.
    // Color-space / tone-map (issue #21). Probed once: media_kit's
    // setProperty ignores mpv's return code, so try/catch alone cannot
    // detect a stock libmpv without libplacebo - set then get.
    await _applyMpvToneMap(player);
    // Frame interpolation (issue #53). Applied after the VO is chosen: mpv's
    // interpolation lives in the renderer, so it has to be configured against
    // the VO that is actually in use.
    await _applyMpvInterpolation(player);

    // Stock HDR→SDR extras (bt.2390 family) only when gpu-next is absent
    // - gpu-next path is fully configured in _applyMpvToneMap.
    if (!await _mpvGpuNextAvailable(player)) {
      try {
        await platform.setProperty('tone-mapping', 'bt.2390');
        await platform.setProperty('gamut-mapping-mode', 'perceptual');
        await platform.setProperty('hdr-peak-percentile', '99.95');
        await platform.setProperty('hdr-contrast-recovery', '0.30');
        await platform.setProperty('hdr-peak-decay-rate', '20.0');
        debugPrint('mpv: stock HDR tone mapping configured (bt.2390, perceptual, peak/contrast)');
      } catch (e) {
        debugPrint('mpv: tone mapping config unavailable: $e');
      }
    }
    await _applyMpvPictureAdjustments(player: player);
    // Subtitle rendering (improved from mpv-config community presets):
    // - sub-auto=fuzzy: auto-detect embedded subtitle tracks by language.
    // - sub-visibility=yes: ensure subtitles are rendered on screen.
    // - demuxer-mkv-subtitle-preroll=yes: read MKV subtitle packets before
    //   playback starts (needed for PGS/DVB bitmap subtitles).
    // - sub-fix-timing=yes: fix subtitle timing glitches (overlapping cues).
    // - blend-subtitles=yes: render subtitles into video frame at GPU level
    //   for sharper text and proper alpha blending.
    // - sub-ass-override=yes: let user subtitle styling override embedded
    //   ASS/SSA styles (font, color, size preferences actually apply).
    try {
      await platform.setProperty('sub-auto', 'fuzzy');
      await platform.setProperty('sub-visibility', 'yes');
      // Secondary (dual) subtitles render at the top edge.
      await platform.setProperty('secondary-sub-visibility', 'yes');
      await platform.setProperty('secondary-sub-pos', '100');
      await platform.setProperty('demuxer-mkv-subtitle-preroll', 'yes');
      await platform.setProperty('sub-fix-timing', 'yes');
      await platform.setProperty('blend-subtitles', 'yes');
      await platform.setProperty('sub-ass-override', 'yes');
      debugPrint('mpv: subtitles configured (auto, visibility, secondary, preroll, fix-timing, blend, ass-override)');
    } catch (e) {
      debugPrint('mpv: subtitle config unavailable: $e');
    }
    // Audio configuration:
    // - volume-max=200: allow volume boost up to 200%.
    // - audio-pitch-correction=yes: maintain pitch when speed changes
    //   (no chipmunk voices at 1.5x/2x).
    // - audio-normalize-downmix: OFF by default, which is also mpv's default.
    //   It used to be forced on here for a "balanced" 5.1/7.1 downmix, but it
    //   scales the output down and made the MPV engine noticeably quieter than
    //   Media3 for the same file - issue #37. mpv's manual says of the enabled
    //   case that "the output might be too silent", and its maintainer moved to
    //   `no` because users reported the downmix being too quiet. Now a setting
    //   (Settings -> Player), so clipping-sensitive downmixes remain available.
    try {
      final normalizeDownmix = await MpvDownmixStore.load();
      // Downmix to stereo (Settings -> Audio): force mpv's output layout to
      // stereo; its swresample downmix keeps the centre channel at -3 dB,
      // which is what keeps dialogue loud on stereo headphones/speakers.
      // Ignored for bitstream passthrough (audio-spdif) - mpv does not
      // decode those, so nothing is downmixed there.
      final downmix = await AudioDownmixStore.load();
      // Ceiling for _applyMpvVolume to work against; it raises this further
      // when the user's boost needs more headroom than 200%.
      await platform.setProperty('volume-max', '400');
      await platform.setProperty('audio-pitch-correction', 'yes');
      await platform.setProperty(
        'audio-normalize-downmix',
        normalizeDownmix ? 'yes' : 'no',
      );
      await platform.setProperty(
        'audio-channels',
        downmix ? 'stereo' : 'auto',
      );
      // Re-apply passthrough/transcode here too (covers reloads and a pref
      // change mid-session; the pre-open set lives in _initMpvVideoOutput).
      // Audio passthrough is Media3's job (IEC61937 AudioTrack). MPV's
      // `ao=audiotrack` is PCM-only - `audio-spdif` is never set and `af` is
      // never touched. MPV decodes everything to PCM.
      await _mpvSpdifAndAf(); // always returns ('', '')
      debugPrint('mpv: audio configured (volume-max=400, pitch-correction, '
          'normalize-downmix=${normalizeDownmix ? 'yes' : 'no'}, '
          'audio-channels=${downmix ? 'stereo' : 'auto'}, '
          'audio-spdif=off af=none)');
    } catch (e) {
      debugPrint('mpv: audio config unavailable: $e');
    }
  }

  /// Re-applies just the downmix normalisation, so changing the setting does
  /// not require reopening the file. Called from Settings on return.
  Future<void> applyMpvDownmixSetting() async {
    final player = _mpvPlayer;
    if (player == null || _mpvFailed) return;
    try {
      await player.handle;
      final platform = player.platform;
      // setProperty only exists on the native implementation, not the
      // PlatformPlayer interface.
      if (platform is! NativePlayer) return;
      final normalize = await MpvDownmixStore.load();
      await platform.setProperty(
        'audio-normalize-downmix',
        normalize ? 'yes' : 'no',
      );
      final downmix = await AudioDownmixStore.load();
      await platform.setProperty(
        'audio-channels',
        downmix ? 'stereo' : 'auto',
      );
      // Passthrough/transcode prefs may have changed in Settings while playing.
      // MPV is PCM-only - `audio-spdif` is never set and `af` is never touched.
      await _mpvSpdifAndAf(); // always returns ('', '')
      debugPrint('mpv: audio-normalize-downmix -> ${normalize ? 'yes' : 'no'}, '
          'audio-channels -> ${downmix ? 'stereo' : 'auto'}, '
          'audio-spdif -> off af -> none)');
    } catch (e) {
      debugPrint('mpv: downmix setting failed: $e');
    }
  }

  /// Applies the user's [SubtitleStyle] to mpv via properties, mirroring
  /// what [setSubtitleStyle] does for Media3. Called after mpv opens and
  /// whenever the user changes subtitle settings while mpv is active.
  Future<void> _applyMpvSubtitleStyle(Player player) async {
    final platform = player.platform;
    if (platform is! NativePlayer || _inTests) return;
    final s = _subtitleStyle;
    try {
      // A Google family has to exist as a file for libass; resolvePath copies
      // bundled assets out (offline) or reuses google_fonts' download cache.
      final fontDir = await SubtitleFonts.directoryPath();
      if (fontDir != null) {
        await platform.setProperty('sub-fonts-dir', fontDir);
      }
      // A user-picked font file is already in that dir (custom_<stem>.ttf) -
      // just make sure it is still there; sub-fonts-dir + sub-font resolve it.
      final customFont = await SubtitleFonts.customFontPathIfValid(s.customFontPath);
      if (s.googleFont != null) {
        await SubtitleFonts.resolvePath(s.googleFont);
      }
      // Size: our multiplier maps to mpv's sub-scale (1.0 = default).
      await platform.setProperty('sub-scale', '${s.sizeMultiplier}');
      // mpv uses #AARRGGBB hex colors (not ASS &HBBGGRR).
      String colorToHex(int argb) {
        final r = ((argb >> 16) & 0xFF).toRadixString(16).padLeft(2, '0');
        final g = ((argb >> 8) & 0xFF).toRadixString(16).padLeft(2, '0');
        final b = (argb & 0xFF).toRadixString(16).padLeft(2, '0');
        final a = ((argb >> 24) & 0xFF).toRadixString(16).padLeft(2, '0');
        return '#$a$r$g$b';
      }
      // Subtitle text color (text opacity is folded into the alpha).
      await platform.setProperty(
          'sub-color', colorToHex(s.effectiveTextColor));
      // Background box behind subtitles.
      if (s.hasBackground) {
        await platform.setProperty(
            'sub-back-color', colorToHex(s.effectiveBackgroundColor));
      } else {
        await platform.setProperty('sub-back-color', '#00000000');
      }
      // Font family. mpv resolves these names through its font provider and
      // falls back to its default when a family is missing. A custom font
      // FILE wins (its own name-table family, found via sub-fonts-dir), then
      // a Google family, then the built-in choice.
      final mpvFont = customFont != null
          ? (s.customFontName ?? 'sans-serif')
          : s.googleFont ?? switch (s.font) {
        SubtitleFont.serif => 'serif',
        SubtitleFont.monospace => 'monospace',
        SubtitleFont.system ||
        SubtitleFont.sansSerif ||
        SubtitleFont.casual ||
        SubtitleFont.cursive =>
          'sans-serif',
      };
      await platform.setProperty('sub-font', mpvFont);
      // Edge treatment. mpv has no bevel, so raised/depressed become a
      // one-pixel offset shadow in the matching direction.
      switch (s.edge) {
        case SubtitleEdge.none:
          await platform.setProperty('sub-outline-size', '0');
          await platform.setProperty('sub-shadow-offset', '0');
        case SubtitleEdge.outline:
          await platform.setProperty('sub-outline-size', '1.15');
          await platform.setProperty('sub-shadow-offset', '0');
        case SubtitleEdge.dropShadow:
          await platform.setProperty('sub-outline-size', '0');
          await platform.setProperty('sub-shadow-offset', '2');
        case SubtitleEdge.raised:
          await platform.setProperty('sub-outline-size', '0');
          await platform.setProperty('sub-shadow-offset', '-1');
        case SubtitleEdge.depressed:
          await platform.setProperty('sub-outline-size', '0');
          await platform.setProperty('sub-shadow-offset', '1');
      }
      await platform.setProperty('sub-outline-color', '#80000000');
      await platform.setProperty('sub-shadow-color', '#80000000');
      // Delay: positive = subtitle appears later.
      await platform.setProperty('sub-delay', '${s.delayMs / 1000.0}');
      // Vertical position: our 0-255 maps to mpv's sub-pos (0=top, 100=default bottom, 150=below screen).
      // Map linearly: 0→100 (bottom), 127→50 (center), 255→0 (top).
      final mpvPos = (100 - (s.verticalPosition / 255.0 * 100)).round().clamp(0, 150);
      await platform.setProperty('sub-pos', '$mpvPos');
      debugPrint('mpv: subtitle style applied (scale=${s.sizeMultiplier}, '
          'font=${s.font.wire}, edge=${s.edge.wire}, pos=$mpvPos, '
          'delay=${s.delayMs}ms)');
    } catch (e) {
      debugPrint('mpv: subtitle style apply failed: $e');
    }
  }

  /// Whether this libmpv actually has `vo=gpu-next` (libplacebo / issue #21).
  ///
  /// Prefer `libplacebo-version` - present iff libplacebo is linked (our
  /// Phase 3 build). `vo-list` is not a stable string property on every mpv
  /// build (returns empty on both stock and custom). Set+get on `vo` is
  /// invalid (mpv accepts any string even when the VO is missing).
  Future<bool> _mpvGpuNextAvailable(Player player) async {
    if (_mpvGpuNext != null) return _mpvGpuNext!;
    final platform = player.platform;
    if (platform is! NativePlayer || _inTests) return false;
    try {
      final pl = await platform.getProperty('libplacebo-version');
      if (pl.isNotEmpty && pl != '0' && !pl.startsWith('-')) {
        _mpvGpuNext = true;
        debugPrint('mpv: gpu-next/libplacebo available ($pl)');
        return true;
      }
      // Fallback: some builds expose vo-list as a JSON array string.
      final raw = await platform.getProperty('vo-list');
      final has = raw.contains('gpu-next');
      _mpvGpuNext = has;
      if (!has) {
        debugPrint(
          'mpv: no gpu-next (libplacebo-version="${pl.isEmpty ? "<empty>" : pl}" '
          'vo-list=${raw.isEmpty ? "<empty>" : raw})',
        );
      }
      return has;
    } catch (_) {
      return false;
    }
  }

  /// Applies the user's HDR presentation mode ([ToneMapMode]) to a live mpv.
  ///
  /// The property set is **complete**: every mode writes every property it
  /// owns (see `mpvHdrProperties`), because mpv keeps the previous value of
  /// anything it is not told about. Without that, switching from "SDR
  /// tone-map" to "Native HDR/DV" left `target-prim=bt.709` and
  /// `target-trc=bt.1886` in place, so the picture stayed tone-mapped and SDR
  /// while the UI claimed a native passthrough.
  ///
  /// SDR: `vo=gpu-next` + libplacebo spline/bt.709/bt.1886 (needs a custom
  /// libmpv with libplacebo - stock falls back to `gpu` + bt.2390 handled
  /// by the caller). Native: `target-colorspace-hint` so the surface can
  /// pass PQ/BT.2020 toward the display (also requires gpu-next). Linear:
  /// mpv-native inverse tone mapping, no shaders.
  Future<void> _applyMpvToneMap(
    Player player, {
    bool ignoreAnime4k = false,
  }) async {
    final platform = player.platform;
    if (platform is! NativePlayer || _inTests) return;
    var mode = _toneMapMode;
    if (mounted && _mpvHdrModeNotice != null) {
      setState(() => _mpvHdrModeNotice = null);
    }

    // Anime4K owns the legacy GL path (vo=gpu); hdr-toys needs vo=gpu-next.
    // The two shader chains cannot be alive at the same time, so when
    // Anime4K is on it owns `glsl-shaders` and the HDR chain is cleared.
    if (!ignoreAnime4k && _mpvAnime4kEnabled && _mpvAnime4kEligible) {
      await _clearMpvGlslShaders(platform);
      try {
        await platform.setProperty('vo', 'gpu');
        await platform.setProperty('gpu-api', 'opengl');
        await platform.setProperty('profile', 'gpu-hq');
      } catch (e) {
        debugPrint('mpv: Anime4K presentation setup failed: $e');
      }
      return;
    }

    final hasGpuNext = await _mpvGpuNextAvailable(player);
    if (!hasGpuNext) {
      await _clearMpvGlslShaders(platform);
      await platform.setProperty('vo', 'gpu');
      debugPrint('mpv: stock libmpv - vo=gpu, tone-map mode ignored until Phase 3');
      if (mode.usesHdrToysShaders) {
        // The hdr-toys profiles are libplacebo user shaders: the stock
        // libmpv build cannot run them. Fall back to the SDR tone-map for
        // this session and say so instead of silently doing nothing.
        mode = ToneMapMode.sdr;
        _setMpvHdrModeNotice(
          '${_toneMapMode.label} needs the MPV build with libplacebo '
          '(gpu-next) - using SDR tone-map instead.',
        );
      }
    } else {
      // Clear the chain BEFORE the video output is switched: the legacy GL
      // renderer cannot compile the libplacebo-syntax hdr-toys shaders (and
      // the other way round for Anime4K), and a shader that fails to
      // compile means a black picture for a frame.
      await _clearMpvGlslShaders(platform);
      await platform.setProperty('vo', 'gpu-next');
      if (mode.usesHdrToysShaders) {
        final applied = await _applyMpvHdrToysShaders(platform, mode);
        if (!applied) {
          mode = ToneMapMode.sdr;
          _setMpvHdrModeNotice(
            'Could not load the ${_toneMapMode.label} shaders - '
            'using SDR tone-map instead.',
          );
        }
      }
    }

    final properties = mpvHdrProperties(mode);
    for (final entry in properties.entries) {
      try {
        await platform.setProperty(entry.key, entry.value);
      } catch (e) {
        debugPrint('mpv: ${entry.key}=${entry.value} unavailable: $e');
      }
    }
    debugPrint(
      'mpv: HDR mode applied (${mode.value}) '
      '${properties.entries.map((e) => '${e.key}=${e.value}').join(' ')}',
    );
  }

  /// Switches the MPV HDR presentation mode at runtime.
  ///
  /// Shared by the overflow sheet and the picture panel so both paths behave
  /// identically: the mode is persisted, then applied to the live player.
  ///
  /// Anime4K and the hdr-toys profiles cannot coexist - there is ONE
  /// `glsl-shaders` list and the two chains use different shader dialects
  /// (legacy GLSL on `vo=gpu` vs libplacebo syntax on `vo=gpu-next`). Picking
  /// an hdr-toys profile therefore turns Anime4K off first; turning Anime4K
  /// off re-applies the tone-map mode, which installs the new chain.
  Future<void> _setMpvToneMapMode(ToneMapMode mode) async {
    if (mode == _toneMapMode) return;
    if (mounted) setState(() => _toneMapMode = mode);
    await ToneMapStore.save(mode);
    if (mode.usesHdrToysShaders && _mpvAnime4kEnabled) {
      await _setMpvAnime4kEnabled(false);
      return;
    }
    final player = _mpvPlayer;
    if (player != null) {
      await _applyMpvToneMap(player);
    }
  }

  /// The device got warmer (or cooler): apply the thermal policy.
  void _onThermalChanged() {
    if (!mounted || !_mpvActive) return;
    final tier = ThermalMonitor.instance.tier;
    final headroom = ThermalMonitor.instance.headroom;
    debugPrint(
      'mpv: thermal tier=${tier.name} headroom=${headroom.toStringAsFixed(2)}',
    );
    unawaited(_applyThermalPolicy(tier, headroom));
  }

  /// Lowers the GPU-heavy picture features to what the temperature allows.
  ///
  /// It never raises them again: a phone that heats up and cools down would
  /// otherwise flap between presets every ten seconds, and the picture would
  /// keep changing under the viewer. The user's own choice stays the ceiling.
  Future<void> _applyThermalPolicy(ThermalTier tier, double headroom) async {
    final limit = thermalLimitFor(tier);
    if (mounted) {
      setState(() {
        _thermalTier = tier;
        _thermalHeadroom = headroom;
      });
    }
    if (_mpvInterpolation.targetFps > limit.maxInterpolationFps) {
      await _setMpvInterpolationConfig(
        targetFps: limit.maxInterpolationFps,
      );
    }
    if (_mpvAnime4kEnabled) {
      if (!limit.allowAnime4k) {
        debugPrint('mpv: thermal critical - Anime4K off');
        await _setMpvAnime4kEnabled(false);
      } else {
        final stepped = anime4kModeForTier(tier, _mpvAnime4kMode);
        if (stepped != null) {
          debugPrint('mpv: thermal ${tier.name} - Anime4K ${_mpvAnime4kMode.name} -> ${stepped.name}');
          await _setMpvAnime4kMode(stepped);
        }
      }
    }
  }

  /// Applies a frame-interpolation change (target rate and/or filter) live.
  Future<void> _setMpvInterpolationConfig({
    int? targetFps,
    MpvInterpolationFilter? filter,
  }) async {
    final next = _mpvInterpolation.copyWith(
      targetFps: targetFps,
      filter: filter,
    );
    if (next == _mpvInterpolation) return;
    if (mounted) setState(() => _mpvInterpolation = next);
    await MpvInterpolationStore.save(next);
    final player = _mpvPlayer;
    if (player != null) {
      await _applyMpvInterpolation(player);
    }
  }

  /// Clears mpv's user-shader list.
  Future<void> _clearMpvGlslShaders(NativePlayer platform) async {
    try {
      await platform.command([
        'change-list',
        'glsl-shaders',
        'clr',
        '',
      ]);
    } catch (e) {
      debugPrint('mpv: clearing glsl-shaders failed: $e');
    }
  }

  /// Installs the hdr-toys shader chain for [mode].
  ///
  /// The chain is cleared first and the new list is read back: a shader that
  /// fails to compile leaves the picture black, and the read-back is what
  /// turns that into an error message instead of a silent black screen.
  Future<bool> _applyMpvHdrToysShaders(
    NativePlayer platform,
    ToneMapMode mode,
  ) async {
    final profile = switch (mode) {
      ToneMapMode.pq => HdrToysProfile.pq,
      ToneMapMode.hlg => HdrToysProfile.hlg,
      ToneMapMode.bt2020 => HdrToysProfile.bt2020,
      _ => null,
    };
    if (profile == null) return false;
    try {
      final paths = await HdrToysShaderStore.pathsFor(profile);
      final shaderList = paths.join(':');
      await _clearMpvGlslShaders(platform);
      await platform.command([
        'change-list',
        'glsl-shaders',
        'set',
        shaderList,
      ]);
      var applied = await platform.getProperty('glsl-shaders');
      if (!applied.contains(paths.last)) {
        await platform.setProperty('glsl-shaders', shaderList);
        applied = await platform.getProperty('glsl-shaders');
      }
      if (!applied.contains(paths.last)) {
        debugPrint('mpv: hdr-toys shader list was rejected');
        return false;
      }
      debugPrint(
        'mpv: hdr-toys applied profile=${profile.value} shader=${paths.last}',
      );
      return true;
    } catch (e) {
      debugPrint('mpv: hdr-toys shader setup failed: $e');
      return false;
    }
  }

  /// A one-line explanation of why the requested HDR mode could not be used.
  void _setMpvHdrModeNotice(String message) {
    debugPrint('mpv: HDR mode notice - $message');
    if (!mounted) return;
    setState(() => _mpvHdrModeNotice = message);
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 5),
      ),
    );
  }

  /// Applies the user's frame-interpolation choice to libmpv (issue #53).
  ///
  /// mpv generates the frames that are missing between the source's own
  /// frames, so 24 fps anime can be shown as 48 fps. Media3 cannot do this:
  /// it hands decoded frames straight to the SurfaceView, so there is no
  /// renderer in which an extra frame could be produced.
  ///
  /// The options are not obvious, and each one silently does nothing on its
  /// own:
  ///
  ///  * `--interpolation` is ignored unless `--video-sync` is a `display-*`
  ///    mode, so the sync mode is switched as well.
  ///  * The frame rate interpolated *to* is the display frame rate, so the
  ///    target goes in through `--display-fps-override` (renamed from
  ///    `--display-fps`, which is a read-only property in the newer builds).
  ///  * `--interpolation-threshold` (default 0.01) switches interpolation off
  ///    when the two rates are within 1% of each other - a 47.94 fps source on
  ///    a 48 fps target would then do nothing at all. -1 disables that logic.
  Future<void> _applyMpvInterpolation(Player player) async {
    final platform = player.platform;
    if (platform is! NativePlayer || _inTests) return;
    for (final option in mpvInterpolationOptions(_mpvInterpolation)) {
      try {
        await platform.setProperty(option.name, option.value);
      } catch (e) {
        debugPrint('mpv: ${option.name}=${option.value} unavailable: $e');
      }
    }
    if (!_mpvInterpolation.enabled) {
      await _setMpvDisplayFps(platform, 0);
      debugPrint('mpv: frame interpolation off');
      unawaited(_logMpvFpsEvidence(platform));
      return;
    }
    final fpsApplied = await _setMpvDisplayFps(
      platform,
      _mpvInterpolation.targetFps,
    );
    debugPrint('mpv: frame interpolation on (target '
        '${_mpvInterpolation.targetFps}fps, '
        'tscale=${_mpvInterpolation.filter.mpvName}, '
        'display-fps ${fpsApplied ? 'set' : 'NOT APPLIED'})');
    unawaited(_logMpvFpsEvidence(platform));
  }

  /// Logs the frame rates mpv believes it is running at, so the interpolation
  /// can be confirmed from a device log instead of by eye.
  ///
  /// `display-fps` is the rate the panel reports, `estimated-display-fps` the
  /// rate mpv's display-sync actually settles on - and the latter only exists
  /// once a display-sync mode is running, hence the delay. The option
  /// properties are read back too: mpv accepts an option silently and can
  /// still refuse to act on it, so "what mpv thinks it was told" is the only
  /// honest answer.
  Future<void> _logMpvFpsEvidence(NativePlayer platform) async {
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    for (final name in const [
      'interpolation',
      'video-sync',
      'tscale',
      'display-fps',
      'estimated-display-fps',
    ]) {
      try {
        final raw = await platform.getProperty(name);
        debugPrint('mpv: $name = $raw');
      } catch (e) {
        debugPrint('mpv: $name unavailable: $e');
      }
    }
  }

  /// Sets the frame rate mpv treats as the display's, for the
  /// `--video-sync=display-*` modes.
  ///
  /// mpv keeps the option value and the detected refresh rate apart: the
  /// detected one is the read-only `display-fps` property and the option
  /// value lives in `override-display-fps` - so a silent "set" on the wrong
  /// name would be a lie. Every candidate is read back, and only counts when
  /// mpv reports the frame rate that was asked for.
  Future<bool> _setMpvDisplayFps(NativePlayer platform, int fps) async {
    for (final name in mpvDisplayFpsOptionNames) {
      try {
        await platform.setProperty(name, '$fps');
        final raw = await platform.getProperty(name);
        final parsed = double.tryParse(raw.trim());
        if (parsed != null && (parsed - fps).abs() < 0.01) {
          debugPrint('mpv: display-fps override set via $name (raw="$raw")');
          return true;
        }
        debugPrint('mpv: display-fps override via $name did not stick '
            '(raw="$raw")');
      } catch (e) {
        debugPrint('mpv: display-fps override via $name failed: $e');
      }
    }
    return false;
  }

  bool get _mpvAnime4kEligible {
    if (!Platform.isAndroid || !_mpvReady || _inPip) return false;
    final params = _mpvVideoParams;
    if (params == null || _effectiveHdr != HdrFormat.sdr) return false;
    if (!isAnime4kSupportedResolution(width: params.w, height: params.h)) {
      return false;
    }
    return isAnime4kSdrVideo(
      colorMatrix: params.colormatrix,
      gamma: params.gamma,
      sigPeak: params.sigPeak,
    );
  }

  /// Why Anime4K cannot run on the current video (empty = it can).
  String get _mpvAnime4kBlockReason {
    final params = _mpvVideoParams;
    if (params == null) return '';
    if (_effectiveHdr != HdrFormat.sdr ||
        _mpvParamsAreHdr(params)) {
      return 'SDR video only';
    }
    if (!isAnime4kSupportedResolution(width: params.w, height: params.h)) {
      return '4K/8K source - too heavy for a shader chain';
    }
    return '';
  }

  String get _mpvAnime4kStatus {
    if (_mpvAnime4kApplying) return 'Preparing...';
    if (_mpvAnime4kError != null) return _mpvAnime4kError!;
    if (_mpvAnime4kEnabled) {
      return '${_mpvAnime4kMode.label} · ${_mpvAnime4kMode.description}';
    }
    if (_mpvVideoParams == null) return 'Waiting for video info';
    final blocked = _mpvAnime4kBlockReason;
    if (blocked.isNotEmpty) return blocked;
    return 'Enable to choose a preset';
  }

  bool _mpvParamsAreHdr(VideoParams params) {
    return !isAnime4kSdrVideo(
      colorMatrix: params.colormatrix,
      gamma: params.gamma,
      sigPeak: params.sigPeak,
    );
  }

  Future<void> _setMpvAnime4kMode(Anime4kMode mode) async {
    if (_inTests || !_mpvReady || mode == _mpvAnime4kMode) return;
    if (mounted) {
      setState(() {
        _mpvAnime4kMode = mode;
        if (_mpvAnime4kEnabled) _mpvAnime4kApplied = false;
      });
    }
    if (_mpvAnime4kEnabled) {
      await _setMpvAnime4kEnabled(true);
    }
  }

  Future<void> _setMpvAnime4kEnabled(bool enabled) async {
    if (_inTests || !_mpvReady) return;
    if (_inPip && enabled) return;
    if (enabled && !_mpvAnime4kEligible) {
      if (_mpvAnime4kEnabled) {
        await _setMpvAnime4kEnabled(false);
        return;
      }
      if (mounted) {
        setState(() {
          _mpvAnime4kError = _mpvVideoParams == null
              ? 'Waiting for video info'
              : (_mpvAnime4kBlockReason.isNotEmpty
                    ? _mpvAnime4kBlockReason
                    : 'Available for SDR video only');
        });
      }
      return;
    }
    final player = _mpvPlayer;
    if (player == null) return;
    if (mounted) {
      setState(() {
        _mpvAnime4kApplying = true;
        _mpvAnime4kError = null;
      });
    }
    final requestedMode = _mpvAnime4kMode;
    final previous = _mpvAnime4kApplyChain ?? Future<void>.value();
    final next = previous.then<void>(
      (_) => _applyMpvAnime4kProperties(
        player,
        enabled: enabled,
        mode: requestedMode,
      ),
    );
    _mpvAnime4kApplyChain = next.catchError((_) {});
    try {
      await next;
      if (!mounted) return;
      setState(() {
        _mpvAnime4kEnabled = enabled;
        _mpvAnime4kApplied = enabled;
        _mpvAnime4kError = null;
      });
    } catch (_) {
      try {
        await _applyMpvAnime4kProperties(player, enabled: false);
      } catch (_) {}
      if (mounted) {
        setState(() {
          _mpvAnime4kEnabled = false;
      _mpvAnime4kApplied = false;
      _mpvSecondarySubId = null;
      _mpvDeband = false;
      _mpvDither = false;
          _mpvAnime4kError = 'Could not load Anime4K shaders';
        });
      }
    } finally {
      if (mounted) setState(() => _mpvAnime4kApplying = false);
    }
  }

  Future<void> _applyMpvAnime4kProperties(
    Player player, {
    required bool enabled,
    Anime4kMode? mode,
    bool manageHwdec = true,
  }) async {
    if (_inTests) return;
    final attach = _mpvAttachChain;
    if (attach != null) await attach;
    if (!identical(_mpvPlayer, player)) return;
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    await player.handle;
    if (enabled) {
      if (!_mpvAnime4kEligible) throw StateError('Anime4K requires SDR video');
      final selectedMode = mode ?? _mpvAnime4kMode;
      final paths = await Anime4kShaderStore.pathsFor(selectedMode);
      final shaderList = paths.join(':');
      if (manageHwdec && _mpvHwdecMode == 'mediacodec') {
        await platform.setProperty('hwdec', 'mediacodec-copy');
        _mpvAnime4kHwdecCopy = true;
      }
      // Clear the chain BEFORE switching the video output: the legacy GL
      // renderer cannot compile the libplacebo-syntax hdr-toys shaders, and
      // a shader that fails to compile means a black picture.
      await _clearMpvGlslShaders(platform);
      await platform.setProperty('vo', 'gpu');
      await platform.setProperty('gpu-api', 'opengl');
      await platform.setProperty('profile', 'gpu-hq');
      await platform.command([
        'change-list',
        'glsl-shaders',
        'set',
        shaderList,
      ]);
      var applied = await platform.getProperty('glsl-shaders');
      if (!applied.contains(paths.last)) {
        await platform.setProperty('glsl-shaders', shaderList);
        applied = await platform.getProperty('glsl-shaders');
      }
      if (!applied.contains(paths.last)) {
        throw StateError('Anime4K shader list was rejected');
      }
      debugPrint(
        'mpv: Anime4K applied mode=${selectedMode.name} '
        'shader=${paths.last}',
      );
    } else {
      await _clearMpvGlslShaders(platform);
      try {
        await platform.setProperty('gpu-api', 'auto');
      } catch (_) {}
      if (manageHwdec && _mpvAnime4kHwdecCopy) {
        _mpvAnime4kHwdecCopy = false;
        await _applyMpvHwdec(player);
      }
      try {
        await platform.setProperty('profile', 'fast');
      } catch (_) {}
      try {
        await _applyMpvToneMap(player, ignoreAnime4k: true);
      } catch (_) {}
    }
  }

  Future<void> _clearMpvAnime4kForOpen(Player player) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    await _clearMpvGlslShaders(platform);
    try {
      await platform.setProperty('gpu-api', 'auto');
    } catch (_) {}
    try {
      await platform.setProperty('profile', 'fast');
    } catch (_) {}
    _mpvAnime4kHwdecCopy = false;
  }

  void _onMpvVideoParams(Player player, VideoParams params) {
    if (!mounted) return;
    if (params.w != null && params.h != null &&
        params.w! > 0 && params.h! > 0) {
      // A real video track exists - not audio-only. BUT an audio file's
      // embedded cover art arrives here as an attached-picture "video" track,
      // so only flip when the video track is real (not album art) and the
      // extension didn't seed audio-only (2026-11-29: switching audio to mpv
      // made m4a cover art flip the file to "video" and the vinyl/lyrics UI
      // disappeared - an attached-picture track is album art, not a video
      // track, so it is excluded the same way).
      if (!_audioSeeded && _mpvHasRealVideoTrack) _hasVideoTrack = true;
    }
    setState(() {
      _mpvVideoParams = params;
    });
    // Log the Anime4K decision, not just its result: "Anime4K did nothing" is
    // otherwise indistinguishable from "the shader list was rejected".
    debugPrint(
      'mpv: Anime4K ${_mpvAnime4kEligible ? 'eligible' : 'blocked'} '
      '($_mpvAnime4kBlockReason) ${params.w}x${params.h}',
    );
    if (_mpvParamsAreHdr(params) ||
        !isAnime4kSupportedResolution(width: params.w, height: params.h)) {
      if (_mpvAnime4kEnabled) unawaited(_setMpvAnime4kEnabled(false));
      return;
    }
    if (_mpvAnime4kEnabled &&
        _mpvAnime4kEligible &&
        !_mpvAnime4kApplied &&
        !_mpvAnime4kApplying) {
      unawaited(_setMpvAnime4kEnabled(true));
    }
  }

  void _openMpvPictureControls() {
    if (!_mpvReady || _inPip || _touchLocked) return;
    _showControls();
    _hideTimer?.cancel();
    if (mounted) setState(() => _mpvPictureControlsOpen = true);
  }

  void _closeMpvPictureControls() {
    if (!mounted || !_mpvPictureControlsOpen) return;
    setState(() => _mpvPictureControlsOpen = false);
    _restartHideTimer();
  }

  void _updateMpvPicture(String property, double value) {
    final normalized = normalizeMpvPictureAdjustment(value);
    if (property == 'brightness') {
      _mpvPictureBrightness = normalized;
    } else if (property == 'contrast') {
      _mpvPictureContrast = normalized;
    } else if (property == 'saturation') {
      _mpvPictureSaturation = normalized;
    } else if (property == 'gamma') {
      _mpvPictureGamma = normalized;
    }
    if (mounted) setState(() {});
    final player = _mpvPlayer;
    if (player != null) {
      unawaited(_applyMpvPictureProperty(player, property, normalized));
    }
  }

  Future<void> _resetMpvPictureControls() async {
    _mpvPictureBrightness = 0;
    _mpvPictureContrast = 0;
    _mpvPictureSaturation = 0;
    _mpvPictureGamma = 0;
    _mpvDeband = false;
    _mpvDither = false;
    if (mounted) setState(() {});
    await _applyMpvPictureAdjustments();
    final player = _mpvPlayer;
    if (player != null) await _applyMpvVideoToggles(player);
  }

  // ---- Media3 (native engine) picture controls + profiles ----

  void _openPicturePanel() {
    if (_inPip || _touchLocked) return;
    _showControls();
    _hideTimer?.cancel();
    if (mounted) setState(() => _picturePanelOpen = true);
  }

  void _closePicturePanel() {
    if (!mounted || !_picturePanelOpen) return;
    setState(() => _picturePanelOpen = false);
    _restartHideTimer();
  }

  void _updateExoPicture(String property, double value) {
    final normalized = normalizeMpvPictureAdjustment(value);
    switch (property) {
      case 'brightness':
        _exoPictureBrightness = normalized;
      case 'contrast':
        _exoPictureContrast = normalized;
      case 'saturation':
        _exoPictureSaturation = normalized;
    }
    if (mounted) setState(() {});
    unawaited(_pushExoPicture());
  }

  Future<void> _pushExoPicture() async {
    final exo = _exo;
    if (exo == null || !_media3PictureAvailable) return;
    try {
      await exo.setPictureAdjustments(
        brightness: _exoPictureBrightness,
        contrast: _exoPictureContrast,
        saturation: _exoPictureSaturation,
      );
    } catch (_) {}
  }

  Future<void> _resetExoPicture() async {
    _exoPictureBrightness = 0;
    _exoPictureContrast = 0;
    _exoPictureSaturation = 0;
    if (mounted) setState(() {});
    await _pushExoPicture();
  }

  /// Applies a saved profile: to MPV when that engine is active, else Media3
  /// (gamma is MPV-only; Media3 applies the other three).
  Future<void> _applyPictureProfile(PictureProfile p) async {
    if (_mpvActive) {
      _mpvPictureBrightness = p.brightness;
      _mpvPictureContrast = p.contrast;
      _mpvPictureSaturation = p.saturation;
      _mpvPictureGamma = p.gamma;
      if (mounted) setState(() {});
      await _applyMpvPictureAdjustments();
    } else {
      _exoPictureBrightness = p.brightness;
      _exoPictureContrast = p.contrast;
      _exoPictureSaturation = p.saturation;
      if (mounted) setState(() {});
      await _pushExoPicture();
    }
  }

  Future<void> _saveCurrentPictureProfile() async {
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final controller = TextEditingController();
        return AlertDialog(
          title: Text(AppLocalizations.of(ctx).playerProfileSave),
          content: TvTextField(
            controller: controller,
            autofocus: true,
            decoration: InputDecoration(
              labelText: AppLocalizations.of(ctx).playerProfileName,
              hintText: AppLocalizations.of(ctx).playerProfileNameHint,
            ),
            onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(AppLocalizations.of(ctx).commonCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
              child: Text(AppLocalizations.of(ctx).commonSave),
            ),
          ],
        );
      },
    );
    if (name == null || name.isEmpty || !mounted) return;
    final profile = PictureProfile(
      name: name,
      brightness:
          _mpvActive ? _mpvPictureBrightness : _exoPictureBrightness,
      contrast: _mpvActive ? _mpvPictureContrast : _exoPictureContrast,
      saturation: _mpvActive ? _mpvPictureSaturation : _exoPictureSaturation,
      gamma: _mpvActive ? _mpvPictureGamma : 0,
    );
    final ok = await PictureProfileStore.instance.save(profile);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? AppLocalizations.of(context).playerProfileSaved(name)
              : AppLocalizations.of(context).playerProfileSaveFailed,
        ),
      ),
    );
  }

  /// Deband / dither toggles from the MPV picture panel (session-only).
  Future<void> _applyMpvVideoToggles(Player player) async {
    final platform = player.platform;
    if (platform is! NativePlayer || _inTests) return;
    try {
      await player.handle;
      await platform.setProperty('deband', _mpvDeband ? 'yes' : 'no');
      await platform.setProperty('dither', _mpvDither ? 'ordered' : 'no');
    } catch (e) {
      debugPrint('mpv: video toggles unavailable: $e');
    }
  }

  void _updateMpvVideoToggle(String property, bool value) {
    if (property == 'deband') {
      _mpvDeband = value;
    } else if (property == 'dither') {
      _mpvDither = value;
    }
    if (mounted) setState(() {});
    final player = _mpvPlayer;
    if (player != null) unawaited(_applyMpvVideoToggles(player));
  }

  /// Applies the user's custom mpv.conf (Settings → Player → Custom MPV
  /// config) on top of our hardened defaults. Options-only: libmpv reads
  /// scripts/profiles at init, which media_kit does not expose, so those keys
  /// are reported as skipped by the parser.
  Future<void> _applyMpvUserConfig(Player player) async {
    final platform = player.platform;
    if (platform is! NativePlayer || _inTests) return;
    try {
      final cfg = await MpvUserConfigStore.load();
      final uri = cfg.uri;
      if (uri == null || uri.isEmpty) return;
      final text = await FileBrowserService.instance.readTextFile(uri);
      if (text == null || text.trim().isEmpty) {
        debugPrint('mpv: user config "${cfg.name}" unreadable/empty, skipped');
        return;
      }
      await player.handle;
      final parsed = parseMpvConf(text);
      for (final w in parsed.warnings) {
        debugPrint('mpv: user config: $w');
      }
      for (final opt in parsed.options) {
        try {
          await platform.setProperty(opt.name, opt.value);
        } catch (e) {
          debugPrint('mpv: user config option ${opt.name} failed: $e');
        }
      }
      debugPrint(
        'mpv: user config "${cfg.name}" applied (${parsed.options.length} options)',
      );
    } catch (e) {
      debugPrint('mpv: user config apply failed: $e');
    }
  }

  /// Selects the secondary (top-edge) subtitle track on MPV, or clears it.
  Future<void> _setMpvSecondarySub(String? trackId) async {
    _mpvSecondarySubId = trackId;
    final player = _mpvPlayer;
    final platform = player?.platform;
    if (player == null || platform is! NativePlayer || _inTests) {
      if (mounted) setState(() {});
      return;
    }
    try {
      await player.handle;
      await platform.setProperty('secondary-sid', trackId ?? 'no');
      debugPrint('mpv: secondary subtitle = ${trackId ?? 'no'}');
    } catch (e) {
      debugPrint('mpv: secondary subtitle failed: $e');
    }
    if (mounted) setState(() {});
  }

  Future<void> _applyMpvPictureAdjustments({
    Player? player,
    bool waitForAttach = true,
  }) async {
    final target = player ?? _mpvPlayer;
    if (target == null) return;
    final values = <String, double>{
      'brightness': _mpvPictureBrightness,
      'contrast': _mpvPictureContrast,
      'saturation': _mpvPictureSaturation,
      'gamma': _mpvPictureGamma,
    };
    for (final entry in values.entries) {
      await _applyMpvPictureProperty(
        target,
        entry.key,
        entry.value,
        waitForAttach: waitForAttach,
      );
    }
  }

  Future<void> _applyMpvPictureProperty(
    Player player,
    String property,
    double value, {
    bool waitForAttach = true,
  }) {
    final previous = _mpvPictureApplyChain ?? Future<void>.value();
    final next = previous.then<void>((_) async {
      if (waitForAttach) {
        final attach = _mpvAttachChain;
        if (attach != null) await attach;
      }
      if (_inTests || _mpvFailed || !identical(_mpvPlayer, player)) return;
      try {
        await player.handle;
        final platform = player.platform;
        if (platform is! NativePlayer) return;
        await platform.setProperty(property, value.round().toString());
      } catch (e) {
        debugPrint('mpv: picture property $property failed: $e');
      }
    });
    _mpvPictureApplyChain = next.catchError((_) {});
    return next;
  }

  /// Maps the user's [DecoderMode] onto libmpv's `hwdec` property.
  ///
  /// Hardware-first via direct **`mediacodec`** (zero-copy into the
  /// SurfaceView - the direct-render path). `mediacodec-copy` round-trips
  /// through CPU + vo/gpu and can leave black frames on this dual-surface
  /// Flutter window; software (`no`) is the explicit override / mid-stream
  /// codec-death retry. The ⋮ sheet lets the user force hardware or software.
  Future<void> _applyMpvHwdec(Player player) async {
    final platform = player.platform;
    if (platform is! NativePlayer || _inTests) return;
    // Containers whose muxing/codec patterns routinely stall or fail under
    // MediaCodec hwdec - transport streams, legacy formats, and MPEG-PS.
    // Force software decode for these so mpv uses its bundled FFmpeg decoder
    // instead of the device hardware, which may hang on the first frame
    // (audio + video stuck, position frozen at 0:00).
    final ext = _current.path?.split('.').last.toLowerCase() ??
        _current.uri?.split('.').last.toLowerCase() ??
        '';
    final swOnly = const {
      'm2ts', 'ts', 'm2t', 'm2p', 'vob', 'mpg', 'mpeg',
      'wmv', 'rmvb', 'flv', 'ogv', 'dat',
    }.contains(ext);
    // A previous mid-stream hardware failure on THIS file forced software
    // decode (see [_maybeMpvSoftwareRetry]) - keep it software so we don't
    // re-trigger the same codec death on the reload.
    final swForced = _mpvSwRetriedKey == _resumeKey;
    final value = swForced
        ? 'no'
        : switch (_decoderMode) {
            // Direct mediacodec (zero-copy): decoder writes YUV straight into
            // our SurfaceView - the same direct-render path
            // ("mediacodec,mediacodec-copy"). Preferred over -copy for a real
            // hole-punch Surface (REX: "mediacodec-copy omitted - often causes
            // Surface-related crashes"; copy round-trips through vo/gpu and
            // can leave black frames). The old VO-init race is gone: attach
            // fully sets force-window+vo=gpu BEFORE hwdec is applied.
            DecoderMode.hw => 'mediacodec',
            DecoderMode.sw => 'no',
            // Auto: direct mediacodec on a live surface (attach order above);
            // fall back to copy only for sw-only containers' edge cases -
            // those use software anyway. mediacodec-copy kept as explicit
            // hw choice only via decoder override if ever needed.
            _ => swOnly ? 'no' : 'mediacodec',
          };
    try {
      await platform.setProperty('hwdec', value);
      _mpvHwdecMode = value;
      debugPrint('mpv: hwdec = $value${swOnly ? ' (sw-only container: .$ext)' : ''}');
    } catch (e) {
      debugPrint('mpv: hwdec=$value unavailable: $e');
    }
  }

  /// Reloads [video] into the already-running mpv engine (play-next /
  /// repeat-all continuation after an ended mpv session).
  Future<void> _reloadMpv(VideoItem video, int startMs) async {
    final p = _mpvPlayer;
    if (p == null || _inTests) return;
    _mpvFailed = false;
    _mpvError = null;
    _liveSpatial = '';
    unawaited(SystemControls.instance.clearSpatialAudioStatus());
    _current = video;
    _markedWatched = false;
    _autoPlayFired = false;
    _abA = null;
    _abB = null;
    _completed = false;
    _position = Duration.zero;
    _duration = Duration.zero;
    _buffered = Duration.zero;
    _buffering = true;
    if (mounted) setState(() {});
    // Play-next / repeat-all: load this file's saved audio pick before open.
    if (widget.startFromBeginning) {
      await AudioTrackStore.clear(_resumeKey, engine: 'mpv');
      _pendingAudioTrackRestore = null;
    } else {
      _pendingAudioTrackRestore =
          await AudioTrackStore.load(_resumeKey, engine: 'mpv');
    }
    await _loadSeriesTrackPrefs(video);
    // MPV open/switch never runs _openCurrent, so refresh the episode-button
    // snapshot here too - otherwise the buttons keep this file's dim/enabled
    // state until the next Media3 open (review finding, 2026-12-25).
    _loadSiblingSnapshot();
    _mpvAudioDefaultApplied = false;
    _mpvAudioPinInFlight = false;
    await _mpvOpen(p, video, startMs);
  }

  /// The file/stream URL handed to libmpv: a non-path URI wins (http(s),
  /// file/content), otherwise the raw path.
  String _mpvSourceFor(VideoItem video) {
    final uri = video.uri;
    if (uri != null && uri.isNotEmpty && !uri.startsWith('/')) return uri;
    final path = video.path;
    if (path != null && path.isNotEmpty) return path;
    return uri ?? '';
  }

  Future<void> _mpvOpen(Player player, VideoItem video, int startMs) async {
    // A previous SMB-backed mpv session left a loopback bridge running - tear
    // it down before pointing mpv at the next source.
    await _stopMpvProxy();
    _mpvVideoParams = null;
    _mpvAnime4kApplied = false;
    await _clearMpvAnime4kForOpen(player);
    final src = _mpvSourceFor(video);
    debugPrint('mpv: opening source: $src, startMs=$startMs');
    if (src.isEmpty) {
      _markMpvFailed('No playable source for this video.');
      return;
    }
    var playable = src;
    // In-app SMB streams are served natively over jcifs-ng and mpv can't read
    // `smb://` directly - Android serves the same file over a loopback HTTP
    // bridge (byte-range aware) that mpv's HTTP layer reads normally.
    if (src.toLowerCase().startsWith('smb://')) {
      try {
        playable = await _smbLoopbackUrl(src);
      } catch (e) {
        _markMpvFailed('Could not stream this SMB file through the fallback '
            'player: ${e.toString().replaceFirst('PlatformException', '')}');
        return;
      }
      if (!mounted) return;
    }
    // Remote http(s) sources: the direct URL opens first (https now verifies,
    // thanks to the CA bundle in _initMpvVideoOutput); when a CDN or a UA
    // check refuses it, the URL is served through the OkHttp-backed loopback
    // bridge (see [_maybeMpvHttpBridgeRetry]) - the same HTTP stack Media3
    // uses, which is what the origin accepts. The bridge for THIS source is
    // kept; a bridge left over from another file is torn down.
    var viaHttpBridge = false;
    if (_isHttpSource(src)) {
      final bridged = _mpvHttpBridgeUrl;
      if (bridged != null && bridged.isNotEmpty && _mpvHttpBridgeSource == src) {
        playable = bridged;
        viaHttpBridge = true;
        debugPrint('mpv: opening via the local media bridge: $bridged');
      } else {
        await _stopMpvHttpBridge();
      }
    } else {
      await _stopMpvHttpBridge();
    }
    // Detect transport-stream / MPEG-PS extensions BEFORE opening so we can
    // force the lavf demuxer. mpv's native TS demuxer can't handle Blu-ray
    // m2ts packets (192-byte with 4-byte timestamp prefix) - it gets stuck
    // scanning the same file offset repeatedly, never finding a sync point.
    final ext = video.path?.split('.').last.toLowerCase() ??
        video.uri?.split('.').last.toLowerCase() ??
        '';
    final useLavfDemuxer = const {
      'm2ts', 'ts', 'm2t', 'm2p', 'vob', 'mpg', 'mpeg',
    }.contains(ext);
    try {
      final platform = player.platform;
      if (platform is NativePlayer && !_inTests) {
        if (useLavfDemuxer) {
          await platform.setProperty('demuxer', 'lavf');
          debugPrint('mpv: demuxer = lavf (transport stream: .$ext)');
        }
      }
    } catch (e) {
      debugPrint('mpv: demuxer override unavailable: $e');
    }
    // Surface is bound by _startMpvFallback (first open) or already live on
    // reload. Apply hwdec AFTER the surface wait below so the decoder always
    // inits with a live ANativeWindow, and so the issue-7 software-retry
    // latch (_mpvSwRetriedKey → hwdec=no) and play-next mode changes actually
    // reach libmpv on _reloadMpv - _mpvOpen used to skip hwdec entirely
    // (`skipHwdec: true`), so a mid-stream codec death reloaded with the same
    // `mediacodec` setting and died again with "Could not open codec."
    try {
      final start = Duration(milliseconds: startMs);
      // Ensure surface is still valid - rotation can destroy it between
      // _startMpvFallback's attach and this open.
      final surface = _mpvSurface;
      if (surface == null) {
        _markMpvFailed('MPV surface lost before attach.');
        return;
      }
      if (!surface.isReady) {
        try {
          await surface.waitUntilReady(timeout: const Duration(seconds: 10));
          debugPrint('mpv: surface ready pre-open (${surface.width}x${surface.height})');
          await _attachMpvWid(surface.wid!, surface.width, surface.height);
        } catch (e) {
          debugPrint('mpv: surface not ready after 10s: $e (proceeding)');
        }
      }
      await _applyMpvHwdec(player);
      // The source's own HTTP headers (WebDAV Basic auth, a Jellyfin token, a
      // `Referer`) were dropped on this path, and ffmpeg's default
      // `User-Agent: Lavf/…` is refused by a lot of CDNs - both are sent
      // before the open so a direct open has the same odds as Media3's.
      if (!viaHttpBridge) {
        await _applyMpvHttpHeaders(player, video);
      }
      await player.open(
        Media(playable, start: startMs > 0 ? start : null),
        play: false,
      );
      // Re-attach if surface changed during open (activity recreate race).
      final postSurface = _mpvSurface;
      if (postSurface != null && postSurface.isReady) {
        await _attachMpvWid(postSurface.wid!, postSurface.width, postSurface.height);
      }
      // Audio/subs - hwdec already applied above; skip the duplicate.
      await _configureMpvAudio(player, skipHwdec: true);
      // Picture-panel video toggles, then the user's custom mpv.conf - applied
      // AFTER our hardening so user options win, except the protected keys
      // (vo/wid/force-window/…) which the parser already filters out.
      await _applyMpvVideoToggles(player);
      await _applyMpvUserConfig(player);
      // Apply the user's subtitle styling (size, color, background, outline,
      // vertical position) so settings carry over from Media3 to mpv.
      await _applyMpvSubtitleStyle(player);
      // Volume Boost / Night Mode on EVERY open, not only when the slider moves
      // - see _applyMpvVolume. Skipping this is what made MPV start quieter
      // than Media3 on a fresh file (issue #41).
      await _applyMpvVolume();
      // 4. Now play - the Surface is attached and the decoder pipeline is
      //    correctly configured for this file.
      await player.play();
    } catch (e) {
      _markMpvFailed('The MPV engine couldn\'t open this file: $e');
      return;
    }
    // mpv's own `sub-auto=exact` would discover sidecar files next to a local
    // video, but our sources are loopback HTTP URLs (SMB) and remote schemes,
    // so there is no directory to scan - the Media3 path's resolved external
    // subs have to be added explicitly. Mirrors Media3's
    // **external > embedded always** priority: the first `isDefault` track
    // gets selected, the rest are still reachable from the CC sheet.
    await _attachMpvExternalSubtitles(player);
    await _loadMpvChapters(player);
  }

  /// Reads mpv's own `chapter-list` into [_chapters].
  ///
  /// Without this, chapters were a Media3-only feature: the native parser
  /// ([MkvChapters]/[Mp4Chapters]) lives in the ExoPlayer platform view, so
  /// playing the SAME file with the MPV engine showed no seekbar markers and no
  /// chapter buttons - the feature appeared to be "local files only" because
  /// that happened to be how it was being tested.
  ///
  /// POLLING, not a single read: mpv only populates `chapter-list` once the file
  /// is demuxed, which is after `open()` returns - and on a network source
  /// (SMB's loopback proxy, WebDAV, Jellyfin) it is well after that. A
  /// one-shot read therefore always came back empty, which is why MPV showed
  /// nothing on local files either.
  ///
  /// mpv has no `chapter-list/count` (and `getProperty` cannot stringify a node
  /// array), so [_probeMpvChapters] walks indices until a read is empty or
  /// throws - the same shape as the DEFAULT-audio probe for `track-list/<n>`.
  Future<void> _loadMpvChapters(Player player) async {
    final platform = player.platform;
    if (platform is! NativePlayer || _inTests) return;
    final token = ++_mpvChapterProbeToken;
    final deadline = DateTime.now().add(const Duration(seconds: 12));
    var attempts = 0;
    while (DateTime.now().isBefore(deadline)) {
      if (!mounted || token != _mpvChapterProbeToken) return;
      attempts++;
      final found = await _probeMpvChapters(
        platform,
        attempts,
        AppLocalizations.of(context).playerChapterNShort,
      );
      if (found.length > 1) {
        debugPrint(
          'mpv: ${found.length} chapters after $attempts probe(s) - '
          '${found.map((c) => c.title).join(' / ')}',
        );
        if (mounted && token == _mpvChapterProbeToken) {
          setState(() => _chapters = found);
        }
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    debugPrint('mpv: no chapters for "${_current.title}" after $attempts probes');
  }

  /// One pass over `chapter-list/<n>/…`, returning what mpv has so far.
  Future<List<ExoChapter>> _probeMpvChapters(
    NativePlayer platform,
    int attempt,
    String Function(int n) chapterTitle,
  ) async {
    final found = <ExoChapter>[];
    try {
      for (var i = 0; i < 99; i++) {
        String title;
        String time;
        try {
          title = await platform.getProperty('chapter-list/$i/title');
          time = await platform.getProperty('chapter-list/$i/time');
        } catch (_) {
          break; // no such index - past the last chapter
        }
        final seconds = double.tryParse(time.trim());
        if (seconds == null || seconds < 0) {
          if (attempt == 1) {
            debugPrint('mpv: chapter-list/$i/time unreadable ("$time")');
          }
          break;
        }
        final clean = title.trim();
        found.add(
          ExoChapter(
            title: clean.isEmpty ? chapterTitle(i + 1) : clean,
            startMs: (seconds * 1000).round(),
          ),
        );
      }
    } catch (e) {
      debugPrint('mpv: chapter probe failed: $e');
    }
    return found;
  }

  /// Adds the video's resolved external subtitles to mpv via `sub-add`. Each
  /// `SubtitleTrack.uri` becomes a separate track on mpv's track-list, so
  /// the CC sheet shows the real filename + language instead of the generic
  /// `external` label. Done post-open so mpv's track stream reflects the new
  /// tracks before Dart tries to render the sheet.
  Future<void> _attachMpvExternalSubtitles(Player player) async {
    final subs = _current.externalSubtitles;
    if (subs.isEmpty) return;
    // Add non-defaults first so the default lands as the LAST `select` call -
    // `setSubtitleTrack` is what mpv actually exposes, and each call calls
    // `sub-add ... select`, so the last one wins. The non-defaults stay in
    // the track-list for the CC sheet to pick from.
    for (final s in subs) {
      if (s.isDefault) continue;
      unawaited(_addMpvSubtitle(player, s, select: false));
    }
    final def = subs.firstWhere(
      (s) => s.isDefault,
      orElse: () => subs.first,
    );
    await _addMpvSubtitle(player, def, select: true);
  }

  Future<void> _addMpvSubtitle(
    Player player,
    VideoExternalSub s, {
    required bool select,
  }) async {
    try {
      if (select) {
        await player.setSubtitleTrack(
          SubtitleTrack.uri(
            s.uri,
            title: s.label.isNotEmpty ? s.label : null,
            language: s.language.isNotEmpty ? s.language : null,
          ),
        );
        _mpvSubtitleOn = true;
      } else {
        // media_kit's `setSubtitleTrack` always calls `sub-add ... select`,
        // which would clobber the default we add below. The underlying
        // libmpv command adds the file without touching selection, so the
        // track still shows up in the CC sheet (mpv populates `track-list`
        // on every sub-add) and the default wins the active position.
        final platform = player.platform;
        if (platform is NativePlayer) {
          await platform.command(<String>[
            'sub-add',
            s.uri,
            s.label.isNotEmpty ? s.label : 'external',
            s.language.isNotEmpty ? s.language : 'auto',
          ]);
        }
      }
    } catch (e) {
      debugPrint('mpv: failed to add subtitle ${s.label}: $e');
    }
  }

  /// Resolves an `smb://<serverId>/<share>/<path>` source to a native loopback
  /// HTTP URL and records the token so [stopLoopback] can be called later.
  Future<String> _smbLoopbackUrl(String src) async {
    final u = Uri.parse(src);
    final serverId = u.host;
    final seg = u.pathSegments;
    if (serverId.isEmpty || seg.isEmpty) {
      throw Exception('Malformed SMB URI');
    }
    final share = seg.first;
    final path = seg.length > 1 ? seg.skip(1).join('/') : '';
    final url = await SmbClient.instance.startLoopback(serverId, share, path);
    if (url.isEmpty) throw Exception('No loopback URL returned');
    _mpvProxyToken = Uri.parse(url).pathSegments.firstOrNull;
    return url;
  }

  Future<void> _stopMpvProxy() async {
    final t = _mpvProxyToken;
    _mpvProxyToken = null;
    if (t != null && t.isNotEmpty && !_inTests) {
      try {
        await SmbClient.instance.stopLoopback(t);
      } catch (_) {}
    }
  }

  /// Tears down the http(s) loopback bridge (if any).
  ///
  /// Separate from [_stopMpvProxy] because the bridge is **kept** while the
  /// same source is re-opened through it (the retry path re-opens the file
  /// through the bridge it just started).
  Future<void> _stopMpvHttpBridge() async {
    final token = _mpvHttpProxyToken;
    _mpvHttpProxyToken = null;
    _mpvHttpBridgeUrl = null;
    _mpvHttpBridgeSource = null;
    if (token == null || token.isEmpty || _inTests) return;
    try {
      await HttpStreamProxyClient.instance.stop(token);
    } catch (_) {}
  }

  /// True for a remote http(s) source.
  static bool _isHttpSource(String src) {
    final s = src.toLowerCase();
    return s.startsWith('http://') || s.startsWith('https://');
  }

  /// Sends the source's HTTP headers (WebDAV Basic auth, a Jellyfin token, a
  /// `Referer`, …) to mpv, plus a browser-ish `User-Agent`.
  ///
  /// Two bugs are fixed here:
  ///  * `VideoItem.httpHeaders` was **dropped** on the mpv path, so every
  ///    authenticated URL (WebDAV, Jellyfin) could never play on this engine.
  ///  * ffmpeg's default `User-Agent: Lavf/…` is refused by a lot of CDNs, so
  ///    links Media3 opened were rejected by mpv.
  ///
  /// mpv has dedicated options for `user-agent` and `referrer`; the rest go
  /// through `http-header-fields` (a comma-separated list of "Name: value").
  /// The mapping itself lives in `lib/utils/mpv_http_headers.dart` so it can
  /// be unit-tested without a live mpv instance.
  Future<void> _applyMpvHttpHeaders(Player player, VideoItem video) async {
    if (_inTests) return;
    final src = _mpvSourceFor(video);
    if (!_isHttpSource(src)) return;
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    // Browser defaults (WebView UA + origin Referer) are filled in by
    // buildMpvHttpHeaderOptions via effectiveMpvHttpHeaders - see
    // lib/utils/mpv_http_headers.dart.
    final opts = buildMpvHttpHeaderOptions(
      video.httpHeaders,
      defaultUserAgent: _mpvDefaultUserAgent,
      sourceUrl: src,
    );
    try {
      await platform.setProperty('user-agent', opts.userAgent);
      if (opts.referrer != null) {
        await platform.setProperty('referrer', opts.referrer!);
      }
      if (opts.headerFields != null) {
        await platform.setProperty('http-header-fields', opts.headerFields!);
      }
      debugPrint(
          'mpv: http headers applied (user-agent set, ${opts.headerFields ?? ''})');
    } catch (e) {
      debugPrint('mpv: http headers unavailable: $e');
    }
  }

  /// Default UA for the mpv engine's http requests: the device's real WebView
  /// UA when available (CDNs accept the actual browser identity; ffmpeg's
  /// `Lavf/…` is blocklisted), else the hardcoded browser UA. Loaded once.
  String _mpvDefaultUserAgent = mpvBrowserUserAgent;

  Future<void> _loadMpvDefaultUserAgent() async {
    final ua = await browserUserAgent();
    if (ua != null && ua.isNotEmpty) {
      _mpvDefaultUserAgent = ua;
      debugPrint('mpv: default user-agent = browser UA (no WebView load)');
    }
  }

  /// Makes an mpv error message readable by swapping the loopback bridge URL
  /// back for the ORIGINAL remote URL.
  ///
  /// Without this the user sees "Failed to open http://127.0.0.1:54321/…"
  /// - a local address that means nothing to them and hides which link
  /// actually failed.
  String _mpvReadableError(String msg) {
    final bridged = _mpvHttpBridgeUrl;
    final original = _mpvHttpBridgeSource;
    if (bridged == null ||
        bridged.isEmpty ||
        original == null ||
        original.isEmpty ||
        !msg.contains(bridged)) {
      return msg;
    }
    return msg.replaceAll(bridged, original);
  }

  /// Retries an http(s) source through the local OkHttp-backed media bridge.
  ///
  /// The mpv engine's own HTTP stack (ffmpeg + mbedtls, `Lavf/…` UA) is
  /// refused by some CDNs while the Media3 engine's (OkHttp + Conscrypt) is
  /// accepted - the reported case was a Cloudflare-fronted tracker host with a
  /// client-bound token: "Failed to open https://…" on mpv, playing fine on
  /// Media3. When the direct open fails, the URL is served from a loopback
  /// bridge that fetches it with OkHttp - exactly the stack that already
  /// works - and the open is retried once per file.
  ///
  /// Returns true when a retry was armed (the caller must not surface the
  /// error); false when the error should surface as-is.
  bool _maybeMpvHttpBridgeRetry(String msg) {
    if (!Platform.isAndroid || _inTests) return false;
    if (_mpvPlayer == null) return false; // engine gone - surface the error
    final video = _current;
    final src = _mpvSourceFor(video);
    if (!_isHttpSource(src)) return false;
    if (_mpvHttpBridgeTriedKey == _resumeKey) return false; // already retried
    if (_mpvHttpBridgeUrl != null) return false; // the bridge is already in use
    _mpvHttpBridgeTriedKey = _resumeKey;
    final pos = _position.inMilliseconds;
    debugPrint(
        'mpv: direct open failed ($msg) - retrying via the local media bridge');
    unawaited(_startMpvHttpBridge(video, pos, msg));
    return true;
  }

  /// Starts the loopback bridge for [video]'s source and re-opens through it.
  Future<void> _startMpvHttpBridge(
      VideoItem video, int pos, String originalError) async {
    final bridged = await _ensureMpvHttpBridge(video);
    if (!mounted) return;
    if (bridged == null) {
      debugPrint('mpv: the local media bridge could not be started');
      _markMpvFailed('Fallback player error: $originalError');
      return;
    }
    debugPrint('mpv: retrying through the local media bridge: $bridged');
    await _reloadMpv(video, pos);
  }

  /// Starts (or reuses) the OkHttp-backed loopback bridge for [video] and
  /// answers its local URL, WITHOUT reloading the file - so [_mpvOpen] can
  /// open through it directly. Null when the bridge could not start.
  ///
  /// The bridge must send the SAME request the direct open would have:
  /// source headers plus the browser defaults (browser UA + origin
  /// Referer) - effectiveMpvHttpHeaders fills those in.
  Future<String?> _ensureMpvHttpBridge(VideoItem video) async {
    final src = _mpvSourceFor(video);
    final existing = _mpvHttpBridgeUrl;
    if (existing != null && existing.isNotEmpty && _mpvHttpBridgeSource == src) {
      return existing;
    }
    final headers = effectiveMpvHttpHeaders(
      video.httpHeaders,
      src,
      defaultUserAgent: _mpvDefaultUserAgent,
    );
    final bridged = await HttpStreamProxyClient.instance.start(
      url: src,
      headers: headers,
      allowSelfSigned: video.allowSelfSigned,
    );
    if (!mounted) return null;
    if (bridged == null || bridged.isEmpty) return null;
    _mpvHttpBridgeUrl = bridged;
    _mpvHttpBridgeSource = src;
    _mpvHttpProxyToken = Uri.parse(bridged).pathSegments.firstOrNull;
    return bridged;
  }

  /// Auto-retry with software decode when mpv surfaces a mid-stream codec
  /// failure. mpv's own `hwdec-software-fallback` only rescues *decoder-init*
  /// errors - a MediaCodec hardware decoder that starts producing frames and
  /// then dies (common on HEVC Main10 4:2:0: ~0.5 s of video, then "Could not
  /// open codec") is reported by mpv as a terminal playback error instead.
  /// Seeing ~0.5 s of video before the failure proves the demuxer/audio are
  /// fine, so the culprit is the video-decode path - reload the same file in
  /// software once (the bundled FFmpeg decoder) at the current position.
  /// Latch is per-file ([_mpvSwRetriedKey]) so a later-file still tries
  /// hardware first. Mirrors the Media3 `_trySoftwareDecodeFallback`.
  /// Returns true when a software retry was armed (caller should skip the
  /// terminal error surface); false when the error should surface normally.
  bool _maybeMpvSoftwareRetry(String msg) {
    if (Platform.isAndroid == false || _inTests) return false;
    if (_mpvPlayer == null) return false; // engine gone - surface the error
    if (_mpvSwRetriedKey == _resumeKey) return false; // already retried
    if (_mpvHwdecMode == 'no') return false; // already software
    final looksLikeCodecFailure = mpvErrorLooksLikeCodec(msg);
    if (!looksLikeCodecFailure) return false;
    final pos = _position.inMilliseconds;
    _mpvSwRetriedKey = _resumeKey;
    debugPrint(
        'mpv: mid-stream codec failure on this file - reloading in software '
        'at ${pos}ms ($msg)');
    if (mounted) {
      final messenger = ScaffoldMessenger.of(context);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(AppLocalizations.of(context).playerVideoDecodeRetrySw),
          duration: Duration(seconds: 3),
        ));
    }
    unawaited(_reloadMpv(_current, pos));
    return true;
  }

  void _markMpvFailed(String message) {
    _mpvFailed = true;
    _mpvError = message;
    _buffering = false;
    if (mounted) {
      setState(() {
        _mpvPictureControlsOpen = false;
      _picturePanelOpen = false;
        _picturePanelOpen = false;
      });
    }
    debugPrint('mpv: failed: $message');
  }

  Future<void> _observeMpvAudioOutput(Player player) async {
    if (_inTests || _mpvAudioOutputObserved) return;
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.observeProperty('audio-out-params', (_) async {
        await _syncMpvSpatialStatus(
          player,
          fallbackChannels: _mpvAudioChannels,
          fallbackSampleRate: player.state.audioParams.sampleRate,
        );
      });
      _mpvAudioOutputObserved = true;
    } catch (_) {
      return;
    }
  }

  void _unobserveMpvAudioOutput() {
    final platform = _mpvPlayer?.platform;
    if (platform is NativePlayer && _mpvAudioOutputObserved) {
      _mpvAudioOutputObserved = false;
      unawaited(platform.unobserveProperty('audio-out-params').catchError((_) {}));
    }
  }

  Future<void> _syncMpvSpatialStatus(
    Player player, {
    int? fallbackChannels,
    int? fallbackSampleRate,
  }) {
    final previous = _mpvSpatialSyncChain ?? Future<void>.value();
    final next = previous.then<void>((_) async {
      if (_inTests || !_mpvActive || !identical(_mpvPlayer, player)) return;
      final platform = player.platform;
      if (platform is! NativePlayer) return;
      var channels = 0;
      var sampleRate = 0;
      try {
        channels = int.tryParse(
              (await platform.getProperty('audio-out-params/channel-count')).trim(),
            ) ??
            0;
        sampleRate = int.tryParse(
              (await platform.getProperty('audio-out-params/samplerate')).trim(),
            ) ??
            0;
      } catch (_) {}
      if (channels <= 0) channels = fallbackChannels ?? _mpvAudioChannels ?? 0;
      if (sampleRate <= 0) sampleRate = fallbackSampleRate ?? 0;
      var pcm = true;
      try {
        final output = (await platform.getProperty('ao')).trim().toLowerCase();
        pcm = output.isEmpty || output == 'audiotrack';
      } catch (_) {}
      if (!pcm) {
        await SystemControls.instance.clearSpatialAudioStatus();
        if (mounted && _liveSpatial.isNotEmpty) {
          setState(() {
            _liveSpatial = '';
          });
        }
        return;
      }
      final status = await SystemControls.instance.getSpatialAudioStatus(
        channels: channels,
        sampleRate: sampleRate,
        pcm: pcm,
      );
      if (!mounted || !_mpvActive || !identical(_mpvPlayer, player)) return;
      if (_liveSpatial == status) return;
      setState(() {
        _liveSpatial = status;
      });
    });
    _mpvSpatialSyncChain = next.catchError((_) {});
    return next;
  }

  void _listenMpv(Player player) {
    _mpvSubs.add(player.stream.playing.listen((v) {
      if (!mounted) return;
      _buffering = false;
      _playing = v;
      _syncControlsForPlaybackState();
      _syncMpvPipState();
      setState(() {});
    }));
    _mpvSubs.add(player.stream.position.listen((v) {
      if (!mounted) return;
      _position = v;
      // A-B repeat: loop back to A whenever playback passes B.
      if (_abA != null &&
          _abB != null &&
          _playing &&
          !_dragging &&
          v >= Duration(milliseconds: _abB!)) {
        final t = Duration(milliseconds: _abA!);
        _position = t;
        unawaited(player.seek(t));
      }
      _maybeSaveMpvResume(v);
      _updateSkipPill();
      // Keep the media-session notification progress fresh while mpv audio
      // plays (throttled to 1/s; the native side re-notifies at the same rate).
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      if (_mpvActive && nowMs - _lastMpvPipStateMs >= 1000) {
        _lastMpvPipStateMs = nowMs;
        _syncMpvPipState();
      }
      setState(() {});
    }));
    _mpvSubs.add(player.stream.duration.listen((v) {
      if (!mounted) return;
      if (v > Duration.zero) _hadMedia = true;
      _duration = v;
      setState(() {});
    }));
    _mpvSubs.add(player.stream.tracks.listen((t) {
      if (!mounted) return;
      _mpvTracks = t;
      _syncMpvTrackMeta();
      // Unknown-extension files: a real (non-album-art) video track means
      // video; otherwise, if audio tracks exist, it is audio-only
      // (the audio-only fallback, 2026-11-29).
      if (!_videoSeeded && !_audioSeeded) {
        final hasRealVideo = t.video.any(
            (tr) => tr.id != 'no' && tr.id != 'auto' && tr.albumart != true);
        final hasAudio =
            t.audio.any((tr) => tr.id != 'no' && tr.id != 'auto');
        if (hasRealVideo) {
          _hasVideoTrack = true;
        } else if (hasAudio) {
          _hasVideoTrack = false;
          // Flipped to audio-only only now (unknown extension): load the
          // audio extras (art/lyrics/probe) that the open-time seed skipped.
          _loadAudioExtras();
        }
      }
      final real = t.audio
          .where((tr) => tr.id != 'auto' && tr.id != 'no')
          .toList();
      if (real.isNotEmpty) {
        // 1) Restore the user's saved pick (MPV track id string).
        // 2) Otherwise pin the container DEFAULT-flagged track once per open -
        //    `aid=auto` alone was landing on the first list entry, not the
        //    file's default audio. Only latch after a real selection: an
        //    early tracks event can arrive before the `default` flag is
        //    populated, and latching then would pin forever on the wrong
        //    (first) track.
        final restore = _pendingAudioTrackRestore;
        if (restore is String) {
          _pendingAudioTrackRestore = null;
          final saved = real.where((tr) => tr.id == restore).firstOrNull;
          if (saved != null) {
            _mpvAudioDefaultApplied = true;
            debugPrint('mpv: restoring saved audio id=$restore');
            unawaited(player.setAudioTrack(saved));
          } else {
            // Saved id is gone (track list changed) - fall through to default pin.
            debugPrint('mpv: saved audio id=$restore not in track list');
            unawaited(_pinMpvDefaultAudio(player, real));
          }
        } else if (!_seriesAudioRestoreTried) {
          // Per-series fallback (quick win #22): no per-file pick, so try the
          // language the user chose on an earlier episode of this show.
          _seriesAudioRestoreTried = true;
          final pref = _pendingSeriesAudioPref;
          if (pref != null && !_mpvAudioDefaultApplied) {
            final pos = matchTrackIndex(
              [for (var i = 0; i < real.length; i++) i]
                  .map((i) => TrackInfo(
                        index: i,
                        language: real[i].language,
                        codecs: real[i].codec,
                        label: real[i].title,
                        isDefault: real[i].isDefault ?? false,
                      ))
                  .toList(),
              pref,
            );
            if (pos != null) {
              _mpvAudioDefaultApplied = true;
              debugPrint('mpv: restoring series audio pref=${pref.language}');
              unawaited(player.setAudioTrack(real[pos]));
            }
          }
          if (!_mpvAudioDefaultApplied) {
            unawaited(_pinMpvDefaultAudio(player, real));
          }
        } else if (!_mpvAudioDefaultApplied) {
          unawaited(_pinMpvDefaultAudio(player, real));
        }
      }
      // Re-evaluate CC highlight when tracks arrive (may fire after the
      // initial `track` event, so `_mpvTracks` was still empty then).
      final subId = player.state.track.subtitle.id;
      _mpvSubtitleOn = subId != 'no' &&
          t.subtitle.any((s) => s.id != 'no' && s.id != 'auto');
      // Per-series subtitle fallback (quick win #22): nothing selected yet,
      // and the user picked a subtitle language on an earlier episode.
      if (!_seriesSubtitleRestoreTried &&
          (subId == 'no' || subId == 'auto') &&
          t.subtitle.isNotEmpty) {
        _seriesSubtitleRestoreTried = true;
        final pref = _pendingSeriesSubtitlePref;
        if (pref != null) {
          final pos = matchTrackIndex(
            [for (var i = 0; i < t.subtitle.length; i++) i]
                .map((i) => TrackInfo(
                      index: i,
                      language: t.subtitle[i].language,
                      codecs: t.subtitle[i].codec,
                      label: t.subtitle[i].title,
                      isDefault: t.subtitle[i].isDefault ?? false,
                    ))
                .toList(),
            pref,
          );
          if (pos != null) {
            debugPrint('mpv: restoring series subtitle pref=${pref.language}');
            unawaited(player.setSubtitleTrack(t.subtitle[pos]));
            _mpvSubtitleOn = true;
          }
        }
      }
      setState(() {});
    }));
    _mpvSubs.add(player.stream.audioParams.listen((params) {
      unawaited(_syncMpvSpatialStatus(
        player,
        fallbackChannels: params.channelCount,
        fallbackSampleRate: params.sampleRate,
      ));
    }));
    _mpvSubs.add(player.stream.videoParams.listen((params) {
      _onMpvVideoParams(player, params);
    }));
    unawaited(_observeMpvAudioOutput(player));
    _mpvSubs.add(player.stream.track.listen((t) {
      if (!mounted) return;
      // 'no' = subtitles explicitly off; 'auto' = mpv auto-selected a track
      // (subtitles ARE displaying); any other id = user manually selected one.
      // Also check that subtitle tracks actually exist - mpv reports a
      // non-'no' id even when no subtitles are available, which highlights
      // the CC button for no reason.
      _mpvSubtitleOn = t.subtitle.id != 'no' &&
          _mpvTracks.subtitle.any((s) => s.id != 'no' && s.id != 'auto');
      setState(() {});
    }));
    _mpvSubs.add(player.stream.subtitle.listen((lines) {
      if (!mounted) return;
      _mpvSubtitleLines = lines.where((l) => l.trim().isNotEmpty).toList();
      setState(() {});
    }));
    _mpvSubs.add(player.stream.width.listen((v) {
      if (!mounted) return;
      if (v != null && v > 0) _videoW = v;
      _syncMpvTracksResolution();
      setState(() {});
    }));
    _mpvSubs.add(player.stream.height.listen((v) {
      if (!mounted) return;
      if (v != null && v > 0) _videoH = v;
      _syncMpvTracksResolution();
      setState(() {});
    }));
    _mpvSubs.add(player.stream.buffer.listen((v) {
      if (!mounted) return;
      _buffered = v;
    }));
    _mpvSubs.add(player.stream.buffering.listen((v) {
      if (!mounted) return;
      _buffering = v;
      _syncControlsForPlaybackState();
      setState(() {});
    }));
    _mpvSubs.add(player.stream.completed.listen((v) {
      if (!mounted) return;
      if (v) {
        _playing = false;
        _buffering = false;
        _buffered = Duration.zero;
        _completed = true;
        _onMpvEnded();
      }
      setState(() {});
    }));
    _mpvSubs.add(player.stream.error.listen((msg) {
      debugPrint('mpv: playback error: $msg');
      if (!mounted) return;
      // Mid-stream hardware decode failure (e.g. HEVC Main10 4:2:0 files
      // whose MediaCodec decoder dies a few frames in) - auto-reload in
      // software before surfacing the terminal error.
      if (_maybeMpvSoftwareRetry(msg)) return;
      // A remote http(s) source that mpv's own HTTP stack (ffmpeg + mbedtls)
      // could not open, while Media3 opened it fine - retry once through the
      // OkHttp-backed loopback bridge before giving up.
      if (_maybeMpvHttpBridgeRetry(msg)) return;
      _markMpvFailed('Fallback player error: ${_mpvReadableError(msg)}');
    }));
    _mpvSubs.add(player.stream.log.listen((l) {
      // mpv's own log lines - invaluable when a file won't open.
      debugPrint('mpv [${l.level}] ${l.text.trim()}');
    }));
  }

  /// Best-available video codec name reported by the mpv engine (or null).
  String? get _mpvVideoCodecLabel {
    final t = _mpvTracks.video;
    for (final tr in t) {
      if (tr.id == 'auto' || tr.id == 'no') continue;
      final codec = tr.codec ?? tr.title;
      if (codec != null && codec.isNotEmpty) return codec.toUpperCase();
    }
    return null;
  }

  /// Audio label (codec · channels · language) as reported by mpv state.
  /// Language matches the Media3 chip (`formatLiveAudioLabel` → `liveLanguage`).
  String? get _mpvAudioLabel {
    final audio = _mpvTracks.audio;
    final selId = _mpvPlayer?.state.track.audio.id;
    // mpv reports the selected track as `auto` until it resolves a concrete
    // id, so an `id != selId` filter would skip every real track and the chip
    // would stay empty for the whole session. Only filter on a concrete id.
    final concreteSel = (selId != null && selId != 'auto' && selId != 'no')
        ? selId
        : null;
    for (final tr in audio) {
      if (tr.id == 'auto' || tr.id == 'no') continue;
      if (concreteSel != null && tr.id != concreteSel) continue;
      // Prefer the codec field; title is often the language display name and
      // would duplicate the language suffix below.
      final codec = tr.codec;
      final channels = tr.channelscount;
      if (channels != null && channels > 0) _mpvAudioChannels = channels;
      final lang = languageName(tr.language);
      final parts = [
        if (codec != null && codec.isNotEmpty)
          formatAudioCodec(codec),
        if (channels != null && channels > 0) channelsLabel(channels),
        if (lang.isNotEmpty) lang,
      ];
      if (parts.isNotEmpty) return parts.join(' · ');
      // No codec/channels - still surface language alone if present.
      if (lang.isNotEmpty) return lang;
    }
    return null;
  }

  void _syncMpvTrackMeta() {
    final audio = _mpvTracks.audio;
    for (final tr in audio) {
      final c = tr.channelscount;
      if (c != null && c > 0) _mpvAudioChannels = c;
    }
  }

  /// Pins the container-default audio track once per open.
  ///
  /// [real] excludes media_kit's `auto`/`no` sentinels. Prefers
  /// [pickMpvDefaultAudioId] (`isDefault` on the Dart model). When every
  /// flag is null/missing (media_kit only reads `default` as MPV_FORMAT_FLAG;
  /// some builds hand it back as INT64), probes libmpv's raw
  /// `track-list/<n>/default` properties and matches by track id.
  ///
  /// Latches [_mpvAudioDefaultApplied] only after a concrete track is chosen
  /// (or after both probes find no default), so an early tracks event with
  /// unpopulated flags can be retried on the next event.
  Future<void> _pinMpvDefaultAudio(
    Player player,
    List<AudioTrack> real,
  ) async {
    if (_mpvAudioDefaultApplied || _mpvAudioPinInFlight) return;
    _mpvAudioPinInFlight = true;
    try {
      final defId = pickMpvDefaultAudioId(real);
      if (defId != null) {
        _mpvAudioDefaultApplied = true;
        final cur = player.state.track.audio.id;
        if (cur != defId) {
          final def = real.firstWhere((tr) => tr.id == defId);
          debugPrint('mpv: pinning container-default audio id=$defId '
              '(cur=$cur, flags=${real.map((t) => '${t.id}:${t.isDefault}').join(',')})');
          try {
            await player.setAudioTrack(def);
          } catch (e) {
            debugPrint('mpv: setAudioTrack($defId) failed: $e');
          }
        }
        return;
      }
      // Dart model has no default flag - ask libmpv directly.
      final platform = player.platform;
      if (platform is! NativePlayer || _inTests) {
        // Nothing better to try; stop retrying so we don't spin every event.
        _mpvAudioDefaultApplied = true;
        return;
      }
      try {
        String? rawDefId;
        for (var n = 1; n <= real.length + 2; n++) {
          final idRaw = await platform.getProperty('track-list/$n/id');
          if (idRaw.isEmpty) continue;
          final flagRaw = await platform.getProperty('track-list/$n/default');
          final isDef = parseMpvDefaultFlag(flagRaw);
          debugPrint('mpv: raw track-list/$n id=$idRaw default="$flagRaw"');
          if (isDef == true) {
            rawDefId = idRaw;
            break;
          }
        }
        if (rawDefId != null && real.any((tr) => tr.id == rawDefId)) {
          _mpvAudioDefaultApplied = true;
          final cur = player.state.track.audio.id;
          if (cur != rawDefId) {
            final def = real.firstWhere((tr) => tr.id == rawDefId);
            debugPrint('mpv: pinning container-default audio id=$rawDefId (raw track-list)');
            try {
              await player.setAudioTrack(def);
            } catch (e) {
              debugPrint('mpv: setAudioTrack($rawDefId) failed: $e');
            }
          }
          return;
        }
        // Probed the list and found no default flag - mpv's own auto pick
        // (first entry when nothing is flagged) is correct. Latch so we don't
        // re-probe every tracks event (sub-add re-fires them).
        _mpvAudioDefaultApplied = true;
        debugPrint('mpv: no default audio flag among ${real.length} tracks - leaving aid=auto');
      } catch (e) {
        debugPrint('mpv: raw default-flag probe failed: $e');
        // Leave the latch clear so the next tracks event retries.
      }
    } finally {
      _mpvAudioPinInFlight = false;
    }
  }

  void _syncMpvTracksResolution() {
    final p = _mpvPlayer;
    final w = p?.state.width;
    final h = p?.state.height;
    if (w != null && w > 0 && h != null && h > 0) {
      _mpvResolution = friendlyResolution(w, h);
    }
    // The pip window's aspect ratio comes from the real video size.
    _syncMpvPipState();
  }

  /// Pushes the fallback engine's playback state to the native pip bridge.
  /// Automatic pip entry is decided in `onUserLeaveHint`, which cannot await a
  /// call into Dart - so the state has to be there before the user leaves.
  int _lastMpvPipStateMs = 0;

  void _syncMpvPipState() {
    if (_inTests) return;
    final p = _mpvPlayer;
    final w = p?.state.width ?? 0;
    final h = p?.state.height ?? 0;
    unawaited(MpvPipService.instance.setState(
      active: _mpvActive,
      playing: _playing,
      aspect: (w > 0 && h > 0) ? w / h : 0,
      audioOnly: !_hasVideoTrack, // audio-only playback never goes to pip
      positionMs: _position.inMilliseconds,
      durationMs: _duration.inMilliseconds,
    ));
  }

  /// System moved the app in/out of pip while the fallback engine is playing.
  /// Mirrors the Media3 path: every control-reveal check is gated on `_inPip`,
  /// so flipping this flag is what makes the pip window show only the video.
  void _onMpvPipChanged(bool inPip) {
    if (!mounted) return;
    if (inPip && _mpvAnime4kEnabled) {
      unawaited(_setMpvAnime4kEnabled(false));
    }
    setState(() {
      _inPip = inPip;
      if (inPip) {
        _controlsVisible = false;
        _mpvPictureControlsOpen = false;
      _picturePanelOpen = false;
        _picturePanelOpen = false;
      }
    });
  }

  /// The user swiped the pip window away - pause so audio doesn't keep playing
  /// invisibly (same rule as the Media3 engine's dismissal path).
  void _onMpvPipDismissed() {
    if (!mounted) return;
    unawaited(_mpvPlayer?.pause());
  }

  /// The pip window's transport buttons. A Flutter texture receives no
  /// touches in pip, so these system-drawn [RemoteAction]s are the only
  /// way to control playback there. Each path mirrors the on-screen
  /// play/pause and ±10s gestures.
  /// Media-session seek from the notification / lock screen (mpv audio).
  void _onPipSeek(int positionMs) {
    _seekBackend(Duration(milliseconds: positionMs));
  }

  /// Media-session stop (notification Close) - pause the mpv player.
  void _onPipStop() {
    if (_mpvPlayer != null && _playing) {
      unawaited(_mpvPlayer!.pause());
    }
  }

  void _onPipPlayPause() {
    if (_mpvPlayer == null) return;
    if (_completed) {
      _completed = false;
      unawaited(_mpvSeek(Duration.zero));
      unawaited(_mpvPlayer!.play());
    } else if (_playing) {
      unawaited(_mpvPlayer!.pause());
    } else {
      unawaited(_mpvPlayer!.play());
    }
  }

  void _onPipRewind() {
    if (_mpvPlayer == null) return;
    final target = _position - const Duration(seconds: 10);
    unawaited(_mpvSeek(target < Duration.zero ? Duration.zero : target));
  }

  void _onPipForward() {
    if (_mpvPlayer == null) return;
    final cap = _duration > Duration.zero ? _duration - const Duration(seconds: 1) : null;
    var target = _position + const Duration(seconds: 10);
    if (cap != null && target > cap) target = cap;
    unawaited(_mpvSeek(target));
  }

  /// Applies the persisted volume-boost / night-mode combination to the mpv
  /// engine's own volume mixer (the native Media3 boost path only exists in the
  /// main engine; mpv's volume property is the nearest proxy).
  /// Applies the user's Volume Boost / Night Mode to whichever engine is live.
  ///
  /// Media3 gets make-up gain + a peak limiter on the decoded PCM in the audio
  /// sink (capped at +12 dB). mpv only has its software `volume`, so this is
  /// the equivalent - and it has to be pushed on EVERY open, not just
  /// when the slider moves. Two ways it made MPV quieter than Media3 (issue
  /// #41), both invisible to the user because the device volume never changes:
  ///
  /// 1. It used to be called only from the boost slider's `onChangeEnd`. A fresh
  ///    play started MPV at volume 100 while Media3 came up boosted, so the
  ///    engines only matched until the user touched the setting once.
  /// 2. The old fixed clamp of 130 meant a 2x/3x boost could never be reached,
  ///    and mpv refuses `volume` above `volume-max` anyway - so the ceiling is
  ///    now raised to fit whatever the boost asks for.
  Future<void> _applyMpvVolume({double? baseFraction}) async {
    final p = _mpvPlayer;
    if (p == null) return;
    final vol = mpvVolumePercent(
      baseFraction: baseFraction ?? 1.0,
      boost: _audioBoost,
      nightMode: _nightMode,
    );
    try {
      await p.setVolume(vol);
    } catch (e) {
      debugPrint('mpv: volume apply failed: $e');
      return;
    }
    debugPrint(
      'mpv: volume -> ${vol.toStringAsFixed(0)} '
      '(base=${((baseFraction ?? 1.0) * 100).toStringAsFixed(0)}%, '
      'boost=${_audioBoost.toStringAsFixed(2)}${_nightMode ? ', night' : ''})',
    );
  }

  /// Applies a picker-chosen [VideoFitMode] to whichever engine is live; mpv
  /// maps box modes onto mpv `keepaspect`/`panscan` + a forced aspect box
  /// around the SurfaceView. The fit-mode options:
  /// Original, Fullscreen, Stretched, Crop, 4:3, 16:9, 1.85:1, 2.39:1.
  void _applyFitMode(VideoFitMode mode) {
    if (!mounted) return;
    setState(() {
      _fitMode = mode;
      if (_mpvReady) {
        switch (mode) {
          case VideoFitMode.fit:
            _mpvAspect = null;
          case VideoFitMode.fullscreen:
            _mpvAspect = null;
          case VideoFitMode.crop:
            _mpvAspect = null;
          case VideoFitMode.stretch:
            _mpvAspect = null;
          case VideoFitMode.ratio4x3:
            _mpvAspect = 4 / 3;
          case VideoFitMode.ratio16x9:
            _mpvAspect = 16 / 9;
          case VideoFitMode.ratio185:
            _mpvAspect = 1.85;
          case VideoFitMode.ratio239:
            _mpvAspect = 2.39;
        }
        _mpvZoomScale = 1.0;
        unawaited(_applyMpvFitProps());
      }
    });
    if (!_mpvReady) _exo?.setFitMode(mode);
    if (!_inTests) FitModeStore.save(mode);
  }

  /// End-of-media routing for the mpv engine - the same priority as the
  /// native ended path: sleep "end of video" → repeat one → repeat all /
  /// shuffle → auto-play-next (all continuing inside mpv).
  void _onMpvEnded() {
    _error = null; // clear any lingering error so replay icon shows
    if (!_markedWatched) {
      _markedWatched = true;
      final key = _resumeKey;
      if (!_inTests && key.isNotEmpty) WatchedStore.set(key, true);
      if (!_inTests) _pushSimklHistory(key);
      if (!_inTests) unawaited(_setJellyfinPlayed(true));
    }
    if (_sleepAtEnd) {
      _sleepAtEnd = false;
    } else if (_repeat == LoopMode.one) {
      _restartForRepeatOne();
    } else if (!_autoPlayFired) {
      _autoPlayFired = true;
      if (_repeat == LoopMode.all || _shuffle) {
        unawaited(_advancePlayback(wrap: _repeat == LoopMode.all));
      } else {
        unawaited(_maybeAutoPlayNext());
      }
    }
    // Resume is intentionally NOT cleared on completion - the details screen
    // needs the saved position to show the resume button and the replay icon.
    // Resume is cleared when the user explicitly chooses "Watch from beginning".
  }

  void _maybeSaveMpvResume(Duration pos) {
    final now = DateTime.now();
    if (_playing &&
        !_buffering &&
        !_dragging &&
        now.difference(_lastResumeSave) >= const Duration(seconds: 5) &&
        pos > Duration.zero) {
      _lastResumeSave = now;
      _saveResume(pos);
    }
  }

  /// Routes a user-initiated seek to whichever engine owns the video slot.
  void _seekBackend(Duration target) {
    final t = _clampDuration(target);
    if (_mpvReady) {
      unawaited(_mpvPlayer!.seek(t));
      return;
    }
    if (!_seekable) {
      // Unseekable item (e.g. fragmented m4a): seekTo would snap to 0, so
      // reopen at the target position instead - cheap for local audio.
      if (mounted) setState(() => _position = t);
      unawaited(_reopenAt(t, _duration));
      return;
    }
    _exo?.seekTo(t);
  }

  Duration _clampDuration(Duration d) {
    if (d < Duration.zero) return Duration.zero;
    if (_duration > Duration.zero && d > _duration) return _duration;
    return d;
  }

  /// Clips a target position to `[0, duration]` and seeks in mpv.
  Future<void> _mpvSeek(Duration target) async {
    await _mpvPlayer?.seek(_clampDuration(target));
  }

  /// Restores the user's original decoder mode after a software fallback
  /// (called at the start of the next open and on dispose). No-op when no
  /// override is active.
  Future<void> _restoreDecoderOverride() async {
    final orig = _decoderOverride;
    _decoderOverride = null;
    _swRetried = false;
    _ffmpegVideoRetried = false;
    _autoFallbackTried = false;
    if (orig != null && _decoderMode != orig) {
      _decoderMode = orig;
      await DecoderModeStore.save(orig);
      if (mounted) setState(() {});
    }
  }

  /// Reopen the current video at [pos], resetting the retry counter on
  /// success so a later error starts fresh.
  Future<void> _reopenAt(Duration pos, Duration dur, {VideoItem? video}) async {
    final target = video ?? _current;
    final externalSubs = await _resolveExternalSubtitles(target);
    try {
      await _exo?.open(
        target.path ?? '',
        uri: target.uri,
        subtitleUri: target.subtitleUri,
        startPositionMs: pos.inMilliseconds,
        httpHeaders: target.httpHeaders,
        allowSelfSigned: target.allowSelfSigned,
        resumeKey: _resumeKey,
        title: target.title,
        externalSubtitles: externalSubs,
        decoderMode: _decoderMode.storageString,
        readingLanguage: await SubtitlePrefs.loadReadingLanguage(),
        pictureEffectsArmed: _media3PictureAvailable,
        pictureBrightness: _exoPictureBrightness,
        pictureContrast: _exoPictureContrast,
        pictureSaturation: _exoPictureSaturation,
      );
      _exo?.setFitMode(_fitMode);
      _exo?.setSpeed(_playbackSpeed);
      _exo?.setAudioBoost(_audioBoost);
      _exo?.setNightMode(_nightMode);
      _exo?.setAc3VolumeConfig(_ac3Volume);
      _ioRetries = 0;
    } catch (e) {
      // Reopen itself failed - surface the error so the user gets feedback
      // instead of a silent no-op when seeking an unseekable container.
      if (mounted) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context).playerSeekFailed('$e')),
            duration: const Duration(seconds: 3),
          ),
        );
      }
      debugPrint('mpv/media3: _reopenAt failed: $e');
    }
  }

  Future<void> _clearResume() async {
    if (_inTests) return;
    final key = _resumeKey;
    if (key.isEmpty) return;
    // Clear both engine-specific resume positions.
    await ResumeStore.clear(key, engine: 'media3');
    await ResumeStore.clear(key, engine: 'mpv');
    await ContinueWatchingStore.remove(key);
  }

  /// Fire-and-forget: push a finished video to SIMKL history.
  void _pushSimklHistory(String key) {
    final client = SimklClient();
    if (!client.isConfigured) return;
    final meta = TmdService.instance.metaFor(key);
    final tmdbId = meta?.movie.tmdbId;
    if (meta == null || tmdbId == null || tmdbId == 0) return;
    final parsed = ParsedFileName.parse(_current.title);
    final item = SimklWatchItem(
      tmdbId: tmdbId,
      isTv: meta.movie.kind == TmdKind.tv,
      season: parsed.isEpisode ? parsed.season : null,
      episode: parsed.isEpisode ? parsed.episode : null,
    );
    unawaited(client.addToHistoryOne(item).catchError((_) {}));
  }

  /// Reopens the current Jellyfin video through the server's transcoder
  /// (HLS, H.264/AAC) at the last known position. Runs at most once per
  /// video ([_transcodeRetried] is set before this is called); on any
  /// failure the original direct-play error is surfaced instead.
  /// IMPORTANT: [_error] must stay null while the HLS stream spins up -
  /// the video layer (the platform view) only stays mounted while
  /// `_error == null`, and unmounting it releases the player mid-open.
  Future<void> _tryTranscodeFallback(String directError) async {
    final pos = _position;
    VideoItem? fallback;
    try {
      fallback = await JellyfinClient().transcodeFallbackFor(_current);
    } catch (_) {}
    if (!mounted) return;
    if (fallback?.uri == null ||
        !JellyfinClient.isTranscodeUri(fallback!.uri)) {
      _setTerminalError(directError);
      return;
    }
    final u = Uri.parse(fallback.uri!);
    _transcodeServerUrl = '${u.scheme}://${u.host}:${u.port}';
    setState(() {
      _current = fallback!;
      // Spinner shows while HLS buffers; keep _error null so the platform
      // view (and its player) survives the source swap.
      _buffering = true;
      // Marks the session as transcoded: the "Transcoding" badge shows and
      // dispose stops the server-side job (previously never set → leak).
      _transcodeActive = true;
    });
    try {
      await _exo?.open(
        '',
        uri: fallback.uri,
        startPositionMs: pos.inMilliseconds,
        allowSelfSigned: fallback.allowSelfSigned,
        resumeKey: _resumeKey,
        title: fallback.title,
      );
      _exo?.setFitMode(_fitMode);
      _exo?.setAudioBoost(_audioBoost);
      _exo?.setNightMode(_nightMode);
      _exo?.setAc3VolumeConfig(_ac3Volume);
    } catch (_) {
      _setTerminalError(directError);
    }
  }

  /// Stops the server-side transcode job after a transcoded session ends so
  /// the Jellyfin host stops burning CPU on an unwatched stream.
  void _stopTranscodeJob() {
    final url = _transcodeServerUrl;
    if (!_transcodeActive || url == null || _inTests) return;
    _transcodeActive = false;
    // Fire-and-forget; a fresh client instance carries the same persisted
    // device id that tagged the job.
    unawaited(JellyfinClient().stopActiveEncoding(url));
  }

  /// The Jellyfin transcode tier the current session plays at (quick win #7),
  /// read back from the live URI - so it stays true after an automatic
  /// fallback or a resume, not just after an explicit pick.
  StreamQuality get _streamQuality =>
      streamQualityForTranscodeUri(_current.uri) ?? StreamQuality.original;

  /// Switches the current Jellyfin session to [quality] (quick win #7).
  /// The playable URI is rebuilt (tier cap, or back to direct play), any
  /// previous server-side encode job is stopped BEFORE the new open (the
  /// stop deletes every job of this device - after the open it would kill
  /// the new stream), and playback reopens at the current position on
  /// whichever engine is active.
  Future<void> _switchStreamQuality(StreamQuality quality) async {
    final video = _current;
    if (video.jellyfinServerId == null) return;
    final client = JellyfinClient();
    final next = quality.isTranscoded
        ? await client.transcodedVideoItem(video, quality)
        : await client.directPlayVideoItem(video);
    if (next == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context).playerStreamQualityFailed)),
      );
      return;
    }
    if (!mounted) return;
    final wasTranscoded = JellyfinClient.isTranscodeUri(video.uri);
    if (wasTranscoded) _stopTranscodeJob();
    final u = Uri.tryParse(next.uri ?? '');
    setState(() {
      _current = next;
      _transcodeActive = next.isTranscoded;
      _transcodeServerUrl = (u != null && next.isTranscoded)
          ? '${u.scheme}://${u.host}:${u.port}'
          : null;
    });
    if (_mpvReady) {
      await _reloadMpv(next, _position.inMilliseconds);
    } else {
      await _reopenAt(_position, _duration, video: next);
    }
  }

  /// Screenshot (quick win #16): captures the displayed frame on whichever
  /// engine is active, caches it, then offers Save / Share. A null capture
  /// (no video surface - PiP, the TextureView sink of Hardware SDR
  /// tone-mapping, the iOS software playback path) opens the sheet in its
  /// unavailable state, which says exactly that.
  Future<void> _takeScreenshot() async {
    if (_inPip) return;
    final bytes = _engine == PlayEngine.mpv
        ? await _mpvSurface?.captureFrame()
        : await _exo?.captureFrame();
    if (!mounted) return;
    final file = bytes == null ? null : await ScreenshotCapture.cachePng(bytes);
    if (!mounted) return;
    if (bytes == null || file == null) {
      await ScreenshotSheet.show(
        context,
        bytes: null,
        onSave: () async => false,
        onShare: () async => false,
      );
      return;
    }
    await ScreenshotSheet.show(
      context,
      bytes: bytes,
      onSave: () async {
        final ok = _engine == PlayEngine.mpv
            ? await _mpvSurface?.saveFrame(file.path) == true
            : await _exo?.saveFrame(file.path) == true;
        return ok;
      },
      onShare: () => ScreenshotCapture.sharePng(file),
    );
  }

  /// Maps a native PlaybackException to something a user can act on.
  /// Media3 exposes these via `errorCodeName` as `ERROR_CODE_*` strings.
  /// The mapping itself lives in [friendlyPlayerError] so it can be
  /// unit-tested in isolation.
  String _friendlyError(ExoPlayerEvent e) => friendlyPlayerError(e);

  void _onExoEvent(ExoPlayerEvent e) {
    final wasPlaying = _playing;
    final wasBuffering = _buffering;
    _playing = e.playing;
    _position = e.position;
    _duration = e.duration;
    _seekable = e.seekable;
    _buffered = e.buffered;
    _buffering = e.buffering;
    _completed = e.ended;
    // When the video finishes, clear any lingering error (e.g. the software
    // fallback banner or a transient IO message) so the replay icon shows
    // instead of the retry-button error surface.
    if (_completed) _error = null;
    // Reset retry counter once playback is healthy (playing + no error).
    if (_playing && !_retrying) _ioRetries = 0;
    if (e.error != null && e.error!.isNotEmpty) {
      final code = e.error!;
      // Auto-retry on transient IO errors (network blip). Uses exponential
      // backoff: 2s, 4s, 8s, 16s, 32s - gives a flaky NAS / Wi-Fi enough
      // time to recover before we give up.
      if (isRetryableIoError(code) &&
          _ioRetries < _maxIoRetries &&
          !_retrying) {
        _ioRetries++;
        _retrying = true;
        final pos = _position;
        final dur = _duration;
        final delay = Duration(seconds: 1 << _ioRetries); // 2, 4, 8, 16, 32
        _error = 'Reconnecting\u2026 ($_ioRetries/$_maxIoRetries)';
        setState(() {});
        Future.delayed(delay, () {
          if (!mounted || _retrying != true) return;
          _retrying = false;
          _error = null;
          setState(() {});
          _reopenAt(pos, dur);
        });
        return;
      }
      final friendly = _friendlyError(e);
      // Jellyfin direct-play failed (undecodable codec, expired stream, …).
      // Ask the server to transcode once before giving up - the HLS output
      // (H.264/AAC) plays everywhere, including DV P5 on non-DV hardware.
      if (!_transcodeRetried &&
          _current.jellyfinItemId != null &&
          !JellyfinClient.isTranscodeUri(_current.uri)) {
        _transcodeRetried = true;
        _tryTranscodeFallback(friendly);
        return;
      }
      // Video decoder failed (commonly: a device that advertises HEVC Main10
      // support in its hardware decoder but then errors mid-playback). FFmpeg
      // software decode plays these files fine, so we
      // reopen once with software decode and let the user keep watching. If
      // software was already tried (e.g. yuv444p12le Rext 12-bit 444, which
      // no MediaCodec decoder handles), cascade to the mpv fallback.
      if (isVideoDecodeError(code)) {
        _trySoftwareDecodeFallback(friendly);
        return;
      }
      // Non-decode errors (container unsupported, IO, codec init, etc.).
      // Auto-fallback to mpv only when the default engine allows it -
      // a pinned Media3 default must not silently switch engines.
      if (!_autoFallbackTried &&
          !_mpvActive &&
          Platform.isAndroid &&
          _defaultEngine.allowFallback &&
          _mpvSourceFor(_current).isNotEmpty) {
        _autoFallbackTried = true;
        debugPrint('auto-fallback: non-decode error "$friendly", falling back to mpv');
        _error = 'Media3 cannot play this file - trying libmpv…';
        setState(() {});
        unawaited(LastEngineStore.save(_resumeKey, 'mpv'));
        unawaited(_startMpvFallback(automatic: true));
        return;
      }
      _setTerminalError(friendly);
    }
    _subtitleOn = e.subtitleOn;
    _subtitleTracks = e.subtitleTracks;
    _selectedSubtitleTrack = e.selectedSubtitleTrack;
    if (e.videoCodecs != null && e.videoCodecs!.isNotEmpty) {
      _liveVideoCodecRaw = e.videoCodecs;
      _liveVideoCodec = formatVideoCodec(e.videoCodecs);
    }
    if (e.videoMime != null && e.videoMime!.isNotEmpty) {
      _liveVideoMimeRaw = e.videoMime;
    }
    // Issue #51: VC-1 (Advanced especially) is advertised by the platform
    // decoder, initialises, then emits nothing WITHOUT erroring - so the
    // error-triggered software fallback never fires and the user gets a
    // silent black screen with working audio. There is no Media3-path
    // software decoder for it (Media3's FFmpeg extension is audio-only;
    // nextlib's video renderer claims avc/hevc), but libmpv ships full
    // FFmpeg. So: explain, and offer the engine that works.
    if (!_vc1Warned &&
        !_mpvActive &&
        shouldWarnVc1(codecs: _liveVideoCodecRaw, mime: _liveVideoMimeRaw)) {
      _vc1Warned = true;
      unawaited(_offerVc1Mpv());
    }
    final newHdr = detectMedia3HdrFormat(
      colorTransfer: e.colorTransfer,
      videoCodecs: _liveVideoCodecRaw,
      videoMime: _liveVideoMimeRaw,
      isHdr10Plus: e.isHdr10Plus,
      isHdr10: e.isHdr10,
    );
    // The codec's REAL output transfer (issue #55): when the decoder
    // tone-mapped an HDR stream down to SDR the picture on screen is SDR,
    // even though the container still says PQ/Dolby Vision.
    _liveOutputTransfer = e.videoOutputTransfer;
    _liveHwSdrToneMap = e.hwSdrToneMap;
    // Don't regress a known Dolby Vision / HDR state to SDR when the
    // native event arrives without codec/transfer (common on the first
    // events after a resume/reopen). Keep the last non-SDR live value
    // until we get a real codec to confirm the downgrade.
    if (newHdr == HdrFormat.sdr &&
        _liveHdr != HdrFormat.sdr &&
        (isDolbyVisionCodec(_liveVideoCodecRaw) ||
            isDolbyVisionCodec(_liveVideoMimeRaw) ||
            isDolbyVisionCodec(_current.hdrHint) ||
            _current.hdrFormat == HdrFormat.dolbyVision)) {
      // keep previous _liveHdr (DV stays DV)
    } else {
      _liveHdr = newHdr;
    }
    // When live detection reveals HDR/DV content on the Media3 engine, the GL
    // picture-effect pipeline must not stay engaged (it would strip the
    // native HDR/DV layer from the surface) - the native side clears the
    // effects; here we just retire the panel.
    if (_liveHdr != HdrFormat.sdr && _media3PictureAvailable) {
      _media3PictureAvailable = false;
      if (_picturePanelOpen && !_mpvActive) {
        _picturePanelOpen = false;
      }
    }
    // HDR gate: only re-gate on an actual transition INTO the playing
    // state (auto-play on open, resume, etc.) - re-checking on every
    // 4×/s position event would re-open the paywall in a loop after the
    // user dismisses it.
    if (e.playing && !wasPlaying) {
      unawaited(_checkHdrGate());
    }
    if (e.videoWidth > 0 && e.videoHeight > 0) {
      _hasVideoTrack = true; // a real video track exists - not audio-only
      _liveResolution = friendlyResolution(e.videoWidth, e.videoHeight);
      _videoW = e.videoWidth;
      _videoH = e.videoHeight;
    }
    if (e.videoWidth > 0 ||
        e.durationMs > 0 ||
        (e.videoCodecs != null && e.videoCodecs!.isNotEmpty)) {
      _hadMedia = true;
    }
    if (e.audioMime != null || e.audioCodecs != null) {
      _liveAudioCodec = formatMedia3Audio(e.audioMime, e.audioCodecs);
      if (e.audioChannels > 0) _liveAudioChannelCount = e.audioChannels;
      // Derive the selected track's language for the on-screen chip.
      final sel = e.selectedAudioTrack;
      if (sel >= 0 && sel < e.audioTracks.length) {
        final lang = e.audioTracks[sel].language;
        _liveAudioLanguage = (lang != null && lang.isNotEmpty) ? lang : null;
      } else {
        _liveAudioLanguage = null;
      }
    }
    _liveAudioPassthrough = e.audioPassthrough;
    if (e.videoDecoderName != null && e.videoDecoderName!.isNotEmpty) {
      _liveDecoderName = e.videoDecoderName;
    }
    if (e.isHwDecoder != null) _isHwDecoder = e.isHwDecoder;
    if (e.audioDecoderName != null && e.audioDecoderName!.isNotEmpty) {
      _liveAudioDecoderName = e.audioDecoderName;
    }
    if (e.isHwAudioDecoder != null) _isHwAudioDecoder = e.isHwAudioDecoder;
    _liveSpatial = e.spatialAudio;
    _liveBass = e.bassBoost;
    _liveSourceScheme = e.sourceScheme;
    _liveUpscaleActive = e.upscaleActive;
    _liveUpscaleLabel = e.upscaleActive && e.upscaleSource.isNotEmpty
        ? '${e.upscaleSource} → ${e.upscaleTarget}'
        : '';
    if (e.inPip != _inPip) {
      _inPip = e.inPip;
      if (_inPip) {
        // Floating window shows ONLY the video: drop every overlay. The
        // chip row lives inside the controls overlay, so hiding controls
        // hides the chips automatically.
        _hideTimer?.cancel();
        _controlsVisible = false;
      } else {
        // Expanding back restores the controls.
        _controlsVisible = true;
        _restartHideTimer();
      }
    }
    _audioTracks = e.audioTracks;
    _selectedAudioTrackIndex = e.selectedAudioTrack;
    // An audio-track switch on a progressive stream (Jellyfin / WebDAV / http)
    // makes Media3 re-initialise the extractor, which can drop playback back
    // to 0. The switch is now confirmed by the track list changing, so restore
    // the position here as soon as it lands.
    final pendingSwitch = _pendingTrackSwitchResume;
    if (pendingSwitch != null &&
        _audioTracks.isNotEmpty &&
        e.selectedAudioTrack != _selectedAudioTrackBeforeSwitch) {
      _pendingTrackSwitchResume = null;
      unawaited(_restoreAfterTrackSwitch(pendingSwitch));
    }
    // Restore the user's chosen audio track on first track event after open.
    if (_pendingAudioTrackRestore != null && _audioTracks.isNotEmpty) {
      final restore = _pendingAudioTrackRestore;
      _pendingAudioTrackRestore = null;
      if (restore is int && restore >= 0 && restore < _audioTracks.length) {
        _exo?.selectAudioTrack(restore);
      }
    }
    // Per-series fallback (quick win #22): no per-file pick, but the user
    // chose a language on an earlier episode of this show.
    if (!_seriesAudioRestoreTried && _audioTracks.isNotEmpty) {
      _seriesAudioRestoreTried = true;
      final pref = _pendingSeriesAudioPref;
      if (pref != null) {
        final idx = matchTrackIndex(
          _audioTracks
              .map((t) => TrackInfo(
                    index: t.index,
                    language: t.language,
                    codecs: t.codecs,
                    label: t.label,
                    isDefault: t.selected,
                  ))
              .toList(),
          pref,
        );
        if (idx != null) _exo?.selectAudioTrack(idx);
      }
    }
    if (e.chapters.isNotEmpty) _chapters = e.chapters;
    _maybeRemoteSkipLookup();

    // Auto-skip intro/recap/credits (issue #60): when the playhead is inside a
    // segment and playing, seek past it - once per segment per open.
    if (_skipMode == SkipMode.auto && e.playing && !_dragging && !_inPip) {
      final seg =
          SkipSegments.inside(_allSkipSegments, e.position.inMilliseconds);
      if (seg != null && !_autoSkippedStarts.contains(seg.startMs)) {
        _autoSkippedStarts.add(seg.startMs);
        _seekBackend(Duration(milliseconds: seg.endMs));
      }
    }

    // Watched state: a video that played to the end is marked watched so
    // library lists can show it (Phase 2). Once per session per video.
    if (e.ended && !_markedWatched) {
      _markedWatched = true;
      final key = _resumeKey;
      if (!_inTests && key.isNotEmpty) WatchedStore.set(key, true);
      if (!_inTests) _pushSimklHistory(key);
      if (!_inTests) unawaited(_setJellyfinPlayed(true));
    }

    // A-B repeat: loop back to A whenever playback passes B. Only while
    // actually playing (not while paused/dragging the scrubber).
    if (_abA != null &&
        _abB != null &&
        e.playing &&
        !_dragging &&
        e.position >= Duration(milliseconds: _abB!)) {
      _exo?.seekTo(Duration(milliseconds: _abA!));
      _position = Duration(milliseconds: _abA!);
    }

    // End-of-media routing, in priority order:
    //   sleep "end of video" → stay ended (no next),
    //   repeat one           → restart this file,
    //   repeat all / shuffle → next in folder (wrapping),
    //   auto-play next       → existing sequential behaviour.
    if (e.ended && !_inTests) {
      if (_sleepAtEnd) {
        _sleepAtEnd = false;
      } else if (_repeat == LoopMode.one) {
        _restartForRepeatOne();
      } else if (!_autoPlayFired) {
        _autoPlayFired = true;
        if (_repeat == LoopMode.all || _shuffle) {
          _advancePlayback(wrap: _repeat == LoopMode.all);
        } else {
          _maybeAutoPlayNext();
        }
      }
    }

    // Resume bookmark: persist every ~5s while playing, and immediately when
    // playback pauses/stops. A finished video keeps its bookmark - the details
    // screen shows the replay icon when the user navigates back.
    if (e.ended) {
      // No-op: resume persists for the details screen replay icon.
    } else {
      final now = DateTime.now();
      if (_playing &&
          !_buffering &&
          !_dragging &&
          now.difference(_lastResumeSave) >= const Duration(seconds: 5)) {
        _lastResumeSave = now;
        _saveResume(_position);
      } else if (wasPlaying && !_playing) {
        _saveResume(_position);
      }
    }

    if (wasPlaying != _playing || wasBuffering != _buffering) {
      _syncControlsForPlaybackState();
    }
    // Per-series subtitle preference (quick win #22): wins over the reading
    // language when the user picked a subtitle on an earlier episode.
    if (!_seriesSubtitleRestoreTried &&
        e.subtitleTracks.isNotEmpty &&
        e.selectedSubtitleTrack < 0) {
      _seriesSubtitleRestoreTried = true;
      final pref = _pendingSeriesSubtitlePref;
      if (pref != null) {
        final idx = matchTrackIndex(
          e.subtitleTracks
              .map((t) => TrackInfo(
                    index: t.index,
                    language: t.language,
                    codecs: t.codecs,
                    label: t.label,
                    isDefault: t.selected,
                  ))
              .toList(),
          pref,
        );
        if (idx != null) {
          _readingAutoSelected = true;
          _exo?.selectSubtitleTrack(idx);
        }
      }
    }
    // Reading language auto-select (pick track matching pref when nothing selected).
    if (!_readingAutoSelected && e.subtitleTracks.isNotEmpty && e.selectedSubtitleTrack < 0) {
      _readingAutoSelected = true;
      Future.microtask(() => _maybeAutoSelectReading(e.subtitleTracks));
    }
    // Auto-fetch online subtitles once per video when no tracks exist.
    if (!_autoFetchFired && e.state == _nativeStateReady && _subtitleTracks.isEmpty && e.subtitleTracks.isEmpty) {
      // Fire-and-forget; handle async outside setState.
      Future.microtask(() => _maybeAutoFetchSubs());
    }
    _updateSkipPill();
    if (mounted) setState(() {});
  }

  Future<void> _maybeAutoPlayNext() async {
    try {
      if (!await isAutoPlayNextEnabled()) return;
    } catch (_) {
      return;
    }
    final next = await _pickNextVideo(wrap: false);
    if (next == null || !mounted) return;
    // Small grace period so the user sees the ended state and can cancel
    // via back. If the screen is popped in that window, `mounted` is false.
    await Future.delayed(const Duration(seconds: 3));
    if (!mounted) return;
    // Verify we're still in the ended state (user didn't seek/replay).
    if (!_completed) return;
    if (_mpvReady) {
      await _reloadMpv(next, 0);
      return;
    }
    _current = next;
    if (mounted) setState(() => _error = null);
    await _openCurrent();
  }

  /// Repeat one: replay the current file from the start. Android loops
  /// natively via `setRepeatMode` (no ended event ever fires); this Dart
  /// path covers iOS (AetherEngine parks in `.ended`, and play-after-ended
  /// reloads the session) and acts as the fallback everywhere.
  void _restartForRepeatOne() {
    if (_mpvReady) {
      unawaited(_mpvSeek(Duration.zero));
      unawaited(_mpvPlayer?.play());
    } else {
      _exo?.seekTo(Duration.zero);
      _exo?.play();
    }
  }

  /// Arms (or cancels) the sleep timer. A null [duration] with [endOfVideo]
  /// set arms the "stop after this video" variant; both null cancels.
  void _setSleepTimer({Duration? duration, bool endOfVideo = false}) {
    _sleepTicker?.cancel();
    _sleepTicker = null;
    _sleepUntil = null;
    _sleepOption = null;
    _sleepAtEnd = false;
    if (endOfVideo) {
      _sleepAtEnd = true;
    } else if (duration != null && duration > Duration.zero) {
      _sleepOption = duration;
      _sleepUntil = DateTime.now().add(duration);
      _sleepTicker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        final left = _sleepUntil?.difference(DateTime.now());
        if (left == null || left <= Duration.zero) {
          _fireSleepTimer();
        } else if (_sleepUntil != null) {
          setState(() {}); // refresh the countdown label
          _sheetSetSheet?.call(() {}); // keep the open sheet's countdown live
        }
      });
    }
    if (mounted) setState(() {});
    _sheetSetSheet?.call(() {});
  }

  void _fireSleepTimer() {
    _sleepTicker?.cancel();
    _sleepTicker = null;
    _sleepUntil = null;
    _sleepOption = null;
    _sleepAtEnd = false;
    final mpv = _mpvPlayer;
    if (_mpvReady && mpv != null) {
      unawaited(mpv.pause());
    } else {
      _exo?.pause();
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.of(context).playerSleepTimerFinished),
          duration: Duration(seconds: 3),
        ),
      );
      setState(() {});
    }
    _sheetSetSheet?.call(() {});
  }

  /// "12:34" remaining, or null when no minute-based timer is armed.
  String? get _sleepCountdown {
    final until = _sleepUntil;
    if (until == null) return null;
    final left = until.difference(DateTime.now());
    if (left <= Duration.zero) return '0:00';
    final m = left.inMinutes;
    final s = left.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  /// Repeat-all / shuffle advance: pick the next video from the same folder
  /// (wrapping at the end when repeating) and open it. A single-video folder
  /// loops the file itself.
  Future<void> _advancePlayback({required bool wrap}) async {
    final next = await _pickNextVideo(wrap: wrap);
    if (!mounted) return;
    // Grace period, same rationale as auto-play-next.
    await Future.delayed(const Duration(seconds: 2));
    if (!mounted || !_completed) return;
    if (_mpvReady) {
      await _reloadMpv(next ?? _current, 0);
      return;
    }
    _current = next ?? _current; // null → single-video folder: loop it
    setState(() => _error = null);
    await _openCurrent();
  }

  /// Picks the next video from the current folder honouring shuffle and
  /// wrap. Returns null when there is nothing to advance to (end of a
  /// non-wrapping sequence, or listing unavailable).
  Future<VideoItem?> _pickNextVideo({required bool wrap}) async {
    final siblings = await _orderedSiblings();
    if (siblings == null || siblings.length < 2) {
      // Single-file folder: repeat all means replay the same file.
      return (wrap && siblings != null && siblings.length == 1) ? siblings.first : null;
    }
    final cur = _current;
    final idx = siblings.indexWhere(
      (v) => v.path == cur.path && v.uri == cur.uri,
    );
    final nextIdx = nextPlaybackIndex(
      idx < 0 ? 0 : idx,
      siblings.length,
      wrap: wrap,
      shuffle: _shuffle,
    );
    if (nextIdx == null || nextIdx == idx) return null;
    return siblings[nextIdx];
  }

  /// Loads the sibling snapshot the transport row's episode buttons read
  /// (issue #77): total count plus the current file's index in playback
  /// order. Fire-and-forget - a slow or dead listing must never delay
  /// playback; the buttons simply stay hidden until it answers.
  void _loadSiblingSnapshot() {
    if (!mounted) return;
    setState(() {
      _siblingCount = null;
      _siblingsIndex = null;
    });
    unawaited(_orderedSiblings().then((s) {
      if (!mounted) return;
      final cur = _current;
      final idx = (s == null || s.length < 2)
          ? -1
          : s.indexWhere((v) => v.path == cur.path && v.uri == cur.uri);
      setState(() {
        _siblingCount = s?.length;
        _siblingsIndex = idx >= 0 ? idx : null;
      });
    }));
  }

  /// Manual previous/next TRACK (the audio-only transport row's skip
  /// buttons). Sequential in folder order, wrapping at
  /// both ends - shuffle only affects auto-advance, a manual skip is always
  /// the neighbour. Returns null when there is nothing to move to. Manual
  /// EPISODE skips (issue #77) pass `wrap: false` so the ends dim instead
  /// of looping.
  Future<VideoItem?> _pickSibling(int delta, {bool wrap = true}) async {
    final siblings = await _orderedSiblings();
    if (siblings == null || siblings.length < 2) return null;
    final cur = _current;
    final idx = siblings.indexWhere(
      (v) => v.path == cur.path && v.uri == cur.uri,
    );
    if (idx < 0) return null;
    final nextIdx = delta > 0
        ? nextPlaybackIndex(idx, siblings.length, wrap: wrap, shuffle: false)
        : (idx - 1 < 0 ? (wrap ? siblings.length - 1 : null) : idx - 1);
    if (nextIdx == null || nextIdx == idx) return null;
    return siblings[nextIdx];
  }

  /// Opens a sibling picked by [_pickSibling] (manual track skip - no grace
  /// delay, unlike the auto-advance path which waits 2 s at the end).
  Future<void> _playSibling(VideoItem next) async {
    if (_mpvReady) {
      await _reloadMpv(next, 0);
      return;
    }
    _current = next;
    setState(() => _error = null);
    await _openCurrent();
  }

  /// Shuffle toggle button (audio transport row) - same store as the ⋮
  /// sheet's switch.
  void _toggleShuffleButton() {
    setState(() => _shuffle = !_shuffle);
    if (!_inTests) PlaybackModesStore.saveShuffle(_shuffle);
  }

  /// Repeat cycle button (audio transport row) - off -> one -> all -> off,
  /// applied to the live engine exactly like the ⋮ sheet rows.
  void _cycleRepeatButton() {
    final next = switch (_repeat) {
      LoopMode.off => LoopMode.one,
      LoopMode.one => LoopMode.all,
      LoopMode.all => LoopMode.off,
    };
    setState(() => _repeat = next);
    if (!_mpvReady) {
      _exo?.setRepeatMode(next.index);
    }
    if (!_inTests) PlaybackModesStore.saveRepeat(next);
  }

  /// Lists the current folder's videos in playback order (season/episode
  /// aware when the folder looks episodic, else alphabetical). Returns null
  /// when the current video isn't in a listable file folder. Jellyfin
  /// folders aren't listed here yet (auto-play stays sequential-only there).
  Future<List<VideoItem>?> _orderedSiblings() async {
    final cur = _current;
    // Local / SMB file folders (path or content:// handled via FileBrowser).
    final p = cur.path;
    if (p != null && p.isNotEmpty) {
      final parent = _parentDir(p);
      if (parent == null) return null;
      try {
        final entries = await FileBrowserService.instance.listDirectory(parent);
        final videos = entries.where((e) => !e.isDirectory).toList();
        if (videos.isEmpty) return null;
        // Prefer season/episode ordering when the folder looks episodic.
        final episodic = videos.any((e) => ParsedFileName.parse(e.name).isEpisode);
        if (episodic) {
          videos.sort((a, b) {
            final pa = ParsedFileName.parse(a.name);
            final pb = ParsedFileName.parse(b.name);
            final c = pa.season.compareTo(pb.season);
            if (c != 0) return c;
            final d = pa.episode.compareTo(pb.episode);
            if (d != 0) return d;
            return a.name.toLowerCase().compareTo(b.name.toLowerCase());
          });
        } else {
          videos.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        }
        return videos
            .map((e) {
              final isContent = e.path.startsWith('content://');
              final fi = extractFileInfo(e.name);
              return VideoItem(
                id: 'folder_next_${e.path.hashCode}',
                title: e.name,
                path: isContent ? null : e.path,
                uri: isContent ? e.path : null,
                resumeKey: e.resumeKey,
                duration: Duration.zero,
                sizeBytes: e.size,
                videoCodec: fi.videoCodec,
                audioCodec: fi.audioCodec,
                audioChannels: fi.audioChannels,
                resolution: fi.resolution,
                hdrHint: fi.hdrHint,
              );
            })
            .toList();
      } catch (_) {
        return null;
      }
    }
    // Jellyfin: next playable in the same parent folder.
    if (cur.jellyfinItemId != null && cur.jellyfinServerId != null) {
      try {
        final client = JellyfinClient();
        final server = await client.serverForUrl(cur.jellyfinServerId!);
        JellyfinServer? resolved = server;
        if (resolved == null) {
          final servers = await client.loadServers();
          try {
            resolved = servers.firstWhere((s) => s.urlHost == cur.jellyfinServerId);
          } catch (_) {
            resolved = null;
          }
        }
        if (resolved == null) return null;
        // Fetch the current item to learn its ParentId, then list siblings.
        final item = await client.getItem(resolved, cur.jellyfinItemId!);
        final parentId = item?.parentId;
        if (parentId == null || parentId.isEmpty) return null;
        final siblings = await client.getItems(resolved, parentId);
        final playable = siblings.where((e) => e.isPlayable).toList();
        if (playable.isEmpty) return null;
        final episodic = playable.any((e) => e.parentIndexNumber != null && e.indexNumber != null);
        if (episodic) {
          playable.sort((a, b) {
            final c = (a.parentIndexNumber ?? 0).compareTo(b.parentIndexNumber ?? 0);
            if (c != 0) return c;
            final d = (a.indexNumber ?? 0).compareTo(b.indexNumber ?? 0);
            if (d != 0) return d;
            return a.name.toLowerCase().compareTo(b.name.toLowerCase());
          });
        } else {
          playable.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        }
        return playable.map((e) => client.videoItem(resolved!, e)).toList();
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  String? _parentDir(String path) {
    // Handles both `/storage/.../Show/S01E01.mkv` and `tree:<id>/Show/...`
    // synthetic paths used for SAF bookmark trees.
    final idx = path.lastIndexOf('/');
    if (idx <= 0) return null;
    return path.substring(0, idx);
  }

  /// Keeps the controls visible while paused or buffering, and starts the
  /// auto-hide countdown only while playing. In picture-in-picture the
  /// floating window always shows ONLY the video - never reveal anything
  /// (a paused/ended pip would otherwise pop the whole control UI into the
  /// tiny window).
  void _syncControlsForPlaybackState() {
    if (_inPip) {
      _hideTimer?.cancel();
      _controlsVisible = false;
      return;
    }
    if (_playing && !_buffering) {
      _restartHideTimer();
    } else {
      _hideTimer?.cancel();
      _controlsVisible = true;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Persist the position when the app goes to the background or is killed,
    // so "continue where I stopped" works even if playback was mid-way.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      // Query the native player's ACTUAL position - the Dart-side _position
      // can be stale if no events fired since the last pause.
      _persistPositionOnBackground();
    }
    // Background playback: audio KEEPS PLAYING when the app is backgrounded
    // or the screen locks - that's the MediaSession + foreground-service
    // feature (Android) / background-audio mode (iOS). We only bookmark the
    // position above; on resume, media that the OS destroyed is reopened.
    if (state == AppLifecycleState.resumed) {
      // Force a rebuild so Flutter recalculates the platform view's frame
      // with the post-unlock screen dimensions - prevents the stretched /
      // wrong-aspect-ratio flash on iOS when the device wakes.
      if (mounted) setState(() {});
      _reopenAfterBackground();
    }
  }

  /// Save the current position to prefs on background. Queries the native
  /// player for the real position (not the Dart-side `_position` which can be
  /// stale when paused). Falls back to `_position` when the native query fails.
  Future<void> _persistPositionOnBackground() async {
    Duration pos = _position;
    // Media3: query the native player's live position.
    final exo = _exo;
    if (exo != null) {
      try {
        final state = await exo.getState();
        if (state != null && state.positionMs > 0) {
          pos = Duration(milliseconds: state.positionMs);
          _position = pos; // sync Dart-side too
        }
      } catch (_) {}
    }
    // MPV: query the mpv player's live position.
    final mpv = _mpvPlayer;
    if (mpv != null && _mpvActive) {
      try {
        // player.stream.position is the live position from media_kit.
        final mpvPos = mpv.state.position;
        if (mpvPos > Duration.zero) {
          pos = mpvPos;
          _position = pos; // sync Dart-side too
        }
      } catch (_) {}
    }
    _saveResume(pos);
  }

  /// Media3 `Player.STATE_IDLE`: the native player lost its media (e.g. the
  /// platform view was recreated while the device was locked).
  static const int _nativeStateIdle = 1;

  /// Media3 `Player.STATE_READY`: media is open and metadata is known -
  /// the per-open format-chip flash fires on the first of these.
  static const int _nativeStateReady = 3;

  /// After returning to the foreground, verify the native player still has
  /// the media loaded. Android may destroy the video surface while locked and
  /// even recreate the whole platform view (a fresh ExoPlayer, reset to
  /// IDLE); if the media is gone, reopen from the saved resume position.
  /// When playback survived the background (the normal case now that audio
  /// keeps playing), it is left untouched - a user-paused player stays
  /// paused instead of being force-played.
  Future<void> _reopenAfterBackground() async {
    // --- Media3 path ---
    final exo = _exo;
    if (exo != null && !_mpvActive) {
      // Give the surface / platform view a moment to be recreated on resume.
      await Future<void>.delayed(const Duration(milliseconds: 400));
      if (!mounted || _exo != exo) return;
      var state = await exo.getState();
      if (!mounted) return;
      if (state == null) {
        // Platform view not attached yet; retry once before giving up.
        await Future<void>.delayed(const Duration(milliseconds: 600));
        if (!mounted) return;
        state = await exo.getState();
        if (!mounted || state == null) return;
      }
      // Guard on media having been loaded (and not already finished) so a freshly
      // opened screen or an ended movie isn't spuriously reopened.
      if (state.state == _nativeStateIdle && _hadMedia && !_completed) {
        // `open` autoplays and re-applies the saved resume position.
        await _openCurrent();
      }
      return;
    }
    // --- MPV path ---
    // If MPV is active but the player / surface is gone, reopen from the
    // saved resume position (surface recreate on unlock).
    if (_mpvActive && _hadMedia && !_completed && !_inTests) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      if (!mounted) return;
      final mpvReady = _mpvSurface != null && _mpvPlayer != null;
      if (!mpvReady) {
        await _openCurrent();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    TmdService.instance.removeListener(_onTmdbChanged);
    // Leaving the player: the remote pointer comes back on the screen below.
    TvPointerController.instance.setVisible(true);
    _hideTimer?.cancel();
    _sleepTicker?.cancel();
    _swipeOverlayTimer?.cancel();
    _singleTapTimer?.cancel();
    _dtSeekTimer?.cancel();
    _chapterToastTimer?.cancel();
    _gestureSafetyWarningTimer?.cancel();
    _skipPillTimer?.cancel();
    _statsTimer?.cancel();
    _statsTimer = null;
    // Put the user's original decoder mode back if we forced software for the
    // current file's hardware-decoder failure.
    unawaited(_restoreDecoderOverride());
    _saveResume(_position);
    // End the Jellyfin server session at the final position (media-server sync).
    if (!_inTests) unawaited(_reportJellyfinStopped());
    _stopTranscodeJob();
    unawaited(_restoreSystemVolumeAfterSession());
    // Restore system brightness so it doesn't stick after the player closes.
    // Media3 writes window brightness via the ExoPlayer channel; MPV writes the
    // SAME window attribute via SystemControls (dreamplayer/system). On the MPV
    // path `_exo` is null, so without the SystemControls restore the override
    // sticks on the details screen and for the rest of the activity lifetime.
    if (Platform.isIOS && _iosOriginalBrightness >= 0) {
      _exo?.setBrightness(_iosOriginalBrightness);
    } else {
      _exo?.setBrightness(-1);
      // dreamplayer/system is Android-only (MainActivity); iOS has no channel.
      if (Platform.isAndroid) {
        unawaited(SystemControls.instance.setBrightness(-1));
      }
    }
    // Let the screen auto-lock again now that the player is closed (the
    // inverse of the setKeepScreenOn call in initState).
    unawaited(SystemControls.instance.setKeepScreenOn(false));
    _mpvBrightness = 1.0;
    _exoSub?.cancel();
    _exo?.dispose();
    for (final s in _mpvSubs) {
      s.cancel();
    }
    _mpvSpatialSub?.cancel();
    _mpvSpatialSub = null;
    _mpvSpatialSyncChain = null;
    _mpvAnime4kApplyChain = null;
    _mpvAnime4kEnabled = false;
    _mpvAnime4kApplied = false;
    _unobserveMpvAudioOutput();
    unawaited(SystemControls.instance.clearSpatialAudioStatus());
    ThermalMonitor.instance.removeListener(_onThermalChanged);
    ThermalMonitor.instance.stop();
    unawaited(_mpvPlayer?.dispose());
    unawaited(_stopMpvProxy());
    // Tear down the http(s) loopback bridge too - it holds a live upstream
    // connection, so it must not outlive the player.
    unawaited(_stopMpvHttpBridge());
    // Tell the native pip bridge the fallback engine is gone (clears its
    // auto-entry state) and drop the callbacks so a disposed screen is never
    // called back into.
    if (!_inTests) {
      unawaited(MpvPipService.instance.setState(active: false, playing: false));
    }
    MpvPipService.instance.clear();
    _mpvSurface?.dispose();
    _mpvSurface = null;
    _mpvPlayer = null;
    // Restore orientation + system UI. These are async platform calls that
    // cannot be awaited in dispose(). Using addPostFrameCallback ensures the
    // restore completes BEFORE the calling screen rebuilds - without this,
    // the details screen's Scaffold computes its layout with intermediate
    // MediaQuery data during the rotation transition, placing the bottom bar
    // at the top and potentially crashing.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      SystemChrome.setPreferredOrientations(DeviceOrientation.values);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    });
    _playerFocusScopeNode.dispose();
    _playPauseFocusNode.dispose();
    _seekBackFocusNode.dispose();
    super.dispose();
  }

  /// Reveals the controls (and restarts the auto-hide countdown).
  /// Keep the remote mouse pointer in step with the player controls: it hides
  /// when the controls auto-hide during playback and reappears with them.
  void _syncPointer() {
    TvPointerController.instance.setVisible(_controlsVisible && !_inPip);
  }

  void _showControls() {
    if (!mounted) return;
    // In picture-in-picture the floating window shows only the video.
    if (_inPip) return;
    final wasVisible = _controlsVisible;
    if (!_controlsVisible) {
      setState(() => _controlsVisible = true);
    }
    _syncPointer();
    _restartHideTimer();
    if (_isTv && !wasVisible) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _controlsVisible) {
          _transportDefaultFocusNode.requestFocus();
        }
      });
    }
  }

  /// Which transport button gets focus when the controls are revealed.
  ///
  /// Always the centre play/pause (user report 2026-12-10: with chapters it
  /// landed on the previous-chapter button and without them on the 10-second
  /// back button, and neither is where the eye goes when the controls appear).
  /// The skip buttons remain one D-pad press away either way.
  FocusNode get _transportDefaultFocusNode {
    // Chapters can arrive after the controls are already visible, so keep the
    // node the same request uses rather than re-deriving it per reveal.
    return _playPauseFocusNode;
  }

  void _restartHideTimer() {
    _hideTimer?.cancel();
    // Auto-hide on every platform (including TV) while playing - any remote
    // button press reveals the controls again.
    if (!_playing || _buffering || _dragging) return;
    _hideTimer = Timer(_autoHideAfter, () {
      if (mounted &&
          _controlsVisible &&
          _playing &&
          !_buffering &&
          !_dragging) {
        setState(() => _controlsVisible = false);
        _syncPointer();
      }
    });
  }

  void _onScreenTap() {
    if (_controlsVisible) {
      _hideTimer?.cancel();
      setState(() => _controlsVisible = false);
      _syncPointer();
    } else {
      _showControls();
    }
  }

  // ---- Double-tap seek (phones only; TV uses the D-pad buttons) ----

  /// Pending single-tap, fired only if no double-tap lands within the window.
  Timer? _singleTapTimer;
  int? _dtSeekSide; // -1 back, +1 forward
  Timer? _dtSeekTimer;

  void _onTapUp(TapUpDetails details) {
    // PiP window: taps do nothing - the floating video stays clean.
    if (_inPip) return;
    if (_isTv) {
      _onScreenTap();
      return;
    }
    if (_touchLocked) {
      // Locked: reveal the bars so the amber Unlock button is reachable.
      // This tap must not toggle play/pause nor hide the controls - without
      // it a locked player is unrecoverable once the auto-hide fires.
      if (!_controlsVisible) _showControls();
      return;
    }
    _singleTapTimer?.cancel();
    _singleTapTimer = Timer(const Duration(milliseconds: 260), _onScreenTap);
  }

  void _onDoubleTapDown(TapDownDetails details) {
    if (_isTv || !_backendReady || _touchLocked || _inPip) return;
    _singleTapTimer?.cancel();
    final w = MediaQuery.sizeOf(context).width;
    final forward = details.globalPosition.dx >= w / 2;
    _seekBy(Duration(seconds: forward ? 10 : -10));
    _dtSeekTimer?.cancel();
    _dtSeekTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _dtSeekSide = null);
    });
    setState(() => _dtSeekSide = forward ? 1 : -1);
  }

  // ---- Press-and-hold temporary 2x boost (issue #57, phones/tablets) ----
  //
  // Holding the picture raises playback to 2x; releasing restores whatever
  // speed the user had dialed in. _playbackSpeed is left UNTOUCHED, so the
  // more-sheet radio, the info chip and the persisted preference all keep
  // telling the truth - the hold is session state, never saved.
  //
  // A completed tap never collides with this: a tap frees the finger (the
  // recognizer delivers onTapUp on lift), and while the finger is still down
  // when the long-press deadline fires the tap recognizer has already lost
  // the arena, so lifting after a hold toggles nothing and seeks nothing.
  static const double _speedHoldRate = 2.0;
  bool _speedHoldActive = false;

  /// Applies a rate directly to whichever engine is live. The boosted rate
  /// is a parameter write only - it must never touch
  /// [PlaybackSpeedStore]/_playbackSpeed.
  void _applyHoldRate(double rate) {
    if (_mpvReady) {
      unawaited(_mpvPlayer?.setRate(rate));
    } else {
      _exo?.setSpeed(rate);
    }
  }

  Future<void> _onLongPressStart(LongPressStartDetails details) async {
    if (_isTv || !_backendReady || _touchLocked || _inPip) return;
    if (_speedHoldActive || !_playing) return;
    // Temporary 2x is still a non-1x speed change: a free iOS user answers
    // the paywall here (Android's gate is always a guaranteed no-op,
    // Entitlements.advanced = true).
    if (!await _gate()) return;
    if (!mounted || _speedHoldActive || !_playing) return;
    _speedHoldActive = true;
    _applyHoldRate(_speedHoldRate);
    setState(() {});
  }

  void _onLongPressEnd(LongPressEndDetails details) => _endSpeedHold();
  void _onLongPressCancel() => _endSpeedHold();

  /// Restores the user's previous speed and dismisses the badge. The stored
  /// _playbackSpeed IS the restore target - the hold never wrote anywhere.
  void _endSpeedHold() {
    if (!_speedHoldActive) return;
    _speedHoldActive = false;
    _applyHoldRate(_playbackSpeed);
    if (mounted) setState(() {});
  }

  // ---- Unified gesture handling (single-finger pan + two-finger pinch) ----
  //
  // A single GestureDetector can't own vertical + horizontal + scale
  // recognizers at once (the scale recognizer would be starved), so all
  // pointer movement flows through the scale recognizer and is routed by
  // pointer count: one finger = pan (vertical → brightness/volume, horizontal
  // → seek), two fingers = pinch-to-zoom.

  bool _panActive = false;
  _PanAxis? _panAxis;

  void _onScaleStart(ScaleStartDetails details) {
    if (_isTv || _touchLocked || _inPip) return;
    if (details.pointerCount >= 2) {
      _pinchBaseScale = _zoomScale;
      _hideTimer?.cancel();
      return;
    }
    _panActive = true;
    _panAxis = null;
    _hideTimer?.cancel();
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    if (_isTv || _touchLocked || _inPip) return;
    if (details.pointerCount >= 2) {
      if (!_backendReady) return;
      final next = (_pinchBaseScale * details.scale).clamp(1.0, 3.0);
      if ((next - _zoomScale).abs() < 0.01) return;
      setState(() {
        _zoomScale = next;
        if (_mpvReady) _mpvZoomScale = next;
      });
      if (_mpvReady) return;
      _exo?.setZoom(next);
      return;
    }
    if (!_panActive) return;
    final delta = details.focalPointDelta;
    if (_panAxis == null) {
      if (delta.dx.abs() < 4 && delta.dy.abs() < 4) return;
      _panAxis = delta.dx.abs() > delta.dy.abs()
          ? _PanAxis.horizontal
          : _PanAxis.vertical;
      if (_panAxis == _PanAxis.vertical) {
        _startSwipe(details.focalPoint);
      } else {
        _startSeek();
      }
      return;
    }
    if (_panAxis == _PanAxis.vertical) {
      _updateSwipe(delta.dy);
    } else {
      _updateSeek(delta.dx);
    }
  }

  void _onScaleEnd(ScaleEndDetails details) {
    if (_isTv || _touchLocked || _inPip) return;
    if (details.pointerCount >= 2) {
      _restartHideTimer();
      return;
    }
    if (_panAxis == _PanAxis.vertical) {
      _endSwipe();
    } else if (_panAxis == _PanAxis.horizontal) {
      _endSeek();
    }
    _panActive = false;
    _panAxis = null;
    _restartHideTimer();
  }

  // ---- Swipe gesture (brightness / volume) ----

  void _startSwipe(Offset focal) {
    if (!_swipeEnabled) return;
    final w = MediaQuery.sizeOf(context).width;
    _swipeType = focal.dx < w / 2 ? _SwipeType.brightness : _SwipeType.volume;
    _lastSwipeType = _swipeType;
    _swipeGestureActive = true;
    _swipeBase = 0;
    _swipeDragDelta = 0;
    _swipeCurrentValue = 0;
    _hideTimer?.cancel();
    setState(() => _controlsVisible = false);
    // Seed from the LIVE platform value so the swipe starts exactly where
    // the system is - never from a stale init-time snapshot.
    _syncSwipeBase();
  }

  /// Fetches the current brightness/volume from the platform and makes it the
  /// gesture's base value. Buffered deltas are applied as soon as it arrives.
  Future<void> _syncSwipeBase() async {
    if (_swipeType == null || !_swipeGestureActive) return;
    if (_mpvReady) {
      // MPV has no ExoPlayerController - the gesture must target the OS
      // directly through the engine-agnostic `dreamplayer/system` channel.
      final current = _swipeType == _SwipeType.brightness
          ? await SystemControls.instance.getBrightness()
          : await SystemControls.instance.getSystemVolume();
      if (!mounted || !_swipeGestureActive) return;
      setState(() {
        _swipeBase = swipeStartBase(
          isVolume: _swipeType == _SwipeType.volume,
          platformValue: current,
          boost: _audioBoost,
          boostEnabled: _volumeBoostEnabled,
        );
        _applySwipeValue();
      });
      return;
    }
    final exo = _exo;
    if (exo == null) return;
    try {
      final current = _swipeType == _SwipeType.brightness
          ? await exo.getBrightness()
          : await exo.getSystemVolume();
      if (!mounted || !_swipeGestureActive) return;
      setState(() {
        _swipeBase = swipeStartBase(
          isVolume: _swipeType == _SwipeType.volume,
          platformValue: current,
          boost: _audioBoost,
          boostEnabled: _volumeBoostEnabled,
        );
        _applySwipeValue();
      });
    } catch (_) {
      // Platform read failed; fall back to applying buffered deltas from 0.
if (mounted) setState(_applySwipeValue);
    }
  }

  /// Puts the system volume back where it was before this video opened.
  ///
  /// The volume gesture spans 0-200%, so pushing past 100% drags the OS volume
  /// to max on the way. That must not outlive the session - the user asked for
  /// volume to be video-scoped, not a device-wide side effect.
  ///
  /// Skipped when the last value the gesture pushed is no longer what is set,
  /// because that means the volume was changed from outside the player while
  /// watching and overwriting it would lose a deliberate change.
  Future<void> _restoreSystemVolumeAfterSession() async {
    final original = _systemVolumeAtOpen;
    final pushed = _lastPushedSystemVolume;
    _systemVolumeAtOpen = null;
    _lastPushedSystemVolume = null;
    if (original == null || pushed == null) return;
    if (!Platform.isAndroid) return;
    try {
      final current = await SystemControls.instance.getSystemVolume();
      if ((current - pushed).abs() > 0.02) {
        debugPrint('volume: system volume changed outside the player '
            '($pushed -> $current), not restoring $original');
        return;
      }
      await SystemControls.instance.setSystemVolume(original);
      debugPrint('volume: restored system volume to '
          '${(original * 100).round()}% (was left at '
          '${(pushed * 100).round()}%)');
    } catch (e) {
      debugPrint('volume: could not restore system volume: $e');
    }
  }

  /// Computes base + accumulated delta, updates the overlay, and pushes the
  /// result to the OS. Media3 routes through its own ExoPlayerController
  /// channel; MPV routes through the engine-agnostic `SystemControls`.
  void _applySwipeValue() {
    final isVolume = _swipeType == _SwipeType.volume;
    // Brightness keeps its own 0-1 scale; volume gains a 0-2 scale so the
    // gesture can travel past 100% into boost when that is enabled.
    final next = (_swipeBase + _swipeDragDelta).clamp(
      0.0,
      isVolume ? volumeCeiling(boostEnabled: _volumeBoostEnabled) : 1.0,
    );
    _swipeCurrentValue = next;
    if (_swipeType == _SwipeType.brightness) {
      if (_mpvReady) {
        // Persist locally so the gesture's own overlay can show the level
        // even though the OS brightness is what actually changes. The
        // black-on-texture overlay stays as a visual feedback only.
        setState(() => _mpvBrightness = next);
        unawaited(SystemControls.instance.setBrightness(next));
      } else {
        _exo?.setBrightness(next);
      }
    } else if (isVolume) {
      // One split, used by both engines, so the OS volume and the engine
      // boost can never drift apart (#41: they used to, which is exactly how
      // "boost works until I touch volume" happened).
      final split = splitVolume(next, boostEnabled: _volumeBoostEnabled);
      final boostChanged = split.boost != _audioBoost;
      final systemChanged = _lastPushedSystemVolume != split.system;
      _audioBoost = split.boost;
      _lastPushedSystemVolume = split.system;
      if (_mpvReady) {
        // System volume on the mpv fallback too - same UX as Media3.
        if (systemChanged) {
          unawaited(SystemControls.instance.setSystemVolume(split.system));
        }
        unawaited(_applyMpvVolume(baseFraction: split.system));
      } else {
        // The system volume is pinned at max once the gesture passes 100%,
        // so re-pushing it on every increment is pure churn (iOS drives the
        // MPVolumeView slider, which is audible while it moves).
        if (systemChanged) _exo?.setSystemVolume(split.system);
        // Android's boost is a PCM gain - it applies live. iOS has no boost
        // at all (the engine DSP would rebuild the audio session at the
        // playhead, i.e. reload the video), so this only ever runs on
        // Android.
        if (boostChanged) _exo?.setAudioBoost(split.boost);
      }
    }
  }

  /// The transient warning pill shown above the gesture overlay when the
  /// gesture crosses a risky threshold.
  Widget _buildGestureSafetyWarning() =>
      GestureWarningPill(message: _gestureSafetyWarning ?? '');

  /// Vertical slider shown on the side opposite the gesture, so a left-side
  /// brightness swipe renders it on the right edge, a right-side
  /// volume swipe on the left edge. Fully transparent - no fill, no outline -
  /// so nothing blocks the view. A semi-transparent black fill and an
  /// accent-coloured fill grow from the bottom; icon + percentage on top.
  /// Sized relative to the VIDEO content rect (BoxFit.contain), not the full
  /// screen: in portrait the letterboxed video is much shorter than the
  /// screen, so a screen-relative slider would look oversized; in landscape
  /// the video fills the height and the slider scales with it.
  Widget _buildGestureSlider() {
    final isVolume = _swipeType == _SwipeType.volume;
    final ceiling = isVolume
        ? volumeCeiling(boostEnabled: _volumeBoostEnabled)
        : 1.0;
    final value = (_swipeCurrentValue / ceiling).clamp(0.0, 1.0);
    final pct = (_swipeCurrentValue * 100).round();
    final accent = Theme.of(context).colorScheme.primary;

    // Video content rect height (BoxFit.contain). Falls back to the full
    // screen height when the video dimensions are not known yet.
    final sw = MediaQuery.sizeOf(context).width;
    final sh = MediaQuery.sizeOf(context).height;
    double videoContentH = sh;
    if (_videoW > 0 && _videoH > 0 && sw > 0 && sh > 0) {
      final videoAspect = _videoW / _videoH;
      final containerAspect = sw / sh;
      videoContentH = videoAspect > containerAspect ? sw / videoAspect : sh;
    } else if (_isAudioOnly && sw > 0 && sh > 0) {
      // Audio-only: no video size - size the slider like a 16:9-letterboxed
      // video in portrait (same look as Media3 portrait), not full-screen
      // height (which maxed the bar at 210px) - user report 2026-11-29.
      videoContentH = math.min(sh, sw * 9 / 16);
    }
    // ~42% of the video height, clamped so it stays small in portrait
    // (short letterboxed video) and compact in landscape.
    final sliderH = (videoContentH * 0.42).clamp(100.0, 210.0);
    const sliderW = 36.0;
    const fillW = 20.0;

    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Container(
        width: sliderW,
        height: sliderH,
        decoration: BoxDecoration(
          // Semi-transparent black fill - visible enough to read the level
          // bar against any frame, dark enough not to fight the video.
          color: Colors.black.withValues(alpha: 0.45),
        ),
        child: Column(
          children: [
            // Icon + percentage at the top.
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isVolume ? Icons.volume_up : Icons.brightness_6,
                    color: Colors.white,
                    size: 22,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$pct%',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            // Track - fills from the bottom with the accent colour.
            Expanded(
              child: Container(
                width: fillW,
                decoration: BoxDecoration(
                  color: Colors.white12,
                  borderRadius: BorderRadius.circular(fillW / 2),
                ),
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: FractionallySizedBox(
                    heightFactor: value,
                    child: Container(
                      decoration: BoxDecoration(
                        color: accent,
                        borderRadius: BorderRadius.circular(fillW / 2),
                        boxShadow: [
                          BoxShadow(
                            color: accent.withValues(alpha: 0.45),
                            blurRadius: 8,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  void _updateSwipe(double dy) {
    if (_swipeType == null || !_swipeGestureActive) return;
    _swipeDragDelta += -dy / (MediaQuery.sizeOf(context).height * 0.7);
    final previous = _swipeCurrentValue;
    setState(_applySwipeValue);
    _checkGestureSafety(previous, _swipeCurrentValue);
  }

  /// Flashes the one-off safety warning when the gesture crosses a risky
  /// threshold (volume above 100%, or brightness at full).
  ///
  /// The check lives in the drag update, not in `_applySwipeValue`, because
  /// `_applySwipeValue` also runs when the gesture BASE is seeded: a gesture
  /// that starts while the boost is already engaged would otherwise read as a
  /// fresh crossing and warn for a threshold the user crossed long ago.
  void _checkGestureSafety(double previous, double next) {
    // Brightness gestures never warn - only volume above 100% does.
    if (_swipeType == _SwipeType.brightness) return;
    final warning = gestureSafetyWarning(
      isVolume: _swipeType == _SwipeType.volume,
      previous: previous,
      next: next,
    );
    if (warning == GestureSafetyWarning.none) return;
    final l10n = AppLocalizations.of(context);
    final message = switch (warning) {
      GestureSafetyWarning.volumeAboveNormal =>
        l10n.playerVolumeBoostWarning,
      GestureSafetyWarning.brightnessHigh =>
        l10n.playerBrightnessBatteryWarning,
      GestureSafetyWarning.none => null,
    };
    if (message == null) return;
    _gestureSafetyWarningTimer?.cancel();
    setState(() => _gestureSafetyWarning = message);
    _gestureSafetyWarningTimer = Timer(const Duration(milliseconds: 2600), () {
      if (mounted) setState(() => _gestureSafetyWarning = null);
    });
  }

  void _endSwipe() {
    if (_swipeType == null) return;
    // active flag stops further updates/platform pushes.
    _swipeGestureActive = false;
    _swipeOverlayTimer?.cancel();
    _swipeOverlayTimer = Timer(const Duration(milliseconds: 800), () {
      if (mounted && !_swipeGestureActive) {
        setState(() => _swipeType = null);
      }
    });
  }

  // MARK: Horizontal-swipe seek with frame preview

  void _startSeek() {
    if (!_swipeEnabled) return;
    final dur = _duration.inMilliseconds;
    if (dur <= 0) return;
    setState(() {
      _seekPreviewActive = true;
      _seekBaseMs = _position.inMilliseconds.clamp(0, dur);
      _seekDragPx = 0;
      _seekTargetMs = _seekBaseMs;
    });
    _hideTimer?.cancel();
  }

  void _updateSeek(double dx) {
    if (!_seekPreviewActive) return;
    final w = MediaQuery.sizeOf(context).width;
    final dur = _duration.inMilliseconds;
    if (dur <= 0 || w <= 0) return;
    _seekDragPx += dx;
    final seconds = (_seekDragPx / w) * _seekDragSpanSeconds;
    setState(() {
      _seekTargetMs = (_seekBaseMs + seconds * 1000).round().clamp(0, dur);
    });
  }

  void _endSeek() {
    if (!_seekPreviewActive) return;
    final targetMs = _seekTargetMs;
    setState(() => _seekPreviewActive = false);
    if ((targetMs - _position.inMilliseconds).abs() >= 500) {
      _seekBackend(Duration(milliseconds: targetMs));
    }
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    _syncOrientationFromPlatform();
  }

  /// Tracks the current orientation from the platform dispatcher's size. The
  /// player screen is always immersive, so this just keeps `_fullscreen` (the
  /// fullscreen-button icon) in sync with the device orientation.
  void _syncOrientationFromPlatform() {
    if (!mounted) return;
    final view = WidgetsBinding.instance.platformDispatcher.implicitView;
    if (view == null) return;
    _applyOrientation(view.physicalSize.width > view.physicalSize.height);
  }

  /// Tracks the current orientation. The player screen is always immersive, so
  /// rotation only re-lays-out (no system UI change) - this is what keeps the
  /// video from jittering mid-rotation.
  void _applyOrientation(bool landscape) {
    if (landscape == _lastLandscape) return;
    _lastLandscape = landscape;
    _fullscreen = landscape;
    if (mounted) setState(() {});
  }

  Future<void> _toggleFullscreen() async {
    if (_touchLocked) return;
    final enter = !_fullscreen;
    // Requests a SINGLE orientation per direction on purpose - see
    // fullscreenOrientations. Asking for both landscape (or all four) values
    // decodes to a `USER*` ActivityInfo constant, which Android honours only
    // while the user has rotation UNlocked. With rotation locked the button was
    // a no-op in both directions (issue #45).
    await SystemChrome.setPreferredOrientations(
      fullscreenOrientations(enter: enter),
    );
    _showControls();
  }

  String _audioTrackLabel(ExoAudioTrack t) {
    final label = t.label?.trim();
    final channels = t.channels > 0 ? channelsLabel(t.channels) : null;
    // Prefer the container-provided track name (e.g. "DTS-HD MA 5.1",
    // "English", "Commentary") when the file names its tracks; append the
    // channel count unless the name already carries it.
    if (label != null && label.isNotEmpty) {
      if (channels == null) return label;
      final hasChannels =
          label.contains(channels) || label.contains(t.channels.toString());
      return hasChannels ? label : '$label · $channels';
    }
    final lang = languageName(t.language);
    final codec = formatMedia3Audio(t.mime, t.codecs);
    return [
      if (lang.isNotEmpty) lang,
      if (codec != 'Unknown') codec,
      ?channels,
    ].join(' · ');
  }

  Future<void> _openAudioTrackSheet() async {
    if (_touchLocked) return;
    _showControls();
    if (_mpvReady) {
      await _openMpvAudioTrackSheet();
      return;
    }
    final tracks = _audioTracks;
    if (tracks.isEmpty) return;
    final selected = _selectedAudioTrackIndex;
    final choice = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.6,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(20, 16, 20, 4),
                child: Text(
                  'Audio tracks',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: tracks.length,
                  itemBuilder: (context, i) {
                    final t = tracks[i];
                    final isSelected = t.index == selected;
                    return _tvListTile(
                      leading: Icon(
                        isSelected ? Icons.check_circle : Icons.graphic_eq,
                        color: isSelected ? Colors.white : Colors.white54,
                      ),
                      title: Text(
                        _audioTrackLabel(t),
                        style: const TextStyle(color: Colors.white),
                      ),
                      subtitle: t.bitrate > 0
                          ? Text(
                              '${(t.bitrate / 1000).round()} kbps',
                              style: const TextStyle(color: Colors.white54),
                            )
                          : null,
                      onTap: () => Navigator.of(context).pop(t.index),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (choice != null && choice != selected) {
      // Native side switches the track; onTracksChanged re-emits with the new
      // codec/channels, which updates the top-bar audio chip automatically.
      //
      // Capture the live position FIRST. Switching audio on a progressive HTTP
      // stream (Jellyfin, WebDAV, plain http) makes Media3 re-initialise the
      // extractor, which surfaces as playback jumping back to 0. Re-seeking
      // once the switch settles keeps the viewer where they were. Local files
      // usually don't need it, but seeking to the same spot is a no-op there.
      var resumeFrom = _position;
      final exo = _exo;
      if (exo != null) {
        try {
          final state = await exo.getState();
          if (state != null && state.positionMs > 0) {
            resumeFrom = Duration(milliseconds: state.positionMs);
          }
        } catch (_) {}
      }
      _pendingTrackSwitchResume = resumeFrom;
      _selectedAudioTrackBeforeSwitch = selected;
      exo?.selectAudioTrack(choice);
      AudioTrackStore.save(_resumeKey, engine: 'media3', trackIndex: choice);
      final pickedAudio = _audioTracks.where((t) => t.index == choice).firstOrNull;
      _saveSeriesAudioPref(
        language: pickedAudio?.language,
        codecs: pickedAudio?.codecs,
        label: pickedAudio?.label,
      );
      // Safety net: if no tracks-changed event arrives (some containers don't
      // re-emit), restore the position anyway.
      Future<void>.delayed(const Duration(milliseconds: 1200), () {
        final pending = _pendingTrackSwitchResume;
        if (pending == null) return;
        _pendingTrackSwitchResume = null;
        _restoreAfterTrackSwitch(pending);
      });
    }
  }

  /// Seeks back to [position] after an audio-track switch reset playback to
  /// the start, without fighting the user if they scrubbed in the meantime.
  Future<void> _restoreAfterTrackSwitch(Duration position) async {
    if (!mounted) return;
    final exo = _exo;
    if (exo == null) return;
    // Ignore anything too close to the start: that's likely a genuine
    // "go to the beginning" rather than a track-switch reset.
    if (position < const Duration(seconds: 2)) return;
    try {
      final state = await exo.getState();
      if (!mounted || state == null) return;
      // Only correct it if the player really did jump back; if the user has
      // already moved on, leave them alone.
      if (state.positionMs > position.inMilliseconds + 5000) return;
      await exo.seekTo(position);
      if (mounted) setState(() => _position = position);
    } catch (_) {}
  }

  /// Audio-track picker for the mpv fallback - identical UI to the Media3
  /// variant, backed by media_kit's `tracks` state + `setAudioTrack`.
  Future<void> _openMpvAudioTrackSheet() async {
    final player = _mpvPlayer;
    if (player == null) return;
    final all = _mpvTracks.audio;
    final tracks = all.where((t) => t.id != 'auto' && t.id != 'no').toList();
    if (tracks.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(AppLocalizations.of(context).playerNoAudioTracks)));
      return;
    }
    final selected = _mpvSelectedAudioId(tracks);
    final choice = await showModalBottomSheet<AudioTrack>(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.6,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(20, 16, 20, 4),
                child: Text(
                  'Audio tracks',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: tracks.length,
                  itemBuilder: (context, i) {
                    final t = tracks[i];
                    final isSelected = t.id == selected;
                    return _tvListTile(
                      leading: Icon(
                        isSelected ? Icons.check_circle : Icons.graphic_eq,
                        color: isSelected ? Colors.white : Colors.white54,
                      ),
                      title: Text(
                        _mpvAudioTrackLabel(t),
                        style: const TextStyle(color: Colors.white),
                      ),
                      subtitle: (t.bitrate ?? 0) > 0
                          ? Text(
                              '${(t.bitrate! / 1000).round()} kbps',
                              style: const TextStyle(color: Colors.white54),
                            )
                          : null,
                      onTap: () => Navigator.of(context).pop(t),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
      if (choice != null && choice.id != selected) {
        await player.setAudioTrack(choice);
        await AudioTrackStore.save(_resumeKey, engine: 'mpv', trackIndex: choice.id);
        _saveSeriesAudioPref(language: choice.language, codecs: choice.codec, label: choice.title);
        // Rebuild the audio chip immediately - don't wait for the next
        // `stream.track` event (the language badge reads the selected track).
        if (mounted) setState(() {});
      }
  }

  /// The audio-track id the mpv sheet should tick. mpv reports the current
  /// audio id as `auto` until a concrete track is selected, so a plain
  /// `state.track.audio.id` comparison ticks nothing even though a track IS
  /// playing. Prefer the container-default (what we pin at open), then the
  /// first real entry as last resort.
  String? _mpvSelectedAudioId(List<AudioTrack> tracks) {
    final id = _mpvPlayer?.state.track.audio.id;
    if (id != null && id != 'auto' && id != 'no') return id;
    for (final t in tracks) {
      if (t.isDefault == true) return t.id;
    }
    return tracks.isNotEmpty ? tracks.first.id : null;
  }

  String _mpvAudioTrackLabel(AudioTrack t) {
    final title = t.title?.trim();
    if (title != null && title.isNotEmpty) return title;
    final lang = languageName(t.language ?? '');
    final codec = (t.codec ?? '').toUpperCase();
    final ch = t.channelscount;
    return [
      if (lang.isNotEmpty) lang,
      if (codec.isNotEmpty) codec,
      if (ch != null && ch > 0) '$ch ch',
    ].join(' · ');
  }

  /// Subtitle picker for the mpv fallback - same sections as the Media3
  /// variant (downloaded / off / tracks / search online / load file), backed by
  /// media_kit tracks + `setSubtitleTrack` (incl. `SubtitleTrack.uri` for
  /// files picked/downloaded while the fallback is playing).
  Future<void> _openMpvSubtitleSheet() async {
    final player = _mpvPlayer;
    if (player == null) return;
    final tracks = _mpvTracks.subtitle
        .where((t) => t.id != 'no')
        .toList();
    // When mpv is in 'auto' mode, find the first REAL embedded track
    // (mpv auto-selects the first one); the 'auto' entry itself is not a
    // selectable subtitle track.
    final autoSelected = player.state.track.subtitle.id == 'auto'
        ? tracks
            .where((t) => !t.uri && t.id != 'no' && t.id != 'auto')
            .firstOrNull
        : null;
    final selectable = tracks.where((t) => t.id != 'auto').toList();
    const onlineSentinel = -3;
    const loadSentinel = -2;
    const downloadedBase = -10;
    const secondaryOff = 199;
    const secondaryBase = 200;
    final resumeKey = _current.resumeKey ?? _current.id;
    final downloaded = await DownloadedSubtitlesStore.loadForVideo(resumeKey);
    if (!mounted) return;
    final choice = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.7,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 8),
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(20, 16, 20, 4),
                child: Text(
                  AppLocalizations.of(context).playerSubtitles,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (downloaded.isNotEmpty) ...[
                Padding(
                  padding: EdgeInsets.fromLTRB(20, 8, 20, 4),
                  child: Text(AppLocalizations.of(context).playerDownloaded,
                      style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600)),
                ),
                for (var i = 0; i < downloaded.length; i++)
                  () {
                    final d = downloaded[i];
                    final isSelected = player.state.track.subtitle.uri &&
                        player.state.track.subtitle.id == d.path;
                    final displayName = meaningfulSubtitleFileName(
                      apiFileName: d.fileName,
                      language: d.language,
                      videoTitle: _current.title,
                    );
                    return _tvListTile(
                      leading: Icon(isSelected ? Icons.radio_button_checked : Icons.file_download_done, color: isSelected ? Colors.white : Colors.white70),
                      title: Text('${subtitleFileNameLabel(displayName)} · ${d.language.toUpperCase()}', style: const TextStyle(color: Colors.white)),
                      onTap: () => Navigator.of(sheetContext).pop(downloadedBase - i),
                    );
                  }(),
                const Divider(color: Colors.white12, height: 1),
              ],
              _tvListTile(
                leading: Icon(
                  player.state.track.subtitle.id == 'no'
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  color: player.state.track.subtitle.id == 'no'
                      ? Colors.white
                      : Colors.white54,
                ),
                title: Text(AppLocalizations.of(context).commonOff,
                    style: TextStyle(color: Colors.white)),
                onTap: () => Navigator.of(sheetContext).pop(-1),
              ),
              for (final t in tracks.where((t) => t.id != 'auto'))
                () {
                  final currentId = player.state.track.subtitle.id;
                  final isSelected = !t.uri &&
                      (currentId == t.id || t == autoSelected);
                  final title = t.title?.trim();
                  final lang = languageName(t.language ?? '');
                  return _tvListTile(
                    leading: Icon(
                      isSelected ? Icons.radio_button_checked : Icons.radio_button_off,
                      color: isSelected ? Colors.white : Colors.white54,
                    ),
                    title: Text(
                      [lang, if (title != null && title.isNotEmpty) title]
                          .where((s) => s.isNotEmpty)
                          .join(' · '),
                      style: const TextStyle(color: Colors.white),
                    ),
                      onTap: () => Navigator.of(sheetContext).pop(100 + tracks.indexOf(t)),
                    );
                  }(),
                if (selectable.length > 1) ...[
                 const Divider(color: Colors.white12, height: 1),
                 Padding(
                   padding: EdgeInsets.fromLTRB(20, 8, 20, 4),
                   child: Text(
                     AppLocalizations.of(context).playerSecondarySubtitleTop,
                     style: TextStyle(
                       color: Colors.white70,
                       fontSize: 12,
                       fontWeight: FontWeight.w600,
                     ),
                   ),
                 ),
                 _tvListTile(
                   leading: Icon(
                     _mpvSecondarySubId == null
                         ? Icons.radio_button_checked
                         : Icons.radio_button_off,
                     color: _mpvSecondarySubId == null
                         ? Colors.white
                         : Colors.white54,
                   ),
                   title: Text(
                     AppLocalizations.of(context).commonOff,
                     style: TextStyle(color: Colors.white),
                   ),
                   onTap: () => Navigator.of(sheetContext).pop(secondaryOff),
                 ),
                 for (final t in selectable)
                   () {
                     final isSelected = _mpvSecondarySubId == t.id;
                     final title = t.title?.trim();
                     final lang = languageName(t.language ?? '');
                     return _tvListTile(
                       leading: Icon(
                         isSelected
                             ? Icons.radio_button_checked
                             : Icons.radio_button_off,
                         color: isSelected ? Colors.white : Colors.white54,
                       ),
                       title: Text(
                         [lang, if (title != null && title.isNotEmpty) title]
                             .where((s) => s.isNotEmpty)
                             .join(' · '),
                         style: const TextStyle(color: Colors.white),
                       ),
                       onTap: () =>
                           Navigator.of(sheetContext).pop(secondaryBase + selectable.indexOf(t)),
                     );
                   }(),
               ],
               const Divider(color: Colors.white12, height: 1),
               _tvListTile(
                 leading: const Icon(Icons.language, color: Colors.white70),
                 title: Text(AppLocalizations.of(context).playerSearchOnlineSubs,
                    style: TextStyle(color: Colors.white)),
                onTap: () => Navigator.of(sheetContext).pop(onlineSentinel),
              ),
              _tvListTile(
                leading: const Icon(Icons.file_open, color: Colors.white70),
                title: Text(AppLocalizations.of(context).playerLoadSubtitleFile,
                    style: TextStyle(color: Colors.white)),
                onTap: () => Navigator.of(sheetContext).pop(loadSentinel),
              ),
            ],
          ),
        ),
      ),
    );
    if (choice == null) return;
    if (choice == onlineSentinel) {
      await _searchOnlineSubtitle(attachToMpv: true);
      return;
    }
    if (choice == loadSentinel) {
      await _pickAndLoadSubtitle(attachToMpv: true);
      return;
    }
    if (choice <= downloadedBase) {
      final idx = downloadedBase - choice;
      if (idx >= 0 && idx < downloaded.length) {
        final picked = downloaded[idx];
        _mpvSubtitleOn = true;
        await player.setSubtitleTrack(
          SubtitleTrack.uri(
            picked.path,
            title: picked.fileName,
            language: picked.language,
          ),
        );
          _saveSeriesSubtitlePref(language: picked.language);
      }
      return;
    }
    if (choice == secondaryOff) {
      await _setMpvSecondarySub(null);
      return;
    }
    if (choice >= secondaryBase) {
      final idx = choice - secondaryBase;
      if (idx >= 0 && idx < selectable.length) {
        await _setMpvSecondarySub(selectable[idx].id);
      }
      return;
    }
    final target = choice - 100;
    if (target >= 0 && target < tracks.length) {
      _mpvSubtitleOn = true;
      await player.setSubtitleTrack(tracks[target]);
      _saveSeriesSubtitlePref(language: tracks[target].language);
    } else if (choice == -1) {
      _mpvSubtitleOn = false;
      await player.setSubtitleTrack(SubtitleTrack.no());
    }
    setState(() {});
  }

  /// Read-only "Video info" sheet behind the top-bar ⓘ button. Surfaces
  /// every detail the chip row can show, plus the full source URL, live
  /// Read-only "Video info" sheet behind the top-bar ⓘ button. Surfaces
  /// the details the chip row can show, plus the full source URL, audio
  /// channel / sample-rate, chapter count, full decoder path, and file size.
  Future<void> _openVideoInfoSheet() async {
    if (_touchLocked) return;
    if (!mounted) return;
    _showControls();
    final video = _current;
    final l = AppLocalizations.of(context);
    // The audio probe runs at open but takes ~1 s over SMB/WebDAV (head
    // fetch) - if the sheet is opened before it lands, every probe-backed row
    // (Sample rate / Bit depth / Bit rate / tags) showed "Unknown". Re-run it
    // once so the sheet is complete (it no-ops fast when already loaded).
    if (_isAudioOnly && _audioProbe == null) {
      await _probeAudioFile(video);
    }
    // Resolve a few helpers outside the rows list to keep the literal tidy.
    final sourceLabel = _sourceLabel(video);
    final sourceUrl = (video.uri?.isNotEmpty == true)
        ? video.uri!
        : (video.path?.isNotEmpty == true ? video.path! : '');
    final fileSize = (video.sizeBytes ?? 0) > 0 ? _formatBytes(video.sizeBytes!) : null;
    // Pull live engine telemetry (fps / bitrate / sample rate) on demand for
    // the MediaInfo-style sheet. Media3 answers once via getStats(); MPV via
    // its property reads - both are best-effort and may return null.
    final rawStats = _mpvReady
        ? null
        : (_exo is ExoPlayerController
            ? await (_exo as ExoPlayerController).getStats()
            : null);
    final videoFps = rawStats != null
        ? doubleOrNullFieldNum(rawStats, 'videoFps')?.toDouble()
        : (await _mpvReadPropertyNumber('container-fps')) ??
            (await _mpvReadPropertyNumber('estimated-vf-fps'));
    final videoBitrateRaw = rawStats != null
        ? doubleOrNullFieldNum(rawStats, 'videoBitrate')
        : await _mpvReadPropertyNumber('video-bitrate');
    final audioBitrateRaw = rawStats != null
        ? doubleOrNullFieldNum(rawStats, 'audioBitrate')
        : await _mpvReadPropertyNumber('audio-bitrate');
    final videoBitrateKbps = videoBitrateRaw != null ? videoBitrateRaw / 1000.0 : null;
    final audioBitrateKbps = audioBitrateRaw != null ? audioBitrateRaw / 1000.0 : null;
    final audioSampleRateHz = rawStats != null
        ? doubleOrNullFieldNum(rawStats, 'audioSampleRate')?.round()
        : (await _mpvReadPropertyNumber('audio-params/samplerate'))?.round();
    final asr = audioSampleRateHz;
    final audioSampleRateText = asr != null && asr > 0
        ? '${(asr / 1000).toStringAsFixed(1)} kHz'
        : null;
    // For audio-only files the Title row is the EMBEDDED tag title (the file
    // name is already shown in File location) - one title only (user request
    // 2026-11-28: no duplicate file-name + tag title rows).
    final audioTagTitle =
        _isAudioOnly && (_audioProbe?.audioTitle?.isNotEmpty ?? false)
            ? _audioProbe!.audioTitle!
            : null;
    final rows = <({String label, String value})>[
      (label: l.playerTitle, value: audioTagTitle ?? video.title),
      (label: l.playerSource, value: sourceLabel),
      if (sourceUrl.isNotEmpty && sourceUrl != video.title)
        (label: l.playerUrl, value: sourceUrl),
      if (fileSize != null)
        (label: l.playerFileSize, value: fileSize),
      // Video-only rows are omitted for audio-only files - the sheet becomes
      // an "Audio info" sheet with audio properties only (user request
      // 2026-11-27).
      if (!_isAudioOnly && _resolutionInfoLabel != null)
        (label: l.playerResolution, value: _resolutionInfoLabel!),
      // Duration, from the probe / engine (MediaInfo shows it).
      if (_duration.inMilliseconds > 0)
        (label: l.playerInfoDuration, value: _formatDuration(_duration)),
      // HDR format.
      if (!_isAudioOnly)
        (
          label: l.settingsBadgeHdrLabel,
          value: _mpvReady
              ? _mpvHdrChipLabel
              : (_toneMappedToSdr ? 'Tone-mapped SDR · $_hdrLabel' : _hdrLabel),
        ),
      // Video codec (MediaInfo: Codec / Format).
      if (!_isAudioOnly && _videoCodecInfoLabel != null)
        (label: l.settingsBadgeVideoCodec, value: _videoCodecInfoLabel!),
      // Video frame rate + bitrate (MediaInfo: Frame rate / Bit rate).
      if (!_isAudioOnly && videoFps != null && videoFps > 0)
        (label: l.playerInfoVideoFps, value: formatFps(videoFps)),
      if (!_isAudioOnly && videoBitrateKbps != null && videoBitrateKbps > 0)
        (label: l.playerInfoVideoBitrate, value: formatBitrate(videoBitrateKbps)),
      // Video decoder (issue #71: MediaInfo-style HW/SW marker).
      if (!_isAudioOnly && _mpvReady)
        (
          label: l.playerInfoVideoDecoder,
          value: 'libmpv · ${_mpvHwdecMode == "no" ? "software" : _mpvHwdecMode == "mediacodec" ? "hardware" : _mpvHwdecMode == "mediacodec-copy" ? "hardware (copy)" : "hardware (auto)"}',
        ),
      if (!_isAudioOnly && !_mpvReady && _liveDecoderName != null)
        (
          label: l.playerInfoVideoDecoder,
          value: '$_liveDecoderName${(_isHwDecoder ?? true) ? " · hardware" : " · software"}',
        ),
      // Audio codec + language (MediaInfo: Format / Language).
      if (_audioInfoLabel != null || _liveAudioPassthrough)
        (
          label: l.playerInfoAudioCodec,
          value: _liveAudioPassthrough
              ? '${_audioInfoLabel ?? "Audio"} · Passthrough'
              : _audioInfoLabel!,
        ),
      // Audio channels (MediaInfo: Channel(s)). Just the label, e.g. "5.1"
      // or "7.1.4" - no redundant raw count.
      if ((_liveAudioChannelCount != null && _liveAudioChannelCount! > 0) ||
          (_mpvReady && _mpvAudioChannels != null))
        (
          label: l.playerInfoAudioChannels,
          value: channelsLabel(
              _mpvReady ? _mpvAudioChannels : _liveAudioChannelCount),
        ),
      // Audio bitrate + sample rate (MediaInfo: Bit rate / Sampling rate).
      // Skip when the engine reports 0 (unknown bitrate).
      if (audioBitrateKbps != null && audioBitrateKbps > 0)
        (label: l.playerInfoAudioBitrate, value: formatBitrate(audioBitrateKbps)),
      if (audioSampleRateText != null)
        (label: l.playerInfoAudioSampleRate, value: audioSampleRateText),
      // Audio decoder (issue #71).
      if (_statsAudioDecoderLine != null)
        (label: l.playerInfoAudioDecoder, value: _statsAudioDecoderLine!),

      // Audio-only files: an "Audio properties" block (user request
      // 2026-11-27): title/artist/album tags,
      // format/codec, sample rate, bitrate, channels, file location.
      if (_isAudioOnly) ...[
        // (Title row is the shared playerTitle row above, using the tag.)
        if (_audioProbe?.audioArtist case final a? when a.isNotEmpty)
          (label: l.playerInfoArtist, value: a),
        if (_audioProbe?.audioAlbum case final al? when al.isNotEmpty)
          (label: l.playerInfoAlbum, value: al),
        if (_hasLyrics)
          (label: l.playerInfoLyrics, value: _hasSyncedLyrics ? l.playerInfoSyncedLrc : l.playerInfoPlainText),
        if (_audioProbe != null) ...[
          (
            label: l.playerInfoFormatCodec,
            value: () {
              final name = video.path ?? video.uri ?? video.title;
              final dot = name.lastIndexOf('.');
              final ext =
                  dot > 0 ? name.substring(dot + 1).toUpperCase() : '';
              final codec = audioCodecName(_audioProbe!.audioMime ?? _liveAudioCodec);
              return ext.isEmpty
                  ? codec
                  : codec == 'Unknown'
                      ? ext
                      : '$ext ($codec)';
            }(),
          ),
        ],
        // Sample rate / bit depth / overall bitrate (user request 2026-12-03:
        // the "i" sheet must list them for audio files - these were dropped on
        // 2026-11-29 as "redundant", and the live-stats rows above do not
        // exist on the iOS engine). Probe first, live engine values as the
        // fallback, so the rows show on every platform/source.
        (
          label: l.playerInfoSampleRate,
          value: () {
            final r = _audioProbe?.audioSampleRate ?? audioSampleRateHz;
            if (r == null || r <= 0) return l.playerInfoUnknown;
            if (r >= 1000) {
              final khz = r / 1000;
              // 44100 -> "44.1 kHz", 48000 -> "48 kHz", 96000 -> "96 kHz"
              final decimals = r % 1000 == 0 ? 0 : 1;
              return '${khz.toStringAsFixed(decimals)} kHz';
            }
            return '$r Hz';
          }(),
        ),
        (
          label: l.playerInfoBitDepth,
          value: () {
            final b = _audioProbe?.audioBits;
            return b != null && b > 0 ? '$b-bit' : l.playerInfoUnknown;
          }(),
        ),
        (
          label: l.playerInfoBitRate,
          value: () {
            // 1. the probe's audio-track bitrate, 2. the probe's container
            // (overall) bitrate, 3. the live engine stat, 4. computed from
            // file size / duration - the average, and the source that works
            // where nothing else does (FLAC over SMB on iOS, WebDAV, Jellyfin).
            final probe = _audioProbe?.audioBitrate ?? _audioProbe?.bitrate;
            if (probe != null && probe > 0) return formatBitrate(probe / 1000.0);
            final live = audioBitrateKbps;
            if (live != null && live > 0) return formatBitrate(live);
            final size = video.sizeBytes ?? 0;
            // Duration: the engine value, falling back to the probe's (the
            // engine duration has not arrived yet in the first seconds of
            // buffering, which is when the row said "Unknown").
            final durMs = _duration.inMilliseconds > 0
                ? _duration.inMilliseconds
                : (_audioProbe?.durationMs ?? 0);
            if (size > 0 && durMs > 0) {
              final kbps = size * 8 / durMs;
              return formatBitrate(kbps);
            }
            return l.playerInfoUnknown;
          }(),
        ),
        // ONE Quality row, the same word the pill shows (user report 2026-12-03:
        // hi-res files listed "Lossless" AND "Hi-Res" as two rows).
        // audioCodecBadge returns exactly one label per file: "HI-RES
        // LOSSLESS" (lossless at >=96 kHz or >=24-bit/>=48 kHz), "LOSSLESS"
        // (any other lossless codec - which is why 24-bit/44.1 kHz masters
        // say LOSSLESS, per the Hi-Res Audio bar) or the clean codec name
        // for lossy formats ("AAC", "MP3"). Omitted only when nothing is
        // known about the file.
        ...() {
          final q = audioCodecBadge(
            mimeOrCodec: _audioProbe?.audioMime ?? _liveAudioCodec,
            sampleRate: _audioProbe?.audioSampleRate,
            bits: _audioProbe?.audioBits,
          );
          return q.isNotEmpty
              ? <({String label, String value})>[(label: l.playerInfoQuality, value: q)]
              : <({String label, String value})>[];
        }(),
        (label: l.playerInfoFileLocation, value: video.path ?? video.uri ?? sourceUrl),
      ],
      if (_transcodeActive ||
          video.isTranscoded ||
          JellyfinClient.isTranscodeUri(video.uri ?? ''))
        (label: l.playerStream, value: 'Server transcoding'),
      if (_liveSpatial == 'on')
        (label: l.playerSpatialAudio, value: 'On'),
      if (_volumeBoostEnabled)
        (
          label: l.playerVolumeBoost,
          value: _audioBoost > 1.01
              ? '${(_audioBoost * 100).round()}%'
              : 'Off'
        ),
      if (_nightMode)
        (label: l.playerNightMode, value: 'On'),
      if (_liveBass > 0)
        (label: l.playerBassBoost, value: '$_liveBass/3'),
      if (_chapters.isNotEmpty)
        (label: l.playerChapters, value: '${_chapters.length}'),
    ];
    if (!mounted) return;
    final audioSheet = _isAudioOnly;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        // A properties sheet: a header with the small-caps title and an engine
        // pill, then each property as
        // its own rounded card in the app theme (label small-caps primary,
        // value below) - not a flat two-column list (user request 2026-11-27).
        final cs = Theme.of(sheetContext).colorScheme;
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.72,
            ),
            child: Container(
              decoration: BoxDecoration(
                color: cs.surfaceContainer,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(24)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            audioSheet
                                ? AppLocalizations.of(context).playerAudioInfo
                                : AppLocalizations.of(context).playerVideoInfo,
                            style: TextStyle(
                              color: cs.onSurfaceVariant,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 2,
                            ),
                          ),
                        ),
                        // ENGINE pill next to the sheet title - audio AND
                        // video info (user request 2026-11-29: same as the
                        // audio sheet's pill).
                        Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 5),
                            decoration: BoxDecoration(
                              color: cs.primaryContainer,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              'ENGINE · ${_engineDisplayName.toUpperCase()}',
                              style: TextStyle(
                                color: cs.onPrimaryContainer,
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: rows.length,
                      itemBuilder: (context, i) {
                        final r = rows[i];
                        final card = Padding(
                          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 12),
                            decoration: BoxDecoration(
                              color: cs.surfaceContainerHighest
                                  .withValues(alpha: 0.55),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  r.label.toUpperCase(),
                                  style: TextStyle(
                                    color: cs.primary,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 1,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                SelectableText(
                                  r.value.isEmpty ? 'Unknown' : r.value,
                                  style: TextStyle(
                                    color: cs.onSurface,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                        // The sheet is read-only, but a TV needs focus to
                        // scroll it: without a focusable row the D-pad's
                        // up/down never reach the ListView (keys fall through
                        // to the player underneath). TvFocusWrap adds the
                        // focus on TV only - the phone layout is unchanged.
                        if (!isTvMode(context)) return card;
                        return TvFocusWrap(
                          margin: EdgeInsets.zero,
                          child: card,
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  String _subtitleTrackLabel(ExoSubtitleTrack t) {
    final label = t.label?.trim();
    final format = formatSubtitle(t.mime, t.codecs);
    if (label != null && label.isNotEmpty) {
      // Embedded tracks may share a container label (`English / 4kHdHub.com`);
      // sideloaded siblings share a filename base (`House.S02E04`) across
      // formats. Append the format so every track reads uniquely.
      return '$label · $format';
    }
    // Media3 sometimes drops the config label for remote external subtitle
    // tracks (Jellyfin/WebDAV/SMB). Recover the exact subtitle name from the
    // video's external-track list so the picker never shows a blank name.
    final ext = _externalSubLabelFor(t);
    if (ext != null && ext.isNotEmpty) return '$ext · $format';
    final lang = languageName(t.language);
    return lang.isNotEmpty ? '$lang · $format' : format;
  }

  /// Exact display name of an external subtitle track matching [t], or null.
  /// Matches on the language code first (Jellyfin external subs report `eng`
  /// etc.), then falls back to position among unresolved external tracks.
  String? _externalSubLabelFor(ExoSubtitleTrack t) {
    final subs = _current.externalSubtitles;
    if (subs.isEmpty) return null;
    final lang = t.language?.trim().toLowerCase();
    if (lang != null && lang.isNotEmpty) {
      for (final s in subs) {
        if (s.language.isNotEmpty &&
            s.language.trim().toLowerCase() == lang &&
            s.label.isNotEmpty) {
          return s.label;
        }
      }
    }
    for (final s in subs) {
      if (s.label.isNotEmpty) return s.label;
    }
    return null;
  }

  /// Subtitle picker: lists every subtitle track (embedded container tracks
  /// plus auto-paired sidecar files) plus an Off option and a manual
  /// "Load subtitle file..." entry (system picker for CX / any source).
  Future<void> _openSubtitleSheet() async {
    if (_touchLocked) return;
    _showControls();
    if (_mpvReady) {
      await _openMpvSubtitleSheet();
      return;
    }
    final tracks = _subtitleTracks;
    final selected = _selectedSubtitleTrack;
    // Sentinel for "Load subtitle file..." and "Search online…".
    const loadSentinel = -2;
    const onlineSentinel = -3;
    const downloadedBase = -10;
    // Load persisted online downloads for this video (top section).
    final resumeKey = _current.resumeKey ?? _current.id;
    final downloaded = await DownloadedSubtitlesStore.loadForVideo(resumeKey);
    if (!mounted) return;
    final choice = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.7,
          ),
          // One scrollable list (not a fixed Column with nested Flexible
          // lists) - in landscape the fixed tiles alone can exceed the cap
          // and overflow the bottom.
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 8),
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(20, 16, 20, 4),
                child: Text(
                  AppLocalizations.of(context).playerSubtitles,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (downloaded.isNotEmpty) ...[
                Padding(
                  padding: EdgeInsets.fromLTRB(20, 8, 20, 4),
                  child: Text('Downloaded', style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600)),
                ),
                for (var i = 0; i < downloaded.length; i++)
                  () {
                    final d = downloaded[i];
                    final isSelected = _current.subtitleUri == d.path;
                    // Show the *real* subtitle name. Old downloads may hold a
                    // meaningless OpenSubtitles upload id (`1324.srt`) - derive
                    // a human name for those, keep real names as-is.
                    final displayName = meaningfulSubtitleFileName(
                      apiFileName: d.fileName,
                      language: d.language,
                      videoTitle: _current.title,
                    );
                    return _tvListTile(
                      leading: Icon(isSelected ? Icons.radio_button_checked : Icons.file_download_done, color: isSelected ? Colors.white : Colors.white70),
                      title: Text('${subtitleFileNameLabel(displayName)} · ${d.language.toUpperCase()}', style: const TextStyle(color: Colors.white)),
                      onTap: () => Navigator.of(sheetContext).pop(downloadedBase - i),
                    );
                  }(),
                const Divider(color: Colors.white12, height: 1),
              ],
              if (tracks.isEmpty && downloaded.isEmpty)
                Padding(
                  padding: EdgeInsets.fromLTRB(20, 8, 20, 8),
                  child: Text(
                    'No subtitles found in this video',
                    style: TextStyle(color: Colors.white54, fontSize: 13),
                  ),
                )
              else if (tracks.isNotEmpty) ...[
                _tvListTile(
                  leading: Icon(
                    selected < 0
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                    color: selected < 0 ? Colors.white : Colors.white54,
                  ),
                  title: Text(
                    'Off',
                    style: TextStyle(color: Colors.white),
                  ),
                  onTap: () => Navigator.of(sheetContext).pop(-1),
                ),
                for (final t in tracks)
                  () {
                    final isSelected = t.index == selected;
                    return _tvListTile(
                      leading: Icon(
                        isSelected
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                        color: isSelected ? Colors.white : Colors.white54,
                      ),
                      title: Text(
                        _subtitleTrackLabel(t),
                        style: const TextStyle(color: Colors.white),
                      ),
                      onTap: () => Navigator.of(sheetContext).pop(t.index),
                    );
                  }(),
              ],
              const Divider(color: Colors.white12, height: 1),
              _tvListTile(
                leading: const Icon(Icons.language, color: Colors.white70),
                title: Text(
                  'Search online subtitles…',
                  style: TextStyle(color: Colors.white),
                ),
                onTap: () => Navigator.of(sheetContext).pop(onlineSentinel),
              ),
              _tvListTile(
                leading: const Icon(Icons.file_open, color: Colors.white70),
                title: Text(
                  'Load subtitle file…',
                  style: TextStyle(color: Colors.white),
                ),
                onTap: () => Navigator.of(sheetContext).pop(loadSentinel),
              ),
            ],
          ),
        ),
      ),
    );
    if (choice == null) return;
    if (choice == onlineSentinel) {
      await _searchOnlineSubtitle();
      return;
    }
    if (choice == loadSentinel) {
      await _pickAndLoadSubtitle();
      return;
    }
    if (choice <= downloadedBase) {
      final idx = downloadedBase - choice;
      if (idx >= 0 && idx < downloaded.length) {
        final picked = downloaded[idx];
        final pos = _position;
        _current = VideoItem(
          id: _current.id,
          title: _current.title,
          path: _current.path,
          uri: _current.uri,
          resumeKey: _current.resumeKey,
          duration: _current.duration,
          sizeBytes: _current.sizeBytes,
          resolution: _current.resolution,
          videoCodec: _current.videoCodec,
          hdrHint: _current.hdrHint,
          audioCodec: _current.audioCodec,
          audioProfile: _current.audioProfile,
          audioChannels: _current.audioChannels,
          subtitleUri: picked.path,
          httpHeaders: _current.httpHeaders,
          allowSelfSigned: _current.allowSelfSigned,
          jellyfinServerId: _current.jellyfinServerId,
          jellyfinItemId: _current.jellyfinItemId,
          externalSubtitles: _current.externalSubtitles,
        );
        _saveSeriesSubtitlePref(language: picked.language);
        await _reopenAt(pos, _duration);
      }
      return;
    }
    if (choice != selected) {
      final sub = _subtitleTracks.where((t) => t.index == choice).firstOrNull;
      _saveSeriesSubtitlePref(language: sub?.language);
      _exo?.selectSubtitleTrack(choice);
    }
  }

  Future<void> _pickAndLoadSubtitle({bool attachToMpv = false}) async {
    // For CX / SMB videos, first try to auto-discover subtitle files sitting
    // next to the video on the same NAS share (via saved SMB credentials).
    // This is more reliable than the system picker, since CX doesn't expose
    // its NAS files through SAF and won't appear in the Files chooser.
    if (!attachToMpv) {
      final smbUri = await _tryPickSmbSiblingSubtitle();
      if (smbUri == '__CANCEL__') return;
      if (smbUri != null) {
        // User picked a NAS sibling - load it.
        if (!mounted) return;
        await _attachSubtitlePath(smbUri);
        return;
      }
    }
    // Fallback: system file picker - shows any file manager on the device
    // (Files, CX Explorer, Solid Explorer, etc.) via GET_CONTENT chooser.
    String? uri;
    try {
      uri = await FileBrowserService.instance.pickSubtitle();
    } on PlatformException {
      uri = null;
    }
    if (uri == null || uri.isEmpty || !mounted) return;
    await _attachSubtitlePath(uri);
  }

  Future<void> _attachSubtitlePath(String path) async {
    if (_mpvReady) {
      _mpvSubtitleOn = true;
      await _mpvPlayer?.setSubtitleTrack(
        SubtitleTrack.uri(path, language: ''),
      );
      return;
    }
    final pos = _position;
    _current = VideoItem(
      id: _current.id,
      title: _current.title,
      path: _current.path,
      uri: _current.uri,
      resumeKey: _current.resumeKey,
      duration: _current.duration,
      sizeBytes: _current.sizeBytes,
      resolution: _current.resolution,
      videoCodec: _current.videoCodec,
      hdrHint: _current.hdrHint,
      audioCodec: _current.audioCodec,
      audioProfile: _current.audioProfile,
      audioChannels: _current.audioChannels,
      subtitleUri: path,
      httpHeaders: _current.httpHeaders,
      allowSelfSigned: _current.allowSelfSigned,
      jellyfinServerId: _current.jellyfinServerId,
      jellyfinItemId: _current.jellyfinItemId,
      externalSubtitles: _current.externalSubtitles,
    );
    await _reopenAt(pos, _duration);
  }

  Future<void> _searchOnlineSubtitle({bool attachToMpv = false}) async {
    if (!await _gate()) return;
    // Prefill with the video title without extension / noise.
    final raw = _current.title.trim();
    final q = raw.isEmpty ? _current.id : raw;
    final filePath = _current.path;
    final resumeKey = _current.resumeKey ?? _current.id;
    if (!mounted) return;
    final result = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
      isScrollControlled: true,
      builder: (ctx) => OpensubtitlesSheet(initialQuery: q, filePath: filePath, resumeKey: resumeKey),
    );
    if (result == null || result.isEmpty || !mounted) return;
    await _attachSubtitlePath(result);
  }

  Future<String> _writeTempForAuto(String fileName, List<int> bytes) async {
    final dir = await getTemporaryDirectory();
    // Use dart:io via path_provider's temp; need import already via player_screen? Add.
    // Fallback: use system temp via Directory.systemTemp
    final sub = Directory('${dir.path}/opensubs');
    if (!await sub.exists()) await sub.create(recursive: true);
    final safe = fileName.replaceAll(RegExp(r'[^\w.\-]'), '_');
    final f = File('${sub.path}/$safe');
    await f.writeAsBytes(bytes, flush: true);
    return f.path;
  }

  Future<void> _maybeAutoFetchSubs() async {
    if (_autoFetchFired) return;
    _autoFetchFired = true;
    try {
      final auto = await SubtitlePrefs.loadAutoFetch();
      if (!auto) return;
      if (!OpensubtitlesClient.instance.hasApiKey) return;
      // #37 - the online subtitle search feature in its automatic form.
      // (Android is always advanced, so this is a no-op there.)
      if (!await _gate()) return;
      if (_subtitleTracks.isNotEmpty) return;
      final resumeKey = _current.resumeKey ?? _current.id;
      final downloaded = await DownloadedSubtitlesStore.loadForVideo(resumeKey);
      if (downloaded.isNotEmpty) return;
      if (_current.subtitleUri != null && _current.subtitleUri!.isNotEmpty) return;
      final downloadLang = await SubtitlePrefs.loadDownloadLanguage();
      final lang = openSubsCodeForIso6392(downloadLang);
      final query = _current.title.trim().isEmpty ? _current.id : _current.title.trim();
      String? hash;
      if (_current.path != null && _current.path!.isNotEmpty) {
        hash = await opensubtitlesHashForFile(_current.path!);
      }
      final results = await OpensubtitlesClient.instance.search(query: query, languages: lang, movieHash: hash);
      if (results.isEmpty) return;
      final best = results.first;
      if (!mounted || _subtitleTracks.isNotEmpty) return;
      final info = await OpensubtitlesClient.instance.requestDownload(best.fileId);
      final bytes = await OpensubtitlesClient.instance.fetchBytes(info.link);
      final fileName = meaningfulSubtitleFileName(
        apiFileName: info.fileName,
        language: best.language,
        videoTitle: _current.title,
      );
      final tmp = await _writeTempForAuto(fileName, bytes);
      final entry = await DownloadedSubtitlesStore.saveForVideo(resumeKey: resumeKey, tempPath: tmp, fileName: fileName, language: best.language);
      if (!mounted) return;
      final pos = _position;
      _current = VideoItem(
        id: _current.id,
        title: _current.title,
        path: _current.path,
        uri: _current.uri,
        resumeKey: _current.resumeKey,
        duration: _current.duration,
        sizeBytes: _current.sizeBytes,
        resolution: _current.resolution,
        videoCodec: _current.videoCodec,
        hdrHint: _current.hdrHint,
        audioCodec: _current.audioCodec,
        audioProfile: _current.audioProfile,
        audioChannels: _current.audioChannels,
        subtitleUri: entry.path,
        httpHeaders: _current.httpHeaders,
        allowSelfSigned: _current.allowSelfSigned,
        jellyfinServerId: _current.jellyfinServerId,
        jellyfinItemId: _current.jellyfinItemId,
        externalSubtitles: _current.externalSubtitles,
      );
      await _reopenAt(pos, _duration);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppLocalizations.of(context).playerAutoFetched(entry.fileName))));
    } catch (_) {}
  }

  Future<void> _maybeAutoSelectReading(List<ExoSubtitleTrack> tracks) async {
    try {
      final pref = await SubtitlePrefs.loadReadingLanguage();
      if (pref == 'system') return;
      for (final t in tracks) {
        if (trackMatchesIso6392(t.language, pref) || trackMatchesIso6392(t.label, pref)) {
          await _exo?.selectSubtitleTrack(t.index);
          break;
        }
      }
    } catch (_) {}
  }

  /// For CX / SMB playback, scan the video's NAS folder via the saved SMB
  /// server for subtitle files next to the video. If siblings are found,
  /// shows a picker; returns the chosen `smb://` URI or null to fall back
  /// to the system file picker. Returns null immediately for non-NAS sources.
  Future<String?> _tryPickSmbSiblingSubtitle() async {
    try {
      final key = _current.resumeKey ?? '';
      String folder = '';
      String fileName = '';
      String? share;
      SmbServer? server;
      if (key.startsWith('cx:')) {
        // cx:/SMB/host/share/dir/file.mkv
        final raw = key.substring(3);
        final without = raw.startsWith('/SMB/')
            ? raw.substring(5)
            : raw.startsWith('SMB/')
            ? raw.substring(4)
            : raw;
        final parts = without.split('/');
        if (parts.length < 3) return null;
        final host = parts[0];
        share = parts[1];
        fileName = parts.last;
        folder = parts.length > 3
            ? parts.sublist(2, parts.length - 1).join('/')
            : '';
        final servers = await SmbClient.instance.listServers();
        for (final s in servers) {
          if (s.host.toLowerCase() == host.toLowerCase()) {
            server = s;
            break;
          }
        }
        if (server == null) return null;
      } else if (key.startsWith('smb:')) {
        // smb:serverId/share/dir/file.mkv
        final raw = key.substring(4);
        final slash = raw.indexOf('/');
        if (slash < 0) return null;
        final serverId = raw.substring(0, slash);
        final rest = raw.substring(slash + 1);
        final slash2 = rest.indexOf('/');
        if (slash2 < 0) return null;
        share = rest.substring(0, slash2);
        final fullPath = rest.substring(slash2 + 1);
        final lastSlash = fullPath.lastIndexOf('/');
        if (lastSlash >= 0) {
          folder = fullPath.substring(0, lastSlash);
          fileName = fullPath.substring(lastSlash + 1);
        } else {
          folder = '';
          fileName = fullPath;
        }
        final servers = await SmbClient.instance.listServers();
        for (final s in servers) {
          if (s.id == serverId) {
            server = s;
            break;
          }
        }
        if (server == null) return null;
      } else {
        return null;
      }
      // ignore: unnecessary_non_null_assertion
      final s = server!;
      // ignore: unnecessary_non_null_assertion
      final sh = share!;
      final f = fileName;
      final entries = await SmbClient.instance.listDirectory(s.id, sh, folder);
      final dot = f.lastIndexOf('.');
      final base = (dot > 0 ? f.substring(0, dot) : f).toLowerCase();
      final subExts = {'srt', 'ass', 'ssa', 'vtt', 'sub', 'smi'};
      final candidates = entries.where((e) => !e.isDirectory).where((e) {
        final n = e.name.toLowerCase();
        final d = n.lastIndexOf('.');
        if (d < 0) return false;
        final ext = n.substring(d + 1);
        if (!subExts.contains(ext)) return false;
        final bn = n.substring(0, d);
        return bn == base || bn.startsWith('$base.');
      }).toList();
      if (candidates.isEmpty) return null;
      candidates.sort(
        (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
      if (!mounted) return null;
      // Show sibling picker + fallback to device storage.
      final picked = await showModalBottomSheet<String>(
        context: context,
        backgroundColor: const Color(0xFF1C1C1E),
        builder: (sheetContext) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.6,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(20, 16, 20, 8),
                  child: Text(
                    AppLocalizations.of(context).playerSubtitlesOnNas,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: candidates.length,
                    itemBuilder: (context, i) {
                      final c = candidates[i];
                      return _tvListTile(
                        leading: const Icon(
                          Icons.subtitles,
                          color: Colors.white54,
                        ),
                        title: Text(
                          c.name,
                          style: const TextStyle(color: Colors.white),
                        ),
                        onTap: () => Navigator.of(context).pop(c.path),
                      );
                    },
                  ),
                ),
                const Divider(color: Colors.white12, height: 1),
                _tvListTile(
                  leading: const Icon(Icons.file_open, color: Colors.white70),
                  title: Text(
                    AppLocalizations.of(context).playerBrowseDeviceStorage,
                    style: TextStyle(color: Colors.white),
                  ),
                  onTap: () => Navigator.of(context).pop('__BROWSE__'),
                ),
              ],
            ),
          ),
        ),
      );
      if (picked == null) return '__CANCEL__';
      if (picked == '__BROWSE__') return null;
      return await SmbClient.instance.openShare(s.id, sh, picked);
    } catch (_) {
      return null;
    }
  }

  /// Aspect / fit-mode picker: Fit, Crop to screen, Stretch to screen, then the
  /// fixed ratios (16:9, 4:3). The list is scrollable and height-capped so the
  /// sheet never overflows in landscape. Choice is applied to the native
  /// surface and persisted for future sessions.
  // ignore: unused_element
  Future<void> _openFitModeSheet() async {
    _showControls();
    const order = VideoFitMode.values;
    final choice = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.6,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(20, 16, 20, 4),
                child: Text(
                  AppLocalizations.of(context).playerAspectRatio,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: order.length,
                  itemBuilder: (context, i) {
                    final mode = order[i];
                    final isSelected = mode == _fitMode;
                    return _tvListTile(
                      leading: Icon(
                        isSelected
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                        color: isSelected ? Colors.white : Colors.white54,
                      ),
                      title: Text(
                        mode.label,
                        style: const TextStyle(color: Colors.white),
                      ),
                      onTap: () => Navigator.of(context).pop(mode.value),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (choice != null) {
      final mode = VideoFitMode.fromValue(choice);
      if (mode != _fitMode) {
        setState(() => _fitMode = mode);
        _exo?.setFitMode(mode);
        if (!_inTests) FitModeStore.save(mode);
      }
    }
  }

  /// Bottom-sheet playback-speed picker (0.25×–2×). Choice applies natively
  /// immediately and persists for future sessions.
  ///
  /// Button/sheet label for a speed value ("1×", "1.5×").
  static String speedLabel(double speed) =>
      speed == speed.roundToDouble() ? '${speed.toInt()}×' : '$speed×';

  static String _subtitleDelayLabel(int ms) {
    if (ms == 0) return 'Off';
    final s = (ms / 1000).toStringAsFixed(1);
    return '${ms > 0 ? '+' : ''}${s}s';
  }

  // ignore: unused_element
  Future<void> _openSpeedSheet() async {
    _showControls();
    const speeds = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];
    final choice = await showModalBottomSheet<double>(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.6,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(20, 16, 20, 4),
                child: Text(
                  AppLocalizations.of(context).playerPlaybackSpeed,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: speeds.length,
                  itemBuilder: (context, i) {
                    final speed = speeds[i];
                    final isSelected = speed == _playbackSpeed;
                    return _tvListTile(
                      leading: Icon(
                        isSelected
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                        color: isSelected ? Colors.white : Colors.white54,
                      ),
                      title: Text(
                        speedLabel(speed),
                        style: const TextStyle(color: Colors.white),
                      ),
                      onTap: () => Navigator.of(sheetContext).pop(speed),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (choice != null && choice != _playbackSpeed) {
      setState(() => _playbackSpeed = choice);
      _exo?.setSpeed(choice);
      if (!_inTests) PlaybackSpeedStore.save(choice);
    }
  }

  /// Chapter list sheet. Tap a row to seek to the chapter start; the current
  /// chapter (position within [start, end)) is highlighted.
  // ignore: unused_element
  Future<void> _openChaptersSheet() async {
    _showControls();
    final choice = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.6,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                child: Text(
                  'Chapters (${_chapters.length})',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: _chapters.length,
                  itemBuilder: (context, i) {
                    final chapter = _chapters[i];
                    final next = i + 1 < _chapters.length
                        ? _chapters[i + 1].startMs
                        : chapter.endMs;
                    final posMs = _position.inMilliseconds;
                    final isCurrent = posMs >= chapter.startMs &&
                        (next == null || posMs < next);
                    return _tvListTile(
                      leading: Icon(
                        isCurrent
                            ? Icons.play_arrow
                            : Icons.history_edu_outlined,
                        color:
                            isCurrent ? Theme.of(context).colorScheme.primary : Colors.white54,
                      ),
                      title: Text(
                        chapter.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color:
                              isCurrent ? Colors.white : Colors.white70,
                          fontWeight: isCurrent
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                      subtitle: Text(
                        _formatDuration(
                          Duration(milliseconds: chapter.startMs),
                        ),
                        style: const TextStyle(color: Colors.white38, fontSize: 12),
                      ),
                      onTap: () => Navigator.of(sheetContext).pop(chapter.startMs),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (choice != null) {
      _exo?.seekTo(Duration(milliseconds: choice));
      if (!_playing && !_completed) _exo?.play();
    }
  }

  /// Unified overflow sheet for the bottom bar (aspect + speed + chapters in
  /// one place to keep the bar uncluttered). Aspect/speed taps apply
  /// immediately and stay in the sheet; chapter taps seek and close.
  Future<void> _openMoreSheet() async {
    if (_touchLocked) return;
    _showControls();
    const speeds = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];
    const fitOrder = VideoFitMode.values;
    bool expandAspect = false;
    bool expandFlip = false;
    bool expandSpeed = false;
    bool expandRepeat = false;
    bool expandSleep = false;
    bool expandAB = false;
    bool expandAudioDelay = false;
    bool expandAc3Volume = false;
    bool expandChapters = false;
    bool expandSubtitleDelay = false;
    bool expandDecoder = false;
    bool expandBass = false;
    bool expandQuality = false;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.75,
          ),
          child: StatefulBuilder(
            builder: (ctx, setSheet) {
              _sheetSetSheet = setSheet;
              return SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(20, 16, 20, 8),
                    child: Text(
                      AppLocalizations.of(context).playerPlaybackSettings,
                      style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600),
                    ),
                  ),
                  // Picture-in-picture lives in app Settings (Player section):
                  // the toggle gates the automatic HOME/recents entry on both
                  // platforms; there is no manual ⋮ entry for the main engine.
                  // EXCEPTION - fallback engine: its video is a Flutter
                  // texture, so pip is easy to miss; give it an explicit row.
                  if (_mpvReady && Platform.isAndroid && !_isTv)
                    _tvListTile(
                      leading: const Icon(Icons.picture_in_picture_alt,
                          color: Colors.white70),
                      title: Text(AppLocalizations.of(context).playerPictureInPicture,
                          style: TextStyle(color: Colors.white)),
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        unawaited(MpvPipService.instance.enterPip());
                      },
                    ),
                  // Playback stats HUD (live performance
                  // overlay) - session-only toggle, polled every second.
                  _tvListTile(
                      leading: const Icon(Icons.show_chart,
                          color: Colors.white70),
                      title: Text(
                        AppLocalizations.of(context).playerPlaybackStats,
                        style: TextStyle(color: Colors.white),
                      ),
                      trailing: Text(
                        _statsHudVisible
                            ? AppLocalizations.of(context).playerOnLabel
                            : AppLocalizations.of(context).commonOff,
                        style: const TextStyle(color: Colors.white54),
                      ),
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        _toggleStatsHud();
                      },
                    ),
                  // Aspect ratio dropdown
                  _tvListTile(
                    leading: const Icon(Icons.aspect_ratio, color: Colors.white70),
                    title: Text(AppLocalizations.of(context).playerAspectRatio, style: TextStyle(color: Colors.white)),
                    subtitle: Text(_fitMode.label, style: const TextStyle(color: Colors.white54, fontSize: 12)),
                    trailing: Icon(expandAspect ? Icons.expand_less : Icons.expand_more, color: Colors.white54),
                    onTap: () => setSheet(() => expandAspect = !expandAspect),
                  ),
                  if (expandAspect)
                    Padding(
                      padding: const EdgeInsets.only(left: 12),
                      child: Column(
                        children: [
                          for (final mode in fitOrder)
                            _tvListTile(
                              leading: Icon(
                                _fitMode == mode ? Icons.radio_button_checked : Icons.radio_button_off,
                                color: _fitMode == mode ? Colors.white : Colors.white54,
                              ),
                              title: Text(mode.label, style: const TextStyle(color: Colors.white)),
                              onTap: () {
                                if (_fitMode != mode) {
                                  _applyFitMode(mode);
                                }
                                setSheet(() {});
                              },
                            ),
                        ],
                      ),
                    ),
                  const Divider(color: Colors.white12, height: 1),
                  // Screen flip dropdown (mirror the video surface) - quick win #15
                  _tvListTile(
                    leading: const Icon(Icons.flip, color: Colors.white70),
                    title: Text(AppLocalizations.of(context).playerScreenFlip, style: TextStyle(color: Colors.white)),
                    subtitle: Text(_screenFlip.label, style: const TextStyle(color: Colors.white54, fontSize: 12)),
                    trailing: Icon(expandFlip ? Icons.expand_less : Icons.expand_more, color: Colors.white54),
                    onTap: () => setSheet(() => expandFlip = !expandFlip),
                  ),
                  if (expandFlip)
                    Padding(
                      padding: const EdgeInsets.only(left: 12),
                      child: Column(
                        children: [
                          for (final flip in ScreenFlip.values)
                            _tvListTile(
                              leading: Icon(
                                _screenFlip == flip ? Icons.radio_button_checked : Icons.radio_button_off,
                                color: _screenFlip == flip ? Colors.white : Colors.white54,
                              ),
                              title: Text(flip.label, style: TextStyle(color: Colors.white)),
                              onTap: () {
                                setState(() => _screenFlip = flip);
                                setSheet(() {});
                              },
                            ),
                        ],
                      ),
                    ),
                  const Divider(color: Colors.white12, height: 1),
                  // Stream quality (Jellyfin transcode tiers - quick win #7).
                  // Jellyfin video items only: the tier is a URL this app
                  // builds, and audio streams have no video tiers.
                  if (_current.jellyfinServerId != null &&
                      isVideoQualityAvailable(
                          JellyfinClient.mediaTypeForVideo(_current)))
                    ...[
                      _tvListTile(
                        leading: const Icon(Icons.network_check,
                            color: Colors.white70),
                        title: Text(AppLocalizations.of(context).playerStreamQuality,
                            style: TextStyle(color: Colors.white)),
                        subtitle: Text(_streamQuality.label,
                            style: const TextStyle(
                                color: Colors.white54, fontSize: 12)),
                        trailing: Icon(
                            expandQuality ? Icons.expand_less : Icons.expand_more,
                            color: Colors.white54),
                        onTap: () => setSheet(() => expandQuality = !expandQuality),
                      ),
                      if (expandQuality)
                        Padding(
                          padding: const EdgeInsets.only(left: 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                                child: Text(
                                  AppLocalizations.of(context)
                                      .playerStreamQualityCaption,
                                  style: const TextStyle(
                                      color: Colors.white38, fontSize: 11),
                                ),
                              ),
                              for (final q in StreamQuality.values)
                                _tvListTile(
                                  leading: Icon(
                                    _streamQuality == q
                                        ? Icons.radio_button_checked
                                        : Icons.radio_button_off,
                                    color: _streamQuality == q
                                        ? Colors.white
                                        : Colors.white54,
                                  ),
                                  title: Text(q.label,
                                      style: TextStyle(color: Colors.white)),
                                  onTap: () {
                                    Navigator.of(sheetContext).pop();
                                    unawaited(_switchStreamQuality(q));
                                  },
                                ),
                            ],
                          ),
                        ),
                      const Divider(color: Colors.white12, height: 1),
                    ],
                  // Screenshot (quick win #16): captures the displayed frame.
                  // No PiP - the pip window has no video surface to copy.
                  if (!_inPip && ScreenshotCapture.isSupported && _hasVideoTrack && _videoW > 0)
                    ...[
                      _tvListTile(
                        leading: const Icon(Icons.photo_camera_outlined,
                            color: Colors.white70),
                        title: Text(
                          AppLocalizations.of(context).playerScreenshot,
                          style: TextStyle(color: Colors.white),
                        ),
                        onTap: () {
                          Navigator.of(sheetContext).pop();
                          unawaited(_takeScreenshot());
                        },
                      ),
                      const Divider(color: Colors.white12, height: 1),
                    ],
                  // Playback speed dropdown
                  _tvListTile(
                    leading: const Icon(Icons.speed, color: Colors.white70),
                    title: Text(AppLocalizations.of(context).playerPlaybackSpeed, style: TextStyle(color: Colors.white)),
                    subtitle: Text(speedLabel(_playbackSpeed), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                    trailing: Icon(expandSpeed ? Icons.expand_less : Icons.expand_more, color: Colors.white54),
                    onTap: () => setSheet(() => expandSpeed = !expandSpeed),
                  ),
                  if (expandSpeed)
                    Padding(
                      padding: const EdgeInsets.only(left: 12),
                      child: Column(
                        children: [
                          for (final s in speeds)
                            _tvListTile(
                              leading: Icon(
                                _playbackSpeed == s ? Icons.radio_button_checked : Icons.radio_button_off,
                                color: _playbackSpeed == s ? Colors.white : Colors.white54,
                              ),
                              title: Text(speedLabel(s), style: const TextStyle(color: Colors.white)),
                              onTap: () async {
                                if (_playbackSpeed != s) {
                                  if (s != 1.0 && !await _gate()) { setSheet(() {}); return; }
                                  setState(() => _playbackSpeed = s);
                                  if (_mpvReady) {
                                    unawaited(_mpvPlayer?.setRate(s));
                                  } else {
                                    _exo?.setSpeed(s);
                                  }
                                  if (!_inTests) PlaybackSpeedStore.save(s);
                                }
                                setSheet(() {});
                              },
                            ),
                        ],
                      ),
                    ),
                  const Divider(color: Colors.white12, height: 1),
                  // Repeat & shuffle dropdown (Phase 2)
                  _tvListTile(
                    leading: Icon(
                      _repeat == LoopMode.one
                          ? Icons.repeat_one
                          : Icons.repeat,
                      color: _repeat == LoopMode.off
                          ? Colors.white70
                          : const Color(0xFF7C8BFF),
                    ),
                    title: Text(AppLocalizations.of(context).playerRepeatShuffle, style: TextStyle(color: Colors.white)),
                    subtitle: Text(
                      _shuffle
                          ? '${_repeat.label} · Shuffle'
                          : _repeat.label,
                      style: const TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                    trailing: Icon(expandRepeat ? Icons.expand_less : Icons.expand_more, color: Colors.white54),
                    onTap: () => setSheet(() => expandRepeat = !expandRepeat),
                  ),
                  if (expandRepeat)
                    Padding(
                      padding: const EdgeInsets.only(left: 12),
                      child: Column(
                        children: [
                          for (final mode in LoopMode.values)
                            _tvListTile(
                              leading: Icon(
                                _repeat == mode ? Icons.radio_button_checked : Icons.radio_button_off,
                                color: _repeat == mode ? Colors.white : Colors.white54,
                              ),
                              title: Text(mode.label, style: const TextStyle(color: Colors.white)),
                              onTap: () {
                                if (_repeat != mode) {
                                  setState(() => _repeat = mode);
                                  if (!_mpvReady) {
                                    _exo?.setRepeatMode(mode.index);
                                  }
                                  if (!_inTests) PlaybackModesStore.saveRepeat(mode);
                                }
                                setSheet(() {});
                              },
                            ),
                          SwitchListTile(
                            value: _shuffle,
                            onChanged: (v) {
                              setState(() => _shuffle = v);
                              if (!_inTests) PlaybackModesStore.saveShuffle(v);
                              setSheet(() {});
                            },
                            title: Text(AppLocalizations.of(context).playerShuffle, style: TextStyle(color: Colors.white)),
                            subtitle: Text(AppLocalizations.of(context).playerShuffleDesc, style: TextStyle(color: Colors.white54, fontSize: 12)),
                          ),
                        ],
                      ),
                    ),
                  const Divider(color: Colors.white12, height: 1),
                  // Sleep timer dropdown (Phase 2)
                  _tvListTile(
                    leading: const Icon(Icons.bedtime, color: Colors.white70),
                    title: Text(AppLocalizations.of(context).playerSleepTimer, style: TextStyle(color: Colors.white)),
                    subtitle: Text(
                      _sleepCountdown != null
                          ? AppLocalizations.of(context)
                              .playerSleepLeft(_sleepCountdown!)
                          : _sleepAtEnd
                              ? AppLocalizations.of(context)
                                  .playerSleepEndOfVideoShort
                              : AppLocalizations.of(context).commonOff,
                      style: const TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                    trailing: Icon(expandSleep ? Icons.expand_less : Icons.expand_more, color: Colors.white54),
                    onTap: () => setSheet(() => expandSleep = !expandSleep),
                  ),
                  if (expandSleep)
                    Padding(
                      padding: const EdgeInsets.only(left: 12),
                      child: Column(
                        children: [
                          for (final option in [
                            (Duration.zero, AppLocalizations.of(context).commonOff),
                            (const Duration(minutes: 5), AppLocalizations.of(context).playerSleepMinutes(5)),
                            (const Duration(minutes: 10), AppLocalizations.of(context).playerSleepMinutes(10)),
                            (const Duration(minutes: 15), AppLocalizations.of(context).playerSleepMinutes(15)),
                            (const Duration(minutes: 30), AppLocalizations.of(context).playerSleepMinutes(30)),
                            (const Duration(minutes: 60), AppLocalizations.of(context).playerSleepMinutes(60)),
                          ])
                            Builder(
                              builder: (context) {
                                final selected = option.$1 == Duration.zero
                                    ? _sleepOption == null && !_sleepAtEnd
                                    : _sleepOption == option.$1;
                                return _tvListTile(
                                  leading: Icon(
                                    selected
                                        ? Icons.radio_button_checked
                                        : Icons.radio_button_off,
                                    color: selected ? Colors.white : Colors.white54,
                                  ),
                                  title: Text(option.$2, style: const TextStyle(color: Colors.white)),
                                  onTap: () async {
                                    if (option.$1 != Duration.zero && !await _gate()) return;
                                    _setSleepTimer(
                                      duration: option.$1 == Duration.zero ? null : option.$1,
                                    );
                                    setSheet(() {});
                                  },
                                );
                              },
                            ),
                          _tvListTile(
                            leading: Icon(
                              _sleepAtEnd ? Icons.radio_button_checked : Icons.radio_button_off,
                              color: _sleepAtEnd ? Colors.white : Colors.white54,
                            ),
                            title: Text(AppLocalizations.of(context).playerSleepEndOfVideo, style: TextStyle(color: Colors.white)),
                            onTap: () async {
                              if (!await _gate()) return;
                              _setSleepTimer(endOfVideo: true);
                              setSheet(() {});
                            },
                          ),
                        ],
                      ),
                    ),
                  const Divider(color: Colors.white12, height: 1),
                  // Audio delay (manual A/V sync) - Android only; AetherEngine
                  // exposes no audio-offset hook on iOS, and the mpv fallback
                  // has no PCM pipeline to delay, so the section is Media3-only.
                  if (defaultTargetPlatform == TargetPlatform.android &&
                      !_mpvReady) ...[
                    _tvListTile(
                      leading: const Icon(Icons.graphic_eq, color: Colors.white70),
                      title: Text(AppLocalizations.of(context).playerAudioDelay, style: TextStyle(color: Colors.white)),
                      subtitle: Text(
                        _audioDelayMs == 0
                            ? AppLocalizations.of(context).commonOff
                            : _audioDelayMs > 0
                                ? AppLocalizations.of(context).playerAudioLater(
                                    (_audioDelayMs / 1000).toStringAsFixed(1))
                                : AppLocalizations.of(context).playerAudioEarlier(
                                    (_audioDelayMs / 1000).toStringAsFixed(1)),
                        style: const TextStyle(color: Colors.white54, fontSize: 12),
                      ),
                      trailing: Icon(expandAudioDelay ? Icons.expand_less : Icons.expand_more, color: Colors.white54),
                      onTap: () => setSheet(() => expandAudioDelay = !expandAudioDelay),
                    ),
                    if (expandAudioDelay)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                        child: Column(
                          children: [
                            Slider(
                              value: _audioDelayMs.toDouble(),
                              min: -5000,
                              max: 5000,
                              divisions: 100,
                              label: '${(_audioDelayMs / 1000).toStringAsFixed(1)} s',
                              onChanged: (v) {
                                final ms = v.round();
                                setState(() => _audioDelayMs = ms);
                                _exo?.setAudioDelay(ms);
                              },
                            ),
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton(
                                onPressed: () {
                                  setState(() => _audioDelayMs = 0);
                                  _exo?.setAudioDelay(0);
                                  setSheet(() {});
                                },
                                child: Text('Reset', style: TextStyle(color: Colors.white70)),
                              ),
                            ),
                          ],
                        ),
                      ),
                    const Divider(color: Colors.white12, height: 1),
                    _tvListTile(
                      leading: Icon(
                        Icons.tune,
                        color: _ac3Volume.isDefault || _liveAudioPassthrough || !_audioTranscodeEnabled
                            ? Colors.white70
                            : const Color(0xFF7C8BFF),
                      ),
                      title: Text(AppLocalizations.of(context).playerVolumeAmpChannels, style: TextStyle(color: Colors.white)),
                      subtitle: Text(
                        !_audioTranscodeEnabled
                            ? AppLocalizations.of(context).playerVolumeAmpOff
                            : _liveAudioPassthrough
                                ? AppLocalizations.of(context).playerVolumeAmpBypassed
                                : _ac3Volume.summaryLabel(),
                        style: const TextStyle(color: Colors.white54, fontSize: 12),
                      ),
                      trailing: Icon(expandAc3Volume ? Icons.expand_less : Icons.expand_more, color: Colors.white54),
                      onTap: () => setSheet(() => expandAc3Volume = !expandAc3Volume),
                    ),
                    if (expandAc3Volume)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                        child: Ac3VolumeControls(
                          config: _ac3Volume,
                          darkSurface: true,
                          transcodeAllFormats: _audioTranscodeEnabled && _audioTranscodeAllFormats,
                          statusNote: !_audioTranscodeEnabled
                              ? AppLocalizations.of(context).playerVolumeAmpEnable
                              : (_liveAudioPassthrough
                                  ? AppLocalizations.of(context).playerVolumeAmpBypassNote
                                  : null),
                          onChanged: (next) {
                            setState(() => _ac3Volume = next);
                            setSheet(() {});
                            _exo?.setAc3VolumeConfig(next);
                            if (!_inTests) unawaited(Ac3VolumeStore.save(next));
                          },
                        ),
                      ),
                    const Divider(color: Colors.white12, height: 1),
                  ],
                  // A-B repeat dropdown (Phase 2)
                  _tvListTile(
                    leading: Icon(
                      Icons.loop,
                      color: _abA != null && _abB != null
                          ? const Color(0xFF7C8BFF)
                          : Colors.white70,
                    ),
                    title: Text(AppLocalizations.of(context).playerABRepeat, style: TextStyle(color: Colors.white)),
                    subtitle: Text(
                      _abA != null && _abB != null
                          ? '${_formatDuration(Duration(milliseconds: _abA!))} – ${_formatDuration(Duration(milliseconds: _abB!))}'
                          : _abA != null
                              ? AppLocalizations.of(context).playerABPickB(
                                  _formatDuration(Duration(milliseconds: _abA!)))
                              : AppLocalizations.of(context).commonOff,
                      style: const TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                    trailing: Icon(expandAB ? Icons.expand_less : Icons.expand_more, color: Colors.white54),
                    onTap: () => setSheet(() => expandAB = !expandAB),
                  ),
                  if (expandAB)
                    Padding(
                      padding: const EdgeInsets.only(left: 12),
                      child: Column(
                        children: [
                          _tvListTile(
                            leading: const Icon(Icons.flag, color: Colors.white54),
                            title: Text(AppLocalizations.of(context).playerABSetA, style: TextStyle(color: Colors.white)),
                            onTap: () async {
                              if (!await _gate()) return;
                              setState(() => _abA = _position.inMilliseconds);
                              setSheet(() {});
                            },
                          ),
                          _tvListTile(
                            leading: const Icon(Icons.flag, color: Colors.white54),
                            title: Text(AppLocalizations.of(context).playerABSetB, style: TextStyle(color: Colors.white)),
                            onTap: () async {
                              if (!await _gate()) return;
                              setState(() => _abB = _position.inMilliseconds);
                              setSheet(() {});
                            },
                          ),
                          _tvListTile(
                            leading: const Icon(Icons.clear, color: Colors.white54),
                            title: Text('Clear', style: TextStyle(color: Colors.white)),
                            onTap: () {
                              setState(() {
                                _abA = null;
                                _abB = null;
                              });
                              setSheet(() {});
                            },
                          ),
                        ],
                      ),
                    ),
                  const Divider(color: Colors.white12, height: 1),
                  // Subtitle appearance (moved here from the app Settings
                  // screen - it belongs next to the CC picker it configures).
                  _tvListTile(
                    leading: const Icon(Icons.closed_caption, color: Colors.white70),
                    title: Text(AppLocalizations.of(context).playerSubtitleSettings, style: TextStyle(color: Colors.white)),
                    subtitle: Text(AppLocalizations.of(context).playerSubtitleSettingsDesc, style: TextStyle(color: Colors.white54, fontSize: 12)),
                    trailing: const Icon(Icons.chevron_right, color: Colors.white54),
                  onTap: () async {
                    final navigator = Navigator.of(context);
                    final sheetNavigator = Navigator.of(sheetContext);
                    if (!await _gate()) return;
                    if (!mounted) return;
                    sheetNavigator.pop();
                    await navigator.push(
                      MaterialPageRoute<void>(
                        builder: (_) => const SubtitleSettingsScreen(),
                      ),
                    );
                    // Re-apply the (possibly changed) style to the live
                    // player - the settings screen only persists; without
                    // this the change only landed on the NEXT open.
                    if (!mounted) return;
                    try {
                      final style = await SubtitleStyle.load();
                      await _exo?.setSubtitleStyle(style);
                      _subtitleStyle = style;
                      if (_mpvReady && _mpvPlayer != null) {
                        await _applyMpvSubtitleStyle(_mpvPlayer!);
                      }
                      final delayChanged = style.delayMs != _subtitleDelayMs;
                      _subtitleDelayMs = style.delayMs;
                      if (delayChanged &&
                          Platform.isAndroid &&
                          !_mpvReady &&
                          (_subtitleTracks.isNotEmpty || _subtitleOn)) {
                        await _reopenAt(_position, _duration);
                      }
                    } catch (_) {}
                    // Rebuild the MPV Flutter subtitle overlay - without this
                    // the new fontSize/sizeMultiplier only lands on the next
                    // unrelated setState (rotation, position tick while
                    // playing), so portrait size changes looked dead.
                    if (mounted) setState(() {});
                  },
                  ),
                  const Divider(color: Colors.white12, height: 1),
                  // Video decoder mode (Auto/Hardware/Software). Applies to
                  // both engines: Media3 via the native MediaCodecSelector,
                  // libmpv via the `hwdec` property. Android-only UI.
                  if (defaultTargetPlatform == TargetPlatform.android) ...[
                    _tvListTile(
                      leading: const Icon(Icons.memory, color: Colors.white70),
                      title: Text(AppLocalizations.of(context).playerVideoDecoder, style: TextStyle(color: Colors.white)),
                      subtitle: Text(_decoderMode.label, style: const TextStyle(color: Colors.white54, fontSize: 12)),
                      trailing: Icon(expandDecoder ? Icons.expand_less : Icons.expand_more, color: Colors.white54),
                      onTap: () => setSheet(() => expandDecoder = !expandDecoder),
                    ),
                    if (expandDecoder)
                      Padding(
                        padding: const EdgeInsets.only(left: 12),
                        child: Column(
                          children: [
                            for (final m in DecoderMode.values)
                              if (m != DecoderMode.ffmpegVideo)
                              _tvListTile(
                                leading: Icon(
                                  _decoderMode == m ? Icons.radio_button_checked : Icons.radio_button_off,
                                  color: _decoderMode == m ? Colors.white : Colors.white54,
                                ),
                                title: Text(m.label, style: const TextStyle(color: Colors.white)),
                                subtitle: Text(
                                  switch (m) {
                                    DecoderMode.hw => AppLocalizations.of(context).playerDecoderHw,
                                    DecoderMode.sw => AppLocalizations.of(context).playerDecoderSw,
                                    _ => AppLocalizations.of(context).playerDecoderAuto,
                                  },
                                  style: const TextStyle(color: Colors.white38, fontSize: 11),
                                ),
                                onTap: () async {
                                  if (m != _decoderMode) {
                                    setState(() => _decoderMode = m);
                                    setSheet(() {});
                                    await DecoderModeStore.save(m);
                                    if (_mpvReady) {
                                      // Live-apply hwdec on the running mpv
                                      // engine; no reopen needed.
                                      if (mounted) {
                                        await _applyMpvHwdec(_mpvPlayer!);
                                        if (sheetContext.mounted) Navigator.of(sheetContext).pop();
                                      }
                                      return;
                                    }
                                    // Live: reopen at same position so the
                                    // fresh MediaCodecSelector query picks the
                                    // new decoder (HW vs SW) immediately.
                                    if (!sheetContext.mounted) {
                                      if (mounted) await _reopenAt(_position, _duration);
                                      return;
                                    }
                                    Navigator.of(sheetContext).pop();
                                    if (mounted) await _reopenAt(_position, _duration);
                                  }
                                },
                              ),
                            Padding(
                              padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
                              child: Text(AppLocalizations.of(context).playerDecoderReopen, style: TextStyle(color: Colors.white38, fontSize: 11)),
                            ),
                          ],
                        ),
                      ),
                    const Divider(color: Colors.white12, height: 1),
                  ],
                  // Night Mode applies on both engines' platforms: Android
                  // routes it through Media3 (PCM gain + limiter, +4 dB
                  // night), iOS through the engine's AudioShaping
                  // (Compressor.night).
                  //
                  // Volume boost and bass boost are ANDROID-ONLY now. On iOS
                  // both are engine DSP, and every DSP change rebuilds the
                  // audio session at the playhead - a video reload - so a
                  // boost that rode the volume swipe reloaded the picture on
                  // every step. The bass row was also gated behind spatial
                  // audio being engaged, so it was unreachable without
                  // spatial-audio headphones.
                  if (defaultTargetPlatform == TargetPlatform.android ||
                      defaultTargetPlatform == TargetPlatform.iOS) ...[
                    // Volume Boost no longer lives here. It is a gesture, not a
                    // slider: swipe the right half of the player past 100% and
                    // the extra travel becomes over-amplification, gated by
                    // Settings -> Audio -> Volume boost. A slider here could
                    // only ever set a value the gesture then overwrites, which
                    // is the #41 "boost works until I touch volume" bug in a
                    // second location.
                    // Bass Boost appears only while platform spatial audio
                    // is actually engaged - it exists to offset the HRTF
                    // low-end thinning of virtualized surround.
                    if (_liveSpatial == 'on' &&
                        defaultTargetPlatform == TargetPlatform.android) ...[
                      const Divider(color: Colors.white12, height: 1),
                      _tvListTile(
                        leading: const Icon(Icons.music_note, color: Colors.white70),
                        title: Text(AppLocalizations.of(context).playerBassBoostTitle, style: TextStyle(color: Colors.white)),
                        subtitle: Text(
                          ['Off', AppLocalizations.of(context).playerBassLow, AppLocalizations.of(context).playerBassMedium, 'High'][_liveBass.clamp(0, 3)],
                          style: const TextStyle(color: Colors.white54, fontSize: 12),
                        ),
                        trailing: Icon(expandBass ? Icons.expand_less : Icons.expand_more, color: Colors.white54),
                        onTap: () => setSheet(() => expandBass = !expandBass),
                      ),
                      if (expandBass)
                        Padding(
                          padding: const EdgeInsets.only(left: 12),
                          child: Column(
                            children: [
                              for (final level in [0, 1, 2, 3])
                                _tvListTile(
                                  leading: Icon(
                                    _liveBass == level ? Icons.radio_button_checked : Icons.radio_button_off,
                                    color: _liveBass == level ? Colors.white : Colors.white54,
                                  ),
                                  title: Text(
                                    [
                                      AppLocalizations.of(context).commonOff,
                                      AppLocalizations.of(context).playerBassLow,
                                      AppLocalizations.of(context).playerBassMedium,
                                      AppLocalizations.of(context).playerBassHigh,
                                    ][level],
                                    style: const TextStyle(color: Colors.white),
                                  ),
                                  onTap: () async {
                                    // Turning the DSP on is gated; returning
                                    // to Off always stays free.
                                    if (level > 0 && !await _gate()) return;
                                    setState(() => _liveBass = level);
                                    setSheet(() {});
                                    _exo?.setBassBoost(level);
                                  },
                                ),
                            ],
                          ),
                        ),
                    ],
                    const Divider(color: Colors.white12, height: 1),
                    _tvListTile(
                      leading: const Icon(Icons.nights_stay, color: Colors.white70),
                      title: Text(AppLocalizations.of(context).playerNightModeTitle, style: TextStyle(color: Colors.white)),
                      subtitle: Text(
                        _nightMode
                            ? AppLocalizations.of(context).playerNightModeOnDesc
                            : AppLocalizations.of(context).commonOff,
                        style: const TextStyle(color: Colors.white54, fontSize: 12),
                      ),
                      trailing: Switch(
                        value: _nightMode,
                        onChanged: (v) async {
                          if (v && !await _gate()) return;
                          setState(() => _nightMode = v);
                          setSheet(() {});
                          if (_mpvReady) {
                            await _applyMpvVolume();
                          } else {
                            _exo?.setNightMode(v);
                          }
                          await NightModeStore.save(v);
                        },
                      ),
                      onTap: () async {
                        final v = !_nightMode;
                        if (v && !await _gate()) return;
                        setState(() => _nightMode = v);
                        setSheet(() {});
                        if (_mpvReady) {
                          await _applyMpvVolume();
                        } else {
                          _exo?.setNightMode(v);
                        }
                        await NightModeStore.save(v);
                      },
                    ),
                    const Divider(color: Colors.white12, height: 1),
                  ],
                  _tvListTile(
                    leading: const Icon(Icons.skip_next, color: Colors.white70),
                    title: Text(AppLocalizations.of(context).playerAutoPlayNext, style: TextStyle(color: Colors.white)),
                    subtitle: Text(
                      _autoPlayNext
                          ? AppLocalizations.of(context).playerOnLabel
                          : AppLocalizations.of(context).commonOff,
                      style: const TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                    trailing: Switch(
                      value: _autoPlayNext,
                      onChanged: (v) async {
                        setState(() => _autoPlayNext = v);
                        setSheet(() {});
                        final prefs = await SharedPreferences.getInstance();
                        await prefs.setBool(kAutoPlayNextKey, v);
                      },
                    ),
                    onTap: () async {
                      final v = !_autoPlayNext;
                      setState(() => _autoPlayNext = v);
                      setSheet(() {});
                      final prefs = await SharedPreferences.getInstance();
                      await prefs.setBool(kAutoPlayNextKey, v);
                    },
                  ),
                  const Divider(color: Colors.white12, height: 1),
                  _tvListTile(
                    leading: const Icon(Icons.timer_outlined, color: Colors.white70),
                    title: Text(AppLocalizations.of(context).playerSubtitleDelay, style: TextStyle(color: Colors.white)),
                    subtitle: Text(_subtitleDelayLabel(_subtitleDelayMs), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                    trailing: Icon(expandSubtitleDelay ? Icons.expand_less : Icons.expand_more, color: Colors.white54),
                    onTap: () => setSheet(() => expandSubtitleDelay = !expandSubtitleDelay),
                  ),
                  if (expandSubtitleDelay)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Column(
                        children: [
                          Slider(
                            value: _subtitleDelayMs.toDouble().clamp(-30000, 30000).toDouble(),
                            min: -30000,
                            max: 30000,
                            divisions: 60,
                            label: _subtitleDelayLabel(_subtitleDelayMs),
                            onChanged: (v) {
                              final ms = v.round();
                              setState(() => _subtitleDelayMs = ms);
                              setSheet(() {});
                            },
                            onChangeEnd: (v) async {
                              await _applySubtitleDelay(v.round(), setSheet);
                            },
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              TextButton(onPressed: () async {
                                await _applySubtitleDelay(0, setSheet);
                              }, child: Text(AppLocalizations.of(context).commonReset)),
                              Text(_subtitleDelayLabel(_subtitleDelayMs), style: const TextStyle(color: Colors.white70, fontSize: 12)),
                              Row(
                                children: [
                                  IconButton(icon: const Icon(Icons.remove, color: Colors.white70), onPressed: () async {
                                    await _applySubtitleDelay((_subtitleDelayMs - 500).clamp(-30000, 30000), setSheet);
                                  }),
                                  IconButton(icon: const Icon(Icons.add, color: Colors.white70), onPressed: () async {
                                    await _applySubtitleDelay((_subtitleDelayMs + 500).clamp(-30000, 30000), setSheet);
                                  }),
                                ],
                              ),
                            ],
                          ),
                          Text(AppLocalizations.of(context).playerSubtitleDelayLiveNote, style: const TextStyle(color: Colors.white38, fontSize: 11)),
                        ],
                      ),
                    ),
                  // Skip intro / recap / credits rows (issue #60) - chapter
                  // names and AniSkip segments alike; shown even without
                  // container chapters.
                  if (_allSkipSegments.isNotEmpty) ...[
                    const Divider(color: Colors.white12, height: 1),
                    for (final entry in [
                      (SkipSegmentKind.intro, Icons.skip_next, AppLocalizations.of(context).playerSkipIntro),
                      (SkipSegmentKind.recap, Icons.replay, AppLocalizations.of(context).playerSkipRecap),
                      (SkipSegmentKind.credits, Icons.fast_forward, AppLocalizations.of(context).playerSkipCredits),
                    ])
                      () {
                        final s =
                            SkipSegments.firstOf(_allSkipSegments, entry.$1);
                        if (s == null) return const SizedBox.shrink();
                        final target = entry.$1 == SkipSegmentKind.credits
                            ? s.startMs
                            : s.endMs;
                        if (_position.inMilliseconds >= target) {
                          return const SizedBox.shrink();
                        }
                        return _tvListTile(
                          leading: Icon(entry.$2, color: Colors.white70),
                          title: Text(entry.$3,
                              style: const TextStyle(color: Colors.white)),
                          subtitle: Text(
                              AppLocalizations.of(context).playerSkipTo(
                                  _formatDuration(Duration(milliseconds: target))),
                              style: const TextStyle(
                                  color: Colors.white54, fontSize: 12)),
                          onTap: () {
                            Navigator.of(sheetContext).pop();
                            _skipSegment(s);
                          },
                        );
                      }(),
                  ],
                  if (_chapters.isNotEmpty) ...[
                    const Divider(color: Colors.white12, height: 1),
                    _tvListTile(
                      leading: const Icon(Icons.format_list_numbered, color: Colors.white70),
                      title: Text(AppLocalizations.of(context).playerChapters, style: TextStyle(color: Colors.white)),
                      subtitle: Text(AppLocalizations.of(context).playerChapterCount(_chapters.length), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                      trailing: Icon(expandChapters ? Icons.expand_less : Icons.expand_more, color: Colors.white54),
                      onTap: () => setSheet(() => expandChapters = !expandChapters),
                    ),
                    if (expandChapters)
                      Padding(
                        padding: const EdgeInsets.only(left: 12),
                        child: Column(
                          children: [
                            for (int i = 0; i < _chapters.length; i++)
                              Builder(builder: (context) {
                                final ch = _chapters[i];
                                final next = i + 1 < _chapters.length ? _chapters[i + 1].startMs : ch.endMs;
                                final posMs = _position.inMilliseconds;
                                final isCurrent = posMs >= ch.startMs && (next == null || posMs < next);
                                return _tvListTile(
                                  leading: Icon(
                                    isCurrent ? Icons.play_arrow : Icons.history_edu_outlined,
                                    color: isCurrent ? Theme.of(context).colorScheme.primary : Colors.white54,
                                  ),
                                  title: Text(ch.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                                      style: TextStyle(color: isCurrent ? Colors.white : Colors.white70, fontWeight: isCurrent ? FontWeight.w600 : FontWeight.w400)),
                                  subtitle: Text(_formatDuration(Duration(milliseconds: ch.startMs)), style: const TextStyle(color: Colors.white38, fontSize: 12)),
                                  onTap: () {
                                    Navigator.of(sheetContext).pop();
                                    _seekBackend(Duration(milliseconds: ch.startMs));
                                    if (!_playing && !_completed && !_mpvReady) {
                                      _exo?.play();
                                    }
                                  },
                                );
                              }),
                          ],
                        ),
                      ),
                  ],
                  // Download to device - only for network sources (not FTP or local).
                  if (_current.playbackSource != null &&
                      _current.playbackSource != PlaybackSource.files &&
                      _current.playbackSource != PlaybackSource.ftp) ...[
                    const Divider(color: Colors.white12, height: 1),
                    _tvListTile(
                      leading: const Icon(Icons.file_download_outlined, color: Colors.white70),
                      title: Text(AppLocalizations.of(context).playerDownloadToDevice, style: TextStyle(color: Colors.white)),
                      onTap: () async {
                        Navigator.of(sheetContext).pop();
                        if (!await _gate()) return;
                        _downloadToDevice();
                      },
                    ),
                  ],
                  _tvListTile(
                    leading: const Icon(Icons.download_done, color: Colors.white70),
                    title: Text(AppLocalizations.of(context).downloadTitle, style: TextStyle(color: Colors.white)),
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      _openDownloads();
                    },
                  ),
                  if (Platform.isAndroid) ...[
                    const Divider(color: Colors.white12, height: 1),
                    _tvListTile(
                      leading: const Icon(Icons.open_in_new, color: Colors.white70),
                      title: Text(AppLocalizations.of(context).playerOpenExternal, style: TextStyle(color: Colors.white)),
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        _openInExternalPlayer();
                      },
                    ),
                  ],
                  SizedBox(height: 8),
                ],
              ),
            );
          },
        ),
      ),
    ),
    );
    _sheetSetSheet = null;
  }

  Future<void> _applySubtitleDelay(int ms, StateSetter setSheet) async {
    setState(() => _subtitleDelayMs = ms);
    setSheet(() {});
    try {
      final style = await SubtitleStyle.load();
      final updated = style.copyWith(delayMs: ms);
      await updated.save();
      await _exo?.setSubtitleStyle(updated);
      _subtitleStyle = updated;
      if (_mpvReady && _mpvPlayer != null) {
        final player = _mpvPlayer!;
        final platform = player.platform;
        if (platform is! NativePlayer || _inTests) return;
        // mpv sub-delay is in seconds; positive = subtitle appears later.
        await platform.setProperty('sub-delay', '${ms / 1000.0}');
      }
      if (Platform.isAndroid && !_mpvReady && (_subtitleTracks.isNotEmpty || _subtitleOn)) {
        await _reopenAt(_position, _duration);
      }
      if (mounted) setState(() {});
    } catch (_) {}
  }

  /// Hardware-keyboard shortcuts for players without a remote (iPad with a
  /// keyboard, Chromebook, desktop builds).
  ///
  /// TV remotes never reach this: their D-pad handling is above and
  /// deliberately different - arrow keys move focus there, so stealing them
  /// for seeking would break navigation. Returns true when the key was used.
  ///
  /// Arrow seeking applies only while the controls are hidden; with them
  /// visible the arrows still move focus between the transport buttons.
  /// Play/pause and fullscreen ignore key repeats, or holding K would toggle
  /// playback dozens of times.
  bool _handleKeyboardShortcut(
    LogicalKeyboardKey key, {
    required bool keyDown,
  }) {
    if (key == LogicalKeyboardKey.keyK || key == LogicalKeyboardKey.space) {
      if (keyDown) unawaited(_togglePlayPause());
      _showControls();
      return true;
    }
    if (key == LogicalKeyboardKey.keyJ) {
      _seekBy(const Duration(seconds: -10));
      return true;
    }
    if (key == LogicalKeyboardKey.keyL) {
      _seekBy(const Duration(seconds: 10));
      return true;
    }
    if (key == LogicalKeyboardKey.keyF) {
      if (keyDown) unawaited(_toggleFullscreen());
      return true;
    }
    if (!_controlsVisible &&
        (key == LogicalKeyboardKey.arrowLeft ||
            key == LogicalKeyboardKey.arrowRight)) {
      _seekBy(Duration(
        seconds: key == LogicalKeyboardKey.arrowLeft ? -10 : 10,
      ));
      return true;
    }
    return false;
  }

  void _seekBy(Duration delta) {
    if (_touchLocked) return;
    if (_mpvReady) {
      unawaited(_mpvSeek(_position + delta));
    } else {
      _seekBackend(_position + delta);
    }
    _showControls();
  }

  /// Chapter jump (issue #40). The target comes from [ChapterNav] rather than a
  /// tracked index, so it stays correct after a resume, an external bookmark
  /// jump, or a seek that did not come from these buttons.
  void _gotoChapter(ExoChapter chapter, String verb) {
    if (_touchLocked) return;
    final target = Duration(milliseconds: chapter.startMs);
    final wasCompleted = _completed;
    _completed = false;
    _seekBackend(target);
    if (wasCompleted) {
      // Seeking off the end must restart playback, or the replay icon stays up
      // and the video never starts (same rule as _onSeekEnd).
      final mpv = _mpvPlayer;
      if (_mpvReady && mpv != null) {
        unawaited(mpv.play());
      } else {
        _exo?.play();
      }
    }
    _showChapterToast('$verb · ${chapter.title}');
    _showControls();
  }

  // ---------------------------------------------------------------------------
  // Skip intro / recap / credits (chapter names + AniSkip, issue #60)
  // ---------------------------------------------------------------------------

  /// All skip segments: chapter-name-derived merged with remote (AniSkip).
  /// Per kind the chapter wins when it labels one - a named chapter matches
  /// this exact file; remote fills the kinds the chapters don't label.
  List<SkipSegment> get _allSkipSegments =>
      SkipSegments.merge(SkipSegments.fromChapters(_chapters), _remoteSegments);

  /// The segment the pill offers right now (playhead inside it, or it starts
  /// within 5 s). Null in auto/off mode - auto seeks without a prompt.
  SkipSegment? get _promptSegment => _skipMode == SkipMode.prompt
      ? SkipSegments.promptable(_allSkipSegments, _position.inMilliseconds)
      : null;

  bool get _skipIntroVisible {
    final p = _promptSegment;
    return _backendReady && !_inPip && p != null && !_skipPillExpired;
  }

  /// Drives the skip-pill auto-hide. Called on every position tick (both
  /// engines) and whenever the segment list changes, so the pill reappears
  /// for 5 s when a segment starts, and hides 5 s after entry.
  ///
  /// [_skipPillWasInside] is what makes the timer fire exactly once: without
  /// it, "still inside and expired" would read as a re-entry on every tick,
  /// re-arm the timer, and the pill would never hide at all.
  void _updateSkipPill() {
    final p = _promptSegment;
    if (p == null || !_backendReady || _inPip) {
      // The pill is not showing, so nothing may stay bound or armed: dropping
      // the state here is what lets a later re-entry re-show it for 5 s.
      _resetSkipPill();
      return;
    }
    final inside =
        SkipSegments.inside(_allSkipSegments, _position.inMilliseconds) == p;
    if (p != _skipPillSegment ||
        (inside && _skipPillExpired && !_skipPillWasInside)) {
      _skipPillSegment = p;
      _skipPillExpired = false;
      _skipPillTimer?.cancel();
      _skipPillTimer = null;
    }
    _skipPillWasInside = inside;
    // Issue #68: with auto-hide OFF the pill stays visible for the whole
    // segment - the timer is simply never armed.
    if (!_skipPillAutoHide ||
        _skipPillExpired ||
        _skipPillTimer != null ||
        !inside) {
      return;
    }
    _skipPillTimer = Timer(_skipPillVisibleFor, () {
      if (!mounted) return;
      setState(() => _skipPillExpired = true);
    });
  }

  /// Per-open reset of the skip-pill auto-hide state.
  void _resetSkipPill() {
    _skipPillTimer?.cancel();
    _skipPillTimer = null;
    _skipPillSegment = null;
    _skipPillExpired = false;
    _skipPillWasInside = false;
  }

  void _maybeRemoteSkipLookup() {
    if (_remoteSkipLookedUp || _remoteSkipInFlight) return;
    if (_skipMode == SkipMode.off) {
      _remoteSkipLookedUp = true;
      return;
    }
    // Chapter names already cover every kind - no network call.
    final chapterSegs = SkipSegments.fromChapters(_chapters);
    final covered = SkipSegmentKind.values
        .every((k) => chapterSegs.any((s) => s.kind == k));
    if (covered) {
      _remoteSkipLookedUp = true;
      return;
    }
    final meta = _tmdbMeta;
    final tmdbId = meta?.movie.tmdbId;
    if (meta == null || tmdbId == null) {
      // Issue #65 cold-cache race: on a first play the TMDB resolve is still
      // in flight when the first playback event fires this. Do NOT latch -
      // _onTmdbChanged / the resolve callback re-fire once the match lands,
      // and latching here is exactly why the pill only appeared on the
      // second play.
      return;
    }
    final durMs =
        _duration.inMilliseconds > 0 ? _duration.inMilliseconds : null;
    if (meta.movie.kind == TmdKind.tv) {
      final wide = TmdService.instance.metaWithSeasons(meta);
      final ep = resolvedPlayerEpisode(
        title: _current.title,
        seasonNumber: _current.seasonNumber,
        episodeNumber: _current.episodeNumber,
        folderSeason: meta.folderSeason,
        firstAvailableSeason: _firstCachedSeason(wide),
      );
      if (ep == null) {
        if (wide != null && wide.seasons.isEmpty) {
          // Seasons are not cached yet (new show, first episode) - same race
          // one level down: retry when the season fetch lands, don't latch.
          return;
        }
        _remoteSkipLookedUp = true;
        _introDbFallback();
        return;
      }
      _remoteSkipLookedUp = true;
      _remoteSkipInFlight = true;
      // api.introdb.app first (reads not rate-limited), TheIntroDB v4 second
      // (TMDB-keyed, covers live-action TV), AniSkip third (MAL-keyed,
      // anime). All three are cached per episode; the merge takes the first
      // source that has data for each segment kind, so .org's anonymous
      // window is only spent on kinds .app lacks (issue #75).
      unawaited(_mergeRemoteSegments([
        IntroDbAppClient().mediaSegments(
          tmdbTvId: tmdbId,
          providerKey: meta.movie.providerKey,
          kind: meta.movie.kind,
          season: ep.season,
          episode: ep.episode,
        ),
        IntroDbClient().mediaSegments(
            tmdbId: tmdbId,
            season: ep.season,
            episode: ep.episode,
            durationMs: durMs),
        AniskipClient().segmentsForEpisode(
          tmdbTvId: tmdbId,
          providerKey: meta.movie.providerKey,
          title: meta.movie.title,
          season: ep.season,
          episode: ep.episode,
          durationMs: durMs,
        ),
      ]).then((answered) {
        // A non-null answer from any source is the only honest "we are
        // online" signal - start the season prefetch on it, so an offline
        // play never spends a timeout per sibling on a dead network.
        if (answered) {
          _prefetchSeasonSkipSegments(meta: meta, tmdbId: tmdbId, ep: ep);
        }
      }));
    } else {
      // Movie: api.introdb.app and TheIntroDB are both TMDB-keyed and cover
      // movies directly; AniSkip has no movie endpoint (it is MAL-keyed).
      _remoteSkipLookedUp = true;
      _remoteSkipInFlight = true;
      unawaited(_mergeRemoteSegments([
        IntroDbAppClient().mediaSegments(
          tmdbTvId: tmdbId,
          providerKey: meta.movie.providerKey,
          kind: meta.movie.kind,
          isMovie: true,
        ),
        IntroDbClient().mediaSegments(tmdbId: tmdbId, durationMs: durMs),
      ]));
    }
  }

  /// Fetch several remote segment lists and merge them per kind - earlier
  /// sources win (api.introdb.app first, TheIntroDB second, AniSkip third).
  /// Falls back to the legacy opt-in IntroDB define when every source comes
  /// back empty/failed.
  ///
  /// Returns whether at least one source ANSWERED (a non-null result) - the
  /// only honest "we are online" signal available for the season prefetch,
  /// which must not spend timeouts on siblings when the device is offline
  /// (issue #75).
  Future<bool> _mergeRemoteSegments(
      List<Future<List<SkipSegment>?>> futures) async {
    var answered = false;
    try {
      final results = await Future.wait(futures);
      if (!mounted) return false;
      final merged = <SkipSegment>[];
      for (final r in results) {
        if (r != null) answered = true;
        if (r == null) continue;
        for (final kind in SkipSegmentKind.values) {
          if (merged.any((s) => s.kind == kind)) continue;
          merged.addAll(r.where((s) => s.kind == kind));
        }
      }
      if (merged.isNotEmpty) {
        // Issue #65: the setState re-evaluates _promptSegment against the
        // CURRENT playhead, so the pill pops up the moment the in-flight
        // fetch lands - even when playback started at 00:00 while the
        // request was still running.
        setState(() => _remoteSegments = merged);
        // The pill can pop up the moment this lands: re-run the auto-hide
        // state machine so a segment the playhead is already inside has a
        // 5 s hide window rather than sitting there for its whole length.
        _updateSkipPill();
      } else {
        _introDbFallback();
      }
      return answered;
    } catch (_) {
      if (mounted) _introDbFallback();
      return false;
    } finally {
      _remoteSkipInFlight = false;
    }
  }

  /// Prefetch the skip segments of the rest of the folder's episodes while
  /// online (issue #75), so an OFFLINE play of any of them still shows the
  /// pill.
  ///
  /// Scope is the folder being played from - an episode the folder does not
  /// hold cannot be played offline, so fetching its timestamps would spend
  /// the community APIs' budgets on nothing. Latched per show+season for the
  /// life of this player screen (a folder that later gains episodes
  /// prefetches them on its next open), and fire-and-forget: it must never
  /// block, slow or alter playback.
  void _prefetchSeasonSkipSegments({
    required TmdMeta meta,
    required int tmdbId,
    required ({int season, int episode}) ep,
  }) {
    final latch = 'skipPrefetch:$tmdbId:S${ep.season}';
    if (!_skipPrefetchLatch.add(latch)) return;
    AppDebugLog.mark('skip prefetch: $latch start');
    unawaited(_orderedSiblings().then((siblings) {
      if (siblings == null || siblings.isEmpty || !mounted) return;
      final numbers = episodeNumbersForPrefetch(
        siblings: siblings
            .map((v) => (
                  name: v.title,
                  seasonNumber: v.seasonNumber,
                  episodeNumber: v.episodeNumber,
                ))
            .toList(),
        currentSeason: ep.season,
        currentEpisode: ep.episode,
        // The playing episode's own resolved season is the folder's season:
        // an anime folder with no season tag (`[01]`) resolves through it.
        folderSeason: ep.season,
      );
      if (numbers.isEmpty) {
        AppDebugLog.mark('skip prefetch: $latch nothing to fetch');
        return;
      }
      unawaited(SkipSegmentPrefetch.season(
        tmdbTvId: tmdbId,
        providerKey: meta.movie.providerKey,
        title: meta.movie.title,
        season: ep.season,
        episodes: numbers,
      ).then((_) {
        if (mounted) {
          AppDebugLog.mark(
              'skip prefetch: $latch done (${numbers.length} episodes)');
        }
      }));
    }));
  }

  /// Legacy opt-in IntroDB lookup (--dart-define=INTRODB_BASE_URL), used only
  /// when AniSkip has nothing for the title. Fires at most once per open
  /// (issue #65: the lookup is no longer latched while metadata is missing, so
  /// this needs its own latch).
  void _introDbFallback() {
    if (!IntroDb.available || _introDbFallbackFired) return;
    _introDbFallbackFired = true;
    final title = _displayTitle;
    final durMs = _duration.inMilliseconds;
    unawaited(IntroDb.lookup(
            title: title, durationMs: durMs > 0 ? durMs : null)
        .then((r) {
      if (r == null || !mounted) return;
      final segs = <SkipSegment>[
        if (r.introEndMs != null && r.introEndMs! > 0)
          SkipSegment(
              startMs: 0, endMs: r.introEndMs!, kind: SkipSegmentKind.intro),
        if (r.creditsStartMs != null && r.creditsStartMs! > 0)
          SkipSegment(
              startMs: r.creditsStartMs!,
              endMs: r.creditsStartMs! + 1,
              kind: SkipSegmentKind.credits),
      ];
      if (segs.isNotEmpty) setState(() => _remoteSegments = segs);
      _updateSkipPill();
    }));
  }

  void _skipSegment(SkipSegment segment) {
    // Issue #62: the skip pill stays usable while controls are locked -
    // skipping an intro is a deliberate action, not a gesture to lock out.
    // Credits seek to the segment START; intro/recap to its END.
    final target = segment.kind == SkipSegmentKind.credits
        ? segment.startMs
        : segment.endMs;
    _seekBackend(Duration(milliseconds: target));
    _showChapterToast('Skipped ${segment.kind.name}');
    if (!_touchLocked) _showControls();
  }



  void _gotoNextChapter() {
    final chapter = ChapterNav.next(_chapters, _position.inMilliseconds);
    if (chapter == null) return;
    _gotoChapter(chapter, 'Next chapter');
  }

  void _gotoPreviousChapter() {
    final positionMs = _position.inMilliseconds;
    final chapter = ChapterNav.previous(_chapters, positionMs);
    if (chapter == null) return;
    // Past its grace window the previous button restarts the chapter playing
    // rather than going back one, so the toast says what actually happened.
    final current = ChapterNav.current(_chapters, positionMs);
    final restartsCurrent = current != null && chapter.startMs == current.startMs;
    _gotoChapter(chapter, restartsCurrent ? 'Restart chapter' : 'Previous chapter');
  }

  /// One chapter-jump button.
  ///
  /// On TV this is a [_TvControlButton] so the D-pad gets its focus ring.
  /// On touch it is a **plain icon, not wrapped in [_TvControlButton] at
  /// all**: suppressing the ring's decoration was not enough, because a
  /// transient glow kept flashing on one button or the other - the ring is
  /// drawn inside a Focus/AnimatedContainer, and Material's own focus/ink
  /// behaviour around a freshly inserted (or newly focused) button still
  /// painted a disc for a frame. Removing the whole widget from the touch path
  /// is the only way to make it impossible rather than merely unlikely.
  Widget _chapterButton({
    Key? key,
    required Icon icon,
    required VoidCallback onPressed,
  }) {
    final enabled = _backendReady && !_inPip;
    if (_isTv) {
      return _TvControlButton(
        key: key,
        onPressed: enabled ? onPressed : null,
        iconSize: 40,
        icon: icon,
        color: Colors.white,
        onFocusChange: (_) => _showControls(),
      );
    }
    return GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: enabled ? onPressed : null,
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: IconTheme.merge(
          data: IconThemeData(
            size: 40,
            color: enabled ? Colors.white : Colors.white24,
          ),
          child: icon,
        ),
      ),
    );
  }

  /// One episode-skip button (issue #77). Same platform split as
  /// [_chapterButton] - a real focusable button on TV, a bare tappable
  /// icon on touch (no Focus in the subtree, so no ring can flash) - but
  /// circled and larger so episode navigation reads differently from
  /// chapter navigation. A null [onPressed] is the dimmed edge state.
  Widget _episodeButton({
    Key? key,
    required IconData icon,
    required VoidCallback? onPressed,
  }) {
    final enabled = onPressed != null && _backendReady && !_inPip;
    if (_isTv) {
      return _TvControlButton(
        key: key,
        onPressed: enabled ? onPressed : null,
        iconSize: 48,
        icon: Icon(icon),
        color: enabled ? Colors.white : Colors.white24,
        onFocusChange: (_) => _showControls(),
      );
    }
    return GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: enabled ? onPressed : null,
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Container(
          width: 64,
          height: 64,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white.withValues(alpha: enabled ? 0.14 : 0.06),
          ),
          child: IconTheme.merge(
            data: IconThemeData(
              size: 44,
              color: enabled ? Colors.white : Colors.white24,
            ),
            child: Icon(icon),
          ),
        ),
      ),
    );
  }

  /// Number of playable siblings in the current folder (audio-only transport
  /// row disables prev/next when there is only one track). Null while loading.
  int? _siblingCount;

  /// 0-based position of the playing file inside the sibling listing
  /// (issue #77 episode buttons). Null while loading, when the folder lists
  /// fewer than two videos, or when the current file is not in the listing.
  int? _siblingsIndex;

  /// Issue #77: the episode prev/next buttons show only when the folder
  /// lists multiple playable videos AND the current file sits in that
  /// listing - standalone movies and unlistable sources show nothing.
  bool get _showEpisodeNav => (_siblingCount ?? 0) > 1 && _siblingsIndex != null;

  /// Audio-only cover style (user request 2026-11-27): false = vinyl disc
  /// (default, scratchable), true = plain rounded cover-art card. Persisted
  /// via [AudioArtStyleStore]; toggled from the player top bar.
  bool _audioPlainArt = false;

  void _toggleAudioArtStyle() {
    setState(() => _audioPlainArt = !_audioPlainArt);
    unawaited(AudioArtStyleStore.instance.setPlainArt(_audioPlainArt));
  }

  /// "In-place lyrics" (user request 2026-11-28): when the playing song has
  /// synced LRC lyrics, a top-bar lyrics button swaps the
  /// centre artwork (vinyl / plain card) for a scrollable lyric list whose
  /// active line is centered and highlighted as the song plays. Session-only.
  bool _showLyrics = false;

  bool get _hasSyncedLyrics => _lyrics.length >= 2 && _lyricsSynced;

  /// Any lyrics at all (synced LRC or plain text, embedded or online).
  bool get _hasLyrics => _hasSyncedLyrics || (_lyricsPlain?.isNotEmpty ?? false);

  /// The in-place lyrics view is currently shown (button on + lyrics exist).
  bool get _lyricsViewOn => _showLyrics && _hasLyrics;

  void _toggleLyricsView() {
    if (!_hasLyrics) return;
    setState(() => _showLyrics = !_showLyrics);
  }

  /// Tap a lyric line in the in-place lyrics view: seek to that line's
  /// timestamp (an absolute, exact seek, user request 2026-11-28).
  void _seekToLyricLine(int ms) {
    if (_touchLocked) return;
    final wasCompleted = _completed;
    _seekBackend(Duration(milliseconds: ms));
    if (wasCompleted) {
      _completed = false;
      final mpv = _mpvPlayer;
      if (_mpvReady && mpv != null) {
        unawaited(mpv.play());
      } else {
        _exo?.play();
      }
    }
    _showControls();
  }

  /// "Artist - Title" guess from the file name, used as the LRCLIB query
  /// when the file has no embedded tags.
  ({String? artist, String? title}) _nameGuess(VideoItem video) {
    final name = video.path ?? video.uri ?? video.title;
    final base = name.split('/').last;
    final dot = base.lastIndexOf('.');
    final stem = dot > 0 ? base.substring(0, dot) : base;
    final dash = stem.indexOf(' - ');
    if (dash > 0) {
      return (artist: stem.substring(0, dash).trim(), title: stem.substring(dash + 3).trim());
    }
    return (artist: null, title: stem.trim());
  }

  /// Online lyrics fallback via LRCLIB (keyless, free). Best-effort; the
  /// result is cached per track so SMB/offline playback reuses it.
  Future<void> _maybeFetchOnlineLyrics(VideoItem video, MediaProbeResult probe) async {
    final guess = _nameGuess(video);
    final track = (probe.audioTitle?.trim().isNotEmpty ?? false)
        ? probe.audioTitle!.trim()
        : guess.title;
    if (track == null || track.isEmpty) return;
    final artist = (probe.audioArtist?.trim().isNotEmpty ?? false)
        ? probe.audioArtist!.trim()
        : guess.artist;
    final album = (probe.audioAlbum?.trim().isNotEmpty ?? false)
        ? probe.audioAlbum!.trim()
        : null;
    final dur = _duration.inSeconds > 0 ? _duration.inSeconds : null;
    final res = await LrclibClient.instance.fetchFor(
      track: track,
      artist: artist,
      album: album,
      durationSeconds: dur,
      cacheKey: video.resumeKey ?? video.path ?? video.uri,
    );
    if (!mounted || res == null) return;
    setState(() {
      if (res.synced != null && isSyncedLrc(res.synced)) {
        _lyrics = parseLrcLines(res.synced);
        _lyricsSynced = true;
        _lyricsPlain = null;
      } else if (res.plain != null) {
        _lyricsPlain = res.plain!
            .split('\n')
            .map((e) => e.trimRight())
            .where((e) => e.isNotEmpty)
            .toList();
      }
    });
  }

  /// Manual track skip from the audio transport row (delta = -1 previous,
  /// +1 next). No-op when the folder holds a single file. Wraps - the audio
  /// row loops tracks, unlike the episode buttons.
  Future<void> _skipTrack(int delta) async {
    if (_touchLocked || !_backendReady) return;
    final next = await _pickSibling(delta, wrap: true);
    if (next == null || !mounted) return;
    await _playSibling(next);
  }

  /// Manual episode skip from the center transport row (issue #77). Like
  /// the audio track skip but NON-wrapping: at the ends the buttons dim
  /// instead of looping.
  Future<void> _skipEpisode(int delta) async {
    if (_touchLocked || !_backendReady) return;
    final next = await _pickSibling(delta, wrap: false);
    if (next == null || !mounted) return;
    await _playSibling(next);
  }

  /// The single audio codec pill (HI-RES LOSSLESS / LOSSLESS / codec
  /// name). It lives in the BOTTOM BAR just
  /// above the seekbar (user request 2026-11-28: "move the audio codec pill
  /// below, just above seekbar") - compact, showing only the codec/quality
  /// word (user request 2026-11-28: "the pill should be what codec is used,
  /// that much only - right now it's too big").
  Widget _audioCodecPill() {
    final probe = _audioProbe;
    final codecMime = probe?.audioMime ?? _liveAudioCodec;
    final badgeLabel = audioCodecBadge(
      mimeOrCodec: codecMime,
      sampleRate: probe?.audioSampleRate,
      bits: probe?.audioBits,
    );
    if (badgeLabel.isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final hiRes = badgeLabel.startsWith('HI-RES');
    final lossless = badgeLabel == 'LOSSLESS';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
      decoration: BoxDecoration(
        color: hiRes
            ? Colors.amber.withValues(alpha: 0.18)
            : lossless
                ? cs.secondaryContainer
                : cs.primaryContainer,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: hiRes
              ? Colors.amber
              : lossless
                  ? cs.secondary
                  : cs.primary,
          width: 1,
        ),
      ),
      child: Text(
        badgeLabel,
        style: TextStyle(
          color: hiRes
              ? Colors.amber
              : lossless
                  ? cs.onSecondaryContainer
                  : cs.onPrimaryContainer,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  /// Music transport row for audio-only playback (user screenshot
  /// 2026-11-27): shuffle, previous, play/pause, next, repeat. It lives in
  /// the BOTTOM BAR under the seekbar ([inBottomBar: true] - no pill
  /// background, big white play circle); the centre video pill is hidden
  /// while `_isAudioOnly`. TV gets
  /// real focusable buttons.
  Widget _audioTransportRow({bool inBottomBar = false}) {
    final ready = _backendReady && !_inPip;
    final canSkip = ready && (_siblingCount ?? 0) > 1;
    const activeColor = Color(0xFF7C8BFF); // same accent as the ⋮ sheet
    Widget small({
      required IconData icon,
      required VoidCallback? onPressed,
      Color? active,
    }) {
      final color =
          active ?? (onPressed == null ? Colors.white24 : Colors.white);
      final iconWidget = Icon(icon, color: color);
      if (_isTv) {
        return _TvControlButton(
          onPressed: onPressed,
          iconSize: 30,
          icon: iconWidget,
          color: color,
          onFocusChange: (_) => _showControls(),
        );
      }
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: IconTheme.merge(
            data: IconThemeData(size: 30, color: color),
            child: iconWidget,
          ),
        ),
      );
    }

    final playIcon = Icon(
      _completed
          ? Icons.replay
          : _playing
              ? Icons.pause
              : Icons.play_arrow,
      color: inBottomBar && !_isTv ? Colors.black : Colors.white,
    );
    final Widget playButton = _isTv || !inBottomBar
        ? _TvControlButton(
            focusNode: _playPauseFocusNode,
            onPressed: ready ? _togglePlayPause : null,
            iconSize: inBottomBar ? 40 : 64,
            autofocus: true,
            alwaysShowHighlight: !_isTv,
            icon: Icon(
              _completed
                  ? Icons.replay
                  : _playing
                      ? Icons.pause_circle_filled
                      : Icons.play_circle_fill,
            ),
            color: Colors.white,
            onFocusChange: (_) => _showControls(),
          )
        : GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: ready ? _togglePlayPause : null,
            child: Container(
              width: 64,
              height: 64,
              decoration: const BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
              ),
              child: Center(child: playIcon),
            ),
          );

    final row = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: inBottomBar
          ? MainAxisAlignment.spaceEvenly
          : MainAxisAlignment.center,
      children: [
        small(
          icon: Icons.shuffle,
          active: _shuffle ? activeColor : null,
          onPressed: ready ? _toggleShuffleButton : null,
        ),
        const SizedBox(width: 16),
        small(
          icon: Icons.skip_previous,
          onPressed: canSkip ? () => _skipTrack(-1) : null,
        ),
        const SizedBox(width: 16),
        playButton,
        const SizedBox(width: 16),
        small(
          icon: Icons.skip_next,
          onPressed: canSkip ? () => _skipTrack(1) : null,
        ),
        const SizedBox(width: 16),
        small(
          icon: _repeat == LoopMode.one ? Icons.repeat_one : Icons.repeat,
          active: _repeat == LoopMode.off ? null : activeColor,
          onPressed: ready ? _cycleRepeatButton : null,
        ),
      ],
    );

    // FittedBox(scaleDown) so the row can never overflow a narrow portrait
    // screen (reported 2026-11-27: 14 px right overflow) - it shrinks only
    // when it actually has to. In the bottom bar there is no pill background
    // (the bar's own gradient is the backdrop).
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: inBottomBar
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: SizedBox(width: 340, child: row),
            )
          : Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(999),
              ),
              child: row,
            ),
    );
  }

  void _showChapterToast(String message) {
    _hideTimer?.cancel();
    setState(() => _chapterToast = message);
    _chapterToastTimer?.cancel();
    _chapterToastTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _chapterToast = null);
    });
  }

  void _onSeekStart(double value) {
    if (_touchLocked) return;
    _dragging = true;
    _dragValue = value;
    _hideTimer?.cancel();
    setState(() {});
  }

  void _onSeekUpdate(double value) {
    if (_touchLocked || !_dragging) return;
    _dragValue = value;
    setState(() {});
  }

  void _onSeekEnd(double value) {
    if (_touchLocked) return;
    final target = Duration(milliseconds: value.round());
    final wasCompleted = _completed;
    _seekBackend(target);
    // After seeking away from the end, clear the completed flag and resume
    // playback - otherwise the replay icon stays and the video never starts.
    if (wasCompleted) {
      _completed = false;
      final mpv = _mpvPlayer;
      if (_mpvReady && mpv != null) {
        unawaited(mpv.play());
      } else {
        _exo?.play();
      }
    }
    _dragging = false;
    _dragValue = value;
    _showControls();
  }

  void _dismissChapterToast() {
    _chapterToastTimer?.cancel();
    if (_chapterToast != null && mounted) setState(() => _chapterToast = null);
  }

  void _toggleTouchLock() {
    setState(() => _touchLocked = !_touchLocked);
    _showControls();
  }

  Future<void> _togglePlayPause() async {
    if (_touchLocked) return;
    final mpv = _mpvPlayer;
    if (_mpvReady && mpv != null) {
      unawaited(() async {
        if (_completed) {
          _completed = false;
          await mpv.seek(Duration.zero);
          await mpv.play();
        } else if (_playing) {
          await mpv.pause();
        } else {
          await mpv.play();
        }
      }());
      _showControls();
      return;
    }
    final exo = _exo;
    if (exo == null) return;
    if (_completed) {
      exo.seekTo(Duration.zero);
      exo.play();
    } else if (_playing) {
      exo.pause();
    } else {
      // Don't start HDR playback for a post-trial free user - re-gate every
      // play attempt (not just the first), so dismissing the paywall and
      // tapping play again keeps the video paused.
      if (!await _checkHdrGate()) return;
      exo.play();
    }
    _showControls();
  }

  String _formatDuration(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    final s = d.inSeconds.remainder(60);
    String two(int v) => v.toString().padLeft(2, '0');
    if (h > 0) return '$h:${two(m)}:${two(s)}';
    return '${two(m)}:${two(s)}';
  }

  /// Pretty-print a byte count for the ⓘ sheet "File size" row.
  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const kb = 1024;
    const mb = kb * 1024;
    const gb = mb * 1024;
    if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(2)} GB';
    if (bytes >= mb) return '${(bytes / mb).toStringAsFixed(1)} MB';
    if (bytes >= kb) return '${(bytes / kb).toStringAsFixed(0)} KB';
    return '$bytes B';
  }

  /// Human-readable source label for the ⓘ sheet. Matches the
  /// PlaybackSource badge in library cards.
  String _sourceLabel(VideoItem video) {
    final uri = video.uri ?? '';
    final scheme = _liveSourceScheme;
    if (scheme == 'http' || scheme == 'https') {
      if (uri.contains('Jellyfin') || uri.toLowerCase().contains('jellyfin')) {
        return 'Jellyfin (HTTP)';
      }
      return uri.startsWith('http') ? 'Network (HTTP)' : 'WebDAV';
    }
    if (scheme == 'file' || scheme.isEmpty) {
      return 'Local file';
    }
    if (scheme == 'content') return 'Document (SAF)';
    if (scheme == 'ftp' || scheme == 'sftp') return 'FTP/SFTP';
    if (scheme.startsWith('dreamplayersmb')) return 'SMB';
    if (scheme.startsWith('dreamplayerwebdav')) return 'WebDAV';
    if (scheme == 'asset') return 'App asset';
    return scheme;
  }

  /// Horizontal-swipe seek preview: timestamp pill showing where the finger
  /// will land (and by how much it moves).
  Widget _buildSeekPreview() {
    final target = Duration(milliseconds: _seekTargetMs);
    final deltaMs = _seekTargetMs - _seekBaseMs;
    final sign = deltaMs >= 0 ? '+' : '−';
    final delta = Duration(milliseconds: deltaMs.abs());
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _formatDuration(target),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          SizedBox(width: 10),
          Text(
            '$sign${_formatDuration(delta)}',
            style: TextStyle(
              color: deltaMs >= 0
                  ? Colors.lightGreenAccent
                  : Colors.orangeAccent,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  HdrFormat get _effectiveHdr {
    if (_current.hdrFormat != HdrFormat.sdr) return _current.hdrFormat;
    if (_liveHdr != HdrFormat.sdr) return _liveHdr;
    // Live codec still signals DV even when the transient event hasn't
    // delivered colorTransfer yet (first events after resume).
    if (isDolbyVisionCodec(_liveVideoCodecRaw) ||
        isDolbyVisionCodec(_liveVideoMimeRaw) ||
        isDolbyVisionCodec(_current.videoCodec) ||
        isDolbyVisionCodec(_current.hdrHint)) {
      return HdrFormat.dolbyVision;
    }
    return HdrFormat.sdr;
  }

  /// Dolby Vision label with profile (e.g. "Dolby Vision P8") when the codec
  /// carries a profile number; falls back to the plain format label.
  String get _hdrLabel {
    if (_effectiveHdr == HdrFormat.dolbyVision) {
      final raw = _liveVideoCodecRaw ?? _current.hdrHint ?? '';
      final mime = _liveVideoMimeRaw;
      // Prefer codec, fall back to mime/hint.
      final lab = dolbyVisionLabel(raw.isNotEmpty ? raw : mime, fallbackHint: _current.hdrHint);
      // dolbyVisionLabel returns generic when no profile; show P8 etc when known.
      return lab;
    }
    return _effectiveHdr.label;
  }

  /// HDR chip text for the on-screen badge. When the decoder tone-mapped an
  /// HDR source down to SDR (the "hardware SDR tone-mapping" setting,
  /// issue #55) the picture on screen is SDR - saying "Dolby Vision" there
  /// would be a lie, so the chip says what is actually displayed.
  String get _hdrChipLabel {
    if (_toneMappedToSdr) return 'Tone-mapped SDR';
    return _hdrLabel;
  }

  Color get _hdrColor {
    if (_toneMappedToSdr) return const Color(0xFF9E9E9E);
    switch (_effectiveHdr) {
      case HdrFormat.dolbyVision:
        return const Color(0xFFB388FF);
      case HdrFormat.hdr10plus:
        return const Color(0xFFFFC400);
      case HdrFormat.hdr10:
        return const Color(0xFFFF8A65);
      case HdrFormat.hlg:
        return const Color(0xFFFFB74D);
      case HdrFormat.sdr:
        return const Color(0xFF9E9E9E);
    }
  }

  /// HDR chip text for the libmpv engine (top-bar badge + ⓘ info sheet).
  ///
  /// - Native HDR/DV mode (+ gpu-next) → the detected source format
  ///   (Dolby Vision / HDR10 / …).
  /// - Linear HDR mode → "Linear HDR": the output IS an HDR signal, but it is
  ///   not the source's Dolby Vision / HDR10 signal, so it must not borrow
  ///   the source's label.
  /// - SDR tone-map mode (+ gpu-next, HDR source) → "Tone-mapped SDR".
  /// - SDR source → plain "SDR".
  /// - Stock libmpv (no gpu-next) → "SDR" (no real HDR path; honest).
  String get _mpvHdrChipLabel {
    final hdr = _effectiveHdr;
    if (hdr == HdrFormat.sdr || _mpvGpuNext != true) return 'SDR';
    if (_toneMapMode == ToneMapMode.native) return _hdrLabel;
    if (_toneMapMode == ToneMapMode.linear) return 'Linear HDR';
    return 'Tone-mapped SDR';
  }

  Color get _mpvHdrChipColor {
    final hdr = _effectiveHdr;
    if (hdr == HdrFormat.sdr || _mpvGpuNext != true) {
      return const Color(0xFF9E9E9E);
    }
    if (_toneMapMode == ToneMapMode.native) return _hdrColor;
    if (_toneMapMode == ToneMapMode.linear) return const Color(0xFFFFB74D);
    return const Color(0xFF9E9E9E);
  }

  Color get _audioColor => const Color(0xFF81C784);

  Color get _passthroughColor => const Color(0xFFFFB74D);

  /// True when the current source is a live http/https stream (Jellyfin
  /// direct-play, URL playback, CX-Explorer "Open with" handoff, etc.)
  /// Live video codec label for the chip / info sheet, or null when unknown.
  /// For Dolby Vision the HDR chip already says "Dolby Vision P8", so the
  /// video-codec chip shows the BASE codec "HEVC" instead - DV profiles are
  /// HEVC-based, and the user wants the codec badge visible on every file
  /// (issue #71: "video codec vanishes" on DV files when live detection
  /// replaces the filename hint).
  String? get _videoCodecInfoLabel {
    if (_mpvReady) return _mpvVideoCodecLabel;
    final label = _liveVideoCodec ?? _current.videoCodecLabel;
    if (label == null) return null;
    if (_effectiveHdr == HdrFormat.dolbyVision && label.startsWith('Dolby Vision')) {
      return 'HEVC';
    }
    return label;
  }

  /// Live audio label (codec · channels) for the chip / info sheet.
  String? get _audioInfoLabel {
    if (_mpvReady) return _mpvAudioLabel;
    if (_liveAudioCodec != null) {
      return formatLiveAudioLabel(
        liveCodec: _liveAudioCodec,
        liveChannels: _liveAudioChannelCount,
        metaCodec: _current.audioCodec,
        metaProfile: _current.audioProfile,
        liveLanguage: _liveAudioLanguage,
      );
    }
    return _current.audioCodecLabel;
  }

  /// `S01E05` plus the episode name for the title area, or null when this is
  /// not an episode. The title line carries the SHOW title, so this is what
  /// identifies the episode being played.
  ///
  /// The name is read from cached metadata only - no request here. Seasons are
  /// cached under the folder/show key the details screen fetched them with
  /// (see [TmdService.metaWithSeasons]), not under the file's own key, so the
  /// lookup has to widen past `_tmdbMeta` or every episode would show its bare
  /// code.
  ({String code, String? name})? get _episodeLine {
    final meta = TmdService.instance.metaWithSeasons(_tmdbMeta);
    final episode = resolvedPlayerEpisode(
      title: _current.title,
      seasonNumber: _current.seasonNumber,
      episodeNumber: _current.episodeNumber,
      folderSeason: _tmdbMeta?.folderSeason ?? meta?.folderSeason,
      firstAvailableSeason: _firstCachedSeason(meta),
    );
    if (episode == null) return null;
    final name =
        meta?.seasons[episode.season]?.episode(episode.episode)?.name.trim() ??
            '';
    return (
      code: episodeCode(episode.season, episode.episode),
      name: name.isEmpty ? null : name,
    );
  }

  /// Lowest cached season above 0 - `seasons.keys.first` can be season 0
  /// (specials), which never labels an episode correctly.
  int? _firstCachedSeason(TmdMeta? meta) {
    for (final season in meta?.seasons.keys ?? const <int>[]) {
      if (season > 0) return season;
    }
    return null;
  }

  /// Resolution for the info (i) sheet: raw `width x height` (issue #71 -
  /// the user wants `3840 x 2160` there, not the `4K` badge label; the short
  /// label stays on the on-screen badge via [resolutionBadgeLabel]).
  String? get _resolutionInfoLabel {
    if (_mpvReady) {
      final p = _mpvVideoParams;
      final w = p?.w;
      final h = p?.h;
      if (w != null && h != null && w > 0 && h > 0) return '$w x $h';
      return _mpvResolution;
    }
    if (_videoW > 0 && _videoH > 0) return '$_videoW x $_videoH';
    return _liveResolution ?? _current.resolution;
  }

  /// Decoder line for the stats HUD - same data the ⓘ info sheet shows,
  /// because Media3 does not copy the effective decoder state back into a
  /// stable Dart field in all cases: reuse the live chip fields instead.
  String? get _statsDecoderLine {
    if (_mpvReady) {
      switch (_mpvHwdecMode) {
        case 'no':
          return 'software';
        case 'mediacodec':
          return 'hardware (mediacodec)';
        case 'mediacodec-copy':
          return 'hardware (mediacodec-copy)';
        default:
          return 'hardware (auto)';
      }
    }
    // Android reports the MediaCodec component name; iOS reports
    // VideoToolbox/AudioToolbox (native path) vs FFmpeg (software path).
    if (_liveDecoderName != null) {
      final hw = (_isHwDecoder ?? true) ? 'hardware' : 'software';
      return '$_liveDecoderName · $hw';
    }
    return null;
  }

  /// Audio decoder line for the stats HUD and the ⓘ sheet (issue #71:
  /// the audio decoder name next to the video decoder, not just in chips).
  /// MPV decodes audio in its bundled FFmpeg unless the sink takes a
  /// bitstream; iOS reports AudioToolbox (native path) / FFmpeg (software).
  String? get _statsAudioDecoderLine {
    if (_mpvReady) {
      return _liveAudioPassthrough ? 'Passthrough' : 'FFmpeg (software)';
    }
    if (_liveAudioDecoderName != null) {
      final hw = (_isHwAudioDecoder ?? true) ? 'hardware' : 'software';
      return '$_liveAudioDecoderName · $hw';
    }
    return null;
  }

  void _toggleStatsHud() {
    _statsHudVisible = !_statsHudVisible;
    _statsSnapshot = null;
    _syncStatsPolling();
    if (mounted) setState(() {});
  }

  void _syncStatsPolling() {
    final active = _statsHudVisible && !_inPip && mounted;
    if (active) {
      _statsTimer ??= Timer.periodic(
        const Duration(seconds: 1),
        (_) => _pollPlaybackStats(),
      );
      return;
    }
    _statsTimer?.cancel();
    _statsTimer = null;
  }

  Future<void> _pollPlaybackStats() async {
    if (!mounted || !_statsHudVisible || _inPip) return;
    if (_mpvReady) {
      await _pollMpvStats();
    } else if (_exo != null && Platform.isAndroid) {
      await _pollExoStats();
    } else if (_exo != null) {
      // iOS: the native player has no stats channel, so the HUD shows the
      // live chip labels plus the playhead - no invented numbers.
      _statsSnapshot = PlaybackStats(
        durationMs: _duration.inMilliseconds,
        positionMs: _position.inMilliseconds,
        speed: _playing ? _playbackSpeed : null,
        videoCodec: _videoCodecInfoLabel,
        audioLabel: _audioInfoLabel,
      );
    } else {
      return;
    }
    if (mounted && _statsHudVisible) setState(() {});
  }

  /// MPV: every stat is a libmpv property read one second apart. Anything
  /// that fails to read (stock libmpv, paused, demux not started) simply
  /// drops out of the snapshot - the HUD shows only what mpv exposes.
  Future<void> _pollMpvStats() async {
    final platform = _mpvPlayer?.platform;
    if (platform is! NativePlayer) return;
    Future<String?> read(String name) async {
      try {
        return await platform.getProperty(name);
      } catch (_) {
        return null;
      }
    }

    final params = _mpvVideoParams;
    final stats = statsFromMpvProperties(
      containerFps: await read('container-fps'),
      estimatedVfFps: await read('estimated-vf-fps'),
      videoBitrate: await read('video-bitrate'),
      audioBitrate: await read('audio-bitrate'),
      frameDropCount: await read('frame-drop-count'),
      decoderFrameDropCount: await read('decoder-frame-drop-count'),
      width: params?.w,
      height: params?.h,
      speed: _playing ? _mpvPlayer?.state.rate : null,
      durationMs: _mpvPlayer?.state.duration.inMilliseconds,
      positionMs: _mpvPlayer?.state.position.inMilliseconds,
      labels: {
        'video': _videoCodecInfoLabel,
        'audio': _audioInfoLabel,
        'decoder': _statsDecoderLine,
        'audioDecoder': _statsAudioDecoderLine,
      },
    );
    if (!stats.isEmpty) _statsSnapshot = stats;
  }

  /// Reads a single libmpv property on demand (used by the info sheet).
  /// Returns null when mpv isn't ready or the property isn't exposed.
  Future<double?> _mpvReadPropertyNumber(String name) async {
    final platform = _mpvPlayer?.platform;
    if (platform is! NativePlayer) return null;
    try {
      final v = await platform.getProperty(name);
      return double.tryParse(v);
    } catch (_) {
      return null;
    }
  }

  /// Media3: one `getStats` channel call returns the format fps/bitrate and
  /// the cumulative decoder counters; the RENDERED fps is measured on the
  /// Dart side as the delta between consecutive polls.
  Future<void> _pollExoStats() async {
    final exo = _exo;
    if (exo is! ExoPlayerController) return;
    final raw = await exo.getStats();
    if (raw == null) return;
    final rendered = intOrNullField(raw, 'renderedOutputBufferCount') ?? -1;
    final fps = _exoStatsFpsMeter.fromCounters(rendered, DateTime.now());
    _statsSnapshot = statsFromGetStatsMap(
      raw,
      renderedFps: fps,
      labels: {
        'video': _videoCodecInfoLabel,
        'audio': _audioInfoLabel,
        'decoder': _statsDecoderLine,
        'audioDecoder': _statsAudioDecoderLine,
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final video = _current;
    _isTv = isTvMode(context);

    final total = _duration;
    final maxMs = total.inMilliseconds > 0
        ? total.inMilliseconds.toDouble()
        : video.duration.inMilliseconds.toDouble().clamp(1.0, double.infinity);
    final sliderValue = _dragging
        ? _dragValue
        : _position.inMilliseconds.toDouble().clamp(0, maxMs).toDouble();

    final hdrChip = FormatChip(label: _hdrChipLabel, color: _hdrColor);
    final audioChipLabel = _audioInfoLabel;
    final audioChip = audioChipLabel != null || _liveAudioPassthrough
        ? FormatChip(
            label: _liveAudioPassthrough
                ? '${audioChipLabel ?? "Audio"} · Passthrough'
                : audioChipLabel!,
            color: _liveAudioPassthrough ? _passthroughColor : _audioColor,
          )
        : null;
    // The on-screen chip row shows only the pieces of info the user checks at
    // a glance while playing. The user can toggle each category in Settings →
    // Player → On-screen badges. Everything else lives in the ⓘ info sheet.
    // Both engines show the same set of badges when data is available - the
    // HDR chip on MPV follows the tone-map toggle (Native = detected format;
    // SDR tone-map = "Tone-mapped SDR").
    // Issue #71: the badge row is TWO fixed lines, on every device (phone,
    // tablet, Android TV / Fire TV, iOS) - a Wrap per line so narrow screens
    // still wrap within a line:
    //   line 1 (format):  4K · HDR · HEVC · DTS 5.1   (+ Upscaled/Spatial/
    //                     Transcoding state pills at the end)
    //   line 2 (decode):  HW (v decode) · HW (a decode)
    // The resolution chip uses the short badge label (4K/FHD/HD/SD), NOT
    // raw pixels - exact dimensions stay in the playback-stats HUD.
    // Bitrate is deliberately NOT a badge (user decision 2026-11-26, issue
    // #71); it lives in the stats HUD.
    final chipLine1 = <Widget>[];
    final chipLine2 = <Widget>[];
    // Audio-only playback: the top-bar format chips are skipped - the audio
    // overlay renders its own badge chips at the top (codec/kHz/bits/ch/kbps/
    // Lossless/Hi-Res), and the two rows overlapped (user screenshot
    // 2026-11-24: SDR + "AAC 2.0" pills colliding with the new badges).
    if (_badgeEnabled && !_isAudioOnly) {
      // Resolution - both engines; short label (4K/FHD/HD/SD) in the badge.
      if (_badgeResolution) {
        final res = resolutionBadgeLabel(
          _mpvReady ? _mpvResolution : (_liveResolution ?? _current.resolution),
        );
        if (res != null) {
          chipLine1.add(FormatChip(
            label: res,
            color: const Color(0xFF90A4AE),
          ));
        }
      }
      // HDR - Media3 shows the real format. MPV follows tone-map mode:
      // Native = detected source (DV/HDR10); SDR tone-map = "Tone-mapped SDR";
      // SDR content or stock libmpv = plain "SDR".
      if (_badgeHdr) {
        if (_mpvReady) {
          chipLine1.add(FormatChip(
            label: _mpvHdrChipLabel,
            color: _mpvHdrChipColor,
          ));
        } else {
          chipLine1.add(hdrChip);
        }
      }
      // Video codec - both engines.
      if (_badgeVideoCodec) {
        final vc = _mpvReady ? _mpvVideoCodecLabel : _videoCodecInfoLabel;
        if (vc != null) {
          chipLine1.add(FormatChip(
            label: vc,
            color: const Color(0xFF4FC3F7),
          ));
        }
      }
      // Audio codec - both engines.
      if (_badgeAudio && audioChip != null) chipLine1.add(audioChip);
      if (_mpvReady &&
          _mpvAnime4kEnabled &&
          _mpvAnime4kApplied &&
          _mpvAnime4kError == null) {
        chipLine1.add(const FormatChip(
          label: 'Upscaled',
          color: Color(0xFFB388FF),
        ));
      }
      // iOS MetalFX upscale stage (engine #846) - SDR SD/720p/1080p only.
      if (_liveUpscaleActive) {
        chipLine1.add(FormatChip(
          label: _liveUpscaleLabel.isNotEmpty
              ? 'Upscaled · $_liveUpscaleLabel'
              : 'Upscaled',
          color: const Color(0xFF80CBC4),
        ));
      }
      // Spatial audio - the state comes from the platform (Android: the
      // system Spatializer; iOS: Apple's system spatialization, which the
      // premium Settings toggle opts into).
      if (_badgeSpatialAudio && _liveSpatial == 'on') {
        chipLine1.add(FormatChip(
          label: 'Spatial',
          color: Color(0xFF26A69A),
        ));
      }
      // Server transcoding - both engines.
      if (_badgeServerTranscode && _transcodeActive) {
        chipLine1.add(FormatChip(
          label: AppLocalizations.of(context).sourceTranscoding,
          color: Color(0xFFEF5350),
        ));
      }
      // Decoders on their own line, below the codecs (issue #71).
      if (_badgeDecoder) {
        if (_mpvReady) {
          final label = _mpvHwdecMode == 'no'
              ? 'SW (v decode)'
              : _mpvHwdecMode == 'mediacodec'
                  ? 'HW (v decode)'
                  : 'HW (v decode, auto)';
          chipLine2.add(FormatChip(
            label: label,
            color: const Color(0xFFFFB74D),
          ));
          // MPV decodes audio with its bundled FFmpeg unless the sink takes
          // a bitstream, so the audio decode is software there.
          chipLine2.add(FormatChip(
            label: _liveAudioPassthrough ? 'Passthrough (a decode)' : 'SW (a decode)',
            color: const Color(0xFFFFB74D),
          ));
        } else if (_liveDecoderName != null) {
          final hw = _isHwDecoder ?? true;
          chipLine2.add(FormatChip(
            label: '${hw ? 'HW' : 'SW'} (v decode)',
            color: const Color(0xFFFFB74D),
          ));
          if (_liveAudioDecoderName != null) {
            final ahw = _isHwAudioDecoder ?? true;
            chipLine2.add(FormatChip(
              label: '${ahw ? 'HW' : 'SW'} (a decode)',
              color: const Color(0xFFFFB74D),
            ));
          } else if (_liveAudioPassthrough) {
            // Bitstream passthrough to the AVR: no decoder runs in-app, so
            // there is no decoder name - show that explicitly instead of an
            // empty slot (Discord report 2026-11-30: audio decoder badge
            // missing when audio is sent to the home theatre).
            chipLine2.add(const FormatChip(
              label: 'Passthrough (a decode)',
              color: Color(0xFFFFB74D),
            ));
          }
        }
      }
    }
    // (chipLine1 / chipLine2 are rendered as two Wraps in the top bar below)

    final episodeLine = _episodeLine;

    // IMPORTANT: keep the widget-tree shape stable across casting state.
    // The platform view must ALWAYS be mounted at the same slot - swapping
    // it for a placeholder (or moving it under a conditional branch)
    // recreates the native view, releases ExoPlayer mid-open and breaks
    // "resume on this device". The casting overlay is an extra sibling
    // stacked ON TOP; adding/removing it doesn't touch the player's slot.
    // IMPORTANT: the error / placeholder content is NOT inside this layer -
    // it is rendered as a sibling ABOVE the full-screen tap+swipe catcher
    // (line "Positioned.fill(child: videoLayer)" below), so the fallback
    // button actually receives taps instead of the catcher swallowing them.
    final videoLayer = Stack(
      fit: StackFit.expand,
      children: [
        // Black underlay: during rotation the SurfaceView is destroyed and
        // recreated; a transparent gap would show the details route underneath.
        // (Root Stack also has a black base - belt and braces with this layer.)
        const ColoredBox(color: Colors.black),
        // Mutually exclusive: mpv SurfaceView XOR Media3 ExoPlayerView.
        // `_mpvActive` mounts the mpv surface even before --wid attaches
        // (black frame while the surface comes up) so ExoPlayerView is never
        // in the tree at the same time as the mpv SurfaceView.
        _mpvActive
            ? (_mpvAspect != null
                ? Center(
                    child: AspectRatio(
                      aspectRatio: _mpvAspect!,
                      child: Transform.scale(
                        scale: _mpvZoomScale,
                        child: Transform.scale(
                          scaleX: flipScaleX(_screenFlip),
                          scaleY: flipScaleY(_screenFlip),
                          child: MpvSurfaceView(controller: _mpvSurface!),
                        ),
                      ),
                    ),
                  )
                : Transform.scale(
                    scale: _mpvZoomScale,
                    child: Transform.scale(
                      scaleX: flipScaleX(_screenFlip),
                      scaleY: flipScaleY(_screenFlip),
                      child: MpvSurfaceView(controller: _mpvSurface!),
                    ),
                  ))
            : _exo != null && _error == null
                ? Transform.scale(
                    scaleX: flipScaleX(_screenFlip),
                    scaleY: flipScaleY(_screenFlip),
                    child: ExoPlayerView(
                      controller: _exo! as ExoPlayerController,
                      fitMode: _fitMode,
                    ),
                  )
                : Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [colorScheme.primaryContainer, Colors.black],
                      ),
                    ),
                  ),
        // Fallback-engine brightness dims the Flutter overlay above the
        // surface (the app window-brightness path lives on the native
        // platform view). Only engaged by the left-half swipe gesture in mpv mode.
        if (_mpvReady && _mpvBrightness < 0.999)
          Positioned.fill(
            child: IgnorePointer(
              child: ColoredBox(
                color: Colors.black
                    .withValues(alpha: (1.0 - _mpvBrightness).clamp(0.0, 1.0)),
              ),
            ),
          ),
        // Custom subtitle overlay for MPV - mpv draws text cues into the
        // SurfaceView letterbox; our overlay computes the actual video content
        // area and pins subtitle text at its bottom edge (matches Media3).
        // Media3 puts the SubtitleView inside AspectRatioFrameLayout (which
        // is constrained to the video content area in FIT mode) and uses
        // `setBottomPaddingFraction(vPos / 255.0f)` to push the text up from
        // the bottom edge of THAT area. Our Positioned works in the parent
        // Stack's coordinate system (full screen), so when the video has
        // letterbox bars we have to add the bottom-bar height to bottomPadding
        // to land on the video content's bottom edge.
        if (_mpvReady && _mpvSubtitleLines.isNotEmpty)
          LayoutBuilder(
            builder: (context, constraints) {
              final sw = constraints.maxWidth;
              final sh = constraints.maxHeight;
              if (sw <= 0 || sh <= 0) return const SizedBox.shrink();
              // Compute the video content rect (BoxFit.contain logic).
              final vw = _mpvPlayer?.state.width?.toDouble() ?? sw;
              final vh = _mpvPlayer?.state.height?.toDouble() ?? sh;
              final videoAspect = vw / vh;
              final containerAspect = sw / sh;
              double left, w, h;
              double letterboxBottom = 0; // extra space below video content
              if (videoAspect > containerAspect) {
                w = sw;
                h = sw / videoAspect;
                left = 0;
                letterboxBottom = (sh - h) / 2;
              } else {
                h = sh;
                w = sh * videoAspect;
                left = (sw - w) / 2;
              }
              // Font size: match Media3 SubtitleView.DEFAULT_TEXT_SIZE_FRACTION
              // (0.0533) × video height × user size multiplier (S=0.8/M=1.0/L=1.25/XL=1.5).
              // Verified via javap on media3-ui-1.10.1: defaultTextSize=0.0533f,
              // bottomPaddingFraction=0.08f. ExoPlayerView.kt applies
              // 0.0533 * sizeMult to the SubtitleView inside AspectRatioFrameLayout.
              // Floor is 1px, not 12 - in portrait the letterboxed video is
              // short (h*0.0533 ≈ 12), so a 12px clamp froze every shrink
              // and made size changes look broken until rotation rebuilt.
              final fontSize =
                  (h * 0.0533 * _subtitleStyle.sizeMultiplier).clamp(1.0, 300.0);
              // Vertical position (0-255): 0 = bottom, 255 = top.
              // Match Media3's setBottomPaddingFraction(vPos/255.0f) - the
              // fraction is of the SubtitleView (= video content area) height.
              final vPos = _subtitleStyle.verticalPosition
                  .clamp(SubtitleStyle.minVerticalPosition, SubtitleStyle.maxVerticalPosition);
              final bottomPadding = letterboxBottom + h * (vPos / 255.0);
              return Stack(
                children: [
                  Positioned(
                    left: left + 16,
                    right: sw - left - w + 16,
                    bottom: bottomPadding,
                    child: Text(
                      _mpvSubtitleLines.join('\n'),
                      textAlign: TextAlign.center,
                      // Same builder as the Settings preview.
                      style: subtitleTextStyle(
                        _subtitleStyle,
                        fontSize: fontSize,
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        // Audio-only playback (mp3/m4a/flac/…): replace the black video
        // surface with a rotating vinyl disc + the file's format metadata
        // (user request 2026-11-24). Drawn ON TOP of the platform view; the
        // view stays mounted underneath so engine lifecycle is untouched.
        // Layout: format BADGES at the
        // TOP (under the header), disc in the center, song title/artist
        // BELOW the disc.
        if (_isAudioOnly && _error == null)
          Positioned.fill(
            child: IgnorePointer(
              child: ColoredBox(
                color: colorScheme.surface,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // Audio mode with embedded art: full-screen BLURRED album
                    // art behind everything - lyrics on OR off (user request
                    // 2026-11-29: "blur like when lyrics are shown and not
                    // shown, it will look colorful") - buttons, lyrics and
                    // disc all render on top of it. Dropped while the player
                    // is closing so the exit transition composites a plain
                    // surface instead of a full-screen blur.
                    if (_audioArt != null && !_leaving) ...[
                      Image.memory(_audioArt!, fit: BoxFit.cover),
                      BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                        child: Container(
                            color: Colors.black.withValues(alpha: 0.45)),
                      ),
                    ],
                    LayoutBuilder(
                  builder: (context, constraints) {
                    // Match the (bigger, upward-shifted) disc from the main
                    // stack so the title anchor stays just below it.
                    final landscape =
                        constraints.maxWidth > constraints.maxHeight;
                    final discSize = landscape
                        ? (constraints.maxHeight * 0.7).clamp(150.0, 300.0)
                        : (math.min(constraints.maxWidth, constraints.maxHeight) *
                                0.56)
                            .clamp(160.0, 340.0);
                    final probe = _audioProbe;
                    // The single codec pill is NOT in this overlay anymore - it
                    // lives in the bottom bar just above the seekbar (user
                    // request 2026-11-28: "move the audio codec pill below,
                    // just above seekbar").
                    final songTitle = (probe?.audioTitle?.isNotEmpty == true)
                        ? probe!.audioTitle!
                        : _displayTitle;
                    final songSub = [
                      if (probe?.audioArtist?.isNotEmpty == true)
                        probe!.audioArtist!,
                      if (probe?.audioAlbum?.isNotEmpty == true)
                        probe!.audioAlbum!,
                    ].join(' · ');
                    // Long titles/artist scroll horizontally instead of being
                    // cut off (a basic marquee, user request 2026-11-29).
                    final titleText = Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: _MarqueeText(
                        songTitle,
                        style: TextStyle(
                          color: colorScheme.onSurface,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    );
                    final subText = songSub.isEmpty
                        ? const SizedBox.shrink()
                        : Padding(
                            padding:
                                const EdgeInsets.symmetric(horizontal: 24),
                            child: _MarqueeText(
                              songSub,
                              style: TextStyle(
                                color: colorScheme.onSurfaceVariant,
                                fontSize: 14,
                              ),
                            ),
                          );
                    // Landscape (user request 2026-11-27): half-split screen -
                    // title/artist on the LEFT half. The vinyl disc itself is
                    // rendered as a layer in the main stack (right half), so
                    // this overlay holds text only. The codec pill moved to
                    // the bottom bar above the seekbar (2026-11-28).
                    if (constraints.maxWidth > constraints.maxHeight) {
                      final halfW = constraints.maxWidth / 2;
                      return Stack(
                        children: [
                          // Title/artist hidden while lyrics are on (user
                          // request 2026-11-29: "when lyrics are on, hide
                          // title from screen, only show when off").
                          if (!_lyricsViewOn)
                            Positioned(
                              left: 0,
                              top: 0,
                              bottom: 0,
                              width: halfW,
                              child: Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    titleText,
                                    const SizedBox(height: 4),
                                    subText,
                                  ],
                                ),
                              ),
                            ),
                        ],
                      );
                    }
                    return Stack(
                      children: [
                        // The disc lives in the main stack, centered - anchor
                        // the title BELOW it explicitly (a centered spacer
                        // overlapped the disc, reported 2026-11-27). Hidden
                        // while lyrics are on (user request 2026-11-29).
                        if (!_lyricsViewOn)
                          Positioned(
                            left: 0,
                            right: 0,
                            // Disc is shifted up (align -0.12), so anchor the
                            // title just below the shifted disc.
                            top: math.min(
                              constraints.maxHeight * 0.44 + discSize / 2 + 20,
                              constraints.maxHeight - 96,
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                titleText,
                                if (songSub.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  subText,
                                ],
                              ],
                            ),
                          ),
                      ],
                    );
                  },
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        // The route is on its way out: drop the audio overlay's blurred art
        // backdrop NOW so the exit transition composites a plain surface. A
        // late cover-art arrival mid-transition used to flash the blurred
        // album art over the sliding route (user report 2026-12-10).
        if (_isAudioOnly && !_leaving) {
          _leaving = true;
          if (mounted) setState(() {});
        }
        final key = _resumeKey;
        if (key.isNotEmpty && _position > Duration.zero) {
          final engine = _mpvActive ? 'mpv' : 'media3';
          await ResumeStore.save(key, _position, engine: engine);
          if (_position >= const Duration(seconds: 10)) {
            await ContinueWatchingStore.save(_withLiveDuration, _position);
          }
        }
        if (!mounted) return;
        // ignore: use_build_context_synchronously
        Navigator.of(context).pop();
      },
      child: Scaffold(
      backgroundColor: Colors.black,
      body: FocusScope(
        node: _playerFocusScopeNode,
        autofocus: true,
        onKeyEvent: (node, event) {
          if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
            return KeyEventResult.ignored;
          }
          final key = event.logicalKey;
          final okKey =
              key == LogicalKeyboardKey.select ||
              key == LogicalKeyboardKey.enter ||
              key == LogicalKeyboardKey.numpadEnter ||
              key == LogicalKeyboardKey.space ||
              key == LogicalKeyboardKey.gameButtonA;
          final mediaPlayKey =
              key == LogicalKeyboardKey.mediaPlay ||
              key == LogicalKeyboardKey.mediaPause ||
              key == LogicalKeyboardKey.mediaPlayPause;

          if (_mpvPictureControlsOpen &&
              (key == LogicalKeyboardKey.goBack ||
                  key == LogicalKeyboardKey.escape)) {
            _closeMpvPictureControls();
            return KeyEventResult.handled;
          }

          if (_isTv && _controlsVisible) {
            // When controls are visible on TV, let the
            // normal Android focus system handle arrow keys for button
            // navigation. Only intercept select/play-pause/seek keys.
            if (mediaPlayKey) {
              // The remote's dedicated play/pause button must always toggle
              // playback - media keys do NOT activate the focused button
              // (InkWell only activates on select/enter/DPAD_CENTER), so
              // deferring here would make a second press a dead no-op.
              _togglePlayPause();
              _showControls();
              return KeyEventResult.handled;
            } else if (okKey) {
              if (FocusManager.instance.primaryFocus == _playerFocusScopeNode) {
                _togglePlayPause();
                _showControls();
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored; // activate the focused control
            } else if (key == LogicalKeyboardKey.mediaRewind) {
              _seekBy(const Duration(seconds: -10));
              _showControls();
              return KeyEventResult.handled;
            } else if (key == LogicalKeyboardKey.mediaFastForward) {
              _seekBy(const Duration(seconds: 10));
              _showControls();
              return KeyEventResult.handled;
            } else if (key == LogicalKeyboardKey.arrowLeft ||
                key == LogicalKeyboardKey.arrowRight ||
                key == LogicalKeyboardKey.arrowUp ||
                key == LogicalKeyboardKey.arrowDown) {
              return KeyEventResult.ignored; // D-pad focus navigation
            } else if (key == LogicalKeyboardKey.goBack ||
                key == LogicalKeyboardKey.escape) {
              setState(() => _controlsVisible = false);
              _syncPointer();
              _restartHideTimer();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          }

          // TV with hidden controls: direct key handling
          // for seek/play-pause, any other key shows controls.
          if (_isTv && !_controlsVisible) {
            if (okKey || mediaPlayKey) {
              _togglePlayPause();
              _showControls();
              return KeyEventResult.handled;
            } else if (key == LogicalKeyboardKey.mediaRewind) {
              _seekBy(const Duration(seconds: -10));
              _showControls();
              return KeyEventResult.handled;
            } else if (key == LogicalKeyboardKey.mediaFastForward) {
              _seekBy(const Duration(seconds: 10));
              _showControls();
              return KeyEventResult.handled;
            } else if (key == LogicalKeyboardKey.arrowLeft) {
              _seekBy(const Duration(seconds: -10));
              _showControls();
              return KeyEventResult.handled;
            } else if (key == LogicalKeyboardKey.arrowRight) {
              _seekBy(const Duration(seconds: 10));
              _showControls();
              return KeyEventResult.handled;
            } else if (key == LogicalKeyboardKey.goBack ||
                key == LogicalKeyboardKey.escape) {
              return KeyEventResult.ignored; // exit player
            } else {
              _showControls();
              return KeyEventResult.handled;
            }
          } else if (mediaPlayKey) {
            // Media keys toggle playback even when not in TV mode -
            // a Bluetooth keyboard's play/pause button arrives here.
            // on phones benefits too.
            _togglePlayPause();
            _showControls();
            return KeyEventResult.handled;
          } else if (!_isTv &&
              !_inPip &&
              _handleKeyboardShortcut(key, keyDown: event is KeyDownEvent)) {
            return KeyEventResult.handled;
          } else if (key == LogicalKeyboardKey.arrowUp ||
              key == LogicalKeyboardKey.arrowDown) {
            _showControls();
            return KeyEventResult.handled;
          } else if (key == LogicalKeyboardKey.goBack ||
              key == LogicalKeyboardKey.escape) {
            // BACK on TV: hide the controls first if they're visible and
            // playing, then exit on a second press.
            if (_controlsVisible) {
              setState(() => _controlsVisible = false);
              _syncPointer();
              _restartHideTimer();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          } else if (!_controlsVisible && !_inPip) {
            // Any other key while the controls are hidden reveals them
            // (standard behaviour).
            _showControls();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Stack(
          children: [
            // Opaque black base for the whole player body. During rotation
            // the hybrid-composition SurfaceView is destroyed/recreated and
            // its hole can briefly punch through to the previous route
            // (details page) - a root-level black layer sits under every
            // other child (videoLayer, gestures, controls) so nothing below
            // this route is ever visible.
            const Positioned.fill(child: ColoredBox(color: Colors.black)),
            // The platform view (ExoPlayer's PlayerView / mpv's SurfaceView) is wrapped
            // by PlatformViewLink in its own Focus node for framework<->native
            // focus sync. Focusable, it is the FIRST focusable widget in this
            // Stack, so it takes the remote the moment the player opens: every
            // D-pad press then dies on that node and no control responds
            // (user report 2026-12-10: video focus unusable, audio fine
            // because no video surface is mounted for it). A surface has
            // nothing to focus - exclude the whole subtree.
            Positioned.fill(child: ExcludeFocus(child: videoLayer)),
            // Full-screen tap + swipe catcher on top of the (Android platform)
            // video layer. Hybrid-composition platform views can swallow
            // touches, so catching gestures one layer up guarantees they always
            // reach the app. Vertical drags adjust brightness (left half) or
            // volume (right half); taps toggle controls.
            Positioned.fill(
              child: RawGestureDetector(
                behavior: HitTestBehavior.translucent,
                gestures: {
                  // Issue #57: a hold boosts to 2x. The 300 ms deadline is
                  // the hold threshold - GestureDetector's long-press is a
                  // fixed 500 ms, too slow to read as deliberate next to the
                  // 260 ms tap window. Every other recognizer keeps its
                  // GestureDetector default, so the existing tap /
                  // double-tap / scale wiring behaves exactly as before.
                  LongPressGestureRecognizer:
                      GestureRecognizerFactoryWithHandlers<
                        LongPressGestureRecognizer
                      >(
                        () => LongPressGestureRecognizer(
                          duration: const Duration(milliseconds: 300),
                        ),
                        (instance) {
                          instance.onLongPressStart = _onLongPressStart;
                          instance.onLongPressEnd = _onLongPressEnd;
                          instance.onLongPressCancel = _onLongPressCancel;
                        },
                      ),
                  TapGestureRecognizer: GestureRecognizerFactoryWithHandlers<
                    TapGestureRecognizer
                  >(
                    TapGestureRecognizer.new,
                    (instance) {
                      instance.onTapUp = _onTapUp;
                    },
                  ),
                  DoubleTapGestureRecognizer:
                      GestureRecognizerFactoryWithHandlers<
                        DoubleTapGestureRecognizer
                      >(
                        DoubleTapGestureRecognizer.new,
                        (instance) {
                          instance.onDoubleTapDown = _onDoubleTapDown;
                          instance.onDoubleTap = () {};
                        },
                      ),
                  ScaleGestureRecognizer:
                      GestureRecognizerFactoryWithHandlers<
                        ScaleGestureRecognizer
                      >(
                        ScaleGestureRecognizer.new,
                        (instance) {
                          instance.onStart = _onScaleStart;
                          instance.onUpdate = _onScaleUpdate;
                          instance.onEnd = _onScaleEnd;
                        },
                      ),
                },
                child: const SizedBox.expand(),
              ),
            ),
            // Error / placeholder content lives ABOVE the tap+swipe catcher
            // (which would otherwise swallow any buttons). In mpv mode the
            // fallback engine's own error is shown here instead.
            if (_mpvActive
                ? (_mpvFailed && _mpvError != null)
                : (_exo == null || _error != null))
              Positioned.fill(
                child: Center(
                  child: _mpvActive
                      ? Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _mpvError!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white70),
                              ),
                              SizedBox(height: 20),
                              OutlinedButton.icon(
                                onPressed: () {
                                  _mpvFailed = false;
                                  _mpvError = null;
                                  setState(() {});
                                  _reloadMpv(_current, _position.inMilliseconds);
                                },
                                icon: const Icon(Icons.refresh),
                                label: Text(AppLocalizations.of(context).commonRetry),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: Colors.white,
                                  side: const BorderSide(
                                      color: Colors.white38),
                                ),
                              ),
                            ],
                          ),
                        )
                      : _error != null
                          ? Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    _error!,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                        color: Colors.white70),
                                  ),
                                  SizedBox(height: 20),
                                  // Retry reopens the file with Media3;
                                  // "Try with MPV" switches engines.
                                   Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      OutlinedButton.icon(
                                        onPressed: () {
                                          _error = null;
                                          _ioRetries = 0;
                                          _retrying = false;
                                          setState(() {});
                                          _reopenAt(_position, _duration);
                                        },
                                        icon: const Icon(Icons.refresh),
                                        label: Text(AppLocalizations.of(context).errorRetry),
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor: Colors.white,
                                          side: const BorderSide(
                                              color: Colors.white38),
                                        ),
                                      ),
                                      // Audio files always use the primary
                                      // engine (see _engine) - no MPV switch.
                                      if (Platform.isAndroid &&
                                          _hasVideoTrack &&
                                          _mpvSourceFor(_current).isNotEmpty) ...[
                                        SizedBox(width: 12),
                                        OutlinedButton.icon(
                                          onPressed: _mpvActive
                                              ? null
                                              : () => _startMpvManual(),
                                          icon: const Icon(Icons.play_arrow),
                                          label: Text(AppLocalizations.of(context).errorTryMpv),
                                          style: OutlinedButton.styleFrom(
                                            foregroundColor: Colors.white,
                                            side: const BorderSide(
                                                color: Colors.white38),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  SizedBox(height: 12),
                                  if (Platform.isAndroid)
                                    OutlinedButton.icon(
                                      onPressed: () => _openInExternalPlayer(),
                                      icon: const Icon(Icons.open_in_new),
                                      label: Text(AppLocalizations.of(context).errorOpenExternal),
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: Colors.white70,
                                        side: const BorderSide(
                                            color: Colors.white24),
                                      ),
                                    ),
                                ],
                              ),
                            )
                          : const Icon(
                              Icons.movie_filter,
                              size: 96,
                              color: Colors.white24,
                            ),
                ),
              ),
            // Double-tap seek ripple (±10 s on the tapped half).
            if (_dtSeekSide != null)
              Positioned(
                top: 0,
                bottom: 0,
                left: _dtSeekSide == -1 ? 0 : null,
                right: _dtSeekSide == 1 ? 0 : null,
                width: MediaQuery.sizeOf(context).width / 2,
                child: IgnorePointer(
                  child: Center(
                    child: AnimatedOpacity(
                      opacity: 0.85,
                      duration: const Duration(milliseconds: 120),
                      child: Container(
                        padding: const EdgeInsets.all(18),
                        decoration: const BoxDecoration(
                          color: Colors.black54,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          _dtSeekSide == -1
                              ? Icons.replay_10
                              : Icons.forward_10,
                          color: Colors.white,
                          size: 42,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            // Hold-to-2x badge (issue #57): while the finger is down, a
            // compact pill at the top centre says the picture is speeding.
            // IgnorePointer so it can never steal the (still-held) gesture.
            if (_speedHoldActive)
              Positioned(
                top: MediaQuery.paddingOf(context).top + 12,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: Center(
                    child: AnimatedOpacity(
                      opacity: 1.0,
                      duration: const Duration(milliseconds: 120),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          '${speedLabel(_speedHoldRate)} »',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            // Playback stats HUD, top-RIGHT below the top bar
            // (issue #71: moved to the right side so it never collides with
            // the back button / title on narrow phones). The top bar can
            // overlap it briefly while controls are visible; the chips flash
            // for 5 s per open and then the HUD owns the corner again.
            if (_statsHudVisible && !_inPip)
              Positioned(
                top: MediaQuery.paddingOf(context).top + 52,
                right: 12,
                child: IgnorePointer(
                  child: PlaybackStatsHud(stats: _statsSnapshot),
                ),
              ),
            // Horizontal-swipe seek preview (timestamp + frame thumbnail).
            if (_seekPreviewActive)
              Positioned(
                left: 0,
                right: 0,
                bottom: 96,
                child: Center(child: _buildSeekPreview()),
              ),
            // Swipe-gesture feedback overlay (brightness / volume) plus the
            // one-off safety warning that fires at the risky thresholds
            // (volume above 100%, full brightness).
            // Warning pill stays centred. ALWAYS in the Stack (toggled by
            // opacity) - a conditional child would shift sibling indices and
            // recreate the disc overlay's State mid-gesture, restarting the
            // vinyl spin (user report 2026-11-29).
            IgnorePointer(
              child: AnimatedOpacity(
                opacity: _gestureSafetyWarning != null ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 200),
                child: Center(
                  child: _gestureSafetyWarning != null
                      ? _buildGestureSafetyWarning()
                      : const SizedBox.shrink(),
                ),
              ),
            ),
            // Level slider on the OPPOSITE side from the gesture, so a
            // left-side brightness swipe renders the
            // slider on the right edge, a right-side volume swipe on
            // the left edge, so the bar never sits under the finger.
            // MUST be a direct child of this Stack: a Positioned inside
            // a Column/Flex throws "FlexParentData is not a subtype of
            // StackParentData" on mount and greys out the whole player
            // (iOS crash 2026-11-12, dreamplayer_crash.log). Also ALWAYS
            // present (opacity-toggled) for the same sibling-index reason.
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _swipeType != null ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 200),
                  child: Align(
                    alignment: _lastSwipeType == _SwipeType.brightness
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: Padding(
                      padding: EdgeInsets.only(
                        left: _lastSwipeType == _SwipeType.brightness
                            ? 24
                            : MediaQuery.paddingOf(context).left + 16,
                        right: _lastSwipeType == _SwipeType.brightness
                            ? MediaQuery.paddingOf(context).right + 16
                            : 24,
                      ),
                      child: _buildGestureSlider(),
                    ),
                  ),
                ),
              ),
            ),
            if (_buffering && _backendReady && _error == null)
              Center(
                child: CircularProgressIndicator(color: Colors.white),
              ),
            // Spinning vinyl disc (audio-only). Rendered in the MAIN stack;
            // not interactive (DJ scratch removed 2026-11-27). Portrait:
            // centered; landscape: right half (the text overlay owns the
            // left half).
            if (_isAudioOnly && _error == null && !_inPip)
              Positioned.fill(
                child: Builder(
                  builder: (context) {
                    final mq = MediaQuery.sizeOf(context);
                    final dpr = MediaQuery.devicePixelRatioOf(context);
                    final landscape = mq.width > mq.height;
                    // Disc/art is BIGGER in portrait and shifted slightly up
                    // (user request 2026-11-29).
                    final discSize = landscape
                        ? (mq.height * 0.7).clamp(150.0, 300.0)
                        : (math.min(mq.width, mq.height) * 0.56)
                            .clamp(160.0, 340.0);
                    // Vinyl disc by default; when the user toggled "plain
                    // cover art" (top-bar button) and the file HAS embedded
                    // art, show a rounded art card instead. The disc is NOT
                    // interactive - the DJ scratch
                    // gestures were removed 2026-11-27 (see the field docs).
                    final showPlainArt = _audioPlainArt && _audioArt != null;
                    final showLyrics = _lyricsViewOn;
                    // Lyrics get a TALL viewing area (user request 2026-11-29:
                    // "make lyrics take more space") - bigger than the disc.
                    final lyricsHeight = landscape
                        ? mq.height * 0.86
                        : mq.height * 0.58;
                    final Widget lyricsView = _LyricsView(
                      lines: _hasSyncedLyrics
                          ? _lyrics
                          : (_lyricsPlain ?? const <String>[])
                              .map((t) => LrcLine(0, t))
                              .toList(),
                      synced: _hasSyncedLyrics,
                      positionMs: _position.inMilliseconds,
                      height: lyricsHeight,
                      width: landscape ? mq.width / 2 - 32 : mq.width - 48,
                      onSeekToMs: _seekToLyricLine,
                    );
                    final Widget art = showPlainArt
                        ? ClipRRect(
                            borderRadius: BorderRadius.circular(24),
                            child: Image.memory(
                              _audioArt!,
                              width: discSize,
                              height: discSize,
                              fit: BoxFit.cover,
                              gaplessPlayback: true,
                              cacheWidth: (discSize * dpr).ceil(),
                              cacheHeight: (discSize * dpr).ceil(),
                              errorBuilder: (_, _, _) => VinylDisc(
                                spinning: _playing && !_buffering,
                                artBytes: null,
                                size: discSize,
                              ),
                            ),
                          )
                        : VinylDisc(
                            spinning: _playing && !_buffering,
                            artBytes: _audioArt,
                            size: discSize,
                          );
                    if (landscape) {
                      // Landscape (user request 2026-11-29): LYRICS on the
                      // LEFT half, vinyl disc / album art stays on the RIGHT
                      // half - not the other way round. The panel swap
                      // cross-fades (2026-11-29: "in landscape it doesnt fade
                      // in or out").
                      return Stack(
                        children: [
                          Positioned(
                            left: 0,
                            top: 0,
                            bottom: 0,
                            width: mq.width / 2,
                            child: Center(
                              child: AnimatedCrossFade(
                                duration: const Duration(milliseconds: 300),
                                crossFadeState: showLyrics
                                    ? CrossFadeState.showFirst
                                    : CrossFadeState.showSecond,
                                firstChild: lyricsView,
                                secondChild: const SizedBox.shrink(),
                              ),
                            ),
                          ),
                          Positioned(
                            right: 0,
                            top: 0,
                            bottom: 0,
                            width: mq.width / 2,
                            child: Center(child: art),
                          ),
                        ],
                      );
                    }
                    // Portrait: lyrics centered when on; otherwise the
                    // (bigger) art, shifted slightly upward. Cross-fade the
                    // swap too.
                    return AnimatedCrossFade(
                      duration: const Duration(milliseconds: 300),
                      crossFadeState: showLyrics
                          ? CrossFadeState.showFirst
                          : CrossFadeState.showSecond,
                      firstChild: Center(child: lyricsView),
                      secondChild: Align(
                          alignment: const Alignment(0, -0.12), child: art),
                    );
                  },
                ),
              ),

            AnimatedSlide(
              duration: const Duration(milliseconds: 200),
              offset: _controlsVisible ? Offset.zero : const Offset(0, -1),
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.72),
                      Colors.black.withValues(alpha: 0.35),
                      Colors.transparent,
                    ],
                  ),
                ),
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(4, 4, 4, 16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            _TvControlButton(
                              key: const ValueKey('top_bar_back'),
                              onPressed: () => Navigator.of(context).pop(),
                              icon: const Icon(Icons.arrow_back),
                              color: Colors.white,
                              onFocusChange: (_) => _showControls(),
                            ),
                            SizedBox(width: 4),
                            Expanded(
                              child: Row(
                                children: [
                                  Flexible(
                                    flex: 3,
                                    child: Text(
                                      _displayTitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 16,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  // The episode, beside the show title: the
                                  // code is the identity, the name is a bonus
                                  // that many shows simply do not have.
                                  if (episodeLine != null) ...[
                                    const SizedBox(width: 8),
                                    Flexible(
                                      flex: 4,
                                      child: Text.rich(
                                        TextSpan(
                                          children: [
                                            TextSpan(
                                              text: episodeLine.code,
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                            if (episodeLine.name != null)
                                              TextSpan(
                                                text: ' · ${episodeLine.name}',
                                                style: const TextStyle(
                                                  color: Colors.white70,
                                                ),
                                              ),
                                          ],
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                              if (AirPlayButton.isSupported) ...[
                                const AirPlayButton(),
                                const SizedBox(width: 4),
                              ],
                              const SizedBox(width: 4),
                             _TvControlButton(
                                 key: const ValueKey('top_bar_info'),
                                 onPressed: _openVideoInfoSheet,
                                 icon: const Icon(Icons.info_outline),
                                 color: Colors.white,
                                 onFocusChange: (_) => _showControls(),
                               ),
                             if (_isAudioOnly && !_inPip) ...[
                               SizedBox(width: 4),
                               _TvControlButton(
                                 key: const ValueKey('top_bar_art_style'),
                                 onPressed: _toggleAudioArtStyle,
                                 icon: Icon(_audioPlainArt
                                     ? Icons.album
                                     : Icons.image),
                                 color: Colors.white,
                                 onFocusChange: (_) => _showControls(),
                               ),
                               // Lyrics button (the in-place lyrics toggle,
                               // user request 2026-11-28):
                               // swaps the centre artwork for the synced
                               // lyric list. Only offered when the file
                               // actually has synced lyrics.
                               if (_hasLyrics) ...[
                                 SizedBox(width: 4),
                                 _TvControlButton(
                                   key: const ValueKey('top_bar_lyrics'),
                                   onPressed: _toggleLyricsView,
                                   icon: Icon(Icons.lyrics),
                                   color: _showLyrics
                                       ? Theme.of(context).colorScheme.primary
                                       : Colors.white,
                                   onFocusChange: (_) => _showControls(),
                                 ),
                               ],
                             ],
                                                          // The tune (picture settings) button is hidden for audio-only
                             // playback - it is video-only (user request 2026-11-27).
                             if ((_mpvReady || _exo != null) && !_isAudioOnly) ...[
                               SizedBox(width: 4),
                               _TvControlButton(
                                 key: const ValueKey('top_bar_tune'),
                                 onPressed: _touchLocked
                                     ? null
                                     : (_mpvActive || _mpvReady)
                                         ? _openMpvPictureControls
                                         : _openPicturePanel,
                                 icon: const Icon(Icons.tune),
                                 color: Colors.white,
                                 onFocusChange: (_) => _showControls(),
                               ),
                             ],
                             SizedBox(width: 4),
                          ],
                        ),
                        // Defense-in-depth pip gate: the top bar already slides
                        // off when _controlsVisible is false (which happens
                        // when pip activates), but we also explicitly skip
                        // rendering the chip row if _inPip is true. The pip
                        // window must show ONLY the video - no chips, no
                        // network indicator, no title bar.
                        if (!_inPip &&
                            (chipLine1.isNotEmpty || chipLine2.isNotEmpty)) ...[
                          SizedBox(height: 4),
                          Padding(
                            padding:
                                const EdgeInsets.symmetric(horizontal: 8),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                // Line 1: format badges (resolution, HDR,
                                // video codec, audio codec, state pills).
                                if (chipLine1.isNotEmpty)
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 4,
                                    children: chipLine1,
                                  ),
                                if (chipLine1.isNotEmpty && chipLine2.isNotEmpty)
                                  const SizedBox(height: 4),
                                // Line 2: HW/SW decoders below their codecs
                                // (issue #71).
                                if (chipLine2.isNotEmpty)
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 4,
                                    children: chipLine2,
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
            AnimatedOpacity(
              duration: const Duration(milliseconds: 200),
              opacity: _controlsVisible ? 1 : 0,
              child: IgnorePointer(
                ignoring: !_controlsVisible,
                child: Center(
                  // Audio-only playback hides the centre pill entirely - the
                  // music transport row lives in the bottom bar under the
                  // seekbar (user request 2026-11-27).
                  child: _isAudioOnly && !_inPip
                      ? const SizedBox.shrink()
                      : FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Episode skip buttons (issue #77): OUTSIDE the
                      // chapter cluster so episode navigation reads
                      // differently from chapter navigation. Hidden for
                      // standalone movies and any source whose listing
                      // cannot place this file.
                      if (_showEpisodeNav) ...[
                        _episodeButton(
                          key: const ValueKey('transport_prev_episode'),
                          icon: Icons.keyboard_double_arrow_left,
                          onPressed: (_siblingsIndex ?? 0) > 0
                              ? () => _skipEpisode(-1)
                              : null,
                        ),
                        const SizedBox(width: 8),
                      ],
                      // Chapter jump, beside play/pause on every platform
                      // (issue #40). Only when the file actually has chapters,
                      // so nothing else changes. They sit INSIDE the pill
                      // rather than in the bottom bar because the pill is
                      // already the "big transport" cluster, and a viewer
                      // skipping an opening is looking at the video, not at
                      // the chrome down below.
                      if (_chapters.length > 1) ...[
                        _chapterButton(
                          key: const ValueKey('transport_prev_chapter'),
                          icon: const Icon(Icons.skip_previous),
                          onPressed: _gotoPreviousChapter,
                        ),
                        SizedBox(width: 8),
                      ],
                      // ±10 s buttons are TV-only (D-pad has no double-tap
                      // gesture); phones use the double-tap-to-seek gesture.
                      if (_isTv) ...[
                        _TvControlButton(
                          key: const ValueKey('transport_seek_back'),
                          focusNode: _seekBackFocusNode,
                          // Never autofocus: the reveal belongs to play/pause
                          // (user report 2026-12-10). The node stays for the
                          // info sheet / tests to target if ever needed.
                          onPressed: !_backendReady
                              ? null
                              : () => _seekBy(const Duration(seconds: -10)),
                          iconSize: 40,
                          icon: const Icon(Icons.replay_10),
                          color: Colors.white,
                          onFocusChange: (_) => _showControls(),
                        ),
                        SizedBox(width: 8),
                      ],
                      _TvControlButton(
                        key: const ValueKey('transport_play_pause'),
                        focusNode: _playPauseFocusNode,
                        onPressed: !_backendReady ? null : _togglePlayPause,
                        iconSize: 72,
                        autofocus: true,
                        alwaysShowHighlight: !_isTv,
                        icon: Icon(
                          _completed
                              ? Icons.replay
                              : _playing
                              ? Icons.pause_circle_filled
                              : Icons.play_circle_fill,
                        ),
                        color: Colors.white,
                        onFocusChange: (_) => _showControls(),
                      ),
                      if (_isTv) ...[
                        SizedBox(width: 8),
                        _TvControlButton(
                          key: const ValueKey('transport_seek_forward'),
                          onPressed: !_backendReady
                              ? null
                              : () => _seekBy(const Duration(seconds: 10)),
                          iconSize: 40,
                          icon: const Icon(Icons.forward_10),
                          color: Colors.white,
                          onFocusChange: (_) => _showControls(),
                        ),
                      ],
                      if (_chapters.length > 1) ...[
                        SizedBox(width: 8),
                        _chapterButton(
                          key: const ValueKey('transport_next_chapter'),
                          icon: const Icon(Icons.skip_next),
                          onPressed: _gotoNextChapter,
                        ),
                      ],
                      if (_showEpisodeNav) ...[
                        const SizedBox(width: 8),
                        _episodeButton(
                          key: const ValueKey('transport_next_episode'),
                          icon: Icons.keyboard_double_arrow_right,
                          onPressed: _siblingsIndex! < (_siblingCount ?? 0) - 1
                              ? () => _skipEpisode(1)
                              : null,
                        ),
                      ],
                    ],
                          ),
                        ),
                ),
              ),
            ),
            // Chapter jump confirmation. Anchored above the bottom bar so it
            // never covers the seekbar markers the user just clicked.
            if (_chapterToast != null)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: MediaQuery.sizeOf(context).height * 0.22,
                  child: IgnorePointer(
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black87,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          _chapterToast!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white, fontSize: 13),
                        ),
                      ),
                    ),
                  ),
                ),
            AnimatedSlide(
              duration: const Duration(milliseconds: 200),
              offset: _controlsVisible ? Offset.zero : const Offset(0, 1),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.35),
                        Colors.black.withValues(alpha: 0.72),
                      ],
                    ),
                  ),
                  child: SafeArea(
                    top: false,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: MediaQuery.sizeOf(context).height * 0.5,
                      ),
                      child: SingleChildScrollView(
                        reverse: true,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(8, 2, 8, 2),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // Audio-only: codec pill FIRST, then the
                              // time row ("codec pill then time", user
                              // request 2026-11-29).
                              if (_isAudioOnly && !_inPip)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 2),
                                  child: Center(child: _audioCodecPill()),
                                ),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    _formatDuration(
                                      _dragging
                                          ? Duration(
                                              milliseconds: _dragValue.round(),
                                            )
                                          : _position,
                                    ),
                                    style: const TextStyle(color: Colors.white),
                                  ),
                                  Text(
                                    _formatDuration(total),
                                    style: const TextStyle(color: Colors.white),
                                  ),
                                ],
                              ),
                              _BufferedSeekBar(
                                value: sliderValue,
                                max: maxMs,
                                bufferedMs: _buffered.inMilliseconds
                                    .toDouble()
                                    .clamp(0, maxMs),
                                onChangeStart: _onSeekStart,
                                onChanged: _onSeekUpdate,
                                onChangeEnd: _onSeekEnd,
                                onFocusChange: (_) => _showControls(),
                                chapters: _chapters,
                                onDoubleTap: _gotoNextChapter,
                              ),
                              // Audio-only: the bottom bar shows the MUSIC
                              // transport row (shuffle/prev/play/next/repeat)
                              // under the seekbar (user screenshot
                              // 2026-11-27).
                              if (_isAudioOnly && !_inPip)
                                Center(
                                  child: _audioTransportRow(inBottomBar: true),
                                )
                              else
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  _TvControlButton(
                                    key: const ValueKey('bottom_bar_audio'),
                                    onPressed: _openAudioTrackSheet,
                                    icon: const Icon(Icons.graphic_eq),
                                    color: Colors.white,
                                    onFocusChange: (_) => _showControls(),
                                  ),
                                  _TvControlButton(
                                    key: const ValueKey('bottom_bar_subs'),
                                    onPressed: _openSubtitleSheet,
                                    icon: Icon(
                                      (_mpvReady
                                              ? _mpvSubtitleOn
                                              : _subtitleOn)
                                          ? Icons.closed_caption
                                          : Icons.closed_caption_off,
                                    ),
                                    color: (_mpvReady
                                            ? _mpvSubtitleOn
                                            : _subtitleOn)
                                        ? Colors.white
                                        : Colors.white54,
                                    onFocusChange: (_) => _showControls(),
                                  ),
                                  _TvControlButton(
                                    onPressed: _openMoreSheet,
                                    icon: const Icon(Icons.more_vert),
                                    color: Colors.white,
                                    onFocusChange: (_) => _showControls(),
                                  ),
                                  if (!_isTv)
                                    _TvControlButton(
                                      onPressed: _toggleTouchLock,
                                      icon: Icon(
                                        _touchLocked
                                            ? Icons.lock
                                            : Icons.lock_open,
                                      ),
                                      color: _touchLocked
                                          ? Colors.amber
                                          : Colors.white,
                                    ),
                                  if (!_isTv)
                                    _TvControlButton(
                                      onPressed: _toggleFullscreen,
                                      icon: Icon(
                                        _fullscreen
                                            ? Icons.fullscreen_exit
                                            : Icons.fullscreen,
                                      ),
                                      color: Colors.white,
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
             ),
            // "Skip intro/recap/credits" pill (YouTube/Netflix-style),
            // bottom-right while the playhead is inside (or within 5 s of) a
            // segment. It auto-hides 5 s after entry (user request): a long
            // recap otherwise kept the button up for its whole length. Re-entering
            // the segment brings it back for another 5 s; the player menu's skip
            // rows always work. It MUST sit after the bottom bar in the Stack: the bar
            // is a later child, so an earlier pill is painted under it and
            // its taps land on the seekbar (reported on iOS, where the bar is
            // taller because of the home-indicator safe area). Anchored above
            // the bar: 128 + safe-area bottom clears it on both platforms
            // (issue #62: raised from 112 so it doesn't sit flush on the
            // seekbar). Unlike the rest of the HUD it stays visible when the
            // controls fade AND while touch-locked (issue #62) - the pill is
            // a later Stack child than the gesture catcher, so its taps win.
            // TV gets the sheet rows instead (no hover), so hidden there.
            if (!_isTv && _skipIntroVisible)
              Positioned(
                right: 16,
                bottom: 128 + MediaQuery.paddingOf(context).bottom,
                child: OutlinedButton.icon(
                  onPressed: () {
                    final p = _promptSegment;
                    if (p != null) _skipSegment(p);
                  },
                  icon: Icon(
                    switch (_promptSegment?.kind) {
                      SkipSegmentKind.recap => Icons.replay,
                      SkipSegmentKind.credits => Icons.fast_forward,
                      _ => Icons.skip_next,
                    },
                    size: 18,
                  ),
                  label: Text(
                      'Skip ${_promptSegment?.kind.name ?? 'intro'}'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    backgroundColor: Colors.black.withValues(alpha: 0.72),
                    side: const BorderSide(color: Colors.white54),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20)),
                  ),
                ),
              ),

             if (_mpvPictureControlsOpen && _mpvReady && !_inPip)
               Positioned.fill(
                 child: GestureDetector(
                   behavior: HitTestBehavior.translucent,
                   onTap: _closeMpvPictureControls,
                   child: Align(
                     alignment: Alignment.bottomCenter,
                     child: Padding(
                       padding: EdgeInsets.fromLTRB(
                         16,
                         16,
                         16,
                         MediaQuery.paddingOf(context).bottom + 92,
                       ),
                        child: _MpvPictureControls(
                          brightness: _mpvPictureBrightness,
                          contrast: _mpvPictureContrast,
                          saturation: _mpvPictureSaturation,
                          gamma: _mpvPictureGamma,
                          anime4kEnabled: _mpvAnime4kEnabled,
                          anime4kMode: _mpvAnime4kMode,
                          anime4kAvailable: _mpvAnime4kEligible,
                          anime4kApplying: _mpvAnime4kApplying,
                          anime4kStatus: _mpvAnime4kStatus,
                          toneMapMode: _toneMapMode,
                          toneMapNotice: _mpvHdrModeNotice,
                          gpuNextAvailable: _mpvGpuNext == true,
                           interpolation: _mpvInterpolation,
                           thermalTier: _thermalTier,
                           thermalHeadroom: _thermalHeadroom,
                           deband: _mpvDeband,
                           dither: _mpvDither,
                           onChanged: _updateMpvPicture,
                           onVideoToggleChanged: _updateMpvVideoToggle,
                          onAnime4kChanged: _setMpvAnime4kEnabled,
                          onAnime4kModeChanged: _setMpvAnime4kMode,
                          onToneMapModeChanged: _setMpvToneMapMode,
                          onInterpolationChanged: _setMpvInterpolationConfig,
                          onReset: _resetMpvPictureControls,
                          onClose: _closeMpvPictureControls,
                           profiles: _PictureProfilesSection(
                             onApply: _applyPictureProfile,
                             onSaveCurrent: _saveCurrentPictureProfile,
                           ),
                        ),

                     ),
                   ),
                 ),
               ),
              if (_picturePanelOpen && !_mpvActive && !_inPip)
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: _closePicturePanel,
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          16, 16, 16,
                          MediaQuery.paddingOf(context).bottom + 92,
                        ),
                        child: _Media3PictureControls(
                          available: _media3PictureAvailable,
                          brightness: _exoPictureBrightness,
                          contrast: _exoPictureContrast,
                          saturation: _exoPictureSaturation,
                          onChanged: _updateExoPicture,
                          onReset: _resetExoPicture,
                          onClose: _closePicturePanel,
                          profiles: _PictureProfilesSection(
                            onApply: _applyPictureProfile,
                            onSaveCurrent: _saveCurrentPictureProfile,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
           ],
         ),
       ),
     ),
     );
   }
 }


class _MpvPictureControls extends StatelessWidget {
  const _MpvPictureControls({
    required this.brightness,
    required this.contrast,
    required this.saturation,
    required this.gamma,
    required this.anime4kEnabled,
    required this.anime4kMode,
    required this.anime4kAvailable,
    required this.anime4kApplying,
    required this.anime4kStatus,
    required this.toneMapMode,
    required this.toneMapNotice,
    required this.gpuNextAvailable,
    required this.interpolation,
    required this.thermalTier,
    required this.thermalHeadroom,
    required this.deband,
    required this.dither,
    required this.onChanged,
    required this.onVideoToggleChanged,
    required this.onAnime4kChanged,
    required this.onAnime4kModeChanged,
    required this.onToneMapModeChanged,
    required this.onInterpolationChanged,
    required this.onReset,
    required this.onClose,
    this.profiles,
  });

  final double brightness;
  final double contrast;
  final double saturation;
  final double gamma;
  final bool anime4kEnabled;
  final Anime4kMode anime4kMode;
  final bool anime4kAvailable;
  final bool anime4kApplying;
  final String anime4kStatus;
  final ToneMapMode toneMapMode;
  final String? toneMapNotice;
  final bool gpuNextAvailable;
  final MpvInterpolationConfig interpolation;
  final ThermalTier thermalTier;
  final double thermalHeadroom;
  final bool deband;
  final bool dither;
  final void Function(String property, double value) onChanged;
  final void Function(String property, bool value) onVideoToggleChanged;
  final Future<void> Function(bool enabled) onAnime4kChanged;
  final Future<void> Function(Anime4kMode mode) onAnime4kModeChanged;
  final Future<void> Function(ToneMapMode mode) onToneMapModeChanged;
  final Future<void> Function({int? targetFps, MpvInterpolationFilter? filter})
      onInterpolationChanged;
  final Future<void> Function() onReset;
  final VoidCallback onClose;
  final Widget? profiles;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.76),
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 420,
          maxHeight: MediaQuery.sizeOf(context).height * 0.72,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Picture',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: onClose,
                    icon: const Icon(Icons.close),
                    color: Colors.white70,
                    tooltip: 'Close',
                  ),
                ],
              ),
              _buildSlider('brightness', 'Brightness', brightness),
              _buildSlider('contrast', 'Contrast', contrast),
              _buildSlider('saturation', 'Saturation', saturation),
               _buildSlider('gamma', 'Gamma', gamma),
               // HDR presentation mode - the same list the overflow sheet
               // offers, next to Anime4K because the two shader chains are
               // mutually exclusive (one `glsl-shaders` list, two dialects).
               Row(
                 crossAxisAlignment: CrossAxisAlignment.center,
                 children: [
                   const Expanded(
                     child: Text(
                       'HDR output',
                       style: TextStyle(color: Colors.white70, fontSize: 13),
                     ),
                   ),
                   Expanded(
                     flex: 2,
                     child: DropdownButton<ToneMapMode>(
                       value: toneMapMode,
                       isExpanded: true,
                       underline: const SizedBox.shrink(),
                       items: [
                         for (final mode in ToneMapMode.values)
                           DropdownMenuItem(
                             value: mode,
                             enabled: !mode.usesHdrToysShaders ||
                                 gpuNextAvailable,
                             child: Text(
                               mode.label,
                               overflow: TextOverflow.ellipsis,
                             ),
                           ),
                       ],
                       onChanged: anime4kEnabled
                           ? null
                           : (mode) {
                               if (mode != null) {
                                 unawaited(onToneMapModeChanged(mode));
                               }
                             },
                     ),
                   ),
                 ],
               ),
               // Frame interpolation (issue #53) - libmpv only. Media3 hands
               // decoded frames straight to the SurfaceView, so there is no
               // renderer in which an extra frame could be produced.
               Row(
                 crossAxisAlignment: CrossAxisAlignment.center,
                 children: [
                   const Expanded(
                     child: Text(
                       'Frame rate',
                       style: TextStyle(color: Colors.white70, fontSize: 13),
                     ),
                   ),
                   Expanded(
                     flex: 2,
                     child: DropdownButton<int>(
                       value: interpolation.targetFps,
                       isExpanded: true,
                       underline: const SizedBox.shrink(),
                       items: [
                         for (final fps in MpvInterpolationStore.targetFpsChoices)
                           DropdownMenuItem(
                             value: fps,
                             child: Text(
                               fps <= 0
                                   ? AppLocalizations.of(context)
                                       .settingsMpvInterpolationOff
                                   : AppLocalizations.of(context)
                                       .settingsMpvInterpolationFps(fps),
                               overflow: TextOverflow.ellipsis,
                             ),
                           ),
                       ],
                       onChanged: (fps) {
                         if (fps != null) {
                           unawaited(onInterpolationChanged(targetFps: fps));
                         }
                       },
                     ),
                   ),
                 ],
               ),
               Row(
                 crossAxisAlignment: CrossAxisAlignment.center,
                 children: [
                   const Expanded(
                     child: Text(
                       'Interpolation quality',
                       style: TextStyle(color: Colors.white70, fontSize: 13),
                     ),
                   ),
                   Expanded(
                     flex: 2,
                     child: DropdownButton<MpvInterpolationFilter>(
                       value: interpolation.filter,
                       isExpanded: true,
                       underline: const SizedBox.shrink(),
                       items: [
                         for (final filter in MpvInterpolationFilter.values)
                           DropdownMenuItem(
                             value: filter,
                             child: Text(
                               switch (filter) {
                                 MpvInterpolationFilter.oversample =>
                                   AppLocalizations.of(context)
                                       .settingsMpvInterpolationQualitySharp,
                                 MpvInterpolationFilter.linear => AppLocalizations
                                     .of(context)
                                     .settingsMpvInterpolationQualityBalanced,
                                 MpvInterpolationFilter.bicubic =>
                                   AppLocalizations.of(context)
                                       .settingsMpvInterpolationQualitySmooth,
                               },
                               overflow: TextOverflow.ellipsis,
                             ),
                           ),
                       ],
                       onChanged: (filter) {
                         if (filter != null) {
                           unawaited(onInterpolationChanged(filter: filter));
                         }
                       },
                     ),
                   ),
                 ],
               ),
               if (thermalTier != ThermalTier.normal)
                 Padding(
                   padding: const EdgeInsets.only(top: 4),
                   child: Row(
                     crossAxisAlignment: CrossAxisAlignment.start,
                     children: [
                       Icon(
                         thermalTier == ThermalTier.critical
                             ? Icons.whatshot
                             : Icons.thermostat,
                         color: thermalTier == ThermalTier.critical
                             ? Colors.orangeAccent
                             : Colors.amberAccent,
                         size: 16,
                       ),
                       SizedBox(width: 6),
                       Expanded(
                         child: Text(
                           thermalTier == ThermalTier.critical
                               ? 'The phone is hot (${(thermalHeadroom * 100).round()}%) - frame interpolation and Anime4K were switched down.'
                               : 'The phone is warm (${(thermalHeadroom * 100).round()}%) - the frame rate is capped at ${thermalLimitFor(thermalTier).maxInterpolationFps} fps.',
                           style: const TextStyle(
                             color: Colors.amberAccent,
                             fontSize: 11,
                           ),
                         ),
                       ),
                     ],
                   ),
                 ),
               if (toneMapNotice != null)
                 Padding(
                   padding: const EdgeInsets.only(top: 4),
                   child: Row(
                     crossAxisAlignment: CrossAxisAlignment.start,
                     children: [
                       const Icon(
                         Icons.warning_amber_rounded,
                         color: Colors.orangeAccent,
                         size: 16,
                       ),
                       SizedBox(width: 6),
                       Expanded(
                         child: Text(
                           toneMapNotice!,
                           style: const TextStyle(
                             color: Colors.orangeAccent,
                             fontSize: 11,
                           ),
                         ),
                       ),
                     ],
                   ),
                 ),
               if (anime4kEnabled)
                 Padding(
                   padding: const EdgeInsets.only(top: 4),
                   child: Text(
                     'Anime4K owns the renderer - turn it off to change the HDR output.',
                     style: TextStyle(color: Colors.white38, fontSize: 11),
                   ),
                 ),
               SwitchListTile.adaptive(
                 contentPadding: EdgeInsets.zero,
                 dense: true,
                 title: const Text(
                   'Anime4K',
                   style: TextStyle(color: Colors.white, fontSize: 14),
                 ),
                 subtitle: Text(
                   anime4kStatus,
                   style: TextStyle(
                     color: anime4kEnabled ? Colors.tealAccent : Colors.white54,
                     fontSize: 12,
                   ),
                 ),
                 value: anime4kEnabled,
                 onChanged: anime4kApplying || !anime4kAvailable
                     ? null
                     : (value) => unawaited(onAnime4kChanged(value)),
                 ),
                 const SizedBox(height: 4),
                 Row(
                   crossAxisAlignment: CrossAxisAlignment.center,
                   children: [
                     Expanded(
                       child: Text(
                         AppLocalizations.of(context).playerAnime4kPreset,
                         style: const TextStyle(color: Colors.white70, fontSize: 13),
                       ),
                     ),
                     Expanded(
                       flex: 2,
                       child: DropdownButton<Anime4kMode>(
                         value: anime4kMode,
                         isExpanded: true,
                         underline: const SizedBox.shrink(),
                         items: [
                           for (final mode in Anime4kMode.values)
                             DropdownMenuItem(
                               value: mode,
                               child: Text(
                                 '${mode.label} · ${mode.description}',
                                 overflow: TextOverflow.ellipsis,
                               ),
                             ),
                         ],
                         onChanged: anime4kApplying ||
                                 !anime4kAvailable ||
                                 !anime4kEnabled
                             ? null
                             : (mode) {
                                 if (mode != null) {
                                   unawaited(onAnime4kModeChanged(mode));
                                 }
                               },
                       ),
                     ),
                   ],
                 ),
                 const SizedBox(height: 4),
                 const Row(
                   crossAxisAlignment: CrossAxisAlignment.start,
                   children: [
                     Icon(Icons.warning_amber_rounded, color: Colors.amberAccent, size: 16),
                     SizedBox(width: 6),
                     Expanded(
                       child: Text(
                         'Anime4K runs per frame and increases GPU load, heat, and battery use. Heavier modes may cause stutter on mobile.',
                         style: TextStyle(color: Colors.white54, fontSize: 11),
                       ),
                     ),
                   ],
                 ),
                if (anime4kApplying)
                  const LinearProgressIndicator(minHeight: 2),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text(
                    'Deband',
                    style: TextStyle(color: Colors.white, fontSize: 14),
                  ),
                  subtitle: const Text(
                    'Smooths gradient banding (GPU cost per frame)',
                    style: TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                  value: deband,
                  onChanged: (v) => onVideoToggleChanged('deband', v),
                ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text(
                    'Dither',
                    style: TextStyle(color: Colors.white, fontSize: 14),
                  ),
                  subtitle: const Text(
                    'Ordered dithering instead of rounding to 8-bit',
                    style: TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                  value: dither,
                  onChanged: (v) => onVideoToggleChanged('dither', v),
                ),
                if (profiles != null) ...[
                  const SizedBox(height: 8),
                  profiles!,
                ],
                const SizedBox(height: 4),


               Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () {
                    onReset();
                  },
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('Reset'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSlider(String property, String label, double value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: const TextStyle(color: Colors.white70, fontSize: 14),
              ),
            ),
            Text(
              value.round().toString(),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        Slider(
          value: value,
          min: mpvPictureAdjustmentMin,
          max: mpvPictureAdjustmentMax,
          divisions: 200,
          label: value.round().toString(),
          onChanged: (next) => onChanged(property, next),
        ),
      ],
    );
  }
}

/// Horizontally auto-scrolling single-line text (a basic marquee, user
/// request 2026-11-29: "when title is longer and doesnt
/// fit it should auto move like scroll"). Ping-pong scroll, only when the
/// text actually overflows its box; static otherwise.
class _MarqueeText extends StatefulWidget {
  const _MarqueeText(this.text, {required this.style});
  final String text;
  final TextStyle style;

  @override
  State<_MarqueeText> createState() => _MarqueeTextState();
}

class _MarqueeTextState extends State<_MarqueeText>
    with SingleTickerProviderStateMixin {
  final ScrollController _scroll = ScrollController();
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
  )..addListener(_tick);
  bool _overflow = false;

  void _tick() {
    if (_scroll.hasClients && _overflow) {
      _scroll.jumpTo(_scroll.position.maxScrollExtent * _anim.value);
    }
  }

  @override
  void dispose() {
    _anim.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final tp = TextPainter(
          text: TextSpan(text: widget.text, style: widget.style),
          maxLines: 1,
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: double.infinity);
        final overflow = tp.width > c.maxWidth;
        if (overflow != _overflow) {
          _overflow = overflow;
          if (_overflow) {
            _anim.repeat(reverse: true);
          } else {
            _anim.stop();
            if (_scroll.hasClients) _scroll.jumpTo(0);
          }
        }
        return ClipRect(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            controller: _scroll,
            physics: const NeverScrollableScrollPhysics(),
            child: Text(
              widget.text,
              style: widget.style,
              maxLines: 1,
              softWrap: false,
            ),
          ),
        );
      },
    );
  }
}

/// In-place synced lyrics view for audio-only playback (user request
/// 2026-11-28, polished 2026-11-29): a
/// scrollable list shown in the MIDDLE of the screen instead of the artwork
/// when the top-bar lyrics button is on.
///
/// - Fixed [itemExtent] per line so the active line is centered by ONE exact,
///   smooth `animateTo` (no estimate+refine double jump - user report
///   2026-11-29: "whole lyrics just moves down and lifts up").
/// - Distance-based animated opacity (active 1.0,
///   dist 1 = 0.70, dist 2 = 0.50, else 0.38): sung lines FADE OUT and upcoming
///   lines FADE IN as they approach the active one, so the list never looks
///   cluttered.
/// - The active line has per-word timings (enhanced LRC `<mm:ss.xx>word`, or
///   estimated) rendered word-by-word, each word fading in as it is sung
///   (karaoke). Lines wrap instead of ellipsizing. Tapping a line seeks to
///   its timestamp (`onSeekToMs`).
class _LyricsView extends StatefulWidget {
  const _LyricsView({
    required this.lines,
    required this.positionMs,
    required this.height,
    this.width,
    this.synced = true,
    this.onSeekToMs,
  });

  final List<LrcLine> lines;
  final int positionMs;
  final double height;
  final double? width;

  /// False for plain (unsynced) lyrics: no highlight, no auto-scroll, no tap.
  final bool synced;

  /// Tap-a-line-to-seek callback (an absolute, exact seek).
  final void Function(int ms)? onSeekToMs;

  @override
  State<_LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends State<_LyricsView> {
  static const double _lineExtent = 72;
  final ScrollController _scroll = ScrollController();
  int _active = -1;

  @override
  void initState() {
    super.initState();
    // Mount mid-song (lyrics button tapped, or resume from Continue Watching):
    // jump straight to the line at the current position instead of starting
    // at the top (user report 2026-11-29).
    _active = widget.synced ? lrcIndexAt(widget.lines, widget.positionMs) : -1;
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollActiveToCenter());
  }

  void _scrollActiveToCenter() {
    if (!mounted || !widget.synced || _active < 0 || !_scroll.hasClients) return;
    // Fixed itemExtent + symmetric padding (height/2 - lineExtent/2) make the
    // offset exact: item i's center lands at viewport offset `i * _lineExtent`.
    // Adding a small fraction of the viewport height puts the live line just
    // ABOVE center - passed lines above it, upcoming lines below (user report
    // 2026-11-29: "highlighted should be at center, upward = passed, below =
    // upcoming"). The old formula subtracted height/2 twice and pushed the
    // active line to the BOTTOM.
    final target = (_active * _lineExtent) + widget.height * 0.04;
    final max = _scroll.position.maxScrollExtent;
    _scroll.animateTo(target.clamp(0.0, max),
        duration: const Duration(milliseconds: 350), curve: Curves.easeInOut);
  }

  @override
  void didUpdateWidget(covariant _LyricsView old) {
    super.didUpdateWidget(old);
    if (!widget.synced) return;
    final idx = lrcIndexAt(widget.lines, widget.positionMs);
    if (idx != _active) {
      _active = idx;
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollActiveToCenter());
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // Compute the live line straight from the position on every build - never
    // rely on the _active field (that one only drives scrolling and is updated
    // in didUpdateWidget; using it for opacity made the fade lag a frame behind
    // in landscape, where the parent rebuilds more often).
    final active = widget.synced ? lrcIndexAt(widget.lines, widget.positionMs) : -1;
    return SizedBox(
      height: widget.height,
      width: widget.width,
      child: ListView.builder(
        controller: _scroll,
        padding: EdgeInsets.symmetric(vertical: widget.height / 2 - _lineExtent / 2),
        itemExtent: _lineExtent,
        itemCount: widget.lines.length,
        itemBuilder: (context, i) {
          final line = widget.lines[i];
          final isActive = i == active;
          // Signed distance from the live line: PASSED lines (above) fade
          // fully OUT of the screen, UPCOMING lines (below) fade IN from the
          // bottom as they approach - animated, so moving to the next line is
          // a smooth cross-fade, not a jump (user request 2026-11-29).
          final signed = active >= 0 ? (i - active) : 0;
          final dist = signed.abs();
          final double opacity = !widget.synced
              ? 1.0
              : isActive
                  ? 1.0
                  : signed < 0 // already sung - fade out of screen
                      ? dist == 1
                          ? 0.60
                          : dist == 2
                              ? 0.30
                              : 0.0
                      : dist == 1 // upcoming - fade in from below
                          ? 0.75
                          : dist == 2
                              ? 0.50
                              : dist == 3
                                  ? 0.25
                                  : dist == 4
                                      ? 0.10
                                      : 0.0;
          final words = isActive ? line.words : null;
          final wordIdx = isActive && words != null
              ? lrcWordIndexAt(words, widget.positionMs)
              : -1;
          return AnimatedOpacity(
            opacity: opacity,
            duration: Duration(milliseconds: isActive ? 250 : 400),
            curve: Curves.easeOut,
            child: GestureDetector(
              onTap: widget.synced && widget.onSeekToMs != null
                  ? () => widget.onSeekToMs!(line.timeMs)
                  : null,
              child: Center(
                child: AnimatedScale(
                  scale: isActive ? 1.03 : 1.0,
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeOut,
                  child: Container(
                    constraints: BoxConstraints(maxWidth: (widget.width ?? double.infinity) - 24),
                    padding:
                        const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
                    child: words != null
                        // Karaoke: word-by-word spans, each fading in as its
                        // timestamp passes. Wrap (not ellipsis) so long
                        // lines fit the fixed line box.
                        ? Wrap(
                            alignment: WrapAlignment.center,
                            runSpacing: 4,
                            children: [
                              for (var w = 0; w < words.length; w++)
                                AnimatedDefaultTextStyle(
                                  duration: const Duration(milliseconds: 220),
                                  curve: Curves.easeOut,
                                  style: TextStyle(
                                    color: w <= wordIdx
                                        ? cs.primary
                                        : cs.onSurface.withValues(alpha: 0.85),
                                    fontSize: w <= wordIdx ? 17 : 15,
                                    fontWeight: w <= wordIdx
                                        ? FontWeight.w800
                                        : FontWeight.w500,
                                  ),
                                  child: Text('${words[w].text} ',
                                      softWrap: false),
                                ),
                            ],
                          )
                        : AnimatedDefaultTextStyle(
                            duration: const Duration(milliseconds: 220),
                            curve: Curves.easeOut,
                            style: TextStyle(
                              color: isActive
                                  ? cs.primary
                                  : cs.onSurfaceVariant.withValues(alpha: 0.85),
                              fontSize: isActive ? 17 : 14,
                              fontWeight:
                                  isActive ? FontWeight.w700 : FontWeight.w400,
                            ),
                            child: Text(
                              line.text,
                              textAlign: TextAlign.center,
                              softWrap: true, // long lines wrap, never "..."
                            ),
                          ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Custom seekbar with a gray buffer-progress indicator behind the active
/// progress. Flutter's [Slider] has no built-in buffer visualization, so this
/// draws three layers: background track (dark), buffer fill (medium gray),
/// progress fill (white), and a thumb circle.
class _BufferedSeekBar extends StatefulWidget {
  const _BufferedSeekBar({
    required this.value,
    required this.max,
    required this.bufferedMs,
    this.chapters = const [],
    this.onChangeStart,
    this.onChanged,
    this.onChangeEnd,
    this.onFocusChange,
    this.onDoubleTap,
  });

  final double value;
  final double max;
  final double bufferedMs;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;
  final ValueChanged<bool>? onFocusChange;

  /// Chapter markers drawn on the track, and the target of a double-tap.
  final List<ExoChapter> chapters;
  final VoidCallback? onDoubleTap;

  @override
  State<_BufferedSeekBar> createState() => _BufferedSeekBarState();
}

class _BufferedSeekBarState extends State<_BufferedSeekBar> {
  static const double _trackHeight = 4;
  static const double _activeTrackHeight = 6;
  static const double _thumbRadius = 7;
  static const double _thumbActiveRadius = 11;
  static const double _touchHeight = 48;
  static const double _horizontalPadding = 12;

  bool _dragging = false;
  double _dragValue = 0;
  final FocusNode _focusNode = FocusNode();

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  double get _clampedMax => widget.max > 0 ? widget.max : 1;

  double _valueFromOffset(double localX, double totalWidth) {
    final trackWidth = totalWidth - (_horizontalPadding * 2);
    if (trackWidth <= 0) return 0;
    final trackDx = (localX - _horizontalPadding).clamp(0.0, trackWidth);
    final fraction = trackDx / trackWidth;
    return fraction * _clampedMax;
  }

  void _handleTouchStart(Offset localPosition, double totalWidth) {
    final ms = _valueFromOffset(localPosition.dx, totalWidth);
    setState(() {
      _dragging = true;
      _dragValue = ms;
    });
    widget.onChangeStart?.call(ms);
    widget.onChanged?.call(ms);
  }

  void _handleTouchUpdate(Offset localPosition, double totalWidth) {
    if (!_dragging) return;
    final ms = _valueFromOffset(localPosition.dx, totalWidth);
    setState(() => _dragValue = ms);
    widget.onChanged?.call(ms);
  }

  void _handleTouchEnd() {
    if (!_dragging) return;
    final ms = _dragValue;
    setState(() => _dragging = false);
    widget.onChangeEnd?.call(ms);
  }

  void _stepSeek(double deltaMs) {
    final maxVal = _clampedMax;
    final current = _dragging ? _dragValue : widget.value;
    final target = (current + deltaMs).clamp(0.0, maxVal);
    widget.onChangeStart?.call(target);
    widget.onChanged?.call(target);
    widget.onChangeEnd?.call(target);
  }

  @override
  Widget build(BuildContext context) {
    final currentMs = _dragging ? _dragValue : widget.value;
    final positionFraction = (currentMs / _clampedMax).clamp(0.0, 1.0);
    final bufferFraction = (widget.bufferedMs / _clampedMax).clamp(0.0, 1.0);
    final isFocused = _focusNode.hasFocus;
    final currentThumbRadius = _dragging ? _thumbActiveRadius : _thumbRadius;

    return Focus(
      focusNode: _focusNode,
      onFocusChange: (focused) {
        if (focused) widget.onFocusChange?.call(focused);
        if (mounted) setState(() {});
      },
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent || event is KeyRepeatEvent) {
          final key = event.logicalKey;
          if (key == LogicalKeyboardKey.arrowLeft) {
            _stepSeek(-10000);
            return KeyEventResult.handled;
          } else if (key == LogicalKeyboardKey.arrowRight) {
            _stepSeek(10000);
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final totalWidth = constraints.maxWidth;
          final trackWidth = (totalWidth - (_horizontalPadding * 2)).clamp(0.0, double.infinity);
          final thumbX = _horizontalPadding + positionFraction * trackWidth;
          final bufferWidth = bufferFraction * trackWidth;
          final activeWidth = positionFraction * trackWidth;

          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (details) => _handleTouchStart(details.localPosition, totalWidth),
            onTapUp: (_) => _handleTouchEnd(),
            onTapCancel: () => _handleTouchEnd(),
            onHorizontalDragStart: (details) => _handleTouchStart(details.localPosition, totalWidth),
            onHorizontalDragUpdate: (details) => _handleTouchUpdate(details.localPosition, totalWidth),
            onHorizontalDragEnd: (_) => _handleTouchEnd(),
            onHorizontalDragCancel: () => _handleTouchEnd(),
            // Chapter jump lives on a DOUBLE-tap of the bar, not on the
            // horizontal swipe: that swipe is ±90s scrub, and quietly changing
            // what a gesture means would break it for every video with no
            // chapters at all.
            onDoubleTap: widget.chapters.length > 1 ? widget.onDoubleTap : null,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              height: _touchHeight,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                color: isFocused
                    ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.12)
                    : Colors.transparent,
                border: Border.all(
                  color: isFocused
                      ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.7)
                      : Colors.transparent,
                  width: 2,
                ),
              ),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  // Background track (dark)
                  Positioned(
                    top: (_touchHeight - _trackHeight) / 2,
                    left: _horizontalPadding,
                    width: trackWidth,
                    child: Container(
                      height: _trackHeight,
                      decoration: BoxDecoration(
                        color: Colors.white24,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  // Buffer fill (gray)
                  Positioned(
                    top: (_touchHeight - _trackHeight) / 2,
                    left: _horizontalPadding,
                    width: bufferWidth,
                    child: Container(
                      height: _trackHeight,
                      decoration: BoxDecoration(
                        color: Colors.white54,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  // Active progress fill (white)
                  Positioned(
                    top: (_touchHeight - (_dragging ? _activeTrackHeight : _trackHeight)) / 2,
                    left: _horizontalPadding,
                    width: activeWidth,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 100),
                      height: _dragging ? _activeTrackHeight : _trackHeight,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
                  // Chapter markers, above the track and below the thumb so
                  // they read against both the played and unplayed halves.
                  if (widget.chapters.length > 1)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(
                          painter: _ChapterTickPainter(
                            chapters: widget.chapters,
                            max: _clampedMax,
                            horizontalPadding: _horizontalPadding,
                            trackWidth: trackWidth,
                            centerY: _touchHeight / 2,
                          ),
                        ),
                      ),
                    ),
                  // Thumb circle (with glow when dragging)
                  Positioned(
                    top: (_touchHeight - currentThumbRadius * 2) / 2,
                    left: thumbX - currentThumbRadius,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 100),
                      width: currentThumbRadius * 2,
                      height: currentThumbRadius * 2,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.4),
                            blurRadius: 4,
                            spreadRadius: 1,
                          ),
                          if (_dragging)
                            BoxShadow(
                              color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.6),
                              blurRadius: 8,
                              spreadRadius: 3,
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

Widget _tvListTile({
  required Widget title,
  Widget? leading,
  Widget? subtitle,
  Widget? trailing,
  required VoidCallback onTap,
}) {
  return Focus(
    onKeyEvent: (node, event) {
      if (event is KeyDownEvent || event is KeyRepeatEvent) {
        final key = event.logicalKey;
        if (key == LogicalKeyboardKey.select ||
            key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter ||
            key == LogicalKeyboardKey.space ||
            key == LogicalKeyboardKey.gameButtonA) {
          onTap();
          return KeyEventResult.handled;
        }
      }
      return KeyEventResult.ignored;
    },
    child: Builder(
      builder: (context) {
        final focused = Focus.of(context).hasFocus;
        final primary = Theme.of(context).colorScheme.primary;
        return AnimatedScale(
          scale: focused ? 1.05 : 1.0,
          duration: const Duration(milliseconds: 150),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              color: focused
                  ? primary.withValues(alpha: 0.3)
                  : Colors.transparent,
              border: Border.all(
                color: focused ? primary : Colors.transparent,
                width: 3,
              ),
              boxShadow: focused
                  ? [
                      BoxShadow(
                        color: primary.withValues(alpha: 0.4),
                        blurRadius: 12,
                        spreadRadius: 2,
                      ),
                    ]
                  : null,
            ),
            child: ListTile(
              leading: leading,
              title: title,
              subtitle: subtitle,
              trailing: trailing,
              onTap: onTap,
            ),
          ),
        );
      },
    ),
  );
}

class _TvControlButton extends StatefulWidget {
  const _TvControlButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.focusNode,
    this.iconSize = 28,
    this.color,
    this.autofocus = false,
    this.onFocusChange,
    this.alwaysShowHighlight = false,
  });

  final Widget icon;
  final VoidCallback? onPressed;
  final FocusNode? focusNode;
  final double iconSize;
  final Color? color;
  final bool autofocus;
  final ValueChanged<bool>? onFocusChange;

  /// When true the button always renders its ring highlight (border + glow),
  /// even without keyboard/remote focus. Used for the center play/pause button
  /// on touch devices so the ring is visible without a D-pad.
  final bool alwaysShowHighlight;

  @override
  State<_TvControlButton> createState() => _TvControlButtonState();
}

class _TvControlButtonState extends State<_TvControlButton> {
  late final FocusNode _node = widget.focusNode ?? FocusNode();

  @override
  void dispose() {
    if (widget.focusNode == null) {
      _node.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;

    return Focus(
      focusNode: _node,
      autofocus: widget.autofocus,
      canRequestFocus: enabled,
      onFocusChange: (focused) {
        if (focused) {
          widget.onFocusChange?.call(focused);
        }
        if (mounted) setState(() {});
      },
      onKeyEvent: (node, event) {
        if (!enabled) return KeyEventResult.ignored;
        if (event is KeyDownEvent || event is KeyRepeatEvent) {
          final key = event.logicalKey;
          if (key == LogicalKeyboardKey.select ||
              key == LogicalKeyboardKey.enter ||
              key == LogicalKeyboardKey.numpadEnter ||
              key == LogicalKeyboardKey.space ||
              key == LogicalKeyboardKey.gameButtonA) {
            widget.onPressed?.call();
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      },
      child: Builder(
        builder: (context) {
          final focused = (_node.hasFocus || widget.alwaysShowHighlight) && enabled;
          final primary = Theme.of(context).colorScheme.primary;

          // No focus RING (user decision 2026-11-30, matching the usual TV
          // behaviour): just a scale-up + soft tint, so focus is
          // visible without drawing a border over the video.
          //
          // Use GestureDetector + Icon instead of IconButton: IconButton
          // creates its OWN internal FocusNode (via FocusableActionDetector),
          // so wrapping it in Focus() gives TWO competing focus nodes. D-pad
          // focus lands on the inner one, but the highlight reads
          // _node.hasFocus (the outer), so buttons look unfocused and
          // select/enter keys may not route to onKeyEvent. One focus node
          // total fixes D-pad traversal + activation on TV.
          return AnimatedScale(
            scale: focused ? 1.12 : 1.0,
            duration: const Duration(milliseconds: 150),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: focused
                    ? primary.withValues(alpha: 0.35)
                    : Colors.transparent,
              ),
              child: GestureDetector(
                onTap: enabled ? widget.onPressed : null,
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: IconTheme.merge(
                    data: IconThemeData(
                      size: widget.iconSize,
                      color: widget.color ?? Colors.white,
                    ),
                    child: widget.icon,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Top-right live network speed indicator - small down-arrow + the current
/// "5.2 MB/s" label, updated on every bandwidth event from the player.
/// Lives next to the ⓘ button in the player top bar; hidden entirely in
/// pip mode (the parent gates the widget out so the floating window shows
/// only the video). When the speed is still loading (the player hasn't


/// Draws one tick per chapter marker on the seekbar track.
///
/// Issue #40: chapters were already parsed and listed in the overflow sheet,
/// but nothing on the bar itself showed where they were, so the only way to
/// reach them was to open a menu and read the list.
class _ChapterTickPainter extends CustomPainter {
  _ChapterTickPainter({
    required this.chapters,
    required this.max,
    required this.horizontalPadding,
    required this.trackWidth,
    required this.centerY,
  });

  final List<ExoChapter> chapters;
  final double max;
  final double horizontalPadding;
  final double trackWidth;
  final double centerY;

  /// Tall enough to read against the 4px track, short enough not to look like
  /// a second thumb.
  static const double _halfHeight = 7;
  static const double _width = 2;

  @override
  void paint(Canvas canvas, Size size) {
    if (chapters.isEmpty || max <= 0 || trackWidth <= 0) return;
    // White would vanish into the white active fill, so each tick carries a
    // dark edge underneath: one mark has to work on both halves of the bar.
    final light = Paint()
      ..color = Colors.white.withValues(alpha: 0.9)
      ..strokeWidth = _width
      ..strokeCap = StrokeCap.round;
    final dark = Paint()
      ..color = Colors.black.withValues(alpha: 0.45)
      ..strokeWidth = _width + 2
      ..strokeCap = StrokeCap.round;

    for (final chapter in chapters) {
      final fraction = (chapter.startMs / max).clamp(0.0, 1.0);
      // Skip 0: a marker at the very start sits on the bar's left edge and
      // reads as a rendering glitch rather than a boundary.
      if (fraction <= 0.0) continue;
      final x = horizontalPadding + fraction * trackWidth;
      if (x >= horizontalPadding + trackWidth) continue;
      canvas.drawLine(
        Offset(x, centerY - _halfHeight),
        Offset(x, centerY + _halfHeight),
        dark,
      );
      canvas.drawLine(
        Offset(x, centerY - _halfHeight),
        Offset(x, centerY + _halfHeight),
        light,
      );
    }
  }

  @override
  bool shouldRepaint(_ChapterTickPainter old) =>
      old.max != max ||
      old.trackWidth != trackWidth ||
      !listEquals(old.chapters, chapters);
}

/// Picture panel for the Media3 (native) engine: brightness / contrast /
/// saturation via GL video effects (`ExoPlayer.setVideoEffects`), plus the
/// shared profiles section. Gamma is MPV-only (Media3 has no gamma effect).
/// When [available] is false (HDR/DV content or iOS) the sliders are replaced
/// by a note explaining why - the native HDR/DV passthrough is preserved.
class _Media3PictureControls extends StatelessWidget {
  const _Media3PictureControls({
    required this.available,
    required this.brightness,
    required this.contrast,
    required this.saturation,
    required this.onChanged,
    required this.onReset,
    required this.onClose,
    this.profiles,
  });

  final bool available;
  final double brightness;
  final double contrast;
  final double saturation;
  final void Function(String property, double value) onChanged;
  final Future<void> Function() onReset;
  final VoidCallback onClose;
  final Widget? profiles;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.76),
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 420,
          maxHeight: MediaQuery.sizeOf(context).height * 0.72,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Picture',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: onClose,
                    icon: const Icon(Icons.close),
                    color: Colors.white70,
                    tooltip: 'Close',
                  ),
                ],
              ),
              if (!available) ...[
                const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline, color: Colors.white54, size: 16),
                    SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Picture adjustments are available for SDR video only - '
                        'this content is HDR / Dolby Vision, and the native '
                        'passthrough to the panel is kept instead. Use the MPV '
                        'engine for tone-mapped SDR adjustments.',
                        style: TextStyle(color: Colors.white54, fontSize: 12),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
              ] else ...[
                _pictureSlider('brightness', 'Brightness', brightness),
                _pictureSlider('contrast', 'Contrast', contrast),
                _pictureSlider('saturation', 'Saturation', saturation),
                const SizedBox(height: 4),
              ],
              if (profiles != null) ...[
                const SizedBox(height: 8),
                profiles!,
              ],
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: available
                      ? () {
                          onReset();
                        }
                      : null,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('Reset'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pictureSlider(String property, String label, double value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: const TextStyle(color: Colors.white70, fontSize: 14),
              ),
            ),
            Text(
              value.round().toString(),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        Slider(
          value: value,
          min: mpvPictureAdjustmentMin,
          max: mpvPictureAdjustmentMax,
          divisions: 200,
          label: value.round().toString(),
          onChanged: (next) => onChanged(property, next),
        ),
      ],
    );
  }
}

/// Saved picture profiles (brightness/contrast/saturation/gamma), shared by
/// the MPV and Media3 panels. Tap a profile to apply it; the trash icon
/// deletes it; "Save current as…" stores the panel's current slider values.
class _PictureProfilesSection extends StatelessWidget {
  const _PictureProfilesSection({
    required this.onApply,
    required this.onSaveCurrent,
  });

  final Future<void> Function(PictureProfile profile) onApply;
  final Future<void> Function() onSaveCurrent;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: PictureProfileStore.instance,
      builder: (context, _) {
        final store = PictureProfileStore.instance;
        final profiles = store.profiles;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    AppLocalizations.of(context).playerProfiles,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: () {
                    unawaited(onSaveCurrent());
                  },
                  icon: const Icon(Icons.save_outlined, size: 16),
                  label: Text(AppLocalizations.of(context).playerSaveCurrentProfile),
                ),
              ],
            ),
            if (profiles.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2, bottom: 6),
                child: Text(
                  AppLocalizations.of(context).playerNoProfiles,
                  style: const TextStyle(color: Colors.white38, fontSize: 12),
                ),
              )
            else
              for (final p in profiles)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(
                    Icons.bookmark_outline,
                    color: Colors.white70,
                    size: 20,
                  ),
                  title: Text(
                    p.name,
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                  ),
                  subtitle: Text(
                    'B ${p.brightness.round()} · C ${p.contrast.round()} · '
                    'S ${p.saturation.round()}'
                    '${p.gamma != 0 ? ' · G ${p.gamma.round()}' : ''}',
                    style: const TextStyle(color: Colors.white54, fontSize: 11),
                  ),
                  trailing: IconButton(
                    tooltip: AppLocalizations.of(context).playerDeleteProfile,
                    icon: const Icon(Icons.delete_outline, size: 18),
                    color: Colors.white54,
                    onPressed: () {
                      unawaited(store.remove(p.name));
                    },
                  ),
                  onTap: () {
                    unawaited(onApply(p));
                  },
                ),
          ],
        );
      },
    );
  }
}
