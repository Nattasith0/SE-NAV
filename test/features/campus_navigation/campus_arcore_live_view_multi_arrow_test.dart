import 'package:flutter_test/flutter_test.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_arcore_live_view.dart';

void main() {
  test('multi-arrow guidance target serializes stable render fields', () {
    const target = CampusArCoreGuidanceTarget(
      stableId: 7,
      latitude: 18.871234,
      longitude: 99.137890,
      routeBearingDegrees: 92.5,
      scale: 0.82,
      opacity: 0.68,
    );

    expect(target.toChannelMap(order: 1), <String, Object>{
      'id': 7,
      'latitude': 18.871234,
      'longitude': 99.137890,
      'routeBearingDegrees': 92.5,
      'scale': 0.82,
      'opacity': 0.68,
      'order': 1,
    });
  });

  test('sameTarget compares geometry and visual identity', () {
    const first = CampusArCoreGuidanceTarget(
      stableId: 2,
      latitude: 18.87,
      longitude: 99.13,
      routeBearingDegrees: 10,
      scale: 1,
      opacity: 0.92,
    );

    const same = CampusArCoreGuidanceTarget(
      stableId: 2,
      latitude: 18.87,
      longitude: 99.13,
      routeBearingDegrees: 10,
      scale: 1,
      opacity: 0.92,
    );

    const changedPreview = CampusArCoreGuidanceTarget(
      stableId: 2,
      latitude: 18.87,
      longitude: 99.13,
      routeBearingDegrees: 10,
      scale: 0.82,
      opacity: 0.68,
    );

    expect(first.sameTarget(same), isTrue);
    expect(first.sameTarget(changedPreview), isFalse);
  });

  test('live state parses multi-anchor diagnostics', () {
    final state = CampusArCoreLiveState.fromMap(<Object?, Object?>{
      'status': 'tracking',
      'earthTrackingState': 'tracking',
      'guidanceTargetCount': 3,
      'worldAnchorTrackingCount': 2,
      'worldAnchorTrackingState': 'tracking',
    });

    expect(state.guidanceTargetCount, 3);
    expect(state.worldAnchorTrackingCount, 2);
    expect(state.isWorldAnchorTracking, isTrue);
  });
}
