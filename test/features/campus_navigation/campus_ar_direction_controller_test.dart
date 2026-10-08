import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_location_service.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_route.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_ar_direction_controller.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_navigation_session_controller.dart';

void main() {
  group('CampusArDirectionController', () {
    late _FakeCampusLocationService locationService;
    late CampusNavigationSessionController session;
    late StreamController<double?> headingController;
    late CampusArDirectionController direction;

    const routePoints = <LatLng>[
      LatLng(18.000000, 99.000000),
      LatLng(18.000000, 99.001000),
      LatLng(18.000000, 99.002000),
    ];

    final route = CampusRoute.fromMap({
      'distanceMeters': 220,
      'duration': '220s',
      'encodedPolyline': 'unused-in-ar-direction-test',
    });

    const destination = LatLng(18.000000, 99.002000);

    setUp(() async {
      locationService = _FakeCampusLocationService();
      session = CampusNavigationSessionController(locationService);
      headingController = StreamController<double?>.broadcast(sync: true);

      direction = CampusArDirectionController(
        session,
        headingStream: headingController.stream,
        lookAheadMeters: 12,
      );

      await session.start(
        route: route,
        points: routePoints,
        destination: destination,
      );
    });

    tearDown(() async {
      direction.dispose();
      session.dispose();
      await headingController.close();
      await locationService.dispose();
    });

    Future<void> sendCurrentPosition({
      double latitude = 18.000000,
      double longitude = 99.000000,
    }) async {
      locationService.addConnected(latitude: latitude, longitude: longitude);
      await _flush();
    }

    test(
      'has no guidance until both location and heading are available',
      () async {
        expect(direction.hasGuidance, isFalse);

        headingController.add(0);
        await _flush();

        expect(direction.hasGuidance, isFalse);

        await sendCurrentPosition();

        expect(direction.hasGuidance, isTrue);
      },
    );

    test('north-facing device points right for an eastbound route', () async {
      await sendCurrentPosition();

      headingController.add(0);
      await _flush();

      expect(direction.hasGuidance, isTrue);
      expect(direction.routeBearingDegrees, closeTo(90, 1));
      expect(direction.relativeTurnDegrees, closeTo(90, 1));
      expect(direction.arrowRotationRadians, closeTo(math.pi / 2, 0.03));
    });

    test('east-facing device points straight for an eastbound route', () async {
      await sendCurrentPosition();

      headingController.add(90);
      await _flush();

      expect(direction.hasGuidance, isTrue);
      expect(direction.routeBearingDegrees, closeTo(90, 1));
      expect(direction.relativeTurnDegrees, closeTo(0, 1));
      expect(direction.arrowRotationRadians, closeTo(0, 0.03));
    });

    test('look-ahead target stays ahead on the remaining route', () async {
      await sendCurrentPosition();

      headingController.add(90);
      await _flush();

      final target = direction.guidanceTarget;

      expect(target, isNotNull);
      expect(target!.latitude, closeTo(18.000000, 0.000001));
      expect(target.longitude, greaterThan(99.000000));
      expect(target.longitude, lessThan(99.001000));
    });

    test('heading wrap-around chooses the short signed turn', () async {
      const northRoutePoints = <LatLng>[
        LatLng(18.000000, 99.000000),
        LatLng(18.001000, 99.000000),
      ];

      final northRoute = CampusRoute.fromMap({
        'distanceMeters': 111,
        'duration': '111s',
        'encodedPolyline': 'unused-north-route',
      });

      await session.end();
      await session.start(
        route: northRoute,
        points: northRoutePoints,
        destination: northRoutePoints.last,
      );

      await sendCurrentPosition();

      headingController.add(350);
      await _flush();

      expect(direction.routeBearingDegrees, closeTo(0, 1));
      expect(direction.relativeTurnDegrees, closeTo(10, 1));
    });

    test('small heading noise inside deadband is ignored', () async {
      await sendCurrentPosition();

      headingController.add(90);
      await _flush();

      expect(direction.deviceHeadingDegrees, closeTo(90, 0.001));
      expect(direction.relativeTurnDegrees, closeTo(0, 1));

      // Default deadband is 1.5 degrees, so a +1 degree jitter is ignored.
      headingController.add(91);
      await _flush();

      expect(direction.deviceHeadingDegrees, closeTo(90, 0.001));
      expect(direction.relativeTurnDegrees, closeTo(0, 1));
    });

    test('heading smoothing moves partway toward a large turn', () async {
      await sendCurrentPosition();

      headingController.add(0);
      await _flush();

      expect(direction.deviceHeadingDegrees, closeTo(0, 0.001));

      // Default smoothing factor is 0.28:
      // 0 -> 90 degrees should move to about 25.2 degrees on this sample.
      headingController.add(90);
      await _flush();

      expect(direction.deviceHeadingDegrees, closeTo(25.2, 0.1));
      expect(direction.deviceHeadingDegrees, lessThan(90));
      expect(direction.deviceHeadingDegrees, greaterThan(0));
    });

    test(
      'smoothing crosses 359 to 1 degrees using the short circular path',
      () async {
        await sendCurrentPosition();

        headingController.add(359);
        await _flush();

        expect(direction.deviceHeadingDegrees, closeTo(359, 0.001));

        // Shortest delta is +2 degrees, not -358 degrees.
        // With the default 0.28 smoothing factor the next value is ~359.56.
        headingController.add(1);
        await _flush();

        expect(direction.deviceHeadingDegrees, closeTo(359.56, 0.1));
        expect(direction.deviceHeadingDegrees, greaterThan(359));
        expect(direction.deviceHeadingDegrees, lessThan(360));
      },
    );

    test('ending navigation clears guidance', () async {
      await sendCurrentPosition();

      headingController.add(90);
      await _flush();

      expect(direction.hasGuidance, isTrue);

      await session.end();
      await _flush();

      expect(direction.hasGuidance, isFalse);
      expect(direction.guidanceTarget, isNull);
      expect(direction.routeBearingDegrees, isNull);
      expect(direction.relativeTurnDegrees, isNull);
    });
  });
}

class _FakeCampusLocationService extends CampusLocationService {
  final StreamController<CampusLocationResult> _controller =
      StreamController<CampusLocationResult>.broadcast(sync: true);

  @override
  Stream<CampusLocationResult> watchNavigationLocation() {
    return _controller.stream;
  }

  void addConnected({required double latitude, required double longitude}) {
    _controller.add(
      CampusLocationResult(
        CampusLocationStatus.connected,
        position: Position(
          longitude: longitude,
          latitude: latitude,
          timestamp: DateTime(2026, 1, 1),
          accuracy: 3,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 0,
          headingAccuracy: 0,
          speed: 0,
          speedAccuracy: 0,
        ),
      ),
    );
  }

  Future<void> dispose() => _controller.close();
}

Future<void> _flush() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}
