import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../data/campus_location_service.dart';
import '../data/campus_route.dart';

enum CampusNavigationSessionStatus { idle, navigating, arrived, error }

class CampusNavigationSessionController extends ChangeNotifier {
  CampusNavigationSessionController(
    this._locationService, {
    this.arrivalThresholdMeters = 18,
    this.progressRegressionToleranceMeters = 6,
    this.offRouteThresholdMeters = 30,
    this.offRouteRecoveryMeters = 20,
    this.offRouteConfirmationsRequired = 3,
    this.onRouteConfirmationsRequired = 2,
  });

  final CampusLocationService _locationService;

  final double arrivalThresholdMeters;
  final double progressRegressionToleranceMeters;
  final double offRouteThresholdMeters;
  final double offRouteRecoveryMeters;
  final int offRouteConfirmationsRequired;
  final int onRouteConfirmationsRequired;

  StreamSubscription<CampusLocationResult>? _locationSubscription;

  CampusNavigationSessionStatus status = CampusNavigationSessionStatus.idle;

  CampusLocationStatus? locationError;

  LatLng? currentPosition;
  // Read-only sensor metadata for map presentation; navigation uses the same fix.
  Position? get locationFix => _locationFix;
  Position? _locationFix;
  LatLng? destination;

  List<LatLng> routePoints = const [];
  List<LatLng> traveledPoints = const [];
  List<LatLng> remainingPoints = const [];

  double progressMeters = 0;
  double routeGeometryMeters = 0;
  double distanceFromRouteMeters = 0;
  double distanceToDestinationMeters = double.infinity;

  int remainingDistanceMeters = 0;
  int remainingDurationSeconds = 0;

  NavigationTravelMode get mode => _route?.mode ?? NavigationTravelMode.walk;

  CampusRoute? _route;
  List<double> _cumulativeDistances = const [];
  Position? _driveProjectionFix;
  int? _driveProjectedSegmentIndex;
  // Fresh DRIVE projection, distinct from retained monotonic progress.
  int? get driveProjectedSegmentIndex => _driveProjectedSegmentIndex;

  bool _disposed = false;
  int _arrivalConfirmations = 0;

  bool isOffRoute = false;
  int _offRouteConfirmations = 0;
  int _onRouteConfirmations = 0;

  bool get isNavigating => status == CampusNavigationSessionStatus.navigating;

  bool get isActive =>
      status == CampusNavigationSessionStatus.navigating ||
      status == CampusNavigationSessionStatus.arrived;

  Future<void> start({
    required CampusRoute route,
    required List<LatLng> points,
    required LatLng destination,
  }) async {
    await _cancelLocationSubscription();

    if (_disposed) {
      return;
    }

    if (points.length < 2) {
      status = CampusNavigationSessionStatus.error;
      locationError = CampusLocationStatus.unavailable;
      notifyListeners();
      return;
    }

    _route = route;
    _driveProjectionFix = null;
    _driveProjectedSegmentIndex = null;
    routePoints = List<LatLng>.unmodifiable(points);
    this.destination = destination;

    _cumulativeDistances = _buildCumulativeDistances(routePoints);
    routeGeometryMeters = _cumulativeDistances.last;

    progressMeters = 0;
    distanceFromRouteMeters = 0;
    distanceToDestinationMeters = double.infinity;

    remainingDistanceMeters = route.distanceMeters;
    remainingDurationSeconds = _durationSeconds(route.duration);

    traveledPoints = [routePoints.first];
    remainingPoints = routePoints;

    currentPosition = null;
    _locationFix = null;
    locationError = null;
    _arrivalConfirmations = 0;
    isOffRoute = false;
    _offRouteConfirmations = 0;
    _onRouteConfirmations = 0;

    status = CampusNavigationSessionStatus.navigating;
    notifyListeners();

    _locationSubscription = _locationService.watchNavigationLocation().listen(
      _onLocationResult,
      onError: (_) {
        if (_disposed || status != CampusNavigationSessionStatus.navigating) {
          return;
        }

        locationError = CampusLocationStatus.unavailable;
        status = CampusNavigationSessionStatus.error;
        notifyListeners();
        unawaited(_cancelLocationSubscription());
      },
    );
  }

  Future<void> end() async {
    await _cancelLocationSubscription();

    if (_disposed) {
      return;
    }

    _reset();
    notifyListeners();
  }

