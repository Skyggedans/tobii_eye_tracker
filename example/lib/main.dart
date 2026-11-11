import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:tobii_eye_tracker/tobii_eye_tracker.dart';

import 'stage/head_layer.dart';
import 'stage/stage.dart';
import 'track/health.dart';
import 'track/subscription.dart';
import 'track/tracking.dart';
import 'ui/controls.dart';
import 'ui/readout.dart';
import 'ui/theme.dart';

void main() {
  runApp(const TobiiHubApp());
}

/// The demo's root.
///
/// `WidgetsApp` rather than `MaterialApp`: one screen, no routing, no Material.
/// `builder:` alone is the minimal legal form — `home:` would additionally
/// demand a `pageRouteBuilder` — and it builds no `Navigator` and no `Overlay`,
/// which is why the controls are labelled instead of carrying tooltips.
/// `textStyle` is the app's whole typography inheritance, and the page paints
/// its own background because there is no `Scaffold` to do it.
class TobiiHubApp extends StatelessWidget {
  const TobiiHubApp({super.key});

  @override
  Widget build(BuildContext context) {
    return WidgetsApp(
      title: 'Tobii Hub',
      color: Palette.background,
      debugShowCheckedModeBanner: false,
      textStyle: AppText.body,
      builder: (context, child) => const TrackPage(),
    );
  }
}

/// The one screen: the head pose and the gaze point on one rectangle, each
/// switchable on its own.
class TrackPage extends StatefulWidget {
  const TrackPage({super.key});

  @override
  State<TrackPage> createState() => _TrackPageState();
}

