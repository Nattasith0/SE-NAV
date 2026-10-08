import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import 'campus_navigation_session_controller.dart';

class CampusArDirectionController extends ChangeNotifier {
  CampusArDirectionController(
    this._session, {
    Stream<double?>? headingStream,
    this.lookAheadMeters = 4,
    this.useSessionRouteProgress = false,
    this.rejoinThresholdMeters = 8,
    this.headingSmoothingFactor = 0.28,
    this.headingDeadbandDegrees = 1.5,
  }) : assert(
         headingSmoothingFactor > 0 && headingSmoothingFactor <= 1,
         'headingSmoothingFactor must be in (0, 1].',
       ),
       assert(
         headingDeadbandDegrees >= 0 && headingDeadbandDegrees < 180,
         'headingDeadbandDegrees must be in [0, 180).',
       ),
       _headingStream = headingStream ?? _defaultHeadingStream() {
    _session.addListener(_onSessionChanged);
    _headingSubscription = _headingStream.listen(_onHeading);
    _recompute();
  }

  final CampusNavigationSessionController _session;
  final Stream<double?> _headingStream;

  final bool useSessionRouteProgress;
  final double lookAheadMeters;
  final double rejoinThresholdMeters;
  final double headingSmoothingFactor;
  final double headingDeadbandDegrees;

  StreamSubscription<double?>? _headingSubscription;

  bool _disposed = false;

  double? deviceHeadingDegrees;
  double? routeBearingDegrees;
  double? relativeTurnDegrees;
  LatLng? guidanceTarget;

  bool get hasGuidance =>
      !_disposed &&
      _session.isNavigating &&
      deviceHeadingDegrees != null &&
      routeBearingDegrees != null &&
      relativeTurnDegrees != null &&
      guidanceTarget != null;

  double get arrowRotationRadians => (relativeTurnDegrees ?? 0) * math.pi / 180;

  static Stream<double?> _defaultHeadingStream() {
    final events = FlutterCompass.events;

    if (events == null) {
      return const Stream<double?>.empty();
    }

    return events.map((event) => event.heading);
  }

  void _onHeading(double? heading) {
    if (_disposed) {
      return;
    }

    if (heading == null || !heading.isFinite) {
      if (deviceHeadingDegrees != null ||
          routeBearingDegrees != null ||
          relativeTurnDegrees != null ||
          guidanceTarget != null) {
        deviceHeadingDegrees = null;
        routeBearingDegrees = null;
        relativeTurnDegrees = null;
        guidanceTarget = null;
        notifyListeners();
      }
      return;
    }

    final normalizedHeading = _normalizeDegrees(heading);
    final previousHeading = deviceHeadingDegrees;

    if (previousHeading == null) {
      deviceHeadingDegrees = normalizedHeading;
      _recompute();
      return;
    }

    final delta = _normalizeSignedDegrees(normalizedHeading - previousHeading);

    // Ignore tiny compass noise so the fallback arrow does not visibly twitch.
    if (delta.abs() <= headingDeadbandDegrees) {
      return;
    }

    // Circular low-pass filtering follows the shortest angular path, including
    // wrap-around such as 359° -> 1°.
    deviceHeadingDegrees = _normalizeDegrees(
      previousHeading + (delta * headingSmoothingFactor),
    );
    _recompute();
  }

  void _onSessionChanged() {
    if (_disposed) {
      return;
    }

    _recompute();
  }

  void _recompute() {
    if (_disposed) {
      return;
    }

    final heading = deviceHeadingDegrees;
    final current = _session.currentPosition;
    final remaining = useSessionRouteProgress
        ? _remainingRouteAtProgress()
        : _session.remainingPoints;

    if (!_session.isNavigating ||
        heading == null ||
        current == null ||
        remaining.isEmpty) {
      final changed =
          routeBearingDegrees != null ||
          relativeTurnDegrees != null ||
          guidanceTarget != null;

      routeBearingDegrees = null;
      relativeTurnDegrees = null;
      guidanceTarget = null;

      if (changed) {
        notifyListeners();
      }

      return;
    }

    final routeStart = remaining.first;

    // When clearly off-route, first point back to the projected route so the
    // fallback arrow helps the user rejoin instead of pretending they are on it.
    if (_session.distanceFromRouteMeters > rejoinThresholdMeters) {
      final distanceToRoute = _distanceMeters(current, routeStart);

      if (distanceToRoute >= 0.5) {
        guidanceTarget = routeStart;
        routeBearingDegrees = _bearingDegrees(current, routeStart);
        relativeTurnDegrees = _normalizeSignedDegrees(
          routeBearingDegrees! - heading,
        );
        notifyListeners();
        return;
      }
    }

    final target = _lookAheadTarget(remaining: remaining);

    if (target == null) {
      final changed =
          routeBearingDegrees != null ||
          relativeTurnDegrees != null ||
          guidanceTarget != null;

      routeBearingDegrees = null;
      relativeTurnDegrees = null;
      guidanceTarget = null;

      if (changed) {
        notifyListeners();
      }

      return;
    }

    guidanceTarget = target;

    // Follow the tangent/chord of the route itself, not a straight line from
    // the user's offset position to a future point. This prevents the 2D arrow
    // from cutting across lawns/buildings at bends.
    routeBearingDegrees = _distanceMeters(routeStart, target) >= 0.5
        ? _bearingDegrees(routeStart, target)
        : _bearingDegrees(current, target);

    relativeTurnDegrees = _normalizeSignedDegrees(
      routeBearingDegrees! - heading,
    );

    notifyListeners();
  }

