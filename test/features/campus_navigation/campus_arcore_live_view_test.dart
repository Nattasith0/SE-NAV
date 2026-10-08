import 'package:flutter_test/flutter_test.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_arcore_live_view.dart';

void main() {
  test('parses live Earth tracking payload', () {
    final state = CampusArCoreLiveState.fromMap(<Object?, Object?>{
      'status': 'tracking',
      'earthTrackingState': 'tracking',
      'earthState': 'enabled',
      'cameraTrackingState': 'tracking',
      'latitude': 18.7883,
      'longitude': 98.9853,
      'altitude': 315.4,
      'horizontalAccuracy': 2.5,
      'verticalAccuracy': 3.8,
    });

    expect(state.isTracking, isTrue);
    expect(state.isError, isFalse);
    expect(state.earthState, 'enabled');
    expect(state.latitude, 18.7883);
    expect(state.longitude, 98.9853);
    expect(state.horizontalAccuracy, 2.5);
  });

  test('parses live ARCore error payload', () {
    final state = CampusArCoreLiveState.fromMap(<Object?, Object?>{
      'status': 'error',
      'errorCode': 'ARCORE_LIVE_RESUME_FAILED',
      'message': 'Camera is unavailable.',
    });

    expect(state.isTracking, isFalse);
    expect(state.isError, isTrue);
    expect(state.errorCode, 'ARCORE_LIVE_RESUME_FAILED');
    expect(state.message, 'Camera is unavailable.');
  });

  test('reports native world anchor tracking', () {
    final state = CampusArCoreLiveState.fromMap(<Object?, Object?>{
      'status': 'tracking',
      'earthTrackingState': 'tracking',
      'earthState': 'enabled',
      'cameraTrackingState': 'tracking',
      'worldAnchorTrackingState': 'tracking',
    });

    expect(state.isWorldAnchorTracking, isTrue);
    expect(state.worldAnchorTrackingState, 'tracking');
  });

  test('parses Terrain anchor diagnostics', () {
    final state = CampusArCoreLiveState.fromMap(<Object?, Object?>{
      'status': 'tracking',
      'earthTrackingState': 'tracking',
      'cameraTrackingState': 'tracking',
      'worldAnchorTrackingState': 'tracking',
      'worldAnchorType': 'terrain',
      'terrainAnchorState': 'success',
    });

    expect(state.worldAnchorType, 'terrain');
    expect(state.terrainAnchorState, 'success');
    expect(state.isWorldAnchorTracking, isTrue);
  });

  test('parses Depth API diagnostics', () {
    final state = CampusArCoreLiveState.fromMap(<Object?, Object?>{
      'status': 'tracking',
      'depthSupported': true,
      'depthEnabled': true,
      'depthAvailable': true,
      'depthWidth': 160,
      'depthHeight': 120,
      'depthLastSampleAgeMs': 0,
      'depthOcclusionActive': true,
    });

    expect(state.depthSupported, isTrue);
    expect(state.depthEnabled, isTrue);
    expect(state.depthAvailable, isTrue);
    expect(state.depthWidth, 160);
    expect(state.depthHeight, 120);
    expect(state.depthLastSampleAgeMs, 0);
    expect(state.depthOcclusionActive, isTrue);
  });
}
