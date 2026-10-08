import 'dart:math' as math;

import '../../features/navigation/data/floor4_edges.dart';
import '../../features/navigation/services/topology_route_engine.dart';

class FloorPoint {
  const FloorPoint(this.x, this.z);
  final double x, z;
  double distance(FloorPoint other) =>
      math.sqrt(math.pow(x - other.x, 2) + math.pow(z - other.z, 2));
  FloorPoint lerp(FloorPoint other, double t) =>
      FloorPoint(x + (other.x - x) * t, z + (other.z - z) * t);
}

// Experiment-only draft geometry from AGENTS.md. Production Flutter nodes
// have topology but no metric coordinates. Never used by AR or its planner.
const draftFloor4 = <String, FloorPoint>{
  'N1': FloorPoint(0, 0),
  'N2': FloorPoint(0, 10),
  'N3': FloorPoint(0, 15),
  'N4': FloorPoint(0, 25),
  'N5': FloorPoint(0, 35),
  'N6': FloorPoint(0, 40),
  'N7': FloorPoint(0, 50),
  'N8': FloorPoint(0, 70),
  'N9': FloorPoint(-10, 40),
  'N10': FloorPoint(-20, 40),
  'N11': FloorPoint(-30, 40),
  'N12': FloorPoint(-30, 35),
};

class GpsReference {
  GpsReference(
    this.latitude,
    this.longitude,
    this.bearing, {
    this.accuracyLimit = 10,
    this.alpha = .25,
  }) {
    if (![
          latitude,
          longitude,
          bearing,
          accuracyLimit,
          alpha,
        ].every((v) => v.isFinite) ||
        latitude.abs() >= 85 ||
        longitude.abs() > 180 ||
        bearing < 0 ||
        bearing >= 360 ||
        accuracyLimit <= 0 ||
        accuracyLimit > 100 ||
        alpha <= 0 ||
        alpha > 1) {
      throw ArgumentError('Invalid reference/filter configuration');
    }
  }
  final double latitude, longitude, bearing, accuracyLimit, alpha;
  // Bearing is clockwise from TRUE north toward floor +Z (N1 -> N2).
  // +X is the user's right while facing +Z. Valid only near this reference.
  FloorPoint toFloor(double lat, double lon) {
    const radius = 6378137.0;
    const radians = math.pi / 180;
    final north = (lat - latitude) * radians * radius;
    final deltaLon = (lon - longitude + 540) % 360 - 180;
    final east = deltaLon * radians * radius * math.cos(latitude * radians);
    final h = bearing * radians;
    return FloorPoint(
      east * math.cos(h) - north * math.sin(h),
      east * math.sin(h) + north * math.cos(h),
    );
  }

  Map<String, Object> toJson() => {
    'referenceLatitude': latitude,
    'referenceLongitude': longitude,
    'trueNorthBearingOfPositiveZ': bearing,
    'accuracyLimitMeters': accuracyLimit,
    'emaAlpha': alpha,
    'geometry': 'AGENTS.md draft F4, not surveyed',
    'maxSpeedMetersPerSecond': 3,
    'crossTrackLimitMeters': 8,
    'segmentHysteresisSamples': 3,
    'segmentImprovementMeters': .75,
  };
}

class LocationFix {
  const LocationFix({
    required this.timestamp,
    required this.latitude,
    required this.longitude,
    required this.accuracy,
    this.altitude,
    this.speed,
    this.mocked = false,
  });
  final DateTime timestamp;
  final double latitude, longitude, accuracy;
  final double? altitude, speed;
  final bool mocked;
}

class Match {
  const Match(
    this.point,
    this.progress,
    this.nearestNode,
    this.nextNode,
    this.crossTrack,
  );
  final FloorPoint point;
  final double progress, crossTrack;
  final String nearestNode, nextNode;
}

class Estimate {
  const Estimate(this.raw, this.filtered, this.match, this.status);
  final FloorPoint? raw, filtered;
  final Match? match;
  final String status;
}