  List<LatLng> _remainingRouteAtProgress() {
    final points = _session.routePoints;
    var progress = _session.progressMeters;
    if (points.isEmpty || !progress.isFinite) return const [];
    progress = math.max(0, progress);
    for (var i = 0; i < points.length - 1; i++) {
      final length = _distanceMeters(points[i], points[i + 1]);
      if (length <= 0) continue;
      if (progress < length) {
        final t = progress / length;
        return [
          LatLng(
            points[i].latitude +
                (points[i + 1].latitude - points[i].latitude) * t,
            points[i].longitude +
                (points[i + 1].longitude - points[i].longitude) * t,
          ),
          ...points.skip(i + 1),
        ];
      }
      progress -= length;
    }
    return [points.last];
  }

  LatLng? _lookAheadTarget({required List<LatLng> remaining}) {
    if (remaining.isEmpty) {
      return null;
    }

    // remainingPoints already starts at the session's projection onto the
    // Routes API polyline. Do not prepend the raw user position here.
    final points = remaining;

    var accumulated = 0.0;

    for (var i = 0; i < points.length - 1; i++) {
      final start = points[i];
      final end = points[i + 1];
      final segmentMeters = _distanceMeters(start, end);

      if (!segmentMeters.isFinite || segmentMeters <= 0) {
        continue;
      }

      if (accumulated + segmentMeters >= lookAheadMeters) {
        final remainingMeters = lookAheadMeters - accumulated;
        final t = (remainingMeters / segmentMeters).clamp(0.0, 1.0);

        return LatLng(
          start.latitude + ((end.latitude - start.latitude) * t),
          start.longitude + ((end.longitude - start.longitude) * t),
        );
      }

      accumulated += segmentMeters;
    }

    final last = remaining.last;

    if (_distanceMeters(points.first, last) < 0.5) {
      return null;
    }

    return last;
  }

  double _bearingDegrees(LatLng from, LatLng to) {
    final lat1 = from.latitude * math.pi / 180;
    final lat2 = to.latitude * math.pi / 180;
    final deltaLongitude = (to.longitude - from.longitude) * math.pi / 180;

    final y = math.sin(deltaLongitude) * math.cos(lat2);
    final x =
        (math.cos(lat1) * math.sin(lat2)) -
        (math.sin(lat1) * math.cos(lat2) * math.cos(deltaLongitude));

    final bearing = math.atan2(y, x) * 180 / math.pi;

    return _normalizeDegrees(bearing);
  }

  double _distanceMeters(LatLng a, LatLng b) {
    const earthRadiusMeters = 6371000.0;

    final lat1 = a.latitude * math.pi / 180;
    final lat2 = b.latitude * math.pi / 180;
    final deltaLat = (b.latitude - a.latitude) * math.pi / 180;
    final deltaLon = (b.longitude - a.longitude) * math.pi / 180;

    final sinLat = math.sin(deltaLat / 2);
    final sinLon = math.sin(deltaLon / 2);

    final h =
        (sinLat * sinLat) + (math.cos(lat1) * math.cos(lat2) * sinLon * sinLon);

    final centralAngle = 2 * math.atan2(math.sqrt(h), math.sqrt(1 - h));

    return earthRadiusMeters * centralAngle;
  }

  double _normalizeDegrees(double degrees) {
    final normalized = degrees % 360;
    return normalized < 0 ? normalized + 360 : normalized;
  }

  double _normalizeSignedDegrees(double degrees) {
    final normalized = _normalizeDegrees(degrees + 180) - 180;

    if (normalized == -180) {
      return 180;
    }

    return normalized;
  }

  @override
  void dispose() {
    _disposed = true;
    _session.removeListener(_onSessionChanged);
    unawaited(_headingSubscription?.cancel());
    _headingSubscription = null;
    super.dispose();
  }
}
