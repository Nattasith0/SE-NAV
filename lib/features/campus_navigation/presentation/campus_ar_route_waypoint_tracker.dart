import 'dart:math' as math;

import 'package:google_maps_flutter/google_maps_flutter.dart';

class CampusArRouteWaypoint {
  const CampusArRouteWaypoint({
    required this.index,
    required this.position,
    required this.progressMeters,
    required this.bearingDegrees,
    this.stableId = 0,
  });

  final int index;
  final int stableId;
  final LatLng position;
  final double progressMeters;
  final double bearingDegrees;
}

class CampusArRouteGuidance {
  const CampusArRouteGuidance({
    required this.waypoint,
    required this.routeProgressMeters,
    required this.distanceFromRouteMeters,
    required this.distanceToWaypointMeters,
    required this.isWithinRouteCorridor,
  });

  final CampusArRouteWaypoint waypoint;
  final double routeProgressMeters;
  final double distanceFromRouteMeters;
  final double distanceToWaypointMeters;
  final bool isWithinRouteCorridor;
}

/// Keeps AR targets locked to fixed points sampled from the Routes API polyline.
///
/// User pose is used only to select/progress through the fixed waypoints.
/// It is never prepended to the route geometry, so an indoor pose cannot create
/// an artificial straight segment through a wall toward the outdoor route.
class CampusArRouteWaypointTracker {
  CampusArRouteWaypointTracker({
    this.waypointSpacingMeters = 4.0,
    this.routeCorridorMeters = 8.0,
    this.waypointPassMeters = 1.5,
    this.minimumForwardMeters = 2.0,
  }) : assert(waypointSpacingMeters > 0),
       assert(routeCorridorMeters > 0),
       assert(waypointPassMeters >= 0),
       assert(minimumForwardMeters >= 0);

  final double waypointSpacingMeters;
  final double routeCorridorMeters;
  final double waypointPassMeters;
  final double minimumForwardMeters;

  List<LatLng>? _routeIdentity;
  List<LatLng> _route = const [];
  List<double> _cumulative = const [];
  List<CampusArRouteWaypoint> _waypoints = const [];
  int _activeIndex = 0;
  int _nextStableId = 0;

  List<CampusArRouteWaypoint> get waypoints =>
      List<CampusArRouteWaypoint>.unmodifiable(_waypoints);

  int get activeIndex => _activeIndex;

  /// Returns the active fixed waypoint plus a small forward-only window.
  ///
  /// This is the source for D10 multi-waypoint AR rendering. The returned
  /// coordinates come only from the Routes API polyline sampling; user pose is
  /// never inserted into this list.
  List<CampusArRouteWaypoint> upcomingWaypoints({
    int maxCount = 3,
    double maxAheadMeters = 12.0,
  }) {
    if (maxCount <= 0 || maxAheadMeters < 0 || _waypoints.isEmpty) {
      return const <CampusArRouteWaypoint>[];
    }

    final activeProgress = _waypoints[_activeIndex].progressMeters;
    final result = <CampusArRouteWaypoint>[];

    for (
      var index = _activeIndex;
      index < _waypoints.length && result.length < maxCount;
      index++
    ) {
      final waypoint = _waypoints[index];
      final aheadMeters = waypoint.progressMeters - activeProgress;

      if (result.isNotEmpty && aheadMeters > maxAheadMeters) {
        break;
      }

      result.add(waypoint);
    }

    return List<CampusArRouteWaypoint>.unmodifiable(result);
  }

  void syncRoute(List<LatLng> routePoints) {
    if (identical(_routeIdentity, routePoints)) return;

    _routeIdentity = routePoints;

    if (routePoints.length < 2) {
      _route = const [];
      _cumulative = const [];
      _waypoints = const [];
      _activeIndex = 0;
      return;
    }

    _route = List<LatLng>.unmodifiable(routePoints);
    _cumulative = _buildCumulative(_route);
    _waypoints = _sampleWaypoints();
    _activeIndex = 0;
  }

