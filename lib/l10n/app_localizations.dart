import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_es.dart';
import 'app_localizations_fr.dart';
import 'app_localizations_ru.dart';
import 'app_localizations_zh.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('es'),
    Locale('fr'),
    Locale('ru'),
    Locale('zh'),
  ];

  /// Cancel button
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get commonCancel;

  /// Save button
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get commonSave;

  /// Delete button
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get commonDelete;

  /// Remove button
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get commonRemove;

  /// Close button
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get commonClose;

  /// Retry button
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get commonRetry;

  /// Edit button
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get commonEdit;

  /// Search button/label
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get commonSearch;

  /// Test connection button
  ///
  /// In en, this message translates to:
  /// **'Test'**
  String get commonTest;

  /// Disabled/off state
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get commonOff;

  /// Reset to defaults
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get commonReset;

  /// Clear action
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get commonClear;

  /// Network discovery button
  ///
  /// In en, this message translates to:
  /// **'Discover'**
  String get commonDiscover;

  /// Refresh/reload button
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get commonRefresh;

  /// Retry a failed operation
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get commonRetryAction;

  /// Empty state message
  ///
  /// In en, this message translates to:
  /// **'Nothing here'**
  String get commonNothingHere;

  /// Empty list message
  ///
  /// In en, this message translates to:
  /// **'Nothing yet'**
  String get commonNothingYet;

  /// Generic error message
  ///
  /// In en, this message translates to:
  /// **'Something went wrong'**
  String get commonSomethingWentWrong;

  /// No search results
  ///
  /// In en, this message translates to:
  /// **'No results'**
  String get commonNoResults;

  /// Test server connection button
  ///
  /// In en, this message translates to:
  /// **'Test'**
  String get commonTestConnection;

  /// App name shown in launcher and headers
  ///
  /// In en, this message translates to:
  /// **'DreamPlayer'**
  String get appTitle;

  /// Bottom nav tab label
  ///
  /// In en, this message translates to:
  /// **'Library'**
  String get navLibrary;

  /// Bottom nav tab label
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get navSettings;

  /// Toast message when back is pressed once
  ///
  /// In en, this message translates to:
  /// **'Press back again to exit'**
  String get pressBackToExit;

  /// Section header for resume list
  ///
  /// In en, this message translates to:
  /// **'Continue watching'**
  String get homeContinueWatching;

  /// Section header for user library folders
  ///
  /// In en, this message translates to:
  /// **'Your library'**
  String get homeYourLibrary;

  /// FAB menu label
  ///
  /// In en, this message translates to:
  /// **'Add a source'**
  String get homeAddSource;

  /// Menu item to add a local folder
  ///
  /// In en, this message translates to:
  /// **'Add folder to library'**
  String get homeAddFolder;

  /// Menu item for local file browser
  ///
  /// In en, this message translates to:
  /// **'Internal storage'**
  String get homeInternalStorage;

  /// Subtitle for internal storage menu item
  ///
  /// In en, this message translates to:
  /// **'Browse files on this device'**
  String get homeBrowseFiles;

  /// Expansion tile header for network options
  ///
  /// In en, this message translates to:
  /// **'Network sources'**
  String get homeNetworkSources;

  /// Empty library state
  ///
  /// In en, this message translates to:
  /// **'No folders yet. Use the buttons above to add one.'**
  String get homeNoFolders;

  /// Empty continue-watching state
  ///
  /// In en, this message translates to:
  /// **'Videos you play will appear here.'**
  String get homeNoVideos;

  /// Authorization dialog title
  ///
  /// In en, this message translates to:
  /// **'Authorization'**
  String get homeAuthorization;

  /// Error when SAF picker times out
  ///
  /// In en, this message translates to:
  /// **'The folder picker timed out. Please try again.'**
  String get homeFolderPickerTimeout;

  /// Error when folder picker fails
  ///
  /// In en, this message translates to:
  /// **'Could not pick a folder'**
  String get homeCouldNotPickFolder;

  /// Dialog title for removing library folder
  ///
  /// In en, this message translates to:
  /// **'Remove from library?'**
  String get homeRemoveFromLibrary;

  /// Dialog body for library removal
  ///
  /// In en, this message translates to:
  /// **'The files stay on your device.'**
  String get homeFilesStayOnDevice;

  /// Dialog title for removing continue-watching entry
  ///
  /// In en, this message translates to:
  /// **'Remove from Continue watching?'**
  String get homeRemoveFromContinue;

  /// Section header for active downloads in drawer
  ///
  /// In en, this message translates to:
  /// **'Downloading'**
  String get homeDownloading;

  /// Section header for completed downloads in drawer
  ///
  /// In en, this message translates to:
  /// **'Downloads'**
  String get homeDownloads;

  /// Empty downloads state
  ///
  /// In en, this message translates to:
  /// **'No downloads yet'**
  String get homeNoDownloads;

  /// No finished downloads in drawer
  ///
  /// In en, this message translates to:
  /// **'No completed downloads'**
  String get homeNoCompletedDownloads;

  /// Download status label
  ///
  /// In en, this message translates to:
  /// **'Cancelled'**
  String get homeCancelled;

  /// Download status label
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get homeFailed;

  /// Dialog title for removing a download
  ///
  /// In en, this message translates to:
  /// **'Remove download?'**
  String get homeRemoveDownload;

  /// Menu item to play a direct URL
  ///
  /// In en, this message translates to:
  /// **'Play URL'**
  String get homePlayUrl;

  /// Subtitle for Play URL menu item
  ///
  /// In en, this message translates to:
  /// **'Stream a direct video link'**
  String get homeStreamLink;

  /// Text field label for URL input
  ///
  /// In en, this message translates to:
  /// **'Video URL'**
  String get homeVideoUrl;

  /// Validation error for URL input
  ///
  /// In en, this message translates to:
  /// **'Enter a valid http(s) URL'**
  String get homeEnterValidUrl;

  /// Error opening a URL
  ///
  /// In en, this message translates to:
  /// **'Could not open this link'**
  String get homeCouldNotOpenLink;

  /// Menu item for WebDAV
  ///
  /// In en, this message translates to:
  /// **'Add a WebDAV server'**
  String get homeAddWebdavServer;

  /// Subtitle for FTP menu item
  ///
  /// In en, this message translates to:
  /// **'FTP or SFTP file server'**
  String get homeFtpOrSftp;

  /// Subtitle for Jellyfin menu item
  ///
  /// In en, this message translates to:
  /// **'Jellyfin / Emby media server'**
  String get homeJellyfinServer;

  /// Subtitle for DLNA menu item
  ///
  /// In en, this message translates to:
  /// **'UPnP / DLNA servers on this network'**
  String get homeUpnpDlna;

  /// Menu item for SMB shares
  ///
  /// In en, this message translates to:
  /// **'SMB / NAS'**
  String get homeSmbNas;

  /// Subtitle for SMB menu item on Android
  ///
  /// In en, this message translates to:
  /// **'SMB shares on the local network'**
  String get homeSmbShares;

  /// Subtitle for SMB on iOS via Files
  ///
  /// In en, this message translates to:
  /// **'SMB via the Files app'**
  String get homeSmbViaFiles;

  /// Shown on unsupported platforms
  ///
  /// In en, this message translates to:
  /// **'Playback is not yet supported on this platform.'**
  String get playerNotSupported;

  /// Error when no URI/path
  ///
  /// In en, this message translates to:
  /// **'No video source provided.'**
  String get playerNoSource;

  /// Error when source can't play
  ///
  /// In en, this message translates to:
  /// **'No playable source for this video.'**
  String get playerNoPlayable;

  /// Error when mpv can't open SMB
  ///
  /// In en, this message translates to:
  /// **'Could not stream this SMB file through the fallback engine.'**
  String get playerSmbStreamError;

  /// Error when controller disposed early
  ///
  /// In en, this message translates to:
  /// **'Video controller lost before surface attach.'**
  String get playerControllerLost;

  /// Audio track picker title
  ///
  /// In en, this message translates to:
  /// **'Audio tracks'**
  String get playerAudioTracks;

  /// No audio tracks available
  ///
  /// In en, this message translates to:
  /// **'No audio tracks found'**
  String get playerNoAudioTracks;

  /// Subtitle picker section title
  ///
  /// In en, this message translates to:
  /// **'Subtitles'**
  String get playerSubtitles;

  /// No subtitle tracks available
  ///
  /// In en, this message translates to:
  /// **'No subtitles found in this video'**
  String get playerNoSubtitles;

  /// Button to search OpenSubtitles
  ///
  /// In en, this message translates to:
  /// **'Search online subtitles…'**
  String get playerSearchOnlineSubs;

  /// Button to load external subtitle file
  ///
  /// In en, this message translates to:
  /// **'Load subtitle file…'**
  String get playerLoadSubtitleFile;

  /// Info sheet row label
  ///
  /// In en, this message translates to:
  /// **'Title'**
  String get playerTitle;

  /// Info sheet row label
  ///
  /// In en, this message translates to:
  /// **'Source'**
  String get playerSource;

  /// Info sheet row label
  ///
  /// In en, this message translates to:
  /// **'URL'**
  String get playerUrl;

  /// Info sheet row label
  ///
  /// In en, this message translates to:
  /// **'File size'**
  String get playerFileSize;

  /// Button to open video info sheet
  ///
  /// In en, this message translates to:
  /// **'Video info'**
  String get playerVideoInfo;

  /// Button to open the audio info sheet
  ///
  /// In en, this message translates to:
  /// **'Audio info'**
  String get playerAudioInfo;

  /// Info sheet row label
  ///
  /// In en, this message translates to:
  /// **'Resolution'**
  String get playerResolution;

  /// Info sheet row label
  ///
  /// In en, this message translates to:
  /// **'Decoder'**
  String get playerDecoder;

  /// Audio channels label
  ///
  /// In en, this message translates to:
  /// **'Audio ch.'**
  String get playerAudioCh;

  /// Info sheet row label for server transcoding
  ///
  /// In en, this message translates to:
  /// **'Stream'**
  String get playerStream;

  /// Shown when server is transcoding
  ///
  /// In en, this message translates to:
  /// **'Server transcoding'**
  String get playerServerTranscoding;

  /// Info sheet row label
  ///
  /// In en, this message translates to:
  /// **'Spatial audio'**
  String get playerSpatialAudio;

  /// Info sheet row label
  ///
  /// In en, this message translates to:
  /// **'Volume boost'**
  String get playerVolumeBoost;

  /// Info sheet row label
  ///
  /// In en, this message translates to:
  /// **'Night mode'**
  String get playerNightMode;

  /// Info sheet row label
  ///
  /// In en, this message translates to:
  /// **'Bass boost'**
  String get playerBassBoost;

  /// Playback speed info label
  ///
  /// In en, this message translates to:
  /// **'Speed'**
  String get playerSpeed;

  /// Chapters section label
  ///
  /// In en, this message translates to:
  /// **'Chapters'**
  String get playerChapters;

  /// Aspect ratio picker title
  ///
  /// In en, this message translates to:
  /// **'Aspect ratio'**
  String get playerAspectRatio;

  /// Speed picker title
  ///
  /// In en, this message translates to:
  /// **'Playback speed'**
  String get playerPlaybackSpeed;

  /// ⋮ sheet section header
  ///
  /// In en, this message translates to:
  /// **'Playback settings'**
  String get playerPlaybackSettings;

  /// Repeat and shuffle section title
  ///
  /// In en, this message translates to:
  /// **'Repeat & shuffle'**
  String get playerRepeatShuffle;

  /// Shuffle toggle label
  ///
  /// In en, this message translates to:
  /// **'Shuffle'**
  String get playerShuffle;

  /// Shuffle subtitle
  ///
  /// In en, this message translates to:
  /// **'Random order inside the folder'**
  String get playerShuffleDesc;

  /// Sleep timer section title
  ///
  /// In en, this message translates to:
  /// **'Sleep timer'**
  String get playerSleepTimer;

  /// Sleep timer option
  ///
  /// In en, this message translates to:
  /// **'End of current video'**
  String get playerSleepEndOfVideo;

  /// Audio delay section title
  ///
  /// In en, this message translates to:
  /// **'Audio delay'**
  String get playerAudioDelay;

  /// Subtitle settings button
  ///
  /// In en, this message translates to:
  /// **'Subtitle settings'**
  String get playerSubtitleSettings;

  /// Subtitle settings subtitle
  ///
  /// In en, this message translates to:
  /// **'Size, color, background, delay'**
  String get playerSubtitleSettingsDesc;

  /// Decoder picker title
  ///
  /// In en, this message translates to:
  /// **'Video decoder'**
  String get playerVideoDecoder;

  /// Hardware-only decoder option
  ///
  /// In en, this message translates to:
  /// **'Force hardware decoders'**
  String get playerDecoderHw;

  /// Software decoder option
  ///
  /// In en, this message translates to:
  /// **'Prefer software decoders'**
  String get playerDecoderSw;

  /// Auto decoder option
  ///
  /// In en, this message translates to:
  /// **'Automatic (recommended)'**
  String get playerDecoderAuto;

  /// Subtitle under decoder picker
  ///
  /// In en, this message translates to:
  /// **'Reopens at same position to switch decoder.'**
  String get playerDecoderReopen;

  /// Volume boost section title
  ///
  /// In en, this message translates to:
  /// **'Volume Boost'**
  String get playerVolumeBoostTitle;

  /// Bass boost section title
  ///
  /// In en, this message translates to:
  /// **'Bass Boost'**
  String get playerBassBoostTitle;

  /// Bass boost level
  ///
  /// In en, this message translates to:
  /// **'Low'**
  String get playerBassLow;

  /// Bass boost level
  ///
  /// In en, this message translates to:
  /// **'Medium'**
  String get playerBassMedium;

  /// Bass boost level
  ///
  /// In en, this message translates to:
  /// **'High'**
  String get playerBassHigh;

  /// Night mode section title
  ///
  /// In en, this message translates to:
  /// **'Night Mode'**
  String get playerNightModeTitle;

  /// Auto-play toggle label
  ///
  /// In en, this message translates to:
  /// **'Auto-play next'**
  String get playerAutoPlayNext;

  /// Auto-play subtitle
  ///
  /// In en, this message translates to:
  /// **'Play the next episode when one ends'**
  String get playerAutoPlayNextDesc;

  /// Subtitle delay slider label
  ///
  /// In en, this message translates to:
  /// **'Subtitle delay'**
  String get playerSubtitleDelay;

  /// Download button in ⋮ sheet
  ///
  /// In en, this message translates to:
  /// **'Download to device'**
  String get playerDownloadToDevice;

  /// External player handoff button
  ///
  /// In en, this message translates to:
  /// **'Open in external player'**
  String get playerOpenExternal;

  /// Empty folder state
  ///
  /// In en, this message translates to:
  /// **'No videos or folders here'**
  String get playerNoVideoInFolder;

  /// Fallback engine button on error surface
  ///
  /// In en, this message translates to:
  /// **'Try with MPV'**
  String get playerTryMpv;

  /// Replay from start button
  ///
  /// In en, this message translates to:
  /// **'Watch from beginning'**
  String get playerWatchBeginning;

  /// Replay from start via MPV
  ///
  /// In en, this message translates to:
  /// **'Watch from beginning (MPV)'**
  String get playerWatchBeginningMpv;

  /// Play via MPV engine button
  ///
  /// In en, this message translates to:
  /// **'Play with MPV'**
  String get playerPlayWithMpv;

  /// Chapter count label
  ///
  /// In en, this message translates to:
  /// **'{count} chapters'**
  String playerChapterN(int count);

  /// Current position label
  ///
  /// In en, this message translates to:
  /// **'Pos: {position}'**
  String playerPosition(String position);

  /// Volume multiplier display
  ///
  /// In en, this message translates to:
  /// **'{level}×'**
  String playerVolumeLevel(String level);

  /// Source badge label
  ///
  /// In en, this message translates to:
  /// **'Jellyfin'**
  String get sourceJellyfin;

  /// Source badge label
  ///
  /// In en, this message translates to:
  /// **'Jellyfin (HTTP)'**
  String get sourceJellyfinHttp;

  /// Source badge label
  ///
  /// In en, this message translates to:
  /// **'Network (HTTP)'**
  String get sourceNetworkHttp;

  /// Source badge label
  ///
  /// In en, this message translates to:
  /// **'WebDAV'**
  String get sourceWebdav;

  /// Source badge label
  ///
  /// In en, this message translates to:
  /// **'Local file'**
  String get sourceLocalFile;

  /// Source badge label
  ///
  /// In en, this message translates to:
  /// **'Document (SAF)'**
  String get sourceDocumentSaf;

  /// Source badge label
  ///
  /// In en, this message translates to:
  /// **'FTP/SFTP'**
  String get sourceFtpSftp;

  /// Source badge label
  ///
  /// In en, this message translates to:
  /// **'SMB'**
  String get sourceSmb;

  /// Source badge label
  ///
  /// In en, this message translates to:
  /// **'App asset'**
  String get sourceAppAsset;

  /// Transcoding badge
  ///
  /// In en, this message translates to:
  /// **'Transcoding'**
  String get sourceTranscoding;

  /// Software decode chip
  ///
  /// In en, this message translates to:
  /// **'SW decode'**
  String get sourceSwDecode;

  /// Hardware decode chip
  ///
  /// In en, this message translates to:
  /// **'HW decode'**
  String get sourceHwDecode;

  /// Auto hardware decode chip
  ///
  /// In en, this message translates to:
  /// **'HW decode (auto)'**
  String get sourceHwDecodeAuto;

  /// Settings section header
  ///
  /// In en, this message translates to:
  /// **'Player'**
  String get settingsPlayer;

  /// Settings section header
  ///
  /// In en, this message translates to:
  /// **'Audio'**
  String get settingsAudio;

  /// Settings section header
  ///
  /// In en, this message translates to:
  /// **'Storage'**
  String get settingsStorage;

  /// Settings section header
  ///
  /// In en, this message translates to:
  /// **'Metadata'**
  String get settingsMetadata;

  /// Settings section header
  ///
  /// In en, this message translates to:
  /// **'Subtitles'**
  String get settingsSubtitles;

  /// Settings section header
  ///
  /// In en, this message translates to:
  /// **'About'**
  String get settingsAbout;

  /// Settings section header
  ///
  /// In en, this message translates to:
  /// **'Support'**
  String get settingsSupport;

  /// Toggle for mpv surround-to-stereo downmix normalization
  ///
  /// In en, this message translates to:
  /// **'Normalize MPV downmix'**
  String get settingsMpvNormalizeDownmix;

  /// MPV downmix normalization subtitle
  ///
  /// In en, this message translates to:
  /// **'Avoid distortion when MPV mixes to stereo'**
  String get settingsMpvNormalizeDownmixDesc;

  /// Toggle for swipe brightness/volume
  ///
  /// In en, this message translates to:
  /// **'Swipe gestures'**
  String get settingsSwipeGestures;

  /// Swipe gestures subtitle
  ///
  /// In en, this message translates to:
  /// **'Left side: brightness · Right: volume'**
  String get settingsSwipeDesc;

  /// PiP toggle label
  ///
  /// In en, this message translates to:
  /// **'Picture-in-picture'**
  String get settingsPip;

  /// PiP subtitle
  ///
  /// In en, this message translates to:
  /// **'Keep playing in a floating window'**
  String get settingsPipDesc;

  /// Keep-screen-on toggle label
  ///
  /// In en, this message translates to:
  /// **'Keep screen on while playing'**
  String get settingsKeepScreenOn;

  /// Keep-screen-on subtitle
  ///
  /// In en, this message translates to:
  /// **'Prevents the screen from auto-locking while the player is open'**
  String get settingsKeepScreenOnDesc;

  /// Default playback engine setting
  ///
  /// In en, this message translates to:
  /// **'Default playback engine'**
  String get settingsDefaultEngine;

  /// Auto engine subtitle
  ///
  /// In en, this message translates to:
  /// **'Start with Media3, auto-fallback to libmpv if it fails'**
  String get settingsEngineAutoDesc;

  /// Media3 engine subtitle
  ///
  /// In en, this message translates to:
  /// **'Hardware-accelerated, supports Dolby Vision / HDR'**
  String get settingsEngineMedia3Desc;

  /// libmpv engine subtitle
  ///
  /// In en, this message translates to:
  /// **'Software-first, handles more codecs (SDR only)'**
  String get settingsEngineMpvDesc;

  /// Ask-every-time engine subtitle
  ///
  /// In en, this message translates to:
  /// **'Show both options on every video'**
  String get settingsEngineAskDesc;

  /// libmpv HDR presentation mode picker label
  ///
  /// In en, this message translates to:
  /// **'HDR tone-map (MPV)'**
  String get settingsToneMapMode;

  /// SDR tone-map mode subtitle
  ///
  /// In en, this message translates to:
  /// **'Convert HDR/DV to SDR in-engine (libplacebo)'**
  String get settingsToneMapSdrDesc;

  /// Native HDR mode subtitle
  ///
  /// In en, this message translates to:
  /// **'Pass HDR colorspace through to the display'**
  String get settingsToneMapNativeDesc;

  /// Linear HDR mode subtitle
  ///
  /// In en, this message translates to:
  /// **'Lift the picture into HDR range (no Dolby Vision)'**
  String get settingsToneMapLinearDesc;

  /// BT.2020 wide-gamut mode subtitle
  ///
  /// In en, this message translates to:
  /// **'Wide-gamut tone-map with hdr-toys (needs libplacebo)'**
  String get settingsToneMapBt2020Desc;

  /// BT.2100 HLG mode subtitle
  ///
  /// In en, this message translates to:
  /// **'Tone-map HLG with hdr-toys (needs libplacebo)'**
  String get settingsToneMapHlgDesc;

  /// BT.2100 PQ (HDR10) mode subtitle
  ///
  /// In en, this message translates to:
  /// **'Tone-map HDR10 with hdr-toys (needs libplacebo)'**
  String get settingsToneMapPqDesc;

  /// libmpv frame interpolation picker label
  ///
  /// In en, this message translates to:
  /// **'Frame interpolation (MPV)'**
  String get settingsMpvInterpolation;

  /// Frame interpolation subtitle
  ///
  /// In en, this message translates to:
  /// **'Generate extra frames for smoother motion'**
  String get settingsMpvInterpolationDesc;

  /// Frame interpolation off label
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get settingsMpvInterpolationOff;

  /// Frame interpolation target frame rate header
  ///
  /// In en, this message translates to:
  /// **'Target frame rate'**
  String get settingsMpvInterpolationTarget;

  /// Frame interpolation quality header
  ///
  /// In en, this message translates to:
  /// **'Interpolation quality'**
  String get settingsMpvInterpolationQuality;

  /// Sharp interpolation filter label
  ///
  /// In en, this message translates to:
  /// **'Sharp (SmoothMotion)'**
  String get settingsMpvInterpolationQualitySharp;

  /// Balanced interpolation filter label
  ///
  /// In en, this message translates to:
  /// **'Balanced'**
  String get settingsMpvInterpolationQualityBalanced;

  /// Smooth interpolation filter label
  ///
  /// In en, this message translates to:
  /// **'Smooth'**
  String get settingsMpvInterpolationQualitySmooth;

  /// Target frame rate value label
  ///
  /// In en, this message translates to:
  /// **'{fps} fps'**
  String settingsMpvInterpolationFps(int fps);

  /// Frame interpolation footnote
  ///
  /// In en, this message translates to:
  /// **'Applies to the MPV engine from the next video. Media3 cannot interpolate frames.'**
  String get settingsMpvInterpolationNote;

  /// Auto-play toggle label
  ///
  /// In en, this message translates to:
  /// **'Auto-play next episode'**
  String get settingsAutoPlayNext;

  /// Auto play next description
  ///
  /// In en, this message translates to:
  /// **'Play the next episode when one ends'**
  String get settingsAutoPlayNextDesc;

  /// Badge toggle label
  ///
  /// In en, this message translates to:
  /// **'On-screen badges'**
  String get settingsOnScreenBadges;

  /// Badges subtitle
  ///
  /// In en, this message translates to:
  /// **'Format chips while playing'**
  String get settingsBadgesDesc;

  /// Badge options title
  ///
  /// In en, this message translates to:
  /// **'Badge options'**
  String get settingsBadgeOptions;

  /// Badge dialog subtitle
  ///
  /// In en, this message translates to:
  /// **'Choose which chips to show'**
  String get settingsChooseBadges;

  /// Badge option label
  ///
  /// In en, this message translates to:
  /// **'Format'**
  String get settingsBadgeFormat;

  /// Badge option label
  ///
  /// In en, this message translates to:
  /// **'Audio codec'**
  String get settingsBadgeAudioCodec;

  /// Badge option label
  ///
  /// In en, this message translates to:
  /// **'Video codec'**
  String get settingsBadgeVideoCodec;

  /// Badge option subtitle
  ///
  /// In en, this message translates to:
  /// **'HEVC / H.264 / AV1'**
  String get settingsBadgeVideoCodecDesc;

  /// Badge option label
  ///
  /// In en, this message translates to:
  /// **'Resolution'**
  String get settingsBadgeResolution;

  /// Badge option label
  ///
  /// In en, this message translates to:
  /// **'Playback'**
  String get settingsBadgePlayback;

  /// Badge option label
  ///
  /// In en, this message translates to:
  /// **'Spatial audio'**
  String get settingsBadgeSpatialAudio;

  /// Badge option label
  ///
  /// In en, this message translates to:
  /// **'Server transcoding'**
  String get settingsBadgeTranscoding;

  /// Badge option label
  ///
  /// In en, this message translates to:
  /// **'Decoder'**
  String get settingsBadgeDecoder;

  /// Badge option subtitle
  ///
  /// In en, this message translates to:
  /// **'HW / SW / auto'**
  String get settingsBadgeDecoderDesc;

  /// Volume boost section title
  ///
  /// In en, this message translates to:
  /// **'Volume Boost'**
  String get settingsVolumeBoost;

  /// Night mode section title
  ///
  /// In en, this message translates to:
  /// **'Night Mode'**
  String get settingsNightMode;

  /// Night mode subtitle
  ///
  /// In en, this message translates to:
  /// **'Compresses quiet audio'**
  String get settingsNightModeDesc;

  /// Settings → Audio: switch that folds 5.1/7.1 audio into stereo.
  ///
  /// In en, this message translates to:
  /// **'Downmix to stereo'**
  String get settingsAudioDownmix;

  /// Subtitle of the downmix-to-stereo switch in Settings → Audio.
  ///
  /// In en, this message translates to:
  /// **'Fold 5.1/7.1 into 2.0 for stereo speakers; ignored on HDMI passthrough.'**
  String get settingsAudioDownmixDesc;

  /// Spatial audio section title
  ///
  /// In en, this message translates to:
  /// **'Spatial audio'**
  String get settingsSpatialAudio;

  /// Spatial audio subtitle
  ///
  /// In en, this message translates to:
  /// **'Premium - spatial sound on AirPods Pro and other compatible devices'**
  String get settingsSpatialAudioDesc;

  /// Decoder picker label
  ///
  /// In en, this message translates to:
  /// **'Video decoder'**
  String get settingsVideoDecoder;

  /// Hardware-only option
  ///
  /// In en, this message translates to:
  /// **'Force hardware decoders'**
  String get settingsDecoderHw;

  /// Software option
  ///
  /// In en, this message translates to:
  /// **'Prefer software decoders'**
  String get settingsDecoderSw;

  /// Auto option
  ///
  /// In en, this message translates to:
  /// **'Let the system choose (recommended)'**
  String get settingsDecoderAuto;

  /// Subtitle under decoder picker
  ///
  /// In en, this message translates to:
  /// **'Takes effect on next video'**
  String get settingsDecoderReopen;

  /// Hardware SDR tone-mapping toggle label
  ///
  /// In en, this message translates to:
  /// **'Hardware SDR tone-mapping'**
  String get settingsHwSdrToneMap;

  /// Hardware SDR tone-mapping toggle subtitle
  ///
  /// In en, this message translates to:
  /// **'Convert HDR/Dolby Vision to SDR in hardware - no real HDR on the panel.'**
  String get settingsHwSdrToneMapDesc;

  /// TMDB key input label
  ///
  /// In en, this message translates to:
  /// **'TMDB API key'**
  String get settingsTmdbKey;

  /// Text field hint
  ///
  /// In en, this message translates to:
  /// **'API key (v3 auth)'**
  String get settingsApiKeyHint;

  /// Validation error
  ///
  /// In en, this message translates to:
  /// **'Key must be 32 characters'**
  String get settingsKeyMustBe32;

  /// Clear cache button
  ///
  /// In en, this message translates to:
  /// **'Clear cache'**
  String get settingsClearCache;

  /// Cache clear confirmation dialog
  ///
  /// In en, this message translates to:
  /// **'Clear cache?'**
  String get settingsClearCacheTitle;

  /// Cache cleared snackbar
  ///
  /// In en, this message translates to:
  /// **'Cache cleared'**
  String get settingsCacheCleared;

  /// Cache cleared subtitle
  ///
  /// In en, this message translates to:
  /// **'Cached images and temporary files cleared'**
  String get settingsCacheClearedDesc;

  /// Button to view licenses
  ///
  /// In en, this message translates to:
  /// **'Open-source licenses'**
  String get settingsOpenLicenses;

  /// License section subtitle
  ///
  /// In en, this message translates to:
  /// **'GNU GPL v3.0 and third-party notices'**
  String get settingsGplNotices;

  /// Engine label in About section
  ///
  /// In en, this message translates to:
  /// **'Engine'**
  String get settingsEngine;

  /// Version label in About section
  ///
  /// In en, this message translates to:
  /// **'Version'**
  String get settingsVersion;

  /// FAQ section header
  ///
  /// In en, this message translates to:
  /// **'FAQ'**
  String get settingsFaq;

  /// FAQ question
  ///
  /// In en, this message translates to:
  /// **'Which playback engine should I use?'**
  String get settingsFaqEngine;

  /// FAQ answer
  ///
  /// In en, this message translates to:
  /// **'Use Media3 unless a specific file fails to play, in which case try MPV as a fallback.'**
  String get settingsFaqEngineAnswer;

  /// FAQ question
  ///
  /// In en, this message translates to:
  /// **'How do I refresh network share listings?'**
  String get settingsFaqRefresh;

  /// FAQ answer
  ///
  /// In en, this message translates to:
  /// **'Pull down on any folder listing in SMB, WebDAV, FTP, DLNA, or Jellyfin to refresh.'**
  String get settingsFaqRefreshAnswer;

  /// FAQ question
  ///
  /// In en, this message translates to:
  /// **'How should I name my files for TMDB metadata?'**
  String get settingsFaqTmdb;

  /// FAQ answer
  ///
  /// In en, this message translates to:
  /// **'DreamPlayer tries to match filenames against The Movie Database (TMDB) to fetch posters, titles, ratings, and more. Name files like \'Movie.Name.2024.1080p.mkv\' for best results.'**
  String get settingsFaqTmdbAnswer;

  /// SIMKL sync button
  ///
  /// In en, this message translates to:
  /// **'Sync now'**
  String get settingsSimklSync;

  /// SIMKL disconnect button
  ///
  /// In en, this message translates to:
  /// **'Disconnect SIMKL'**
  String get settingsSimklDisconnect;

  /// SIMKL disconnect subtitle
  ///
  /// In en, this message translates to:
  /// **'Sign out and stop syncing'**
  String get settingsSimklDisconnectDesc;

  /// SIMKL connect button
  ///
  /// In en, this message translates to:
  /// **'Connect SIMKL'**
  String get settingsSimklConnect;

  /// SIMKL not set up
  ///
  /// In en, this message translates to:
  /// **'SIMKL not configured'**
  String get settingsSimklNotConfigured;

  /// Error when not signed in
  ///
  /// In en, this message translates to:
  /// **'Sign in to SIMKL first'**
  String get settingsSimklSignInFirst;

  /// SIMKL sync description
  ///
  /// In en, this message translates to:
  /// **'Sync watched history with simkl.com (free unlimited)'**
  String get settingsSyncWatched;

  /// SIMKL auth instruction
  ///
  /// In en, this message translates to:
  /// **'Go to the address below and enter this code:'**
  String get settingsGoToAddress;

  /// SIMKL auth waiting state
  ///
  /// In en, this message translates to:
  /// **'Waiting for authorization…'**
  String get settingsWaitingAuth;

  /// SIMKL connected state
  ///
  /// In en, this message translates to:
  /// **'Connected!'**
  String get settingsConnected;

  /// OpenSubtitles section header
  ///
  /// In en, this message translates to:
  /// **'OpenSubtitles'**
  String get settingsOpenSubtitles;

  /// Subtitle reading language setting
  ///
  /// In en, this message translates to:
  /// **'Subtitle reading language'**
  String get settingsSubReadingLang;

  /// Subtitle download language setting
  ///
  /// In en, this message translates to:
  /// **'Subtitle download language'**
  String get settingsSubDownloadLang;

  /// Subtitle encoding setting
  ///
  /// In en, this message translates to:
  /// **'Subtitle encoding'**
  String get settingsSubEncoding;

  /// Auto-fetch toggle label
  ///
  /// In en, this message translates to:
  /// **'Auto-fetch subtitles'**
  String get settingsAutoFetchSubs;

  /// Auto-fetch subtitle
  ///
  /// In en, this message translates to:
  /// **'Download best match when no subtitles found'**
  String get settingsAutoFetchDesc;

  /// Audio passthrough toggle
  ///
  /// In en, this message translates to:
  /// **'Audio passthrough'**
  String get settingsAudioPassthrough;

  /// OpenSubtitles login dialog title
  ///
  /// In en, this message translates to:
  /// **'OpenSubtitles sign in'**
  String get settingsOpenSubtitlesSignIn;

  /// Username field label
  ///
  /// In en, this message translates to:
  /// **'Username'**
  String get settingsUsername;

  /// Password field label
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get settingsPassword;

  /// Resume button label
  ///
  /// In en, this message translates to:
  /// **'Resume from {time}'**
  String detailsResumeFrom(String time);

  /// Play button
  ///
  /// In en, this message translates to:
  /// **'Play'**
  String get detailsPlay;

  /// Play with engine suffix
  ///
  /// In en, this message translates to:
  /// **'Play{engineSuffix}'**
  String detailsPlayEngine(String engineSuffix);

  /// Replay from start
  ///
  /// In en, this message translates to:
  /// **'Watch from beginning'**
  String get detailsWatchBeginning;

  /// Manual TMDB search button
  ///
  /// In en, this message translates to:
  /// **'Find on TMDB'**
  String get detailsFindOnTmdb;

  /// Open info/search dialog
  ///
  /// In en, this message translates to:
  /// **'Get Info'**
  String get detailsGetInfo;

  /// No TMDB match state
  ///
  /// In en, this message translates to:
  /// **'No metadata loaded'**
  String get detailsNoMetadata;

  /// Re-search TMDB button
  ///
  /// In en, this message translates to:
  /// **'Fix match'**
  String get detailsFixMatch;

  /// Clear TMDB match button
  ///
  /// In en, this message translates to:
  /// **'Remove info'**
  String get detailsRemoveInfo;

  /// Overview section header
  ///
  /// In en, this message translates to:
  /// **'Overview'**
  String get detailsOverview;

  /// Episode overview header
  ///
  /// In en, this message translates to:
  /// **'Episode overview'**
  String get detailsEpisodeOverview;

  /// Cast section header
  ///
  /// In en, this message translates to:
  /// **'Cast'**
  String get detailsCast;

  /// Episode cast header
  ///
  /// In en, this message translates to:
  /// **'Episode cast'**
  String get detailsEpisodeCast;

  /// Guest stars header
  ///
  /// In en, this message translates to:
  /// **'Guest stars'**
  String get detailsGuestStars;

  /// Episodes section header
  ///
  /// In en, this message translates to:
  /// **'Episodes'**
  String get detailsEpisodes;

  /// Stills gallery header
  ///
  /// In en, this message translates to:
  /// **'Stills'**
  String get detailsStills;

  /// Trailers section header
  ///
  /// In en, this message translates to:
  /// **'Trailers'**
  String get detailsTrailers;

  /// Subtitles card title
  ///
  /// In en, this message translates to:
  /// **'Subtitles'**
  String get detailsSubtitles;

  /// Subtitle search button
  ///
  /// In en, this message translates to:
  /// **'Search subtitles online'**
  String get detailsSearchSubsOnline;

  /// File info card title
  ///
  /// In en, this message translates to:
  /// **'File info'**
  String get detailsFileInfo;

  /// Loading state while probing
  ///
  /// In en, this message translates to:
  /// **'Probing file…'**
  String get detailsProbingFile;

  /// Download button in details
  ///
  /// In en, this message translates to:
  /// **'Download to device'**
  String get detailsDownloadToDevice;

  /// Download complete label
  ///
  /// In en, this message translates to:
  /// **'Downloaded'**
  String get detailsDownloaded;

  /// Search field hint in Fix match dialog
  ///
  /// In en, this message translates to:
  /// **'Search title'**
  String get detailsSearchTitle;

  /// Media type badge
  ///
  /// In en, this message translates to:
  /// **'TV Series'**
  String get detailsTvSeries;

  /// Media type badge
  ///
  /// In en, this message translates to:
  /// **'Movie'**
  String get detailsMovie;

  /// TMDB search error
  ///
  /// In en, this message translates to:
  /// **'Search is unavailable right now. Try again in a moment.'**
  String get detailsSearchUnavailable;

  /// TMDB search error
  ///
  /// In en, this message translates to:
  /// **'Search failed. Try again in a moment.'**
  String get detailsSearchFailed;

  /// No TMDB results
  ///
  /// In en, this message translates to:
  /// **'No results. Try a different title.'**
  String get detailsNoResults;

  /// Folder listing error
  ///
  /// In en, this message translates to:
  /// **'Could not list this folder'**
  String get detailsCouldNotListFolder;

  /// SIMKL sync button
  ///
  /// In en, this message translates to:
  /// **'Mark watched from SIMKL'**
  String get detailsMarkWatchedSimkl;

  /// SIMKL sync empty state
  ///
  /// In en, this message translates to:
  /// **'Nothing new from SIMKL'**
  String get detailsNothingNewSimkl;

  /// Month abbreviation
  ///
  /// In en, this message translates to:
  /// **'Jan'**
  String get detailsMonthJan;

  /// Month abbreviation
  ///
  /// In en, this message translates to:
  /// **'Feb'**
  String get detailsMonthFeb;

  /// Month abbreviation
  ///
  /// In en, this message translates to:
  /// **'Mar'**
  String get detailsMonthMar;

  /// Month abbreviation
  ///
  /// In en, this message translates to:
  /// **'Apr'**
  String get detailsMonthApr;

  /// Month abbreviation
  ///
  /// In en, this message translates to:
  /// **'May'**
  String get detailsMonthMay;

  /// Month abbreviation
  ///
  /// In en, this message translates to:
  /// **'Jun'**
  String get detailsMonthJun;

  /// Month abbreviation
  ///
  /// In en, this message translates to:
  /// **'Jul'**
  String get detailsMonthJul;

  /// Month abbreviation
  ///
  /// In en, this message translates to:
  /// **'Aug'**
  String get detailsMonthAug;

  /// Month abbreviation
  ///
  /// In en, this message translates to:
  /// **'Sep'**
  String get detailsMonthSep;

  /// Month abbreviation
  ///
  /// In en, this message translates to:
  /// **'Oct'**
  String get detailsMonthOct;

  /// Month abbreviation
  ///
  /// In en, this message translates to:
  /// **'Nov'**
  String get detailsMonthNov;

  /// Month abbreviation
  ///
  /// In en, this message translates to:
  /// **'Dec'**
  String get detailsMonthDec;

  /// SMB browser title
  ///
  /// In en, this message translates to:
  /// **'Network shares'**
  String get smbNetworkShares;

  /// Bookmark button in AppBar
  ///
  /// In en, this message translates to:
  /// **'Bookmark this folder to Home'**
  String get smbBookmarkHome;

  /// SIMKL sync button
  ///
  /// In en, this message translates to:
  /// **'Sync watched from SIMKL'**
  String get smbSyncSimkl;

  /// Server list button
  ///
  /// In en, this message translates to:
  /// **'Server list'**
  String get smbServerList;

  /// Network scan button
  ///
  /// In en, this message translates to:
  /// **'Scan network'**
  String get smbScanNetwork;

  /// Add SMB server button
  ///
  /// In en, this message translates to:
  /// **'Add server'**
  String get smbAddServer;

  /// No shares found error
  ///
  /// In en, this message translates to:
  /// **'No shares found. Check your NAS share settings.'**
  String get smbNoShares;

  /// Episodes section in series view
  ///
  /// In en, this message translates to:
  /// **'Episodes'**
  String get smbEpisodes;

  /// Non-episode videos section
  ///
  /// In en, this message translates to:
  /// **'Other videos'**
  String get smbOtherVideos;

  /// Series overview header
  ///
  /// In en, this message translates to:
  /// **'Overview'**
  String get smbOverview;

  /// Network scan loading state
  ///
  /// In en, this message translates to:
  /// **'Scanning your network…'**
  String get smbScanningNetwork;

  /// Discovered servers section
  ///
  /// In en, this message translates to:
  /// **'Detected on this network'**
  String get smbDetectedNetwork;

  /// Saved servers section
  ///
  /// In en, this message translates to:
  /// **'Saved servers'**
  String get smbSavedServers;

  /// Connection success message
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get smbConnected;

  /// Validation error
  ///
  /// In en, this message translates to:
  /// **'Host is required'**
  String get smbHostRequired;

  /// Save error message
  ///
  /// In en, this message translates to:
  /// **'Save failed'**
  String get smbSaveFailed;

  /// Edit server dialog title
  ///
  /// In en, this message translates to:
  /// **'Edit server'**
  String get smbEditServer;

  /// SMB dialog section label
  ///
  /// In en, this message translates to:
  /// **'SMB / network share'**
  String get smbNetworkShare;

  /// Server name field label
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get smbName;

  /// Host field label
  ///
  /// In en, this message translates to:
  /// **'Host'**
  String get smbHost;

  /// Port field label
  ///
  /// In en, this message translates to:
  /// **'Port'**
  String get smbPort;

  /// Username field label
  ///
  /// In en, this message translates to:
  /// **'Username'**
  String get smbUsername;

  /// Password field label
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get smbPassword;

  /// Password field hint on edit
  ///
  /// In en, this message translates to:
  /// **'Password (leave empty to keep)'**
  String get smbPasswordKeep;

  /// Domain field label
  ///
  /// In en, this message translates to:
  /// **'Domain'**
  String get smbDomain;

  /// Domain field hint
  ///
  /// In en, this message translates to:
  /// **'WORKGROUP'**
  String get smbDomainHint;

  /// Guest access label
  ///
  /// In en, this message translates to:
  /// **'Guest - no username/password'**
  String get smbGuest;

  /// Bookmark success message
  ///
  /// In en, this message translates to:
  /// **'Bookmarked {folder} to Home (SMB · {server})'**
  String smbBookmarkAdded(String folder, String server);

  /// Bookmark button in AppBar
  ///
  /// In en, this message translates to:
  /// **'Bookmark this folder to Home'**
  String get webdavBookmarkHome;

  /// Server list button
  ///
  /// In en, this message translates to:
  /// **'Server list'**
  String get webdavServerList;

  /// Add WebDAV server button
  ///
  /// In en, this message translates to:
  /// **'Add server'**
  String get webdavAddServer;

  /// Saved servers section
  ///
  /// In en, this message translates to:
  /// **'Saved servers'**
  String get webdavSavedServers;

  /// Validation error
  ///
  /// In en, this message translates to:
  /// **'Host is required'**
  String get webdavHostRequired;

  /// Connection success message
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get webdavConnected;

  /// Connection error
  ///
  /// In en, this message translates to:
  /// **'Connection failed'**
  String get webdavConnectionFailed;

  /// Save error
  ///
  /// In en, this message translates to:
  /// **'Save failed'**
  String get webdavSaveFailed;

  /// Edit dialog title
  ///
  /// In en, this message translates to:
  /// **'Edit server'**
  String get webdavEditServer;

  /// Server name field label
  ///
  /// In en, this message translates to:
  /// **'Server name'**
  String get webdavServerName;

  /// Protocol radio label
  ///
  /// In en, this message translates to:
  /// **'HTTP'**
  String get webdavHttp;

  /// Protocol radio label
  ///
  /// In en, this message translates to:
  /// **'HTTPS'**
  String get webdavHttps;

  /// Host field label
  ///
  /// In en, this message translates to:
  /// **'Host'**
  String get webdavHost;

  /// Port field label
  ///
  /// In en, this message translates to:
  /// **'Port'**
  String get webdavPort;

  /// Path field label
  ///
  /// In en, this message translates to:
  /// **'Path'**
  String get webdavPath;

  /// Username field label
  ///
  /// In en, this message translates to:
  /// **'Username'**
  String get webdavUsername;

  /// Password field label
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get webdavPassword;

  /// Password field hint on edit
  ///
  /// In en, this message translates to:
  /// **'Password (leave empty to keep)'**
  String get webdavPasswordKeep;

  /// Self-signed toggle label
  ///
  /// In en, this message translates to:
  /// **'Self-signed certificate'**
  String get webdavSelfSigned;

  /// Self-signed subtitle
  ///
  /// In en, this message translates to:
  /// **'Trust HTTPS servers without a CA certificate'**
  String get webdavSelfSignedDesc;

  /// HTTP warning
  ///
  /// In en, this message translates to:
  /// **'HTTP sends the password insecurely. Use HTTPS when connecting over the internet.'**
  String get webdavHttpInsecure;

  /// Bookmark success
  ///
  /// In en, this message translates to:
  /// **'Bookmarked {folder} to Home (WebDAV · {server})'**
  String webdavBookmarkAdded(String folder, String server);

  /// FTP browser title
  ///
  /// In en, this message translates to:
  /// **'FTP / SFTP'**
  String get ftpTitle;

  /// Server list button
  ///
  /// In en, this message translates to:
  /// **'Server list'**
  String get ftpServerList;

  /// Add FTP server button
  ///
  /// In en, this message translates to:
  /// **'Add server'**
  String get ftpAddServer;

  /// Saved servers section
  ///
  /// In en, this message translates to:
  /// **'Saved servers'**
  String get ftpSavedServers;

  /// Protocol option
  ///
  /// In en, this message translates to:
  /// **'FTP'**
  String get ftpFtp;

  /// Protocol option
  ///
  /// In en, this message translates to:
  /// **'SFTP'**
  String get ftpSftp;

  /// Host field label
  ///
  /// In en, this message translates to:
  /// **'Host'**
  String get ftpHost;

  /// Port field label
  ///
  /// In en, this message translates to:
  /// **'Port'**
  String get ftpPort;

  /// Path field label
  ///
  /// In en, this message translates to:
  /// **'Path'**
  String get ftpPath;

  /// Username field label
  ///
  /// In en, this message translates to:
  /// **'Username'**
  String get ftpUsername;

  /// Password field label
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get ftpPassword;

  /// Password field hint on edit
  ///
  /// In en, this message translates to:
  /// **'Password (leave empty to keep)'**
  String get ftpPasswordKeep;

  /// Validation error
  ///
  /// In en, this message translates to:
  /// **'Host is required'**
  String get ftpHostRequired;

  /// Connection success
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get ftpConnected;

  /// Connection error
  ///
  /// In en, this message translates to:
  /// **'Connection failed'**
  String get ftpConnectionFailed;

  /// Save error
  ///
  /// In en, this message translates to:
  /// **'Save failed'**
  String get ftpSaveFailed;

  /// Edit dialog title
  ///
  /// In en, this message translates to:
  /// **'Edit server'**
  String get ftpEditServer;

  /// FTP security warning
  ///
  /// In en, this message translates to:
  /// **'FTP sends credentials and data unencrypted. Use SFTP when connecting over the internet.'**
  String get ftpUnencryptedWarning;

  /// Jellyfin browser title
  ///
  /// In en, this message translates to:
  /// **'Jellyfin'**
  String get jellyfinTitle;

  /// Server list button
  ///
  /// In en, this message translates to:
  /// **'Server list'**
  String get jellyfinServerList;

  /// Network scan button
  ///
  /// In en, this message translates to:
  /// **'Scan network'**
  String get jellyfinScanNetwork;

  /// Add Jellyfin server button
  ///
  /// In en, this message translates to:
  /// **'Add server'**
  String get jellyfinAddServer;

  /// Saved servers section
  ///
  /// In en, this message translates to:
  /// **'Saved servers'**
  String get jellyfinSavedServers;

  /// Discovered servers section
  ///
  /// In en, this message translates to:
  /// **'On this network'**
  String get jellyfinOnThisNetwork;

  /// Scan button
  ///
  /// In en, this message translates to:
  /// **'Scan local network'**
  String get jellyfinScanLocal;

  /// Add folder to library button
  ///
  /// In en, this message translates to:
  /// **'Add to library'**
  String get jellyfinAddToLibrary;

  /// Token expired error
  ///
  /// In en, this message translates to:
  /// **'Session expired'**
  String get jellyfinSessionExpired;

  /// Validation error
  ///
  /// In en, this message translates to:
  /// **'Server address is required'**
  String get jellyfinServerRequired;

  /// Login prompt
  ///
  /// In en, this message translates to:
  /// **'Enter a password to sign in.'**
  String get jellyfinEnterPassword;

  /// Edit dialog title
  ///
  /// In en, this message translates to:
  /// **'Edit server'**
  String get jellyfinEditServer;

  /// Server name field label
  ///
  /// In en, this message translates to:
  /// **'Server name'**
  String get jellyfinServerName;

  /// Server address field label
  ///
  /// In en, this message translates to:
  /// **'Server address'**
  String get jellyfinServerAddress;

  /// Username field label
  ///
  /// In en, this message translates to:
  /// **'Username'**
  String get jellyfinUsername;

  /// Password field label
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get jellyfinPassword;

  /// Password field hint on edit
  ///
  /// In en, this message translates to:
  /// **'Password (leave empty to keep)'**
  String get jellyfinPasswordKeep;

  /// Self-signed toggle label
  ///
  /// In en, this message translates to:
  /// **'Self-signed certificate'**
  String get jellyfinSelfSigned;

  /// Self-signed subtitle
  ///
  /// In en, this message translates to:
  /// **'Trust HTTPS servers without a CA certificate'**
  String get jellyfinSelfSignedDesc;

  /// Username field hint
  ///
  /// In en, this message translates to:
  /// **'Enter your username.'**
  String get jellyfinEnterUsername;

  /// Password field hint
  ///
  /// In en, this message translates to:
  /// **'Enter your password.'**
  String get jellyfinEnterPasswordHint;

  /// Sign in button
  ///
  /// In en, this message translates to:
  /// **'Sign in'**
  String get jellyfinSignIn;

  /// DLNA browser title
  ///
  /// In en, this message translates to:
  /// **'DLNA'**
  String get upnpTitle;

  /// Discovery button
  ///
  /// In en, this message translates to:
  /// **'Discover'**
  String get upnpDiscover;

  /// Discovery error
  ///
  /// In en, this message translates to:
  /// **'Discovery failed'**
  String get upnpDiscoverFailed;

  /// Browse error
  ///
  /// In en, this message translates to:
  /// **'Browse failed'**
  String get upnpBrowseFailed;

  /// Empty state
  ///
  /// In en, this message translates to:
  /// **'No DLNA servers found'**
  String get upnpNoServers;

  /// Retry discovery button
  ///
  /// In en, this message translates to:
  /// **'Discover again'**
  String get upnpDiscoverAgain;

  /// Diagnostics button
  ///
  /// In en, this message translates to:
  /// **'Diagnostics'**
  String get upnpDiagnostics;

  /// Download screen title
  ///
  /// In en, this message translates to:
  /// **'Downloads'**
  String get downloadTitle;

  /// Empty download list
  ///
  /// In en, this message translates to:
  /// **'No downloads yet'**
  String get downloadNoDownloads;

  /// Download in progress label
  ///
  /// In en, this message translates to:
  /// **'Downloading…'**
  String get downloadDownloading;

  /// Download progress
  ///
  /// In en, this message translates to:
  /// **'Downloading: {title}'**
  String downloadDownloadingTitle(String title);

  /// Download complete label
  ///
  /// In en, this message translates to:
  /// **'Downloaded'**
  String get downloadComplete;

  /// Download error
  ///
  /// In en, this message translates to:
  /// **'Download failed: {error}'**
  String downloadFailed(String error);

  /// Remove download dialog title
  ///
  /// In en, this message translates to:
  /// **'Remove download?'**
  String get downloadRemove;

  /// Download queued status
  ///
  /// In en, this message translates to:
  /// **'Queued'**
  String get downloadQueued;

  /// Download cancelled status
  ///
  /// In en, this message translates to:
  /// **'Cancelled'**
  String get downloadCancelled;

  /// Subtitle settings screen title
  ///
  /// In en, this message translates to:
  /// **'Subtitles'**
  String get subtitleSettingsTitle;

  /// Size selector label
  ///
  /// In en, this message translates to:
  /// **'Text size'**
  String get subtitleTextSize;

  /// Color selector label
  ///
  /// In en, this message translates to:
  /// **'Color'**
  String get subtitleColor;

  /// Background selector label
  ///
  /// In en, this message translates to:
  /// **'Background'**
  String get subtitleBackground;

  /// No background option
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get subtitleBackgroundNone;

  /// Semi-transparent background
  ///
  /// In en, this message translates to:
  /// **'Semi'**
  String get subtitleBackgroundSemi;

  /// Solid background
  ///
  /// In en, this message translates to:
  /// **'Solid'**
  String get subtitleBackgroundSolid;

  /// Outline toggle label
  ///
  /// In en, this message translates to:
  /// **'Black outline'**
  String get subtitleOutline;

  /// Outline subtitle
  ///
  /// In en, this message translates to:
  /// **'Shadow behind glyphs for readability'**
  String get subtitleOutlineDesc;

  /// Opacity slider label
  ///
  /// In en, this message translates to:
  /// **'Background opacity'**
  String get subtitleBgOpacity;

  /// Position slider label
  ///
  /// In en, this message translates to:
  /// **'Vertical position'**
  String get subtitlePosition;

  /// Position description
  ///
  /// In en, this message translates to:
  /// **'Move subtitle text up (higher) or down (lower).'**
  String get subtitlePositionDesc;

  /// Delay slider label
  ///
  /// In en, this message translates to:
  /// **'Delay'**
  String get subtitleDelay;

  /// Preview text
  ///
  /// In en, this message translates to:
  /// **'Sample subtitle line'**
  String get subtitleSample;

  /// Color option
  ///
  /// In en, this message translates to:
  /// **'White'**
  String get subtitleWhite;

  /// Color option
  ///
  /// In en, this message translates to:
  /// **'Yellow'**
  String get subtitleYellow;

  /// Color option
  ///
  /// In en, this message translates to:
  /// **'Cyan'**
  String get subtitleCyan;

  /// Color option
  ///
  /// In en, this message translates to:
  /// **'Warm'**
  String get subtitleWarm;

  /// File browser title
  ///
  /// In en, this message translates to:
  /// **'Browse files'**
  String get fileBrowseTitle;

  /// Files section label
  ///
  /// In en, this message translates to:
  /// **'Files'**
  String get fileBrowseFiles;

  /// Permission needed message
  ///
  /// In en, this message translates to:
  /// **'All files access is needed to browse your storage'**
  String get fileBrowseAccessNeeded;

  /// Grant permission button
  ///
  /// In en, this message translates to:
  /// **'Grant access'**
  String get fileBrowseGrant;

  /// Empty folder state
  ///
  /// In en, this message translates to:
  /// **'No videos or folders here'**
  String get fileBrowseNoVideos;

  /// Remove bookmark dialog title
  ///
  /// In en, this message translates to:
  /// **'Remove folder?'**
  String get fileBrowseRemoveFolder;

  /// Remove error
  ///
  /// In en, this message translates to:
  /// **'Could not remove the folder'**
  String get fileBrowseCouldNotRemove;

  /// Folder listing error
  ///
  /// In en, this message translates to:
  /// **'Could not list this folder'**
  String get folderCouldNotList;

  /// Episodes section header
  ///
  /// In en, this message translates to:
  /// **'Episodes'**
  String get folderEpisodes;

  /// Overview header
  ///
  /// In en, this message translates to:
  /// **'Overview'**
  String get folderOverview;

  /// Cast section header
  ///
  /// In en, this message translates to:
  /// **'Cast'**
  String get folderCast;

  /// Search dialog title
  ///
  /// In en, this message translates to:
  /// **'Search OpenSubtitles'**
  String get opensubtitlesSearch;

  /// OpenSubtitles sign in title
  ///
  /// In en, this message translates to:
  /// **'Sign in to OpenSubtitles'**
  String get opensubtitlesSignIn;

  /// Language picker label
  ///
  /// In en, this message translates to:
  /// **'Download language'**
  String get opensubtitlesDownloadLang;

  /// Hash matching indicator
  ///
  /// In en, this message translates to:
  /// **'Hash match enabled'**
  String get opensubtitlesHashMatch;

  /// Hash computation loading
  ///
  /// In en, this message translates to:
  /// **'Computing file hash…'**
  String get opensubtitlesComputingHash;

  /// Search field hint
  ///
  /// In en, this message translates to:
  /// **'Movie / episode name'**
  String get opensubtitlesSearchHint;

  /// Empty search validation
  ///
  /// In en, this message translates to:
  /// **'Enter a search term'**
  String get opensubtitlesEnterSearch;

  /// No results state
  ///
  /// In en, this message translates to:
  /// **'No results'**
  String get opensubtitlesNoResults;

  /// Rate limit info
  ///
  /// In en, this message translates to:
  /// **'Free account = 20/day (anonymous = 5/day). Create at opensubtitles.com'**
  String get opensubtitlesFreeAccount;

  /// Rate limit reached
  ///
  /// In en, this message translates to:
  /// **'Sign in required for this download (daily anonymous limit reached)'**
  String get opensubtitlesSignInRequired;

  /// IO/network error
  ///
  /// In en, this message translates to:
  /// **'The video file could not be accessed. It may have been moved, deleted, or the network connection was lost.'**
  String get errorIo;

  /// Connection lost error
  ///
  /// In en, this message translates to:
  /// **'Connection interrupted while playing. The file may have been moved, the network may be unstable, or the server may have closed the connection.'**
  String get errorConnection;

  /// Server unreachable error
  ///
  /// In en, this message translates to:
  /// **'Could not reach the server. Check your network connection and make sure the server is running.'**
  String get errorServer;

  /// HTTP blocked error
  ///
  /// In en, this message translates to:
  /// **'Plain HTTP is blocked for this source. Use HTTPS if the server supports it.'**
  String get errorHttp;

  /// DV P5 not supported error
  ///
  /// In en, this message translates to:
  /// **'This device cannot decode Dolby Vision Profile 5. Play the HDR10 or SDR version of the file, or watch it on a Dolby Vision-capable device.'**
  String get errorDvP5;

  /// Decoder failure error
  ///
  /// In en, this message translates to:
  /// **'The video decoder failed while playing this file. It may be corrupted or use an unsupported encoding.'**
  String get errorDecoderFailed;

  /// Format unsupported error
  ///
  /// In en, this message translates to:
  /// **'This device cannot decode this video format. Common reasons include 10-bit HDR or an unsupported codec.'**
  String get errorFormatUnsupported;

  /// Decoder reclaimed error
  ///
  /// In en, this message translates to:
  /// **'The system reclaimed the video decoder. Reopening in software mode.'**
  String get errorResourcesReclaimed;

  /// Audio init error
  ///
  /// In en, this message translates to:
  /// **'Audio output could not be initialized. Check if another app is using the audio system, or try a different audio track.'**
  String get errorAudioInit;

  /// Container unsupported error
  ///
  /// In en, this message translates to:
  /// **'This file format is not supported. The container (e.g. .m2ts, .ts, .vob) may require a different decoder.'**
  String get errorContainerUnsupported;

  /// No external player error
  ///
  /// In en, this message translates to:
  /// **'No video player app found on this device'**
  String get errorNoVideoPlayer;

  /// GPLv3 license name
  ///
  /// In en, this message translates to:
  /// **'GNU General Public License v3.0'**
  String get licenseGplv3;

  /// Source code section header
  ///
  /// In en, this message translates to:
  /// **'Source code'**
  String get licenseSourceCode;

  /// Source code link label
  ///
  /// In en, this message translates to:
  /// **'GPLv3 source code'**
  String get licenseGplv3Source;

  /// Notice section label
  ///
  /// In en, this message translates to:
  /// **'GNU GPL v3.0 and third-party notices'**
  String get licenseNotice;

  /// Razorpay description
  ///
  /// In en, this message translates to:
  /// **'Pay via UPI, cards, or netbanking'**
  String get supportRazorpay;

  /// GitHub Sponsors description
  ///
  /// In en, this message translates to:
  /// **'Recurring support on GitHub'**
  String get supportGithub;

  /// Permission dialog title
  ///
  /// In en, this message translates to:
  /// **'Allow all files access?'**
  String get permissionsAllFiles;

  /// Permission dialog body
  ///
  /// In en, this message translates to:
  /// **'DreamPlayer needs All Files Access to browse your storage, play videos, and download files.'**
  String get permissionsAllFilesDesc;

  /// Decline permission button
  ///
  /// In en, this message translates to:
  /// **'Not now'**
  String get permissionsNotNow;

  /// Open settings button
  ///
  /// In en, this message translates to:
  /// **'Open settings'**
  String get permissionsOpenSettings;

  /// Auto decoder mode
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get decoderAuto;

  /// Hardware decoder mode
  ///
  /// In en, this message translates to:
  /// **'Hardware'**
  String get decoderHardware;

  /// Software decoder mode
  ///
  /// In en, this message translates to:
  /// **'Software'**
  String get decoderSoftware;

  /// Auto engine option
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get engineAuto;

  /// Media3 engine option
  ///
  /// In en, this message translates to:
  /// **'Media3'**
  String get engineMedia3;

  /// libmpv engine option
  ///
  /// In en, this message translates to:
  /// **'libmpv'**
  String get engineMpv;

  /// Ask-every-time option
  ///
  /// In en, this message translates to:
  /// **'Ask every time'**
  String get engineAsk;

  /// Fit to screen
  ///
  /// In en, this message translates to:
  /// **'Fit'**
  String get fitModeFit;

  /// Fill screen
  ///
  /// In en, this message translates to:
  /// **'Fullscreen'**
  String get fitModeFullscreen;

  /// Crop to fill
  ///
  /// In en, this message translates to:
  /// **'Crop to screen'**
  String get fitModeCrop;

  /// Stretch to fill
  ///
  /// In en, this message translates to:
  /// **'Stretch to screen'**
  String get fitModeStretch;

  /// Repeat one mode
  ///
  /// In en, this message translates to:
  /// **'Repeat one'**
  String get playbackRepeatOne;

  /// Repeat all mode
  ///
  /// In en, this message translates to:
  /// **'Repeat all'**
  String get playbackRepeatAll;

  /// SMB source badge
  ///
  /// In en, this message translates to:
  /// **'SMB'**
  String get librarySourceSmb;

  /// WebDAV source badge
  ///
  /// In en, this message translates to:
  /// **'WebDAV'**
  String get librarySourceWebdav;

  /// FTP source badge
  ///
  /// In en, this message translates to:
  /// **'FTP'**
  String get librarySourceFtp;

  /// DLNA source badge
  ///
  /// In en, this message translates to:
  /// **'DLNA'**
  String get librarySourceDlna;

  /// Jellyfin source badge
  ///
  /// In en, this message translates to:
  /// **'Jellyfin'**
  String get librarySourceJellyfin;

  /// HDR10 badge
  ///
  /// In en, this message translates to:
  /// **'HDR10'**
  String get badgeHdr10;

  /// HLG badge
  ///
  /// In en, this message translates to:
  /// **'HLG'**
  String get badgeHlg;

  /// SDR badge
  ///
  /// In en, this message translates to:
  /// **'SDR'**
  String get badgeSdr;

  /// Dolby Vision badge
  ///
  /// In en, this message translates to:
  /// **'Dolby Vision'**
  String get badgeDolbyVision;

  /// Spatial audio badge
  ///
  /// In en, this message translates to:
  /// **'Spatial'**
  String get badgeSpatial;

  /// Transcoding badge
  ///
  /// In en, this message translates to:
  /// **'Transcoding'**
  String get badgeTranscoding;

  /// SDR MPV badge
  ///
  /// In en, this message translates to:
  /// **'SDR (MPV)'**
  String get badgeSdrMpv;

  /// 5 minute timer
  ///
  /// In en, this message translates to:
  /// **'5 min'**
  String get sleep5min;

  /// 10 minute timer
  ///
  /// In en, this message translates to:
  /// **'10 min'**
  String get sleep10min;

  /// 15 minute timer
  ///
  /// In en, this message translates to:
  /// **'15 min'**
  String get sleep15min;

  /// 30 minute timer
  ///
  /// In en, this message translates to:
  /// **'30 min'**
  String get sleep30min;

  /// 60 minute timer
  ///
  /// In en, this message translates to:
  /// **'60 min'**
  String get sleep60min;

  /// End-of-video timer
  ///
  /// In en, this message translates to:
  /// **'End of current video'**
  String get sleepEndOfVideo;

  /// Timer expired message
  ///
  /// In en, this message translates to:
  /// **'Sleep timer finished - playback paused'**
  String get sleepFinished;

  /// Volume off state
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get volumeOff;

  /// TMDB hint dialog title
  ///
  /// In en, this message translates to:
  /// **'Enable movie details?'**
  String get tmdbHintEnable;

  /// TMDB hint dialog body
  ///
  /// In en, this message translates to:
  /// **'DreamPlayer can fetch movie posters, ratings, cast, and other details from The Movie Database (TMDB) for free.'**
  String get tmdbHintDesc;

  /// TMDB key instruction link
  ///
  /// In en, this message translates to:
  /// **'Get a free TMDB API key'**
  String get tmdbGetKey;

  /// Open settings button in TMDB hint
  ///
  /// In en, this message translates to:
  /// **'Open Settings'**
  String get tmdbOpenSettings;

  /// Bookmark success message
  ///
  /// In en, this message translates to:
  /// **'\"{name}\" added to your library'**
  String bookmarkedAdded(String name);

  /// Continue-watching removal message
  ///
  /// In en, this message translates to:
  /// **'\"{title}\" will no longer appear here.'**
  String removedFromContinue(String title);

  /// Server removed message
  ///
  /// In en, this message translates to:
  /// **'Removed {server}'**
  String folderRemoved(String server);

  /// Cache cleared message
  ///
  /// In en, this message translates to:
  /// **'Cache cleared'**
  String get cacheCleared;

  /// Cross-platform note
  ///
  /// In en, this message translates to:
  /// **'Live on iOS · reopens at same position on Android'**
  String get liveOnIos;

  /// Decoder switch note
  ///
  /// In en, this message translates to:
  /// **'Reopens at same position to switch decoder.'**
  String get reopensSamePosition;

  /// Hash matching indicator
  ///
  /// In en, this message translates to:
  /// **'Hash match enabled'**
  String get hashMatchEnabled;

  /// Video unavailable message
  ///
  /// In en, this message translates to:
  /// **'This video isn\'t available to play.'**
  String get videoNotAvailable;

  /// Generic error display
  ///
  /// In en, this message translates to:
  /// **'Error: {error}'**
  String genericError(String error);

  /// Settings subtitle encoding title
  ///
  /// In en, this message translates to:
  /// **'Subtitle encoding'**
  String get settingsSubtitleEncoding;

  /// Settings language section title
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get settingsLanguage;

  /// System default language option
  ///
  /// In en, this message translates to:
  /// **'System default'**
  String get settingsSystemDefault;

  /// OpenSubtitles account hint text
  ///
  /// In en, this message translates to:
  /// **'Free account = 20/day (anonymous = 5/day). Create at opensubtitles.com'**
  String get settingsOpensubAccountHint;

  /// Sign in button
  ///
  /// In en, this message translates to:
  /// **'Sign in'**
  String get settingsSignIn;

  /// Remove button
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get settingsRemove;

  /// Clear cache confirmation title
  ///
  /// In en, this message translates to:
  /// **'Clear cache?'**
  String get settingsClearCacheConfirm;

  /// Could not open link error
  ///
  /// In en, this message translates to:
  /// **'Could not open this link'**
  String get settingsCouldNotOpenLink;

  /// Badge options description
  ///
  /// In en, this message translates to:
  /// **'Choose which chips to show'**
  String get settingsBadgeOptionsDesc;

  /// Decoder takes effect hint
  ///
  /// In en, this message translates to:
  /// **'Takes effect on next video'**
  String get settingsTakesEffectNextVideo;

  /// TMDB API key setting title
  ///
  /// In en, this message translates to:
  /// **'TMDB API key'**
  String get settingsTmdbApiKey;

  /// OpenSubtitles setting title
  ///
  /// In en, this message translates to:
  /// **'OpenSubtitles'**
  String get settingsOpensubtitles;

  /// Auto download subtitles description
  ///
  /// In en, this message translates to:
  /// **'Download a match if none found'**
  String get settingsAutoDownloadSubs;

  /// SIMKL sign out description
  ///
  /// In en, this message translates to:
  /// **'Sign out and stop syncing'**
  String get settingsSimklSignOut;

  /// SIMKL sync description
  ///
  /// In en, this message translates to:
  /// **'Sync watched history'**
  String get settingsSimklSyncDesc;

  /// GNU GPL license notice
  ///
  /// In en, this message translates to:
  /// **'GPL v3.0 and third-party notices'**
  String get settingsGnuGpl;

  /// SIMKL sync count snackbar
  ///
  /// In en, this message translates to:
  /// **'Synced {count} item(s) to SIMKL'**
  String settingsSyncedCount(int count);

  /// Connect SIMKL title
  ///
  /// In en, this message translates to:
  /// **'Connect SIMKL'**
  String get settingsConnectSimkl;

  /// SIMKL pairing instructions
  ///
  /// In en, this message translates to:
  /// **'Go to the address below and enter this code:'**
  String get settingsSimklPairing;

  /// OpenSubtitles anonymous usage hint
  ///
  /// In en, this message translates to:
  /// **'Anonymous = 5/day, free account = 20/day'**
  String get opensubtitlesAnonymousHint;

  /// Downloading subtitle indicator
  ///
  /// In en, this message translates to:
  /// **'Downloading…'**
  String get opensubtitlesDownloading;

  /// Empty folder message
  ///
  /// In en, this message translates to:
  /// **'No videos or folders here'**
  String get folderNoVideosHere;

  /// SIMKL not configured message
  ///
  /// In en, this message translates to:
  /// **'SIMKL not configured'**
  String get folderSimklNotConfigured;

  /// SIMKL sign in required
  ///
  /// In en, this message translates to:
  /// **'Sign in to SIMKL first'**
  String get folderSimklSignInFirst;

  /// SIMKL sync failed error
  ///
  /// In en, this message translates to:
  /// **'SIMKL sync failed: {error}'**
  String folderSimklSyncFailed(String error);

  /// No SMB shares found message
  ///
  /// In en, this message translates to:
  /// **'No shares found. Check your NAS share settings.'**
  String get folderSmbNoShares;

  /// Download snackbar title
  ///
  /// In en, this message translates to:
  /// **'Downloading: {title}'**
  String playerDownloadingTitle(String title);

  /// Download failed error
  ///
  /// In en, this message translates to:
  /// **'Download failed: {error}'**
  String playerDownloadFailed(String error);

  /// Video not supported by built-in player
  ///
  /// In en, this message translates to:
  /// **'This video isn\'t supported by the built-in player, so the fallback player is being used.'**
  String get playerVideoNotSupported;

  /// Hardware decoder failed mid-stream, retrying with software
  ///
  /// In en, this message translates to:
  /// **'The hardware decoder failed to decode this video - retrying with software decoding.'**
  String get playerVideoDecodeRetrySw;

  /// Sleep timer finished message
  ///
  /// In en, this message translates to:
  /// **'Sleep timer finished - playback paused'**
  String get playerSleepTimerFinished;

  /// Warning shown when the volume gesture crosses above 100% into boost
  ///
  /// In en, this message translates to:
  /// **'Above 100% can damage your speakers - use at your own risk'**
  String get playerVolumeBoostWarning;

  /// Warning shown when the brightness gesture reaches full brightness
  ///
  /// In en, this message translates to:
  /// **'Brightness above 80% drains the battery faster'**
  String get playerBrightnessBatteryWarning;

  /// Downloaded status label
  ///
  /// In en, this message translates to:
  /// **'Downloaded'**
  String get playerDownloaded;

  /// Auto-fetched file notification
  ///
  /// In en, this message translates to:
  /// **'Auto-fetched: {fileName}'**
  String playerAutoFetched(String fileName);

  /// Picture-in-picture setting
  ///
  /// In en, this message translates to:
  /// **'Picture-in-picture'**
  String get playerPictureInPicture;

  /// Live playback performance HUD (resolution, decoder, fps, bitrates) toggle
  ///
  /// In en, this message translates to:
  /// **'Playback stats'**
  String get playerPlaybackStats;

  /// Quality sheet title
  ///
  /// In en, this message translates to:
  /// **'Stream quality'**
  String get playerStreamQuality;

  /// Caption warning that tiers lose Dolby Vision / HDR
  ///
  /// In en, this message translates to:
  /// **'Transcoding re-encodes on the server. Dolby Vision and HDR are lost.'**
  String get playerStreamQualityCaption;

  /// SnackBar when the tier URL cannot be built
  ///
  /// In en, this message translates to:
  /// **'Could not switch the stream quality.'**
  String get playerStreamQualityFailed;

  /// No SMB shares found on home
  ///
  /// In en, this message translates to:
  /// **'No shares found. Check your NAS share settings.'**
  String get homeSmbNoShares;

  /// Retry button on error surface
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get errorRetry;

  /// Try with MPV button on error surface
  ///
  /// In en, this message translates to:
  /// **'Try with MPV'**
  String get errorTryMpv;

  /// Open in external player button
  ///
  /// In en, this message translates to:
  /// **'Open in external player'**
  String get errorOpenExternal;

  /// UPnP network subtitle
  ///
  /// In en, this message translates to:
  /// **'Servers on this network'**
  String get upnpOnThisNetwork;

  /// SMB local shares subtitle
  ///
  /// In en, this message translates to:
  /// **'SMB shares on the local network'**
  String get homeSmbLocalShares;

  /// SMB via Files app subtitle
  ///
  /// In en, this message translates to:
  /// **'SMB via the Files app'**
  String get homeSmbViaFilesApp;

  /// App title in drawer/header
  ///
  /// In en, this message translates to:
  /// **'DreamPlayer'**
  String get homeTitle;

  /// Empty continue watching message
  ///
  /// In en, this message translates to:
  /// **'No videos yet'**
  String get homeNothingYet;

  /// Downloaded videos section header
  ///
  /// In en, this message translates to:
  /// **'Downloaded'**
  String get homeDownloaded;

  /// Delete download confirmation message
  ///
  /// In en, this message translates to:
  /// **'Delete \"{title}\" from your device?'**
  String downloadDeleteConfirm(String title);

  /// Download folder setting title
  ///
  /// In en, this message translates to:
  /// **'Download folder'**
  String get settingsDownloadFolder;

  /// Button to remove all library folders and continue watching entries
  ///
  /// In en, this message translates to:
  /// **'Clear all'**
  String get homeClearAll;

  /// Option to remove all library folders
  ///
  /// In en, this message translates to:
  /// **'Clear library'**
  String get homeClearLibrary;

  /// Subtitle for clear library option
  ///
  /// In en, this message translates to:
  /// **'Remove all folder cards from the home screen'**
  String get homeClearLibraryDesc;

  /// Confirmation dialog title for clearing library
  ///
  /// In en, this message translates to:
  /// **'Clear library?'**
  String get homeClearLibraryTitle;

  /// Confirmation dialog body for clearing library
  ///
  /// In en, this message translates to:
  /// **'All library folders will be removed. The files stay on your device.'**
  String get homeClearLibraryContent;

  /// Option to remove all continue watching entries
  ///
  /// In en, this message translates to:
  /// **'Clear continue watching'**
  String get homeClearContinueWatching;

  /// Subtitle for clear continue watching option
  ///
  /// In en, this message translates to:
  /// **'Remove all continue watching cards'**
  String get homeClearContinueWatchingDesc;

  /// Confirmation dialog title for clearing continue watching
  ///
  /// In en, this message translates to:
  /// **'Clear continue watching?'**
  String get homeClearContinueWatchingTitle;

  /// Confirmation dialog body for clearing continue watching
  ///
  /// In en, this message translates to:
  /// **'All continue watching entries will be removed.'**
  String get homeClearContinueWatchingContent;

  /// Tooltip for the three-dot overflow menu in the network browsers
  ///
  /// In en, this message translates to:
  /// **'More options'**
  String get browserViewMoreOptions;

  /// Label for the view (List / Grid) option in the network browsers
  ///
  /// In en, this message translates to:
  /// **'View'**
  String get browserView;

  /// Label for the list view option in the network browsers
  ///
  /// In en, this message translates to:
  /// **'List'**
  String get browserViewList;

  /// Label for the grid view option in the network browsers
  ///
  /// In en, this message translates to:
  /// **'Grid'**
  String get browserViewGrid;

  /// Settings → Player row for the user's own mpv.conf
  ///
  /// In en, this message translates to:
  /// **'Custom MPV config'**
  String get settingsMpvUserConfig;

  /// No custom MPV config selected
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get settingsMpvUserConfigNone;

  /// Dialog action to pick a different config file
  ///
  /// In en, this message translates to:
  /// **'Change file…'**
  String get settingsMpvUserConfigChange;

  /// Explanation under the custom MPV config row
  ///
  /// In en, this message translates to:
  /// **'Your mpv.conf is applied on top of DreamPlayer\'s MPV settings (options only - scripts and profiles are ignored). vo/wid are protected so the video surface stays attached.'**
  String get settingsMpvUserConfigHint;

  /// Header for the secondary subtitle list in the MPV CC sheet
  ///
  /// In en, this message translates to:
  /// **'Secondary subtitle (top)'**
  String get playerSecondarySubtitleTop;

  /// player sheet row title
  ///
  /// In en, this message translates to:
  /// **'Screenshot'**
  String get playerScreenshot;

  /// sheet title
  ///
  /// In en, this message translates to:
  /// **'Screenshot'**
  String get playerScreenshotTitle;

  /// save row
  ///
  /// In en, this message translates to:
  /// **'Save to Photos'**
  String get playerScreenshotSave;

  /// share row
  ///
  /// In en, this message translates to:
  /// **'Share'**
  String get playerScreenshotShare;

  /// note about what the capture contains
  ///
  /// In en, this message translates to:
  /// **'Captures the video frame as displayed - Dolby Vision / HDR appears tone-mapped, and subtitles or controls are not included.'**
  String get playerScreenshotNote;

  /// shown when the engine cannot capture
  ///
  /// In en, this message translates to:
  /// **'Can\'t capture this playback path. A screenshot needs the video surface, and this one is not capturable (picture-in-picture, the Hardware SDR tone-mapping setting\'s TextureView, or the software playback path on iPad).'**
  String get playerScreenshotUnavailable;

  /// error line when the save fails
  ///
  /// In en, this message translates to:
  /// **'Could not save or share the screenshot.'**
  String get playerScreenshotFailed;

  /// selection menu item
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get fileBrowserRename;

  /// selection menu item
  ///
  /// In en, this message translates to:
  /// **'Move to folder'**
  String get fileBrowserMoveAction;

  /// app bar button tooltip/title
  ///
  /// In en, this message translates to:
  /// **'New folder'**
  String get fileBrowserNewFolder;

  /// move destination banner, count placeholder
  ///
  /// In en, this message translates to:
  /// **'Move {count} items here'**
  String fileBrowserMoveBanner(Object count);

  /// move destination banner, singular
  ///
  /// In en, this message translates to:
  /// **'Move 1 item here'**
  String get fileBrowserMoveOne;

  /// move banner confirm button
  ///
  /// In en, this message translates to:
  /// **'Move here'**
  String get fileBrowserMoveHere;

  /// move banner cancel button
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get fileBrowserMoveCancel;

  /// rename dialog title
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get fileBrowserRenameTitle;

  /// rename dialog field hint
  ///
  /// In en, this message translates to:
  /// **'New name'**
  String get fileBrowserRenameHint;

  /// new folder dialog title
  ///
  /// In en, this message translates to:
  /// **'New folder'**
  String get fileBrowserNewFolderTitle;

  /// new folder dialog field hint
  ///
  /// In en, this message translates to:
  /// **'Folder name'**
  String get fileBrowserNewFolderHint;

  /// name validation message
  ///
  /// In en, this message translates to:
  /// **'File names can\'t be empty, contain /, or be only dots'**
  String get fileBrowserNameInvalid;

  /// snackbar when a network path is offered
  ///
  /// In en, this message translates to:
  /// **'This action works on local files only'**
  String get fileBrowserManageUnsupported;

  /// No description provided for @settingsAutoExpandFolders.
  ///
  /// In en, this message translates to:
  /// **'Auto-expand folders'**
  String get settingsAutoExpandFolders;

  /// No description provided for @settingsAutoExpandFoldersDesc.
  ///
  /// In en, this message translates to:
  /// **'Each subfolder gets its own card'**
  String get settingsAutoExpandFoldersDesc;

  /// No description provided for @settingsOtherVideosSection.
  ///
  /// In en, this message translates to:
  /// **'Other videos section'**
  String get settingsOtherVideosSection;

  /// No description provided for @settingsOtherVideosSectionDesc.
  ///
  /// In en, this message translates to:
  /// **'Videos outside your library'**
  String get settingsOtherVideosSectionDesc;

  /// No description provided for @settingsScanDepth.
  ///
  /// In en, this message translates to:
  /// **'Scan depth'**
  String get settingsScanDepth;

  /// Scan depth subtitle
  ///
  /// In en, this message translates to:
  /// **'{count} levels deep'**
  String settingsScanDepthLevels(int count);

  /// No description provided for @settingsOfflineImageCache.
  ///
  /// In en, this message translates to:
  /// **'Offline image cache'**
  String get settingsOfflineImageCache;

  /// No description provided for @settingsOfflineImageCacheDesc.
  ///
  /// In en, this message translates to:
  /// **'Save posters for offline use'**
  String get settingsOfflineImageCacheDesc;

  /// Cache size part: image count
  ///
  /// In en, this message translates to:
  /// **'{size} images'**
  String settingsCacheSizeImages(String size);

  /// Cache size part: temporary files
  ///
  /// In en, this message translates to:
  /// **'{size} temp'**
  String settingsCacheSizeTemp(String size);

  /// Cache size part: memory
  ///
  /// In en, this message translates to:
  /// **'{size} memory'**
  String settingsCacheSizeMemory(String size);

  /// No description provided for @settingsCacheSizeEmpty.
  ///
  /// In en, this message translates to:
  /// **'Empty'**
  String get settingsCacheSizeEmpty;

  /// Clear cache confirmation body
  ///
  /// In en, this message translates to:
  /// **'Removes {size} of cached images and temporary files. Posters and details may need to be reloaded from the network the next time you open them.'**
  String settingsClearCacheBody(String size);

  /// No description provided for @commonDefault.
  ///
  /// In en, this message translates to:
  /// **'Default'**
  String get commonDefault;

  /// No description provided for @tmdbKeyHelp.
  ///
  /// In en, this message translates to:
  /// **'Get a free key at themoviedb.org/settings/api'**
  String get tmdbKeyHelp;

  /// No description provided for @tmdbKeyHint.
  ///
  /// In en, this message translates to:
  /// **'32-character hex string'**
  String get tmdbKeyHint;

  /// No description provided for @tmdbKeyInvalid.
  ///
  /// In en, this message translates to:
  /// **'Key must be 32 characters'**
  String get tmdbKeyInvalid;

  /// No description provided for @apiKeyInvalid.
  ///
  /// In en, this message translates to:
  /// **'Invalid API key'**
  String get apiKeyInvalid;

  /// No description provided for @apiKeyVerifyFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t verify - check your connection'**
  String get apiKeyVerifyFailed;

  /// No description provided for @apiKeyLabel.
  ///
  /// In en, this message translates to:
  /// **'API key'**
  String get apiKeyLabel;

  /// No description provided for @introDbKeyTitle.
  ///
  /// In en, this message translates to:
  /// **'TheIntroDB API key (optional)'**
  String get introDbKeyTitle;

  /// No description provided for @introDbKeyDesc.
  ///
  /// In en, this message translates to:
  /// **'Skip intro/recap/credits timestamps work keyless from theintrodb.org; a key only raises the rate limit.'**
  String get introDbKeyDesc;

  /// No description provided for @introDbKeyHint.
  ///
  /// In en, this message translates to:
  /// **'leave empty for keyless access'**
  String get introDbKeyHint;

  /// No description provided for @settingsTvdbDialogDesc.
  ///
  /// In en, this message translates to:
  /// **'Optional TheTVDB v4 API key. Add a subscriber PIN only when your key requires one.'**
  String get settingsTvdbDialogDesc;

  /// No description provided for @settingsTvdbPinLabel.
  ///
  /// In en, this message translates to:
  /// **'Subscriber PIN (optional)'**
  String get settingsTvdbPinLabel;

  /// No description provided for @settingsTvdbTestConnection.
  ///
  /// In en, this message translates to:
  /// **'Test connection'**
  String get settingsTvdbTestConnection;

  /// No description provided for @settingsTvdbConnected.
  ///
  /// In en, this message translates to:
  /// **'TheTVDB connection succeeded.'**
  String get settingsTvdbConnected;

  /// No description provided for @settingsTvdbSaveError.
  ///
  /// In en, this message translates to:
  /// **'Could not save TheTVDB credentials securely.'**
  String get settingsTvdbSaveError;

  /// No description provided for @settingsDownloadFolderPathHelp.
  ///
  /// In en, this message translates to:
  /// **'Enter the full path for downloaded files.'**
  String get settingsDownloadFolderPathHelp;

  /// No description provided for @settingsResetToDefault.
  ///
  /// In en, this message translates to:
  /// **'Reset to default'**
  String get settingsResetToDefault;

  /// exit confirmation dialog
  ///
  /// In en, this message translates to:
  /// **'Exit DreamPlayer?'**
  String get exitAppTitle;

  /// exit confirmation dialog
  ///
  /// In en, this message translates to:
  /// **'Are you sure you want to exit the app?'**
  String get exitAppBody;

  /// exit confirmation dialog
  ///
  /// In en, this message translates to:
  /// **'Exit'**
  String get exitAppConfirm;

  /// settingsGeneral
  ///
  /// In en, this message translates to:
  /// **'General'**
  String get settingsGeneral;

  /// settingsAppearance
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get settingsAppearance;

  /// settingsHelp
  ///
  /// In en, this message translates to:
  /// **'Help'**
  String get settingsHelp;

  /// settingsPremium
  ///
  /// In en, this message translates to:
  /// **'Premium'**
  String get settingsPremium;

  /// settingsBadgeHdrLabel
  ///
  /// In en, this message translates to:
  /// **'HDR'**
  String get settingsBadgeHdrLabel;

  /// settingsAutomatic
  ///
  /// In en, this message translates to:
  /// **'Automatic'**
  String get settingsAutomatic;

  /// settingsUnlock
  ///
  /// In en, this message translates to:
  /// **'Unlock'**
  String get settingsUnlock;

  /// settingsTrial
  ///
  /// In en, this message translates to:
  /// **'Trial'**
  String get settingsTrial;

  /// settingsActive
  ///
  /// In en, this message translates to:
  /// **'Active'**
  String get settingsActive;

  /// settingsUpToDate
  ///
  /// In en, this message translates to:
  /// **'DreamPlayer is up to date.'**
  String get settingsUpToDate;

  /// settingsUpdateFailed
  ///
  /// In en, this message translates to:
  /// **'Could not check for updates. Try again later.'**
  String get settingsUpdateFailed;

  /// settingsSimklSyncFailed
  ///
  /// In en, this message translates to:
  /// **'SIMKL sync failed: {error}'**
  String settingsSimklSyncFailed(String error);

  /// settingsDebugFreeUser
  ///
  /// In en, this message translates to:
  /// **'Debug: simulate free user'**
  String get settingsDebugFreeUser;

  /// settingsDebugFreeUserOn
  ///
  /// In en, this message translates to:
  /// **'ON - paywall + gates active on Android'**
  String get settingsDebugFreeUserOn;

  /// settingsDebugFreeUserOff
  ///
  /// In en, this message translates to:
  /// **'OFF - Android = advanced (no paywall)'**
  String get settingsDebugFreeUserOff;

  /// settingsDebugTrialExpired
  ///
  /// In en, this message translates to:
  /// **'Debug: simulate trial expired'**
  String get settingsDebugTrialExpired;

  /// settingsDebugTrialExpiredOn
  ///
  /// In en, this message translates to:
  /// **'ON - trial expired, gates fire (7-day trial bypassed)'**
  String get settingsDebugTrialExpiredOn;

  /// settingsDebugTrialOffActive
  ///
  /// In en, this message translates to:
  /// **'OFF - 7-day trial active, {hours}h left'**
  String settingsDebugTrialOffActive(int hours);

  /// settingsDebugTrialOffNone
  ///
  /// In en, this message translates to:
  /// **'OFF - no active trial'**
  String get settingsDebugTrialOffNone;

  /// settingsMousePointer
  ///
  /// In en, this message translates to:
  /// **'Mouse pointer (remote D-pad)'**
  String get settingsMousePointer;

  /// settingsMousePointerDesc
  ///
  /// In en, this message translates to:
  /// **'Show a cursor you move with the remote D-pad and click with OK - for when D-pad focus is unreliable. On the player it hides with the auto-hiding controls.'**
  String get settingsMousePointerDesc;

  /// settingsUpscaleTitle
  ///
  /// In en, this message translates to:
  /// **'Video upscaling (MetalFX)'**
  String get settingsUpscaleTitle;

  /// settingsUpscaleDesc
  ///
  /// In en, this message translates to:
  /// **'Upscale SDR SD/720p/1080p video to the display - iOS 26+, Apple Silicon. 4K and HDR/DV stay native.'**
  String get settingsUpscaleDesc;

  /// settingsSkipSegments
  ///
  /// In en, this message translates to:
  /// **'Skip intro / recap / credits'**
  String get settingsSkipSegments;

  /// settingsSkipModeOff
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get settingsSkipModeOff;

  /// settingsSkipModePrompt
  ///
  /// In en, this message translates to:
  /// **'Show a skip button'**
  String get settingsSkipModePrompt;

  /// settingsSkipModeAuto
  ///
  /// In en, this message translates to:
  /// **'Auto-skip'**
  String get settingsSkipModeAuto;

  /// settingsSkipDescOff
  ///
  /// In en, this message translates to:
  /// **'Never look up or offer skip segments'**
  String get settingsSkipDescOff;

  /// settingsSkipDescPrompt
  ///
  /// In en, this message translates to:
  /// **'A \"Skip intro / recap / credits\" button appears near the segment (embedded chapters or AniSkip, cached locally)'**
  String get settingsSkipDescPrompt;

  /// settingsSkipDescAuto
  ///
  /// In en, this message translates to:
  /// **'Jumps past intro, recap and credits by itself'**
  String get settingsSkipDescAuto;

  /// settingsSkipPillAutoHide
  ///
  /// In en, this message translates to:
  /// **'Auto-hide skip button after 5 s'**
  String get settingsSkipPillAutoHide;

  /// settingsSkipPillAutoHideDesc
  ///
  /// In en, this message translates to:
  /// **'Off = keep the button for the whole segment'**
  String get settingsSkipPillAutoHideDesc;

  /// settingsTranscodeAc3
  ///
  /// In en, this message translates to:
  /// **'Transcode audio to AC3 (Dolby Digital)'**
  String get settingsTranscodeAc3;

  /// settingsTranscodeAc3Desc
  ///
  /// In en, this message translates to:
  /// **'AC3-only HDMI receivers. Media3 re-encodes; MPV passes through. Android.'**
  String get settingsTranscodeAc3Desc;

  /// settingsTranscodeAll
  ///
  /// In en, this message translates to:
  /// **'Apply transcode to all formats'**
  String get settingsTranscodeAll;

  /// settingsTranscodeAllDesc
  ///
  /// In en, this message translates to:
  /// **'Also decode AC-3 & DTS/DTS-HD to PCM so Volume Amplification applies to all media.'**
  String get settingsTranscodeAllDesc;

  /// settingsTranscodeAllEnableFirst
  ///
  /// In en, this message translates to:
  /// **'Enable \"Transcode audio to AC3\" above first.'**
  String get settingsTranscodeAllEnableFirst;

  /// settingsAc3VolumeTitle
  ///
  /// In en, this message translates to:
  /// **'AC-3 Volume Amplification & Channels'**
  String get settingsAc3VolumeTitle;

  /// settingsSwipePast100
  ///
  /// In en, this message translates to:
  /// **'Swipe past 100% for up to 200%'**
  String get settingsSwipePast100;

  /// settingsMetadataCheck
  ///
  /// In en, this message translates to:
  /// **'Check online metadata before playback'**
  String get settingsMetadataCheck;

  /// settingsMetadataCheckDesc
  ///
  /// In en, this message translates to:
  /// **'Off: play video files directly, without waiting for the metadata lookup (no poster/details page).'**
  String get settingsMetadataCheckDesc;

  /// settingsMetadataProvider
  ///
  /// In en, this message translates to:
  /// **'Metadata provider'**
  String get settingsMetadataProvider;

  /// settingsTvdbFallback
  ///
  /// In en, this message translates to:
  /// **'Use TheTVDB as fallback'**
  String get settingsTvdbFallback;

  /// settingsTvdbFallbackDesc
  ///
  /// In en, this message translates to:
  /// **'Used when TMDB has no confident match'**
  String get settingsTvdbFallbackDesc;

  /// settingsTvdbApiKey
  ///
  /// In en, this message translates to:
  /// **'TheTVDB API key'**
  String get settingsTvdbApiKey;

  /// settingsEnableAvdb
  ///
  /// In en, this message translates to:
  /// **'Enable AVDb'**
  String get settingsEnableAvdb;

  /// settingsAvdbDesc
  ///
  /// In en, this message translates to:
  /// **'No key needed · Japanese adult video · search by name, code or ID'**
  String get settingsAvdbDesc;

  /// settingsEnableR18
  ///
  /// In en, this message translates to:
  /// **'Enable r18.dev'**
  String get settingsEnableR18;

  /// settingsR18Desc
  ///
  /// In en, this message translates to:
  /// **'No key needed · Japanese adult video · search by catalogue code'**
  String get settingsR18Desc;

  /// settingsPrimaryProvider
  ///
  /// In en, this message translates to:
  /// **'Primary provider'**
  String get settingsPrimaryProvider;

  /// settingsIncludeAdult
  ///
  /// In en, this message translates to:
  /// **'Include adult content'**
  String get settingsIncludeAdult;

  /// settingsIncludeAdultDesc
  ///
  /// In en, this message translates to:
  /// **'Allow matches for adult titles'**
  String get settingsIncludeAdultDesc;

  /// settingsKeyNotSet
  ///
  /// In en, this message translates to:
  /// **'Not set'**
  String get settingsKeyNotSet;

  /// settingsKeySet
  ///
  /// In en, this message translates to:
  /// **'Set ({masked})'**
  String settingsKeySet(String masked);

  /// settingsPinSet
  ///
  /// In en, this message translates to:
  /// **'PIN set'**
  String get settingsPinSet;

  /// settingsIntroDbNotSet
  ///
  /// In en, this message translates to:
  /// **'Not set - keyless access is on by default'**
  String get settingsIntroDbNotSet;

  /// settingsProviderHelpTmdb
  ///
  /// In en, this message translates to:
  /// **'TMDB resolves everything. TheTVDB is used only as a fallback, if you enable it below.'**
  String get settingsProviderHelpTmdb;

  /// settingsProviderHelpTvdb
  ///
  /// In en, this message translates to:
  /// **'TheTVDB resolves everything. TMDB is not queried.'**
  String get settingsProviderHelpTvdb;

  /// settingsProviderHelpExternalNone
  ///
  /// In en, this message translates to:
  /// **'No external provider is available.'**
  String get settingsProviderHelpExternalNone;

  /// settingsProviderHelpExternalList
  ///
  /// In en, this message translates to:
  /// **'{names} resolve everything first. TMDB is queried only if they find nothing.'**
  String settingsProviderHelpExternalList(String names);

  /// settingsAboutCheckNow
  ///
  /// In en, this message translates to:
  /// **'Check now'**
  String get settingsAboutCheckNow;

  /// settingsAboutCheckNowDesc
  ///
  /// In en, this message translates to:
  /// **'Download the latest release'**
  String get settingsAboutCheckNowDesc;

  /// settingsAboutAutoUpdate
  ///
  /// In en, this message translates to:
  /// **'Check for updates'**
  String get settingsAboutAutoUpdate;

  /// settingsAboutTerms
  ///
  /// In en, this message translates to:
  /// **'Terms of Use'**
  String get settingsAboutTerms;

  /// settingsAboutTermsDesc
  ///
  /// In en, this message translates to:
  /// **'End User License Agreement'**
  String get settingsAboutTermsDesc;

  /// settingsAboutPrivacy
  ///
  /// In en, this message translates to:
  /// **'Privacy Policy'**
  String get settingsAboutPrivacy;

  /// settingsAboutPrivacyDesc
  ///
  /// In en, this message translates to:
  /// **'How your data is handled'**
  String get settingsAboutPrivacyDesc;

  /// settingsPremiumTitle
  ///
  /// In en, this message translates to:
  /// **'DreamPlayer Premium'**
  String get settingsPremiumTitle;

  /// settingsPremiumChecking
  ///
  /// In en, this message translates to:
  /// **'Checking your purchase…'**
  String get settingsPremiumChecking;

  /// settingsPremiumThanks
  ///
  /// In en, this message translates to:
  /// **'Thank you for supporting DreamPlayer'**
  String get settingsPremiumThanks;

  /// settingsPremiumUnlockDesc
  ///
  /// In en, this message translates to:
  /// **'Unlock all premium features'**
  String get settingsPremiumUnlockDesc;

  /// settingsRestorePurchases
  ///
  /// In en, this message translates to:
  /// **'Restore Purchases'**
  String get settingsRestorePurchases;

  /// settingsRestoreDesc
  ///
  /// In en, this message translates to:
  /// **'Restore or view subscription'**
  String get settingsRestoreDesc;

  /// settingsRedeemCode
  ///
  /// In en, this message translates to:
  /// **'Redeem code'**
  String get settingsRedeemCode;

  /// settingsThumbSmall
  ///
  /// In en, this message translates to:
  /// **'Small'**
  String get settingsThumbSmall;

  /// settingsThumbMedium
  ///
  /// In en, this message translates to:
  /// **'Medium'**
  String get settingsThumbMedium;

  /// settingsThumbLarge
  ///
  /// In en, this message translates to:
  /// **'Large'**
  String get settingsThumbLarge;

  /// settingsThumbDescSmall
  ///
  /// In en, this message translates to:
  /// **'Current size - densest list'**
  String get settingsThumbDescSmall;

  /// settingsThumbDescMedium
  ///
  /// In en, this message translates to:
  /// **'Bigger artwork, still compact'**
  String get settingsThumbDescMedium;

  /// settingsThumbDescLarge
  ///
  /// In en, this message translates to:
  /// **'Best on tablets - automatically reduced on narrow phones'**
  String get settingsThumbDescLarge;

  /// settingsEpisodeThumbnails
  ///
  /// In en, this message translates to:
  /// **'Episode thumbnails'**
  String get settingsEpisodeThumbnails;

  /// settingsLibraryView
  ///
  /// In en, this message translates to:
  /// **'Library view'**
  String get settingsLibraryView;

  /// settingsViewPoster
  ///
  /// In en, this message translates to:
  /// **'Poster'**
  String get settingsViewPoster;

  /// settingsViewCompact
  ///
  /// In en, this message translates to:
  /// **'Compact'**
  String get settingsViewCompact;

  /// settingsViewList
  ///
  /// In en, this message translates to:
  /// **'List'**
  String get settingsViewList;

  /// settingsViewDescPoster
  ///
  /// In en, this message translates to:
  /// **'Full poster cards with title and subtitle'**
  String get settingsViewDescPoster;

  /// settingsViewDescCompact
  ///
  /// In en, this message translates to:
  /// **'Smaller artwork and a shorter text block - fit more titles'**
  String get settingsViewDescCompact;

  /// settingsViewDescList
  ///
  /// In en, this message translates to:
  /// **'One wide row per title with artwork on the left'**
  String get settingsViewDescList;

  /// settingsItemsPerRow
  ///
  /// In en, this message translates to:
  /// **'Items per row'**
  String get settingsItemsPerRow;

  /// settingsPerRow
  ///
  /// In en, this message translates to:
  /// **'{count} per row'**
  String settingsPerRow(int count);

  /// settingsFitWidth
  ///
  /// In en, this message translates to:
  /// **'Fit to the screen width'**
  String get settingsFitWidth;

  /// settingsCappedNarrow
  ///
  /// In en, this message translates to:
  /// **'Capped on narrow screens so cards stay readable'**
  String get settingsCappedNarrow;

  /// settingsAccentColour
  ///
  /// In en, this message translates to:
  /// **'Accent colour'**
  String get settingsAccentColour;

  /// settingsHideSpoilers
  ///
  /// In en, this message translates to:
  /// **'Hide spoilers'**
  String get settingsHideSpoilers;

  /// settingsHideSpoilersDesc
  ///
  /// In en, this message translates to:
  /// **'Blur artwork and hide descriptions of episodes you have not watched'**
  String get settingsHideSpoilersDesc;

  /// settingsFontTitle
  ///
  /// In en, this message translates to:
  /// **'Font'**
  String get settingsFontTitle;

  /// settingsButtonsHighlights
  ///
  /// In en, this message translates to:
  /// **'Buttons, highlights, player UI'**
  String get settingsButtonsHighlights;

  /// settingsAppIconTitle
  ///
  /// In en, this message translates to:
  /// **'App icon'**
  String get settingsAppIconTitle;

  /// settingsIconUpdated
  ///
  /// In en, this message translates to:
  /// **'Icon updated to {label}. Your launcher may take a moment to refresh it.'**
  String settingsIconUpdated(String label);

  /// settingsSearchFonts
  ///
  /// In en, this message translates to:
  /// **'Search fonts'**
  String get settingsSearchFonts;

  /// settingsPlatformDefault
  ///
  /// In en, this message translates to:
  /// **'Platform default'**
  String get settingsPlatformDefault;

  /// settingsNoFontMatches
  ///
  /// In en, this message translates to:
  /// **'No font matches that name'**
  String get settingsNoFontMatches;

  /// settingsSyncPushDesc
  ///
  /// In en, this message translates to:
  /// **'Push watched + resume to SIMKL'**
  String get settingsSyncPushDesc;

  /// settingsSyncLast
  ///
  /// In en, this message translates to:
  /// **'Last synced {when}'**
  String settingsSyncLast(String when);

  /// settingsPassthroughAuto
  ///
  /// In en, this message translates to:
  /// **'Auto - passthrough when HDMI detected'**
  String get settingsPassthroughAuto;

  /// settingsPassthroughOff
  ///
  /// In en, this message translates to:
  /// **'Off - decode to PCM (default)'**
  String get settingsPassthroughOff;

  /// settingsIncludedPro
  ///
  /// In en, this message translates to:
  /// **'Included with Pro'**
  String get settingsIncludedPro;

  /// settingsMadeWith
  ///
  /// In en, this message translates to:
  /// **'Made with ❤️ by Mangesh Ghodke'**
  String get settingsMadeWith;

  /// settingsProviderExternal
  ///
  /// In en, this message translates to:
  /// **'External'**
  String get settingsProviderExternal;

  /// settingsProviderSelected
  ///
  /// In en, this message translates to:
  /// **'Selected'**
  String get settingsProviderSelected;

  /// settingsAc3StatusNote
  ///
  /// In en, this message translates to:
  /// **'Enable \"Transcode audio to AC3\" above for these gains to take effect.'**
  String get settingsAc3StatusNote;

  /// settingsSimklTimedOut
  ///
  /// In en, this message translates to:
  /// **'Timed out - try again.'**
  String get settingsSimklTimedOut;

  /// settingsIconFailed
  ///
  /// In en, this message translates to:
  /// **'Could not change the icon on this device.'**
  String get settingsIconFailed;

  /// settingsFaqEngineQ
  ///
  /// In en, this message translates to:
  /// **'Which playback engine should I use?'**
  String get settingsFaqEngineQ;

  /// settingsFaqEngineA
  ///
  /// In en, this message translates to:
  /// **'DreamPlayer offers two engines on Android:\n\n• Media3 (default) - hardware-accelerated, supports Dolby Vision, HDR10, HDR10+, and all audio codecs via FFmpeg. Best for most users.\n\n• libmpv - software fallback using FFmpeg. Slower but handles some edge-case formats Media3 cannot decode. Does not support Dolby Vision or HDR passthrough.\n\nUse Media3 unless a specific file fails to play, in which case try libmpv from the error screen.'**
  String get settingsFaqEngineA;

  /// settingsFaqRefreshQ
  ///
  /// In en, this message translates to:
  /// **'How do I refresh network share listings?'**
  String get settingsFaqRefreshQ;

  /// settingsFaqRefreshA
  ///
  /// In en, this message translates to:
  /// **'Pull down on any folder listing in SMB, WebDAV, FTP, DLNA, or Jellyfin to refresh. This is useful when you add, rename, or delete files on your NAS or PC and want to see the changes without navigating back to the server list.'**
  String get settingsFaqRefreshA;

  /// settingsFaqNamingQ
  ///
  /// In en, this message translates to:
  /// **'How should I name my files for TMDB metadata?'**
  String get settingsFaqNamingQ;

  /// settingsFaqNamingA
  ///
  /// In en, this message translates to:
  /// **'DreamPlayer tries to match filenames against The Movie Database (TMDB) to fetch posters, titles, ratings, and other metadata.\n\nBest results come from clean names:\n  Dune (2021)\n  The Matrix 1999\n  Breaking Bad S01E01\n\nThese are automatically cleaned up (quality tags like 1080p, WEB-DL, and release group tags like -RARBG are stripped before searching).\n\nYou can also manually fix a match: open the file\'s details screen, tap \"Fix match\", and search for the right title yourself. That search covers every metadata provider you have configured, so it will find the title even if it is not on TMDB.'**
  String get settingsFaqNamingA;

  /// settingsFaqProvidersQ
  ///
  /// In en, this message translates to:
  /// **'Do I need TMDB, or can I use TheTVDB only?'**
  String get settingsFaqProvidersQ;

  /// settingsFaqProvidersA
  ///
  /// In en, this message translates to:
  /// **'Either one works on its own - you can use TMDB only, TheTVDB only, or both.\n\nTMDB stays the primary provider because it covers movies and series most completely. TheTVDB is optional and kicks in when TMDB has no confident match for a file, which is common for some anime and older or more obscure series. If you only add a TheTVDB key and leave TMDB unset, it simply becomes your provider and everything still works.\n\nTo set one up, go to Settings → Metadata. Get a free TMDB key at themoviedb.org → Settings → API → Create, and a TheTVDB v4 key at thetvdb.com/api. TheTVDB also asks for a Subscriber PIN on some accounts - leave it blank if yours does not need one.\n\nKeys are stored in the platform secure store (Android Keystore / iOS Keychain), never in plain text.\n\nYou do not need to pick a provider anywhere else: \"Get info\" and \"Fix match\" search everything you have configured and show one combined result list, so a title that is only on TheTVDB will still turn up.'**
  String get settingsFaqProvidersA;

  /// homeNoVideosFound
  ///
  /// In en, this message translates to:
  /// **'No videos found. Grant Photos & videos access and retry.'**
  String get homeNoVideosFound;

  /// homeGroupName
  ///
  /// In en, this message translates to:
  /// **'Group name'**
  String get homeGroupName;

  /// homeGroupNameHint
  ///
  /// In en, this message translates to:
  /// **'e.g. Girls und Panzer das Finale'**
  String get homeGroupNameHint;

  /// homeGroup
  ///
  /// In en, this message translates to:
  /// **'Group'**
  String get homeGroup;

  /// homeUngroupTitle
  ///
  /// In en, this message translates to:
  /// **'Ungroup \"{name}\"?'**
  String homeUngroupTitle(String name);

  /// homeUngroupDesc
  ///
  /// In en, this message translates to:
  /// **'The folders will appear as separate cards again.'**
  String get homeUngroupDesc;

  /// homeUngroup
  ///
  /// In en, this message translates to:
  /// **'Ungroup'**
  String get homeUngroup;

  /// homeDeleteFileTitle
  ///
  /// In en, this message translates to:
  /// **'Delete file?'**
  String get homeDeleteFileTitle;

  /// homeDeleteFileBody
  ///
  /// In en, this message translates to:
  /// **'This permanently deletes the file from your device. It cannot be undone.'**
  String get homeDeleteFileBody;

  /// homeExpandedInto
  ///
  /// In en, this message translates to:
  /// **'\"{name}\" expanded into {count} items'**
  String homeExpandedInto(String name, int count);

  /// homeAddedToLibrary
  ///
  /// In en, this message translates to:
  /// **'\"{name}\" added to your library'**
  String homeAddedToLibrary(String name);

  /// homeRemovedGroupBody
  ///
  /// In en, this message translates to:
  /// **'\"{name}\" and all its seasons will no longer appear here. The files stay on your device.'**
  String homeRemovedGroupBody(String name);

  /// homeRemovedFolderBody
  ///
  /// In en, this message translates to:
  /// **'\"{name}\" will no longer appear here. The files stay on your device.'**
  String homeRemovedFolderBody(String name);

  /// homeRemovedItemsBody
  ///
  /// In en, this message translates to:
  /// **'{count} items will no longer appear here. The files stay on your device.'**
  String homeRemovedItemsBody(int count);

  /// homeRemovedVideoBody
  ///
  /// In en, this message translates to:
  /// **'\"{title}\" will no longer appear here.'**
  String homeRemovedVideoBody(String title);

  /// homeDeleteFileFromDevice
  ///
  /// In en, this message translates to:
  /// **'Delete file from device'**
  String get homeDeleteFileFromDevice;

  /// homeClearSelection
  ///
  /// In en, this message translates to:
  /// **'Clear selection'**
  String get homeClearSelection;

  /// homeSearchLibrary
  ///
  /// In en, this message translates to:
  /// **'Search library'**
  String get homeSearchLibrary;

  /// homeFileNotFound
  ///
  /// In en, this message translates to:
  /// **'File not found - it may have been deleted.'**
  String get homeFileNotFound;

  /// homeWifiTransfer
  ///
  /// In en, this message translates to:
  /// **'WiFi file transfer'**
  String get homeWifiTransfer;

  /// homeWifiTransferDesc
  ///
  /// In en, this message translates to:
  /// **'Send videos from a PC browser'**
  String get homeWifiTransferDesc;

  /// homePlexDesc
  ///
  /// In en, this message translates to:
  /// **'Browse your Plex server'**
  String get homePlexDesc;

  /// homeAddFolderDesc
  ///
  /// In en, this message translates to:
  /// **'A TV-show folder, a movie folder…'**
  String get homeAddFolderDesc;

  /// on state label
  ///
  /// In en, this message translates to:
  /// **'On'**
  String get playerOnLabel;

  /// playerProfileSave
  ///
  /// In en, this message translates to:
  /// **'Save picture profile'**
  String get playerProfileSave;

  /// playerProfileName
  ///
  /// In en, this message translates to:
  /// **'Profile name'**
  String get playerProfileName;

  /// playerProfileNameHint
  ///
  /// In en, this message translates to:
  /// **'e.g. Cinema'**
  String get playerProfileNameHint;

  /// playerChapterNShort
  ///
  /// In en, this message translates to:
  /// **'Chapter {n}'**
  String playerChapterNShort(int n);

  /// playerSeekFailed
  ///
  /// In en, this message translates to:
  /// **'Seek failed: {error}'**
  String playerSeekFailed(String error);

  /// playerScreenFlip
  ///
  /// In en, this message translates to:
  /// **'Screen flip'**
  String get playerScreenFlip;

  /// playerVolumeAmpChannels
  ///
  /// In en, this message translates to:
  /// **'Volume Amplification & Channels'**
  String get playerVolumeAmpChannels;

  /// playerVolumeAmpOff
  ///
  /// In en, this message translates to:
  /// **'Off (enable Transcode audio to AC3 in Settings)'**
  String get playerVolumeAmpOff;

  /// playerVolumeAmpBypassed
  ///
  /// In en, this message translates to:
  /// **'Bypassed (native AC-3 / DTS passthrough)'**
  String get playerVolumeAmpBypassed;

  /// playerVolumeAmpEnable
  ///
  /// In en, this message translates to:
  /// **'Enable \"Transcode audio to AC3\" in Settings → Audio for this to apply.'**
  String get playerVolumeAmpEnable;

  /// playerVolumeAmpBypassNote
  ///
  /// In en, this message translates to:
  /// **'Bypassed on native AC-3 / DTS passthrough (enable \"Apply transcode to all formats\" in Settings → Audio to amplify).'**
  String get playerVolumeAmpBypassNote;

  /// playerABRepeat
  ///
  /// In en, this message translates to:
  /// **'A-B repeat'**
  String get playerABRepeat;

  /// playerABPickB
  ///
  /// In en, this message translates to:
  /// **'A {time} - pick B'**
  String playerABPickB(String time);

  /// playerABSetA
  ///
  /// In en, this message translates to:
  /// **'Set A to current position'**
  String get playerABSetA;

  /// playerABSetB
  ///
  /// In en, this message translates to:
  /// **'Set B to current position'**
  String get playerABSetB;

  /// playerNightModeOnDesc
  ///
  /// In en, this message translates to:
  /// **'On - compressed dynamic range'**
  String get playerNightModeOnDesc;

  /// playerSleepEndOfVideoShort
  ///
  /// In en, this message translates to:
  /// **'End of video'**
  String get playerSleepEndOfVideoShort;

  /// playerSleepMinutes
  ///
  /// In en, this message translates to:
  /// **'{count} minutes'**
  String playerSleepMinutes(int count);

  /// playerSleepLeft
  ///
  /// In en, this message translates to:
  /// **'{time} left'**
  String playerSleepLeft(String time);

  /// playerAudioLater
  ///
  /// In en, this message translates to:
  /// **'+{seconds} s (audio later)'**
  String playerAudioLater(String seconds);

  /// playerAudioEarlier
  ///
  /// In en, this message translates to:
  /// **'{seconds} s (audio earlier)'**
  String playerAudioEarlier(String seconds);

  /// playerSkipIntro
  ///
  /// In en, this message translates to:
  /// **'Skip intro'**
  String get playerSkipIntro;

  /// playerSkipRecap
  ///
  /// In en, this message translates to:
  /// **'Skip recap'**
  String get playerSkipRecap;

  /// playerSkipCredits
  ///
  /// In en, this message translates to:
  /// **'Skip credits'**
  String get playerSkipCredits;

  /// playerSkipTo
  ///
  /// In en, this message translates to:
  /// **'to {time}'**
  String playerSkipTo(String time);

  /// playerSaveCurrentProfile
  ///
  /// In en, this message translates to:
  /// **'Save current as…'**
  String get playerSaveCurrentProfile;

  /// playerDeleteProfile
  ///
  /// In en, this message translates to:
  /// **'Delete profile'**
  String get playerDeleteProfile;

  /// playerProfileSaved
  ///
  /// In en, this message translates to:
  /// **'Saved profile \"{name}\"'**
  String playerProfileSaved(String name);

  /// playerProfileSaveFailed
  ///
  /// In en, this message translates to:
  /// **'Could not save (name empty or store full)'**
  String get playerProfileSaveFailed;

  /// playerNoProfiles
  ///
  /// In en, this message translates to:
  /// **'No saved profiles yet.'**
  String get playerNoProfiles;

  /// playerBrowseDeviceStorage
  ///
  /// In en, this message translates to:
  /// **'Browse device storage…'**
  String get playerBrowseDeviceStorage;

  /// playerSubtitlesOnNas
  ///
  /// In en, this message translates to:
  /// **'Subtitles on NAS'**
  String get playerSubtitlesOnNas;

  /// playerInfoDuration
  ///
  /// In en, this message translates to:
  /// **'Duration'**
  String get playerInfoDuration;

  /// playerInfoVideoFps
  ///
  /// In en, this message translates to:
  /// **'Video fps'**
  String get playerInfoVideoFps;

  /// playerInfoVideoBitrate
  ///
  /// In en, this message translates to:
  /// **'Video bitrate'**
  String get playerInfoVideoBitrate;

  /// playerInfoVideoDecoder
  ///
  /// In en, this message translates to:
  /// **'Video decoder'**
  String get playerInfoVideoDecoder;

  /// playerInfoAudioCodec
  ///
  /// In en, this message translates to:
  /// **'Audio codec'**
  String get playerInfoAudioCodec;

  /// playerInfoAudioChannels
  ///
  /// In en, this message translates to:
  /// **'Audio channels'**
  String get playerInfoAudioChannels;

  /// playerInfoAudioBitrate
  ///
  /// In en, this message translates to:
  /// **'Audio bitrate'**
  String get playerInfoAudioBitrate;

  /// playerInfoAudioSampleRate
  ///
  /// In en, this message translates to:
  /// **'Audio sample rate'**
  String get playerInfoAudioSampleRate;

  /// playerInfoAudioDecoder
  ///
  /// In en, this message translates to:
  /// **'Audio decoder'**
  String get playerInfoAudioDecoder;

  /// playerInfoArtist
  ///
  /// In en, this message translates to:
  /// **'Artist'**
  String get playerInfoArtist;

  /// playerInfoAlbum
  ///
  /// In en, this message translates to:
  /// **'Album'**
  String get playerInfoAlbum;

  /// playerInfoLyrics
  ///
  /// In en, this message translates to:
  /// **'Lyrics'**
  String get playerInfoLyrics;

  /// playerInfoSyncedLrc
  ///
  /// In en, this message translates to:
  /// **'Synced (LRC)'**
  String get playerInfoSyncedLrc;

  /// playerInfoPlainText
  ///
  /// In en, this message translates to:
  /// **'Plain text'**
  String get playerInfoPlainText;

  /// playerInfoFormatCodec
  ///
  /// In en, this message translates to:
  /// **'Format / codec'**
  String get playerInfoFormatCodec;

  /// playerInfoSampleRate
  ///
  /// In en, this message translates to:
  /// **'Sample rate'**
  String get playerInfoSampleRate;

  /// playerInfoBitDepth
  ///
  /// In en, this message translates to:
  /// **'Bit depth'**
  String get playerInfoBitDepth;

  /// playerInfoBitRate
  ///
  /// In en, this message translates to:
  /// **'Bit rate'**
  String get playerInfoBitRate;

  /// playerInfoQuality
  ///
  /// In en, this message translates to:
  /// **'Quality'**
  String get playerInfoQuality;

  /// playerInfoFileLocation
  ///
  /// In en, this message translates to:
  /// **'File location'**
  String get playerInfoFileLocation;

  /// playerInfoUnknown
  ///
  /// In en, this message translates to:
  /// **'Unknown'**
  String get playerInfoUnknown;

  /// playerUpscaled
  ///
  /// In en, this message translates to:
  /// **'Upscaled'**
  String get playerUpscaled;

  /// playerPassThroughDecode
  ///
  /// In en, this message translates to:
  /// **'Passthrough (a decode)'**
  String get playerPassThroughDecode;

  /// playerSwDecode
  ///
  /// In en, this message translates to:
  /// **'SW (a decode)'**
  String get playerSwDecode;

  /// playerHwDecodeV
  ///
  /// In en, this message translates to:
  /// **'HW (v decode)'**
  String get playerHwDecodeV;

  /// playerSwDecodeV
  ///
  /// In en, this message translates to:
  /// **'SW (v decode)'**
  String get playerSwDecodeV;

  /// playerHwDecodeA
  ///
  /// In en, this message translates to:
  /// **'HW (a decode)'**
  String get playerHwDecodeA;

  /// playerSwDecodeA
  ///
  /// In en, this message translates to:
  /// **'SW (a decode)'**
  String get playerSwDecodeA;

  /// playerHdrToneMapped
  ///
  /// In en, this message translates to:
  /// **'Tone-mapped SDR'**
  String get playerHdrToneMapped;

  /// playerHdrOutput
  ///
  /// In en, this message translates to:
  /// **'HDR output'**
  String get playerHdrOutput;

  /// playerSubtitleDelayLiveNote
  ///
  /// In en, this message translates to:
  /// **'Live on iOS · reopens at same position on Android'**
  String get playerSubtitleDelayLiveNote;

  /// playerChapterCount
  ///
  /// In en, this message translates to:
  /// **'{count} chapters'**
  String playerChapterCount(int count);

  /// anime4k preset label
  ///
  /// In en, this message translates to:
  /// **'Preset'**
  String get playerAnime4kPreset;

  /// picture profiles heading
  ///
  /// In en, this message translates to:
  /// **'Profiles'**
  String get playerProfiles;

  /// licensesCopyPath
  ///
  /// In en, this message translates to:
  /// **'Copy the path'**
  String get licensesCopyPath;

  /// licensesPreparing
  ///
  /// In en, this message translates to:
  /// **'Preparing the archive…'**
  String get licensesPreparing;

  /// licensesPathCopied
  ///
  /// In en, this message translates to:
  /// **'Path copied. In the Files app, open \"On My iPad\" → DreamPlayer.'**
  String get licensesPathCopied;

  /// licensesLibsmb2Source
  ///
  /// In en, this message translates to:
  /// **'libsmb2 source and object code'**
  String get licensesLibsmb2Source;

  /// licensesLibsmb2Note
  ///
  /// In en, this message translates to:
  /// **'libsmb2 is licensed under the GNU Lesser General Public License v2.1. On iOS it is linked into this app, so LGPL-2.1 section 6(a) requires its object code to accompany the app, so that you can modify libsmb2 and relink it. The archive holds the compiled object files, the complete libsmb2 sources, the license and instructions for relinking.'**
  String get licensesLibsmb2Note;

  /// licensesIntro
  ///
  /// In en, this message translates to:
  /// **'DreamPlayer is free software released under the GNU General Public License v3.0 (or any later version). It is built from the open-source components below; their full license texts are distributed with the app in the source repository\'s NOTICE file.'**
  String get licensesIntro;

  /// licensesSourceAvailable
  ///
  /// In en, this message translates to:
  /// **'The complete source code for this application is available under the GNU General Public License v3.0 at:'**
  String get licensesSourceAvailable;

  /// libraryOnDevice
  ///
  /// In en, this message translates to:
  /// **'On device'**
  String get libraryOnDevice;

  /// libraryFoldersCount
  ///
  /// In en, this message translates to:
  /// **'{count} folders'**
  String libraryFoldersCount(int count);

  /// librarySearchGroupItems
  ///
  /// In en, this message translates to:
  /// **'Group · {count} items'**
  String librarySearchGroupItems(int count);

  /// librarySearchHint
  ///
  /// In en, this message translates to:
  /// **'Search your library'**
  String get librarySearchHint;

  /// librarySearchNoMatch
  ///
  /// In en, this message translates to:
  /// **'Nothing in your library matches “{query}”.'**
  String librarySearchNoMatch(String query);

  /// librarySearchHelp
  ///
  /// In en, this message translates to:
  /// **'Search by title, folder or file name.\nOnly what is already in your library is searched.'**
  String get librarySearchHelp;

  /// libraryCantOpen
  ///
  /// In en, this message translates to:
  /// **'Can\'t open this file - its source is unavailable.'**
  String get libraryCantOpen;

  /// markAsWatched
  ///
  /// In en, this message translates to:
  /// **'Mark as watched'**
  String get markAsWatched;

  /// markAsUnwatched
  ///
  /// In en, this message translates to:
  /// **'Mark as unwatched'**
  String get markAsUnwatched;

  /// folderJellyfinNotSignedIn
  ///
  /// In en, this message translates to:
  /// **'Jellyfin server is not signed in - open the Jellyfin screen and sign in first.'**
  String get folderJellyfinNotSignedIn;

  /// folderSubtitleLabel
  ///
  /// In en, this message translates to:
  /// **'Subtitle {n} · {ext}'**
  String folderSubtitleLabel(int n, String ext);

  /// folderSimklMarked
  ///
  /// In en, this message translates to:
  /// **'Marked {count} as watched from SIMKL'**
  String folderSimklMarked(int count);

  /// folderSeasons
  ///
  /// In en, this message translates to:
  /// **'Seasons'**
  String get folderSeasons;

  /// folderOneVideo
  ///
  /// In en, this message translates to:
  /// **'1 video'**
  String get folderOneVideo;

  /// folderVideos
  ///
  /// In en, this message translates to:
  /// **'{count} videos'**
  String folderVideos(int count);

  /// folderOneFolder
  ///
  /// In en, this message translates to:
  /// **'1 folder'**
  String get folderOneFolder;

  /// folderFolders
  ///
  /// In en, this message translates to:
  /// **'{count} folders'**
  String folderFolders(int count);

  /// folderSeasonTitle
  ///
  /// In en, this message translates to:
  /// **'Season {season}'**
  String folderSeasonTitle(int season);

  /// folderSeasonWithName
  ///
  /// In en, this message translates to:
  /// **'Season {season} · {name}'**
  String folderSeasonWithName(int season, String name);

  /// ftpPortInvalid
  ///
  /// In en, this message translates to:
  /// **'Enter a valid port (1–65535)'**
  String get ftpPortInvalid;

  /// ftpNameHint
  ///
  /// In en, this message translates to:
  /// **'e.g. Home NAS'**
  String get ftpNameHint;

  /// ftpHostHint
  ///
  /// In en, this message translates to:
  /// **'192.168.1.16 or nas.local'**
  String get ftpHostHint;

  /// commonMore
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get commonMore;

  /// commonLess
  ///
  /// In en, this message translates to:
  /// **'Less'**
  String get commonLess;

  /// movieTrailer
  ///
  /// In en, this message translates to:
  /// **'Trailer'**
  String get movieTrailer;

  /// serverAlternateUrl
  ///
  /// In en, this message translates to:
  /// **'Alternate address'**
  String get serverAlternateUrl;

  /// serverAltUrlHint
  ///
  /// In en, this message translates to:
  /// **'e.g. https://public.example.com:8443/dav'**
  String get serverAltUrlHint;

  /// serverHttpsInsecure
  ///
  /// In en, this message translates to:
  /// **'HTTP sends the password insecurely. Use HTTPS when connecting over the internet.'**
  String get serverHttpsInsecure;

  /// serverTrustSelfSigned
  ///
  /// In en, this message translates to:
  /// **'Trust HTTPS servers without a CA certificate (NAS, Nextcloud, etc.)'**
  String get serverTrustSelfSigned;

  /// serverCustomHeaders
  ///
  /// In en, this message translates to:
  /// **'Custom headers'**
  String get serverCustomHeaders;

  /// serverCustomHeadersHint
  ///
  /// In en, this message translates to:
  /// **'CF-Access-Client-Id: abc123\nCF-Access-Client-Secret: 456def'**
  String get serverCustomHeadersHint;

  /// serverCustomHeadersDesc
  ///
  /// In en, this message translates to:
  /// **'One \"Name: value\" per line, sent on every request to this server. Leave empty unless you are behind a proxy or Zero Trust login.'**
  String get serverCustomHeadersDesc;

  /// webdavBookmarkedExpanded
  ///
  /// In en, this message translates to:
  /// **'Bookmarked {folder} to Home - {count} items (WebDAV · {server})'**
  String webdavBookmarkedExpanded(String folder, int count, String server);

  /// jellyfinSeasonLabel
  ///
  /// In en, this message translates to:
  /// **'Season'**
  String get jellyfinSeasonLabel;

  /// jellyfinSignedIn
  ///
  /// In en, this message translates to:
  /// **'Signed in to {name}'**
  String jellyfinSignedIn(String name);

  /// jellyfinConnectedDetail
  ///
  /// In en, this message translates to:
  /// **'Connected - {name} ({version})'**
  String jellyfinConnectedDetail(String name, String version);

  /// jellyfinScanning
  ///
  /// In en, this message translates to:
  /// **'Scanning…'**
  String get jellyfinScanning;

  /// jellyfinNameHint
  ///
  /// In en, this message translates to:
  /// **'e.g. Home Jellyfin'**
  String get jellyfinNameHint;

  /// jellyfinUrlHint
  ///
  /// In en, this message translates to:
  /// **'http://192.168.1.16:8096'**
  String get jellyfinUrlHint;

  /// jellyfinAltUrlHint
  ///
  /// In en, this message translates to:
  /// **'e.g. https://public.example.com:8096'**
  String get jellyfinAltUrlHint;

  /// smbBookmarkedExpanded
  ///
  /// In en, this message translates to:
  /// **'Bookmarked {folder} to Home - {count} items (SMB · {server})'**
  String smbBookmarkedExpanded(String folder, int count, String server);

  /// smbCouldNotOpen
  ///
  /// In en, this message translates to:
  /// **'Could not open {name}'**
  String smbCouldNotOpen(String name);

  /// smbSearchFailed
  ///
  /// In en, this message translates to:
  /// **'Search failed: {error}'**
  String smbSearchFailed(String error);

  /// smbTestFailed
  ///
  /// In en, this message translates to:
  /// **'Failed: {error}'**
  String smbTestFailed(String error);

  /// smbUnknownError
  ///
  /// In en, this message translates to:
  /// **'unknown error'**
  String get smbUnknownError;

  /// smbNameHint
  ///
  /// In en, this message translates to:
  /// **'e.g. Living room NAS'**
  String get smbNameHint;

  /// smbHostHint
  ///
  /// In en, this message translates to:
  /// **'192.168.1.10 or nas.local'**
  String get smbHostHint;

  /// smbAltHint
  ///
  /// In en, this message translates to:
  /// **'e.g. public IP or 2nd hostname:port'**
  String get smbAltHint;

  /// upnpSubtitleLabel
  ///
  /// In en, this message translates to:
  /// **'Subtitle {n} · {ext}'**
  String upnpSubtitleLabel(int n, String ext);

  /// upnpIosSteps
  ///
  /// In en, this message translates to:
  /// **'1. Allow Local Network when prompted (Settings → Privacy & Security → Local Network → DreamPlayer).\n2. iPad and the server must be on the same Wi-Fi.\n3. Tap Discover again after granting.'**
  String get upnpIosSteps;

  /// plexRemoveServer
  ///
  /// In en, this message translates to:
  /// **'Remove server'**
  String get plexRemoveServer;

  /// plexRemoveServerBody
  ///
  /// In en, this message translates to:
  /// **'Remove {name} from your Plex list?'**
  String plexRemoveServerBody(String name);

  /// plexConnectTitle
  ///
  /// In en, this message translates to:
  /// **'Connect to a Plex Media Server'**
  String get plexConnectTitle;

  /// plexConnectDesc
  ///
  /// In en, this message translates to:
  /// **'Browse and play movies and shows on your Plex server over the local network.'**
  String get plexConnectDesc;

  /// plexLibraries
  ///
  /// In en, this message translates to:
  /// **'Libraries'**
  String get plexLibraries;

  /// plexServerAddressRequired
  ///
  /// In en, this message translates to:
  /// **'Enter the server address.'**
  String get plexServerAddressRequired;

  /// plexTesting
  ///
  /// In en, this message translates to:
  /// **'Testing…'**
  String get plexTesting;

  /// plexConnectedDetail
  ///
  /// In en, this message translates to:
  /// **'Connected ({name})'**
  String plexConnectedDetail(String name);

  /// plexConnectedDetailVersion
  ///
  /// In en, this message translates to:
  /// **'Connected ({name} · {version})'**
  String plexConnectedDetailVersion(String name, String version);

  /// plexAddServer
  ///
  /// In en, this message translates to:
  /// **'Add Plex server'**
  String get plexAddServer;

  /// plexEditServer
  ///
  /// In en, this message translates to:
  /// **'Edit Plex server'**
  String get plexEditServer;

  /// plexNameHint
  ///
  /// In en, this message translates to:
  /// **'e.g. Living room Plex'**
  String get plexNameHint;

  /// plexUrlHint
  ///
  /// In en, this message translates to:
  /// **'http://192.168.1.10:32400'**
  String get plexUrlHint;

  /// plexUsername
  ///
  /// In en, this message translates to:
  /// **'Plex username'**
  String get plexUsername;

  /// plexSelfSigned
  ///
  /// In en, this message translates to:
  /// **'Allow self-signed certificates'**
  String get plexSelfSigned;

  /// plexAddServerShort
  ///
  /// In en, this message translates to:
  /// **'Add server'**
  String get plexAddServerShort;

  /// commonUp
  ///
  /// In en, this message translates to:
  /// **'Up'**
  String get commonUp;

  /// fbCouldNotStart
  ///
  /// In en, this message translates to:
  /// **'Could not start: {name}'**
  String fbCouldNotStart(String name);

  /// fbDeleteOneTitle
  ///
  /// In en, this message translates to:
  /// **'Delete 1 item?'**
  String get fbDeleteOneTitle;

  /// fbDeleteManyTitle
  ///
  /// In en, this message translates to:
  /// **'Delete {count} items?'**
  String fbDeleteManyTitle(int count);

  /// fbDeleteFolderBody
  ///
  /// In en, this message translates to:
  /// **'This permanently deletes the selected items, INCLUDING the contents of any folder, from the device. It cannot be undone.'**
  String get fbDeleteFolderBody;

  /// fbDeleteFilesBody
  ///
  /// In en, this message translates to:
  /// **'This permanently deletes the selected files from the device. It cannot be undone.'**
  String get fbDeleteFilesBody;

  /// fbRenamedTo
  ///
  /// In en, this message translates to:
  /// **'Renamed to {name}'**
  String fbRenamedTo(String name);

  /// fbMoveFailed
  ///
  /// In en, this message translates to:
  /// **'Could not move the files'**
  String get fbMoveFailed;

  /// fbCreateFolderFailed
  ///
  /// In en, this message translates to:
  /// **'Could not create the folder'**
  String get fbCreateFolderFailed;

  /// fbCreated
  ///
  /// In en, this message translates to:
  /// **'Created {name}'**
  String fbCreated(String name);

  /// fbCancelSelection
  ///
  /// In en, this message translates to:
  /// **'Cancel selection'**
  String get fbCancelSelection;

  /// fbAddToLibrary
  ///
  /// In en, this message translates to:
  /// **'Add this folder to library'**
  String get fbAddToLibrary;

  /// fbSelectionActions
  ///
  /// In en, this message translates to:
  /// **'Selection actions'**
  String get fbSelectionActions;

  /// fbRescanDrives
  ///
  /// In en, this message translates to:
  /// **'Rescan drives'**
  String get fbRescanDrives;

  /// fbRescanDrivesDesc
  ///
  /// In en, this message translates to:
  /// **'Pick up newly connected USB drives'**
  String get fbRescanDrivesDesc;

  /// fbRemoveFolder
  ///
  /// In en, this message translates to:
  /// **'Remove folder'**
  String get fbRemoveFolder;

  /// fbScanningFolders
  ///
  /// In en, this message translates to:
  /// **'Scanning folders…'**
  String get fbScanningFolders;

  /// fbOneFolderChecked
  ///
  /// In en, this message translates to:
  /// **'1 folder checked'**
  String get fbOneFolderChecked;

  /// fbFoldersChecked
  ///
  /// In en, this message translates to:
  /// **'{count} folders checked'**
  String fbFoldersChecked(int count);

  /// fbOneFolderUnreadable
  ///
  /// In en, this message translates to:
  /// **'1 folder could not be read'**
  String get fbOneFolderUnreadable;

  /// fbFoldersUnreadable
  ///
  /// In en, this message translates to:
  /// **'{count} folders could not be read'**
  String fbFoldersUnreadable(int count);

  /// fbLargeDrives
  ///
  /// In en, this message translates to:
  /// **'Large drives can take a while.'**
  String get fbLargeDrives;

  /// fbAllFilesAccessNeeded
  ///
  /// In en, this message translates to:
  /// **'All files access is needed to browse your storage'**
  String get fbAllFilesAccessNeeded;

  /// fbSelectedCount
  ///
  /// In en, this message translates to:
  /// **'{count} selected'**
  String fbSelectedCount(int count);

  /// fbDownloadingOne
  ///
  /// In en, this message translates to:
  /// **'Downloading 1 file to Download/DreamPlayer'**
  String get fbDownloadingOne;

  /// fbDownloadingFiles
  ///
  /// In en, this message translates to:
  /// **'Downloading {count} files to Download/DreamPlayer'**
  String fbDownloadingFiles(int count);

  /// fbSkippedOneFolder
  ///
  /// In en, this message translates to:
  /// **'skipped 1 folder'**
  String get fbSkippedOneFolder;

  /// fbSkippedFolders
  ///
  /// In en, this message translates to:
  /// **'skipped {count} folders'**
  String fbSkippedFolders(int count);

  /// ssChangeArtworkSeason
  ///
  /// In en, this message translates to:
  /// **'Change artwork for this season'**
  String get ssChangeArtworkSeason;

  /// ssRemoveSeason
  ///
  /// In en, this message translates to:
  /// **'Remove season'**
  String get ssRemoveSeason;

  /// ssRemoveSeasonBodyReal
  ///
  /// In en, this message translates to:
  /// **'\"{name}\" will be removed from your library. The files stay on your device.'**
  String ssRemoveSeasonBodyReal(String name);

  /// ssRemoveSeasonBodyView
  ///
  /// In en, this message translates to:
  /// **'\"{name}\" will no longer appear in this series view. The other seasons and the show stay in your library.'**
  String ssRemoveSeasonBodyView(String name);

  /// subDelayHint
  ///
  /// In en, this message translates to:
  /// **'Positive values show subtitles later than authored - use it to fix out-of-sync files.'**
  String get subDelayHint;

  /// subFontTitle
  ///
  /// In en, this message translates to:
  /// **'Subtitle font'**
  String get subFontTitle;

  /// subPickFromDevice
  ///
  /// In en, this message translates to:
  /// **'Pick a font file from this device…'**
  String get subPickFromDevice;

  /// subPickFromDeviceDesc
  ///
  /// In en, this message translates to:
  /// **'.ttf / .otf / .ttc - SD card, Downloads, Files'**
  String get subPickFromDeviceDesc;

  /// subCustomFontFile
  ///
  /// In en, this message translates to:
  /// **'Custom font file'**
  String get subCustomFontFile;

  /// subRemoveCustomFont
  ///
  /// In en, this message translates to:
  /// **'Remove custom font'**
  String get subRemoveCustomFont;

  /// subFromDevice
  ///
  /// In en, this message translates to:
  /// **'From device'**
  String get subFromDevice;

  /// subBuiltIn
  ///
  /// In en, this message translates to:
  /// **'Built-in'**
  String get subBuiltIn;

  /// detailsCouldNotListSmb
  ///
  /// In en, this message translates to:
  /// **'Could not list SMB folder'**
  String get detailsCouldNotListSmb;

  /// detailsCouldNotListWebdav
  ///
  /// In en, this message translates to:
  /// **'Could not list WebDAV folder'**
  String get detailsCouldNotListWebdav;

  /// detailsCouldNotListFtp
  ///
  /// In en, this message translates to:
  /// **'Could not list FTP folder'**
  String get detailsCouldNotListFtp;

  /// detailsCouldNotListDlna
  ///
  /// In en, this message translates to:
  /// **'Could not list DLNA folder'**
  String get detailsCouldNotListDlna;

  /// detailsChangeArtwork
  ///
  /// In en, this message translates to:
  /// **'Change artwork'**
  String get detailsChangeArtwork;

  /// artworkChangePoster
  ///
  /// In en, this message translates to:
  /// **'Change poster'**
  String get artworkChangePoster;

  /// artworkChangeBackdrop
  ///
  /// In en, this message translates to:
  /// **'Change backdrop'**
  String get artworkChangeBackdrop;

  /// artworkNoPosters
  ///
  /// In en, this message translates to:
  /// **'No posters available for this title.'**
  String get artworkNoPosters;

  /// artworkNoBackdrops
  ///
  /// In en, this message translates to:
  /// **'No backdrops available for this title.'**
  String get artworkNoBackdrops;

  /// opensubFallbackTitle
  ///
  /// In en, this message translates to:
  /// **'Subtitle {id}'**
  String opensubFallbackTitle(String id);

  /// opensubResultMeta
  ///
  /// In en, this message translates to:
  /// **'{downloads} downloads · ★ {rating}'**
  String opensubResultMeta(int downloads, String rating);

  /// ac3AllChannels
  ///
  /// In en, this message translates to:
  /// **'All Channels (Amplification)'**
  String get ac3AllChannels;

  /// ac3Front
  ///
  /// In en, this message translates to:
  /// **'Front (L / R)'**
  String get ac3Front;

  /// ac3Center
  ///
  /// In en, this message translates to:
  /// **'Center (Dialogue)'**
  String get ac3Center;

  /// ac3Surround
  ///
  /// In en, this message translates to:
  /// **'Surround (SL / SR)'**
  String get ac3Surround;

  /// ac3Mute
  ///
  /// In en, this message translates to:
  /// **'Mute {label}'**
  String ac3Mute(String label);

  /// ac3Unmute
  ///
  /// In en, this message translates to:
  /// **'Unmute {label}'**
  String ac3Unmute(String label);

  /// crashWhatHappened
  ///
  /// In en, this message translates to:
  /// **'What happened? (optional)'**
  String get crashWhatHappened;

  /// crashUseShareSheet
  ///
  /// In en, this message translates to:
  /// **'Use share sheet'**
  String get crashUseShareSheet;

  /// crashSubmit
  ///
  /// In en, this message translates to:
  /// **'Submit'**
  String get crashSubmit;

  /// crashAppCrashed
  ///
  /// In en, this message translates to:
  /// **'App crashed?'**
  String get crashAppCrashed;

  /// crashNoteSubtitle
  ///
  /// In en, this message translates to:
  /// **'Froze or crashed? Click to send debug logs to developer'**
  String get crashNoteSubtitle;

  /// groupPosterTitle
  ///
  /// In en, this message translates to:
  /// **'Choose poster'**
  String get groupPosterTitle;

  /// groupPosterSearchHint
  ///
  /// In en, this message translates to:
  /// **'Search…'**
  String get groupPosterSearchHint;

  /// commonSkip
  ///
  /// In en, this message translates to:
  /// **'Skip'**
  String get commonSkip;

  /// groupPosterPrompt
  ///
  /// In en, this message translates to:
  /// **'Search to pick a poster'**
  String get groupPosterPrompt;

  /// groupPosterTv
  ///
  /// In en, this message translates to:
  /// **'TV'**
  String get groupPosterTv;

  /// thetvdbAboutTooltip
  ///
  /// In en, this message translates to:
  /// **'About this metadata'**
  String get thetvdbAboutTooltip;

  /// fixWholeSeries
  ///
  /// In en, this message translates to:
  /// **'Whole series'**
  String get fixWholeSeries;

  /// fixNoSpecificSeason
  ///
  /// In en, this message translates to:
  /// **'No specific season'**
  String get fixNoSpecificSeason;

  /// updateInstallerFailed
  ///
  /// In en, this message translates to:
  /// **'The installer could not be opened.'**
  String get updateInstallerFailed;

  /// updateCurrent
  ///
  /// In en, this message translates to:
  /// **'Current'**
  String get updateCurrent;

  /// updateNew
  ///
  /// In en, this message translates to:
  /// **'New'**
  String get updateNew;

  /// updateFullChangelog
  ///
  /// In en, this message translates to:
  /// **'Full changelog'**
  String get updateFullChangelog;

  /// updateDownloadInstall
  ///
  /// In en, this message translates to:
  /// **'Download & install'**
  String get updateDownloadInstall;

  /// commonLater
  ///
  /// In en, this message translates to:
  /// **'Later'**
  String get commonLater;

  /// commonTryAgain
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get commonTryAgain;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'es', 'fr', 'ru', 'zh'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'es':
      return AppLocalizationsEs();
    case 'fr':
      return AppLocalizationsFr();
    case 'ru':
      return AppLocalizationsRu();
    case 'zh':
      return AppLocalizationsZh();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
