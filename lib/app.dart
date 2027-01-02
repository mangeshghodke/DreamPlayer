import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'l10n/app_localizations.dart';
import 'screens/home_screen.dart';
import 'screens/player_screen.dart';
import 'screens/settings_screen.dart';
import 'models/video_item.dart';
import 'services/accent_store.dart';
import 'services/entitlements.dart';
import 'services/font_store.dart';
import 'services/default_engine_store.dart';
import 'services/jellyfin_client.dart';
import 'services/language_service.dart';
import 'services/open_intent.dart';
import 'services/mouse_pointer_store.dart';
import 'theme/app_theme.dart';
import 'utils/tv_helper.dart';
import 'widgets/tv_mouse_pointer.dart';

/// Used by the "Open with" intent handler to navigate without a BuildContext.
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

/// Route observer so screens (e.g. Home) can refresh when a pushed route above
/// them pops back (file browser → Home, player → Home, "Open with" → Home).
final RouteObserver<ModalRoute<void>> appRouteObserver =
    RouteObserver<ModalRoute<void>>();

class DreamPlayerApp extends StatefulWidget {
  const DreamPlayerApp({super.key});

  @override
  State<DreamPlayerApp> createState() => _DreamPlayerAppState();
}

class _DreamPlayerAppState extends State<DreamPlayerApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _listenForIntents();
    // Remote-driven mouse pointer on TV: sync the global controller with the
    // stored pref so its HardwareKeyboard handler is (un)registered.
    unawaited(MousePointerStore.instance.load().then((_) {
      TvPointerController.instance.syncFromStore();
    }));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Coming back to the foreground is the moment to re-check the
    // entitlement: a subscription can lapse while the app is in the
    // background, and a purchase can be made elsewhere (the Apple Store tab,
    // a redemption code). Without this the app would keep the stale answer
    // until the next launch.
    if (state == AppLifecycleState.resumed) {
      unawaited(Entitlements.instance.revalidate());
    }
  }

  Future<void> _listenForIntents() async {
    final service = OpenIntentService.instance;
    service.intents.listen((intent) async {
      final navigator = appNavigatorKey.currentState;
      if (navigator == null) return;
      final base = intent.toVideoItem();
      // Jellyfin "Open in external player": the raw stream URL carries no
      // external subtitle tracks, so re-match it to a saved server + item and
      // attach the sidecars the same way in-app playback does. Best-effort -
      // falls back to the raw URL on any failure.
      final video = await _enrichIntentVideo(base);
      if (!mounted) return;
      final def = await DefaultEngineStore.load();
      if (!mounted) return;
      navigator.push(
        PlayerScreen.route(
          video: video ?? base,
          initialEngine: def == DefaultEngine.mpv
              ? PlayEngine.mpv
              : PlayEngine.media3,
        ),
      );
    });
    // Fetches the intent that launched the app (if any).
    await service.init();
  }

  /// Enriches an "Open with" intent's bare [VideoItem] with Jellyfin external
  /// subtitles when its URI is a saved server's direct-play stream URL.
  /// Returns null (raw [video] plays untouched) when it isn't or on any error.
  Future<VideoItem?> _enrichIntentVideo(VideoItem video) async {
    final uri = video.uri;
    if (uri == null || !uri.startsWith('http')) return null;
    try {
      return await JellyfinClient().enrichJellyfinStreamVideoItem(
        url: uri,
        title: video.title,
      );
    } catch (_) {
      return null;
    }
  }

  /// Base theme with the user's Google Font applied on top.
  ///
  /// [FontStore.apply] takes a TextTheme (not a ThemeData) and returns the
  /// input untouched when the family cannot be loaded, so a font problem can
  /// never leave the app with unrenderable text.
  ThemeData _themed() {
    final base = AppTheme.dark(seed: AccentStore.instance.accent.color);
    return base.copyWith(textTheme: FontStore.apply(base.textTheme));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      // Rebuilds the whole app on a locale *or* accent change, so the
      // ColorScheme follows the stored seed.
      listenable: Listenable.merge([
        LanguageService.instance,
        AccentStore.instance,
        // A font change has to rebuild the theme, not just the settings page.
        AppSettingsBus.instance,
      ]),
      builder: (context, _) {
        return MaterialApp(
          key: ValueKey('app-${LanguageService.instance.locale?.languageCode ?? 'system'}'),
          title: 'DreamPlayer',
          debugShowCheckedModeBanner: false,
          theme: _themed(),
          locale: LanguageService.instance.locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          navigatorKey: appNavigatorKey,
          navigatorObservers: [appRouteObserver],
          builder: (context, child) {
            // Targeted getters: on a foldable the window size changes on
            // every fold/unfold, and a full MediaQuery.of(context) read would
            // rebuild the whole tree for any change. Read only what we need.
            final mediaQuery = MediaQuery.of(context);
            final clampedTextScaler = mediaQuery.textScaler.clamp(
              minScaleFactor: 1.0,
              maxScaleFactor: 1.3,
            );
            return MediaQuery(
              data: mediaQuery.copyWith(textScaler: clampedTextScaler),
              // Covers pushed routes (player, browsers) too: the pointer
              // overlay sits above the Navigator so the remote cursor works
              // on every TV screen.
              child: TvMousePointerOverlay(child: child!),
            );
          },
          home: const RootShell(),
        );
      },
    );
  }
}

