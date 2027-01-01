import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Regression guard for the font-picker sheet's safe area (audit 2027-01-01).
///
/// The picker is a DraggableScrollableSheet inside a full-height modal bottom
/// sheet. showModalBottomSheet's default useSafeArea=false strips the top
/// safe-area padding (MediaQuery.removePadding), and the sheet has no inner
/// SafeArea - so the ONLY thing keeping its search field out of the iPhone
/// status-bar zone is the child-size cap: at maxChildSize X the sheet's top
/// edge sits at (1 - X) of the screen height. A notched iPhone has a 59pt top
/// safe area; on the smallest current iPhone (852pt) that needs
///
///   (1 - X) * 852 >= 59   =>   X <= 0.93
///
/// The old 0.95 put the search field's top 16pt under the status bar (over
/// the battery icon) at full drag - the same overlap class as the paywall
/// report. The cap is now 0.9 (top edge >= 85pt on iPhone, >= 66pt on SE);
/// the 0.85 initial size is untouched, so the opening view is unchanged.
///
/// The sheet widget is private to settings_screen.dart and the settings
/// screen is too heavy to pump here, so the invariant is pinned by reading
/// the source - the same approach the paywall/redeem wiring tests use.
void main() {
  test('the font picker cannot be dragged into the iPhone status-bar zone',
      () {
    final src = File('lib/screens/settings_screen.dart').readAsStringSync();
    final at = src.indexOf('initialChildSize: 0.85');
    expect(at, greaterThan(-1),
        reason: 'font-picker DraggableScrollableSheet not found');
    // Wide window: an explanatory comment now sits between the two sizes.
    final block = src.substring(at, at + 800);
    final match = RegExp(r'maxChildSize:\s*([\d.]+)').firstMatch(block);
    expect(match, isNotNull, reason: 'maxChildSize missing near the sheet');
    final max = double.parse(match!.group(1)!);
    // (1 - max) * 852 >= 59 on the smallest current iPhone.
    expect(max, lessThanOrEqualTo(0.93),
        reason: 'maxChildSize $max lets the sheet top edge enter the 59pt '
            'status-bar zone at full drag');
  });
}