  CampusArRouteGuidance? updatePose(
    LatLng pose, {
    double? routeProgressMeters,
  }) {
    if (_route.length < 2 || _waypoints.isEmpty) return null;

    final projection = _nearestRoutePosition(pose);

    final sessionProgress = routeProgressMeters;
    if (sessionProgress != null && !sessionProgress.isFinite) return null;
    final progress =
        sessionProgress?.clamp(0.0, _cumulative.last) ??
        projection.progressMeters;
    if (sessionProgress != null) {
      _activeIndex = _firstWaypointAtOrAfter(progress + minimumForwardMeters);
    }

    // On first use (or after a reroute), jump directly to the first fixed
    // waypoint meaningfully ahead of the user's projected route progress.
    if (sessionProgress == null && _activeIndex == 0) {
      _activeIndex = _firstWaypointAtOrAfter(
        projection.progressMeters + minimumForwardMeters,
      );
    }

    final isWithinRouteCorridor =
        projection.distanceMeters <= routeCorridorMeters;

    // Advance only while the Geospatial pose is actually on/near the outdoor
    // route. An indoor/off-route pose must not consume AR waypoints.
    if (sessionProgress == null && isWithinRouteCorridor) {
      while (_activeIndex < _waypoints.length - 1) {
        final active = _waypoints[_activeIndex];
        final distanceToActive = _distanceMeters(pose, active.position);

        final passedByProgress =
            projection.progressMeters >=
            active.progressMeters + waypointPassMeters;
        final reachedWaypoint = distanceToActive <= waypointPassMeters;

        if (!passedByProgress && !reachedWaypoint) break;
        _activeIndex += 1;
      }
    }

    final waypoint = _waypoints[_activeIndex];
    final distanceToWaypoint = _distanceMeters(pose, waypoint.position);

    return CampusArRouteGuidance(
      waypoint: waypoint,
      routeProgressMeters: progress,
      distanceFromRouteMeters: projection.distanceMeters,
      distanceToWaypointMeters: distanceToWaypoint,
      isWithinRouteCorridor: isWithinRouteCorridor,
    );
  }

  int _firstWaypointAtOrAfter(double progressMeters) {
    for (var i = 0; i < _waypoints.length; i++) {
      if (_waypoints[i].progressMeters >= progressMeters) {
        return i;
      }
    }
    return _waypoints.length - 1;
  }

  List<CampusArRouteWaypoint> _sampleWaypoints() {
    final total = _cumulative.last;
    final sampled = <CampusArRouteWaypoint>[];

    var progress = waypointSpacingMeters;

    while (progress < total) {
      final position = _pointAtProgress(progress);
      final bearing = _bearingAtProgress(progress);

      sampled.add(
        CampusArRouteWaypoint(
          index: sampled.length,
          stableId: _nextStableId++,
          position: position,
          progressMeters: progress,
          bearingDegrees: bearing,
        ),
      );

      progress += waypointSpacingMeters;
    }

    final destination = _route.last;
    final destinationBearing = _bearingAtProgress(total);

    if (sampled.isEmpty ||
        _distanceMeters(sampled.last.position, destination) > 1.0) {
      sampled.add(
        CampusArRouteWaypoint(
          index: sampled.length,
          stableId: _nextStableId++,
          position: destination,
          progressMeters: total,
          bearingDegrees: destinationBearing,
        ),
      );
    }

    return List<CampusArRouteWaypoint>.unmodifiable(sampled);
  }

  LatLng _pointAtProgress(double progressMeters) {
    final total = _cumulative.last;
    final clamped = progressMeters.clamp(0.0, total);

    for (var i = 0; i < _route.length - 1; i++) {
      final startProgress = _cumulative[i];
      final endProgress = _cumulative[i + 1];

      if (clamped > endProgress && i < _route.length - 2) continue;

      final segmentMeters = endProgress - startProgress;
      if (segmentMeters <= 0) return _route[i];

      final t = ((clamped - startProgress) / segmentMeters).clamp(0.0, 1.0);
      final start = _route[i];
      final end = _route[i + 1];

      return LatLng(
        start.latitude + ((end.latitude - start.latitude) * t),
        start.longitude + ((end.longitude - start.longitude) * t),
      );
    }

    return _route.last;
  }

  double _bearingAtProgress(double progressMeters) {
    final progress = progressMeters.clamp(0.0, _cumulative.last);
    // Use the containing segment's tangent; at a vertex use the outgoing one.
    // A forward chord can cut across a bend even though the point is on-route.
    for (var i = 0; i < _route.length - 1; i++) {
      if (_cumulative[i + 1] <= _cumulative[i]) continue;
      if (progress < _cumulative[i + 1]) {
        return _bearingDegrees(_route[i], _route[i + 1]);
      }
    }
    for (var i = _route.length - 2; i >= 0; i--) {
      if (_cumulative[i + 1] > _cumulative[i]) {
        return _bearingDegrees(_route[i], _route[i + 1]);
      }
    }
    return 0;
  }

