/// How a subscribed stream is actually doing.
///
/// "Subscribed" is not "flowing". The daemon acks every subscription, and then
/// several ordinary things leave the demo with no samples and nothing to say:
///
///   * the head pose is computed from the device's IR image, which arms after
///     gaze does and needs a face clear of the image edges, so the first
///     samples are invalid by design — that is *waiting*, not *lost*;
///   * if the daemon's pose models are missing, its worker disables itself and
///     no head sample ever arrives, with the subscription still acked — that
///     is *silent*, and `libtobii` gives up on it after twenty seconds;
///   * pause, power save and calibration are device-wide and single-owner, so
///     another client can stop our samples without our subscription changing —
///     that is *stale*.
///
/// Times come from the page's ticker, so this needs no clock of its own and is
/// testable with plain [Duration]s.
library;

/// What to say about a stream right now.
enum StreamState {
  /// The layer is switched off.
  off,

  /// Subscribed, and the first valid sample has not arrived yet.
  waiting,

  /// Subscribed long enough that no sample at all is a fault, not a wait.
  silent,

  /// Samples are arriving but carry no measurement.
  lost,

  /// Samples have stopped without the subscription changing.
  stale,

  /// Fresh and valid.
  live,
}

extension StreamStateFault on StreamState {
  /// Subscribed and acked, but nothing is arriving — the daemon has stopped
  /// talking rather than the tracker having lost the user.
  bool get isStuck => this == .stale || this == .silent;
}

/// Tracks one stream's liveness from the samples the page receives.
class StreamHealth {
  StreamHealth({
    this.stale = const Duration(seconds: 1),
    this.silence = const Duration(seconds: 20),
  });

  /// How long without a sample counts as [StreamState.stale]. Both streams run
  /// at about 33 Hz, so a second is thirty missed frames.
  final Duration stale;

  /// How long a subscription with no sample at all counts as
  /// [StreamState.silent] — the same patience `libtobii` has.
  final Duration silence;

  Duration? _wantedAt;
  Duration? _lastSampleAt;
  bool _isLastValid = false;
  bool _hasBeenValid = false;

  /// The layer was switched on at [now].
  void want(Duration now) {
    _wantedAt = now;
    _lastSampleAt = null;
    _isLastValid = false;
    _hasBeenValid = false;
  }

  /// The layer was switched off. Only the arming time goes: [stateAt] answers
  /// [StreamState.off] without reading anything else, and [want] clears the
  /// rest on the way back in.
  void unwant() => _wantedAt = null;

  /// A sample arrived at [now], valid or not.
  void sample(Duration now, {required bool isValid}) {
    _lastSampleAt = now;
    _isLastValid = isValid;
    _hasBeenValid |= isValid;
  }

  StreamState stateAt(Duration now) {
    final wantedAt = _wantedAt;

    if (wantedAt == null) return .off;

    final lastSampleAt = _lastSampleAt;

    if (lastSampleAt == null) {
      return now - wantedAt >= silence ? .silent : .waiting;
    }

    if (now - lastSampleAt >= stale) return .stale;

    if (!_isLastValid) return _hasBeenValid ? .lost : .waiting;

    return .live;
  }
}
