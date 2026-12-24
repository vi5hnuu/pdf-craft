import 'dart:async';

/// Bounded backoff for ad loads that fail.
///
/// The managers used to try once and wait for the next trigger. For rewarded formats the next
/// trigger is showing an ad, which cannot happen without one, so a single failed load at
/// startup (no network, no fill) removed them for the whole session.
class AdRetry {
  AdRetry(this._load, {List<Duration>? delays})
      : _delays = delays ?? const [Duration(seconds: 10), Duration(seconds: 30), Duration(seconds: 90)];

  final void Function() _load;
  final List<Duration> _delays;
  int _attempt = 0;
  Timer? _timer;

  /// Call from onAdFailedToLoad. Gives up after the last delay until [reset].
  void scheduleRetry() {
    if (_timer?.isActive == true || _attempt >= _delays.length) return;
    _timer = Timer(_delays[_attempt++], _load);
  }

  /// Call from onAdLoaded, or when a user action explicitly asks for an ad again.
  void reset() {
    _timer?.cancel();
    _attempt = 0;
  }
}
