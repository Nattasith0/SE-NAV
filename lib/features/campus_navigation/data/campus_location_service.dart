import 'dart:async';

import 'package:geolocator/geolocator.dart';

enum CampusLocationStatus { connected, servicesDisabled, denied, unavailable }

class CampusLocationResult {
  const CampusLocationResult(this.status, {this.position});

  final CampusLocationStatus status;
  final Position? position;
}

class CampusLocationService {
  Future<CampusLocationResult> getCurrentLocation() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return const CampusLocationResult(
          CampusLocationStatus.servicesDisabled,
        );
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }

      if (permission != LocationPermission.whileInUse &&
          permission != LocationPermission.always) {
        return const CampusLocationResult(CampusLocationStatus.denied);
      }

      // Android uses Fused Location by default; no background service/stream.
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 20),
        ),
      );

      return CampusLocationResult(
        CampusLocationStatus.connected,
        position: position,
      );
    } on LocationServiceDisabledException {
      return const CampusLocationResult(CampusLocationStatus.servicesDisabled);
    } on PermissionDeniedException {
      return const CampusLocationResult(CampusLocationStatus.denied);
    } on TimeoutException {
      return const CampusLocationResult(CampusLocationStatus.unavailable);
    } catch (_) {
      return const CampusLocationResult(CampusLocationStatus.unavailable);
    }
  }

  Stream<CampusLocationResult> watchNavigationLocation() async* {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        yield const CampusLocationResult(CampusLocationStatus.servicesDisabled);
        return;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }

      if (permission != LocationPermission.whileInUse &&
          permission != LocationPermission.always) {
        yield const CampusLocationResult(CampusLocationStatus.denied);
        return;
      }

      const settings = LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 3,
      );

      await for (final position in Geolocator.getPositionStream(
        locationSettings: settings,
      )) {
        yield CampusLocationResult(
          CampusLocationStatus.connected,
          position: position,
        );
      }
    } on LocationServiceDisabledException {
      yield const CampusLocationResult(CampusLocationStatus.servicesDisabled);
    } on PermissionDeniedException {
      yield const CampusLocationResult(CampusLocationStatus.denied);
    } catch (_) {
      yield const CampusLocationResult(CampusLocationStatus.unavailable);
    }
  }
}
