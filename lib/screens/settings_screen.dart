import 'dart:io' show Platform;

import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/adult_content_store.dart';
import '../services/auto_play_store.dart';
import '../services/avdb_adapter.dart';
import '../services/r18dev_adapter.dart';
import '../services/badge_prefs.dart';
import '../services/cache_cleaner.dart';
import '../services/decoder_mode.dart';
import '../services/hw_sdr_tonemap_store.dart';
import '../services/default_engine_store.dart';
import '../services/download_manager.dart';
import '../services/entitlements.dart';
import '../services/iap_logger.dart';
import '../services/exo_player.dart';
import '../services/image_cache_service.dart';
import '../services/aniskip_store.dart';
import '../services/skip_pill_autohide_store.dart';
import '../services/introdb_client.dart';
import '../services/ios_upscale_store.dart';
import '../l10n/app_localizations.dart';
import '../services/language_service.dart';
import '../services/metadata_check_store.dart';
import '../services/metadata_provider_adapter.dart';
import '../services/opensubtitles_client.dart';
import '../services/spatial_audio_store.dart';
import '../services/audio_downmix_store.dart';
import '../services/audio_transcode_store.dart';
import '../services/subtitle_encodings.dart';
import '../services/subtitle_languages.dart';
import '../services/subtitle_prefs.dart';
import '../services/support_links.dart';
import '../services/mpv_downmix_store.dart';
import '../services/mpv_interpolation_store.dart';
import '../services/mpv_user_config.dart';
import '../services/file_browser.dart';
import '../services/app_icon_service.dart';
import '../widgets/ac3_volume_controls.dart';
import '../services/app_updater.dart';
import '../widgets/update_dialog.dart';
import '../widgets/crash_report_note.dart';
import '../services/tone_map_store.dart';
import '../config/simkl_keys.dart';
import '../services/simkl_client.dart';
import '../services/tmdb_client.dart';
import '../services/the_tvdb_client.dart';
import '../services/watched_store.dart';
import '../utils/tv_helper.dart';
import '../utils/mpv_interpolation.dart';
import '../utils/os_version.dart';
import '../widgets/tv_overscan.dart';
import '../services/accent_store.dart';
import '../services/layout_store.dart';
import '../services/hide_spoilers_store.dart';
import '../services/keep_screen_on_store.dart';
import '../services/mouse_pointer_store.dart';
import '../widgets/tv_mouse_pointer.dart';
import '../services/font_store.dart';
import '../widgets/tv_tile.dart';
import 'licenses_screen.dart';
import 'credential_dialogs.dart';
import 'paywall_sheet.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, this.onFocusBottomNav});

  /// Focuses one of the app shell's bottom tabs, by index.
  ///
  /// Used by the TV escape sentinels: DOWN past the end of the left rail goes
  /// to the Library tab, DOWN past the end of the right pane to the Settings
  /// tab - the tab below the pane the user was in, so UP brings them back.
  final void Function(int tabIndex)? onFocusBottomNav;

  /// The node focused immediately before the current one, recorded by the
  /// State's focus listener. Only the node is kept synchronously - the
  /// ancestor question below is answered lazily, because walking the tree
  /// during a focus notification is unsafe (elements deactivate mid-change).
  static FocusNode? _focusBeforeLast;

  /// Whether the node focused just before the current one was inside this
  /// screen - lets the escape sentinels tell "the user walked DOWN this
  /// column" from "the user came back UP from the app's bottom bar". The two
  /// need opposite destinations.
  static bool get cameFromInsideSettings {
    final ctx = _focusBeforeLast?.context;
    // A deactivated element (the pane rebuilt under focus) has no safe
    // ancestors to walk - read it as "outside".
    if (ctx == null || !ctx.mounted) return false;
    return ctx.findAncestorWidgetOfExactType<SettingsScreen>() != null;
  }

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

/// A category in the TV Settings rail.
class _SettingsDestination {
  _SettingsDestination({
    required this.label,
    required this.icon,
    required this.rows,
  });

  final String label;
  final IconData icon;

  /// The section's rows - the same builder the accordion passes to
  /// `ExpansionTile(children:)`.
  final List<Widget> Function() rows;
}

/// One option in a chooser dialog.
class _OptionSpec<T> {
  const _OptionSpec(this.value, this.label, [this.subtitle, this.dense = false]);

  final T value;
  final String label;
  final String? subtitle;
  final bool dense;
}

/// Radio-style option list that works with a D-pad: options select on
/// ACTIVATION (tap / OK key), never on focus move.
///
/// A `RadioGroup` selects as the arrow keys move focus (its documented
/// keyboard behavior), so on a TV every arrow press picked an option and the
/// dialog closed the moment the user browsed past their current choice.
/// On TV the rows are therefore [TvTile]s; on touch the original radio group
/// stays, where a tap IS the selection.
class _OptionChooser<T> extends StatelessWidget {
  const _OptionChooser({
    required this.groupValue,
    required this.options,
    required this.onChanged,
    this.scroll = true,
  });

  final T groupValue;
  final List<_OptionSpec<T>> options;
  final ValueChanged<T> onChanged;

  /// Wrap the list in its own scroll view. Off when the caller already
  /// scrolls (the interpolation sheet nests two choosers in one scroll view,
  /// and a nested scrollable has unbounded height inside it).
  final bool scroll;

  @override
  Widget build(BuildContext context) {
    late final Widget rows;
    if (!isTvMode(context)) {
      rows = RadioGroup<T>(
        groupValue: groupValue,
        onChanged: (v) {
          if (v != null) onChanged(v);
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final o in options)
              RadioListTile<T>(
                value: o.value,
                dense: o.dense,
                title: Text(o.label),
                subtitle: o.subtitle == null
                    ? null
                    : Text(o.subtitle!, style: const TextStyle(fontSize: 12)),
              ),
          ],
        ),
      );
    } else {
      rows = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final o in options)
            TvTile(
              leading: Icon(
                groupValue == o.value
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
              ),
              title: Text(o.label),
              subtitle: o.subtitle == null ? null : Text(o.subtitle!),
              dense: o.dense,
              selected: groupValue == o.value,
              onTap: () => onChanged(o.value),
            ),
        ],
      );
    }
    if (!scroll) return rows;
    return SingleChildScrollView(child: rows);
  }
}

/// The green subscription-state pill shown on the Premium section's row.
///
/// This exact pill used to sit on the Premium RAIL row as well, which repeated
/// the state in two places at once (user request 2026-12-12: "remove it as on
/// right side it already has, just make active badge which is on right side
/// inside a pill"). It now renders only here - "Trial" during the 7-day trial,
/// "Active" for a paying subscriber - and nowhere on the rail.
Widget _premiumStatePill(String label) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: Colors.greenAccent.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Text(
      label,
      style: const TextStyle(
        color: Colors.greenAccent,
        fontSize: 11,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

/// A zero-height focusable at the end of a TV settings pane.
///
/// DOWN past the last row lands here, and focus is handed to the app's bottom
/// navigation - specifically [tabIndex], the tab below THIS pane - so the
/// D-pad never wraps back to the other pane half-way up the screen, and UP
/// from the bottom bar returns the user where they came from.
class _SettingsExitSentinel extends StatelessWidget {
  const _SettingsExitSentinel({
    required this.onArriveFromInside,
    required this.onArriveFromOutside,
  });

  /// The user walked DOWN this column and wants to leave the screen.
  final VoidCallback onArriveFromInside;

  /// The user came back UP from the app's bottom bar and wants in.
  final VoidCallback onArriveFromOutside;

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: true,
      onFocusChange: (hasFocus) {
        if (!hasFocus) return;
        // Decide after the frame settles: the tree can be unstable while a
        // focus notification is being dispatched, and the decision walks it.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!context.mounted) return;
          if (SettingsScreen.cameFromInsideSettings) {
            onArriveFromInside();
          } else {
            onArriveFromOutside();
          }
        });
      },
      child: const SizedBox(height: 1),
    );
  }
}

class _SettingsScreenState extends State<SettingsScreen> {
  int _diskBytes = 0;
  int _imageCacheBytes = 0;
  /// The TV rail's selected destination label. State-only: the shell's
  /// IndexedStack keeps the screen alive across tab switches, which is the
  /// only lifetime this needs (it is not persisted across sessions).
  String _selectedCategoryLabel = 'General';

  /// Focus targets for the TV two-pane layout. Focus is requested explicitly
  /// rather than with `autofocus`: a ListView's own internal Focus node
  /// attaches BEFORE its children's, so an autofocus row always loses the
  /// race to the scrollable it sits in.
  final GlobalKey _selectedDestinationKey = GlobalKey();

  /// The last rail entry and the last right-pane row - where focus returns
  /// when the user comes back UP from the app's bottom navigation bar.
  final GlobalKey _railLastRowKey = GlobalKey();
  final GlobalKey _paneLastRowKey = GlobalKey();

  /// The right pane's rows, focused (at its first focusable row) once a
  /// destination is selected.
  final GlobalKey _paneRowsKey = GlobalKey();

  /// Arms the one-time "selected category holds focus" request.
  bool _railFocusArmed = false;

  /// The node focused immediately before the current one (for
  /// [_trackFocus]).
  FocusNode? _lastFocusNode;
  bool _otherVideos = false;
  bool _cleared = false;
  bool _passthrough = false;
  bool _swipeGestures = true;
  bool _mousePointer = false;
  bool _mpvNormalizeDownmix = false;
  bool _pipEnabled = true;

  bool _keepScreenOn = true;
  bool _iosUpscale = false;
  bool _iosUpscaleSupported = false;
  SkipMode _skipMode = SkipMode.prompt;
  bool _skipPillAutoHide = true;
  bool _autoPlayNext = false;
  bool _hwSdrToneMap = false;
  DecoderMode _decoderMode = DecoderMode.auto;
  DefaultEngine _defaultEngine = DefaultEngine.ask;
  ToneMapMode _toneMapMode = ToneMapMode.sdr;
  int _mpvInterpolationFps = 0;
  MpvInterpolationFilter _mpvInterpolationFilter =
      MpvInterpolationFilter.oversample;
  bool _volumeBoostEnabled = false;
  bool _nightMode = false;
  bool _spatialAudio = false;
  bool _audioDownmix = false;
  bool _audioTranscodeAc3 = false;
  bool _audioTranscodeAllFormats = false;
  Ac3VolumeConfig _ac3Volume = Ac3VolumeConfig.defaults;
  bool _simklConnected = false;
  DateTime? _simklLastSync;
  String? _osUsername;
  int? _osRemaining;
  bool _osLoggedIn = false;
  String _readingLang = 'system';
  String _downloadLang = 'eng';
  int _subEncoding = 0;
  bool _autoFetchSubs = false;
  bool _autoExpandFolders = true;
  bool _autoCheckUpdates = true;
  int _scanDepth = 5;
  bool _badgeEnabled = true;
  bool _badgeHdr = true;
  bool _badgeAudio = true;
  bool _badgeResolution = false;
  bool _badgeVideoCodec = false;
  bool _badgeSpatialAudio = true;
  bool _badgeServerTranscode = true;
  bool _badgeDecoder = false;
  String _tmdbKey = '';
  String _introDbKey = '';
  String _theTvdbKey = '';
  String _theTvdbPin = '';
  bool _theTvdbFallback = true;
  MetadataProviderChoice _metadataProvider = MetadataProviderChoice.tmdb;
  bool _metadataCheck = true;
  String? _theTvdbStorageError;
  bool _includeAdult = false;
  bool _avdbEnabled = false;
  bool _r18devEnabled = false;

  /// Adapters registered by an external metadata provider (issue #46 part 2,
  /// e.g. AVDb). Empty until one ships, in which case the "External" segment
  /// is hidden rather than offering a choice that resolves nothing.
  List<MetadataProviderAdapter> get _externalAdapters =>
      MetadataProviderRegistry.instance.adapters;

  bool get _externalSelected =>
      _metadataProvider == MetadataProviderChoice.external;

