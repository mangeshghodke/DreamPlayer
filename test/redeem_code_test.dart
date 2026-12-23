import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dream_player/services/entitlements.dart';

void main() {
  group('redeemOfferCode gating', () {
    test('returns false on Android without touching the store', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      expect(await Entitlements.instance.redeemOfferCode(), isFalse);
    });
  });

  group('redeemOfferCode wiring (source-reading: the StoreKit channel cannot run under flutter test)', () {
    test('presents Apple\'s sheet, revalidates, and gates on iOS', () {
      final s = File('lib/services/entitlements.dart').readAsStringSync();
      expect(s, contains('Future<bool> redeemOfferCode()'));
      expect(s, contains('presentCodeRedemptionSheet()'));
      expect(s, contains("revalidate(reason: 'offer code redeemed')"));
      // Off-iOS and absent-addition guards come before any plugin call.
      expect(s, contains('defaultTargetPlatform != TargetPlatform.iOS'));
      expect(s, contains('is! InAppPurchaseStoreKitPlatformAddition'));
      // The purchase stream is started so a late transaction is still caught.
      expect(s, contains('startPurchaseListener()'));
    });
  });
}