/// A `StatefulWidget` rather than a `HookWidget`: `flutter_hooks` is not a
/// dependency of this example, and the page drives a [Ticker] through
/// [SingleTickerProviderStateMixin].
class _TrackPageState extends State<TrackPage>
    with SingleTickerProviderStateMixin {
  final TobiiEyeTracker _tobii = TobiiEyeTracker.instance;

  // ---- What is shown, which is also what is subscribed -----------------------
  bool _isHeadShown = true;
  bool _isGazeShown = true;
  HeadStyle _headStyle = .points;

  /// One-Euro filtering kills jitter while fixated/still yet stays responsive on
  /// fast motion; the per-frame [Ticker] then eases the drawn result so motion
  /// between ~33 Hz samples looks smooth.
  bool _isSmooth = true;

  /// The tracker's normalized gaze isn't centered/symmetric and only spans a
  /// narrow sub-range of 0..1, so by default we stretch the observed range to
  /// fill the rectangle (look into each corner once to train it).
  bool _isCalibrated = true;

  late final SubscriptionController _subscription;
  late final Ticker _ticker;
  late final List<StreamSubscription<Object>> _streams;

  // ---- Connection and liveness ----------------------------------------------
  TobiiStatus _status = const TobiiStatus(state: 'idle', message: '');

  /// Cached across re-subscribes: the daemon reports presence on change only,
  /// and replays it just once, when the bit is newly added.
  bool? _isPresent;

  final StreamHealth _headHealth = StreamHealth();
  final StreamHealth _gazeHealth = StreamHealth();
  StreamState _headState = .off;
  StreamState _gazeState = .off;

  // ---- Gaze ------------------------------------------------------------------
  GazeSample? _gaze;
  final GazeCalibrator _gazeCalibrator = GazeCalibrator();
  final OneEuroFilter _filterGazeX = OneEuroFilter(minCutoff: 0.9, beta: 0.6);
  final OneEuroFilter _filterGazeY = OneEuroFilter(minCutoff: 0.9, beta: 0.6);
  Offset? _gazeTarget; // filtered, calibrated, 0..1
  Offset? _gazeDisplay; // eased, 0..1

  // ---- Head ------------------------------------------------------------------
  HeadSample? _head;
  final HeadCalibrator _headCalibrator = HeadCalibrator();
  final OneEuroFilter _filterTx = OneEuroFilter(minCutoff: 1.2, beta: 0.5);
  final OneEuroFilter _filterTy = OneEuroFilter(minCutoff: 1.2, beta: 0.5);
  final OneEuroFilter _filterPitch = OneEuroFilter(minCutoff: 1.2, beta: 0.4);
  final OneEuroFilter _filterYaw = OneEuroFilter(minCutoff: 1.2, beta: 0.4);
  final OneEuroFilter _filterRoll = OneEuroFilter(minCutoff: 1.2, beta: 0.4);
  HeadPose? _headTarget;
  HeadPose? _headDisplay;

  /// Everything on screen that changes with the frame rather than with a tap.
  /// Held in a notifier so the ticker can refresh the stage and the readouts
  /// without rebuilding the controls: a plain `setState` per frame rebuilt 92
  /// elements, 87% of them a control strip that only a tap can change.
  late final ValueNotifier<_Frame> _frame = ValueNotifier(_frameNow());

  /// The ticker's clock, which is also the clock the health states are read on.
  Duration _now = Duration.zero;

  /// Set by the stream handlers; a sample never calls `setState` itself, or
  /// with both streams on the page would rebuild ~66 times a second on top of
  /// the ticker's own 60.
  bool _isDirty = false;

  StreamMask get _mask =>
      StreamMask(isHeadWanted: _isHeadShown, isGazeWanted: _isGazeShown);

  @override
  void initState() {
    super.initState();

    _subscription = SubscriptionController(
      apply: (mask) => _tobii.subscribe(
        head: mask.isHeadWanted,
        gaze: mask.isGazeWanted,
        // Always on: it is the floor that keeps the daemon's engine warm, and
        // the status bar's badge needs it.
        presence: true,
      ),
    );

    _streams = [
      _tobii.gaze.listen(_onGaze),
      _tobii.head.listen(_onHead),
      _tobii.presence.listen(_onPresence),
      _tobii.status.listen(_onStatus),
    ];

    _headHealth.want(_now);
    _gazeHealth.want(_now);
    _subscription.want(_mask);

    _ticker = createTicker(_onTick)..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _subscription.dispose();
    _frame.dispose();

    for (final stream in _streams) {
      stream.cancel();
    }

    // On the way out a cold re-open no longer matters, so this is the one place
    // the demo really stops the streams.
    _tobii.unsubscribe();

    super.dispose();
  }

  // ---- Samples ---------------------------------------------------------------

  void _onGaze(GazeSample sample) {
    _gazeHealth.sample(_now, isValid: sample.valid);
    _gaze = sample;

    if (sample.valid) {
      _gazeCalibrator.observe(sample.x, sample.y);

      final point = _isCalibrated
          ? _gazeCalibrator.map(sample.x, sample.y)
          : Offset(sample.x, sample.y);

      if (_isSmooth) {
        _gazeTarget = Offset(
          _filterGazeX.filter(point.dx, sample.timestampUs),
          _filterGazeY.filter(point.dy, sample.timestampUs),
        );
      } else {
        _gazeTarget = point;
        _gazeDisplay = point;
      }
    }

    _isDirty = true;
  }

  void _onHead(HeadSample sample) {
    _headHealth.sample(_now, isValid: sample.isValid);
    _head = sample;

    // A pose that is not valid holds no measurement: leave the drawn head
    // where it is and only report the loss.
    if (sample.isValid) {
      _headCalibrator.observe(sample);

      final pose = _headCalibrator.center(sample).forDrawing;
      final ts = sample.timestampUs;

      _headTarget = _isSmooth
          ? HeadPose(
              tx: _filterTx.filter(pose.tx, ts),
              ty: _filterTy.filter(pose.ty, ts),
              pitch: _filterPitch.filter(pose.pitch, ts),
              yaw: _filterYaw.filter(pose.yaw, ts),
              roll: _filterRoll.filter(pose.roll, ts),
              scale: pose.scale,
            )
          : pose;

      if (!_isSmooth) _headDisplay = _headTarget;
    }

    _isDirty = true;
  }

  // Presence and status are reported on change only, not per sample, so these
  // two rebuild the page directly: they move the status bar and the daemon
  // line, which are outside the ticker's frame.
  void _onPresence(PresenceSample sample) {
    if (mounted) setState(() => _isPresent = sample.present);
  }

  void _onStatus(TobiiStatus status) {
    if (mounted) setState(() => _status = status);
  }

  // ---- The frame -------------------------------------------------------------

  /// Eases the drawn values toward their targets and publishes at most one
  /// frame, and only when something actually changed.
  void _onTick(Duration elapsed) {
    final dt = (elapsed - _now).inMicroseconds / 1e6;

    _now = elapsed;

    var hasChanged = _isDirty;

    _isDirty = false;

    if (_isSmooth) {
      // Frame-rate-independent exponential ease, ~50 ms time constant.
      final a = (1 - math.exp(-dt / 0.05)).clamp(0.0, 1.0);

      if (_easeGaze(a)) hasChanged = true;

      if (_easeHead(a)) hasChanged = true;
    }

    // A health change also moves the status bar, which is outside the frame.
    if (_refreshStates()) {
      hasChanged = true;

      if (mounted) setState(() {});
    }

    if (hasChanged) _frame.value = _frameNow();
  }

  /// What the stage and the readouts should show right now.
  _Frame _frameNow() {
    return _Frame(
      head: _headDisplay,
      gaze: _gazeDisplay,
      headText: headLine(_headState, _head),
      gazeText: gazeLine(_gazeState, _gaze, calibration: _calibration),
    );
  }

  /// Re-reads both health states; true when either moved.
  bool _refreshStates() {
    final head = _headHealth.stateAt(_now);
    final gaze = _gazeHealth.stateAt(_now);

    if (head == _headState && gaze == _gazeState) return false;

    _headState = head;
    _gazeState = gaze;

    return true;
  }

  bool _easeGaze(double a) {
    final target = _gazeTarget;

    if (target == null) return false;

    final drawn = _gazeDisplay;

    if (drawn == null) {
      _gazeDisplay = target;

      return true;
    }

    if ((drawn - target).distanceSquared < 1e-8) return false;

    _gazeDisplay = drawn + (target - drawn) * a;

    return true;
  }

  bool _easeHead(double a) {
    final target = _headTarget;

    if (target == null) return false;

    final drawn = _headDisplay;

    if (drawn == null) {
      _headDisplay = target;

      return true;
    }

    if (drawn.maxDelta(target) < 1e-4) return false;

    _headDisplay = HeadPose.lerp(drawn, target, a);

    return true;
  }

  // ---- Controls --------------------------------------------------------------

  void _showHead(bool isOn) {
    setState(() {
      _isHeadShown = isOn;

      if (isOn) {
        _headHealth.want(_now);
      } else {
        _headHealth.unwant();
        _head = null;
        _resetHeadFilters();
      }

      _refreshStates();
    });

    _subscription.want(_mask);
    _frame.value = _frameNow();
  }

  void _showGaze(bool isOn) {
    setState(() {
      _isGazeShown = isOn;

      if (isOn) {
        _gazeHealth.want(_now);
      } else {
        _gazeHealth.unwant();
        _gaze = null;
        _resetGazeFilters();
      }

      _refreshStates();
    });

    _subscription.want(_mask);
    _frame.value = _frameNow();
  }

  void _setSmooth(bool isOn) {
    setState(() {
      _isSmooth = isOn;
      _resetGazeFilters();
      _resetHeadFilters();
    });
  }

  void _setCalibrated(bool isOn) {
    setState(() {
      _isCalibrated = isOn;
      _resetGazeFilters();
    });

    _frame.value = _frameNow();
  }

  void _setHeadStyle(HeadStyle style) => setState(() => _headStyle = style);

  void _recentreHead() {
    setState(() {
      _headCalibrator.recenter();
      _resetHeadFilters();
    });
  }

  void _retrainGaze() {
    setState(() {
      _gazeCalibrator.reset();
      _resetGazeFilters();
    });

    _frame.value = _frameNow();
  }

  void _resetGazeFilters() {
    _filterGazeX.reset();
    _filterGazeY.reset();
    _gazeTarget = null;
    _gazeDisplay = null;
  }

  void _resetHeadFilters() {
    _filterTx.reset();
    _filterTy.reset();
    _filterPitch.reset();
    _filterYaw.reset();
    _filterRoll.reset();
    _headTarget = null;
    _headDisplay = null;
  }

  // ---- Status ----------------------------------------------------------------

  /// A stream that is subscribed but not arriving. Pause, power save and
  /// calibration are device-wide, so another client can do this to us without
  /// our subscription changing.
  bool get _isStuck => _headState.isStuck || _gazeState.isStuck;

  /// What the gaze readout should say about the auto-calibration.
  GazeCalibration get _calibration {
    if (!_isCalibrated) return .off;

    return _gazeCalibrator.isReady ? .ready : .training;
  }

  /// The status bar's verdict, derived once rather than twice in two shapes.
  ({String label, Color color}) get _connection {
    if (_mask.isIdle) return (label: 'IDLE', color: Palette.inkDim);

    if (!_status.isConnected) {
      return (
        label: _status.state.toUpperCase(),
        color: switch (_status.state) {
          'refused' || 'error' || 'closed' => Palette.bad,
          _ => Palette.warn,
        },
      );
    }

    return _isStuck
        ? (label: 'NO DATA', color: Palette.warn)
        : (label: 'SUBSCRIBED', color: Palette.ok);
  }

  @override
  Widget build(BuildContext context) {
    final connection = _connection;

    return ColoredBox(
      color: Palette.background,
      child: Column(
        crossAxisAlignment: .stretch,
        children: [
          _StatusBar(
            statusLabel: connection.label,
            statusColor: connection.color,
            isPresent: _isPresent,
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(Metrics.gutter),
              child: Column(
                crossAxisAlignment: .stretch,
                children: [
                  _ControlStrip(
                    isHeadShown: _isHeadShown,
                    isGazeShown: _isGazeShown,
                    isSmooth: _isSmooth,
                    isCalibrated: _isCalibrated,
                    headStyle: _headStyle,
                    onHeadShown: _showHead,
                    onGazeShown: _showGaze,
                    onSmooth: _setSmooth,
                    onCalibrated: _setCalibrated,
                    onHeadStyle: _setHeadStyle,
                    onRecentre: _recentreHead,
                    onRetrain: _retrainGaze,
                  ),
                  const SizedBox(height: Metrics.gutter),
                  Expanded(
                    child: ValueListenableBuilder<_Frame>(
                      valueListenable: _frame,
                      builder: (context, frame, _) => Stage(
                        head: frame.head,
                        gaze: frame.gaze,
                        headStyle: _headStyle,
                        isHeadShown: _isHeadShown,
                        isGazeShown: _isGazeShown,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  // Its own layer: the readout text changes ~33 times a second
                  // and would otherwise mark the whole page for repaint.
                  RepaintBoundary(
                    child: ValueListenableBuilder<_Frame>(
                      valueListenable: _frame,
                      builder: (context, frame, _) => _Readouts(
                        headText: frame.headText,
                        gazeText: frame.gazeText,
                        message: _status.message,
                        isHeadShown: _isHeadShown,
                        isGazeShown: _isGazeShown,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// What the ticker publishes each frame: the eased pose, the eased gaze point
/// and the two readout lines — the only things on screen that move at 60 Hz.
class _Frame {
  const _Frame({
    required this.head,
    required this.gaze,
    required this.headText,
    required this.gazeText,
  });

  /// In the screen's sense of the angles; null while nothing has arrived.
  final HeadPose? head;

  /// Normalized 0..1; null while nothing has arrived.
  final Offset? gaze;

  final String headText;
  final String gazeText;
}

/// The product name, the connection state and whether anyone is there.
class _StatusBar extends StatelessWidget {
  const _StatusBar({
    required this.statusLabel,
    required this.statusColor,
    required this.isPresent,
  });

  final String statusLabel;
  final Color statusColor;

  /// Null until the daemon has reported presence once.
  final bool? isPresent;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: Palette.panel,
        border: Border(
          bottom: BorderSide(color: Palette.stroke, width: Metrics.hair),
        ),
      ),
      child: SizedBox(
        height: Metrics.bar,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Metrics.gutter),
          child: Row(
            children: [
              const Text('TOBII HUB', style: AppText.title),
              const Spacer(),
              StatusDot(color: statusColor),
              const SizedBox(width: 8),
              Text(statusLabel, style: AppText.label),
              const SizedBox(width: 20),
              StatusDot(color: isPresent == true ? Palette.ok : Palette.inkDim),
              const SizedBox(width: 8),
              Text(switch (isPresent) {
                true => 'PRESENT',
                false => 'AWAY',
                null => 'PRESENCE —',
              }, style: AppText.label),
            ],
          ),
        ),
      ),
    );
  }
}

/// Everything the user can change. A [Wrap] rather than a [Row], so a narrowed
/// window reflows the controls instead of overflowing them.
class _ControlStrip extends StatelessWidget {
  const _ControlStrip({
    required this.isHeadShown,
    required this.isGazeShown,
    required this.isSmooth,
    required this.isCalibrated,
    required this.headStyle,
    required this.onHeadShown,
    required this.onGazeShown,
    required this.onSmooth,
    required this.onCalibrated,
    required this.onHeadStyle,
    required this.onRecentre,
    required this.onRetrain,
  });

  final bool isHeadShown;
  final bool isGazeShown;
  final bool isSmooth;
  final bool isCalibrated;
  final HeadStyle headStyle;
  final ValueChanged<bool> onHeadShown;
  final ValueChanged<bool> onGazeShown;
  final ValueChanged<bool> onSmooth;
  final ValueChanged<bool> onCalibrated;
  final ValueChanged<HeadStyle> onHeadStyle;
  final VoidCallback onRecentre;
  final VoidCallback onRetrain;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: .center,
      children: [
        ToggleChip(
          label: 'HEAD',
          glyph: .head,
          isOn: isHeadShown,
          accent: Palette.head,
          onChanged: onHeadShown,
        ),
        GlyphButton(
          glyph: .recenter,
          label: 'recentre the head on its current pose',
          caption: 'RECENTRE',
          isEnabled: isHeadShown,
          onPressed: onRecentre,
        ),
        SegmentSelector<HeadStyle>(
          segments: const [
            Segment(value: .points, label: 'POINTS', glyph: .points),
            Segment(value: .wireframe, label: 'WIREFRAME', glyph: .wireframe),
          ],
          value: headStyle,
          isEnabled: isHeadShown,
          onChanged: onHeadStyle,
        ),
        ToggleChip(
          label: 'GAZE',
          glyph: .gaze,
          isOn: isGazeShown,
          accent: Palette.gaze,
          onChanged: onGazeShown,
        ),
        GlyphButton(
          glyph: .retrain,
          label: 'retrain the gaze calibration envelope',
          caption: 'RETRAIN',
          isEnabled: isGazeShown && isCalibrated,
          onPressed: onRetrain,
        ),
        ToggleChip(
          label: 'CALIBRATE',
          glyph: .gaze,
          isOn: isCalibrated,
          accent: Palette.ink,
          onChanged: onCalibrated,
        ),
        ToggleChip(
          label: 'SMOOTH',
          glyph: .points,
          isOn: isSmooth,
          accent: Palette.ink,
          onChanged: onSmooth,
        ),
      ],
    );
  }
}

/// One line per layer, both visible at once, each dimmed while its layer is
/// off — plus whatever the daemon last had to say, when it said anything.
class _Readouts extends StatelessWidget {
  const _Readouts({
    required this.headText,
    required this.gazeText,
    required this.message,
    required this.isHeadShown,
    required this.isGazeShown,
  });

  final String headText;
  final String gazeText;
  final String message;
  final bool isHeadShown;
  final bool isGazeShown;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: panelDecoration(),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Column(
          crossAxisAlignment: .stretch,
          children: [
            _ReadoutLine(
              label: 'HEAD',
              text: headText,
              accent: Palette.head,
              isDimmed: !isHeadShown,
            ),
            const SizedBox(height: 6),
            _ReadoutLine(
              label: 'GAZE',
              text: gazeText,
              accent: Palette.gaze,
              isDimmed: !isGazeShown,
            ),
            if (message.isNotEmpty) ...[
              const SizedBox(height: 6),
              _ReadoutLine(
                label: 'DAEMON',
                text: message,
                accent: Palette.warn,
                isDimmed: false,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ReadoutLine extends StatelessWidget {
  const _ReadoutLine({
    required this.label,
    required this.text,
    required this.accent,
    required this.isDimmed,
  });

  final String label;
  final String text;
  final Color accent;
  final bool isDimmed;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: .baseline,
      textBaseline: .alphabetic,
      children: [
        SizedBox(
          width: 64,
          child: Text(
            label,
            style: AppText.label.copyWith(
              color: isDimmed ? Palette.inkDim.withValues(alpha: 0.5) : accent,
            ),
          ),
        ),
        Expanded(
          child: Text(
            text,
            style: AppText.readout.copyWith(
              color: isDimmed ? Palette.inkDim : Palette.ink,
            ),
            overflow: .ellipsis,
          ),
        ),
      ],
    );
  }
}
