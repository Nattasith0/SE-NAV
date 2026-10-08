class CampusArOutdoorConfidence {
  CampusArOutdoorConfidence({
    this.enterSamples = 4,
    this.exitSamples = 2,
    this.minimumVisibleSatellites = 8,
    this.minimumUsedSatellites = 5,
    this.minimumStrongUsedSatellites = 4,
    this.minimumAverageUsedCn0DbHz = 27.0,
    this.maximumHorizontalAccuracyMeters = 6.5,
  })  : assert(enterSamples > 0),
        assert(exitSamples > 0),
        assert(minimumVisibleSatellites >= 0),
        assert(minimumUsedSatellites >= 0),
        assert(minimumStrongUsedSatellites >= 0),
        assert(minimumAverageUsedCn0DbHz >= 0),
        assert(maximumHorizontalAccuracyMeters > 0);

  final int enterSamples;
  final int exitSamples;
  final int minimumVisibleSatellites;
  final int minimumUsedSatellites;
  final int minimumStrongUsedSatellites;
  final double minimumAverageUsedCn0DbHz;
  final double maximumHorizontalAccuracyMeters;

  bool _outdoorConfirmed = false;
  int _goodSamples = 0;
  int _badSamples = 0;

  bool get outdoorConfirmed => _outdoorConfirmed;

  void reset() {
    _outdoorConfirmed = false;
    _goodSamples = 0;
    _badSamples = 0;
  }

  bool addSample({
    required bool earthTracking,
    required bool withinOutdoorRouteCorridor,
    required bool gnssStatusAvailable,
    required int? satellitesVisible,
    required int? satellitesUsedInFix,
    required int? strongSatellitesUsedInFix,
    required double? averageUsedCn0DbHz,
    required double? horizontalAccuracyMeters,
  }) {
    final accuracy = horizontalAccuracyMeters;
    final averageCn0 = averageUsedCn0DbHz;

    final goodSample =
        earthTracking &&
        withinOutdoorRouteCorridor &&
        gnssStatusAvailable &&
        satellitesVisible != null &&
        satellitesVisible >= minimumVisibleSatellites &&
        satellitesUsedInFix != null &&
        satellitesUsedInFix >= minimumUsedSatellites &&
        strongSatellitesUsedInFix != null &&
        strongSatellitesUsedInFix >= minimumStrongUsedSatellites &&
        averageCn0 != null &&
        averageCn0.isFinite &&
        averageCn0 >= minimumAverageUsedCn0DbHz &&
        accuracy != null &&
        accuracy.isFinite &&
        accuracy >= 0 &&
        accuracy <= maximumHorizontalAccuracyMeters;

    if (goodSample) {
      _goodSamples += 1;
      _badSamples = 0;

      if (!_outdoorConfirmed && _goodSamples >= enterSamples) {
        _outdoorConfirmed = true;
      }
    } else {
      _badSamples += 1;
      _goodSamples = 0;

      if (_outdoorConfirmed && _badSamples >= exitSamples) {
        _outdoorConfirmed = false;
      }
    }

    return _outdoorConfirmed;
  }
}