  @override
  void initState() {
    super.initState();
    // Track where focus moves so the escape sentinels can tell "the user
    // walked DOWN this column" from "the user came back UP from the app's
    // bottom bar" - the two need opposite destinations.
    FocusManager.instance.addListener(_trackFocus);
    unawaited(HideSpoilersStore.instance.load());
    _refreshDiskSize();
    _loadPassthrough();
    _loadSwipeGestures();
    _loadMousePointer();
    _loadPipEnabled();
    _loadKeepScreenOn();
    _loadAutoPlayNext();
    _loadHwSdrToneMap();
    _loadDecoderMode();
    _loadDefaultEngine();
    unawaited(_loadOtherVideos());
    _loadToneMapMode();
    _loadMpvInterpolation();
    _loadMpvDownmix();
    _loadMpvUserConfig();
    _loadAudioFilters();
    _loadSimkl();
    _loadOpensubtitles();
    _loadSubtitlePrefs();
    _loadBadgePrefs();
    _loadTmdbKey();
    _loadIntroDbKey();
    _loadTheTvdb();
    _loadAutoExpandFolders();
    _loadAutoCheckUpdates();
    _loadIosUpscaleSupport();
    _loadMetadataCheck();
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_trackFocus);
    super.dispose();
  }

  /// Remembers the node focused just before the current one - the sentinels
  /// read it to decide where focus should go.
  void _trackFocus() {
    final now = FocusManager.instance.primaryFocus;
    if (now == _lastFocusNode) return;
    SettingsScreen._focusBeforeLast = _lastFocusNode;
    _lastFocusNode = now;
  }

  Future<void> _loadMetadataCheck() async {
    final v = await MetadataCheckStore.load();
    if (mounted) setState(() => _metadataCheck = v);
  }

  Future<void> _loadOtherVideos() async {
    final prefs = await SharedPreferences.getInstance();
    final v = prefs.getBool('dreamplayer.otherVideos') ?? false;
    if (!mounted) return;
    setState(() => _otherVideos = v);
  }

  Future<void> _loadSimkl() async {
    final client = SimklClient();
    if (!client.isConfigured) return;
    try {
      final connected = await client.isAuthenticated();
      final lastSync = await client.lastSyncAt();
      if (mounted) {
        setState(() {
          _simklConnected = connected;
          _simklLastSync = lastSync;
        });
      }
    } catch (_) {}
  }

    Future<void> _loadOpensubtitles() async {
    final c = OpensubtitlesClient.instance;
    if (!c.hasApiKey) return;
    try {
      await c.fetchUserInfo().then((info) {
        final data = info['data'] as Map<String, dynamic>?;
        final remaining = data?['remaining_downloads'] as int?;
        if (mounted) setState(() { _osLoggedIn = true; _osUsername = c.username; _osRemaining = remaining; });
      }).catchError((_) {
        if (mounted) setState(() { _osLoggedIn = false; _osUsername = null; });
      });
      if (!c.isLoggedIn && mounted) {
        setState(() { _osLoggedIn = false; _osUsername = c.username; });
      }
    } catch (_) {
      if (mounted) setState(() { _osLoggedIn = c.isLoggedIn; _osUsername = c.username; });
    }
  }

  Future<void> _loadSubtitlePrefs() async {
    try {
      final reading = await SubtitlePrefs.loadReadingLanguage();
      final download = await SubtitlePrefs.loadDownloadLanguage();
      final enc = await SubtitlePrefs.loadEncoding();
      final auto = await SubtitlePrefs.loadAutoFetch();
      if (mounted) setState(() { _readingLang = reading; _downloadLang = download; _subEncoding = enc; _autoFetchSubs = auto; });
    } catch (_) {}
  }

  Future<void> _loadAutoExpandFolders() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (mounted) {
        setState(() {
          _autoExpandFolders = prefs.getBool('dreamplayer.autoExpandFolders') ?? true;
          _scanDepth = prefs.getInt('dreamplayer.scanDepth') ?? 5;
          _iosUpscale = prefs.getBool(IosUpscaleStore.prefsKey) ?? false;
        });
        final skipMode = await AniskipStore.loadMode();
        final skipAutoHide = await SkipPillAutoHideStore.load();
        if (mounted) {
          setState(() {
            _skipMode = skipMode;
            _skipPillAutoHide = skipAutoHide;
          });
        }
      }
    } catch (_) {}
  }

  Future<void> _loadAutoCheckUpdates() async {
    final enabled = await AppUpdater.autoCheckEnabled();
    if (mounted) setState(() => _autoCheckUpdates = enabled);
  }

  /// The MetalFX upscale stage needs iOS 26+; the toggle is only offered there.
  Future<void> _loadIosUpscaleSupport() async {
    final supported = await isIos26OrLater();
    // The engine reads the pref straight from UserDefaults, so a lapsed
    // entitlement has to be corrected here too - the switch must show the
    // truth and the correction must be persisted before the next open.
    final effective = await IosUpscaleStore().effectiveEnabled();
    if (mounted) {
      setState(() {
        _iosUpscaleSupported = supported;
        _iosUpscale = effective;
      });
    }
  }

  static String _skipModeLabel(SkipMode m) => switch (m) {
        SkipMode.off => 'Off',
        SkipMode.prompt => 'Show a skip button',
        SkipMode.auto => 'Auto-skip',
      };

  static String _skipModeDesc(SkipMode m) => switch (m) {
        SkipMode.off => 'Never look up or offer skip segments',
        SkipMode.prompt =>
          'A "Skip intro / recap / credits" button appears near the segment '
              '(embedded chapters or AniSkip, cached locally)',
        SkipMode.auto => 'Jumps past intro, recap and credits by itself',
      };

  Future<void> _previewUpdateDialog() async {
    final installed = await _loadVersion();
    if (!mounted) return;
    await showAppUpdateDialog(
      context,
      AvailableUpdate(
        version: '0.5.5',
        installedVersion: installed.split('+').first,
        notes: 'Added\n'
            '\u2022 Library search from Home, with accent-insensitive '
            'matching\n'
            '\u2022 Player keyboard shortcuts for hardware keyboards\n'
            '\u2022 AirPlay route picker on iOS\n'
            '\n'
            'Fixed\n'
            '\u2022 Downloaded Google Fonts now reach the video on iPad\n'
            '\u2022 Chapter marks no longer disappear on in-app SMB',
        assetUrl: 'https://github.com/mangeshghodke/DreamPlayer/releases/'
            'download/v0.5.5/DreamPlayer-0.5.5-arm64-v8a.apk',
        releaseTag: 'v0.5.5',
      ),
    );
  }

  Future<void> _checkForUpdates() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final update = await AppUpdater.check();
      if (!mounted) return;
      if (update == null) {
        messenger.showSnackBar(
          const SnackBar(content: Text('DreamPlayer is up to date.')),
        );
        return;
      }
      await showAppUpdateDialog(context, update);
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not check for updates. Try again later.')),
      );
    }
  }

  Future<void> _loadBadgePrefs() async {
    try {
      final f = await BadgePrefs.load();
      if (mounted) {
        setState(() {
          _badgeEnabled = f.enabled;
          _badgeHdr = f.hdr;
          _badgeAudio = f.audio;
          _badgeResolution = f.resolution;
          _badgeVideoCodec = f.videoCodec;
          _badgeSpatialAudio = f.spatialAudio;
          _badgeServerTranscode = f.serverTranscode;
          _badgeDecoder = f.decoder;
        });
      }
    } catch (_) {}
  }

  Future<void> _loadDefaultEngine() async {
    try {
      final engine = await DefaultEngineStore.load();
      if (mounted) setState(() => _defaultEngine = engine);
    } catch (_) {}
  }

  Future<void> _loadMpvDownmix() async {
    try {
      final value = await MpvDownmixStore.load();
      if (mounted) setState(() => _mpvNormalizeDownmix = value);
    } catch (_) {}
  }

  String? _mpvUserConfigName;

  Future<void> _loadMpvUserConfig() async {
    try {
      final cfg = await MpvUserConfigStore.load();
      if (mounted) setState(() => _mpvUserConfigName = cfg.name);
    } catch (_) {}
  }

  Future<void> _editMpvUserConfig(BuildContext context) async {
    final l = AppLocalizations.of(context);
    if (_mpvUserConfigName != null) {
      final action = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(l.settingsMpvUserConfig),
          content: Text('${_mpvUserConfigName!}\n\n${l.settingsMpvUserConfigHint}'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'change'),
              child: Text(l.settingsMpvUserConfigChange),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'clear'),
              child: Text(l.commonClear),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(l.commonCancel),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (action == 'clear') {
        await MpvUserConfigStore.clear();
        setState(() => _mpvUserConfigName = null);
        return;
      }
      if (action != 'change') return;
    }
    try {
      final picked = await FileBrowserService.instance.pickMpvConfig();
      if (picked == null || !mounted) return;
      await MpvUserConfigStore.save(uri: picked.uri, name: picked.name);
      setState(() => _mpvUserConfigName = picked.name);
    } on PlatformException {
      // picker unavailable on this device
    } on MissingPluginException {
      // non-Android platform: no channel implementation (row is Android-only)
    }
  }

  Future<void> _loadToneMapMode() async {
    try {
      final mode = await ToneMapStore.load();
      if (mounted) setState(() => _toneMapMode = mode);
    } catch (_) {}
  }

  Future<void> _loadMpvInterpolation() async {
    try {
      final cfg = await MpvInterpolationStore.load();
      if (!mounted) return;
      setState(() {
        _mpvInterpolationFps = cfg.targetFps;
        _mpvInterpolationFilter = cfg.filter;
      });
    } catch (_) {}
  }

  String _interpolationQualityLabel(BuildContext context) {
    final l = AppLocalizations.of(context);
    return switch (_mpvInterpolationFilter) {
      MpvInterpolationFilter.oversample =>
        l.settingsMpvInterpolationQualitySharp,
      MpvInterpolationFilter.linear =>
        l.settingsMpvInterpolationQualityBalanced,
      MpvInterpolationFilter.bicubic =>
        l.settingsMpvInterpolationQualitySmooth,
    };
  }

  Future<void> _pickMpvInterpolation(BuildContext context) async {
    var fps = _mpvInterpolationFps;
    var filter = _mpvInterpolationFilter;
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        final l = AppLocalizations.of(ctx);
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            Future<void> save() async {
              await MpvInterpolationStore.save(
                MpvInterpolationConfig(targetFps: fps, filter: filter),
              );
              if (!mounted) return;
              setState(() {
                _mpvInterpolationFps = fps;
                _mpvInterpolationFilter = filter;
              });
            }

            return AlertDialog(
              title: Text(l.settingsMpvInterpolation),
              content: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      l.settingsMpvInterpolationTarget,
                      style: Theme.of(ctx).textTheme.labelLarge,
                    ),
                    _OptionChooser<int>(
                      groupValue: fps,
                      scroll: false,
                      options: [
                        for (final choice
                            in MpvInterpolationStore.targetFpsChoices)
                          _OptionSpec<int>(
                            choice,
                            choice <= 0
                                ? l.settingsMpvInterpolationOff
                                : l.settingsMpvInterpolationFps(choice),
                            null,
                            true,
                          ),
                      ],
                      onChanged: (v) async {
                        fps = v;
                        await save();
                        setDialogState(() {});
                      },
                    ),
                    const Divider(height: 16),
                    Text(
                      l.settingsMpvInterpolationQuality,
                      style: Theme.of(ctx).textTheme.labelLarge,
                    ),
                    _OptionChooser<MpvInterpolationFilter>(
                      groupValue: filter,
                      scroll: false,
                      options: [
                        for (final choice in MpvInterpolationFilter.values)
                          _OptionSpec<MpvInterpolationFilter>(
                            choice,
                            switch (choice) {
                              MpvInterpolationFilter.oversample =>
                                l.settingsMpvInterpolationQualitySharp,
                              MpvInterpolationFilter.linear =>
                                l.settingsMpvInterpolationQualityBalanced,
                              MpvInterpolationFilter.bicubic =>
                                l.settingsMpvInterpolationQualitySmooth,
                            },
                            null,
                            true,
                          ),
                      ],
                      onChanged: (v) async {
                        filter = v;
                        await save();
                        setDialogState(() {});
                      },
                    ),
                    const SizedBox(height: 8),
                    Text(
                      l.settingsMpvInterpolationNote,
                      style: Theme.of(ctx)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: Theme.of(ctx).hintColor),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(AppLocalizations.of(ctx).commonClose),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _pickLanguage({required bool isReading}) async {
    final current = isReading ? _readingLang : _downloadLang;
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isReading ? 'Subtitle reading language' : 'Download language'),
        content: SizedBox(
          width: double.maxFinite,
          height: 360,
          child: _OptionChooser<String>(
            groupValue: current,
            options: [
              for (final l in subtitleLanguages)
                _OptionSpec<String>(l.iso639_2, l.displayName),
            ],
            onChanged: (v) => Navigator.pop(ctx, v),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(AppLocalizations.of(context).commonCancel))],
      ),
    );
    if (picked != null) {
      if (isReading) {
        await SubtitlePrefs.saveReadingLanguage(picked);
        if (mounted) setState(() => _readingLang = picked);
      } else {
        await SubtitlePrefs.saveDownloadLanguage(picked);
        if (mounted) setState(() => _downloadLang = picked);
      }
    }
  }

  Future<void> _pickEncoding() async {
    final picked = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(AppLocalizations.of(context).settingsSubtitleEncoding),
        content: SizedBox(
          width: double.maxFinite,
          height: 360,
          child: _OptionChooser<int>(
            groupValue: _subEncoding,
            options: [
              for (final e in subtitleEncodings)
                _OptionSpec<int>(e.codepage, e.displayName),
            ],
            onChanged: (v) => Navigator.pop(ctx, v),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text('Cancel'))],
      ),
    );
    if (picked != null) {
      await SubtitlePrefs.saveEncoding(picked);
      if (mounted) setState(() => _subEncoding = picked);
    }
  }

  String _languageLabel(Locale? locale) {
    if (locale == null) return 'System default';
    final names = {'en': 'English', 'es': 'Spanish', 'zh': 'Chinese (Simplified)', 'ru': 'Russian', 'fr': 'French'};
    return names[locale.languageCode] ?? locale.languageCode;
  }

  Future<void> _pickAppLanguage(BuildContext context) async {
    final current = LanguageService.instance.locale;
    final picked = await showDialog<Locale?>(
      context: context,
      builder: (ctx) {
        Locale? selected = current;
        return StatefulBuilder(
          builder: (ctx, setState) => AlertDialog(
            title: Text(AppLocalizations.of(context).settingsLanguage),
            content: SizedBox(
              width: double.maxFinite,
              child: ListView(
                shrinkWrap: true,
                children: [
                  ListTile(
                    title: Text(AppLocalizations.of(context).settingsSystemDefault),
                    trailing: selected == null
                        ? Icon(Icons.check, color: Theme.of(ctx).colorScheme.primary)
                        : null,
                    onTap: () => Navigator.pop(ctx, null),
                  ),
                  for (final loc in AppLocalizations.supportedLocales)
                    ListTile(
                      title: Text(_languageLabel(loc)),
                      trailing: selected == loc
                          ? Icon(Icons.check, color: Theme.of(ctx).colorScheme.primary)
                          : null,
                      onTap: () => Navigator.pop(ctx, loc),
                    ),
                ],
              ),
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(AppLocalizations.of(context).commonCancel))],
          ),
        );
      },
    );
    if (picked != null || (picked == null && current != null)) {
      await LanguageService.instance.setLanguage(picked);
    }
  }

  Future<void> _loginOpensubtitles() async {
    final ok = await showOpensubtitlesSignInDialog(context);
    if (ok == true) await _loadOpensubtitles();
  }

  Future<void> _logoutOpensubtitles() async {
    await OpensubtitlesClient.instance.logout();
    if (mounted) setState(() { _osLoggedIn = false; _osUsername = null; _osRemaining = null; });
  }

  /// Returns true if a gated Settings feature is allowed, or shows the paywall.
  /// Mirrors `PlayerScreen._gate` - Android is always advanced, so this is a
  /// guaranteed no-op there (iOS-only monetization).
  Future<bool> _settingsGate() => settingsGate(context);

  /// Spatial audio is a paid feature: a free user who turns it on gets the
  /// paywall instead of the feature. An entitled user (paying or in-trial)
  /// gets it straight away.
  Future<bool> _spatialAudioGate() async {
    final ent = Entitlements.instance;
    // Wait for the first entitlement read - a paying user must never be shown
    // the paywall because the StoreKit query had not answered yet.
    await ent.awaitReady();
    if (spatialAudioMayBeEnabled(
      advanced: ent.isEntitled,
      paywallActive: ent.effectivePaywallEnabled,
    )) {
      return true;
    }
    if (!mounted) return false;
    return await showPaywall(context);
  }

  Future<void> _loadTmdbKey() async {
    // Read only the user's SAVED key from prefs - NOT effectiveApiKey(),
    // which falls through to the compile-time TMDB_API_KEY define (injected
    // by --dart-define-from-file=.env). If we used effectiveApiKey here, the
    // build-time default would always show "Set (…)" and the Remove button
    // would appear to do nothing even though it clears prefs correctly.
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(TmdApi.prefsKey) ?? '';
    if (mounted) setState(() => _tmdbKey = saved);
  }

  Future<void> _editTmdbKey() async {
    final ok = await showTmdbApiKeyDialog(context, _tmdbKey);
    if (ok == true) await _loadTmdbKey();
  }

  Future<void> _loadIntroDbKey() async {
    final saved = await IntroDbKeyStore.load();
    if (mounted) setState(() => _introDbKey = saved);
  }

  Future<void> _editIntroDbKey() async {
    final ok = await showIntroDbApiKeyDialog(context, _introDbKey);
    if (ok == true) await _loadIntroDbKey();
  }

  Future<void> _loadTheTvdb() async {
    try {
      final store = TheTvdbClient.defaultCredentialStore;
      await store.load();
      final fallback = await TheTvdbClient.isFallbackEnabled();
      _metadataProvider = await TheTvdbClient.providerChoice();
      final includeAdult = await AdultContentStore().load();
      final avdbEnabled = await AvdbAdapter.instance.isEnabled();
      final r18devEnabled = await R18DevAdapter.instance.isEnabled();
      if (!mounted) return;
      setState(() {
        _theTvdbKey = store.apiKey ?? '';
        _theTvdbPin = store.pin ?? '';
        _theTvdbFallback = fallback;
        _theTvdbStorageError = null;
        _includeAdult = includeAdult;
        _avdbEnabled = avdbEnabled;
        _r18devEnabled = r18devEnabled;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _theTvdbKey = '';
        _theTvdbPin = '';
        _theTvdbFallback = false;
        _theTvdbStorageError = 'Secure storage unavailable';
      });
    }
  }

  Future<void> _editTheTvdbCredentials() async {
    final keyController = TextEditingController(text: _theTvdbKey);
    final pinController = TextEditingController(text: _theTvdbPin);
    var testing = false;
    String? testError;
    final changed = await showDialog<bool>(
      context: context,
      // `dialogContext` is the dialog's own context. It must be used for
      // anything looked up from inside the dialog - calling
      // `AppLocalizations.of(context)` with the SCREEN's context here builds a
      // widget in the dialog subtree that depends on an InheritedElement
      // outside it, which trips `assert(_dependents.isEmpty)` in
      // `InheritedElement.debugDeactivated` when the dialog is dismissed
      // (red screen on saving a TheTVDB key).
      builder: (dialogContext) => StatefulBuilder(
        builder: (ctx, setDialog) => AlertDialog(
          title: const Text('TheTVDB'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Optional TheTVDB v4 API key. Add a subscriber PIN only when your key requires one.',
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: keyController,
                  decoration: const InputDecoration(labelText: 'API key'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: pinController,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Subscriber PIN (optional)'),
                ),
                if (testing) const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: LinearProgressIndicator(minHeight: 2),
                ),
                if (testError != null) Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    testError!,
                    style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: testing
                  ? null
                  : () async {
                      setDialog(() {
                        testing = true;
                        testError = null;
                      });
                      final client = TheTvdbClient();
                      try {
                        await client.login(
                          apiKey: keyController.text.trim(),
                          pin: pinController.text.trim(),
                          persist: false,
                        );
                        if (ctx.mounted) {
                          setDialog(() {
                            testing = false;
                            testError = null;
                          });
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            const SnackBar(content: Text('TheTVDB connection succeeded.')),
                          );
                        }
                      } catch (error) {
                        if (ctx.mounted) {
                          setDialog(() {
                            testing = false;
                            testError = error.toString();
                          });
                        }
                      } finally {
                        client.dispose();
                      }
                    },
              child: const Text('Test connection'),
            ),
            TextButton(
              onPressed: testing
                  ? null
                  : () async {
                      try {
                        await TheTvdbClient.defaultCredentialStore.save(
                          apiKey: keyController.text,
                          pin: pinController.text,
                        );
                        TmdService.instance.refreshTheTvdbCredentials();
                        if (ctx.mounted) Navigator.pop(ctx, true);
                      } catch (_) {
                        if (ctx.mounted) {
                          setDialog(() {
                            testError =
                                'Could not save TheTVDB credentials securely.';
                          });
                        }
                      }
                    },
              child: Text(AppLocalizations.of(dialogContext).commonSave),
            ),
          ],
        ),
      ),
    );
    // `showDialog`'s future completes when the route is POPPED - i.e. at the
    // START of the exit animation, not when it has finished. The dialog's
    // subtree (and its EditableText) therefore keeps rebuilding for a few more
    // frames. Disposing the controllers immediately made that rebuild hit
    // "A TextEditingController was used after being disposed", which corrupts
    // the element tree and makes the subsequent teardown assert
    // `_dependency.isEmpty` in InheritedElement.debugDeactivated - the red
    // screen this dialog used to show on saving a key.
    // Regression test: test/tvdb_dialog_save_test.dart
    await Future<void>.delayed(const Duration(milliseconds: 400));
    keyController.dispose();
    pinController.dispose();
    if (changed == true) await _loadTheTvdb();
  }

  /// Switching provider clears cached metadata, otherwise a title resolved
  /// earlier by the other provider keeps showing (and its own cache entry
  /// survives the change, so the choice would look like it did nothing).
  Future<void> _setMetadataProvider(MetadataProviderChoice choice) async {
    if (_metadataProvider == choice) return;
    await TheTvdbClient.setProviderChoice(choice);
    await TmdService.instance.clearAllResolved();
    if (!mounted) return;
    setState(() => _metadataProvider = choice);
  }

  Future<void> _setTheTvdbFallback(bool enabled) async {
    await TheTvdbClient.setFallbackEnabled(enabled);
    if (mounted) setState(() => _theTvdbFallback = enabled);
  }

  /// The provider choices actually offered, in display order.
  ///
  /// External appears only once an adapter has registered, so the list is not
  /// a hard-coded three.
  List<MetadataProviderChoice> get _providerChoices => [
        MetadataProviderChoice.tmdb,
        MetadataProviderChoice.theTvdb,
        if (_externalAdapters.isNotEmpty) MetadataProviderChoice.external,
      ];

  /// Space a chip needs beyond its label's own width: the label inset each
  /// side plus the border. Kept tight on purpose.
  ///
  /// Chip label for a provider.
  ///
  /// "TheTVDB" is the long one: it is what would not fit as a segment of a
  /// three-way SegmentedButton. It is kept as-is because the neighbouring tile
  /// above already spells out "TheTVDB metadata", and a control that says
  /// "TVDB" next to it just reads as a different provider.
  String _providerLabel(MetadataProviderChoice choice) => switch (choice) {
        MetadataProviderChoice.tmdb => 'TMDB',
        // "TheTVDB" fits as a chip; it did NOT fit as a segmented button
        // segment alongside an icon and two others.
        MetadataProviderChoice.theTvdb => 'TheTVDB',
        MetadataProviderChoice.external =>
          _externalAdapters.length == 1
              ? _externalAdapters.first.label
              : 'External',
      };

  /// One-line explanation of what the selected provider actually does.
  String _providerHelpText() => switch (_metadataProvider) {
        MetadataProviderChoice.tmdb =>
          'TMDB resolves everything. TheTVDB is used only as a fallback, if '
              'you enable it below.',
        MetadataProviderChoice.theTvdb =>
          'TheTVDB resolves everything. TMDB is not queried.',
        MetadataProviderChoice.external => _externalAdapters.isEmpty
            ? 'No external provider is available.'
            : '${_externalAdapters.map((a) => a.label).join(' and ')} '
                'resolve everything first. TMDB is queried only if they '
                'find nothing.',
      };

  /// Credential dialog for an external adapter (issue #46 part 2).
  ///
  /// Adapters that need no key of their own - or that ship without a Settings
  /// entry - simply get a tile that opens this and saves through the adapter's
  /// own store, so the seam does not hardcode one provider's credentials.
  Future<void> _editExternalAdapter(MetadataProviderAdapter adapter) async {
    final controller = TextEditingController(text: adapter.currentApiKey ?? '');
    final key = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('${adapter.label} API key'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              adapter.credentialsHelp,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'API key'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (key == null || !mounted) return;
    await adapter.saveApiKey(key);
    if (mounted) setState(() {});
  }

  /// AVDb on/off. Clearing the cache matters here too: a file that matched
  /// nothing while AVDb was off may resolve once it is on.
  Future<void> _setAvdbEnabled(bool value) async {
    await AvdbAdapter.instance.setEnabled(value);
    await TmdService.instance.clearAllResolved();
    if (!mounted) return;
    setState(() => _avdbEnabled = value);
  }

  /// r18.dev on/off (issue #52). Same cache-clearing rule as AVDb: a file that
  /// matched nothing while the provider was off may resolve once it is on.
  Future<void> _setR18devEnabled(bool value) async {
    await R18DevAdapter.instance.setEnabled(value);
    await TmdService.instance.clearAllResolved();
    if (!mounted) return;
    setState(() => _r18devEnabled = value);
  }

  /// Adult metadata (issue #46 part 1). Cached metadata is cleared because a
  /// title that previously resolved to nothing now has a match, and a title
  /// that matched a non-adult result may now match something else entirely.
  Future<void> _setIncludeAdult(bool value) async {
    await AdultContentStore().setIncludeAdult(value);
    await TmdService.instance.clearAllResolved();
    if (!mounted) return;
    setState(() => _includeAdult = value);
  }

  Future<void> _loadPassthrough() async {
    final enabled = await isAudioPassthroughEnabled();
    if (mounted) setState(() => _passthrough = enabled);
  }

  Future<void> _loadSwipeGestures() async {
    try {
      final enabled = await areSwipeGesturesEnabled();
      if (mounted) setState(() => _swipeGestures = enabled);
    } catch (_) {}
  }

  Future<void> _loadMousePointer() async {
    await MousePointerStore.instance.load();
    if (mounted) setState(() => _mousePointer = MousePointerStore.instance.enabled);
  }

  Future<void> _loadPipEnabled() async {
    try {
      final enabled = await isPipEnabled();
      if (mounted) setState(() => _pipEnabled = enabled);
    } catch (_) {}
  }

  Future<void> _loadKeepScreenOn() async {
    try {
      await KeepScreenOnStore.instance.load();
      if (mounted) setState(() => _keepScreenOn = KeepScreenOnStore.instance.enabled);
    } catch (_) {}
  }

  Future<void> _loadAutoPlayNext() async {
    try {
      final enabled = await isAutoPlayNextEnabled();
      if (mounted) setState(() => _autoPlayNext = enabled);
    } catch (_) {}
  }

  Future<void> _loadDecoderMode() async {
    try {
      final mode = await DecoderModeStore.load();
      if (mounted) setState(() => _decoderMode = mode);
    } catch (_) {}
  }

  /// Debug-only: present Apple's native offer-code redemption sheet so the
  /// redeem-code flow can be exercised even when already subscribed
  /// (TestFlight build). Shows a text field for entering a fake code, then
  /// calls [redeemOfferCode] and snackbar-logs the result.
  Future<void> _showDebugRedeemDialog() async {
    final codeController = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF1C1C1E),
        title: const Text('Debug: redeem code',
            style: TextStyle(color: Colors.white)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Enter any text as a code. Apple\u2019s native redemption sheet '
              'will open - observe whether it appears and whether entitlement '
              'changes afterwards.',
              style: TextStyle(color: Colors.white70, fontSize: 13),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: codeController,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Code',
                hintText: 'HOLIDAY2026',
                enabled: false, // Apple\u2019s sheet handles the real code entry
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel',
                style: TextStyle(color: Colors.white54)),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              _redeemDebugCode(codeController.text);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.greenAccent,
              foregroundColor: Colors.black87,
            ),
            child: const Text('Open redemption sheet'),
          ),
        ],
      ),
    );
    if (result != null) {
      // ignore: unawaited_futures
      unawaited(_redeemDebugCode(result));
    }
  }

  /// Opens Apple\u2019s redemption sheet and reports whether entitlement changed.
  Future<void> _redeemDebugCode(String code) async {
    IapLog.instance.log('REDEEM_DEBUG', 'user entered code: $code');
    final wasEntitled = Entitlements.instance.isEntitled;
    final becameEntitled = await Entitlements.instance.redeemOfferCode();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          becameEntitled
              ? 'Redemption sheet opened. Entitled: $becameEntitled '
                  '(was $wasEntitled)'
              : 'Redemption sheet did not grant entitlement.',
        ),
        backgroundColor: becameEntitled ? Colors.green : Colors.orange,
        duration: const Duration(seconds: 4),
      ),
    );
  }

  /// Hardware SDR tone-mapping (issue #55): the decoder is asked to output
  /// standard SDR so the system's display colour modes apply again.
  Future<void> _loadHwSdrToneMap() async {
    try {
      final enabled = await HwSdrToneMapStore.load();
      if (mounted) setState(() => _hwSdrToneMap = enabled);
    } catch (_) {}
  }

  Future<void> _loadAudioFilters() async {
    try {
      // The iOS DSP trio is paywall-gated - same correction
      // `SpatialAudioStore.effectiveEnabled` applies, so a lapsed
      // entitlement shows (and keeps) the truth instead of a stale ON.
      final night = effectiveDspSetting(await NightModeStore.load());
      // iOS has no volume boost (see the row below): the boost is engine DSP
      // there and every DSP change rebuilds the audio session - a video
      // reload. The stored value is ignored on iOS.
      final boostEnabled = defaultTargetPlatform == TargetPlatform.iOS
          ? false
          : effectiveDspSetting(await VolumeBoostToggleStore.load());
      final spatial = await SpatialAudioStore.effectiveEnabled();
      // Not paywall-gated (unlike the DSP trio above): see the row comment.
      final downmix = await AudioDownmixStore.load();
      final transcodeAc3 = await AudioTranscodeStore.load();
      final transcodeAll = await AudioTranscodeAllStore.load();
      final ac3Vol = await Ac3VolumeStore.load();
      if (mounted) {
        setState(() {
          _nightMode = night;
          _volumeBoostEnabled = boostEnabled;
          _spatialAudio = spatial;
          _audioDownmix = downmix;
          _audioTranscodeAc3 = transcodeAc3;
          _audioTranscodeAllFormats = transcodeAll;
          _ac3Volume = ac3Vol;
        });
      }
    } catch (_) {}
  }

  String _cacheSizeLabel() {
    final parts = <String>[];
    if (_imageCacheBytes > 0) parts.add('${CacheCleaner.formatBytes(_imageCacheBytes)} images');
    if (_diskBytes > 0) parts.add('${CacheCleaner.formatBytes(_diskBytes)} temp');
    final memBytes = CacheCleaner.memoryBytes();
    if (memBytes > 0) parts.add('${CacheCleaner.formatBytes(memBytes)} memory');
    return parts.isEmpty ? 'Empty' : parts.join(' · ');
  }

  Future<void> _refreshDiskSize() async {
    final size = await CacheCleaner.diskSizeBytes();
    final imgSize = await ImageCacheService.instance.diskSizeBytes();
    if (mounted) {
      setState(() {
        _diskBytes = size;
        _imageCacheBytes = imgSize;
      });
    }
  }

  Future<void> _clearCache() async {
    final totalBytes = _diskBytes + _imageCacheBytes + CacheCleaner.memoryBytes();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(AppLocalizations.of(context).settingsClearCacheConfirm),
        content: Text(
          'Removes ${CacheCleaner.formatBytes(totalBytes)} of cached images '
          'and temporary files. Posters and details may need to be reloaded '
          'from the network the next time you open them.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(AppLocalizations.of(context).commonCancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(AppLocalizations.of(context).commonClear),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await CacheCleaner.clearDisk();
    await ImageCacheService.instance.clear();
    CacheCleaner.clearMemoryImages();
    if (!mounted) return;
    setState(() => _cleared = true);
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(AppLocalizations.of(context).settingsCacheCleared)));
    await _refreshDiskSize();
  }

  Future<void> _pickDownloadDir() async {
    final current = await DownloadManager.instance.getDownloadDir();
    if (!mounted) return;
    final controller = TextEditingController(text: current);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(AppLocalizations.of(context).settingsDownloadFolder),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Enter the full path for downloaded files.',
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () {
                controller.text = '';
              },
              child: const Text('Reset to default'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(AppLocalizations.of(context).commonCancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(AppLocalizations.of(context).commonSave),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final path = controller.text.trim();
    await DownloadManager.instance.setDownloadDir(path);
    if (!mounted) return;
    setState(() {});
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(AppLocalizations.of(context).settingsDownloadFolder)),
    );
  }

  /// Which engine-specific settings are worth showing.
  ///
  /// "Auto" and "Ask every time" can both land on either engine, so every
  /// engine option stays visible in those modes. They only disappear once the
  /// user has actually pinned one engine in Player -> Default playback engine,
  /// at which point the other engine's knobs are dead settings.
  bool get _flexibleEngine => _defaultEngine.allowFallback;
  bool get _showMpvSettings => _flexibleEngine || _defaultEngine == DefaultEngine.mpv;
  bool get _showMedia3Settings => _flexibleEngine || _defaultEngine == DefaultEngine.media3;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Refresh cache size on every build so it stays live as images are cached.
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshDiskSize());

    final isTv = isTvMode(context) || isWideScreen(context);
    return SafeArea(
      child: TvOverscan(
        child: Theme(
          // Material 3 ExpansionTile paints a bright rule at the section
          // boundary when expanded, which read as a stray highlight. The
          // headers and spacing already delimit sections, so dividers are
          // off for the whole list; the ones we do want are explicit
          // Divider()s, which carry their own colour.
          data: Theme.of(context).copyWith(
            dividerColor: Colors.transparent,
          ),
          // Any WIDE window gets the two-pane layout (contributor report
          // 2026-12-09: the accordion made every setting an expand-then-scroll
          // hunt with a D-pad; user request 2026-12-11: tablets and iPads have
          // the width for it too). The gate is width, so a phone in landscape
          // gets it and an iPad's Split View half keeps the single-column
          // accordion - and rotating or resizing switches between them on its
          // own. Everything TV-specific inside the two-pane stays gated on
          // isTvMode, so a tablet gets a native rail and touch choosers.
          child: isTv ? _tvTwoPane() : ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            // Premium section - shown when paywall is effective (iOS builds
            // with PAYWALL_ENABLED, or Android debug with simulate-free-user).
            if (Entitlements.instance.effectivePaywallEnabled) ..._sectionPremium(),
            // Support (donations) is Android-only: it unlocks nothing (fine
            // under Guideline 3.1.1) but the Razorpay/GitHub-Sponsors links
            // are out of place on iOS, where the paid tier is the IAP paywall.
            if (defaultTargetPlatform != TargetPlatform.iOS) ..._sectionSupport(),
            // === General ===
            // Keys on every top-level child of this list: the paywall rows are
            // conditional on effectivePaywallEnabled, so without them its
            // insertion shifts the unkeyed ExpansionTile State objects by index
            // (toggling the debug free-user switch retracted General and
            // dropped Player open - user report 2026-12-11).
            ExpansionTile(
              key: const ValueKey('settings_section_general'),
              leading: const Icon(Icons.settings),
              title: Text('General'),
              childrenPadding: const EdgeInsets.only(bottom: 8),
              children: _sectionGeneral(),
            ),
            const _LayoutSection(key: ValueKey('settings_section_layout')),
            // === Player ===
            ExpansionTile(
              key: const ValueKey('settings_section_player'),
              leading: const Icon(Icons.play_circle_outline),
              title: Text(AppLocalizations.of(context).settingsPlayer),
              childrenPadding: const EdgeInsets.only(bottom: 8),
              children: _sectionPlayer(),
            ),
            // === Audio ===
            // Android has the engine-level audio DSP (downmix, boost, night
            // mode, HDMI passthrough); iOS has the spatial-audio opt-in.
            // Gate the ROW, never the section - a blanket platform gate on a
            // section silently takes every later row with it.
            if (defaultTargetPlatform == TargetPlatform.android ||
                defaultTargetPlatform == TargetPlatform.iOS)
              ExpansionTile(
                key: const ValueKey('settings_section_audio'),
                leading: const Icon(Icons.surround_sound),
                title: Text(AppLocalizations.of(context).settingsAudio),
                childrenPadding: const EdgeInsets.only(bottom: 8),
                children: _sectionAudio(),
              ),
            // === Subtitles ===
            ExpansionTile(
              key: const ValueKey('settings_section_subtitles'),
              leading: const Icon(Icons.subtitles),
              title: Text(AppLocalizations.of(context).settingsSubtitles),
              childrenPadding: const EdgeInsets.only(bottom: 8),
              children: _sectionSubtitles(),
            ),
            // === Metadata ===
            ExpansionTile(
              key: const ValueKey('settings_section_metadata'),
              leading: const Icon(Icons.movie),
              title: Text(AppLocalizations.of(context).settingsMetadata),
              childrenPadding: const EdgeInsets.only(bottom: 8),
              children: _sectionMetadata(),

            ),
            // === SIMKL ===
            if (simklClientId.isNotEmpty)
              ExpansionTile(
                key: const ValueKey('settings_section_simkl'),
                leading: const Icon(Icons.sync),
                title: const Text('SIMKL'),
                childrenPadding: const EdgeInsets.only(bottom: 8),
                children: _sectionSimkl(),
              ),
            // === About ===
            ExpansionTile(
              key: const ValueKey('settings_section_about'),
              leading: const Icon(Icons.info_outline),
              title: Text(AppLocalizations.of(context).settingsAbout),
              childrenPadding: const EdgeInsets.only(bottom: 8),
              children: _sectionAbout(),
            ),
            Divider(
              key: const ValueKey('settings_help_divider'),
              color: Theme.of(context).dividerColor,
            ),
            ..._sectionHelp(),
            Padding(
              key: const ValueKey('settings_footer'),
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              child: Column(
                children: [
                  Text(
                    'Made with ❤️ by Mangesh Ghodke',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'DreamPlayer',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.outline,
                    ),
                  ),
                ],
              ),
            ),
          ],
          ),
          ),
      ),
    );
  }

  /// One entry of the TV Settings rail: the section's icon and label plus the
  /// rows it renders in the right pane.
  ///
  /// The [rows] function is the SAME builder the accordion renders inside its
  /// `ExpansionTile(children:)`, so a section's rows exist exactly once in
  /// this file and the two layouts cannot drift.
  List<_SettingsDestination> _tvDestinations() {
    final list = <_SettingsDestination>[
      if (Entitlements.instance.effectivePaywallEnabled)
        _SettingsDestination(
          label: 'Premium',
          icon: Icons.workspace_premium,
          // Premium's rows now INCLUDE Restore Purchases (it moves inside
          // Premium on iOS, matching the iPad request), so the rail has just
          // one Premium destination and the state pill lives in the pane.
          rows: _sectionPremium,
        ),
      if (defaultTargetPlatform != TargetPlatform.iOS)
        _SettingsDestination(
          label: 'Support',
          icon: Icons.volunteer_activism,
          rows: _sectionSupport,
        ),
      _SettingsDestination(
        label: 'General',
        icon: Icons.settings,
        rows: _sectionGeneral,
      ),
      _SettingsDestination(
        label: 'Appearance',
        icon: Icons.palette_outlined,
        rows: _sectionAppearance,
      ),
      _SettingsDestination(
        label: 'Player',
        icon: Icons.play_circle_outline,
        rows: _sectionPlayer,
      ),
      _SettingsDestination(
        label: 'Audio',
        icon: Icons.surround_sound,
        rows: _sectionAudio,
      ),
      _SettingsDestination(
        label: 'Subtitles',
        icon: Icons.subtitles,
        rows: _sectionSubtitles,
      ),
      _SettingsDestination(
        label: 'Metadata',
        icon: Icons.movie,
        rows: _sectionMetadata,
      ),
      if (simklClientId.isNotEmpty)
        _SettingsDestination(
          label: 'SIMKL',
          icon: Icons.sync,
          rows: _sectionSimkl,
        ),
      _SettingsDestination(
        label: 'About',
        icon: Icons.info_outline,
        rows: _sectionAbout,
      ),
      _SettingsDestination(
        label: 'Help',
        icon: Icons.help_outline,
        rows: _sectionHelp,
      ),
    ];
    return list;
  }

  /// The TV two-pane Settings: a category rail on the left, the selected
  /// category's settings on the right. Every section body is shared with the
  /// accordion (see the [_SettingsDestination] builders), so the two layouts
  /// cannot drift.
  Widget _tvTwoPane() {
    final destinations = _tvDestinations();
    // Keep the selection valid when a conditional section disappears (SIMKL
    // only exists in some builds) - fall back to the first visible one.
    final selected = destinations.firstWhere(
      (d) => d.label == _selectedCategoryLabel,
      orElse: () => destinations.first,
    );

    // First build of the pane: put focus on the selected category so the
    // first D-pad press does something useful (the player does the same with
    // play/pause on reveal). One-shot: a re-arming loop would keep stealing
    // focus back to the rail on every rebuild, which fights
    // `_selectCategory`'s hand-off to the right pane.
    if (!_railFocusArmed) {
      _railFocusArmed = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _focusNodeUnder(_selectedDestinationKey)?.requestFocus();
      });
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 264,
          child: ListView(
            padding: const EdgeInsets.symmetric(vertical: 8),
            children: [
              for (final dest in destinations)
                TvTile(
                  leading: Icon(dest.icon),
                  title: Text(dest.label),
                  selected: dest.label == selected.label,
                  key: dest.label == selected.label
                      ? _selectedDestinationKey
                      : null,
                  trailing: null,
                  onTap: () => _selectCategory(dest.label),
                ),
              // End of the rail: DOWN here goes to the Library tab (the
              // bottom tab nearest this column); UP back from it returns to
              // the last rail entry.
              _SettingsExitSentinel(
                onArriveFromInside: () =>
                    widget.onFocusBottomNav?.call(0),
                onArriveFromOutside: () =>
                    _focusNodeUnder(_railLastRowKey)?.requestFocus(),
              ),
            ],
          ),
        ),
        VerticalDivider(
          width: 1,
          color: Theme.of(context).dividerColor,
        ),
        Expanded(
          // The key resets the scroll offset when the category changes, so a
          // long section never opens scrolled to where the last one ended.
          child: Focus(
            // LEFT inside the settings must land on the category the user is
            // reading, not on whichever rail row happens to sit at a similar
            // height - the default directional traversal only knows geometry.
            onKeyEvent: (node, event) {
              if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                return KeyEventResult.ignored;
              }
              if (event.logicalKey != LogicalKeyboardKey.arrowLeft) {
                return KeyEventResult.ignored;
              }
              _focusNodeUnder(_selectedDestinationKey)?.requestFocus();
              return KeyEventResult.handled;
            },
            child: KeyedSubtree(
            // The whole pane, so focus can be handed to its FIRST FOCUSABLE
            // row: several sections open with a plain header (Support,
            // Appearance), which is not focusable and would leave the request
            // to fall through to whichever row the traversal happens to pick.
            key: _paneRowsKey,
            child: ListView(
            key: ValueKey(selected.label),
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              // All rows but the last, then the last one keyed - the sentinel
              // returns focus here when the user comes back UP from the
              // bottom bar.
              if (selected.rows().isNotEmpty)
                ...selected.rows().take(selected.rows().length - 1),
              if (selected.rows().isNotEmpty)
                KeyedSubtree(
                  key: _paneLastRowKey,
                  child: selected.rows().last,
                ),
              // Attribution footer - About only (user report 2026-12-10: it
              // repeated at the bottom of every pane).
              if (selected.label == 'About') _settingsFooter(),
              // Sentinel at the very bottom: DOWN past the last row lands
              // here, and focus is handed out of the screen (to the Settings
              // tab) instead of wrapping back to the left rail.
              _SettingsExitSentinel(
                onArriveFromInside: () =>
                    widget.onFocusBottomNav?.call(1),
                onArriveFromOutside: () =>
                    _focusNodeUnder(_paneLastRowKey)?.requestFocus(),
              ),
            ],
          ),
          ),
        ),
        ),
      ],
    );
  }

  /// Appearance rows for the TV pane. `_LayoutSection` owns the rows (it is a
  /// separate StatelessWidget), so [bare] asks it for the rows without the
  /// accordion header instead of copying them here.
  List<Widget> _sectionAppearance() => [const _LayoutSection(bare: true)];

  /// The attribution footer. Rendered at the bottom of the accordion today and
  /// at the bottom of every TV right pane.
  Widget _settingsFooter() {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      child: Column(
        children: [
          Text(
            'Made with ❤️ by Mangesh Ghodke',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          SizedBox(height: 4),
          Text(
            'DreamPlayer',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.outline,
            ),
          ),
        ],
      ),
    );
  }

  /// A nested settings block rendered flat: a sub-header plus its rows, no
  /// chevron, no expand. Used on TV where "collapsed behind a chevron" is the
  /// expand-then-read hunt the two-pane layout exists to remove. The rows are
  /// the same list the accordion's ExpansionTile renders, so nothing is
  /// duplicated.
  Widget _flatSubSection(String title, List<Widget> rows) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 16, 4),
          child: Text(
            title,
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
        ),
        ...rows,
      ],
    );
  }

  /// Selects a rail destination and hands focus to the right pane, so the
  /// next D-pad press acts on the settings rather than staying on the rail.
  /// The first [FocusNode] inside the widget identified by [key], or null.
  ///
  /// Needed because [Focus.of] only walks ANCESTORS, and the rows we want to
  /// focus own their Focus node as a descendant (TvTile builds TvFocusWrap
  /// below itself). [Focus.focusNode] is null unless the caller supplied one
  /// - the node is owned by the widget's State - so [Focus.of] is resolved
  /// from a context strictly BELOW the Focus's `_FocusInheritedScope` (the
  /// scope's own element is not a valid dependent of itself).
  FocusNode? _focusNodeUnder(GlobalKey key) {
    final root = key.currentContext;
    if (root == null) return null;
    Element? focusElement;
    void find(Element element) {
      if (focusElement != null) return;
      if (element.widget is Focus) {
        focusElement = element;
        return;
      }
      element.visitChildren(find);
    }

    find(root as Element);
    final focus = focusElement;
    if (focus == null) return null;
    Element? inner;
    void findInner(Element element, int depth) {
      if (inner != null) return;
      if (depth >= 2) {
        inner = element;
        return;
      }
      element.visitChildren((c) => findInner(c, depth + 1));
    }

    findInner(focus, 0);
    if (inner == null) return null;
    try {
      return Focus.of(inner!);
    } on StateError {
      return null;
    }
  }

  /// Selects a rail destination and hands focus to the right pane's first row,
  /// so the next D-pad press acts on the settings rather than staying on the
  /// rail.
  void _selectCategory(String label) {
    setState(() => _selectedCategoryLabel = label);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final node = _focusNodeUnder(_paneRowsKey);
      if (node != null) {
        node.requestFocus();
      } else {
        FocusScope.of(context).nextFocus();
      }
    });
  }

  Future<String> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      return info.version;
    } on Exception {
      return 'unknown';
    }
  }

  String _formatWhen(DateTime t) {
    final now = DateTime.now();
    final diff = now.difference(t);
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inHours < 1) return '${diff.inMinutes}m ago';
    if (diff.inDays < 1) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }

  Future<void> _connectSimkl() async {
    final client = SimklClient();
    try {
      final code = await client.requestPinCode();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (context) => _SimklConnectDialog(client: client, code: code),
      );
      await _loadSimkl();
    } on SimklException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  Future<void> _syncSimkl() async {
    final client = SimklClient();
    final messenger = ScaffoldMessenger.of(context);
    try {
      final items = await _collectSimklItems();
      await client.markWatched(items);
      if (mounted) {
        setState(() => _simklLastSync = DateTime.now());
        messenger.showSnackBar(SnackBar(content: Text('Synced ${items.length} item(s) to SIMKL')));
      }
    } on SimklException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<List<SimklWatchItem>> _collectSimklItems() async {
    final keys = await WatchedStore.load();
    final items = <SimklWatchItem>[];
    for (final key in keys) {
      final meta = TmdService.instance.metaFor(key);
      if (meta == null) continue;
      final movie = meta.movie;
      if (movie.id == 0) continue;
      final parsed = ParsedFileName.parse(key);
      items.add(
        SimklWatchItem(
          tmdbId: movie.id,
          isTv: movie.kind == TmdKind.tv,
          season: parsed.isEpisode ? parsed.season : null,
          episode: parsed.isEpisode ? parsed.episode : null,
        ),
      );
    }
    return items;
  }

  List<Widget> _sectionGeneral() =>
    [
                ListenableBuilder(
                  listenable: LanguageService.instance,
                  builder: (context, _) => TvTile(
                    leading: const Icon(Icons.language),
                    title: Text(AppLocalizations.of(context).settingsLanguage),
                    subtitle: Text(_languageLabel(LanguageService.instance.locale)),
                    onTap: () => _pickAppLanguage(context),
                  ),
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.unfold_more),
                  title: const Text('Auto-expand folders'),
                  subtitle: const Text('Each subfolder gets its own card'),
                  value: _autoExpandFolders,
                  onChanged: (v) async {
                    final prefs = await SharedPreferences.getInstance();
                    await prefs.setBool('dreamplayer.autoExpandFolders', v);
                    if (mounted) setState(() => _autoExpandFolders = v);
                  },
                ),
                if (Platform.isAndroid)
                  SwitchListTile(
                    secondary: const Icon(Icons.video_library_outlined),
                    title: const Text('Other videos section'),
                    subtitle: const Text(
                        'Videos outside your library'),
                    value: _otherVideos,
                    onChanged: (v) async {
                      final prefs = await SharedPreferences.getInstance();
                      await prefs.setBool('dreamplayer.otherVideos', v);
                      if (!mounted) return;
                      setState(() => _otherVideos = v);
                    },
                  ),
                if (_autoExpandFolders)
                  ListTile(
                    leading: const Icon(Icons.height),
                    title: const Text('Scan depth'),
                    subtitle: Text('$_scanDepth levels deep'),
                    trailing: DropdownButton<int>(
                      value: _scanDepth,
                      items: const [
                        DropdownMenuItem(value: 1, child: Text('1')),
                        DropdownMenuItem(value: 2, child: Text('2')),
                        DropdownMenuItem(value: 3, child: Text('3')),
                        DropdownMenuItem(value: 4, child: Text('4')),
                        DropdownMenuItem(value: 5, child: Text('5')),
                      ],
                      onChanged: (v) async {
                        if (v == null) return;
                        final prefs = await SharedPreferences.getInstance();
                        await prefs.setInt('dreamplayer.scanDepth', v);
                        if (mounted) setState(() => _scanDepth = v);
                      },
                    ),
                  ),
                SwitchListTile(
                  secondary: const Icon(Icons.offline_pin),
                  title: const Text('Offline image cache'),
                  subtitle: const Text('Save posters for offline use'),
                  value: ImageCacheService.instance.enabled,
                  onChanged: (v) async {
                    await ImageCacheService.instance.setEnabled(v);
                    await _refreshDiskSize();
                    if (mounted) setState(() {});
                  },
                ),
                TvTile(
                  leading: const Icon(Icons.cleaning_services),
                  title: Text(AppLocalizations.of(context).settingsClearCache),
                  subtitle: Text(
                    _cleared
                        ? AppLocalizations.of(context).settingsCacheClearedDesc
                        : _cacheSizeLabel(),
                  ),
                  onTap: _clearCache,
                ),
                TvTile(
                  leading: const Icon(Icons.folder),
                  title: Text(AppLocalizations.of(context).settingsDownloadFolder),
                  subtitle: FutureBuilder<String>(
                    future: DownloadManager.instance.getDownloadDir(),
                    builder: (ctx, snap) {
                      final dir = snap.data ?? '';
                      final display = dir.replaceAll('/storage/emulated/0/', '/');
                      return Text(display.isEmpty ? 'Default' : display);
                    },
                  ),
                  onTap: _pickDownloadDir,
                ),
                // Debug: simulate free user (debug builds only).
                if (kDebugMode) ...[
                  ListenableBuilder(
                    listenable: Entitlements.instance,
                    builder: (context, _) => SwitchListTile(
                      secondary: const Icon(Icons.bug_report, color: Colors.orange),
                      title: const Text('Debug: simulate free user', style: TextStyle(color: Colors.orange)),
                      subtitle: Text(
                        Entitlements.instance.debugFreeUser
                            ? 'ON - paywall + gates active on Android'
                            : 'OFF - Android = advanced (no paywall)',
                        style: const TextStyle(fontSize: 12),
                      ),
                      value: Entitlements.instance.debugFreeUser,
                      onChanged: (v) => Entitlements.instance.setDebugFreeUser(v),
                    ),
                  ),
                  ListenableBuilder(
                    listenable: Entitlements.instance,
                    builder: (context, _) {
                      final e = Entitlements.instance;
                      final sub = e.debugTrialExpired
                          ? 'ON - trial expired, gates fire (7-day trial bypassed)'
                          : e.trialActive
                              // Rounded UP: a fresh 168h trial reads "167h
                              // left" when Duration.inHours truncates the
                              // in-flight seconds, so the reset made it look
                              // like nothing happened (user report 2026-12-11).
                              ? 'OFF - 7-day trial active, ${_hoursLeft(e.trialRemaining)}h left'
                              : 'OFF - no active trial';
                      return SwitchListTile(
                        secondary: const Icon(Icons.event_busy, color: Colors.orange),
                        title: const Text('Debug: simulate trial expired', style: TextStyle(color: Colors.orange)),
                        subtitle: Text(sub, style: const TextStyle(fontSize: 12)),
                        value: e.debugTrialExpired,
                        onChanged: (v) => Entitlements.instance.setDebugTrialExpired(v),
                      );
                    },
                  ),
                ],
              ];

  /// Whole hours left, rounded up: a fresh 7-day trial has 168h minus a few
  /// seconds, and `Duration.inHours` truncates that to 167 - the debug toggle
  /// then shows a reset trial as "167h left", which reads as "nothing
  /// happened" (user report 2026-12-11).
  int _hoursLeft(Duration remaining) => (remaining.inMinutes + 59) ~/ 60;

