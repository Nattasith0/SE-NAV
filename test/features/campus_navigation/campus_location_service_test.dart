import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_location_service.dart';

class FakeLocationPlatform extends GeolocatorPlatform {
  bool enabled = true;
  LocationPermission permission = LocationPermission.whileInUse;
  LocationPermission requestedPermission = LocationPermission.denied;
  int requests = 0;
  int fixes = 0;
  Object? error;
  LocationSettings? settings;
  final position = Position(
    latitude: 15.8,
    longitude: 100.9,
    timestamp: DateTime(2026),
    accuracy: 12,
    altitude: 0,
    altitudeAccuracy: 0,
    heading: 0,
    headingAccuracy: 0,
    speed: 0,
    speedAccuracy: 0,
  );

  @override
  Future<bool> isLocationServiceEnabled() async => enabled;
  @override
  Future<LocationPermission> checkPermission() async => permission;
  @override
  Future<LocationPermission> requestPermission() async {
    requests++;
    return requestedPermission;
  }

  @override
  Future<Position> getCurrentPosition({
    LocationSettings? locationSettings,
  }) async {
    fixes++;
    settings = locationSettings;
    if (error case final failure?) throw failure;
    return position;
  }
}

void main() {
  final original = GeolocatorPlatform.instance;
  late FakeLocationPlatform platform;
  final service = CampusLocationService();
  setUp(() {
    platform = FakeLocationPlatform();
    GeolocatorPlatform.instance = platform;
  });
  tearDown(() => GeolocatorPlatform.instance = original);

  test('disabled services do not prompt or acquire a position', () async {
    platform.enabled = false;
    expect(
      (await service.getCurrentLocation()).status,
      CampusLocationStatus.servicesDisabled,
    );
    expect(platform.requests, 0);
    expect(platform.fixes, 0);
  });
  test(
    'requests denied permission once then obtains the real position',
    () async {
      platform.permission = LocationPermission.denied;
      platform.requestedPermission = LocationPermission.whileInUse;
      final result = await service.getCurrentLocation();
      expect(result.status, CampusLocationStatus.connected);
      expect(result.position, same(platform.position));
      expect(platform.requests, 1);
      expect(platform.fixes, 1);
      expect(platform.settings?.accuracy, LocationAccuracy.high);
      expect(platform.settings?.timeLimit, const Duration(seconds: 20));
    },
  );
  test('denied after request does not acquire a position', () async {
    platform.permission = LocationPermission.denied;
    expect(
      (await service.getCurrentLocation()).status,
      CampusLocationStatus.denied,
    );
    expect(platform.requests, 1);
    expect(platform.fixes, 0);
  });
  test('denied forever never prompts even on retry', () async {
    platform.permission = LocationPermission.deniedForever;
    await service.getCurrentLocation();
    expect(
      (await service.getCurrentLocation()).status,
      CampusLocationStatus.denied,
    );
    expect(platform.requests, 0);
    expect(platform.fixes, 0);
  });
  test('granted permission skips the prompt', () async {
    expect(
      (await service.getCurrentLocation()).status,
      CampusLocationStatus.connected,
    );
    expect(platform.requests, 0);
    expect(platform.fixes, 1);
  });
  test('timeout and platform failures return an unavailable state', () async {
    for (final error in [TimeoutException('test'), StateError('test')]) {
      platform.error = error;
      final result = await service.getCurrentLocation();
      expect(result.status, CampusLocationStatus.unavailable);
      expect(result.position, isNull);
    }
  });
}