  void replaceRoute({
    required CampusRoute route,
    required List<LatLng> points,
    required LatLng destination,
  }) {
    if (_disposed ||
        status != CampusNavigationSessionStatus.navigating ||
        points.length < 2 ||
        route.mode != mode) {
      return;
    }

    _route = route;
    _driveProjectionFix = null;
    _driveProjectedSegmentIndex = null;
    routePoints = List<LatLng>.unmodifiable(points);
    this.destination = destination;

    _cumulativeDistances = _buildCumulativeDistances(routePoints);
    routeGeometryMeters = _cumulativeDistances.last;

    progressMeters = 0;
    distanceFromRouteMeters = 0;
    distanceToDestinationMeters = currentPosition == null
        ? double.infinity
        : _distanceMeters(currentPosition!, destination);

    remainingDistanceMeters = route.distanceMeters;
    remainingDurationSeconds = _durationSeconds(route.duration);

    traveledPoints = [routePoints.first];
    remainingPoints = routePoints;

    isOffRoute = false;
    _offRouteConfirmations = 0;
    _onRouteConfirmations = 0;
    _arrivalConfirmations = 0;

    notifyListeners();
  }

  void _onLocationResult(CampusLocationResult result) {
    if (_disposed || status != CampusNavigationSessionStatus.navigating) {
      return;
    }

    final position = result.position;

    if (result.status != CampusLocationStatus.connected || position == null) {
      locationError = result.status;
      status = CampusNavigationSessionStatus.error;
      notifyListeners();
      unawaited(_cancelLocationSubscription());
      return;
    }

    if (!position.latitude.isFinite ||
        !position.longitude.isFinite ||
        position.latitude.abs() > 90 ||
        position.longitude.abs() > 180) {
      return;
    }

    final current = LatLng(position.latitude, position.longitude);

    if (mode == NavigationTravelMode.drive &&
        _driveProjectionFix != null &&
        !position.timestamp.isAfter(_driveProjectionFix!.timestamp)) {
      return;
    }

    currentPosition = current;
    _locationFix = position;

    final target = destination;
    if (target == null) {
      return;
    }

    distanceToDestinationMeters = _distanceMeters(current, target);

    final nearest = mode == NavigationTravelMode.drive
        ? _continuousDrivePosition(current, position)
        : _nearestRoutePosition(current);
    // The walkable endpoint can differ from the place pin inside a building.
    // Check fresh projected progress as well as physical proximity: a rounded
    // zero or old monotonic progress alone must never complete navigation.
    final nearRouteEnd =
        _distanceMeters(current, routePoints.last) <= arrivalThresholdMeters;
    final inFinalSection =
        routeGeometryMeters - nearest.progressMeters <= arrivalThresholdMeters;
    if (nearRouteEnd && inFinalSection) {
      _arrivalConfirmations++;
    } else {
      _arrivalConfirmations = 0;
    }

    if (_arrivalConfirmations >= 2) {
      progressMeters = routeGeometryMeters;
      remainingDistanceMeters = 0;
      remainingDurationSeconds = 0;
      traveledPoints = routePoints;
      remainingPoints = [routePoints.last];
      isOffRoute = false;
      _offRouteConfirmations = 0;
      _onRouteConfirmations = 0;
      status = CampusNavigationSessionStatus.arrived;
      notifyListeners();
      unawaited(_cancelLocationSubscription());
      return;
    }

    distanceFromRouteMeters = nearest.distanceMeters;
    _updateOffRouteState();

    final candidateProgress = nearest.progressMeters;

    // Ignore meaningful backward jumps caused by normal GPS jitter.
    if ((mode != NavigationTravelMode.drive ||
            nearest.distanceMeters < offRouteThresholdMeters) &&
        candidateProgress + progressRegressionToleranceMeters >=
            progressMeters) {
      if (candidateProgress > progressMeters) {
        progressMeters = candidateProgress;
        _updateRouteSplit(nearest);
      }
    }

    _updateRemainingEstimate();

    notifyListeners();
  }

  void _updateOffRouteState() {
    if (distanceFromRouteMeters >= offRouteThresholdMeters) {
      _offRouteConfirmations++;
      _onRouteConfirmations = 0;

      if (_offRouteConfirmations >= offRouteConfirmationsRequired) {
        isOffRoute = true;
      }

      return;
    }

    if (distanceFromRouteMeters <= offRouteRecoveryMeters) {
      _onRouteConfirmations++;
      _offRouteConfirmations = 0;

      if (_onRouteConfirmations >= onRouteConfirmationsRequired) {
        isOffRoute = false;
      }

      return;
    }

    // In the hysteresis band, keep the current state and counters unchanged.
  }

