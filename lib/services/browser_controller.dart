// The in-app browser's per-tab Dart channel.
//
// One [BrowserController] per open tab, one `BrowserView` mounted at a time
// (see `lib/models/browser_tab.dart` for why only the selected tab mounts a
// web view). This file is the channel contract: both native surfaces
// (`android/.../BrowserView.kt`, `ios/Runner/BrowserView.swift`) implement it,
// and the names here are the contract, so changing one changes both.
//
// Channel names, exactly:
//   method: `dreamplayer/browser_<viewId>`
//   events: `dreamplayer/browser_events_<viewId>`
// The viewId is the TAB's id (`BrowserController.create(tab.viewId)`), not
// Flutter's platform-view id, because the tab id is the one that names the
// channel a closed tab leaves behind while its native view tears down. The
// native view is handed the same id in its creation params (`BrowserView`), so
// both sides agree.
//
// Structure mirrors `ExoPlayerController`: commands issued before the platform
// view attaches are queued and flushed by [attach], and the replay loop uses
// `unawaited(... catchError(...))` so a method the platform never answers (a
// view torn down between queueing and attaching) can never become an unhandled
// async error - that trap once filled `dreamplayer_crash.log` with
// MissingPluginException noise.

import 'dart:async';

import 'package:flutter/services.dart';

/// What the native web view reported.
///
/// The native side sends ONE map per event with an `event` key naming it, so
/// both platforms can add an event without changing the channel shape. An
/// unrecognised key decodes to null and is dropped - never a throw - so a newer
/// native surface cannot crash an older Dart build.
sealed class BrowserEvent {
  const BrowserEvent();

  /// Decodes one native event map, or null when its `event` key is unknown.
  static BrowserEvent? fromMap(Map<dynamic, dynamic> m) {
    switch (m['event'] as String?) {
      case 'urlChanged':
        return BrowserUrlChanged(m['url'] as String? ?? '');
      case 'titleChanged':
        return BrowserTitleChanged(m['title'] as String? ?? '');
      case 'progress':
        final raw = m['progress'];
        final value = raw is num ? raw.toDouble() : 0.0;
        return BrowserProgressChanged(value.clamp(0.0, 1.0).toDouble());
      case 'mediaDetected':
        return BrowserMediaDetected(
          m['url'] as String? ?? '',
          _stringHeaders(m['headers']),
          m['suggestedFilename'] as String?,
          m['contentDisposition'] as String?,
        );
      case 'popupRequested':
        return BrowserPopupRequested(m['url'] as String? ?? '', m['userGesture'] == true);
      case 'blockedCount':
        final raw = m['count'];
        return BrowserBlockedCountChanged(raw is num ? raw.toInt() : 0);
      case 'error':
        return BrowserError(m['message'] as String? ?? '');
      default:
        return null;
    }
  }
}

/// The page navigated; `url` is the tab's new reload address.
class BrowserUrlChanged extends BrowserEvent {
  const BrowserUrlChanged(this.url);

  final String url;
}

/// The page reported a title, for the tab strip.
class BrowserTitleChanged extends BrowserEvent {
  const BrowserTitleChanged(this.title);

  final String title;
}

/// Load progress as a 0..1 fraction, for the toolbar's progress bar.
class BrowserProgressChanged extends BrowserEvent {
  const BrowserProgressChanged(this.progress);

  final double progress;
}

/// A URL the page loaded (or a tapped link) that is a media offer.
///
/// [headers] is what the handoff needs to fetch it later - cookies, a Referer,
/// a signed token - because the browser's own request worked and a plain later
/// fetch may not. [suggestedFilename] / [disposition] come from the response's
/// `Content-Disposition` and let the sheet name a file whose URL does not.
class BrowserMediaDetected extends BrowserEvent {
  const BrowserMediaDetected(
    this.url,
    this.headers,
    this.suggestedFilename,
    this.disposition,
  );

  final String url;
  final Map<String, String> headers;

  /// From `Content-Disposition: attachment; filename=...`, when there is one.
  final String? suggestedFilename;

  /// The raw `Content-Disposition`, so the caller can re-derive the filename.
  final String? disposition;
}

/// A page asked to open a window. A user-gesture popup becomes a new tab; a
/// scripted `window.open` with no gesture is dropped.
class BrowserPopupRequested extends BrowserEvent {
  const BrowserPopupRequested(this.url, this.userGesture);

  final String url;

  /// True only when a tap or key press caused it.
  final bool userGesture;
}

/// How many requests the ad-block filter has refused on this tab.
class BrowserBlockedCountChanged extends BrowserEvent {
  const BrowserBlockedCountChanged(this.count);

  final int count;
}

/// Something the page or the engine failed at, with a message for the UI.
class BrowserError extends BrowserEvent {
  const BrowserError(this.message);

  final String message;
}

/// Native event map values arrive as whatever the platform codec decoded, so
/// headers come back as a loosely-typed map with non-string values.
Map<String, String> _stringHeaders(dynamic raw) {
  if (raw is! Map) return const <String, String>{};
  return raw.map((dynamic key, dynamic value) =>
      MapEntry(key.toString(), value?.toString() ?? ''));
}

