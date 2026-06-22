import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:tobii_hub/tobii_hub.dart';

void main() {
  runApp(const TobiiDemoApp());
}

class TobiiDemoApp extends StatelessWidget {
  const TobiiDemoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Tobii Hub Demo',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        primarySwatch: Colors.teal,
      ),
      home: const GazePage(),
    );
  }
}

class GazePage extends StatefulWidget {
  const GazePage({super.key});

  @override
  State<GazePage> createState() => _GazePageState();
}

class _GazePageState extends State<GazePage>
    with SingleTickerProviderStateMixin {
  final TobiiHub _tobii = TobiiHub.instance;

  GazeSample? _gaze;
  TobiiStatus _status = const TobiiStatus(state: 'idle', message: '');
  bool _running = false;

  /// The tracker's normalized gaze isn't centered/symmetric and only spans a
  /// narrow sub-range of 0..1, so by default we stretch the *observed* range to
  /// fill the rectangle (look into each corner once to train it).
  bool _calibrated = true;
  final _GazeCalibrator _calib = _GazeCalibrator();

  /// One-Euro filtering (per axis) kills jitter while the eye is fixated yet
  /// stays responsive on saccades; a per-frame Ticker then eases the drawn dot
  /// toward the filtered target so motion between ~30 Hz samples looks smooth.
  bool _smooth = true;
  final _OneEuroFilter _fx = _OneEuroFilter(minCutoff: 0.9, beta: 0.6);
  final _OneEuroFilter _fy = _OneEuroFilter(minCutoff: 0.9, beta: 0.6);
  Offset? _target; // filtered, calibrated target in 0..1
  Offset? _display; // eased on-screen position in 0..1
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick)..start();
    _tobii.gaze.listen((g) {
      if (g.valid) {
        _calib.observe(g.x, g.y);
        final c = _calibrated ? _calib.map(g.x, g.y) : Offset(g.x, g.y);
        if (_smooth) {
          _target = Offset(
            _fx.filter(c.dx, g.timestampUs),
            _fy.filter(c.dy, g.timestampUs),
          );
        } else {
          _target = c;
          _display = c;
        }
      }
      if (mounted) setState(() => _gaze = g);
    });
    _tobii.status.listen((s) {
      if (mounted) setState(() => _status = s);
    });
    _start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  /// Frame-rate-independent exponential ease of the drawn dot toward [_target].
  void _onTick(Duration elapsed) {
    final dt = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    if (!_smooth || !_running) return;
    final t = _target;
    if (t == null) return;
    final d = _display;
    if (d == null) {
      _display = t;
    } else {
      if ((d - t).distanceSquared < 1e-8) return; // already settled
      final a = (1 - math.exp(-dt / 0.05)).clamp(0.0, 1.0); // ~50 ms time const
      _display = Offset.lerp(d, t, a);
    }
    if (mounted) setState(() {});
  }

  void _resetFilters() {
    _fx.reset();
    _fy.reset();
    _target = null;
    _display = null;
  }

  Future<void> _start() async {
    await _tobii.subscribe(gaze: true, presence: true);
    if (mounted) setState(() => _running = true);
  }

  Future<void> _stop() async {
    await _tobii.unsubscribe();
    if (mounted) {
      setState(() {
        _running = false;
        _gaze = null;
        _resetFilters();
      });
    }
  }

  Color get _statusColor {
    switch (_status.state) {
      case 'subscribed':
        return Colors.greenAccent;
      case 'busy':
      case 'error':
      case 'closed':
        return Colors.redAccent;
      default:
        return Colors.amberAccent;
    }
  }

  @override
  Widget build(BuildContext context) {
    final gaze = _gaze;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tobii Hub — Gaze'),
        actions: [
          Row(
            children: [
              const Text('smooth'),
              Switch(
                value: _smooth,
                onChanged: (v) => setState(() {
                  _smooth = v;
                  _resetFilters();
                }),
              ),
              const SizedBox(width: 8),
              const Text('calibrate'),
              Switch(
                value: _calibrated,
                onChanged: (v) => setState(() => _calibrated = v),
              ),
            ],
          ),
          IconButton(
            tooltip: 'Reset calibration',
            icon: const Icon(Icons.refresh),
            onPressed: () => setState(() {
              _calib.reset();
              _resetFilters();
            }),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Icon(Icons.circle, size: 12, color: _statusColor),
                const SizedBox(width: 6),
                Text(
                  _status.state +
                      (_status.message.isEmpty ? '' : ': ${_status.message}'),
                ),
              ],
            ),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              gaze == null
                  ? 'Waiting for gaze…'
                  : gaze.valid
                      ? 'raw x: ${gaze.x.toStringAsFixed(3)}    y: ${gaze.y.toStringAsFixed(3)}'
                          '${_calibrated ? '    (${_calib.ready ? 'calibrated' : 'training — look into each corner'})' : ''}'
                      : 'gaze lost',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 16),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // While running we keep showing the last point through brief
                  // gaze dropouts; smoothing uses the eased dot, otherwise the
                  // (calibrated) target directly.
                  final Offset? point =
                      _running ? (_smooth ? _display : _target) : null;
                  return CustomPaint(
                    size: Size(constraints.maxWidth, constraints.maxHeight),
                    painter: _GazePainter(gaze: point),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _running ? _stop : _start,
        icon: Icon(_running ? Icons.stop : Icons.play_arrow),
        label: Text(_running ? 'Stop' : 'Start'),
      ),
    );
  }
}