  _RouteProjection _nearestRoutePosition(LatLng point) {
    var best = _RouteProjection(
      progressMeters: 0,
      distanceMeters: double.infinity,
    );

    for (var i = 0; i < _route.length - 1; i++) {
      final projection = _projectToSegment(
        point: point,
        start: _route[i],
        end: _route[i + 1],
      );

      if (projection.distanceMeters >= best.distanceMeters) continue;

      final segmentMeters = _cumulative[i + 1] - _cumulative[i];

      best = _RouteProjection(
        progressMeters: _cumulative[i] + (segmentMeters * projection.t),
        distanceMeters: projection.distanceMeters,
      );
    }

    return best;
  }

  _SegmentProjection _projectToSegment({
    required LatLng point,
    required LatLng start,
    required LatLng end,
  }) {
    final referenceLat = (start.latitude + end.latitude + point.latitude) / 3;
    final metersPerDegreeLat = 111132.0;
    final metersPerDegreeLon =
        111320.0 * math.cos(referenceLat * math.pi / 180);

    final ex = (end.longitude - start.longitude) * metersPerDegreeLon;
    final ey = (end.latitude - start.latitude) * metersPerDegreeLat;
    final px = (point.longitude - start.longitude) * metersPerDegreeLon;
    final py = (point.latitude - start.latitude) * metersPerDegreeLat;

    final lengthSquared = (ex * ex) + (ey * ey);

    if (lengthSquared <= 0.000001) {
      return _SegmentProjection(
        t: 0,
        distanceMeters: _distanceMeters(point, start),
      );
    }

    final t = (((px * ex) + (py * ey)) / lengthSquared).clamp(0.0, 1.0);

    final projectedX = ex * t;
    final projectedY = ey * t;
    final dx = px - projectedX;
    final dy = py - projectedY;

    return _SegmentProjection(
      t: t,
      distanceMeters: math.sqrt((dx * dx) + (dy * dy)),
    );
  }

  List<double> _buildCumulative(List<LatLng> points) {
    final distances = <double>[0];
    var total = 0.0;

    for (var i = 0; i < points.length - 1; i++) {
      total += _distanceMeters(points[i], points[i + 1]);
      distances.add(total);
    }

    return List<double>.unmodifiable(distances);
  }

  double _bearingDegrees(LatLng from, LatLng to) {
    final lat1 = from.latitude * math.pi / 180;
    final lat2 = to.latitude * math.pi / 180;
    final deltaLon = (to.longitude - from.longitude) * math.pi / 180;

    final y = math.sin(deltaLon) * math.cos(lat2);
    final x =
        (math.cos(lat1) * math.sin(lat2)) -
        (math.sin(lat1) * math.cos(lat2) * math.cos(deltaLon));

    final bearing = math.atan2(y, x) * 180 / math.pi;
    final normalized = bearing % 360;

    return normalized < 0 ? normalized + 360 : normalized;
  }

  double _distanceMeters(LatLng a, LatLng b) {
    const radius = 6371000.0;

    final lat1 = a.latitude * math.pi / 180;
    final lat2 = b.latitude * math.pi / 180;
    final deltaLat = (b.latitude - a.latitude) * math.pi / 180;
    final deltaLon = (b.longitude - a.longitude) * math.pi / 180;

    final sinLat = math.sin(deltaLat / 2);
    final sinLon = math.sin(deltaLon / 2);

    final h =
        (sinLat * sinLat) + (math.cos(lat1) * math.cos(lat2) * sinLon * sinLon);

    return radius * 2 * math.atan2(math.sqrt(h), math.sqrt(1 - h));
  }
}

class _RouteProjection {
  const _RouteProjection({
    required this.progressMeters,
    required this.distanceMeters,
  });

  final double progressMeters;
  final double distanceMeters;
}

class _SegmentProjection {
  const _SegmentProjection({required this.t, required this.distanceMeters});

  final double t;
  final double distanceMeters;
}