/// Dart-side handle to the native web view platform view for one tab.
///
/// Create a controller with [create] and pass it to a `BrowserView`; after the
/// platform view is created the controller's channels become live. Commands
/// issued before that (e.g. `open` from a screen's `initState`) are queued and
/// flushed once the channel exists. Listen on [events] for page state, media
/// offers, popups and errors.
class BrowserController {
  BrowserController(this.viewId);

  /// Creates the controller for the tab with [viewId]. The channel is not live
  /// yet - `BrowserView` attaches it when the platform view is created.
  static Future<BrowserController> create(int viewId) async =>
      BrowserController(viewId);

  /// The tab's id: it names `dreamplayer/browser_<viewId>` and the tab's
  /// platform view, and is handed to the native view as its creation param.
  final int viewId;

  final _events = StreamController<BrowserEvent>.broadcast();
  final List<(String, Map<String, dynamic>?)> _pending = [];
  StreamSubscription<dynamic>? _native;

  /// Page state, media offers, popups and errors from the native web view.
  Stream<BrowserEvent> get events => _events.stream;

  /// Loads [url] in this tab. [headers] and [userAgent] are what the handoff
  /// needs when the site expects a Referer or a session cookie.
  Future<void> open(
    String url, {
    Map<String, String>? headers,
    String? userAgent,
  }) =>
      _send('open', {
        'url': url,
        if (headers != null && headers.isNotEmpty) 'headers': headers,
        if (userAgent != null && userAgent.isNotEmpty) 'userAgent': userAgent,
      });

  Future<void> reload() => _send('reload');

  Future<void> goBack() => _send('goBack');

  Future<void> goForward() => _send('goForward');

  /// History depth, so the toolbar's arrows enable without a live web view.
  /// Answers false while no platform view is attached.
  Future<bool> canGoBack() => _queryBool('canGoBack');

  Future<bool> canGoForward() => _queryBool('canGoForward');

  /// Turns the ad-block filter on or off for this tab.
  Future<void> setAdBlockEnabled(bool on) =>
      _send('setAdBlockEnabled', {'enabled': on});

  /// Requests the filter has refused on this tab. 0 while no view is attached.
  Future<int> blockedCount() => _queryInt('blockedCount');

  /// Tears this tab's native web view down. The controller is disposed with
  /// [dispose]; the tab strip calls this when the user closes the tab, which
  /// is the same native action.
  Future<void> closeTab() => _send('closeTab');

  Future<void> dispose() async {
    await closeTab();
    // Nothing after this may reach the platform: the channel goes dead, so a
    // late reload from a timer or a setState after the route closed is queued
    // and dropped rather than landing on a torn-down view.
    _method = null;
    _pending.clear();
    await _native?.cancel();
    _native = null;
    await _events.close();
  }

  MethodChannel? _method;

  /// Makes the tab's channels live, replaying everything queued since [create].
  ///
  /// Called by `BrowserView` the moment the platform view exists. The Flutter
  /// platform-view id is ignored: the channel is named by the TAB's [viewId].
  ///
  /// Public because the widget is a different library - the playback surface
  /// keeps the equivalent private only because its view lives in the same file.
  void attach() => _attach();

  void _attach() {
    // A recreated platform view (rotation, surface loss) attaches again; drop
    // the old subscription first so one event cannot arrive twice.
    _native?.cancel();

    final method = MethodChannel('dreamplayer/browser_$viewId');
    _method = method;
    _native = EventChannel('dreamplayer/browser_events_$viewId')
        .receiveBroadcastStream()
        .listen((dynamic raw) {
      if (raw is! Map) return;
      final event = BrowserEvent.fromMap(raw);
      if (event != null && !_events.isClosed) _events.add(event);
    });
    for (final (name, args) in _pending) {
      // A method the native side does not implement (or a view torn down
      // between queueing and attaching) must not become an unhandled async
      // error - it used to land in the crash log as a MissingPluginException
      // for every queued call the platform did not answer.
      unawaited(method.invokeMethod(name, args).catchError((Object _) {}));
    }
    _pending.clear();
  }

  Future<void> _send(String method, [Map<String, dynamic>? args]) {
    final channel = _method;
    if (channel == null) {
      _pending.add((method, args));
      return Future<void>.value();
    }
    try {
      // `MissingPluginException` is thrown on the returned future (not
      // synchronously) when the platform view is torn down during dispose.
      return channel.invokeMethod(method, args).catchError((Object _) {
        // Channel may be torn down during dispose; ignore.
      });
    } catch (_) {
      // Channel may be torn down during dispose; ignore.
      return Future<void>.value();
    }
  }

  Future<bool> _queryBool(String method) async {
    final channel = _method;
    if (channel == null) return false;
    try {
      return await channel.invokeMethod<bool>(method) == true;
    } catch (_) {
      return false;
    }
  }

  Future<int> _queryInt(String method) async {
    final channel = _method;
    if (channel == null) return 0;
    try {
      final raw = await channel.invokeMethod<int>(method);
      return raw ?? 0;
    } catch (_) {
      return 0;
    }
  }
}
