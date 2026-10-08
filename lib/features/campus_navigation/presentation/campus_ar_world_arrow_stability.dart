class CampusArWorldArrowStability {
  CampusArWorldArrowStability({
    this.enterTrackingSamples = 3,
    this.exitLostSamples = 2,
    this.enterMaxHorizontalAccuracyMeters = 6.0,
    this.exitMaxHorizontalAccuracyMeters = 10.0,
  }) : assert(enterTrackingSamples > 0),
       assert(exitLostSamples > 0),
       assert(enterMaxHorizontalAccuracyMeters > 0),
       assert(
         exitMaxHorizontalAccuracyMeters >= enterMaxHorizontalAccuracyMeters,
       );

  final int enterTrackingSamples;
  final int exitLostSamples;
  final double enterMaxHorizontalAccuracyMeters;
  final double exitMaxHorizontalAccuracyMeters;

  int _trackingSamples = 0;
  int _lostSamples = 0;
  bool _useWorldArrow = false;

  bool get useWorldArrow => _useWorldArrow;

  bool addSample({
    required bool worldAnchorTracking,
    required double? horizontalAccuracyMeters,
    bool forceFallback = false,
  }) {
    if (forceFallback) {
      reset();
      return _useWorldArrow;
    }

    final accuracyAcceptable =
        horizontalAccuracyMeters != null &&
        horizontalAccuracyMeters.isFinite &&
        horizontalAccuracyMeters >= 0 &&
        horizontalAccuracyMeters <=
            (_useWorldArrow
                ? exitMaxHorizontalAccuracyMeters
                : enterMaxHorizontalAccuracyMeters);

    final trustedSample = worldAnchorTracking && accuracyAcceptable;

    if (trustedSample) {
      _trackingSamples += 1;
      _lostSamples = 0;

      if (!_useWorldArrow && _trackingSamples >= enterTrackingSamples) {
        _useWorldArrow = true;
      }
    } else {
      _lostSamples += 1;
      _trackingSamples = 0;

      if (_useWorldArrow && _lostSamples >= exitLostSamples) {
        _useWorldArrow = false;
      }
    }

    return _useWorldArrow;
  }

  void reset() {
    _trackingSamples = 0;
    _lostSamples = 0;
    _useWorldArrow = false;
  }
}
