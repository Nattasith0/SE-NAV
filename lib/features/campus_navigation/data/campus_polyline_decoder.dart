import 'package:google_maps_flutter/google_maps_flutter.dart';

/// Google encoded polyline, precision 1e5; never returns partial geometry.
List<LatLng> decodeCampusPolyline(String encoded) {
  if (encoded.isEmpty) throw const FormatException('Invalid route geometry');
  var index = 0;
  var latitude = 0;
  var longitude = 0;
  int component() {
    var value = 0;
    for (var shift = 0; shift <= 30; shift += 5) {
      if (index >= encoded.length) {
        throw const FormatException('Invalid route geometry');
      }
      final byte = encoded.codeUnitAt(index++) - 63;
      if (byte < 0 || byte > 63) {
        throw const FormatException('Invalid route geometry');
      }
      value |= (byte & 31) << shift;
      if (byte < 32) return (value & 1) == 0 ? value >> 1 : ~(value >> 1);
    }
    throw const FormatException('Invalid route geometry');
  }

  final points = <LatLng>[];
  while (index < encoded.length) {
    latitude += component();
    longitude += component();
    // Validate before LatLng can silently clamp or wrap corrupt coordinates.
    if (latitude.abs() > 9000000 || longitude.abs() > 18000000) {
      throw const FormatException('Invalid route geometry');
    }
    points.add(LatLng(latitude / 1e5, longitude / 1e5));
  }
  return List.unmodifiable(points);
}