List<Widget> _sectionPlayer() => [
                if (!isTvMode(context))
                  SwitchListTile(
                    secondary: const Icon(Icons.swipe),
                    title: Text(AppLocalizations.of(context).settingsSwipeGestures),
                    subtitle: Text(
                      AppLocalizations.of(context).settingsSwipeDesc,
                    ),
                    value: _swipeGestures,
                    onChanged: (value) async {
                      final prefs = await SharedPreferences.getInstance();
                      await prefs.setBool(kSwipeGesturesKey, value);
                      if (mounted) setState(() => _swipeGestures = value);
                    },
                  ),
                if (isTvMode(context))
                  SwitchListTile(
                    secondary: const Icon(Icons.mouse_outlined),
                    title: const Text('Mouse pointer (remote D-pad)'),
                    subtitle: const Text(
                      'Show a cursor you move with the remote D-pad and '
                      'click with OK - for when D-pad focus is unreliable. '
                      'On the player it hides with the auto-hiding controls.',
                    ),
                    value: _mousePointer,
                    onChanged: (value) async {
                      await MousePointerStore.instance.setEnabled(value);
                      TvPointerController.instance.setEnabled(value);
                      if (mounted) setState(() => _mousePointer = value);
                    },
                  ),
                if (defaultTargetPlatform == TargetPlatform.android ||
                    defaultTargetPlatform == TargetPlatform.iOS)
                  SwitchListTile(
                    secondary: const Icon(Icons.picture_in_picture),
                    title: Text(AppLocalizations.of(context).settingsPip),
                    subtitle: Text(
                      AppLocalizations.of(context).settingsPipDesc,
                    ),
                    value: _pipEnabled,
                    onChanged: (value) async {
                      final prefs = await SharedPreferences.getInstance();
                      await prefs.setBool(kPipEnabledKey, value);
                      if (mounted) setState(() => _pipEnabled = value);
                    },
                  ),
                if (defaultTargetPlatform == TargetPlatform.iOS &&
                    _iosUpscaleSupported)
                  SwitchListTile(
                    secondary: const Icon(Icons.auto_awesome),
                    title: const Text('Video upscaling (MetalFX)'),
                    subtitle: const Text(
                      'Upscale SDR SD/720p/1080p video to the display - '
                      'iOS 26+, Apple Silicon. 4K and HDR/DV stay native.',
                    ),
                    value: _iosUpscale,
                    onChanged: (value) async {
                      if (value && !await _settingsGate()) return;
                      await IosUpscaleStore().setEnabled(value);
                      if (mounted) setState(() => _iosUpscale = value);
                    },
                  ),
                ListTile(
                  leading: const Icon(Icons.skip_next),
                  title: const Text('Skip intro / recap / credits'),
                  subtitle: Text(_skipModeLabel(_skipMode)),
                  onTap: () async {
                    final picked = await showDialog<SkipMode>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Skip intro / recap / credits'),
                        content: _OptionChooser<SkipMode>(
                          groupValue: _skipMode,
                          options: [
                            for (final m in SkipMode.values)
                              _OptionSpec<SkipMode>(
                                m,
                                _skipModeLabel(m),
                                _skipModeDesc(m),
                              ),
                          ],
                          onChanged: (v) => Navigator.pop(ctx, v),
                        ),
                      ),
                    );
                    if (picked != null) {
                      await AniskipStore.saveMode(picked);
                      if (mounted) setState(() => _skipMode = picked);
                    }
                  },
                ),
                if (defaultTargetPlatform == TargetPlatform.android)
                  ListTile(
                    leading: const Icon(Icons.play_circle_outline),
                    title: Text(AppLocalizations.of(context).settingsDefaultEngine),
                    subtitle: Text(_defaultEngine.label),
                    onTap: () async {
                      final picked = await showDialog<DefaultEngine>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: Text(AppLocalizations.of(context).settingsDefaultEngine),
                          content: _OptionChooser<DefaultEngine>(
                            groupValue: _defaultEngine,
                            options: [
                              for (final e in DefaultEngine.values)
                                _OptionSpec<DefaultEngine>(e, e.label, switch (e) {
                                  DefaultEngine.auto =>
                                    AppLocalizations.of(context).settingsEngineAutoDesc,
                                  DefaultEngine.media3 =>
                                    AppLocalizations.of(context).settingsEngineMedia3Desc,
                                  DefaultEngine.mpv =>
                                    AppLocalizations.of(context).settingsEngineMpvDesc,
                                  DefaultEngine.ask =>
                                    AppLocalizations.of(context).settingsEngineAskDesc,
                                }),
                            ],
                            onChanged: (v) => Navigator.pop(ctx, v),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx),
                              child: Text(AppLocalizations.of(context).commonCancel),
                            ),
                          ],
                        ),
                      );
                      if (picked != null && mounted) {
                        await DefaultEngineStore.save(picked);
                        setState(() => _defaultEngine = picked);
                      }
                    },
                  ),
                // Issue #68: let the user choose between the 5 s auto-hide
                // and a pill that stays for the whole segment. Placed AFTER
                // the engine row on purpose - the landscape dialog-overflow
                // test taps the engine row at a fixed viewport offset, and a
                // row above it pushes it off the 360 px-tall test viewport.
                SwitchListTile(
                  secondary: const Icon(Icons.timer_off_outlined),
                  title: const Text('Auto-hide skip button after 5 s'),
                  subtitle: const Text(
                    'Off = keep the button for the whole segment',
                  ),
                  value: _skipPillAutoHide,
                  onChanged: (v) async {
                    await SkipPillAutoHideStore.save(v);
                    if (mounted) setState(() => _skipPillAutoHide = v);
                  },
                ),
                if (defaultTargetPlatform == TargetPlatform.android &&
                    _showMpvSettings)
                  ListTile(
                    leading: const Icon(Icons.palette_outlined),
                    title: Text(AppLocalizations.of(context).settingsToneMapMode),
                    subtitle: Text(_toneMapMode.label),
                    onTap: () async {
                      final picked = await showDialog<ToneMapMode>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: Text(AppLocalizations.of(context).settingsToneMapMode),
                          content: _OptionChooser<ToneMapMode>(
                            groupValue: _toneMapMode,
                            options: [
                              for (final m in ToneMapMode.values)
                                _OptionSpec<ToneMapMode>(m, m.label, switch (m) {
                                  ToneMapMode.sdr =>
                                    AppLocalizations.of(context).settingsToneMapSdrDesc,
                                  ToneMapMode.native =>
                                    AppLocalizations.of(context).settingsToneMapNativeDesc,
                                  ToneMapMode.linear =>
                                    AppLocalizations.of(context).settingsToneMapLinearDesc,
                                  ToneMapMode.pq =>
                                    AppLocalizations.of(context).settingsToneMapPqDesc,
                                  ToneMapMode.hlg =>
                                    AppLocalizations.of(context).settingsToneMapHlgDesc,
                                  ToneMapMode.bt2020 =>
                                    AppLocalizations.of(context).settingsToneMapBt2020Desc,
                                }),
                            ],
                            onChanged: (v) => Navigator.pop(ctx, v),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx),
                              child: Text(AppLocalizations.of(context).commonCancel),
                            ),
                          ],
                        ),
                      );
                      if (picked != null && mounted) {
                        await ToneMapStore.save(picked);
                        setState(() => _toneMapMode = picked);
                      }
                    },
                  ),
                if (defaultTargetPlatform == TargetPlatform.android &&
                    _showMpvSettings)
                  ListTile(
                    leading: const Icon(Icons.auto_awesome_motion),
                    title: Text(
                      AppLocalizations.of(context).settingsMpvInterpolation,
                    ),
                    subtitle: Text(
                      _mpvInterpolationFps <= 0
                          ? AppLocalizations.of(context)
                              .settingsMpvInterpolationOff
                          : '${AppLocalizations.of(context).settingsMpvInterpolationFps(_mpvInterpolationFps)} · ${_interpolationQualityLabel(context)}',
                    ),
                    onTap: () => _pickMpvInterpolation(context),
                  ),
                if (defaultTargetPlatform == TargetPlatform.android &&
                    _showMpvSettings)
                  ListTile(
                    leading: const Icon(Icons.description_outlined),
                    title: Text(AppLocalizations.of(context).settingsMpvUserConfig),
                    subtitle: Text(
                      _mpvUserConfigName ??
                          AppLocalizations.of(context).settingsMpvUserConfigNone,
                    ),
                    onTap: () => _editMpvUserConfig(context),
                  ),
                SwitchListTile(
                  secondary: const Icon(Icons.skip_next),
                  title: Text(AppLocalizations.of(context).settingsAutoPlayNext),
                  subtitle: Text(AppLocalizations.of(context).settingsAutoPlayNextDesc),
                  value: _autoPlayNext,
                  onChanged: (value) async {
                    final prefs = await SharedPreferences.getInstance();
                    await prefs.setBool(kAutoPlayNextKey, value);
                    if (mounted) setState(() => _autoPlayNext = value);
                  },
                ),
                if (defaultTargetPlatform == TargetPlatform.android &&
                    _showMedia3Settings)
                  TvTile(
                    leading: const Icon(Icons.memory),
                    title: Text(AppLocalizations.of(context).settingsVideoDecoder),
                    subtitle: Text(switch (_decoderMode) {
                      DecoderMode.hw => 'Hardware - fastest, HDR passthrough',
                      DecoderMode.sw => 'Software - compatibility fallback',
                      _ => 'Auto - hardware when available',
                    }),
                    onTap: () async {
                      final picked = await showDialog<DecoderMode>(
                        context: context,
                        builder: (context) => SimpleDialog(
                          title: Text(AppLocalizations.of(context).playerVideoDecoder),
                          children: [
                            _OptionChooser<DecoderMode>(
                              groupValue: _decoderMode,
                              options: [
                                for (final m in DecoderMode.values)
                                  if (m != DecoderMode.ffmpegVideo)
                                    _OptionSpec<DecoderMode>(m, m.label, switch (m) {
                                      DecoderMode.hw =>
                                        AppLocalizations.of(context).settingsDecoderHw,
                                      DecoderMode.sw =>
                                        AppLocalizations.of(context).settingsDecoderSw,
                                      _ =>
                                        AppLocalizations.of(context).settingsDecoderAuto,
                                    }),
                              ],
                              onChanged: (v) => Navigator.of(context).pop(v),
                            ),
                          ],
                        ),
                      );
                      if (picked != null) {
                        await DecoderModeStore.save(picked);
                        if (mounted) setState(() => _decoderMode = picked);
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(AppLocalizations.of(context).settingsTakesEffectNextVideo),
                          ),
                        );
                      }
                    },
                  ),
                if (defaultTargetPlatform == TargetPlatform.android &&
                    _showMedia3Settings)
                  SwitchListTile(
                    secondary: const Icon(Icons.brightness_6),
                    title: Text(
                      AppLocalizations.of(context).settingsHwSdrToneMap,
                    ),
                    subtitle: Text(
                      AppLocalizations.of(context).settingsHwSdrToneMapDesc,
                    ),
                    value: _hwSdrToneMap,
                    onChanged: (value) async {
                      await HwSdrToneMapStore.save(value);
                      if (!mounted) return;
                      setState(() => _hwSdrToneMap = value);
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            AppLocalizations.of(context)
                                .settingsTakesEffectNextVideo,
                          ),
                        ),
                      );
                    },
                  ),
                SwitchListTile(
                  secondary: const Icon(Icons.label),
                  title: Text(AppLocalizations.of(context).settingsOnScreenBadges),
                  subtitle: Text(
                    AppLocalizations.of(context).settingsBadgesDesc,
                  ),
                  value: _badgeEnabled,
                  onChanged: (value) async {
                    await BadgePrefs.setEnabled(value);
                    if (mounted) setState(() => _badgeEnabled = value);
                  },
                ),
                if (_badgeEnabled)
                  // The badge list is long and rarely changed, so it is
                  // collapsed behind a chevron instead of always open -- it
                  // used to push every control below it down the page. On TV
                  // the chevron is the complaint, so the rows are flattened
                  // under a sub-header instead.
                  isTvMode(context)
                      ? _flatSubSection(
                          AppLocalizations.of(context).settingsBadgeOptions,
                          _badgeOptionsRows(),
                        )
                      : Theme(
                    data: Theme.of(context).copyWith(
                      dividerColor: Colors.transparent,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.only(left: 16),
                      child: ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        childrenPadding: const EdgeInsets.only(bottom: 8),
                        title: Text(
                          AppLocalizations.of(context).settingsBadgeOptions,
                        ),
                        children: _badgeOptionsRows(),
                    ),
                  ),
                ),
                // Added LAST in the Player section so the tiles above keep
                // their positions (a layout test taps the engine row).
                // Phone/tablet only: a TV never sleeps the way a phone's
                // display does, so the row is noise with a remote.
                if (!isTvMode(context))
                SwitchListTile(
                  secondary: const Icon(Icons.stay_current_portrait),
                  title: Text(AppLocalizations.of(context).settingsKeepScreenOn),
                  subtitle: Text(
                    AppLocalizations.of(context).settingsKeepScreenOnDesc,
                  ),
                  value: _keepScreenOn,
                  onChanged: (value) async {
                    await KeepScreenOnStore.instance.setEnabled(value);
                    if (mounted) setState(() => _keepScreenOn = value);
                  },
                ),
              ];

  List<Widget> _sectionAudio() =>
    [
                  // === Spatial audio (iOS, premium) ===
                  // Apple's system spatialization is a paid feature: the
                  // switch defaults OFF and turning it on for a free user
                  // opens the paywall. The native side reads the same pref
                  // and opts the item (or the audio session) in or out.
                  if (defaultTargetPlatform == TargetPlatform.iOS)
                    SwitchListTile(
                      secondary: const Icon(Icons.spatial_audio),
                      title: Text(
                          AppLocalizations.of(context).settingsSpatialAudio),
                      subtitle: Text(AppLocalizations.of(context)
                          .settingsSpatialAudioDesc),
                      value: _spatialAudio,
                      onChanged: (value) async {
                        if (value) {
                          final allowed = await _spatialAudioGate();
                          if (!allowed) return;
                        }
                        await SpatialAudioStore.save(value);
                        if (!mounted) return;
                        setState(() => _spatialAudio = value);
                      },
                    ),
                  // === Downmix to stereo (both platforms, FREE) ===
                  // One switch: fold 5.1/7.1 tracks into 2.0 so the centre
                  // channel (dialogue) survives on stereo headphones and
                  // speakers. Android: a PCM processor in the Media3 sink,
                  // and mpv `audio-channels=stereo` on the MPV engine. iOS:
                  // the stereo audio-session lever (Apple's own downmix keeps
                  // the centre). Applies on the next playback; bitstream
                  // passthrough over HDMI is untouched - the processors only
                  // run on decoded PCM.
                  //
                  // Deliberately NOT paywall-gated: downmix is about AUDIO
                  // channel count, and most 5.1/7.1 content is ordinary SDR
                  // that free users can already play - gating it would lock
                  // a basic stereo-listening fix behind the paywall. Only the
                  // HDR/DV *video* path and the iOS DSP trio stay premium.
                  SwitchListTile(
                    secondary: const Icon(Icons.speaker),
                    title: Text(
                        AppLocalizations.of(context).settingsAudioDownmix),
                    subtitle: Text(
                        AppLocalizations.of(context).settingsAudioDownmixDesc),
                    value: _audioDownmix,
                    onChanged: (value) async {
                      await AudioDownmixStore.save(value);
                      if (mounted) setState(() => _audioDownmix = value);
                    },
                  ),
                  // === Transcode audio to AC3 (issue #70, Android only) ===
                  // For HDMI receivers that only support plain Dolby Digital
                  // (AC3): everything else (E-AC3/DTS/TrueHD/…) is decoded and
                  // re-encoded to AC3 (Ac3TranscodeSink + libac3enc on Media3;
                  // af=lavcac3enc + audio-spdif=ac3 on MPV - the same idea as
                  // a reference FFmpeg encoder). AC3 sources still pass through
                  // untouched.
                  // Shown on ALL Android devices (not just isTv) because some
                  // HDMI boxes are not detected as TV by isTvMode; the native
                  // side checks HDMI at runtime and falls back to PCM if the
                  // IEC61937 AudioTrack can't be created.
                  if (defaultTargetPlatform == TargetPlatform.android)
                    SwitchListTile(
                      secondary: const Icon(Icons.cable_outlined),
                      title: const Text('Transcode audio to AC3 (Dolby Digital)'),
                      subtitle: const Text(
                        'AC3-only HDMI receivers. Media3 re-encodes; MPV passes '
                        'through. Android.',
                      ),
                      value: _audioTranscodeAc3,
                      onChanged: (value) async {
                        await AudioTranscodeStore.save(value);
                        if (mounted) setState(() => _audioTranscodeAc3 = value);
                      },
                    ),
                  if (defaultTargetPlatform == TargetPlatform.android)
                    SwitchListTile(
                      secondary: const Icon(Icons.all_inclusive),
                      title: const Text('Apply transcode to all formats'),
                      subtitle: Text(
                        _audioTranscodeAc3
                            ? 'Also decode AC-3 & DTS/DTS-HD to PCM so Volume Amplification applies to all media.'
                            : 'Enable "Transcode audio to AC3" above first.',
                      ),
                      value: _audioTranscodeAllFormats,
                      onChanged: _audioTranscodeAc3
                          ? (value) async {
                              await AudioTranscodeAllStore.save(value);
                              if (mounted) {
                                setState(
                                    () => _audioTranscodeAllFormats = value);
                              }
                            }
                          : null,
                    ),
                  if (defaultTargetPlatform == TargetPlatform.android)
                    isTvMode(context)
                        ? _flatSubSection(
                            'AC-3 Volume Amplification & Channels',
                            _ac3VolumeBody(),
                          )
                        : ExpansionTile(
                      leading: const Icon(Icons.tune),
                      title: const Text('AC-3 Volume Amplification & Channels'),
                      subtitle: Text(_ac3Volume.summaryLabel()),
                      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      children: _ac3VolumeBody(),
                    ),
                  // === Volume Boost / Night Mode (both engines) ===
                  // MPV only: an mpv engine property. Defaults off so the two
                  // Android engines play at the same level (issue #37).
                  if (defaultTargetPlatform == TargetPlatform.android &&
                      _showMpvSettings)
                    SwitchListTile(
                      secondary: const Icon(Icons.surround_sound),
                      title: Text(AppLocalizations.of(context)
                          .settingsMpvNormalizeDownmix),
                      subtitle: Text(AppLocalizations.of(context)
                          .settingsMpvNormalizeDownmixDesc),
                      value: _mpvNormalizeDownmix,
                      onChanged: (value) async {
                        await MpvDownmixStore.save(value);
                        if (!mounted) return;
                        setState(() => _mpvNormalizeDownmix = value);
                        // Applied on the next MPV open; there is no handle on a
                        // player screen that is not currently pushed, and
                        // re-reading it per open is what _configureMpvAudio does
                        // anyway.
                      },
                    ),
                  // Volume boost is a swipe gesture rather than a value of its own;
                  // see `lib/utils/mpv_volume.dart` and `_applySwipeValue`.
                  // Android applies it as PCM gain + peak limiter in the sink,
                  // live, so the swipe past 100% is smooth.
                  //
                  // iOS has NO boost: there it is make-up gain in the engine's
                  // AudioShaping, and every DSP change rebuilds the audio
                  // session at the playhead - a video reload - so a boost that
                  // rode the volume swipe reloaded the picture on every step.
                  // The row is hidden rather than offered as a control that
                  // would fight the playback.
                  if (defaultTargetPlatform == TargetPlatform.android)
                    SwitchListTile(
                      secondary: const Icon(Icons.volume_up),
                      title: Text(
                        AppLocalizations.of(context).settingsVolumeBoost,
                      ),
                      subtitle: const Text('Swipe past 100% for up to 200%'),
                      value: _volumeBoostEnabled,
                      onChanged: (v) async {
                        // Turning the DSP on is gated (iOS paywall);
                        // switching off always stays free.
                        if (v && !await _settingsGate()) return;
                        await VolumeBoostToggleStore.save(v);
                        if (mounted) setState(() => _volumeBoostEnabled = v);
                      },
                    ),
                  if (defaultTargetPlatform == TargetPlatform.android ||
                      defaultTargetPlatform == TargetPlatform.iOS)
                    SwitchListTile(
                      secondary: const Icon(Icons.nights_stay),
                      title: Text(AppLocalizations.of(context).settingsNightMode),
                      subtitle: Text(
                        AppLocalizations.of(context).settingsNightModeDesc,
                      ),
                      value: _nightMode,
                      onChanged: (value) async {
                        if (value && !await _settingsGate()) return;
                        await NightModeStore.save(value);
                        if (mounted) setState(() => _nightMode = value);
                      },
                    ),
                  // === HDMI passthrough (Android only) ===
                  // Bitstream passthrough only makes sense with an HDMI output,
                  // but shown on all Android devices (not just isTv) because
                  // some HDMI boxes are not detected as TV by isTvMode; the
                  // native side checks HDMI at runtime.
                  if (defaultTargetPlatform == TargetPlatform.android)
                    SwitchListTile(
                      secondary: const Icon(Icons.surround_sound),
                      title: Text(AppLocalizations.of(context).settingsAudioPassthrough),
                      subtitle: Text(
                        _passthrough
                            ? 'Auto - passthrough when HDMI detected'
                            : 'Off - decode to PCM (default)',
                      ),
                      value: _passthrough,
                      onChanged: (value) async {
                        final prefs = await SharedPreferences.getInstance();
                        await prefs.setBool(kAudioPassthroughKey, value);
                        if (mounted) setState(() => _passthrough = value);
                      },
                    ),
                ];

  List<Widget> _sectionSubtitles() =>
    [
                TvTile(
                  leading: const Icon(Icons.subtitles),
                  title: Text(AppLocalizations.of(context).settingsOpensubtitles),
                  subtitle: Text(
                    !OpensubtitlesClient.instance.hasApiKey
                        ? 'Add OPENSUBTITLES_API_KEY in .env and rebuild'
                        : _osLoggedIn
                            ? 'Signed in as ${_osUsername ?? ''}${_osRemaining != null ? ' · $_osRemaining remaining' : ''}'
                            : 'Anonymous - 5/day, sign in for 20/day',
                  ),
                  onTap: !OpensubtitlesClient.instance.hasApiKey
                      ? null
                      : _osLoggedIn
                          ? _logoutOpensubtitles
                          : () async {
                              if (!await _settingsGate()) return;
                              if (!mounted) return;
                              await _loginOpensubtitles();
                            },
                ),
                TvTile(
                  leading: const Icon(Icons.closed_caption),
                  title: Text(AppLocalizations.of(context).settingsSubReadingLang),
                  subtitle: Text(displayNameForIso6392(_readingLang)),
                  onTap: () => _pickLanguage(isReading: true),
                ),
                TvTile(
                  leading: const Icon(Icons.download),
                  title: Text(AppLocalizations.of(context).settingsSubDownloadLang),
                  subtitle: Text(displayNameForIso6392(_downloadLang)),
                  onTap: () async {
                    if (!await _settingsGate()) return;
                    if (!mounted) return;
                    _pickLanguage(isReading: false);
                  },
                ),
                TvTile(
                  leading: const Icon(Icons.text_fields),
                  title: Text(AppLocalizations.of(context).settingsSubEncoding),
                  subtitle: Text(displayNameForCodepage(_subEncoding)),
                  onTap: _pickEncoding,
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.auto_awesome),
                  title: Text(AppLocalizations.of(context).settingsAutoFetchSubs),
                  subtitle: Text(AppLocalizations.of(context).settingsAutoDownloadSubs),
                  value: _autoFetchSubs,
                  onChanged: (v) async {
                    if (v && !await _settingsGate()) return;
                    if (!mounted) return;
                    await SubtitlePrefs.saveAutoFetch(v);
                    if (mounted) setState(() => _autoFetchSubs = v);
                  },
                ),
              ];

  List<Widget> _sectionMetadata() =>
    [
                 // Check metadata before playback (Discord request 2026-11-30):
                 // OFF = tapping a video file plays it directly, skipping the
                 // online metadata lookup (poster/title/details page).
                 SwitchListTile(
                   secondary: const Icon(Icons.bolt_outlined),
                   title: const Text('Check online metadata before playback'),
                   subtitle: const Text(
                     'Off: play video files directly, without waiting for the '
                     'metadata lookup (no poster/details page).',
                   ),
                   value: _metadataCheck,
                   onChanged: (value) async {
                     await MetadataCheckStore.save(value);
                     if (mounted) setState(() => _metadataCheck = value);
                   },
                 ),
                 // Provider FIRST, then only that provider's credential.
                 //
                 // The selector used to sit below both key tiles, which made
                 // the section read as three unrelated rows. Picking a provider
                 // now reveals the ONE field it needs - TMDB's key, TheTVDB's
                 // key, or an external provider's toggle - so a TheTVDB-only
                 // user is never shown TMDB's empty key field first.
                 Padding(
                   padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                   child: Column(
                     crossAxisAlignment: CrossAxisAlignment.start,
                     children: [
                       const Text('Metadata provider'),
                       const SizedBox(height: 8),
                       _ProviderTableBox(
                         choices: _providerChoices,
                         selected: _metadataProvider,
                         labelOf: _providerLabel,
                         onSelected: _setMetadataProvider,
                       ),
                       const SizedBox(height: 6),
                       Text(
                         _providerHelpText(),
                         style: Theme.of(context).textTheme.bodySmall?.copyWith(
                               color: Colors.white54,
                             ),
                       ),
                     ],
                   ),
                 ),
                 // --- the selected provider's credential ---
                 if (_metadataProvider == MetadataProviderChoice.tmdb) ...[
                   TvTile(
                     leading: const Icon(Icons.movie),
                     title: Text(
                       AppLocalizations.of(context).settingsTmdbApiKey,
                     ),
                     subtitle: Text(
                       _tmdbKey.isEmpty
                           ? 'Not set'
                           : 'Set (${_tmdbKey.substring(0, 4)}…${_tmdbKey.substring(_tmdbKey.length - 4)})',
                     ),
                     onTap: _editTmdbKey,
                   ),
                   SwitchListTile(
                     secondary: const Icon(Icons.merge_type),
                     title: const Text('Use TheTVDB as fallback'),
                     subtitle: const Text(
                       'Used when TMDB has no confident match',
                     ),
                     value: _theTvdbFallback && _theTvdbKey.isNotEmpty,
                     onChanged: _theTvdbKey.isEmpty
                         ? null
                         : (value) => _setTheTvdbFallback(value),
                   ),
                 ],
                 if (_metadataProvider == MetadataProviderChoice.theTvdb)
                   TvTile(
                     leading: const Icon(Icons.travel_explore),
                     title: const Text('TheTVDB API key'),
                     subtitle: Text(
                       _theTvdbStorageError ??
                           (_theTvdbKey.isEmpty
                               ? 'Not set'
                               : 'Set${_theTvdbPin.isEmpty ? '' : ' · PIN set'}'),
                     ),
                     onTap: _editTheTvdbCredentials,
                   ),
                 // External providers (issue #46 part 2). AVDb needs no key, so
                 // its field is an on/off switch; one that DOES need a key
                 // still gets the tile + dialog.
                 if (_externalSelected)
                   for (final adapter in _externalAdapters)
                     if (adapter is AvdbAdapter)
                       SwitchListTile(
                         secondary: const Icon(Icons.extension),
                         title: const Text('Enable AVDb'),
                         // Issue #49: the reporter could not get matches for
                         // adult titles and had no way to know why. Two
                         // reasons, and only one was ever visible: the switch
                         // is off by default, and AVDb is a Japanese adult
                         // video catalogue, so mainstream studio titles return
                         // nothing from it no matter how it is configured.
                         subtitle: const Text(
                             'No key needed · Japanese adult video · '
                             'search by name, code or ID'),
                         value: _avdbEnabled,
                         onChanged: _setAvdbEnabled,
                       )
                     else if (adapter is R18DevAdapter)
                       SwitchListTile(
                         secondary: const Icon(Icons.extension),
                         title: const Text('Enable r18.dev'),
                         // r18.dev is keyed by the catalogue code in the file
                         // name (issue #52) and carries the studio, the cast
                         // and the uncensored title. It needs no key.
                         subtitle: const Text(
                             'No key needed · Japanese adult video · '
                             'search by catalogue code'),
                         value: _r18devEnabled,
                         onChanged: _setR18devEnabled,
                       )
                     else
                       TvTile(
                         leading: const Icon(Icons.extension),
                         title: Text('${adapter.label} API key'),
                         subtitle: const Text('Primary provider'),
                         onTap: () => _editExternalAdapter(adapter),
                       ),
                 // Adult metadata (issue #46 part 1). TMDB is asked
                 // include_adult=false everywhere by default, so an adult title
                 // resolves to no match at all - measured live: query=hentai
                 // returns 0 adult results with it false, 4 with it true.
                 SwitchListTile(
                   secondary: const Icon(Icons.block),
                   title: const Text('Include adult content'),
                   subtitle: const Text('Allow matches for adult titles'),
                   value: _includeAdult,
                   onChanged: _setIncludeAdult,
                 ),
                 // Skip intro/recap/credits timestamps (issue #60): TheIntroDB
                 // v4 is keyless; the optional key only raises the rate limit.
                 TvTile(
                   leading: const Icon(Icons.skip_next),
                   title: const Text('TheIntroDB API key (optional)'),
                   subtitle: Text(
                     _introDbKey.isEmpty
                         ? 'Not set - keyless access is on by default'
                         : 'Set (${_introDbKey.substring(0, 4)}…${_introDbKey.substring(_introDbKey.length - 4)})',
                   ),
                   onTap: _editIntroDbKey,
                 ),
               ];

  List<Widget> _sectionSimkl() =>
    [
                  if (_simklConnected) ...[
                    TvTile(
                      leading: const Icon(Icons.sync),
                      title: Text(AppLocalizations.of(context).settingsSimklSync),
                      subtitle: Text(
                        _simklLastSync == null
                            ? 'Push watched + resume to SIMKL'
                            : 'Last synced ${_formatWhen(_simklLastSync!)}',
                      ),
                      onTap: _syncSimkl,
                    ),
                    TvTile(
                      leading: const Icon(Icons.link_off),
                      title: Text(AppLocalizations.of(context).settingsSimklDisconnect),
                      subtitle: Text(AppLocalizations.of(context).settingsSimklSignOut),
                      onTap: () async {
                        await SimklClient().signOut();
                        if (mounted) {
                          setState(() {
                            _simklConnected = false;
                            _simklLastSync = null;
                          });
                        }
                      },
                    ),
                  ] else
                    TvTile(
                      leading: const Icon(Icons.link),
                      title: Text(AppLocalizations.of(context).settingsSimklConnect),
                      subtitle: Text(AppLocalizations.of(context).settingsSimklSyncDesc),
                      onTap: _connectSimkl,
                    ),
                ];

  List<Widget> _sectionAbout() =>
    [
                TvTile(
                  leading: const Icon(Icons.memory),
                  title: Text(AppLocalizations.of(context).settingsEngine),
                  subtitle: Text(
                    defaultTargetPlatform == TargetPlatform.iOS
                        ? 'AetherEngine (AVPlayer + FFmpeg)'
                        : 'ExoPlayer (Media3) + FFmpeg',
                  ),
                ),
                if (Platform.isAndroid) ...[
                  TvTile(
                    leading: const Icon(Icons.system_update),
                    title: const Text('Check now'),
                    subtitle: const Text('Download the latest release'),
                    onTap: _checkForUpdates,
                  ),
                  SwitchListTile(
                    secondary: const Icon(Icons.update),
                    title: const Text('Check for updates'),
                    value: _autoCheckUpdates,
                    onChanged: (v) async {
                      await AppUpdater.setAutoCheck(v);
                      if (mounted) setState(() => _autoCheckUpdates = v);
                    },
                  ),
                  if (kDebugMode)
                    TvTile(
                      leading: const Icon(Icons.bug_report, color: Colors.orange),
                      title: const Text(
                        'Preview update prompt',
                        style: TextStyle(color: Colors.orange),
                      ),
                      subtitle: const Text(
                        'Debug only - sample release notes, no download',
                      ),
                      onTap: _previewUpdateDialog,
                    ),
                ],
                TvTile(
                  leading: const Icon(Icons.info_outline),
                  title: Text(AppLocalizations.of(context).settingsVersion),
                  subtitle: FutureBuilder<String>(
                    future: _loadVersion(),
                    builder: (context, snapshot) =>
                        Text(snapshot.hasData ? snapshot.data! : '…'),
                  ),
                ),
                TvTile(
                  leading: const Icon(Icons.gavel),
                  title: Text(AppLocalizations.of(context).settingsOpenLicenses),
                  subtitle: Text(AppLocalizations.of(context).settingsGnuGpl),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const LicensesScreen(),
                      ),
                    );
                  },
                ),
                TvTile(
                  leading: const Icon(Icons.description),
                  title: const Text('Terms of Use'),
                  subtitle: const Text('End User License Agreement'),
                  trailing: const Icon(Icons.open_in_new, size: 18),
                  onTap: () => launchUrl(
                    Uri.parse('https://dreamplayer.isroot.in/terms.html'),
                  ),
                ),
                TvTile(
                  leading: const Icon(Icons.privacy_tip),
                  title: const Text('Privacy Policy'),
                  subtitle: const Text('How your data is handled'),
                  trailing: const Icon(Icons.open_in_new, size: 18),
                  onTap: () => launchUrl(
                    Uri.parse('https://dreamplayer.isroot.in/privacy.html'),
                  ),
                ),
              ];

  List<Widget> _sectionPremium() => [

              ListenableBuilder(
                // Keyed: the whole section is conditional on
                // effectivePaywallEnabled, so without a key its insertion at
                // the top of the list shifts the ExpansionTile states below it
                // (toggling the debug free-user switch retracted General and
                // opened Player - user report 2026-12-11).
                key: const ValueKey('settings_premium_row'),
                listenable: Entitlements.instance,
                builder: (context, _) {
                  final e = Entitlements.instance;
                  final entitled = e.isEntitled;
                  // While the store has not answered yet, we do NOT know
                  // whether the customer is subscribed - saying "Unlock"
                  // would be a lie that shows up as a paywall for someone
                  // who has been paying for months (the first StoreKit
                  // query after an update took 3.5s on the iPad). Show
                  // "Checking…" until the answer (or the cached
                  // entitlement from this install) arrives. The window is
                  // bounded, so the Unlock button always comes back.
                  final checking = e.entitlementChecking;
                  // Lifetime users: button vanishes entirely.
                  final showButton = !checking && (!entitled || e.trialActive);
                  final unlockButton = TextButton(
                    onPressed: () => showPaywall(context),
                    style: TextButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 8),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    child: const Text(
                      'Unlock',
                      style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600),
                    ),
                  );
                  return ListTile(
                    leading: Icon(
                      Icons.workspace_premium,
                      color: entitled ? Theme.of(context).colorScheme.primary : null,
                    ),
                    title: const Text('DreamPlayer Premium'),
                    subtitle: Text(
                      checking
                          ? 'Checking your purchase…'
                          : entitled
                              ? 'Thank you for supporting DreamPlayer'
                              : 'Unlock all premium features',
                    ),
                    // The state lives HERE, in the Premium section - as the
                    // green pill, not as a second badge on the rail (user
                    // request 2026-12-12: the rail row repeated what the pane
                    // already says). A trial keeps the Unlock button beside
                    // its pill, because that is the upgrade action.
                    trailing: checking
                        ? const Icon(Icons.hourglass_empty, size: 16)
                        : entitled
                            ? Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _premiumStatePill(
                                      e.trialActive ? 'Trial' : 'Active'),
                                  if (showButton) ...[
                                    const SizedBox(width: 8),
                                    unlockButton,
                                  ],
                                ],
                              )
                            : unlockButton,
                  );
                },
              ),
              Divider(
                key: const ValueKey('settings_premium_divider'),
                color: Theme.of(context).dividerColor,
              ),
              // Restore Purchases lives INSIDE Premium now: on iOS the rail
              // has a single Premium destination (no separate Restore
              // destination), so both the Premium row AND its recovery action
              // are reachable from one tap. On phones/tablets the accordion
              // still renders Premium at the top followed by Restore here,
              // so nothing moves for them - only the rail shape changes.
              ListTile(
                key: const ValueKey('settings_restore_row'),
                leading: const Icon(Icons.restore),
                title: const Text('Restore Purchases'),
                subtitle: const Text('Restore or view subscription'),
                onTap: () => showPaywall(context, closeOnEntitlement: false),
              ),
              // iOS-only: redeem a subscription offer code (giveaway) through
              // Apple's native sheet. Keyed like every conditional row in this
              // section so inserting it cannot shift the ExpansionTiles below.
              if (defaultTargetPlatform == TargetPlatform.iOS)
                ListTile(
                  key: const ValueKey('settings_redeem_row'),
                  leading: const Icon(Icons.redeem),
                  title: const Text('Redeem code'),
                  onTap: () => Entitlements.instance.redeemOfferCode(),
                ),
              // Debug-only: test the redemption flow without a real offer code
              // (useful when already subscribed on a TestFlight build).
              if (kDebugMode && defaultTargetPlatform == TargetPlatform.iOS)
                ListTile(
                  key: const ValueKey('settings_debug_redeem_row'),
                  leading: const Icon(Icons.bug_report),
                  title: const Text('Debug: redeem code'),
                  subtitle: const Text('Test the offer-code redemption flow'),
                  onTap: () => _showDebugRedeemDialog(),
                ),
            ];

  List<Widget> _sectionSupport() => [

              Padding(
                key: const ValueKey('settings_support_header'),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Text(
                  'Support',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              for (final option in supportOptions)
                TvTile(
                  key: ValueKey('settings_support_${option.title}'),
                  leading: Icon(option.icon),
                  title: Text(option.title),
                  subtitle: Text(option.subtitle),
                  trailing: const Icon(Icons.open_in_new, size: 18),
                  onTap: () async {
                    try {
                      await openSupportUrl(option.url);
                    } on PlatformException {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(AppLocalizations.of(context).settingsCouldNotOpenLink),
                          ),
                        );
                      }
                    }
                  },
                ),
              Divider(
                key: const ValueKey('settings_support_divider'),
                color: Theme.of(context).dividerColor,
              ),
  ];

  List<Widget> _sectionHelp() => [
            // === FAQ ===
            // Collapsed by default: five long answers sat below every other
            // section and pushed the footer off the bottom of the screen. On
            // TV the answers themselves are flattened under a sub-header -
            // a chevron in front of the content is the complaint.
            isTvMode(context)
                ? _flatSubSection('FAQ', _faqTiles())
                : Theme(
              // Keyed: an ExpansionTile must not lose its open/closed state
              // when the paywall rows appear or disappear around it.
              key: const ValueKey('settings_faq'),
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                leading: const Icon(Icons.help_outline),
                title: const Text('FAQ'),
                childrenPadding: const EdgeInsets.only(bottom: 8),
                children: _faqTiles(),
              ),
            ),
            // "App crashed?" - both platforms: hands the debug logs the app
            // already writes (plus a fresh logcat dump on Android, the only
            // log that carries native crashes) out to support via the in-app
            // report form or the share sheet (mailto: cannot carry
            // attachments).
            if (CrashReportNote.isSupported)
              const CrashReportNote(key: ValueKey('settings_crash_note')),
  ];

  List<Widget> _badgeOptionsRows() => [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(40, 8, 16, 4),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              'Format',
                              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                                color: Theme.of(context).colorScheme.primary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                        _BadgeToggle(
                          icon: Icons.high_quality,
                          label: 'HDR',
                          subtitle: 'DV / HDR10 / HDR10+ / HLG / SDR',
                          value: _badgeHdr,
                          onChanged: (v) async {
                            await BadgePrefs.setHdr(v);
                            if (mounted) setState(() => _badgeHdr = v);
                          },
                        ),
                        _BadgeToggle(
                          icon: Icons.audiotrack,
                          label: 'Audio codec',
                          subtitle: 'E-AC3 · 5.1 / DTS-HD · 7.1 / AAC …',
                          value: _badgeAudio,
                          onChanged: (v) async {
                            await BadgePrefs.setAudio(v);
                            if (mounted) setState(() => _badgeAudio = v);
                          },
                        ),
                        _BadgeToggle(
                          icon: Icons.videocam,
                          label: 'Video codec',
                          subtitle: AppLocalizations.of(context).settingsBadgeVideoCodecDesc,
                          value: _badgeVideoCodec,
                          onChanged: (v) async {
                            await BadgePrefs.setVideoCodec(v);
                            if (mounted) setState(() => _badgeVideoCodec = v);
                          },
                        ),
                        _BadgeToggle(
                          icon: Icons.aspect_ratio,
                          label: 'Resolution',
                          value: _badgeResolution,
                          onChanged: (v) async {
                            await BadgePrefs.setResolution(v);
                            if (mounted) setState(() => _badgeResolution = v);
                          },
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(40, 8, 16, 4),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              AppLocalizations.of(context).settingsBadgePlayback,
                              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                                color: Theme.of(context).colorScheme.primary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                        if (defaultTargetPlatform == TargetPlatform.android &&
                            _showMedia3Settings)
                          _BadgeToggle(
                            icon: Icons.spatial_audio,
                            label: 'Spatial audio',
                            value: _badgeSpatialAudio,
                            onChanged: (v) async {
                              await BadgePrefs.setSpatialAudio(v);
                              if (mounted) setState(() => _badgeSpatialAudio = v);
                            },
                          ),
                        _BadgeToggle(
                          icon: Icons.sync,
                          label: AppLocalizations.of(context).settingsBadgeTranscoding,
                          value: _badgeServerTranscode,
                          onChanged: (v) async {
                            await BadgePrefs.setServerTranscode(v);
                            if (mounted) setState(() => _badgeServerTranscode = v);
                          },
                        ),
                        _BadgeToggle(
                          icon: Icons.memory,
                          label: AppLocalizations.of(context).settingsBadgeDecoder,
                          subtitle: AppLocalizations.of(context).settingsBadgeDecoderDesc,
                          value: _badgeDecoder,
                          onChanged: (v) async {
                            await BadgePrefs.setDecoder(v);
                            if (mounted) setState(() => _badgeDecoder = v);
                          },
                        ),
                      ];

  List<Widget> _ac3VolumeBody() =>
    [
      // Left inset of the section's leading-icon column + its gap (56 dp), so
      // the channel labels line up with the SwitchListTile titles around them
      // - flush left they read as a different column (user report 2026-12-10).
      Padding(
        padding: const EdgeInsets.only(left: 56),
        child: Ac3VolumeControls(
          config: _ac3Volume,
          transcodeAllFormats:
              _audioTranscodeAc3 && _audioTranscodeAllFormats,
          statusNote: _audioTranscodeAc3
              ? null
              : 'Enable "Transcode audio to AC3" above for these gains to take effect.',
          onChanged: (next) async {
            setState(() => _ac3Volume = next);
            await Ac3VolumeStore.save(next);
          },
        ),
      ),
    ];

  List<Widget> _faqTiles() => [
                if (defaultTargetPlatform == TargetPlatform.android)
                  _FaqTile(
                    icon: Icons.play_circle_outline,
                    question: 'Which playback engine should I use?',
                    answer: 'DreamPlayer offers two engines on Android:\n\n'
                        '• Media3 (default) - hardware-accelerated, supports '
                        'Dolby Vision, HDR10, HDR10+, and all audio codecs via '
                        'FFmpeg. Best for most users.\n\n'
                        '• libmpv - software fallback using FFmpeg. Slower but '
                        'handles some edge-case formats Media3 cannot decode. '
                        'Does not support Dolby Vision or HDR passthrough.\n\n'
                        'Use Media3 unless a specific file fails to play, in '
                        'which case try libmpv from the error screen.',
                  ),
                _FaqTile(
                  icon: Icons.refresh,
                  question: 'How do I refresh network share listings?',
                  answer: 'Pull down on any folder listing in SMB, WebDAV, FTP, '
                      'DLNA, or Jellyfin to refresh. This is useful when you '
                      'add, rename, or delete files on your NAS or PC and want '
                      'to see the changes without navigating back to the server list.',
                ),
                _FaqTile(
                  icon: Icons.movie_filter,
                  question: 'How should I name my files for TMDB metadata?',
                  answer: 'DreamPlayer tries to match filenames against The Movie '
                          'Database (TMDB) to fetch posters, titles, ratings, and '
                          'other metadata.\n\n'
                          'Best results come from clean names:\n'
                          '  Dune (2021)\n'
                          '  The Matrix 1999\n'
                          '  Breaking Bad S01E01\n\n'
                          'These are automatically cleaned up (quality tags like '
                          '1080p, WEB-DL, and release group tags like -RARBG are '
                          'stripped before searching).\n\n'
                          'You can also manually fix a match: open the file\'s '
                          'details screen, tap "Fix match", and search for the '
                          'right title yourself. That search covers every '
                          'metadata provider you have configured, so it will find '
                          'the title even if it is not on TMDB.',
                ),
                _FaqTile(
                  icon: Icons.travel_explore,
                  question: 'Do I need TMDB, or can I use TheTVDB only?',
                  answer: 'Either one works on its own - you can use TMDB only, '
                      'TheTVDB only, or both.\n\n'
                      'TMDB stays the primary provider because it covers movies '
                      'and series most completely. TheTVDB is optional and kicks '
                      'in when TMDB has no confident match for a file, which is '
                      'common for some anime and older or more obscure series. '
                      'If you only add a TheTVDB key and leave TMDB unset, it '
                      'simply becomes your provider and everything still works.\n\n'
                      'To set one up, go to Settings → Metadata. Get a free TMDB '
                      'key at themoviedb.org → Settings → API → Create, and a '
                      'TheTVDB v4 key at thetvdb.com/api. TheTVDB also asks for a '
                      'Subscriber PIN on some accounts - leave it blank if yours '
                      'does not need one.\n\n'
                      'Keys are stored in the platform secure store (Android '
                      'Keystore / iOS Keychain), never in plain text.\n\n'
                      'You do not need to pick a provider anywhere else: "Get '
                      'info" and "Fix match" search everything you have '
                      'configured and show one combined result list, so a title '
                      'that is only on TheTVDB will still turn up.',
                ),
                ];
}

