import 'package:flutter_test/flutter_test.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_ar_outdoor_confidence.dart';

void main() {
  test('requires consecutive strong outdoor samples before enabling 3D', () {
    final gate = CampusArOutdoorConfidence(enterSamples: 3, exitSamples: 2);

    bool sample() => gate.addSample(
      earthTracking: true,
      withinOutdoorRouteCorridor: true,
      gnssStatusAvailable: true,
      satellitesVisible: 12,
      satellitesUsedInFix: 8,
      strongSatellitesUsedInFix: 6,
      averageUsedCn0DbHz: 32,
      horizontalAccuracyMeters: 2.5,
    );

    expect(sample(), isFalse);
    expect(sample(), isFalse);
    expect(sample(), isTrue);
  });

  test('weak GNSS keeps indoor or uncertain state on 2D', () {
    final gate = CampusArOutdoorConfidence(enterSamples: 2);

    for (var i = 0; i < 6; i++) {
      final outdoor = gate.addSample(
        earthTracking: true,
        withinOutdoorRouteCorridor: true,
        gnssStatusAvailable: true,
        satellitesVisible: 6,
        satellitesUsedInFix: 3,
        strongSatellitesUsedInFix: 1,
        averageUsedCn0DbHz: 18,
        horizontalAccuracyMeters: 2.0,
      );
      expect(outdoor, isFalse);
    }
  });

  test('outdoor mode falls back after consecutive weak samples', () {
    final gate = CampusArOutdoorConfidence(enterSamples: 2, exitSamples: 2);

    for (var i = 0; i < 2; i++) {
      gate.addSample(
        earthTracking: true,
        withinOutdoorRouteCorridor: true,
        gnssStatusAvailable: true,
        satellitesVisible: 11,
        satellitesUsedInFix: 7,
        strongSatellitesUsedInFix: 5,
        averageUsedCn0DbHz: 31,
        horizontalAccuracyMeters: 3,
      );
    }

    expect(gate.outdoorConfirmed, isTrue);

    final firstWeak = gate.addSample(
      earthTracking: true,
      withinOutdoorRouteCorridor: true,
      gnssStatusAvailable: true,
      satellitesVisible: 5,
      satellitesUsedInFix: 2,
      strongSatellitesUsedInFix: 0,
      averageUsedCn0DbHz: 17,
      horizontalAccuracyMeters: 3,
    );
    expect(firstWeak, isTrue);

    final secondWeak = gate.addSample(
      earthTracking: true,
      withinOutdoorRouteCorridor: true,
      gnssStatusAvailable: true,
      satellitesVisible: 4,
      satellitesUsedInFix: 2,
      strongSatellitesUsedInFix: 0,
      averageUsedCn0DbHz: 16,
      horizontalAccuracyMeters: 3,
    );
    expect(secondWeak, isFalse);
  });

  test('being off the outdoor route never enables 3D', () {
    final gate = CampusArOutdoorConfidence(enterSamples: 1);

    final outdoor = gate.addSample(
      earthTracking: true,
      withinOutdoorRouteCorridor: false,
      gnssStatusAvailable: true,
      satellitesVisible: 14,
      satellitesUsedInFix: 10,
      strongSatellitesUsedInFix: 8,
      averageUsedCn0DbHz: 35,
      horizontalAccuracyMeters: 2,
    );

    expect(outdoor, isFalse);
  });
}
