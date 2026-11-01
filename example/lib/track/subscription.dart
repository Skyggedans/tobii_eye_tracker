/// Owns what the demo asks the daemon for.
///
/// Flipping a layer on or off is not just a UI concern, because of how `tobiid`
/// and the plugin behave:
///
///   * An empty mask is the expensive case. A subscription of nothing — which
///     is also what `unsubscribe()` amounts to for the only client — makes the
///     daemon drop its engine, and the next subscription then pays a cold
///     device re-open of roughly twelve seconds. So this controller never asks
///     for nothing: with both layers off it asks for [StreamMask.floor], which
///     is presence alone. Presence is reported on change only, so no samples
///     flow, the engine stays warm, and the status bar's badge keeps working.
///     The plugin also rejects an empty mask outright (`invalid_args`).
///   * Every subscription change reconnects the plugin's socket and makes the
///     daemon re-raise its head flag, which resets its pose filter — a visible
///     jump each time. So changes are debounced, and a change that comes back
///     to what is already applied is dropped entirely.
library;

import 'dart:async';

/// Which of the demo's two layers want their stream.
///
/// Presence is not in here: it is always subscribed, both as the floor that
/// keeps the device warm and because the status bar shows it.
class StreamMask {
  const StreamMask({required this.isHeadWanted, required this.isGazeWanted});

  /// Neither layer: presence only.
  static const StreamMask floor = StreamMask(
    isHeadWanted: false,
    isGazeWanted: false,
  );

  final bool isHeadWanted;
  final bool isGazeWanted;

  /// Nothing is drawn and no sample flows.
  bool get isIdle => !isHeadWanted && !isGazeWanted;

  @override
  bool operator ==(Object other) =>
      other is StreamMask &&
      other.isHeadWanted == isHeadWanted &&
      other.isGazeWanted == isGazeWanted;

  @override
  int get hashCode => Object.hash(isHeadWanted, isGazeWanted);

  @override
  String toString() => isIdle
      ? 'StreamMask(presence only)'
      : 'StreamMask(${[if (isHeadWanted) 'head', if (isGazeWanted) 'gaze', 'presence'].join(' + ')})';
}

/// Debounces, de-duplicates and serialises subscription changes.
class SubscriptionController {
  SubscriptionController({
    required this._apply,
    this.debounce = const Duration(milliseconds: 250),
  });

  /// Sends one mask to the plugin. Called at most once at a time.
  final Future<void> Function(StreamMask mask) _apply;

  final Duration debounce;

  StreamMask _wanted = StreamMask.floor;
  StreamMask? _applied;
  Timer? _timer;
  bool _isApplying = false;
  bool _isDisposed = false;

  /// The mask the daemon was last told about, or null while nothing has been
  /// applied yet — including after a failed call, so that the next change
  /// retries rather than assuming it got through.
  StreamMask? get applied => _applied;

  /// Ask for [mask]. The call goes out once [debounce] has passed with no
  /// further change.
  void want(StreamMask mask) {
    if (_isDisposed) return;

    _wanted = mask;
    _timer?.cancel();
    _timer = Timer(debounce, _flush);
  }

  /// Drops anything pending. Does not unsubscribe: that is the page's job on
  /// the way out, where a cold re-open no longer matters.
  void dispose() {
    _isDisposed = true;
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _flush() async {
    _timer = null;

    // A call is already out; it picks up whatever is wanted when it lands.
    if (_isApplying || _isDisposed) return;

    final mask = _wanted;

    if (mask == _applied) return;

    _isApplying = true;

    try {
      await _apply(mask);
      _applied = mask;
    } catch (_) {
      // Leave `_applied` alone: the next change retries from a known-unknown
      // state rather than believing this mask is live.
    } finally {
      _isApplying = false;
    }

    // Only chase a want that changed while the call was out. Comparing with
    // `_applied` instead would spin on a call that keeps failing.
    if (!_isDisposed && _wanted != mask) await _flush();
  }
}