/// Device-flow dialog: shows the user code + activation URL and polls in the
class _SimklConnectDialog extends StatefulWidget {
  const _SimklConnectDialog({required this.client, required this.code});
  final SimklClient client;
  final SimklPinCode code;
  @override
  State<_SimklConnectDialog> createState() => _SimklConnectDialogState();
}

class _SimklConnectDialogState extends State<_SimklConnectDialog> {
  String _status = 'Waiting for authorization…';
  @override
  void initState() {
    super.initState();
    _poll();
  }

  Future<void> _poll() async {
    try {
      final ok = await widget.client.pollForToken(widget.code);
      if (!mounted) return;
      setState(() => _status = ok ? 'Connected!' : 'Timed out - try again.');
      if (ok) {
        await Future<void>.delayed(const Duration(milliseconds: 800));
        if (mounted) Navigator.of(context).pop();
      }
    } on SimklException catch (e) {
      if (!mounted) return;
      setState(() => _status = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(AppLocalizations.of(context).settingsConnectSimkl),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(AppLocalizations.of(context).settingsSimklPairing),
            SizedBox(height: 12),
            Center(
              child: Text(
                widget.code.userCode,
                style: theme.textTheme.headlineMedium?.copyWith(
                  letterSpacing: 4,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            SizedBox(height: 12),
            Center(
              child: Text(
                widget.code.verificationUrl,
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.primary),
              ),
            ),
            SizedBox(height: 16),
            Row(
              children: [
                SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                SizedBox(width: 12),
                Expanded(child: Text(_status)),
              ],
            ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text('Cancel'))],
    );
  }
}

/// Compact badge toggle row - icon + label + optional subtitle + switch.
/// Much lighter than a full CheckboxListTile: 40px height, no checkbox.
class _BadgeToggle extends StatelessWidget {
  const _BadgeToggle({
    required this.icon,
    required this.label,
    required this.value,
    required this.onChanged,
    this.subtitle,
  });

  final IconData icon;
  final String label;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: 40,
      child: ListTile(
        dense: true,
        visualDensity: VisualDensity.compact,
        leading: Icon(icon, size: 18, color: theme.colorScheme.onSurfaceVariant),
        title: Text(label, style: const TextStyle(fontSize: 14)),
        subtitle: subtitle != null
            ? Text(subtitle!, style: const TextStyle(fontSize: 11))
            : null,
        trailing: Switch.adaptive(
          value: value,
          onChanged: onChanged,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        onTap: () => onChanged(!value),
      ),
    );
  }
}

/// Expandable FAQ tile - icon + question header, expands to show answer text.
class _FaqTile extends StatelessWidget {
  const _FaqTile({
    required this.icon,
    required this.question,
    required this.answer,
  });

