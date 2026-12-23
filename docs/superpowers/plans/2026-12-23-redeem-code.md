# Redeem code (iOS subscription offer codes) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let an iOS winner of the holiday giveaway redeem a one-year subscription offer code inside DreamPlayer, from the paywall sheet and from Settings -> Premium.

**Architecture:** A single new method `Entitlements.redeemOfferCode()` calls Apple's native `presentCodeRedemptionSheet()` through the already-present `in_app_purchase_storekit` platform addition, then re-scans the store so the redeemed transaction grants access through the existing entitlement pipeline. Two thin, iOS-gated UI entries (paywall footer button, Settings Premium row) call it. No new native/Swift code, no private-key signing, no custom redemption UI.

**Tech Stack:** Flutter/Dart, `in_app_purchase` 3.x + `in_app_purchase_storekit` 0.4.12 (existing deps), StoreKit 2 via the plugin's platform addition.

**Spec:** `docs/superpowers/specs/2026-12-23-redeem-code-design.md`

## Global Constraints

- **iOS-only.** Offer codes are an Apple concept; Android is free (no paywall), so neither entry appears on Android. Gate on `defaultTargetPlatform == TargetPlatform.iOS`.
- **Apple's native sheet only.** Call `presentCodeRedemptionSheet()`. Apple forbids a custom code-entry UI.
- **No private-key signing, no server, no new pubspec dependency, no new Swift/native code.** `InAppPurchasePlatformAddition` is re-exported by `package:in_app_purchase/in_app_purchase.dart` (already imported in `entitlements.dart`); `InAppPurchaseStoreKitPlatformAddition` is publicly exported by `package:in_app_purchase_storekit/in_app_purchase_storekit.dart`.
- **Wording is hardcoded English** ("Redeem code"), matching the existing Restore Purchases area, which has no l10n keys.
- **The verdict comes from the store, never a cached flag** - after the sheet, re-scan via `revalidate()`; the purchase stream is the backstop for a transaction that lands a beat later.
- **Every conditional Settings row carries a stable `ValueKey`** (the documented trap: unkeyed conditional children shift `ExpansionTile` state).
- Commit messages and prose use single hyphens, never em-dashes (repo writing convention). Commits land on `main` and push to `origin/main` (repo is single-branch).

## Review Focus

These are the failure modes most likely to bite a real user; each is pinned by a test in the owning task.

- **An Android user must never see a dead "Redeem code" control.** -> Task 2 pins the iOS gate on both surfaces; Task 1 pins `redeemOfferCode()` returning false off-iOS.
- **Tapping Redeem and cancelling the sheet must not crash or falsely grant.** -> Task 1: the sheet call is wrapped in try/catch and the entitlement verdict comes from `revalidate()`, not the sheet's (void) return.
- **A valid code must actually unlock Premium** (paywall closes, Settings shows the entitled state). -> Task 1: `redeemOfferCode()` starts the purchase listener and revalidates; Task 2 pins both entries are wired to it.
- **An invalid/expired code must not grant access or crash.** -> Task 1: `redeemOfferCode()` returns `isEntitled` after revalidate, so a non-entiting redemption leaves the user gated.
- **`redeemOfferCode()` must not throw when the platform addition is absent** (widget tests, unexpected platform). -> Task 1: the `is! InAppPurchaseStoreKitPlatformAddition` guard returns false.
- **Inserting the Settings row must not shift other sections' expansion state.** -> Task 2: the row carries a stable `ValueKey` (`settings_redeem_row`).

---

### Task 1: `Entitlements.redeemOfferCode()`

**Files:**
- Modify: `lib/services/entitlements.dart` (add the method near `restorePurchases()`; add the storekit addition import beside the existing storekit imports at the top)
- Test: `test/redeem_code_test.dart` (create)

**Interfaces:**
- Consumes: nothing from other tasks.
- Produces: `Future<bool> Entitlements.redeemOfferCode()` - returns `true` when the user is entitled after the attempt, `false` otherwise (off-iOS, addition absent, sheet threw, or the store did not report an entitlement). Task 2 calls this from both UI entries.

- [ ] **Step 1: Write the failing tests**

Create `test/redeem_code_test.dart`:

```dart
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
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `flutter test test/redeem_code_test.dart`
Expected: FAIL - the Android test errors because `redeemOfferCode` is not defined; the source-reading test fails because the method/calls do not exist yet.

- [ ] **Step 3: Implement `redeemOfferCode()`**

In `lib/services/entitlements.dart`:

Add the import beside the existing storekit implementation imports (top of file):

```dart
import 'package:in_app_purchase_storekit/in_app_purchase_storekit.dart'
    show InAppPurchaseStoreKitPlatformAddition;
