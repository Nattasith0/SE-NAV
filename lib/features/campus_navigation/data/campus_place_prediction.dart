class CampusPlacePrediction {
  const CampusPlacePrediction({
    required this.placeId,
    required this.primaryText,
    required this.secondaryText,
    required this.fullText,
  });

  final String placeId;
  final String primaryText;
  final String secondaryText;
  final String fullText;

  factory CampusPlacePrediction.fromMap(Map<Object?, Object?> map) {
    final id = map['placeId'];
    final primary = map['primaryText'];
    if (id is! String || id.trim().isEmpty || primary is! String) {
      throw const FormatException('Invalid place prediction');
    }
    return CampusPlacePrediction(
      placeId: id,
      primaryText: primary,
      secondaryText: map['secondaryText'] as String? ?? '',
      fullText: map['fullText'] as String? ?? primary,
    );
  }
}
