import 'package:flutter/foundation.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../data/campus_place.dart';
import '../data/campus_polyline_decoder.dart';
import '../data/campus_route.dart';
import '../data/campus_route_service.dart';
import 'campus_route_preview_format.dart';

enum CampusRoutePreviewStatus { idle, loading, success, error }

/// Screen-owned preview only. Explicit events call load; no location stream.
class CampusRoutePreviewController extends ChangeNotifier {
  CampusRoutePreviewController(this.service);
  final CampusRouteService service;
  var _revision = 0;
  var _disposed = false;
  CampusRoutePreviewStatus status = CampusRoutePreviewStatus.idle;
  CampusRoute? route;
  List<LatLng> points = const [];
  CampusRouteError? error;

  void clear() {
    if (_disposed) return;
    _revision++;
    route = null;
    points = const [];
    error = null;
    status = CampusRoutePreviewStatus.idle;
    notifyListeners();
  }

  Future<void> load({
    LatLng? origin,
    CampusPlace? destination,
    NavigationTravelMode mode = NavigationTravelMode.walk,
  }) async {
    if (_disposed) return;
    clear();
    if (origin == null || destination == null) return;
    final revision = _revision;
    status = CampusRoutePreviewStatus.loading;
    notifyListeners();
    try {
      final response = await service.fetchRoute(
        mode: mode,
        originLatitude: origin.latitude,
        originLongitude: origin.longitude,
        destinationLatitude: destination.latitude,
        destinationLongitude: destination.longitude,
      );
      if (_disposed || revision != _revision) return;
      formatCampusWalkingTime(response.duration);
      final decoded = decodeCampusPolyline(response.encodedPolyline);

      if (decoded.length < 2) {
        throw const FormatException('Invalid route geometry');
      }

      points = decoded;
      route = response;
      status = CampusRoutePreviewStatus.success;
    } catch (failure) {
      if (_disposed || revision != _revision) return;
      route = null;
      points = const [];
      error = failure is CampusRouteException
          ? failure.error
          : CampusRouteError.invalidResponse;
      status = CampusRoutePreviewStatus.error;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _revision++;
    super.dispose();
  }
}
