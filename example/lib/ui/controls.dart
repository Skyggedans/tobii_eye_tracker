/// The four controls this app needs, built on `package:flutter/widgets.dart`.
///
/// Not a widget library: a layer toggle, a segmented selector, a glyph button
/// and a status dot, which is everything the instrument panel is made of.
/// There is no `InkWell` (it asserts a `Material` ancestor) and no `Tooltip`
/// (the material-free `RawTooltip` needs an `Overlay`, which a `builder:`-only
/// `WidgetsApp` does not build) — the controls are labelled instead, and the
/// glyph-only ones carry a semantics label.
library;

import 'package:flutter/widgets.dart';

import 'glyphs.dart';
import 'theme.dart';

/// A labelled on/off switch: glyph, label and a small track, the whole pill
/// tappable. Reports the value it would flip to.
class ToggleChip extends StatelessWidget {
  const ToggleChip({
    required this.label,
    required this.glyph,
    required this.isOn,
    required this.accent,
    required this.onChanged,
    super.key,
  });

  final String label;
  final Glyph glyph;
  final bool isOn;

  /// The layer's own colour, so the control reads as that layer.
  final Color accent;

  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final foreground = isOn ? accent : Palette.inkDim;

    return _Pressable(
      onPressed: () => onChanged(!isOn),
      child: DecoratedBox(
        decoration: panelDecoration(
          fill: isOn ? accent.withValues(alpha: 0.10) : Palette.panel,
          border: isOn ? accent.withValues(alpha: 0.45) : Palette.stroke,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 7, 8, 7),
          child: Row(
            mainAxisSize: .min,
            children: [
              GlyphIcon(glyph, color: foreground),
              const SizedBox(width: 8),
              Text(label, style: AppText.label.copyWith(color: foreground)),
              const SizedBox(width: 10),
              _Track(isOn: isOn, accent: accent),
            ],
          ),
        ),
      ),
    );
  }
}

class _Track extends StatelessWidget {
  const _Track({required this.isOn, required this.accent});

  final bool isOn;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 22,
      height: 12,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: isOn ? accent.withValues(alpha: 0.30) : Palette.stroke,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: AnimatedAlign(
            alignment: isOn ? Alignment.centerRight : Alignment.centerLeft,
            duration: Metrics.quick,
            curve: Curves.easeOut,
            child: SizedBox.square(
              dimension: 8,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: isOn ? accent : Palette.inkDim,
                  shape: .circle,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One choice in a [SegmentSelector].
class Segment<T> {
  const Segment({
    required this.value,
    required this.label,
    required this.glyph,
  });

  final T value;
  final String label;
  final Glyph glyph;
}

/// A row of mutually exclusive choices. Reports only a change: tapping the
/// selected segment, or any segment while disabled, reports nothing.
class SegmentSelector<T> extends StatelessWidget {
  const SegmentSelector({
    required this.segments,
    required this.value,
    required this.onChanged,
    this.isEnabled = true,
    super.key,
  });

  final List<Segment<T>> segments;
  final T value;
  final ValueChanged<T> onChanged;
  final bool isEnabled;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: panelDecoration(),
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: Row(
          mainAxisSize: .min,
          children: segments
              .map(
                (segment) => _Cell(
                  segment: segment,
                  isSelected: segment.value == value,
                  isEnabled: isEnabled,
                  onChanged: onChanged,
                ),
              )
              .toList(),
        ),
      ),
    );
  }
}

class _Cell<T> extends StatelessWidget {
  const _Cell({
    required this.segment,
    required this.isSelected,
    required this.isEnabled,
    required this.onChanged,
  });

  final Segment<T> segment;
  final bool isSelected;
  final bool isEnabled;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final foreground = isSelected ? Palette.ink : Palette.inkDim;

    return _Pressable(
      onPressed: isEnabled && !isSelected
          ? () => onChanged(segment.value)
          : null,
      isDimmed: !isEnabled,
      child: DecoratedBox(
        decoration: panelDecoration(
          fill: isSelected ? Palette.stroke : null,
          border: null,
          radius: Metrics.radius - 2,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          child: Row(
            mainAxisSize: .min,
            children: [
              GlyphIcon(segment.glyph, color: foreground, size: 12),
              const SizedBox(width: 7),
              Text(
                segment.label,
                style: AppText.label.copyWith(color: foreground),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A glyph-only action, with [label] for semantics and an optional [caption]
/// so a sighted user does not have to guess either.
class GlyphButton extends StatelessWidget {
  const GlyphButton({
    required this.glyph,
    required this.label,
    required this.onPressed,
    this.caption,
    this.isEnabled = true,
    super.key,
  });

  final Glyph glyph;

  /// What the button does, read out by screen readers.
  final String label;

  final VoidCallback onPressed;
  final String? caption;
  final bool isEnabled;

  @override
  Widget build(BuildContext context) {
    final caption = this.caption;

    return Semantics(
      button: true,
      enabled: isEnabled,
      label: label,
      child: _Pressable(
        onPressed: isEnabled ? onPressed : null,
        isDimmed: !isEnabled,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
          child: Row(
            mainAxisSize: .min,
            children: [
              GlyphIcon(glyph, color: Palette.inkDim, size: 13),
              if (caption != null) ...[
                const SizedBox(width: 7),
                Text(caption, style: AppText.label),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The connection / presence indicator: a dot with a soft halo of its own
/// colour, so it reads at a glance without a legend.
class StatusDot extends StatelessWidget {
  const StatusDot({required this.color, this.size = 7, super.key});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: color,
          shape: .circle,
          boxShadow: [
            BoxShadow(
              color: color.withValues(alpha: 0.35),
              blurRadius: size * 1.6,
            ),
          ],
        ),
      ),
    );
  }
}

/// Tap target with a press scale and a dimmed disabled state.
///
/// A `StatefulWidget` rather than a `HookWidget`: `flutter_hooks` is not a
/// dependency of this example and the change that added these controls was not
/// to add one.
class _Pressable extends StatefulWidget {
  const _Pressable({
    required this.onPressed,
    required this.child,
    this.isDimmed = false,
  });

  /// `null` makes the target inert without necessarily dimming it — which is
  /// what a selected segment is.
  final VoidCallback? onPressed;

  final Widget child;
  final bool isDimmed;

  @override
  State<_Pressable> createState() => _PressableState();
}

class _PressableState extends State<_Pressable> {
  bool _isDown = false;

  void _down(bool isDown) {
    if (widget.onPressed == null) return;

    setState(() => _isDown = isDown);
  }

  @override
  Widget build(BuildContext context) {
    final onPressed = widget.onPressed;

    return MouseRegion(
      cursor: onPressed == null
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      child: GestureDetector(
        behavior: .opaque,
        onTap: onPressed,
        onTapDown: (_) => _down(true),
        onTapUp: (_) => _down(false),
        onTapCancel: () => _down(false),
        child: AnimatedScale(
          scale: _isDown ? 0.97 : 1,
          duration: Metrics.quick,
          curve: Curves.easeOut,
          child: Opacity(
            opacity: widget.isDimmed ? 0.38 : 1,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
