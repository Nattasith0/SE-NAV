import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_location_service.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_route.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_ar_direction_controller.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_navigation_session_controller.dart';

void main() {
  late _FakeCampusLocationService locationService;
  late CampusNavigationSessionController session;
  late StreamController<double?> headingController;
  late CampusArDirectionController direction;

  setUp(() {
    locationService = _FakeCampusLocationService();
    session = CampusNavigationSessionController(locationService);
    headingController = StreamController<double?>.broadcast(sync: true);
  });

  tearDown(() async {
    direction.dispose();
    session.dispose();
    await headingController.close();
    await locationService.dispose();
  });

  test(
    'near route follows route tangent instead of cutting across a bend',
    () async {
      const points = <LatLng>[
        LatLng(18.000000, 99.000000),
        LatLng(18.001000, 99.000000),
        LatLng(18.001000, 99.001000),
      ];

      final route = CampusRoute.fromMap({
        'distanceMeters': 222,
        'duration': '200s',
        'encodedPolyline': 'unused',
      });

      direction = CampusArDirectionController(
        session,
        headingStream: headingController.stream,
        lookAheadMeters: 4,
        rejoinThresholdMeters: 8,
      );

      await session.start(
        route: route,
        points: points,
        destination: points.last,
      );

      // ~2 m west of the northbound segment. The old implementation prepended
      // this raw pose and could produce a diagonal arrow toward the route.
      locationService.addConnected(latitude: 18.000300, longitude: 98.999982);
      await _flush();

      headingController.add(0);
      await _flush();

      expect(direction.hasGuidance, isTrue);
      expect(direction.routeBearingDegrees, closeTo(0, 8));
      expect(direction.relativeTurnDegrees, closeTo(0, 8));
    },
  );

  test('far off route points back to route before following tangent', () async {
    const points = <LatLng>[
      LatLng(18.000000, 99.000000),
      LatLng(18.001000, 99.000000),
    ];

    final route = CampusRoute.fromMap({
      'distanceMeters': 111,
      'duration': '100s',
      'encodedPolyline': 'unused',
    });

    direction = CampusArDirectionController(
      session,
      headingStream: headingController.stream,
      lookAheadMeters: 4,
      rejoinThresholdMeters: 8,
    );

    await session.start(route: route, points: points, destination: points.last);

    // Roughly 20 m west of the route. Rejoin direction should be east.
    locationService.addConnected(latitude: 18.000300, longitude: 98.999810);
    await _flush();

    headingController.add(0);
    await _flush();

    expect(direction.hasGuidance, isTrue);
    expect(direction.routeBearingDegrees, closeTo(90, 15));
  });
}

class _FakeCampusLocationService extends CampusLocationService {
  final StreamController<CampusLocationResult> _controller =
      StreamController<CampusLocationResult>.broadcast(sync: true);

  @override
  Stream<CampusLocationResult> watchNavigationLocation() => _controller.stream;

  void addConnected({required double latitude, required double longitude}) {
    _controller.add(
      CampusLocationResult(
        CampusLocationStatus.connected,
        position: Position(
          longitude: longitude,
          latitude: latitude,
          timestamp: DateTime(2026, 9, 18),
          accuracy: 2,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 0,
          headingAccuracy: 0,
          speed: 1,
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
