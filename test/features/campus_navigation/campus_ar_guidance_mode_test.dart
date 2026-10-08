import 'package:flutter_test/flutter_test.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_ar_guidance_mode.dart';

void main() {
  const resolver = CampusArGuidanceModeResolver();

  test(
    'uses world arrow only when Earth, accuracy, anchor and stability are good',
    () {
      final decision = resolver.resolve(
        nativeArCoreActive: true,
        liveStateAvailable: true,
        earthTracking: true,
        worldAnchorTracking: true,
        worldArrowStable: true,
        withinOutdoorRouteCorridor: true,
        outdoorConfirmed: true,
        arCoreError: false,
        horizontalAccuracyMeters: 3.0,
      );

      expect(decision.mode, CampusArGuidanceMode.worldArrow);
      expect(decision.reason, CampusArFallbackReason.none);
    },
  );

  test('falls back to 2D while Earth tracking is lost', () {
    final decision = resolver.resolve(
      nativeArCoreActive: true,
      liveStateAvailable: true,
      earthTracking: false,
      worldAnchorTracking: false,
      worldArrowStable: false,
      withinOutdoorRouteCorridor: true,
      outdoorConfirmed: true,
      arCoreError: false,
      horizontalAccuracyMeters: 3.0,
    );

    expect(decision.mode, CampusArGuidanceMode.fallback2d);
    expect(decision.reason, CampusArFallbackReason.waitingForEarth);
  });

  test('falls back to 2D when horizontal accuracy is weak', () {
    final decision = resolver.resolve(
      nativeArCoreActive: true,
      liveStateAvailable: true,
      earthTracking: true,
      worldAnchorTracking: true,
      worldArrowStable: true,
      withinOutdoorRouteCorridor: true,
      outdoorConfirmed: true,
      arCoreError: false,
      horizontalAccuracyMeters: 12.0,
    );

    expect(decision.mode, CampusArGuidanceMode.fallback2d);
    expect(decision.reason, CampusArFallbackReason.weakAccuracy);
  });

  test('falls back to 2D while waiting for world anchor stability', () {
    final decision = resolver.resolve(
      nativeArCoreActive: true,
      liveStateAvailable: true,
      earthTracking: true,
      worldAnchorTracking: true,
      worldArrowStable: false,
      withinOutdoorRouteCorridor: true,
      outdoorConfirmed: true,
      arCoreError: false,
      horizontalAccuracyMeters: 3.0,
    );

    expect(decision.mode, CampusArGuidanceMode.fallback2d);
    expect(decision.reason, CampusArFallbackReason.waitingForAnchor);
  });

  test('ARCore error forces 2D fallback', () {
    final decision = resolver.resolve(
      nativeArCoreActive: true,
      liveStateAvailable: true,
      earthTracking: true,
      worldAnchorTracking: true,
      worldArrowStable: true,
      withinOutdoorRouteCorridor: true,
      outdoorConfirmed: true,
      arCoreError: true,
      horizontalAccuracyMeters: 3.0,
    );

    expect(decision.mode, CampusArGuidanceMode.fallback2d);
    expect(decision.reason, CampusArFallbackReason.arCoreError);
  });

  test('falls back to 2D outside the outdoor route corridor', () {
    final decision = resolver.resolve(
      nativeArCoreActive: true,
      liveStateAvailable: true,
      earthTracking: true,
      worldAnchorTracking: true,
      worldArrowStable: true,
      withinOutdoorRouteCorridor: false,
      outdoorConfirmed: true,
      arCoreError: false,
      horizontalAccuracyMeters: 2.0,
    );

    expect(decision.mode, CampusArGuidanceMode.fallback2d);
    expect(decision.reason, CampusArFallbackReason.offOutdoorRoute);
  });

  test('indoor or uncertain environment forces 2D fallback', () {
    final decision = resolver.resolve(
      nativeArCoreActive: true,
      liveStateAvailable: true,
      earthTracking: true,
      worldAnchorTracking: true,
      worldArrowStable: true,
      withinOutdoorRouteCorridor: true,
      outdoorConfirmed: false,
      arCoreError: false,
      horizontalAccuracyMeters: 2.0,
    );

    expect(decision.mode, CampusArGuidanceMode.fallback2d);
    expect(decision.reason, CampusArFallbackReason.indoorOrUncertain);
  });
}
