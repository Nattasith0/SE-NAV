class NavigationRoute {
  final String startNodeId;
  final String destinationNodeId;
  final List<String> nodeIds;

  const NavigationRoute({
    required this.startNodeId,
    required this.destinationNodeId,
    required this.nodeIds,
  });

  int get edgeCount {
    if (nodeIds.length <= 1) {
      return 0;
    }

    return nodeIds.length - 1;
  }

  bool get isEmpty {
    return nodeIds.isEmpty;
  }
}