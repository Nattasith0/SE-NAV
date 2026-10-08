import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_location_service.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_route.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_ar_direction_controller.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_navigation_session_controller.dart';

class _Session extends CampusNavigationSessionController {
  _Session() : super(CampusLocationService());
  void advance(double meters) {
    progressMeters = meters;
    notifyListeners();
  }
}

void main() {
  test(
    'live bend and reroute update arrow without a new heading or screen',
    () async {
      final session = _Session()
        ..status = CampusNavigationSessionStatus.navigating
        ..currentPosition = const LatLng(0, 0)
        ..routePoints = const [
          LatLng(0, 0),
          LatLng(0.001, 0),
          LatLng(0.001, 0.001),
        ];
      final headings = StreamController<double?>.broadcast(sync: true);
      final direction = CampusArDirectionController(
        session,
        headingStream: headings.stream,
        useSessionRouteProgress: true,
      );
      headings.add(0);
      expect(direction.routeBearingDegrees, closeTo(0, 1));
      session.advance(115);
      expect(direction.routeBearingDegrees, closeTo(90, 1));
      session.replaceRoute(
        route: CampusRoute.fromMap({
          'distanceMeters': 111,
          'duration': '100s',
          'encodedPolyline': 'test',
        }),
        points: const [LatLng(0, 0), LatLng(0, -0.001)],
        destination: const LatLng(0, -0.001),
      );
      expect(direction.routeBearingDegrees, closeTo(270, 1));
      expect(direction.relativeTurnDegrees, closeTo(-90, 1));
      await session.end();
      expect(direction.hasGuidance, isFalse);
      direction.dispose();
      session.dispose();
      await headings.close();
    },
  );
}
