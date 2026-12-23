# In-app "Redeem code" for subscription offer codes (iOS)

Date: 2026-12-23
Size: small change
Status: approved-pending (short design, awaiting go-ahead)

## Intent and why

The owner is running a holiday giveaway of 100 one-year Premium subscription
codes (App Store Connect **subscription offer codes** for
`dp_premium_yearly_2026`). Winners need a way to redeem those codes **inside
DreamPlayer** instead of bouncing out to the App Store. This adds a "Redeem
code" entry in two places so a winner can activate their free year in-app.

## Goals

- A winner taps "Redeem code", Apple's native sheet opens, they enter their
  code, and the free year activates immediately in DreamPlayer.
- The entry is reachable from the two places a user naturally looks: the
  **paywall sheet** (next to Restore Purchases) and **Settings -> Premium**
  (next to the Restore Purchases row).
- Reusing the existing entitlement pipeline: a redeemed code is just another
  StoreKit transaction, so `Entitlements` grants access with no new purchase
  plumbing.

## Non-goals

- **Not** presenting offers as in-app discounts. That path needs a signed offer
  (App Store Connect API private key + server). This is plain code *redemption*,
  which needs no signing.
- **No** custom code-entry UI. Apple is explicit: "Customers can only redeem
  these offers in your app through the redemption sheet; don't use a custom
  UI." We call Apple's sheet, full stop.
- **No** Android equivalent. Offer codes are an Apple concept and Android is
  free (no paywall), so the entry simply does not appear there.
- **No** new native/Swift code. The redemption API already ships in
  `in_app_purchase_storekit`; we only call it from Dart.

## Constraints

- Apple's API: `presentCodeRedemptionSheet()`, iOS 14+ (DreamPlayer targets
  iOS 18+, so fine). Works on StoreKit 1 and 2.
- The sheet returns `void` - no success/failure. The verdict comes from the
  store, so after the sheet closes we re-scan entitlements (same principle as
  Restore: "the verdict comes from the STORE, never from a cached flag").
- iOS is built in CI and native Swift can't be type-checked locally - but this
  feature adds **no Swift**, only Dart calls into the existing plugin, so it
  does not hit that blind-build problem.

## The mechanism (settled by research, not a choice)

`in_app_purchase_storekit 0.4.12` (already a direct dependency) exposes:

```dart
// InAppPurchaseStoreKitPlatformAddition (from the platform addition)
Future<void> presentCodeRedemptionSheet()
```

Reached via `InAppPurchasePlatformAddition.instance as
InAppPurchaseStoreKitPlatformAddition` (the iOS platform registers it; on
Android it is a different type / absent). No private key, no server, no new
native code.

## The design

### 1. One new method on `Entitlements`

`Future<bool> redeemOfferCode()` in `lib/services/entitlements.dart`:

- Returns `false` immediately on non-iOS (Android immunity / no paywall).
- Resolves `InAppPurchasePlatformAddition.instance`; if it is not an
  `InAppPurchaseStoreKitPlatformAddition`, returns `false` (defensive - keeps
  widget tests and unexpected platforms from throwing).
- Ensures the purchase listener is running (`startPurchaseListener()`), so a
  redeemed transaction is caught even if the post-sheet scan races.
- Awaits `presentCodeRedemptionSheet()` inside try/catch (a cancelled or failed
  sheet must not crash the tap - mirrors the Restore error handling).
- After the sheet returns, calls `revalidate(reason: 'offer code redeemed')`
  so the new transaction grants access. Returns `isEntitled` afterwards.
- Logs through `IapLog` like the rest of the purchase flow.

### 2. Paywall sheet footer (iOS only)

In `lib/screens/paywall_sheet.dart`, the footer `Column` already renders a
centered "Restore Purchases" `TextButton`. Add a centered "Redeem code"
`TextButton` directly above it (same `Colors.white54` style), **only when
`defaultTargetPlatform == TargetPlatform.iOS`**. Tapping it calls
`Entitlements.instance.redeemOfferCode()`. The sheet already closes itself when
`Entitlements` reports an entitlement, so a successful redemption dismisses the
paywall with no extra wiring.

### 3. Settings -> Premium row (iOS only)

In `lib/screens/settings_screen.dart`, the Premium section renders the Restore
Purchases row (`settings_restore_row`). Add a "Redeem code" `TvTile` row beside
it, **only on iOS**, with a stable `ValueKey` (the section's rows are keyed so
conditional insertion does not shift ExpansionTile state - the documented trap).
Tapping it calls `Entitlements.instance.redeemOfferCode()`.

### 4. Wording

The Restore Purchases area is hardcoded English (no l10n keys exist for it).
"Redeem code" matches that treatment - hardcoded English, consistent with
Restore. (Adding l10n for just this one string would be inconsistent with its
neighbour.)

## Approaches considered

- **Where:** paywall only / Settings only / **both**. Chosen: **both** (owner's
  call) - the paywall is the "I have a code" moment for a free user, Settings
  is the persistent, discoverable place.
- **Redemption UI:** Apple's native sheet (**forced** - custom UI is disallowed)
  vs a custom text field. Only the native sheet is viable.
- **Entitlement pickup:** re-scan after the sheet (**chosen**) vs relying only
  on the purchase stream. We do both: start the listener AND revalidate, so a
  redemption is never missed regardless of which delivers first.

## What's left to the builder

- Exact widget placement/spacing in the paywall footer and Settings row to match
  the surrounding style.
- Test seams: the plugin channel can't run under `flutter test` (same as the
  existing Restore/Purchase tests), so the UI + wiring is pinned by
  source-reading tests and the gating logic is unit-tested where it can be.
- Confirm the Settings Premium row key naming follows the existing
  `settings_*_row` convention.

## Testing plan (high level)

- `redeemOfferCode()` returns false on Android and when the platform addition is
  absent (unit).
- Source-reading pins: paywall footer has the iOS-gated "Redeem code" button
  wired to `redeemOfferCode()`; Settings Premium has the iOS-gated row with a
  stable key wired to `redeemOfferCode()`; `redeemOfferCode()` calls
  `presentCodeRedemptionSheet()` and `revalidate`.
- Existing entitlement tests keep passing (no behaviour change to the purchase
  path).
