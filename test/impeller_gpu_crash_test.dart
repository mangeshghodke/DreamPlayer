import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Pins the Impeller opt-out on Android.
///
/// The device's vendor Vulkan driver closes a file descriptor it does not own
/// inside `QueuePresentKHR` (observed 2026-12-09 in a logcat tombstone:
/// `fdsan: attempted to close file descriptor 310, expected to be unowned,
/// actually owned by unique_fd` with `libvulkan.so` under `libflutter.so`).
/// Android's fdsan makes that driver bug fatal - the process aborts wherever
/// the next descriptor operation happens (Binder, `opendir`, WebView init).
/// Flutter's documented escape hatch for a misbehaving GPU driver is the
/// OpenGL/Skia backend, so the opt-out is load-bearing: losing it makes the
/// app crash at random moments on this device.
void main() {
  test('the Android manifest opts out of Impeller (OpenGL/Skia backend)', () {
    final manifest =
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(
      manifest.contains('io.flutter.embedding.android.EnableImpeller'),
      isTrue,
      reason: 'The Impeller opt-out meta-data is missing - the vendor Vulkan '
          'driver fdsan crash returns on this device.',
    );
    final value = RegExp(
      r'EnableImpeller"\s+android:value="([^"]*)"',
    ).firstMatch(manifest);
    expect(value, isNotNull,
        reason: 'EnableImpeller needs an explicit android:value.');
    expect(value!.group(1), 'false');
  });
}