class CampusArRouteVisibilityGate {
  CampusArRouteVisibilityGate({
    this.enterDistanceMeters = 8.0,
    this.exitDistanceMeters = 12.0,
    this.enterSamples = 2,
    this.exitSamples = 2,
  }) : assert(enterDistanceMeters > 0),
       assert(exitDistanceMeters >= enterDistanceMeters),
       assert(enterSamples > 0),
       assert(exitSamples > 0);

  final double enterDistanceMeters;
  final double exitDistanceMeters;
  final int enterSamples;
  final int exitSamples;

  bool _visible = false;
  int _goodSamples = 0;
  int _badSamples = 0;

  bool get visible => _visible;

  void reset() {
    _visible = false;
    _goodSamples = 0;
    _badSamples = 0;
  }

  bool addSample({required double? distanceFromRouteMeters}) {
    final distance = distanceFromRouteMeters;
    final validDistance =
        distance != null && distance.isFinite && distance >= 0;

    if (!_visible) {
      final good = validDistance && distance <= enterDistanceMeters;

      if (good) {
        _goodSamples += 1;
        _badSamples = 0;

        if (_goodSamples >= enterSamples) {
          _visible = true;
          _goodSamples = 0;
        }
      } else {
        _goodSamples = 0;
      }

      return _visible;
    }

    final bad = !validDistance || distance >= exitDistanceMeters;

    if (bad) {
      _badSamples += 1;
      _goodSamples = 0;

      if (_badSamples >= exitSamples) {
        _visible = false;
        _badSamples = 0;
      }
    } else {
      // Between enter and exit thresholds we intentionally keep the current
      // state. This hysteresis prevents AR target flapping near the corridor edge.
      _badSamples = 0;
    }

    return _visible;
  }
}
