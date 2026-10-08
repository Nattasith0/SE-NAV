class NavigationEdge {
  final String id;
  final String fromNodeId;
  final String toNodeId;
  final String edgeType;

  /// ระยะจริงเป็นเมตร
  /// ตอนนี้ยังเป็น null จนกว่าจะ Field Survey
  final double? distanceMeters;

  final bool bidirectional;
  final String measurementNote;

  const NavigationEdge({
    required this.id,
    required this.fromNodeId,
    required this.toNodeId,
    required this.edgeType,
    required this.distanceMeters,
    required this.bidirectional,
    required this.measurementNote,
  });

  String? getNeighbor(String nodeId) {
    if (nodeId == fromNodeId) {
      return toNodeId;
    }

    if (bidirectional && nodeId == toNodeId) {
      return fromNodeId;
    }

    return null;
  }
}