import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_ar_route_waypoint_tracker.dart';

void main() {
  test('default AR breadcrumbs stay dense enough for local route shape', () {
    final tracker = CampusArRouteWaypointTracker();

    tracker.syncRoute(const <LatLng>[
      LatLng(18.870000, 99.130000),
      LatLng(18.870000, 99.131000),
    ]);

    final points = tracker.waypoints;

    expect(points.length, greaterThan(10));

    for (var index = 1; index < points.length && index < 5; index++) {
      final delta =
          points[index].progressMeters - points[index - 1].progressMeters;
      expect(delta, closeTo(4.0, 0.01));
    }
  });

  test('default upcoming window stays local to about 12 meters', () {
    final tracker = CampusArRouteWaypointTracker();

    tracker.syncRoute(const <LatLng>[
      LatLng(18.870000, 99.130000),
      LatLng(18.870000, 99.131000),
    ]);

    tracker.updatePose(const LatLng(18.870000, 99.130020));

    final upcoming = tracker.upcomingWaypoints();

    expect(upcoming.length, lessThanOrEqualTo(3));

    if (upcoming.length > 1) {
      final ahead =
          upcoming.last.progressMeters - upcoming.first.progressMeters;
      expect(ahead, lessThanOrEqualTo(12.01));
    }
  });
}
