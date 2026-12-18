// The in-app browser's native web view, one per open tab.
//
// Both native sides register this view type: `android/.../BrowserView.kt`
// through `MainActivity`, and `ios/Runner/BrowserView.swift` through
// `AppDelegate`. Only the selected tab mounts its [BrowserView] - see
// `lib/models/browser_tab.dart`.

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show Factory;
import 'package:flutter/gestures.dart' show OneSequenceGestureRecognizer;
import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../services/browser_controller.dart' show BrowserController;

const String browserViewType = 'dreamplayer/browser';

/// Embeds the native web view platform view.
///
/// Android: the tab's `WebView` goes through Flutter's **hybrid composition**
/// (`PlatformViewLink` + `PlatformViewsService.initExpensiveAndroidView`) - the
/// same pattern the playback surface uses, and here for a different reason: a
/// WebView needs real touch, real keyboard input and real focus traversal into
/// its content, which the default `AndroidView`'s virtual-display + texture
/// composition cannot provide. Hybrid composition puts the view in the Android
/// view hierarchy, so the platform handles all three natively.
///
/// iOS: `WKWebView` in a `UiKitView`, registered as `dreamplayer/browser`.
class BrowserView extends StatelessWidget {
  const BrowserView({super.key, required this.controller});

  final BrowserController controller;

  @override
  Widget build(BuildContext context) {
    if (Platform.isIOS) {
      return UiKitView(
        viewType: browserViewType,
        onPlatformViewCreated: (_) => controller.attach(),
        creationParams: <String, Object?>{'viewId': controller.viewId},
        creationParamsCodec: const StandardMessageCodec(),
      );
    }
    return PlatformViewLink(
      viewType: browserViewType,
      surfaceFactory: (BuildContext context, PlatformViewController controller) {
        return AndroidViewSurface(
          controller: controller as AndroidViewController,
          gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{},
          hitTestBehavior: PlatformViewHitTestBehavior.opaque,
        );
      },
      onCreatePlatformView: (PlatformViewCreationParams params) {
        final AndroidViewController nativeController =
            PlatformViewsService.initExpensiveAndroidView(
          id: params.id,
          viewType: params.viewType,
          layoutDirection: TextDirection.ltr,
          // The tab's own id, not Flutter's view id: it is what both sides
          // name the tab's channel after.
          creationParams: <String, Object?>{'viewId': controller.viewId},
          creationParamsCodec: const StandardMessageCodec(),
        );
        nativeController
          ..addOnPlatformViewCreatedListener((_) => controller.attach())
          ..addOnPlatformViewCreatedListener(params.onPlatformViewCreated)
          ..create();
        return nativeController;
      },
    );
  }
}