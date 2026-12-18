// The Dart half of the in-app browser's channel contract.
//
// The controller is the seam both native surfaces code against, so these tests
// pin the CONTRACT rather than any one platform: the channel names, the method
// names, the event map keys, and the two behaviours that are easy to lose:
// queued calls replay once the platform view attaches (with no unanswered
// method ever becoming an unhandled async error - that trap once filled
// `dreamplayer_crash.log` with MissingPluginException noise), and a torn-down
// tab's channel goes dead instead of accepting more commands.
//
// The native side is mocked the way the rest of this repo mocks plugins:
// `setMockMethodCallHandler` for the method channel and `setMockStreamHandler`
// for the EventChannel, both through `TestDefaultBinaryMessengerBinding`.

import 'dart:async' show runZonedGuarded;
import 'dart:io';

import 'package:flutter/services.dart' show EventChannel, MethodCall, MethodChannel;
import 'package:flutter_test/flutter_test.dart';

import 'package:dream_player/services/browser_controller.dart';
import 'package:dream_player/widgets/browser_view.dart';

/// The native web view for one tab, mocked.
///
/// Records every method call and holds the event-channel sink so a test can
/// push a native event the way the platform would.
class _NativeTabMock {
  _NativeTabMock(this.viewId);

  final int viewId;
  final List<MethodCall> calls = <MethodCall>[];
  MockStreamHandlerEventSink? sink;

  List<String> get methods => calls.map((call) => call.method).toList();

  /// Arguments sent for [method] on its most recent call, or null when it was
  /// never called.
  Map<dynamic, dynamic>? argsOf(String method) {
    final matches = calls.where((call) => call.method == method).toList();
    return matches.isEmpty ? null : matches.last.arguments as Map<dynamic, dynamic>?;
  }

  void install() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      MethodChannel('dreamplayer/browser_$viewId'),
      (MethodCall call) async {
        calls.add(call);
        switch (call.method) {
          case 'canGoBack':
            return false;
          case 'canGoForward':
            return true;
          case 'blockedCount':
            return 3;
          default:
            return null;
        }
      },
    );
    messenger.setMockStreamHandler(
      EventChannel('dreamplayer/browser_events_$viewId'),
      MockStreamHandler.inline(
        onListen: (Object? arguments, MockStreamHandlerEventSink events) => sink = events,
        onCancel: (Object? arguments) {},
      ),
    );
  }

  void uninstall() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockStreamHandler(
      EventChannel('dreamplayer/browser_events_$viewId'),
      null,
    );
    messenger.setMockMethodCallHandler(
      MethodChannel('dreamplayer/browser_$viewId'),
      null,
    );
  }
}

