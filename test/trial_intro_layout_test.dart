import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dream_player/screens/trial_intro_screen.dart';

/// The 7-day trial intro must fit (or scroll) on every window shape.
///
/// The screen was a fixed-height Column with two Spacers and nine feature rows
/// inside a NON-scrollable body, so any window shorter than the content's
/// intrinsic height (~660dp) threw "A RenderFlex overflowed by N pixels on the
/// bottom" - 265px on a landscape phone (873x393dp), more than the 337px a
/// user reported on-device (user report 2026-12-11).

/// Every window shape the trial intro can appear in. Anything shorter than the
/// content's intrinsic height used to overflow before the scroll fix.
class _Shape {
  const _Shape(this.name, this.width, this.height);
  final String name;
  final double width;
  final double height;
}

const List<_Shape> _shapes = [
  _Shape('phone portrait', 393, 866),
  _Shape('phone landscape', 873, 393),
  _Shape('small phone portrait', 360, 640),
  _Shape('iPad Split View 1/3', 320, 1366),
  _Shape('iPad Split View 2/3 portrait', 682, 1024),
  _Shape('iPad landscape', 1194, 834),
  _Shape('folded Duo cover', 852, 393),
  _Shape('landscape 800x360', 800, 360),
];

void main() {
  Future<void> pumpAt(
    WidgetTester tester,
    double width,
    double height, {
    double dpr = 2.75,
  }) async {
    tester.view.physicalSize = Size(width * dpr, height * dpr);
    tester.view.devicePixelRatio = dpr;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(const MaterialApp(home: TrialIntroScreen()));
    await tester.pumpAndSettle();
  }

  // One testWidgets PER shape: a shared loop keeps a single framework error
  // state, which hid the folded-Duo overflow while investigating the bug.
  for (final shape in _shapes) {
    testWidgets('${shape.name}: no overflow, CTA reachable', (tester) async {
      await pumpAt(tester, shape.width, shape.height);
      expect(
        tester.takeException(),
        isNull,
        reason:
            'the ${shape.name} window (${shape.width}x${shape.height}dp) '
            'overflows the trial intro',
      );
      final cta = find.text('Start 7-Day Free Trial');
      expect(cta, findsOneWidget, reason: 'CTA missing on ${shape.name}');
      if (shape.height < 400) {
        // A short window scrolls, so bring the CTA into view before tapping it.
        await tester.scrollUntilVisible(cta, 200);
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'the ${shape.name} window overflows while scrolling',
        );
      }
      // The screen still lays out centred on a tall window: the icon block is
      // not pinned to the very top edge.
      if (shape.height >= 866) {
        final icon = tester.getTopLeft(find.byIcon(Icons.play_circle_fill));
        expect(
          icon.dy,
          greaterThan(8),
          reason: 'a tall window must stay vertically centred',
        );
      }
    });
  }
}
