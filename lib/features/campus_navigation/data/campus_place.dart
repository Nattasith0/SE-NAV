class CampusPlace {
  const CampusPlace({
    required this.placeId,
    required this.name,
    required this.formattedAddress,
    required this.latitude,
    required this.longitude,
    this.attributions = const [],
  });

  final String placeId;
  final String name;
  final String formattedAddress;
  final double latitude;
  final double longitude;
  final List<String> attributions;

  factory CampusPlace.fromMap(Map<Object?, Object?> map) {
    final id = map['placeId'];
    final lat = map['latitude'];
    final lng = map['longitude'];
    if (id is! String ||
        id.trim().isEmpty ||
        lat is! num ||
        lng is! num ||
        !lat.isFinite ||
        !lng.isFinite ||
        lat.abs() > 90 ||
        lng.abs() > 180) {
      throw const FormatException('Invalid place location');
    }
    return CampusPlace(
      placeId: id,
      name: map['name'] as String? ?? '',
      formattedAddress: map['formattedAddress'] as String? ?? '',
      latitude: lat.toDouble(),
      longitude: lng.toDouble(),
      attributions: List<String>.unmodifiable(
        (map['attributions'] as List<Object?>? ?? []).cast<String>(),
      ),
    );
  }
}