/// Adaptive auto-calibration: the tracker's normalized gaze only spans a narrow,
/// off-center sub-range of 0..1, so we learn the observed [min..max] per axis
/// and remap it onto the full 0..1 rectangle. Mirrors the approach used by the
/// `tobii-gaze-keys` client. Grows the envelope to fit new samples, then relaxes
/// it gently toward the center so a one-off outlier can't pin an extreme.
class _GazeCalibrator {
  static const double _minSpan = 0.08; // need this much range before remapping
  static const double _relax = 0.0008; // per-sample pull toward center

  double _xMin = double.infinity, _xMax = double.negativeInfinity;
  double _yMin = double.infinity, _yMax = double.negativeInfinity;

  bool get ready =>
      (_xMax - _xMin) >= _minSpan && (_yMax - _yMin) >= _minSpan;

  void reset() {
    _xMin = _yMin = double.infinity;
    _xMax = _yMax = double.negativeInfinity;
  }

  void observe(double x, double y) {
    _xMin = x < _xMin ? x : _xMin;
    _xMax = x > _xMax ? x : _xMax;
    _yMin = y < _yMin ? y : _yMin;
    _yMax = y > _yMax ? y : _yMax;
    final cx = 0.5 * (_xMin + _xMax);
    final cy = 0.5 * (_yMin + _yMax);
    _xMin += (cx - _xMin) * _relax;
    _xMax += (cx - _xMax) * _relax;
    _yMin += (cy - _yMin) * _relax;
    _yMax += (cy - _yMax) * _relax;
  }

  /// Remap a raw gaze sample to a 0..1 point. Until the observed range is wide
  /// enough we keep the point centered so it doesn't jitter from noise.
  Offset map(double x, double y) {
    if (!ready) return const Offset(0.5, 0.5);
    return Offset(
      ((x - _xMin) / (_xMax - _xMin)).clamp(0.0, 1.0),
      ((y - _yMin) / (_yMax - _yMin)).clamp(0.0, 1.0),
    );
  }
}

/// One-Euro filter (Casiez et al. 2012): a low-pass whose cutoff rises with the
/// signal's speed. At low speed (fixation) the cutoff is low → heavy smoothing,
/// so the dot stops shaking; at high speed (saccade) the cutoff rises → little
/// lag, so the dot keeps up with the eye. Tune with [minCutoff] (lower = steadier
/// when still) and [beta] (higher = snappier when moving).
class _OneEuroFilter {
  _OneEuroFilter({
    this.minCutoff = 1.0,
    this.beta = 0.0,
  });

  final double minCutoff;
  final double beta;

  /// Cutoff for the derivative (speed) low-pass. The default works well; left
  /// as a constant rather than a knob.
  static const double dCutoff = 1.0;

  double? _xPrev;
  double? _dxPrev;
  int? _tPrevUs;

  static double _alpha(double cutoff, double dt) {
    final tau = 1.0 / (2 * math.pi * cutoff);
    return 1.0 / (1.0 + tau / dt);
  }

  void reset() {
    _xPrev = null;
    _dxPrev = null;
    _tPrevUs = null;
  }

  double filter(double x, int tUs) {
    if (_tPrevUs == null) {
      _xPrev = x;
      _dxPrev = 0.0;
      _tPrevUs = tUs;
      return x;
    }
    var dt = (tUs - _tPrevUs!) / 1e6;
    if (dt <= 0) dt = 1 / 60; // guard against equal/out-of-order timestamps

    final dx = (x - _xPrev!) / dt;
    final aD = _alpha(dCutoff, dt);
    final dxHat = aD * dx + (1 - aD) * _dxPrev!;

    final cutoff = minCutoff + beta * dxHat.abs();
    final a = _alpha(cutoff, dt);
    final xHat = a * x + (1 - a) * _xPrev!;

    _xPrev = xHat;
    _dxPrev = dxHat;
    _tPrevUs = tUs;
    return xHat;
  }
}

/// Draws the screen rectangle and the normalized gaze point mapped onto it.
class _GazePainter extends CustomPainter {
  _GazePainter({required this.gaze});

  /// Normalized gaze point (0..1) or null when unavailable.
  final Offset? gaze;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;

    // Border of the "screen" rectangle.
    final border = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = Colors.tealAccent.withValues(alpha: 0.7);
    canvas.drawRect(rect.deflate(1), border);

    // Center crosshair for reference.
    final guide = Paint()
      ..color = Colors.white24
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(size.width / 2, 0),
      Offset(size.width / 2, size.height),
      guide,
    );
    canvas.drawLine(
      Offset(0, size.height / 2),
      Offset(size.width, size.height / 2),
      guide,
    );

    final g = gaze;
    if (g == null) return;

    final p = Offset(
      g.dx.clamp(0.0, 1.0) * size.width,
      g.dy.clamp(0.0, 1.0) * size.height,
    );

    // Soft halo.
    canvas.drawCircle(
      p,
      28,
      Paint()..color = Colors.tealAccent.withValues(alpha: 0.18),
    );
    // Solid dot.
    canvas.drawCircle(p, 10, Paint()..color = Colors.tealAccent);
    // Outline.
    canvas.drawCircle(
      p,
      10,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(_GazePainter old) => old.gaze != gaze;
}
