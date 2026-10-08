import 'dart:io';
import 'package:geolocator/geolocator.dart';

// Created only by the experiment screen; no listeners or permission requests
// are started by constructing this object or importing this library.
class ExperimentLocationSource {
  const ExperimentLocationSource();
  bool get supported => Platform.isAndroid;
  Future<bool> servicesEnabled() => Geolocator.isLocationServiceEnabled();
  Future<LocationPermission> checkPermission() => Geolocator.checkPermission();
  Future<LocationPermission> requestPermission() =>
      Geolocator.requestPermission();
  Stream<Position> positions() => Geolocator.getPositionStream(
    locationSettings: AndroidSettings(
      accuracy: LocationAccuracy.best,
      distanceFilter: 0,
      intervalDuration: const Duration(seconds: 1),
      forceLocationManager: false,
    ),
  );
  Stream<ServiceStatus> services() => Geolocator.getServiceStatusStream();
}