  void _updateRemainingEstimate() {
    final route = _route;

    if (route == null ||
        routeGeometryMeters <= 0 ||
        !routeGeometryMeters.isFinite) {
      return;
    }

    final fraction = (progressMeters / routeGeometryMeters).clamp(0.0, 1.0);

    final remainingFraction = 1.0 - fraction;

    remainingDistanceMeters = (route.distanceMeters * remainingFraction)
        .round();

    final totalDuration = _durationSeconds(route.duration);

    remainingDurationSeconds = (totalDuration * remainingFraction).round();
  }

  void _updateRouteSplit(_NearestRoutePosition nearest) {
    final segmentIndex = nearest.segmentIndex;
    final projected = nearest.projectedPoint;

    traveledPoints = [...routePoints.take(segmentIndex + 1), projected];

    remainingPoints = [projected, ...routePoints.skip(segmentIndex + 1)];
  }

  _NearestRoutePosition _nearestRoutePosition(LatLng point) {
    var best = _NearestRoutePosition(
      segmentIndex: 0,
      projectedPoint: routePoints.first,
      progressMeters: 0,
      distanceMeters: double.infinity,
    );

    for (var i = 0; i < routePoints.length - 1; i++) {
      final start = routePoints[i];
      final end = routePoints[i + 1];

      final projection = _projectToSegment(
        point: point,
        start: start,
        end: end,
      );

      if (projection.distanceMeters < best.distanceMeters) {
        final segmentLength =
            _cumulativeDistances[i + 1] - _cumulativeDistances[i];

        best = _NearestRoutePosition(
          segmentIndex: i,
          projectedPoint: projection.projectedPoint,
          progressMeters:
              _cumulativeDistances[i] + (segmentLength * projection.t),
          distanceMeters: projection.distanceMeters,
        );
      }
    }

    return best;
  }

  // DRIVE must follow the ordered polyline, including at crossings/parallel
  // roads. WALK retains its existing projection. Limit forward candidates by
  // observed movement, then prefer the earlier leg when GPS cannot distinguish
  // it from a later leg. Clip projections to the window, not the GPS position.
  _NearestRoutePosition _continuousDrivePosition(LatLng point, Position fix) {
    final previous = _driveProjectionFix;
    final origin = previous == null
        ? routePoints.first
        : LatLng(previous.latitude, previous.longitude);
    final displacement = _distanceMeters(origin, point);
    final seconds = previous == null
        ? 0.0
        : math.max(
            0.0,
            fix.timestamp.difference(previous.timestamp).inMilliseconds / 1000,
          );
    final speed = fix.speed.isFinite ? math.max(0.0, fix.speed) : 0.0;
    final uncertainty = fix.accuracy.isFinite
        ? fix.accuracy.clamp(
            progressRegressionToleranceMeters,
            offRouteRecoveryMeters,
          )
        : progressRegressionToleranceMeters;
    final lower = math.max(
      0.0,
      progressMeters - progressRegressionToleranceMeters,
    );
    final upper = math.min(
      routeGeometryMeters,
      progressMeters +
          math.max(displacement * 2, speed * seconds) +
          uncertainty,
    );
    final candidates = <_NearestRoutePosition>[];
    for (var i = 0; i < routePoints.length - 1; i++) {
      final startProgress = _cumulativeDistances[i];
      final endProgress = _cumulativeDistances[i + 1];
      if (endProgress < lower || startProgress > upper) continue;
      final length = endProgress - startProgress;
      if (length <= 0) continue;
      final start = routePoints[i], end = routePoints[i + 1];
      final projection = _projectToSegment(
        point: point,
        start: start,
        end: end,
      );
      final t = projection.t.clamp(
        ((lower - startProgress) / length).clamp(0.0, 1.0),
        ((upper - startProgress) / length).clamp(0.0, 1.0),
      );
      final projected = LatLng(
        start.latitude + (end.latitude - start.latitude) * t,
        start.longitude + (end.longitude - start.longitude) * t,
      );
      candidates.add(
        _NearestRoutePosition(
          segmentIndex: i,
          projectedPoint: projected,
          progressMeters: startProgress + length * t,
          distanceMeters: _distanceMeters(point, projected),
        ),
      );
    }
    _driveProjectionFix = fix;
    if (candidates.isEmpty) return _nearestRoutePosition(point);
    final closestDistance = candidates.fold<double>(
      double.infinity,
      (best, candidate) => math.min(best, candidate.distanceMeters),
    );
    final selected = candidates.firstWhere(
      (candidate) => candidate.distanceMeters <= closestDistance + uncertainty,
    );
    _driveProjectedSegmentIndex = selected.segmentIndex;
    return selected;
  }

