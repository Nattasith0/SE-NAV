import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_ar_multi_waypoint_planner.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_ar_route_waypoint_tracker.dart';

void main() {
  List<LatLng> route() => const [
    LatLng(18.870000, 99.130000),
    LatLng(18.870000, 99.131000),
  ];

  test('upcoming window starts at active waypoint and stays forward-only', () {
    final tracker = CampusArRouteWaypointTracker(
      waypointSpacingMeters: 8,
      routeCorridorMeters: 10,
    );

    tracker.syncRoute(route());
    tracker.updatePose(const LatLng(18.870000, 99.130050));

    final targets = tracker.upcomingWaypoints(maxCount: 3, maxAheadMeters: 24);

    expect(targets, isNotEmpty);
    expect(targets.first.index, tracker.activeIndex);

    for (var i = 1; i < targets.length; i++) {
      expect(targets[i].index, greaterThan(targets[i - 1].index));
      expect(
        targets[i].progressMeters,
        greaterThan(targets[i - 1].progressMeters),
      );
    }
  });

  test('small pose jitter keeps the same multi-waypoint IDs', () {
    final tracker = CampusArRouteWaypointTracker(
      waypointSpacingMeters: 8,
      routeCorridorMeters: 10,
    );
    const planner = CampusArMultiWaypointPlanner();

    tracker.syncRoute(route());

    tracker.updatePose(const LatLng(18.870000, 99.130050));
    final first = planner
        .build(tracker)
        .map((target) => target.stableId)
        .toList();

    tracker.updatePose(const LatLng(18.870002, 99.130052));
    final second = planner
        .build(tracker)
        .map((target) => target.stableId)
        .toList();

    expect(second, first);
  });

  test('planner limits render targets to three upcoming waypoints', () {
    final tracker = CampusArRouteWaypointTracker(
      waypointSpacingMeters: 4,
      routeCorridorMeters: 10,
    );
    const planner = CampusArMultiWaypointPlanner(
      maxTargets: 3,
      maxAheadMeters: 40,
    );

    tracker.syncRoute(route());
    tracker.updatePose(const LatLng(18.870000, 99.130020));

    final targets = planner.build(tracker);

    expect(targets.length, lessThanOrEqualTo(3));
    expect(targets.first.role, CampusArWaypointRole.active);

    if (targets.length > 1) {
      expect(targets[1].role, CampusArWaypointRole.preview);
      expect(targets[1].opacity, lessThan(targets.first.opacity));
      expect(targets[1].scale, lessThan(targets.first.scale));
    }
  });

  test('advancing active waypoint shifts the render window forward only', () {
    final tracker = CampusArRouteWaypointTracker(
      waypointSpacingMeters: 8,
      routeCorridorMeters: 10,
      waypointPassMeters: 2.5,
    );
    const planner = CampusArMultiWaypointPlanner();

    tracker.syncRoute(route());
    tracker.updatePose(const LatLng(18.870000, 99.130040));
    final before = planner.build(tracker);

    tracker.updatePose(const LatLng(18.870000, 99.130450));
    final after = planner.build(tracker);

    expect(after.first.stableId, greaterThanOrEqualTo(before.first.stableId));

    for (final target in after) {
      expect(target.stableId, greaterThanOrEqualTo(after.first.stableId));
    }
  });

  test('reroute resets multi-waypoint plan to replacement route', () {
    final tracker = CampusArRouteWaypointTracker(
      waypointSpacingMeters: 8,
      routeCorridorMeters: 10,
    );
    const planner = CampusArMultiWaypointPlanner();

    tracker.syncRoute(route());
    tracker.updatePose(const LatLng(18.870000, 99.130500));

    const reroute = [
      LatLng(18.870000, 99.130000),
      LatLng(18.871000, 99.130000),
    ];

    tracker.syncRoute(reroute);
    tracker.updatePose(const LatLng(18.870050, 99.130000));

    final targets = planner.build(tracker);

    expect(targets, isNotEmpty);
    expect(targets.first.waypoint.index, tracker.activeIndex);
    expect(
      targets.first.waypoint.position.latitude,
      greaterThan(reroute.first.latitude),
    );
  });
}
