import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_location_service.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_route.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_navigation_session_controller.dart';

void main() {
  group('CampusNavigationSessionController', () {
    late _FakeCampusLocationService locationService;
    late CampusNavigationSessionController controller;

    const routePoints = <LatLng>[
      LatLng(18.000000, 99.000000),
      LatLng(18.000000, 99.001000),
      LatLng(18.000000, 99.002000),
    ];

    final route = CampusRoute.fromMap({
      'distanceMeters': 220,
      'duration': '220s',
      'encodedPolyline': 'unused-in-session-controller',
    });

    const destination = LatLng(18.000000, 99.002000);

    setUp(() {
      locationService = _FakeCampusLocationService();
      controller = CampusNavigationSessionController(locationService);
    });

    tearDown(() async {
      controller.dispose();
      await locationService.dispose();
    });

    test('location stream is not listened before navigation starts', () {
      expect(locationService.listenCount, 0);
      expect(controller.status, CampusNavigationSessionStatus.idle);
    });

    test('start begins navigation and subscribes once', () async {
      await controller.start(
        route: route,
        points: routePoints,
        destination: destination,
      );

      expect(controller.status, CampusNavigationSessionStatus.navigating);
      expect(locationService.listenCount, 1);
      expect(controller.remainingDistanceMeters, 220);
      expect(controller.remainingDurationSeconds, 220);
    });

    test('progress reduces remaining distance and time', () async {
      await controller.start(
        route: route,
        points: routePoints,
        destination: destination,
      );

      locationService.addConnected(latitude: 18.000000, longitude: 99.001000);

      await _flush();

      expect(controller.progressMeters, greaterThan(0));
      expect(controller.remainingDistanceMeters, lessThan(220));
      expect(controller.remainingDistanceMeters, greaterThan(0));
      expect(controller.remainingDurationSeconds, lessThan(220));

      expect(controller.traveledPoints.length, greaterThanOrEqualTo(2));
      expect(controller.remainingPoints.length, greaterThanOrEqualTo(2));
    });

    test('small backward GPS movement does not regress progress', () async {
      await controller.start(
        route: route,
        points: routePoints,
        destination: destination,
      );

      locationService.addConnected(latitude: 18.000000, longitude: 99.001200);

      await _flush();

      final progressAfterForwardFix = controller.progressMeters;

      locationService.addConnected(latitude: 18.000000, longitude: 99.001170);

      await _flush();

      expect(
        controller.progressMeters,
        greaterThanOrEqualTo(progressAfterForwardFix),
      );
    });

    test('GPS updates do not call any route service', () async {
      await controller.start(
        route: route,
        points: routePoints,
        destination: destination,
      );

      locationService.addConnected(latitude: 18.000000, longitude: 99.000500);
      locationService.addConnected(latitude: 18.000000, longitude: 99.001000);

      await _flush();

      // This controller has no CampusRouteService dependency at all.
      // Live GPS updates therefore cannot request a new Google route.
      expect(locationService.listenCount, 1);
      expect(controller.status, CampusNavigationSessionStatus.navigating);
    });

    test('end navigation cancels stream and resets session', () async {
      await controller.start(
        route: route,
        points: routePoints,
        destination: destination,
      );

      expect(locationService.hasListener, isTrue);

      await controller.end();

      expect(controller.status, CampusNavigationSessionStatus.idle);
      expect(locationService.hasListener, isFalse);
      expect(controller.routePoints, isEmpty);
      expect(controller.remainingPoints, isEmpty);
    });

    test(
      'arrives at walkable endpoint even when place pin is inside building',
      () async {
        await controller.start(
          route: route,
          points: routePoints,
          destination: const LatLng(18.001, 99.002),
        );
        locationService.addConnected(latitude: 18, longitude: 99.00196);
        await _flush();
        expect(controller.status, CampusNavigationSessionStatus.navigating);
        locationService.addConnected(latitude: 18, longitude: 99.00197);
        await _flush();
        expect(controller.status, CampusNavigationSessionStatus.arrived);
        expect(controller.remainingDistanceMeters, 0);
      },
    );

    test(
      'close fixes must be consecutive; zero progress estimate alone cannot arrive',
      () async {
        await controller.start(
          route: route,
          points: routePoints,
          destination: destination,
        );
        locationService.addConnected(latitude: 18, longitude: 99.00196);
        await _flush();
        locationService.addConnected(latitude: 18.001, longitude: 99.002);
        await _flush();
        expect(controller.remainingDistanceMeters, 0);
        expect(controller.status, CampusNavigationSessionStatus.navigating);
        locationService.addConnected(latitude: 18, longitude: 99.00196);
        await _flush();
        expect(controller.status, CampusNavigationSessionStatus.navigating);
        locationService.addConnected(latitude: 18, longitude: 99.00197);
        await _flush();
        expect(controller.status, CampusNavigationSessionStatus.arrived);
      },
    );

    test('near endpoint on an earlier route leg does not arrive', () async {
      const loop = [
        LatLng(18, 99),
        LatLng(18, 99.002),
        LatLng(18.001, 99.002),
        LatLng(18.001, 99),
        LatLng(18.00005, 99),
      ];
      await controller.start(
        route: route,
        points: loop,
        destination: loop.last,
      );
      for (var i = 0; i < 2; i++) {
        locationService.addConnected(latitude: 18, longitude: 99);
        await _flush();
      }
      expect(controller.status, CampusNavigationSessionStatus.navigating);
    });

    test('arrival requires two close fixes and then stops stream', () async {
      await controller.start(
        route: route,
        points: routePoints,
        destination: destination,
      );

      locationService.addConnected(latitude: 18.000000, longitude: 99.001950);

      await _flush();

      expect(controller.status, CampusNavigationSessionStatus.navigating);

      locationService.addConnected(latitude: 18.000000, longitude: 99.001960);

      await _flush();

      expect(controller.status, CampusNavigationSessionStatus.arrived);
      expect(controller.remainingDistanceMeters, 0);
      expect(controller.remainingDurationSeconds, 0);

      await _flush();

      expect(locationService.hasListener, isFalse);
    });

    test('invalid route geometry cannot start navigation', () async {
      await controller.start(
        route: route,
        points: const [LatLng(18, 99)],
        destination: destination,
      );

      expect(controller.status, CampusNavigationSessionStatus.error);
      expect(locationService.listenCount, 0);
    });

    test('location failure ends active navigation with error', () async {
      await controller.start(
        route: route,
        points: routePoints,
        destination: destination,
      );

      locationService.add(
        const CampusLocationResult(CampusLocationStatus.servicesDisabled),
      );

      await _flush();

      expect(controller.status, CampusNavigationSessionStatus.error);
      expect(controller.locationError, CampusLocationStatus.servicesDisabled);

      await _flush();

      expect(locationService.hasListener, isFalse);
    });
    test('single GPS spike does not mark session off-route', () async {
      await controller.start(
        route: route,
        points: routePoints,
        destination: destination,
      );

      // ~55 m north of the route, but only one fix.
      locationService.addConnected(latitude: 18.000500, longitude: 99.001000);

      await _flush();

      expect(controller.distanceFromRouteMeters, greaterThan(30));
      expect(controller.isOffRoute, isFalse);
    });

    test('three consecutive distant fixes mark session off-route', () async {
      await controller.start(
        route: route,
        points: routePoints,
        destination: destination,
      );

      for (var i = 0; i < 3; i++) {
        locationService.addConnected(latitude: 18.000500, longitude: 99.001000);
        await _flush();
      }

      expect(controller.distanceFromRouteMeters, greaterThan(30));
      expect(controller.isOffRoute, isTrue);
    });

    test('two close fixes recover an off-route session', () async {
      await controller.start(
        route: route,
        points: routePoints,
        destination: destination,
      );

      // Confirm off-route first.
      for (var i = 0; i < 3; i++) {
        locationService.addConnected(latitude: 18.000500, longitude: 99.001000);
        await _flush();
      }

      expect(controller.isOffRoute, isTrue);

      // One close fix is intentionally not enough.
      locationService.addConnected(latitude: 18.000050, longitude: 99.001000);
      await _flush();

      expect(controller.distanceFromRouteMeters, lessThan(20));
      expect(controller.isOffRoute, isTrue);

      // Second close fix confirms recovery.
      locationService.addConnected(latitude: 18.000050, longitude: 99.001000);
      await _flush();

      expect(controller.isOffRoute, isFalse);
    });

    test(
      'replaceRoute keeps navigation active and resets off-route state',
      () async {
        await controller.start(
          route: route,
          points: routePoints,
          destination: destination,
        );

        for (var i = 0; i < 3; i++) {
          locationService.addConnected(
            latitude: 18.000500,
            longitude: 99.001000,
          );
          await _flush();
        }

        expect(controller.isOffRoute, isTrue);
        expect(locationService.listenCount, 1);

        final newRoute = CampusRoute.fromMap({
          'distanceMeters': 180,
          'duration': '180s',
          'encodedPolyline': 'unused-new-route',
        });

        const newPoints = <LatLng>[
          LatLng(18.000500, 99.001000),
          LatLng(18.000250, 99.001500),
          LatLng(18.000000, 99.002000),
        ];

        controller.replaceRoute(
          route: newRoute,
          points: newPoints,
          destination: destination,
        );

        expect(controller.status, CampusNavigationSessionStatus.navigating);
        expect(controller.isOffRoute, isFalse);
        expect(controller.progressMeters, 0);
        expect(controller.remainingDistanceMeters, 180);
        expect(controller.remainingDurationSeconds, 180);
        expect(controller.routePoints, newPoints);

        // Existing GPS subscription remains the same.
        expect(locationService.listenCount, 1);
      },
    );
  });
}

class _FakeCampusLocationService extends CampusLocationService {
  final StreamController<CampusLocationResult> _controller =
      StreamController<CampusLocationResult>.broadcast(sync: true);

  int listenCount = 0;

  bool get hasListener => _controller.hasListener;

  @override
  Stream<CampusLocationResult> watchNavigationLocation() {
    return Stream<CampusLocationResult>.multi((sink) {
      listenCount++;

      final subscription = _controller.stream.listen(
        sink.addSync,
        onError: sink.addErrorSync,
        onDone: sink.closeSync,
      );

      sink.onCancel = subscription.cancel;
    });
  }

  void add(CampusLocationResult result) {
    _controller.add(result);
  }

  void addConnected({required double latitude, required double longitude}) {
    add(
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
