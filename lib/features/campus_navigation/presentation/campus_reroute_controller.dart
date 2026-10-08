import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../data/campus_polyline_decoder.dart';
import '../data/campus_route.dart';
import '../data/campus_route_service.dart';
import 'campus_navigation_session_controller.dart';

typedef CampusRerouteRequest =
    Future<CampusRoute> Function({
      required double originLatitude,
      required double originLongitude,
      required double destinationLatitude,
      required double destinationLongitude,
    });

enum CampusRerouteStatus { idle, requesting, success, error }

class CampusRerouteController extends ChangeNotifier {
  CampusRerouteController(
    this._session,
    this._requestRoute, {
    this.cooldown = const Duration(seconds: 30),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    _session.addListener(_onSessionChanged);
  }

  final CampusNavigationSessionController _session;
  final CampusRerouteRequest _requestRoute;
  final DateTime Function() _now;

  final Duration cooldown;

  CampusRerouteStatus status = CampusRerouteStatus.idle;
  DateTime? lastAttemptAt;
  CampusRouteError? failure;

  bool _requestInFlight = false;
  NavigationTravelMode? _inFlightMode;
  Timer? _driveRetryTimer;
  bool _driveAutoRetryUsed = false;
  bool _disposed = false;

  bool get isRequesting => status == CampusRerouteStatus.requesting;

  Duration get _cooldownRemaining {
    final last = lastAttemptAt;
    if (last == null) return Duration.zero;
    final remaining = cooldown - _now().difference(last);
    return remaining > Duration.zero ? remaining : Duration.zero;
  }

  bool get _driveOffRoute =>
      !_disposed &&
      _session.mode == NavigationTravelMode.drive &&
      _session.isNavigating &&
      _session.isOffRoute;

  bool get canRetry =>
      _driveOffRoute &&
      !_requestInFlight &&
      status == CampusRerouteStatus.error &&
      _cooldownRemaining == Duration.zero;

  bool get waitingForCooldown =>
      _driveOffRoute && !_requestInFlight && _cooldownRemaining > Duration.zero;

  Future<void> retry() async {
    if (!canRetry) return;
    _cancelDriveRetry();
    await _attemptReroute();
  }

  void _cancelDriveRetry() {
    _driveRetryTimer?.cancel();
    _driveRetryTimer = null;
  }

  void _scheduleDriveRetry() {
    if (!_driveOffRoute || _requestInFlight || _driveRetryTimer != null) {
      return;
    }
    final delay = _cooldownRemaining;
    final failed = status == CampusRerouteStatus.error;
    if (failed && _driveAutoRetryUsed && delay == Duration.zero) return;
    // GPS is distance-filtered: a stopped driver may receive no new fixes.
    // Retry one failure automatically, then expose manual retry after cooldown.
    _driveRetryTimer = Timer(delay, () {
      _driveRetryTimer = null;
      if (!_driveOffRoute || _requestInFlight) return;
      if (status == CampusRerouteStatus.error) {
        if (_driveAutoRetryUsed) {
          notifyListeners(); // Enable retry without needing another GPS fix.
          return;
        }
        _driveAutoRetryUsed = true;
      }
      unawaited(_attemptReroute());
    });
  }

  void _onSessionChanged() {
    if (_disposed) {
      return;
    }

    if (!_session.isNavigating) {
      _resetForInactiveSession();
      return;
    }

    if (!_session.isOffRoute) {
      _cancelDriveRetry();
      _driveAutoRetryUsed = false;
      if (!_requestInFlight &&
          status != CampusRerouteStatus.idle &&
          status != CampusRerouteStatus.success) {
        status = CampusRerouteStatus.idle;
        notifyListeners();
      }
      return;
    }

    if (_session.mode == NavigationTravelMode.drive &&
        status == CampusRerouteStatus.error) {
      _scheduleDriveRetry();
      return;
    }

    unawaited(_attemptReroute());
  }

  Future<void> _attemptReroute() async {
    if (_disposed ||
        _requestInFlight ||
        !_session.isNavigating ||
        !_session.isOffRoute) {
      return;
    }

    final origin = _session.currentPosition;
    final destination = _session.destination;

    if (origin == null || destination == null) {
      return;
    }

    final now = _now();
    final lastAttempt = lastAttemptAt;

    if (lastAttempt != null && now.difference(lastAttempt) < cooldown) {
      _scheduleDriveRetry();
      if (_driveOffRoute) notifyListeners();
      return;
    }

    final requestMode = _session.mode;
    final requestPoints = _session.routePoints;
    _cancelDriveRetry();
    _requestInFlight = true;
    _inFlightMode = requestMode;
    lastAttemptAt = now;
    failure = null;
    status = CampusRerouteStatus.requesting;
    notifyListeners();

    try {
      final route = await _requestRoute(
        originLatitude: origin.latitude,
        originLongitude: origin.longitude,
        destinationLatitude: destination.latitude,
        destinationLongitude: destination.longitude,
      );

      if (_disposed) {
        return;
      }

      if (!_session.isNavigating ||
          !_session.isOffRoute ||
          !_sameDestination(_session.destination, destination) ||
          (requestMode == NavigationTravelMode.drive &&
              (_session.mode != requestMode ||
                  !identical(_session.routePoints, requestPoints)))) {
        status = CampusRerouteStatus.idle;
        return;
      }

      // replaceRoute rejects a mode mismatch; never report a no-op as success.
      if (requestMode == NavigationTravelMode.drive &&
          route.mode != requestMode) {
        throw const CampusRouteException(CampusRouteError.invalidResponse);
      }

      final points = decodeCampusPolyline(route.encodedPolyline);

      if (points.length < 2) {
        throw const FormatException('Invalid reroute geometry');
      }

      _session.replaceRoute(
        route: route,
        points: points,
        destination: destination,
      );

      status = CampusRerouteStatus.success;
    } catch (error) {
      if (!_disposed &&
          requestMode == NavigationTravelMode.drive &&
          (!_session.isNavigating ||
              !_session.isOffRoute ||
              _session.mode != requestMode ||
              !_sameDestination(_session.destination, destination) ||
              !identical(_session.routePoints, requestPoints))) {
        status = CampusRerouteStatus.idle;
      } else if (!_disposed &&
          _session.isNavigating &&
          (requestMode != NavigationTravelMode.drive ||
              (_session.mode == requestMode &&
                  identical(_session.routePoints, requestPoints)))) {
        if (requestMode == NavigationTravelMode.drive) {
          failure = error is CampusRouteException
              ? error.error
              : error is FormatException
              ? CampusRouteError.invalidResponse
              : CampusRouteError.unavailable;
        }
        status = CampusRerouteStatus.error;
      }
    } finally {
      _requestInFlight = false;
      _inFlightMode = null;

      if (!_disposed) {
        if (_driveOffRoute && status == CampusRerouteStatus.idle) {
          _onSessionChanged();
        } else if (_driveOffRoute && status == CampusRerouteStatus.error) {
          _scheduleDriveRetry();
        }
        notifyListeners();
      }
    }
  }

  bool _sameDestination(LatLng? current, LatLng expected) {
    if (current == null) {
      return false;
    }

    return current.latitude == expected.latitude &&
        current.longitude == expected.longitude;
  }

  void _resetForInactiveSession() {
    final changed = status != CampusRerouteStatus.idle || lastAttemptAt != null;

    status = CampusRerouteStatus.idle;
    lastAttemptAt = null;
    failure = null;
    _cancelDriveRetry();
    _driveAutoRetryUsed = false;
    // An old DRIVE transport must finish before another request can start.
    if (_inFlightMode != NavigationTravelMode.drive) _requestInFlight = false;

    if (changed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelDriveRetry();
    _session.removeListener(_onSessionChanged);
    super.dispose();
  }
}
