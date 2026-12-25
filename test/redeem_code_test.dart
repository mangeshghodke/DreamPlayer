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

  group('redeem code UI entries (source-reading: platform-gated surfaces)', () {
    test('the paywall footer offers an iOS-gated Redeem code button wired to redeemOfferCode()', () {
      final s = File('lib/screens/paywall_sheet.dart').readAsStringSync();
      expect(s, contains('Redeem code'));
      expect(s, contains('redeemOfferCode()'));
      // The entry is gated on iOS so Android (free, no paywall) never shows it.
      expect(s, contains('TargetPlatform.iOS'));
    });

    test('Settings -> Premium has an iOS-gated Redeem code row with a stable key', () {
      final s = File('lib/screens/settings_screen.dart').readAsStringSync();
      expect(s, contains('settingsRedeemCode'));
      expect(s, contains("ValueKey('settings_redeem_row')"));
      expect(s, contains('redeemOfferCode()'));
      expect(s, contains('TargetPlatform.iOS'));
    });
  });
}
