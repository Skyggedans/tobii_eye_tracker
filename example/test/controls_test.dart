import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tobii_hub_example/ui/controls.dart';
import 'package:tobii_hub_example/ui/glyphs.dart';
import 'package:tobii_hub_example/ui/theme.dart';

/// The controls expect nothing but a text direction — there is no Material,
/// and `WidgetsApp` would only add what these widgets do not read.
Widget host(Widget child) {
  return Directionality(
    textDirection: .ltr,
    child: Align(alignment: Alignment.topLeft, child: child),
  );
}

enum _Style { points, wireframe }

void main() {
  group('ToggleChip', () {
    testWidgets('flips its value when tapped', (tester) async {
      final reported = <bool>[];

      await tester.pumpWidget(
        host(
          ToggleChip(
            label: 'HEAD',
            glyph: .head,
            isOn: false,
            accent: Palette.head,
            onChanged: reported.add,
          ),
        ),
      );

      await tester.tap(find.byType(ToggleChip));

      expect(reported, [true]);
    });

    testWidgets('flips back off from on', (tester) async {
      final reported = <bool>[];

      await tester.pumpWidget(
        host(
          ToggleChip(
            label: 'GAZE',
            glyph: .gaze,
            isOn: true,
            accent: Palette.gaze,
            onChanged: reported.add,
          ),
        ),
      );

      await tester.tap(find.byType(ToggleChip));

      expect(reported, [false]);
    });

    testWidgets('shows its label', (tester) async {
      await tester.pumpWidget(
        host(
          ToggleChip(
            label: 'HEAD',
            glyph: .head,
            isOn: true,
            accent: Palette.head,
            onChanged: (_) {},
          ),
        ),
      );

      expect(find.text('HEAD'), findsOneWidget);
    });
  });

  group('SegmentSelector', () {
    const segments = [
      Segment(value: _Style.points, label: 'POINTS', glyph: Glyph.points),
      Segment(
        value: _Style.wireframe,
        label: 'WIREFRAME',
        glyph: Glyph.wireframe,
      ),
    ];

    testWidgets('reports the segment that was tapped', (tester) async {
      final reported = <_Style>[];

      await tester.pumpWidget(
        host(
          SegmentSelector<_Style>(
            segments: segments,
            value: .points,
            onChanged: reported.add,
          ),
        ),
      );

      await tester.tap(find.text('WIREFRAME'));

      expect(reported, [_Style.wireframe]);
    });

    testWidgets('ignores a tap on the segment already selected', (
      tester,
    ) async {
      final reported = <_Style>[];

      await tester.pumpWidget(
        host(
          SegmentSelector<_Style>(
            segments: segments,
            value: .points,
            onChanged: reported.add,
          ),
        ),
      );

      await tester.tap(find.text('POINTS'));

      expect(reported, isEmpty);
    });

    testWidgets('reports nothing while disabled', (tester) async {
      final reported = <_Style>[];

      await tester.pumpWidget(
        host(
          SegmentSelector<_Style>(
            segments: segments,
            value: .points,
            isEnabled: false,
            onChanged: reported.add,
          ),
        ),
      );

      await tester.tap(find.text('WIREFRAME'));

      expect(reported, isEmpty);
    });
  });

  group('GlyphButton', () {
    testWidgets('calls back when tapped', (tester) async {
      var taps = 0;

      await tester.pumpWidget(
        host(
          GlyphButton(
            glyph: .recenter,
            label: 'recenter',
            onPressed: () => taps++,
          ),
        ),
      );

      await tester.tap(find.byType(GlyphButton));

      expect(taps, 1);
    });

    testWidgets('does nothing while disabled', (tester) async {
      var taps = 0;

      await tester.pumpWidget(
        host(
          GlyphButton(
            glyph: .recenter,
            label: 'recenter',
            isEnabled: false,
            onPressed: () => taps++,
          ),
        ),
      );

      await tester.tap(find.byType(GlyphButton));

      expect(taps, 0);
    });

    testWidgets('carries its label into semantics', (tester) async {
      final semantics = tester.ensureSemantics();

      await tester.pumpWidget(
        host(
          GlyphButton(
            glyph: .retrain,
            label: 'retrain gaze calibration',
            onPressed: () {},
          ),
        ),
      );

      expect(find.bySemanticsLabel('retrain gaze calibration'), findsOne);

      semantics.dispose();
    });
  });
}
