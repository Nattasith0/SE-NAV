import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_location_service.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_route.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_navigation_session_controller.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_reroute_controller.dart';

void main() {
  group('CampusRerouteController', () {
    late _FakeCampusLocationService locationService;
    late CampusNavigationSessionController session;
    late DateTime now;

    const routePoints = <LatLng>[
      LatLng(18.000000, 99.000000),
      LatLng(18.000000, 99.001000),
      LatLng(18.000000, 99.002000),
    ];

    final route = CampusRoute.fromMap({
      'distanceMeters': 220,
      'duration': '220s',
      'encodedPolyline': 'unused-in-reroute-controller-test',
    });

    final reroutedRoute = CampusRoute.fromMap({
      'distanceMeters': 180,
      'duration': '180s',
      // Standard Google encoded polyline with three valid points.
      'encodedPolyline': '_p~iF~ps|U_ulLnnqC_mqNvxq`@',
    });

    const destination = LatLng(18.000000, 99.002000);

    setUp(() {
      locationService = _FakeCampusLocationService();
      session = CampusNavigationSessionController(locationService);
      now = DateTime(2026, 1, 1, 12);
    });

    tearDown(() async {
      session.dispose();
      await locationService.dispose();
    });

    Future<void> startNavigation() async {
      await session.start(
        route: route,
        points: routePoints,
        destination: destination,
      );
    }

    Future<void> confirmOffRoute() async {
      for (var i = 0; i < 3; i++) {
        locationService.addConnected(latitude: 18.000500, longitude: 99.001000);
        await _flush();
      }
    }

    test(
      'DRIVE reroute preserves session mode and live GPS subscription',
      () async {
        final driveRoute = CampusRoute.fromMap({
          'distanceMeters': 220,
          'duration': '220s',
          'encodedPolyline': 'unused',
        }, mode: NavigationTravelMode.drive);
        var requestCount = 0;
        final reroute = CampusRerouteController(session, ({
          required originLatitude,
          required originLongitude,
          required destinationLatitude,
          required destinationLongitude,
        }) async {
          requestCount++;
          expect(session.mode, NavigationTravelMode.drive);
          return CampusRoute.fromMap({
            'distanceMeters': 180,
            'duration': '180s',
            'encodedPolyline': '_p~iF~ps|U_ulLnnqC_mqNvxq`@',
          }, mode: session.mode);
        }, now: () => now);
        addTearDown(reroute.dispose);
        await session.start(
          route: driveRoute,
          points: routePoints,
          destination: destination,
        );
        await confirmOffRoute();
        await _flush();
        expect(requestCount, 1);
        expect(reroute.status, CampusRerouteStatus.success);
        expect(session.mode, NavigationTravelMode.drive);
        expect(session.remainingDistanceMeters, 180);
        expect(locationService.listenCount, 1);
      },
    );

    test('does not request reroute before off-route is confirmed', () async {
      var requestCount = 0;

      final reroute = CampusRerouteController(session, ({
        required originLatitude,
        required originLongitude,
        required destinationLatitude,
        required destinationLongitude,
      }) async {
        requestCount++;
        return reroutedRoute;
      }, now: () => now);
      addTearDown(reroute.dispose);

      await startNavigation();

      for (var i = 0; i < 2; i++) {
        locationService.addConnected(latitude: 18.000500, longitude: 99.001000);
        await _flush();
      }

      expect(session.isOffRoute, isFalse);
      expect(requestCount, 0);

      locationService.addConnected(latitude: 18.000500, longitude: 99.001000);
      await _flush();

      expect(requestCount, 1);
    });

    test(
      'confirmed off-route reroutes once and replaces active route',
      () async {
        var requestCount = 0;

        final reroute = CampusRerouteController(session, ({
          required originLatitude,
          required originLongitude,
          required destinationLatitude,
          required destinationLongitude,
        }) async {
          requestCount++;

          expect(originLatitude, closeTo(18.000500, 0.000001));
          expect(originLongitude, closeTo(99.001000, 0.000001));
          expect(destinationLatitude, closeTo(18.000000, 0.000001));
          expect(destinationLongitude, closeTo(99.002000, 0.000001));

          return reroutedRoute;
        }, now: () => now);
        addTearDown(reroute.dispose);

        await startNavigation();
        await confirmOffRoute();
        await _flush();

        expect(requestCount, 1);
        expect(reroute.status, CampusRerouteStatus.success);
        expect(session.status, CampusNavigationSessionStatus.navigating);
        expect(session.isOffRoute, isFalse);
        expect(session.remainingDistanceMeters, 180);
        expect(session.remainingDurationSeconds, 180);
        expect(session.routePoints.length, 3);

        // Rerouting must keep the original live GPS subscription.
        expect(locationService.listenCount, 1);
      },
    );

    test(
      'does not start a second request while reroute is in flight',
      () async {
        var requestCount = 0;
        final completer = Completer<CampusRoute>();

        final reroute = CampusRerouteController(session, ({
          required originLatitude,
          required originLongitude,
          required destinationLatitude,
          required destinationLongitude,
        }) {
          requestCount++;
          return completer.future;
        }, now: () => now);
        addTearDown(reroute.dispose);

        await startNavigation();
        await confirmOffRoute();

        expect(requestCount, 1);
        expect(reroute.status, CampusRerouteStatus.requesting);

        for (var i = 0; i < 4; i++) {
          locationService.addConnected(
            latitude: 18.000500,
            longitude: 99.001000,
          );
          await _flush();
        }

        expect(requestCount, 1);

        completer.complete(reroutedRoute);
        await _flush();

        expect(reroute.status, CampusRerouteStatus.success);
      },
    );

    test('failed reroute respects cooldown before retrying', () async {
      var requestCount = 0;

      final reroute = CampusRerouteController(
        session,
        ({
          required originLatitude,
          required originLongitude,
          required destinationLatitude,
          required destinationLongitude,
        }) async {
          requestCount++;
          throw StateError('simulated reroute failure');
        },
        cooldown: const Duration(seconds: 30),
        now: () => now,
      );
      addTearDown(reroute.dispose);

      await startNavigation();
      await confirmOffRoute();
      await _flush();

      expect(requestCount, 1);
      expect(reroute.status, CampusRerouteStatus.error);
      expect(session.isOffRoute, isTrue);
      expect(session.remainingDistanceMeters, isNot(180));

      // Another GPS update inside the cooldown must not retry.
      locationService.addConnected(latitude: 18.000500, longitude: 99.001000);
      await _flush();

      expect(requestCount, 1);

      now = now.add(const Duration(seconds: 31));

      // The next GPS update after cooldown may retry.
      locationService.addConnected(latitude: 18.000500, longitude: 99.001000);
      await _flush();

      expect(requestCount, 2);
    });

    test('stale reroute result is ignored after route recovery', () async {
      var requestCount = 0;
      final completer = Completer<CampusRoute>();

      final reroute = CampusRerouteController(session, ({
        required originLatitude,
        required originLongitude,
        required destinationLatitude,
        required destinationLongitude,
      }) {
        requestCount++;
        return completer.future;
      }, now: () => now);
      addTearDown(reroute.dispose);

      await startNavigation();
      await confirmOffRoute();

      expect(requestCount, 1);
      expect(reroute.status, CampusRerouteStatus.requesting);

      // Recover onto the original route while the network request is pending.
      for (var i = 0; i < 2; i++) {
        locationService.addConnected(latitude: 18.000050, longitude: 99.001000);
        await _flush();
      }

      expect(session.isOffRoute, isFalse);

      completer.complete(reroutedRoute);
      await _flush();

      // The old response must not replace the recovered route.
      expect(reroute.status, CampusRerouteStatus.idle);
      expect(session.remainingDistanceMeters, isNot(180));
      expect(session.routePoints, routePoints);
      expect(locationService.listenCount, 1);
    });
  });
}

class _FakeCampusLocationService extends CampusLocationService {
  final StreamController<CampusLocationResult> _controller =
      StreamController<CampusLocationResult>.broadcast(sync: true);

  int listenCount = 0;
  int _sampleNumber = 0;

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

  void addConnected({required double latitude, required double longitude}) {
    _controller.add(
      CampusLocationResult(
        CampusLocationStatus.connected,
        position: Position(
          longitude: longitude,
          latitude: latitude,
          timestamp: DateTime(
            2026,
            1,
            1,
          ).add(Duration(seconds: _sampleNumber++)),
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
