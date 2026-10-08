import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_ar_route_waypoint_tracker.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_ar_multi_waypoint_planner.dart';

void main() {
  const pose = LatLng(0, 0);
  const route = [pose, LatLng(0.0001, 0), LatLng(0.0001, 0.001)];
  test(
    'session progress advances around bend despite unchanged Earth pose',
    () {
      final tracker = CampusArRouteWaypointTracker()..syncRoute(route);
      final before = tracker.updatePose(pose, routeProgressMeters: 0)!;
      final after = tracker.updatePose(pose, routeProgressMeters: 12)!;
      expect(after.waypoint.index, greaterThan(before.waypoint.index));
      expect(after.routeProgressMeters, 12);
      expect(after.waypoint.bearingDegrees, closeTo(90, 0.1));
      expect(after.waypoint.position.latitude, closeTo(0.0001, 1e-9));
    },
  );

  test('bearing is segment tangent rather than chord across corner', () {
    final tracker = CampusArRouteWaypointTracker(waypointSpacingMeters: 10)
      ..syncRoute(route);
    expect(tracker.waypoints.first.bearingDegrees, closeTo(0, 0.1));
    expect(tracker.waypoints[1].bearingDegrees, closeTo(90, 0.1));
  });

  test('same route reuses anchors but reroute assigns disjoint target IDs', () {
    final tracker = CampusArRouteWaypointTracker()..syncRoute(route);
    const planner = CampusArMultiWaypointPlanner();
    tracker.updatePose(pose, routeProgressMeters: 0);
    final old = planner.build(tracker).map((t) => t.stableId).toSet();
    tracker.syncRoute(route);
    expect(planner.build(tracker).map((t) => t.stableId).toSet(), old);
    // Even the same coordinates in a new route must invalidate old anchors.
    tracker.syncRoute(List<LatLng>.of(route));
    tracker.updatePose(pose, routeProgressMeters: 0);
    final fresh = planner.build(tracker).map((t) => t.stableId).toSet();
    expect(old.intersection(fresh), isEmpty);
    tracker.syncRoute(const []);
    expect(planner.build(tracker), isEmpty);
  });
}