```

(`InAppPurchasePlatformAddition` is already available through the existing `package:in_app_purchase/in_app_purchase.dart` import, which re-exports the platform interface - do not add a second import for it.)

Add the method next to `restorePurchases()`:

```dart
/// Redeem a subscription offer code through Apple's native sheet.
///
/// iOS-only (offer codes are an Apple concept; Android is free). The sheet
/// returns no result, so the verdict comes from the store: after it closes we
/// re-scan with [revalidate], and the purchase listener started here catches a
/// transaction that lands a beat later. Returns whether the user is entitled
/// afterwards.
Future<bool> redeemOfferCode() async {
  if (defaultTargetPlatform != TargetPlatform.iOS) return false;
  final addition = InAppPurchasePlatformAddition.instance;
  if (addition is! InAppPurchaseStoreKitPlatformAddition) return false;
  startPurchaseListener();
  IapLog.instance.log('REDEEM', 'presenting offer code redemption sheet');
  try {
    await addition.presentCodeRedemptionSheet();
  } catch (e) {
    IapLog.instance.log('REDEEM', 'presentCodeRedemptionSheet threw: $e');
    return false;
  }
  await revalidate(reason: 'offer code redeemed');
  final entitled = isEntitled;
  IapLog.instance.log('REDEEM', 'after sheet: entitled=$entitled');
  return entitled;
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `flutter test test/redeem_code_test.dart`
Expected: PASS (both tests).

- [ ] **Step 5: Verify no analysis regressions and the entitlement suite still passes**

Run: `flutter analyze lib/services/entitlements.dart test/redeem_code_test.dart && flutter test test/entitlements_storekit_test.dart test/entitlements_test.dart`
Expected: "No issues found!" and all entitlement tests pass.

- [ ] **Step 6: Commit**

```bash
git add lib/services/entitlements.dart test/redeem_code_test.dart
git commit -m "feat: Entitlements.redeemOfferCode() - redeem iOS subscription offer codes via Apple's native sheet"
git push origin main
```

---

### Task 2: Wire the entry into the paywall sheet and Settings -> Premium

**Files:**
- Modify: `lib/screens/paywall_sheet.dart` (footer `Column`, beside the "Restore Purchases" `TextButton` around line 563-571)
- Modify: `lib/screens/settings_screen.dart` (Premium section, beside the `settings_restore_row` `ListTile` around line 3089-3095)
- Test: `test/redeem_code_test.dart` (extend)

**Interfaces:**
- Consumes: `Entitlements.instance.redeemOfferCode()` from Task 1.
- Produces: nothing for other tasks (this is the UI surface).

- [ ] **Step 1: Write the failing tests**

Append to the `redeemOfferCode wiring` group in `test/redeem_code_test.dart` (add `import 'package:flutter/...';` only if a new symbol is needed; the file already imports `dart:io`):

```dart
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
    expect(s, contains('Redeem code'));
    expect(s, contains("ValueKey('settings_redeem_row')"));
    expect(s, contains('redeemOfferCode()'));
    expect(s, contains('TargetPlatform.iOS'));
  });
});
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `flutter test test/redeem_code_test.dart`
Expected: FAIL - the two new UI tests fail because neither surface mentions "Redeem code" / `redeemOfferCode()` yet.

- [ ] **Step 3a: Paywall footer button**

In `lib/screens/paywall_sheet.dart`, inside the footer `Column`, add an iOS-gated "Redeem code" `TextButton` directly above the existing "Restore Purchases" `TextButton` (match its `Colors.white54` style). Wrap the new button in an `if (defaultTargetPlatform == TargetPlatform.iOS)` collection-if so it is absent on Android. Tapping it calls `Entitlements.instance.redeemOfferCode()`. The sheet already closes itself when `Entitlements` reports an entitlement, so no extra dismissal wiring is needed. Confirm `defaultTargetPlatform` / `TargetPlatform` are available (import `package:flutter/foundation.dart` if not already).

- [ ] **Step 3b: Settings -> Premium row**

In `lib/screens/settings_screen.dart`, in the Premium section list, add an iOS-gated "Redeem code" row immediately after the `settings_restore_row` `ListTile`, matching that row's widget type and style. Use a `ListTile` (not `TvTile`) to match its neighbour, with `key: const ValueKey('settings_redeem_row')`, `leading: const Icon(Icons.redeem)` (or `Icons.card_giftcard` if `redeem` is unavailable in this Flutter version), `title: const Text('Redeem code')`, `subtitle: const Text('Have a subscription offer code?')`, and `onTap: () => Entitlements.instance.redeemOfferCode()`. Wrap it in `if (defaultTargetPlatform == TargetPlatform.iOS)` so it is absent on Android.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `flutter test test/redeem_code_test.dart`
Expected: PASS (all tests in the file).

- [ ] **Step 5: Verify analysis and the settings/paywall suites still pass**

Run: `flutter analyze lib/screens/paywall_sheet.dart lib/screens/settings_screen.dart && flutter test test/settings_two_pane_tv_test.dart test/paywall_sheet_layout_test.dart test/settings_browser_row_test.dart`
Expected: "No issues found!" and all those suites pass (the new rows must not break existing settings/paywall layout tests).

- [ ] **Step 6: Commit**

```bash
git add lib/screens/paywall_sheet.dart lib/screens/settings_screen.dart test/redeem_code_test.dart
git commit -m "feat: Redeem code entry in the paywall footer and Settings -> Premium (iOS)"
git push origin main
```

---

## Self-review notes

- **Spec coverage:** method (Task 1), paywall entry (Task 2 Step 3a), Settings entry (Task 2 Step 3b), iOS gating (both tasks), store-verdict (Task 1), stable key (Task 2 Step 3b), hardcoded English wording (both tasks). Covered.
- **Type consistency:** `redeemOfferCode()` is `Future<bool>` in Task 1 and called (return value ignored) in Task 2 - consistent. `InAppPurchaseStoreKitPlatformAddition` / `InAppPurchasePlatformAddition` names match the plugin's actual exports (verified against `in_app_purchase_storekit-0.4.12` and `in_app_purchase-3.3.0`).
- **Review Focus:** every listed failure mode maps to a test in Task 1 or Task 2.
- **Proportion:** two tasks for a small change; code blocks are signatures plus the one method body the tests do not fully determine.