  final IconData icon;
  final String question;
  final String answer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ExpansionTile(
      leading: Icon(icon, size: 20, color: theme.colorScheme.onSurfaceVariant),
      title: Text(question, style: const TextStyle(fontSize: 14)),
      childrenPadding: const EdgeInsets.fromLTRB(56, 0, 16, 12),
      children: [
        Text(
          answer,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            height: 1.4,
          ),
        ),
      ],
    );
  }
}

/// Shared Pro gate for Settings rows.
///
/// Top level because the gated rows are NOT all in this State's build method:
/// the Appearance block lives in [_LayoutSection], a separate StatelessWidget.
/// Duplicating the check there would be exactly the kind of second copy that
/// drifts - and `Entitlements.advanced` being the single chokepoint is what
/// keeps Android free, so there must not be a second one.
Future<bool> settingsGate(BuildContext context) async {
  // Wait for the first entitlement read before deciding - see
  // `Entitlements.awaitReady`. Deciding on a half-read state would flash the
  // paywall at a paying user right after launch or an app update.
  await Entitlements.instance.awaitReady();
  final gate = checkGate(
    gateEnabled: true,
    advanced: Entitlements.instance.isEntitled,
    paywallActive: Entitlements.instance.effectivePaywallEnabled,
  );
  if (gate != GateResult.paywallNeeded) return true;
  if (!context.mounted) return false;
  return await showPaywall(context);
}

