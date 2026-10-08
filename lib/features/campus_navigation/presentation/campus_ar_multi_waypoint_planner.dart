import 'campus_ar_route_waypoint_tracker.dart';

enum CampusArWaypointRole { active, preview }

class CampusArWaypointRenderTarget {
  const CampusArWaypointRenderTarget({
    required this.waypoint,
    required this.role,
    required this.order,
    required this.scale,
    required this.opacity,
  });

  final CampusArRouteWaypoint waypoint;
  final CampusArWaypointRole role;
  final int order;
  final double scale;
  final double opacity;

  int get stableId => waypoint.stableId;
}

/// Builds the forward-only AR breadcrumb window used by D10.
///
/// The planner never creates route geometry from the user's raw position.
/// It consumes only fixed waypoints produced by [CampusArRouteWaypointTracker],
/// so GPS/Geospatial jitter cannot move the waypoint coordinates themselves.
class CampusArMultiWaypointPlanner {
  const CampusArMultiWaypointPlanner({
    this.maxTargets = 3,
    this.maxAheadMeters = 12.0,
  }) : assert(maxTargets > 0),
       assert(maxAheadMeters >= 0);

  final int maxTargets;
  final double maxAheadMeters;

  List<CampusArWaypointRenderTarget> build(
    CampusArRouteWaypointTracker tracker,
  ) {
    final waypoints = tracker.upcomingWaypoints(
      maxCount: maxTargets,
      maxAheadMeters: maxAheadMeters,
    );

    if (waypoints.isEmpty) {
      return const <CampusArWaypointRenderTarget>[];
    }

    return List<CampusArWaypointRenderTarget>.unmodifiable(
      List<CampusArWaypointRenderTarget>.generate(waypoints.length, (index) {
        final role = index == 0
            ? CampusArWaypointRole.active
            : CampusArWaypointRole.preview;

        return CampusArWaypointRenderTarget(
          waypoint: waypoints[index],
          role: role,
          order: index,
          scale: switch (index) {
            0 => 1.00,
            1 => 0.76,
            _ => 0.58,
          },
          opacity: switch (index) {
            0 => 0.92,
            1 => 0.62,
            _ => 0.42,
          },
        );
      }),
    );
  }
}
