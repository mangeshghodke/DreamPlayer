import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:dream_player/services/browser_media_intent.dart';
import 'package:dream_player/utils/media_extensions.dart';

/// Reads a `private let NAME = [...]` literal out of the Swift mirror, so the
/// lists can be compared rather than eyeballed. Same idea as `_kotlinList` in
/// `browser_media_intent_test.dart`.
List<String> _swiftList(String source, String name) {
  final match = RegExp(
    'private let $name = \\[([^\\]]*)\\]',
    dotAll: true,
  ).firstMatch(source);
  expect(match, isNotNull, reason: '$name not found in BrowserView.swift');
  return RegExp(
    '"([^"]*)"',
  ).allMatches(match!.group(1)!).map((m) => m.group(1)!).toList();
}

/// The in-app browser's iOS surface: `ios/Runner/BrowserView.swift` must carry
/// the Task 5 channel contract verbatim (same method names, same event wire
/// values, same map keys as the Kotlin mirror), install the JS media bridge at
/// document start, and degrade to no blocking when the filter list is missing.
///
/// Swift cannot be exercised under `flutter test`, so these are the repo's
/// established source-reading pins - the shape the iOS story has always used
/// (`test/ios_upscale_test.dart`, `test/keep_screen_on_test.dart`).
void main() {
  group('iOS browser view contract (source-reading)', () {
    late String src;
    setUp(() {
      src = File('ios/Runner/BrowserView.swift').readAsStringSync();
    });

    test('the sniff runs once per request and is never hardcoded', () {
      // The Kotlin mirror pins the same shape: the decision is computed at each
      // call site (tap, attachment, script bridge), not passed a constant, and
      // the offer set is per-page so a replay cannot re-raise the sheet.
      expect(
        src,
        contains('let decision = sniffDecision(url: url, contentType: nil, disposition: nil)'),
      );
      expect(src, contains('guard !offeredUrls.contains(url) else { return }'));
      expect(src, contains('offeredUrls.insert(url)'));
      // A fresh document clears the set, or a manifest offered on the previous
      // page could never be offered again.
      expect(src, contains('offeredUrls.removeAll()'));
    });

    test('the four extension lists match Dart exactly', () {
      expect(
        _swiftList(src, 'browserVideoExtensions'),
        unorderedEquals(videoExtensions),
      );
      expect(
        _swiftList(src, 'browserAudioExtensions'),
        unorderedEquals(audioExtensions),
      );
      expect(
        _swiftList(src, 'browserManifestExtensions'),
        unorderedEquals(kManifestExtensions),
      );
      expect(
        _swiftList(src, 'browserSegmentExtensions'),
        unorderedEquals(kSegmentExtensions),
      );
      expect(
        _swiftList(src, 'browserMediaMimeTypes'),
        unorderedEquals(kMediaMimeTypes),
      );
      expect(
        _swiftList(src, 'browserManifestMimeTypes'),
        unorderedEquals(kManifestMimeTypes),
      );
    });

    test(
      'the channel is named by the TAB view id, read from creation params',
      () {
        // Reading the Flutter factory's own viewIdentifier instead is the one
        // change that silently breaks every command and event, so the
        // creation-params read and the channel naming are pinned.
        expect(src, contains('readBrowserTabId(args, flutterViewId: Int(viewId))'));
        expect(
          src,
          contains(r'let tab = readBrowserTabId(args, flutterViewId: Int(viewId))'),
        );
        expect(
          src,
          contains(r'name: "dreamplayer/browser_\(tab)"'),
        );
        expect(
          src,
          contains(r'name: "dreamplayer/browser_events_\(tab)"'),
        );
        // The factory registers the Dart-declared viewType unchanged.
        expect(src, contains('FlutterPlatformViewFactory'));
      },
    );

    test('all nine contract methods are handled', () {
      for (final method in const [
        'open',
        'reload',
        'goBack',
        'goForward',
        'canGoBack',
        'canGoForward',
        'setAdBlockEnabled',
        'blockedCount',
        'closeTab',
      ]) {
        expect(
          src,
          contains('case "$method"'),
          reason: '$method is in the Dart controller but not the Swift handler',
        );
      }
      expect(src, contains('result(FlutterMethodNotImplemented)'));
    });

    test('every event wire value is the one Dart decodes', () {
      // Dart's switch keys on these exact strings; an unrecognised value
      // decodes to null and is dropped silently, so a wrong name means every
      // event disappears with no error.
      for (final event in const [
        'urlChanged',
        'titleChanged',
        'progress',
        'mediaDetected',
        'popupRequested',
        'blockedCount',
        'error',
      ]) {
        expect(
          src,
          contains('"event": "$event"'),
          reason: '$event is not emitted by BrowserView.swift',
        );
      }
      // The Dart CLASS names must never reach the wire.
      expect(src, isNot(contains('progressChanged')));
      expect(src, isNot(contains('blockedCountChanged')));
    });

    test('mediaDetected carries the handoff headers and the content type', () {
      expect(src, contains('"suggestedFilename": suggestedFilename'));
      expect(src, contains('"contentDisposition": contentDisposition'));
      // Task 7 emits contentType on iOS so both platforms match; Dart ignores
      // the key, so a newer native cannot crash an older Dart build.
      expect(src, contains('"contentType": contentType'));
      // Referer / User-Agent / Cookie, the three the handoff needs.
      expect(src, contains('headers["Referer"] = page'));
      expect(src, contains('headers["User-Agent"] = agent'));
      expect(src, contains('headers["Cookie"] = jar.joined'));
      // Read from the WKHTTPCookieStore, not from an app-side cache.
      expect(src, contains('httpCookieStore'));
    });

    test('progress is a 0..1 fraction, never a percentage', () {
      expect(src, contains('emitProgress(1)'));
      expect(src, contains('emitProgress(0)'));
      expect(src, contains('min(1, max(0, fraction))'));
      // A percentage would be a /100 or *100 somewhere in the emit path.
      expect(src, isNot(contains('/ 100')));
      expect(src, isNot(contains('* 100')));
      expect(src, isNot(contains('/100')));
    });

    test('the JS bridge is installed at document start', () {
      expect(src, contains('WKUserScript('));
      expect(src, contains('injectionTime: .atDocumentStart'));
      expect(src, contains('forMainFrameOnly: false'));
      // Both sources the bridge reports: resource timing and hooked requests.
      expect(src, contains(r"performance.getEntriesByType("));
      expect(src, contains('XMLHttpRequest.prototype.open'));
      expect(src, contains('window.fetch'));
      // And the hop back into the app.
      expect(src, contains('webkit.messageHandlers.dreamplayerBrowser'));
      expect(src, contains('WKScriptMessageHandler'));
    });

    test('the content rules compile from the converter file and add/remove', () {
      expect(src, contains('WKContentRuleListStore.default()'));
      expect(src, contains('compileContentRuleList('));
      expect(src, contains('appendingPathComponent(sourceRelativePath)'));
      expect(src, contains('"browser_filters/content-blocker.json"'));
      // The per-tab toggle is an add/remove of the compiled list: WebKit has no
      // per-rule enable switch.
      expect(src, contains('userContentController.add(list)'));
      expect(src, contains('userContentController.remove(ruleList)'));
    });

    test('a missing or stale list degrades to no blocking', () {
      // Every failure path answers nil and the tab renders unfiltered, so the
      // shape is pinned rather than the throw.
      expect(src, contains('completion(nil)'));
      expect(src, contains('compiles asynchronously and lands when it lands'));
    });

    test('a tap offers instead of navigating, and a popup becomes an event', () {
      expect(
        src,
        contains('decidePolicyFor navigationAction: WKNavigationAction'),
      );
      expect(src, contains('decisionHandler(.cancel)'));
      expect(
        src,
        contains('createWebViewWith configuration: WKWebViewConfiguration'),
      );
      expect(src, contains('emitPopup(url: url, userGesture: userGesture)'));
      // A media offer is never navigated to, so the page does not lose the link.
      expect(src, contains('navigation suppressed'));
    });

    test('the attachment path reads the response disposition and filename', () {
      expect(
        src,
        contains('decidePolicyFor navigationResponse: WKNavigationResponse'),
      );
      expect(src, contains('navigationResponse.canShowMIMEType'));
      expect(src, contains('value(forHTTPHeaderField: "Content-Disposition")'));
      expect(src, contains('response.suggestedFilename'));
    });

    test('a non-media download is refused, and the app downloader saves', () {
      expect(src, contains('didBecome download: WKDownload'));
      expect(src, contains('download.cancel()'));
      expect(src, contains('download dropped (not media)'));
      // The three members Apple declares in WKDownloadDelegate itself.
      expect(src, contains('decideDestinationUsing response: URLResponse'));
      expect(src, contains('suggestedFilename: String'));
      expect(src, contains('downloadDidFinish(_ download: WKDownload)'));
      expect(src, contains('didFailWithError error: any Error'));
    });

    test('the class DECLARES every WebKit delegate it assigns self to', () {
      // The trap this pins: `web.navigationDelegate = self` and friends only
      // compile AND work when WKNavigationDelegate / WKUIDelegate /
      // WKDownloadDelegate are in the inheritance clause. A test that merely
      // looks for the NAMES anywhere in the file is satisfied by the
      // `// MARK: - WKDownloadDelegate` comment, which is how a file with no
      // conformance at all shipped - so the assertion reads the class
      // declaration line itself, not the rest of the file.
      final declaration = RegExp(
        r'final class BrowserView: ([^\{]+)',
        dotAll: true,
      ).firstMatch(src);
      expect(
        declaration,
        isNotNull,
        reason: 'BrowserView.swift has no `final class BrowserView: ...` line',
      );
      final clause = declaration!.group(1)!;
      for (final protocol in const [
        'WKNavigationDelegate',
        'WKUIDelegate',
        'WKDownloadDelegate',
      ]) {
        expect(
          clause,
          contains(protocol),
          reason: '$protocol is assigned or used but not declared as a '
              'conformance on BrowserView',
        );
      }
      // The three assignments that make the conformance load-bearing: each
      // typed property below only accepts self with the protocol adopted.
      expect(src, contains('web.navigationDelegate = self'));
      expect(src, contains('web.uiDelegate = self'));
      expect(src, contains('download.delegate = self'));
    });

    test('the dark theme shows through instead of a white flash', () {
      // The Android side was flagged for a white background; the iOS mirror
      // paints the app's dark scaffold colour behind a transparent web view.
      expect(src, contains('web.isOpaque = false'));
      expect(src, contains('web.backgroundColor = .clear'));
      expect(src, contains('14.0 / 255.0'));
    });

    test('the viewType is registered in AppDelegate beside the players', () {
      final appDelegate = File('ios/Runner/AppDelegate.swift').readAsStringSync();
      expect(appDelegate, contains('"dreamplayer/browser"'));
      expect(appDelegate, contains('BrowserViewFactory(messenger: messenger)'));
      // Registered beside the two player surfaces, never instead of them.
      expect(appDelegate, contains('"dreamplayer/exo_player"'));
      expect(appDelegate, contains('"dreamplayer/airplay"'));
    });

    test('the pbxproj registers the file in the Runner sources phase', () {
      final pbx = File('ios/Runner.xcodeproj/project.pbxproj')
          .readAsStringSync();
      expect(pbx, contains('BrowserView.swift in Sources'));
      expect(
        pbx,
        contains('isa = PBXFileReference; lastKnownFileType = sourcecode.swift; '
            'path = BrowserView.swift;'),
      );
    });
  });
}