/// Library layout preferences (issue #34, item 6): how dense the home grids
/// are, and how many cards per row.
class _LayoutSection extends StatelessWidget {
  /// [bare] renders only the section's rows, without the accordion header -
  /// the TV two-pane layout uses it as the right pane's body so the rows stay
  /// shared between the two layouts instead of being copied.
  const _LayoutSection({this.bare = false, super.key});

  final bool bare;

  static String _modeLabel(LibraryViewMode m) => switch (m) {
        LibraryViewMode.poster => 'Poster',
        LibraryViewMode.compact => 'Compact',
        LibraryViewMode.list => 'List',
      };

  static String _columnsLabel(int columns) =>
      columns <= 0 ? 'Automatic' : '$columns per row';

  static String _thumbSizeLabel(EpisodeThumbSize s) => switch (s) {
        EpisodeThumbSize.small => 'Small',
        EpisodeThumbSize.medium => 'Medium',
        EpisodeThumbSize.large => 'Large',
      };

  /// Episode-row thumbnail size (issue #38, item 3). Rows pick this up live,
  /// so no screen needs rebuilding and there is nothing to "apply".
  Future<void> _pickThumbSize(BuildContext context) async {
    final store = LayoutStore.instance;
    final choice = await showDialog<EpisodeThumbSize>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Episode thumbnails'),
        children: [
          for (final s in EpisodeThumbSize.values)
            ListTile(
              title: Text(_thumbSizeLabel(s)),
              subtitle: Text(switch (s) {
                EpisodeThumbSize.small => 'Current size - densest list',
                EpisodeThumbSize.medium => 'Bigger artwork, still compact',
                EpisodeThumbSize.large =>
                  'Best on tablets - automatically reduced on narrow phones',
              }),
              trailing:
                  s == store.thumbSize ? const Icon(Icons.check, size: 20) : null,
              onTap: () => Navigator.of(ctx).pop(s),
            ),
        ],
      ),
    );
    // The section is already wrapped in a ListenableBuilder on LayoutStore, so
    // the subtitle label updates itself.
    if (choice != null) await store.setThumbSize(choice);
  }

  Future<void> _pickMode(BuildContext context) async {
    final store = LayoutStore.instance;
    final choice = await showDialog<LibraryViewMode>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Library view'),
        children: [
          for (final m in LibraryViewMode.values)
            ListTile(
              title: Text(_modeLabel(m)),
              subtitle: Text(switch (m) {
                LibraryViewMode.poster =>
                  'Full poster cards with title and subtitle',
                LibraryViewMode.compact =>
                  'Smaller artwork and a shorter text block - fit more titles',
                LibraryViewMode.list =>
                  'One wide row per title with artwork on the left',
              }),
              trailing: m == store.mode
                  ? const Icon(Icons.check, size: 20)
                  : null,
              onTap: () => Navigator.of(ctx).pop(m),
            ),
        ],
      ),
    );
    if (choice != null) await store.setMode(choice);
  }

  Future<void> _pickColumns(BuildContext context) async {
    final store = LayoutStore.instance;
    // Automatic plus every count the grids will honour (capped per width).
    final options = <int>[0, 2, 3, 4, 5, 6];
    final choice = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Items per row'),
        children: [
          for (final n in options)
            ListTile(
              title: Text(n <= 0 ? 'Automatic' : '$n'),
              subtitle: n <= 0
                  ? const Text('Fit to the screen width')
                  : const Text('Capped on narrow screens so cards stay readable'),
              trailing: n == store.columns
                  ? const Icon(Icons.check, size: 20)
                  : null,
              onTap: () => Navigator.of(ctx).pop(n),
            ),
        ],
      ),
    );
    if (choice != null) await store.setColumns(choice);
  }

  /// Searchable list of the whole Google Fonts catalog (~1900 families).
  /// Each preview is rendered in its own font, so the choice is visual.
  Future<void> _pickFont(BuildContext context) async {
    final all = FontStore.catalog;
    final choice = await showModalBottomSheet<String?>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => _FontPickerSheet(allFamilies: all),
    );
    if (choice == null) return;
    await FontStore.setFamily(choice.isEmpty ? null : choice);
    AppSettingsBus.instance.notify();
  }

  Future<void> _pickAccent(BuildContext context) async {
    final choice = await showDialog<Accent>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Accent colour'),
        children: [
          for (final a in AccentStore.accents)
            ListTile(
              title: Text(a.label),
              trailing: Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: a.color,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white24),
                ),
              ),
              onTap: () => Navigator.of(ctx).pop(a),
            ),
        ],
      ),
    );
    if (choice != null) await AccentStore.instance.setAccent(choice);
  }

  /// Icon picker (issue #23). Uses a bottom sheet rather than a dialog: the
  /// list is five entries with previews, which is comfortable in a sheet and
  /// avoids another height-constrained Column.
  Future<void> _pickAppIcon(BuildContext context) async {
    final svc = AppIconService.instance;
    final picked = await showModalBottomSheet<AppIconStyle>(
      context: context,
      builder: (sheetCtx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final style in AppIconStyle.values)
                TvTile(
                  leading: SizedBox(
                    width: 34,
                    height: 34,
                    child: Image.asset(
                      switch (style) {
                        AppIconStyle.defaultIcon => 'assets/app_icon_dark.png',
                        AppIconStyle.markOnly => 'assets/app_icon_mark.png',
                        AppIconStyle.red => 'assets/app_icon_mark_red.png',
                        AppIconStyle.green => 'assets/app_icon_mark_green.png',
                        AppIconStyle.cyan => 'assets/app_icon_mark_cyan.png',
                      },
                      width: 34,
                      height: 34,
                      fit: BoxFit.contain,
                    ),
                  ),
                  title: Text(style.label),
                  subtitle: Text(style.description),
                  trailing: svc.style == style
                      ? const Icon(Icons.check, size: 20)
                      : null,
                  onTap: () => Navigator.pop(sheetCtx, style),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || picked == svc.style) return;
    final ok = await svc.apply(picked);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Icon updated to ${picked.label}. Your launcher may take a moment to refresh it.'
              : 'Could not change the icon on this device.',
        ),
      ),
    );
  }

  List<Widget> _layoutRows() => [
        ListenableBuilder(
          listenable: Listenable.merge([
            LayoutStore.instance,
            AccentStore.instance,
          ]),
          builder: (context, _) {
            final store = LayoutStore.instance;
            return Column(
              children: [
                TvTile(
                  leading: const Icon(Icons.density_medium),
                  title: const Text('Library view'),
                  subtitle: Text(_modeLabel(store.mode)),
                  onTap: () => _pickMode(context),
                ),
                TvTile(
                  leading: const Icon(Icons.photo_size_select_large),
                  title: const Text('Episode thumbnails'),
                  subtitle: Text(
                    _thumbSizeLabel(LayoutStore.instance.thumbSize),
                  ),
                  onTap: () => _pickThumbSize(context),
                ),
                // Competitor-gap #10: blur unwatched episodes' artwork and
                // withhold their overviews/stills, so a season list does not
                // hand away the ending.
                ListenableBuilder(
                  listenable: HideSpoilersStore.instance,
                  builder: (context, _) => SwitchListTile(
                    secondary: const Icon(Icons.visibility_off_outlined),
                    title: const Text('Hide spoilers'),
                    subtitle: const Text(
                      'Blur artwork and hide descriptions of episodes you '
                      'have not watched',
                    ),
                    value: HideSpoilersStore.instance.enabled,
                    onChanged: (v) => HideSpoilersStore.instance.setEnabled(v),
                  ),
                ),
                TvTile(
                  leading: const Icon(Icons.grid_on),
                  title: const Text('Items per row'),
                  subtitle: Text(_columnsLabel(store.columns)),
                  onTap: () => _pickColumns(context),
                ),
                // Self-contained: the value comes from the store, and the bus
                // rebuilds both this tile and the app theme when it changes.
                ValueListenableBuilder(
                  valueListenable: AppSettingsBus.instance,
                  builder: (context, _, _) => ListTile(
                    leading: const Icon(Icons.font_download),
                    title: const Text('Font'),
                    subtitle: Text(
                      FontStore.family ?? 'Platform default',
                    ),
                    trailing: FontStore.family == null
                        ? null
                        : const Icon(Icons.check, size: 20),
                    onTap: () => _pickFont(context),
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.palette_outlined),
                  title: const Text('Accent colour'),
                  subtitle: const Text('Buttons, highlights, player UI'),
                  trailing: Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      color: AccentStore.instance.accent.color,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white24),
                    ),
                  ),
                  onTap: () => _pickAccent(context),
                ),
                // Launcher icon (issue #23). TV has no launcher, so it is the
                // only platform excluded. iOS uses `setAlternateIconName`,
                // which is first-class there and needs no activity-alias.
                //
                // Gated as an ADDITIVE of the existing Pro unlock (which is
                // already anchored on Dolby Vision / HDR), NOT as a standalone
                // cosmetic paywall - a reviewer's first reaction to "pay to
                // change your icon" is a 2.3.x flag. Bundled, the cosmetics
                // ride along with a real feature instead of standing alone.
                //
                // Nothing new is sold: the gate reads the same `advanced`
                // boolean as every other one, so existing subscribers already
                // have it and get this immediately. Android is untouched -
                // `Entitlements.advanced` is unconditionally true there.
                if (!isTvMode(context))
                  ListenableBuilder(
                    listenable: AppIconService.instance,
                    builder: (context, _) {
                      final style = AppIconService.instance.style;
                      return TvTile(
                        leading: const Icon(Icons.apps),
                        title: const Text('App icon'),
                        subtitle: Text(
                          Entitlements.instance.isEntitled
                              ? style.description
                              : 'Included with Pro',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () async {
                          if (!await settingsGate(context)) return;
                          if (!context.mounted) return;
                          await _pickAppIcon(context);
                        },
                      );
                    },
                  ),
              ],
            );
          },
        ),
  ];

  @override
  Widget build(BuildContext context) {
    // Material 3's ExpansionTile paints its bottom divider from the ambient
    // dividerColor, which left a stray rule under this section. The section
    // header and the surrounding spacing already separate it, so drop it.
    if (bare) {
      // TV two-pane: the rows alone, no accordion header, so the Appearance
      // settings sit in the right pane like every other section's.
      return Column(children: _layoutRows());
    }
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
      leading: const Icon(Icons.palette_outlined),
      title: const Text('Appearance'),
      childrenPadding: const EdgeInsets.only(bottom: 8),
      children: _layoutRows(),
      ),
    );
  }
}