/// Lets the channel handshakes (and the replayed queued calls) land.
Future<void> settle() async {
  for (var i = 0; i < 4; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  group('open', () {
    test('open sends the url and headers on the per-tab method channel', () async {
      final native = _NativeTabMock(1)..install();
      final controller = await BrowserController.create(1);
      controller.attach();

      await controller.open(
        'https://site.example/watch/avengers.mkv',
        headers: <String, String>{
          'Cookie': 'session=abc',
          'Referer': 'https://site.example/',
        },
        userAgent: 'Mozilla/5.0 (test)',
      );
      await settle();

      expect(native.methods, <String>['open']);
      final args = native.argsOf('open');
      expect(args?['url'], 'https://site.example/watch/avengers.mkv');
      expect(args?['headers'], <String, String>{
        'Cookie': 'session=abc',
        'Referer': 'https://site.example/',
      });
      expect(args?['userAgent'], 'Mozilla/5.0 (test)');

      await controller.dispose();
      native.uninstall();
    });

    test('open omits the optional headers and user agent when none are given', () async {
      final native = _NativeTabMock(2)..install();
      final controller = await BrowserController.create(2);
      controller.attach();

      await controller.open('https://site.example/');
      await settle();

      final args = native.argsOf('open');
      expect(args, <String, Object?>{'url': 'https://site.example/'});
      expect(args?.containsKey('headers'), isFalse);
      expect(args?.containsKey('userAgent'), isFalse);

      await controller.dispose();
      native.uninstall();
    });

    test('the channel is named by the tab viewId, so two tabs never share one', () async {
      final one = _NativeTabMock(11)..install();
      final two = _NativeTabMock(12)..install();
      final tabOne = await BrowserController.create(11);
      final tabTwo = await BrowserController.create(12);
      tabOne.attach();
      tabTwo.attach();

      await tabOne.open('https://a.example/');
      await tabTwo.open('https://b.example/');
      await settle();

      expect(one.argsOf('open')?['url'], 'https://a.example/');
      expect(two.argsOf('open')?['url'], 'https://b.example/');
      expect(tabOne.viewId, 11);
      expect(tabTwo.viewId, 12);

      await tabOne.dispose();
      await tabTwo.dispose();
      one.uninstall();
      two.uninstall();
    });
  });

  group('method calls', () {
    test('reload, goBack and goForward reach the same channel by name', () async {
      final native = _NativeTabMock(3)..install();
      final controller = await BrowserController.create(3);
      controller.attach();

      await controller.reload();
      await controller.goBack();
      await controller.goForward();
      await settle();

      expect(native.methods, <String>['reload', 'goBack', 'goForward']);

      await controller.dispose();
      native.uninstall();
    });

    test('canGoBack, canGoForward and blockedCount return the native answer', () async {
      final native = _NativeTabMock(4)..install();
      final controller = await BrowserController.create(4);
      controller.attach();

      expect(await controller.canGoBack(), isFalse);
      expect(await controller.canGoForward(), isTrue);
      expect(await controller.blockedCount(), 3);
      await settle();
      expect(native.methods, <String>['canGoBack', 'canGoForward', 'blockedCount']);

      await controller.dispose();
      native.uninstall();
    });

    test('setAdBlockEnabled sends the flag', () async {
      final native = _NativeTabMock(5)..install();
      final controller = await BrowserController.create(5);
      controller.attach();

      await controller.setAdBlockEnabled(false);
      await settle();

      expect(native.argsOf('setAdBlockEnabled'), <String, Object?>{'enabled': false});

      await controller.dispose();
      native.uninstall();
    });

    test('queries answer a safe default when no platform view is attached', () async {
      final controller = await BrowserController.create(6);

      expect(await controller.canGoBack(), isFalse);
      expect(await controller.canGoForward(), isFalse);
      expect(await controller.blockedCount(), 0);
    });
  });

  group('the attach queue', () {
    test('a command issued before the view attaches is replayed once it does', () async {
      final native = _NativeTabMock(7)..install();
      final controller = await BrowserController.create(7);

      // initState order: the screen opens the tab and reloads before the
      // platform view exists.
      await controller.open('https://site.example/ep1');
      await controller.setAdBlockEnabled(true);
      await settle();
      expect(native.methods, isEmpty);

      controller.attach();
      await settle();

      expect(native.methods, <String>['open', 'setAdBlockEnabled']);
      expect(native.argsOf('open')?['url'], 'https://site.example/ep1');
      expect(native.argsOf('setAdBlockEnabled')?['enabled'], isTrue);

      await controller.dispose();
      native.uninstall();
    });

    test('a replay the native side does not answer is not an unhandled async error', () async {
      // No method-channel mock at all: every replayed call is a
      // MissingPluginException, which is exactly what filled the crash log.
      final native = _NativeTabMock(8)..install();
      native.uninstall();

      final errors = <Object>[];
      await runZonedGuarded(() async {
        final controller = await BrowserController.create(8);
        controller.reload();
        controller.goBack();
        controller.attach();
        await settle();
        await controller.dispose();
      }, (Object error, StackTrace stack) => errors.add(error));

      expect(errors, isEmpty);
      native.uninstall();
    });
  });

  group('native events', () {
    test('a mediaDetected native event decodes with its headers and filename', () async {
      final native = _NativeTabMock(20)..install();
      final controller = await BrowserController.create(20);
      controller.attach();
      await settle();

      native.sink?.success(<String, Object?>{
        'event': 'mediaDetected',
        'url': 'https://cdn.example/avengers.mkv?token=1',
        'headers': <String, String>{
          'Cookie': 'a=b',
          'Referer': 'https://site.example/',
        },
        'suggestedFilename': 'Avengers.2026.mkv',
        'contentDisposition': 'attachment; filename="Avengers.2026.mkv"',
      });

      await expectLater(
        controller.events,
        emits(
          isA<BrowserMediaDetected>()
              .having((event) => event.url, 'url', 'https://cdn.example/avengers.mkv?token=1')
              .having((event) => event.headers, 'headers', <String, String>{
                'Cookie': 'a=b',
                'Referer': 'https://site.example/',
              })
              .having((event) => event.suggestedFilename, 'suggestedFilename',
                  'Avengers.2026.mkv')
              .having((event) => event.disposition, 'disposition',
                  'attachment; filename="Avengers.2026.mkv"'),
        ),
      );

      await controller.dispose();
      native.uninstall();
    });

    test('a popup with no user gesture reports userGesture false', () async {
      final native = _NativeTabMock(21)..install();
      final controller = await BrowserController.create(21);
      controller.attach();
      await settle();

      native.sink?.success(<String, Object?>{
        'event': 'popupRequested',
        'url': 'https://window.example/opened',
        'userGesture': false,
      });

      await expectLater(
        controller.events,
        emits(
          isA<BrowserPopupRequested>()
              .having((event) => event.url, 'url', 'https://window.example/opened')
              .having((event) => event.userGesture, 'userGesture', isFalse),
        ),
      );

      // The same event WITH the gesture stays true, so the tab strip knows it
      // is allowed to open one.
      native.sink?.success(<String, Object?>{
        'event': 'popupRequested',
        'url': 'https://window.example/tapped',
        'userGesture': true,
      });

      await expectLater(
        controller.events,
        emits(
          isA<BrowserPopupRequested>()
              .having((event) => event.userGesture, 'userGesture', isTrue),
        ),
      );

      await controller.dispose();
      native.uninstall();
    });

    test('url, title, progress, blocked count and error decode', () async {
      final native = _NativeTabMock(22)..install();
      final controller = await BrowserController.create(22);
      controller.attach();
      await settle();

      final seen = <BrowserEvent>[];
      final sub = controller.events.listen(seen.add);

      native.sink?.success(<String, Object?>{
        'event': 'urlChanged',
        'url': 'https://site.example/ep1',
      });
      native.sink?.success(<String, Object?>{
        'event': 'titleChanged',
        'title': 'Watch Avengers',
      });
      native.sink?.success(<String, Object?>{'event': 'progress', 'progress': 0.25});
      // A native side that reports 0..100 must not become >1: the toolbar's
      // progress bar takes a fraction.
      native.sink?.success(<String, Object?>{'event': 'progress', 'progress': 4.0});
      native.sink?.success(<String, Object?>{'event': 'blockedCount', 'count': 12});
      native.sink?.success(<String, Object?>{'event': 'error', 'message': 'cannot connect'});
      await settle();
      await sub.cancel();

      expect(
        seen.map((event) => event.runtimeType),
        <Type>[
          BrowserUrlChanged,
          BrowserTitleChanged,
          BrowserProgressChanged,
          BrowserProgressChanged,
          BrowserBlockedCountChanged,
          BrowserError,
        ],
      );
      expect((seen[0] as BrowserUrlChanged).url, 'https://site.example/ep1');
      expect((seen[1] as BrowserTitleChanged).title, 'Watch Avengers');
      expect((seen[2] as BrowserProgressChanged).progress, 0.25);
      expect((seen[3] as BrowserProgressChanged).progress, 1.0);
      expect((seen[4] as BrowserBlockedCountChanged).count, 12);
      expect((seen[5] as BrowserError).message, 'cannot connect');

      await controller.dispose();
      native.uninstall();
    });

    test('an event with an unknown key is dropped, not a throw', () async {
      final native = _NativeTabMock(23)..install();
      final controller = await BrowserController.create(23);
      controller.attach();
      await settle();

      final seen = <BrowserEvent>[];
      final sub = controller.events.listen(seen.add);

      native.sink?.success(<String, Object?>{'event': 'somethingNewer', 'url': 'https://x.example/'});
      native.sink?.success('not even a map');
      native.sink?.success(<String, Object?>{
        'event': 'titleChanged',
        'title': 'still alive',
      });
      await settle();
      await sub.cancel();

      expect(seen, hasLength(1));
      expect(seen.single, isA<BrowserTitleChanged>());

      await controller.dispose();
      native.uninstall();
    });
  });

  group('dispose', () {
    test('dispose removes the channel handler and stops the event stream', () async {
      final native = _NativeTabMock(30)..install();
      final controller = await BrowserController.create(30);
      controller.attach();
      await settle();

      await controller.dispose();

      // The tab is torn down natively, and nothing after that reaches the
      // platform: a late reload (a timer, a setState after the route closed)
      // must not land on the closed channel.
      controller.reload();
      await settle();

      expect(native.methods, <String>['closeTab']);
      await expectLater(controller.events, emitsDone);

      native.uninstall();
    });

    test('disposing twice is not an error', () async {
      final native = _NativeTabMock(31)..install();
      final controller = await BrowserController.create(31);
      controller.attach();
      await settle();

      await controller.dispose();
      await controller.dispose();

      expect(native.methods, <String>['closeTab']);
      native.uninstall();
    });
  });

  group('BrowserView', () {
    test('the widget is built from the tab controller alone', () {
      final controller = BrowserController(4);

      final view = BrowserView(controller: controller);

      expect(view.controller, same(controller));
      expect(
        view.runtimeType.toString(),
        'BrowserView',
      );
    });

    test('the widget mounts one hybrid-composition view per controller', () {
      final source = File('lib/widgets/browser_view.dart').readAsStringSync();

      expect(source, contains('class BrowserView extends StatelessWidget'));
      expect(source, contains('viewType: browserViewType'));
      expect(source, contains('controller.attach()'));
      // Hybrid composition: a WebView needs real touch, keyboard and focus,
      // which the virtual-display texture path cannot give.
      expect(source, contains('PlatformViewLink'));
      expect(source, contains('initExpensiveAndroidView'));
      expect(source, contains('gestureRecognizers:'));
      // Never the virtual-display path.
      expect(
        RegExp(r'return\s+AndroidView\(').hasMatch(source),
        isFalse,
      );
      expect(source, contains("browserViewType = 'dreamplayer/browser';"));
    });

    test('the controller names its channels after the tab viewId', () {
      final source = File('lib/services/browser_controller.dart').readAsStringSync();

      expect(source, contains("MethodChannel('dreamplayer/browser_\$viewId')"));
      expect(source, contains("EventChannel('dreamplayer/browser_events_\$viewId')"));
      // The crash-log trap: a replayed call the platform never answers must not
      // escape as an unhandled async error.
      expect(source, contains('unawaited(method.invokeMethod(name, args).catchError'));
    });
  });
}