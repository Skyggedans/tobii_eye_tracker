/// The demo's design tokens.
///
/// There is no Material and no runtime theming: the app is a dark, single-screen
/// instrument panel, so the tokens are plain constants rather than an inherited
/// theme. Every [TextStyle] in the app comes from [AppText] — `WidgetsApp` is
/// handed [AppText.body] as its `textStyle`, which is the whole typography
/// inheritance this app has.
library;

import 'package:flutter/widgets.dart';

/// The palette. Two layers share one canvas, so they are told apart by weight
/// as much as by hue: the head is a cool, muted cloud and the gaze is the
/// brightest thing on screen.
abstract final class Palette {
  /// The window.
  static const Color background = Color(0xFF0B0F12);

  /// Control strip, readout panels.
  static const Color panel = Color(0xFF121A1F);

  /// Hairlines: panel borders, the stage frame, the crosshair.
  static const Color stroke = Color(0xFF1E2A31);

  /// Readouts and labels.
  static const Color ink = Color(0xFFE6EDF0);
  static const Color inkDim = Color(0xFF7E8F99);

  /// The head layer: ice blue, depth-shaded by the painter.
  static const Color head = Color(0xFF8FB8D8);

  /// The nose ray, the one warm accent on the head.
  static const Color nose = Color(0xFFFFC24B);

  /// The gaze layer: the demo's signature teal.
  static const Color gaze = Color(0xFF2FE3C8);

  /// Status.
  static const Color ok = Color(0xFF5CDB8A);
  static const Color warn = Color(0xFFFFC24B);
  static const Color bad = Color(0xFFFF6B6B);
}

/// Type. Only Roboto Regular and Medium are bundled, so the app uses exactly
/// those two weights — `fontFamily` is always named, because the GLFW embedder
/// resolves no system font behind an unnamed family.
abstract final class AppText {
  static const String _family = 'Roboto';

  /// The app-wide default, handed to `WidgetsApp.textStyle`.
  static const TextStyle body = TextStyle(
    fontFamily: _family,
    fontSize: 13,
    height: 1.25,
    color: Palette.ink,
  );

  /// The product name in the status bar.
  static const TextStyle title = TextStyle(
    fontFamily: _family,
    fontSize: 12,
    fontWeight: FontWeight.w500,
    letterSpacing: 2.4,
    color: Palette.ink,
  );

  /// Control labels: HEAD, GAZE, POINTS, WIREFRAME.
  static const TextStyle label = TextStyle(
    fontFamily: _family,
    fontSize: 10,
    fontWeight: FontWeight.w500,
    letterSpacing: 1.3,
    color: Palette.inkDim,
  );

  /// The live numbers. Tabular figures so a changing digit cannot shift the
  /// line, which at 33 Hz would otherwise shimmer.
  static const TextStyle readout = TextStyle(
    fontFamily: _family,
    fontSize: 12,
    height: 1.3,
    color: Palette.ink,
    fontFeatures: [FontFeature.tabularFigures()],
  );
}

/// The app's one surface recipe: a fill, a hairline border and a rounded
/// corner. A null [fill] or [border] leaves that half off.
BoxDecoration panelDecoration({
  Color? fill = Palette.panel,
  Color? border = Palette.stroke,
  double radius = Metrics.radius,
}) {
  return BoxDecoration(
    color: fill,
    borderRadius: BorderRadius.circular(radius),
    border: border == null
        ? null
        : Border.all(color: border, width: Metrics.hair),
  );
}

/// Spacing, sizes and durations.
abstract final class Metrics {
  /// The status bar's height.
  static const double bar = 44;

  /// The window's side padding.
  static const double gutter = 16;

  /// Corner radius on panels and controls.
  static const double radius = 6;

  /// Every border in the app is one physical hairline.
  static const double hair = 1;

  /// Toggle and press feedback.
  static const Duration quick = Duration(milliseconds: 140);
}