/// Searchable Google Fonts picker.
///
/// The catalog is large (~1900), so the list is lazy and filtered by a search
/// field. "Platform default" clears the choice. Each row previews its own
/// family, which is the whole point of the feature.
class _FontPickerSheet extends StatefulWidget {
  const _FontPickerSheet({required this.allFamilies});

  final List<String> allFamilies;

  @override
  State<_FontPickerSheet> createState() => _FontPickerSheetState();
}

class _FontPickerSheetState extends State<_FontPickerSheet> {
  String _query = '';

  /// The family rendered in its own typeface, falling back to the app font if
  /// the family is unknown or fails to load. Never throws: an unknown family
  /// would take the whole picker down mid-scroll.
  TextStyle _previewStyle(String name) {
    final base = Theme.of(context).textTheme.titleMedium ??
        const TextStyle(fontSize: 16);
    try {
      return GoogleFonts.getFont(
        name,
        fontSize: base.fontSize,
        fontWeight: FontWeight.w500,
        color: base.color,
      );
    } catch (_) {
      return base;
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final matches = q.isEmpty
        ? widget.allFamilies
        : widget.allFamilies.where((f) => f.toLowerCase().contains(q)).toList();

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      maxChildSize: 0.95,
      builder: (context, scrollController) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: TextField(
              autofocus: true,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Search fonts',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.restart_alt),
            title: const Text('Platform default'),
            trailing: FontStore.family == null
                ? const Icon(Icons.check, size: 20)
                : null,
            onTap: () => Navigator.of(context).pop(''),
          ),
          const Divider(height: 1),
          Expanded(
            child: matches.isEmpty
                ? const Center(child: Text('No font matches that name'))
                : ListView.builder(
                    controller: scrollController,
                    itemCount: matches.length,
                    itemBuilder: (context, i) {
                      final name = matches[i];
                      // Must go through google_fonts: it registers the real
                      // family (e.g. "Poppins_regular") and kicks off the
                      // load. A raw TextStyle(fontFamily: name) asks the
                      // engine for a family literally called "Poppins",
                      // which is never registered - so every row silently
                      // rendered in the default font and the list looked
                      // uniform. The subtitle stays in the app font so the
                      // family name is still readable while it downloads.
                      return ListTile(
                        title: Text(
                          name,
                          style: _previewStyle(name),
                        ),
                        subtitle: Text(
                          name,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        trailing: FontStore.family == name
                            ? const Icon(Icons.check, size: 20)
                            : null,
                        onTap: () => Navigator.of(context).pop(name),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// A single box divided into equal cells - one per metadata provider.
///
/// Not a row of separate chips and not a `SegmentedButton`. Both of those were
/// tried and both failed the same requirement: three options that read as ONE
/// control. Chips stagger to their own widths; a SegmentedButton lays out in a
/// single non-wrapping row and *clips* when they do not fit, which is how
/// "TheTVDB" got cut off.
///
/// This is one outlined rectangle with two internal dividers, so the cells are
/// equal by construction and always sit on one line. The selected cell is
/// filled; the dividers keep the group reading as a single unit.
class _ProviderTableBox extends StatelessWidget {
  const _ProviderTableBox({
    required this.choices,
    required this.selected,
    required this.labelOf,
    required this.onSelected,
  });

  final List<MetadataProviderChoice> choices;
  final MetadataProviderChoice selected;
  final String Function(MetadataProviderChoice) labelOf;
  final void Function(MetadataProviderChoice) onSelected;

  static const double _height = 44;
  static const double _radius = 8;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final outline = scheme.outlineVariant;

    return ClipRRect(
      borderRadius: BorderRadius.circular(_radius),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: outline),
          borderRadius: BorderRadius.circular(_radius),
        ),
        child: SizedBox(
          height: _height,
          child: Row(
            // stretch so the internal dividers span the full cell height.
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < choices.length; i++) ...[
                if (i > 0)
                  SizedBox(
                    width: 1,
                    child: ColoredBox(color: outline),
                  ),
                Expanded(
                  child: _ProviderCell(
                    key: ValueKey('providerCell-${choices[i].name}'),
                    label: labelOf(choices[i]),
                    selected: choices[i] == selected,
                    scheme: scheme,
                    textTheme: theme.textTheme,
                    onTap: () => onSelected(choices[i]),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// One cell of [_ProviderTableBox].
class _ProviderCell extends StatelessWidget {
  const _ProviderCell({
    super.key,
    required this.label,
    required this.selected,
    required this.scheme,
    required this.textTheme,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final ColorScheme scheme;
  final TextTheme textTheme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final foreground = selected ? scheme.onPrimary : scheme.onSurface;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        onTap: onTap,
        child: ColoredBox(
          color: selected ? scheme.primary : Colors.transparent,
          child: Center(
            // scaleDown rather than clip or ellipsise: the cells are fixed by
            // the row, so a long label at a large text scale must shrink
            // instead of being cut off.
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  style: textTheme.labelLarge?.copyWith(color: foreground),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