class LocalizationEngine {
  LocalizationEngine(this.reference, {String destination = 'N8'}) {
    final route = const TopologyRouteEngine(
      edges: floor4Edges,
    ).findRoute(startNodeId: 'N1', destinationNodeId: destination);
    if (route == null ||
        route.nodeIds.length < 2 ||
        route.nodeIds.any((id) => !draftFloor4.containsKey(id))) {
      throw ArgumentError('Only draft corridor N2-N12 routes are supported');
    }
    nodes = List.unmodifiable(route.nodeIds);
    points = nodes.map((id) => draftFloor4[id]!).toList();
    lengths = [0];
    for (var i = 1; i < points.length; i++) {
      lengths.add(lengths.last + points[i - 1].distance(points[i]));
    }
  }
  final GpsReference reference;
  late final List<String> nodes;
  late final List<FloorPoint> points;
  late final List<double> lengths;
  double get totalLength => lengths.last;
  FloorPoint? _filtered, _lastRaw;
  DateTime? _lastAccepted, _lastSeen;
  Match? _lastMatch;
  int _segment = 0, _candidate = -1, _votes = 0;

  Estimate process(LocationFix fix, DateTime now) {
    if (![fix.latitude, fix.longitude, fix.accuracy].every((v) => v.isFinite) ||
        fix.latitude.abs() > 90 ||
        fix.longitude.abs() > 180 ||
        fix.accuracy <= 0) {
      return const Estimate(null, null, null, 'invalid_fix');
    }
    final raw = reference.toFloor(fix.latitude, fix.longitude);
    Estimate reject(String reason) {
      _votes = 0;
      _candidate = -1;
      return Estimate(raw, null, null, reason);
    }

    final age = now.difference(fix.timestamp).inMilliseconds;
    if (age > 10000 ||
        age < -2000 ||
        (_lastSeen != null && !fix.timestamp.isAfter(_lastSeen!))) {
      return reject('stale_or_out_of_order');
    }
    _lastSeen = fix.timestamp;
    if (fix.accuracy > reference.accuracyLimit) return reject('poor_accuracy');
    if (raw.distance(const FloorPoint(0, 0)) > 250) {
      return reject('outside_floor');
    }
    final dt = _lastAccepted == null
        ? 1.0
        : fix.timestamp.difference(_lastAccepted!).inMilliseconds / 1000;
    if (_lastAccepted != null && dt > 15) return reject('gap_restart_required');
    if (_lastRaw != null && raw.distance(_lastRaw!) > 3 * math.min(dt, 3) + 3) {
      return reject('outlier_jump');
    }
    if (_filtered == null && raw.distance(points.first) > 12) {
      return reject('start_near_N1');
    }
    final filtered = _filtered?.lerp(raw, reference.alpha) ?? raw;
    final current = _project(filtered, _segment);
    var best = current;
    var selected = _segment;
    // No global nearest-segment search: only connected neighbours may compete.
    for (final adjacent in [_segment - 1, _segment + 1]) {
      if (adjacent < 0 || adjacent >= points.length - 1) continue;
      final joint = adjacent < _segment
          ? points[_segment]
          : points[_segment + 1];
      if (current.point.distance(joint) > 3) continue;
      final option = _project(filtered, adjacent);
      if (option.crossTrack + .75 < best.crossTrack) {
        best = option;
        selected = adjacent;
      }
    }
    if (selected != _segment) {
      if (_candidate == selected) {
        _votes++;
      } else {
        _candidate = selected;
        _votes = 1;
      }
      if (_votes < 3) {
        best = current;
        selected = _segment;
      }
    } else {
      _votes = 0;
      _candidate = -1;
    }
    // Reject far-off-route fixes rather than making snapping look accurate.
    if (best.crossTrack > 8) return reject('off_route');
    if (_lastMatch != null &&
        (best.progress - _lastMatch!.progress).abs() >
            3 * math.min(dt, 3) + 2) {
      return reject('progress_jump');
    }
    _segment = selected;
    _filtered = filtered;
    _lastRaw = raw;
    _lastAccepted = fix.timestamp;
    _lastMatch = best;
    return Estimate(raw, filtered, best, 'acceptable_accuracy');
  }

  Match _project(FloorPoint p, int i) {
    final a = points[i], b = points[i + 1];
    final dx = b.x - a.x, dz = b.z - a.z;
    final t = (((p.x - a.x) * dx + (p.z - a.z) * dz) / (dx * dx + dz * dz))
        .clamp(0.0, 1.0);
    final q = a.lerp(b, t);
    return Match(
      q,
      lengths[i] + t * (lengths[i + 1] - lengths[i]),
      t < .5 ? nodes[i] : nodes[i + 1],
      nodes[i + 1],
      p.distance(q),
    );
  }
}