  _SegmentProjection _projectToSegment({
    required LatLng point,
    required LatLng start,
    required LatLng end,
  }) {
    const metersPerDegreeLatitude = 111320.0;

    final referenceLatitude =
        (point.latitude + start.latitude + end.latitude) / 3;

    final metersPerDegreeLongitude =
        metersPerDegreeLatitude * math.cos(referenceLatitude * math.pi / 180);

    final ax = (start.longitude - point.longitude) * metersPerDegreeLongitude;
    final ay = (start.latitude - point.latitude) * metersPerDegreeLatitude;

    final bx = (end.longitude - point.longitude) * metersPerDegreeLongitude;
    final by = (end.latitude - point.latitude) * metersPerDegreeLatitude;

    final vx = bx - ax;
    final vy = by - ay;

    final lengthSquared = (vx * vx) + (vy * vy);

    double t;

    if (lengthSquared <= 0) {
      t = 0;
    } else {
      t = (-(ax * vx + ay * vy) / lengthSquared).clamp(0.0, 1.0);
    }

    final projectedX = ax + (vx * t);
    final projectedY = ay + (vy * t);

    final projectedPoint = LatLng(
      start.latitude + ((end.latitude - start.latitude) * t),
      start.longitude + ((end.longitude - start.longitude) * t),
    );

    return _SegmentProjection(
      projectedPoint: projectedPoint,
      t: t,
      distanceMeters: math.sqrt(
        (projectedX * projectedX) + (projectedY * projectedY),
      ),
    );
  }

  List<double> _buildCumulativeDistances(List<LatLng> points) {
    final result = <double>[0];
    var total = 0.0;

    for (var i = 0; i < points.length - 1; i++) {
      total += _distanceMeters(points[i], points[i + 1]);

      result.add(total);
    }

    return List<double>.unmodifiable(result);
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

  int _durationSeconds(String duration) {
    final match = RegExp(r'^(\d+(?:\.\d{1,9})?)s$').firstMatch(duration);

    final seconds = double.tryParse(match?.group(1) ?? '');

    if (seconds == null || !seconds.isFinite || seconds < 0) {
      return 0;
    }

    return seconds.round();
  }

  Future<void> _cancelLocationSubscription() async {
    final subscription = _locationSubscription;
    _locationSubscription = null;

    if (subscription != null) {
      await subscription.cancel();
    }
  }

  void _reset() {
    status = CampusNavigationSessionStatus.idle;
    locationError = null;

    currentPosition = null;
    _locationFix = null;
    destination = null;

    routePoints = const [];
    traveledPoints = const [];
    remainingPoints = const [];

    progressMeters = 0;
    routeGeometryMeters = 0;
    distanceFromRouteMeters = 0;
    distanceToDestinationMeters = double.infinity;

    remainingDistanceMeters = 0;
    remainingDurationSeconds = 0;

    _route = null;
    _driveProjectionFix = null;
    _driveProjectedSegmentIndex = null;
    _cumulativeDistances = const [];
    _arrivalConfirmations = 0;
    isOffRoute = false;
    _offRouteConfirmations = 0;
    _onRouteConfirmations = 0;
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_cancelLocationSubscription());
    super.dispose();
  }
}

class _NearestRoutePosition {
  const _NearestRoutePosition({
    required this.segmentIndex,
    required this.projectedPoint,
    required this.progressMeters,
    required this.distanceMeters,
  });

  final int segmentIndex;
  final LatLng projectedPoint;
  final double progressMeters;
  final double distanceMeters;
}

class _SegmentProjection {
  const _SegmentProjection({
    required this.projectedPoint,
    required this.t,
    required this.distanceMeters,
  });

  final LatLng projectedPoint;
  final double t;
  final double distanceMeters;
}
