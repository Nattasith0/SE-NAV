import 'package:flutter_test/flutter_test.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_ar_route_visibility_gate.dart';

void main() {
  test('requires consecutive near-route samples before showing AR route', () {
    final gate = CampusArRouteVisibilityGate(
      enterDistanceMeters: 8,
      exitDistanceMeters: 12,
      enterSamples: 2,
      exitSamples: 2,
    );

    expect(gate.addSample(distanceFromRouteMeters: 6.0), isFalse);
    expect(gate.addSample(distanceFromRouteMeters: 6.5), isTrue);
  });

  test('corridor hysteresis keeps visible state between 8m and 12m', () {
    final gate = CampusArRouteVisibilityGate(enterSamples: 1, exitSamples: 2);

    expect(gate.addSample(distanceFromRouteMeters: 4.0), isTrue);

    expect(gate.addSample(distanceFromRouteMeters: 9.5), isTrue);
    expect(gate.addSample(distanceFromRouteMeters: 11.9), isTrue);
  });

  test('one far sample does not immediately hide a stable AR route', () {
    final gate = CampusArRouteVisibilityGate(enterSamples: 1, exitSamples: 2);

    gate.addSample(distanceFromRouteMeters: 4.0);

    expect(gate.addSample(distanceFromRouteMeters: 13.0), isTrue);
  });

  test('consecutive far samples hide AR route', () {
    final gate = CampusArRouteVisibilityGate(enterSamples: 1, exitSamples: 2);

    gate.addSample(distanceFromRouteMeters: 4.0);

    expect(gate.addSample(distanceFromRouteMeters: 13.0), isTrue);
    expect(gate.addSample(distanceFromRouteMeters: 13.5), isFalse);
  });

  test('missing route samples eventually hide AR route', () {
    final gate = CampusArRouteVisibilityGate(enterSamples: 1, exitSamples: 2);

    gate.addSample(distanceFromRouteMeters: 4.0);

    expect(gate.addSample(distanceFromRouteMeters: null), isTrue);
    expect(gate.addSample(distanceFromRouteMeters: null), isFalse);
  });

  test('reset returns the gate to hidden state', () {
    final gate = CampusArRouteVisibilityGate(enterSamples: 1);

    expect(gate.addSample(distanceFromRouteMeters: 2.0), isTrue);

    gate.reset();

    expect(gate.visible, isFalse);
  });
}
