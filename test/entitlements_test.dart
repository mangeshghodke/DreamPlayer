import 'package:flutter_test/flutter_test.dart';

import 'package:dream_player/services/entitlements.dart';

void main() {
  setUp(() => Entitlements.instance.resetForTest());

  group('Entitlements', () {
    test('checkGate returns notRequired when gate disabled', () {
      expect(
        checkGate(gateEnabled: false, advanced: false, paywallActive: true),
        GateResult.notRequired,
      );
    });

    test('checkGate returns notRequired when paywall inactive', () {
      expect(
        checkGate(gateEnabled: true, advanced: false, paywallActive: false),
        GateResult.notRequired,
      );
    });

    test('checkGate returns available when advanced', () {
      expect(
        checkGate(gateEnabled: true, advanced: true, paywallActive: true),
        GateResult.available,
      );
    });

    test(
      'checkGate returns paywallNeeded when not advanced + paywall active',
      () {
        expect(
          checkGate(gateEnabled: true, advanced: false, paywallActive: true),
          GateResult.paywallNeeded,
        );
      },
    );

    test('Android is always advanced (immunity guarantee)', () async {
      final e = Entitlements.instance;
      // Flutter tests run with defaultTargetPlatform == android.
      expect(e.advanced, isTrue);
      // Even after the debug override, advanced stays true on Android.
      await e.setDebugFreeUser(true);
      expect(e.advanced, isTrue);
      expect(e.isAdvanced, isFalse);
      await e.setDebugFreeUser(false);
      expect(e.advanced, isTrue);
    });

    test('dspSettingMayStayEnabled: a saved OFF never becomes ON', () {
      expect(
        dspSettingMayStayEnabled(
          saved: false,
          advanced: false,
          paywallActive: true,
        ),
        isFalse,
      );
      expect(
        dspSettingMayStayEnabled(
          saved: false,
          advanced: true,
          paywallActive: true,
        ),
        isFalse,
      );
    });

    test('dspSettingMayStayEnabled: a saved ON survives while entitled', () {
      expect(
        dspSettingMayStayEnabled(
          saved: true,
          advanced: true,
          paywallActive: true,
        ),
        isTrue,
      );
    });

    test('dspSettingMayStayEnabled: a lapsed entitlement forces the OFF', () {
      expect(
        dspSettingMayStayEnabled(
          saved: true,
          advanced: false,
          paywallActive: true,
        ),
        isFalse,
      );
    });

    test('dspSettingMayStayEnabled: an inactive paywall never corrects', () {
      expect(
        dspSettingMayStayEnabled(
          saved: true,
          advanced: false,
          paywallActive: false,
        ),
        isTrue,
      );
    });

    test('effectiveDspSetting never touches Android (immunity guarantee)', () {
      // Flutter tests run with defaultTargetPlatform == android, where the
      // paywall is not even active - a saved ON must stay ON.
      expect(effectiveDspSetting(true), isTrue);
      expect(effectiveDspSetting(false), isFalse);
    });

    test('7-day trial is inactive until started', () {
      final e = Entitlements.instance;
      expect(e.trialActive, isFalse);
      expect(e.isEntitled, e.isAdvanced);
    });

    test('trial is active for 7 days then expires (wall clock)', () async {
      final e = Entitlements.instance;
      await e.setDebugFreeUser(true); // paywall context (Android debug runner)
      e.setTrialStartedAtForTest(null); // discard the debug-toggle lazy start
      expect(e.trialActive, isFalse); // trial not started yet
      e.setTrialStartedAtForTest(DateTime.now());
      expect(e.trialActive, isTrue);
      expect(e.isEntitled, isTrue); // trial grants every gate
      // 6 days in -> still active.
      e.setTrialStartedAtForTest(
        DateTime.now().subtract(const Duration(days: 6, hours: 23)),
      );
      expect(e.trialActive, isTrue);
      // 7 days + 1 minute -> expired -> no longer entitled (paywall engages).
      e.setTrialStartedAtForTest(
        DateTime.now().subtract(const Duration(days: 7, minutes: 1)),
      );
      expect(e.trialActive, isFalse);
      expect(e.isEntitled, isFalse);
    });

    test('debug trial-expired override kills an active trial', () async {
      final e = Entitlements.instance;
      await e.setDebugFreeUser(true);
      e.setTrialStartedAtForTest(DateTime.now());
      expect(e.trialActive, isTrue);
      await e.setDebugTrialExpired(true);
      expect(e.trialActive, isFalse);
      expect(e.isEntitled, isFalse);
      await e.setDebugTrialExpired(false);
      expect(e.trialActive, isTrue);
    });

    test('debugFreeUser toggle does NOT auto-start the trial', () async {
      final e = Entitlements.instance;
      expect(e.trialActive, isFalse);
      await e.setDebugFreeUser(true);
      // The override flips free-user mode but does NOT start the trial;
      // the trial only begins when the user explicitly taps Start Free Trial.
      expect(e.trialActive, isFalse);
      await e.setDebugFreeUser(false);
      expect(e.debugFreeUser, isFalse);
    });

    test('startTrial sets the trial start time', () async {
      final e = Entitlements.instance;
      e.setTrialStartedAtForTest(null);
      // On Android trialActive is false unless debugFreeUser is set;
      // simulate iOS context by enabling the override so the timer matters.
      await e.setDebugFreeUser(true);
      expect(e.trialActive, isFalse);
      await e.startTrial();
      expect(e.trialActive, isTrue);
      expect(e.trialStartedEver, isTrue);
      await e.setDebugFreeUser(false);
    });

    test('toggling trial expired off resets the countdown', () async {
      final e = Entitlements.instance;
      e.setTrialStartedAtForTest(null);
      await e.setDebugFreeUser(true);
      await e.startTrial();
      expect(e.trialActive, isTrue);
      // Advance 2 days so only 5 days remain.
      e.setTrialStartedAtForTest(
        DateTime.now().subtract(const Duration(days: 2)),
      );
      await e.setDebugTrialExpired(true);
      expect(e.trialActive, isFalse);
      expect(e.trialRemaining.inDays, 0);
      // Toggling expiry OFF restarts a fresh 7-day trial from now - it does not
      // restore the 5 days left on the old start time.
      await e.setDebugTrialExpired(false);
      expect(e.trialActive, isTrue);
      final remaining = e.trialRemaining.inDays;
      // Fresh 7-day trial: inDays truncates fractional days, so a fresh start
      // reads as 6 days (7d minus seconds) up to 7 days (exactly at start).
      expect(remaining, greaterThanOrEqualTo(6));
      expect(remaining, lessThanOrEqualTo(7));
      await e.setDebugFreeUser(false);
    });

    test('debugFreeUser toggle sets free-user then restores', () async {
      final e = Entitlements.instance;
      expect(e.debugFreeUser, isFalse);
      await e.setDebugFreeUser(true);
      expect(e.debugFreeUser, isTrue);
      expect(e.isAdvanced, isFalse);
      await e.setDebugFreeUser(false);
      expect(e.debugFreeUser, isFalse);
      expect(e.isAdvanced, e.advanced);
    });
  });
}
