import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import 'campus_ar_route_turn_detector.dart';
import 'campus_ar_turn_guidance_resolver.dart';
import 'campus_navigation_session_controller.dart';

enum DriveMapState { following, exploring, recenter }

/// DRIVE presentation only: consumes session progress, never projects or routes.
class DriveNavigationController extends ChangeNotifier {
  DriveNavigationController(
    this.session, {
    Stream<double?>? compassStream,
    DateTime Function()? now,
  }) : _compass =
           compassStream ??
           FlutterCompass.events?.map((event) => event.heading) ??
           const Stream.empty(),
       _now = now ?? DateTime.now {
    session.addListener(_update);
    _update();
  }

  final CampusNavigationSessionController session;
  final Stream<double?> _compass;
  final DateTime Function() _now;
  final _detector = const CampusArRouteTurnDetector();
  StreamSubscription<double?>? _subscription;
  List<LatLng>? _route;
  List<CampusArRouteTurnCandidate> _turns = const [];
  int _turnIndex = 0, _passedFixes = 0;
  DateTime? _lastTurnFix;
  double? _compassHeading;
  double? bearing;
  CampusArUpcomingTurn? nextTurn;
  DriveMapState mapState = DriveMapState.following;
  bool _paused = false;
  bool _disposed = false;

  void setPaused(bool paused) {
    _paused = paused;
    if (paused) _compassHeading = null;
    _update();
  }

  void explore() {
    if (mapState == DriveMapState.exploring) return;
    mapState = DriveMapState.exploring;
    notifyListeners();
  }

  void recenter() {
    mapState = DriveMapState.recenter;
    notifyListeners();
  }

  void completeRecenter() {
    // A gesture during an in-flight animation wins over its completion.
    if (mapState != DriveMapState.recenter) return;
    mapState = DriveMapState.following;
    notifyListeners();
  }

  void _update() {
    if (_disposed) return;
    if (!identical(_route, session.routePoints)) {
      _route = session.routePoints;
      _turns = _detector.detectTurns(session.routePoints);
      _turnIndex = 0;
      _passedFixes = 0;
      _lastTurnFix = null;
    }
    nextTurn = null;
    if (session.isNavigating && !session.isOffRoute) {
      if (_turnIndex < _turns.length) {
        final turn = _turns[_turnIndex];
        final fix = session.locationFix;
        // Scalar progress alone cannot prove passage at an intersection.
        // Count distinct GPS fixes, never compass events or widget rebuilds.
        if (fix != null && fix.timestamp != _lastTurnFix) {
          _lastTurnFix = fix.timestamp;
          _passedFixes = _hasPassed(turn) ? _passedFixes + 1 : 0;
          if (_passedFixes >= 2) {
            _turnIndex++;
            _passedFixes = 0;
          }
        }
      }
      if (_turnIndex < _turns.length) {
        final turn = _turns[_turnIndex];
        nextTurn = CampusArUpcomingTurn(
          candidate: turn,
          distanceToTurnMeters: math.max(
            0,
            turn.routeProgressMeters - session.progressMeters,
          ),
        );
      }
    } else {
      _passedFixes = 0;
    }
    if (session.isNavigating && !_paused) {
      _subscription ??= _compass.listen(
        (heading) {
          if (heading != null && heading.isFinite) {
            _compassHeading = (heading % 360 + 360) % 360;
            if (_updateBearing()) notifyListeners();
          }
        },
        onError: (Object _) {
          _compassHeading = null;
        },
      );
      _updateBearing();
    } else {
      unawaited(_subscription?.cancel());
      _subscription = null;
    }
    notifyListeners();
  }

  bool _hasPassed(CampusArRouteTurnCandidate turn) {
    final position = session.currentPosition;
    if (position == null ||
        session.progressMeters <=
            turn.routeProgressMeters +
                session.progressRegressionToleranceMeters) {
      return false;
    }
    final direction = _detector.bearingDegrees(turn.position, position);
    if (direction == null) return false;
    final afterAngle = _detector
        .signedTurnDegrees(turn.afterBearingDegrees, direction)
        .abs();
    final beforeAngle = _detector
        .signedTurnDegrees(turn.beforeBearingDegrees, direction)
        .abs();
    final fix = session.locationFix;
    final margin = fix != null && fix.accuracy.isFinite
        ? fix.accuracy.clamp(
            session.progressRegressionToleranceMeters,
            session.offRouteRecoveryMeters,
          )
        : session.progressRegressionToleranceMeters;
    // Sparse fixes may already be beyond a second bend. In that case the
    // fresh, continuity-checked segment proves passage; the straight outgoing
    // bearing at the old turn no longer describes the vehicle's position.
    final segment = session.driveProjectedSegmentIndex;
    if (segment != null &&
        segment > turn.vertexIndex &&
        session.distanceFromRouteMeters <= margin) {
      return true;
    }
    final outgoingDistance =
        _detector.distanceMeters(turn.position, position) *
        math.cos(afterAngle * math.pi / 180);
    return afterAngle < beforeAngle && outgoingDistance > margin;
  }

  bool _updateBearing() {
    final fix = session.locationFix;
    final age = fix == null ? null : _now().difference(fix.timestamp);
    // These gates affect map orientation only, never navigation thresholds.
    final courseUsable =
        fix != null &&
        age != null &&
        age >= Duration.zero &&
        age <= const Duration(seconds: 10) &&
        fix.speed.isFinite &&
        fix.speed >= 1.5 &&
        fix.heading.isFinite &&
        fix.heading >= 0 &&
        fix.heading < 360;
    final heading = courseUsable ? fix.heading : _compassHeading;
    if (heading == null) return false; // Keep last bearing; otherwise north-up.
    final previous = bearing;
    final delta = previous == null
        ? 0.0
        : (heading - previous + 540) % 360 - 180;
    if (previous != null && delta.abs() <= 1.5) return false;
    bearing = previous == null
        ? heading
        : (previous + delta * 0.28 + 360) % 360;
    return true;
  }

  /// Aim ahead of the vehicle so its marker sits below the viewport centre.
  /// This is camera framing, not a guidance target or navigation calculation.
  static LatLng cameraTarget(
    LatLng position,
    double bearing, {
    double aheadMeters = 60,
  }) {
    final distance = aheadMeters / 6371000;
    final lat = position.latitude * math.pi / 180;
    final lon = position.longitude * math.pi / 180;
    final angle = bearing * math.pi / 180;
    final targetLat = math.asin(
      math.sin(lat) * math.cos(distance) +
          math.cos(lat) * math.sin(distance) * math.cos(angle),
    );
    final targetLon =
        lon +
        math.atan2(
          math.sin(angle) * math.sin(distance) * math.cos(lat),
          math.cos(distance) - math.sin(lat) * math.sin(targetLat),
        );
    return LatLng(
      targetLat * 180 / math.pi,
      (targetLon * 180 / math.pi + 540) % 360 - 180,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    session.removeListener(_update);
    unawaited(_subscription?.cancel());
    super.dispose();
  }
}
