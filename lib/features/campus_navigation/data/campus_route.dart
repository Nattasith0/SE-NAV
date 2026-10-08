enum NavigationTravelMode {
  walk,
  drive;

  String get label => this == walk ? 'เดิน' : 'ขับรถ';
}

/// In-memory Compute Routes response. No decoding or persistent route cache.
class CampusRoute {
  const CampusRoute._(
    this.distanceMeters,
    this.duration,
    this.encodedPolyline,
    this.mode,
  );

  final NavigationTravelMode mode;
  final int distanceMeters;
  final String duration;
  final String encodedPolyline;

  factory CampusRoute.fromMap(
    Map<Object?, Object?> data, {
    NavigationTravelMode mode = NavigationTravelMode.walk,
  }) {
    final distance = data['distanceMeters'];
    final duration = data['duration'];
    final polyline = data['encodedPolyline'];
    if (distance is! int ||
        distance < 0 ||
        duration is! String ||
        !RegExp(r'^\d+(?:\.\d{1,9})?s$').hasMatch(duration) ||
        polyline is! String ||
        polyline.trim().isEmpty) {
      throw const FormatException('Invalid route response');
    }
    return CampusRoute._(distance, duration, polyline, mode);
  }
}