class RootShell extends StatefulWidget {
  const RootShell({super.key});

  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> {
  /// The Library screen's state, so the root back handler can leave
  /// multi-select mode (one step back) before treating the press as an exit.
  final GlobalKey<HomeScreenState> _homeKey = GlobalKey<HomeScreenState>();

  /// Pushes the full-screen Settings route (opened from the gear button on
  /// Home; the old Library / Settings bottom tabs were removed on user
  /// request 2026-12-25).
  void _openSettings() {
    Navigator.of(context).push(SettingsScreen.route());
  }

  /// Exit confirmation shown when back is pressed at the root. Back inside a
  /// pushed route (Settings, player, browsers, dialogs) pops that route and
  /// never reaches this handler.
  Future<void> _confirmExit() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(AppLocalizations.of(ctx).exitAppTitle),
        content: Text(AppLocalizations.of(ctx).exitAppBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(AppLocalizations.of(ctx).commonCancel),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(AppLocalizations.of(ctx).exitAppConfirm),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await SystemNavigator.pop();
    }
  }

  void _handleRootBack() {
    // A Drawer (or any other local-history overlay) on the root route owns
    // the back press. Flutter checks PopScope entries BEFORE local history,
    // so with canPop:false the framework would never hand the pop to the
    // drawer itself (issue #78).
    if (ModalRoute.of(context)?.willHandlePopInternally ?? false) {
      Navigator.of(context).pop();
      return;
    }
    // Back leaves the Library's multi-select mode first - it is one step,
    // not an exit press.
    final home = _homeKey.currentState;
    if (home != null && home.inSelectionMode) {
      home.exitSelection();
      return;
    }
    // Exit confirmation is TV-only: on phones/tablets back exits directly.
    if (isTvMode(context)) {
      unawaited(_confirmExit());
    } else {
      SystemNavigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    // Android edge-to-edge reports `padding.top == 0` (transparent status
    // bar), so SliverAppBar/AppBar won't push content below the status bar.
    // Map the real status-bar inset (`viewPadding`) into `padding` so the
    // Library screen never clashes with the status bar.
    final padded = mediaQuery.copyWith(
      padding: mediaQuery.padding.copyWith(top: mediaQuery.viewPadding.top),
    );
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handleRootBack();
      },
      child: MediaQuery(
        data: padded,
        child: HomeScreen(key: _homeKey, onOpenSettings: _openSettings),
      ),
    );
  }
}
