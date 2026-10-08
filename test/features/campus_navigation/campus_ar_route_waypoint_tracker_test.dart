import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_ar_route_waypoint_tracker.dart';

void main() {
  List<LatLng> straightRoute() => const [
    LatLng(18.870000, 99.130000),
    LatLng(18.870000, 99.131000),
  ];

  test('samples fixed waypoints from route geometry', () {
    final tracker = CampusArRouteWaypointTracker(waypointSpacingMeters: 8);

    final route = straightRoute();
    tracker.syncRoute(route);

    expect(tracker.waypoints.length, greaterThan(3));
    expect(
      tracker.waypoints.first.position.longitude,
      greaterThan(route.first.longitude),
    );
    expect(
      tracker.waypoints.first.position.longitude,
      lessThan(route.last.longitude),
    );
  });

  test('small pose changes keep the same active fixed waypoint', () {
    final tracker = CampusArRouteWaypointTracker(
      waypointSpacingMeters: 8,
      routeCorridorMeters: 10,
    );

    tracker.syncRoute(straightRoute());

    final first = tracker.updatePose(const LatLng(18.870000, 99.130050));
    final second = tracker.updatePose(const LatLng(18.870002, 99.130052));

    expect(first, isNotNull);
    expect(second, isNotNull);
    expect(second!.waypoint.index, first!.waypoint.index);
    expect(second.waypoint.position, first.waypoint.position);
  });

  test('pose far from outdoor route is gated out', () {
    final tracker = CampusArRouteWaypointTracker(routeCorridorMeters: 8);

    tracker.syncRoute(straightRoute());

    final guidance = tracker.updatePose(const LatLng(18.870200, 99.130300));

    expect(guidance, isNotNull);
    expect(guidance!.distanceFromRouteMeters, greaterThan(8));
    expect(guidance.isWithinRouteCorridor, isFalse);
  });

  test('waypoint progress never moves backward after advancing', () {
    final tracker = CampusArRouteWaypointTracker(
      waypointSpacingMeters: 8,
      routeCorridorMeters: 10,
      waypointPassMeters: 2.5,
    );

    tracker.syncRoute(straightRoute());

    final start = tracker.updatePose(const LatLng(18.870000, 99.130050))!;
    final ahead = tracker.updatePose(const LatLng(18.870000, 99.130400))!;
    final jitterBack = tracker.updatePose(const LatLng(18.870000, 99.130360))!;

    expect(ahead.waypoint.index, greaterThanOrEqualTo(start.waypoint.index));
    expect(
      jitterBack.waypoint.index,
      greaterThanOrEqualTo(ahead.waypoint.index),
    );
  });

  test('reroute resets fixed waypoint sequence', () {
    final tracker = CampusArRouteWaypointTracker(waypointSpacingMeters: 8);

    tracker.syncRoute(straightRoute());
    tracker.updatePose(const LatLng(18.870000, 99.130400));

    const reroute = [
      LatLng(18.870000, 99.130000),
      LatLng(18.871000, 99.130000),
    ];

    tracker.syncRoute(reroute);

    expect(tracker.activeIndex, 0);
    expect(
      tracker.waypoints.first.position.latitude,
      greaterThan(reroute.first.latitude),
    );
  });
}
