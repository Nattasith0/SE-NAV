import 'dart:collection';

import 'package:se_nav_ar/features/navigation/models/navigation_edge.dart';
import 'package:se_nav_ar/features/navigation/models/navigation_route.dart';

class TopologyRouteEngine {
  final List<NavigationEdge> edges;

  const TopologyRouteEngine({
    required this.edges,
  });

  NavigationRoute? findRoute({
    required String startNodeId,
    required String destinationNodeId,
  }) {
    if (startNodeId == destinationNodeId) {
      return NavigationRoute(
        startNodeId: startNodeId,
        destinationNodeId: destinationNodeId,
        nodeIds: [
          startNodeId,
        ],
      );
    }

    final queue = Queue<String>();

    final visited = <String>{
      startNodeId,
    };

    final previous = <String, String?>{
      startNodeId: null,
    };

    queue.add(startNodeId);

    while (queue.isNotEmpty) {
      final currentNodeId =
      queue.removeFirst();

      final neighbors =
      _getNeighbors(currentNodeId);

      for (final neighborNodeId in neighbors) {
        if (visited.contains(neighborNodeId)) {
          continue;
        }

        visited.add(neighborNodeId);

        previous[neighborNodeId] =
            currentNodeId;

        if (neighborNodeId ==
            destinationNodeId) {
          final routeNodes =
          _buildRoute(
            startNodeId: startNodeId,
            destinationNodeId:
            destinationNodeId,
            previous: previous,
          );

          if (routeNodes == null) {
            return null;
          }

          return NavigationRoute(
            startNodeId: startNodeId,
            destinationNodeId:
            destinationNodeId,
            nodeIds: routeNodes,
          );
        }

        queue.add(neighborNodeId);
      }
    }

    return null;
  }

  List<String> _getNeighbors(
      String nodeId,
      ) {
    final neighbors = <String>[];

    for (final edge in edges) {
      final neighbor =
      edge.getNeighbor(nodeId);

      if (neighbor != null) {
        neighbors.add(neighbor);
      }
    }

    return neighbors;
  }

  List<String>? _buildRoute({
    required String startNodeId,
    required String destinationNodeId,
    required Map<String, String?>
    previous,
  }) {
    final reversedRoute = <String>[
      destinationNodeId,
    ];

    String currentNodeId =
        destinationNodeId;

    while (currentNodeId !=
        startNodeId) {
      final previousNode =
      previous[currentNodeId];

      if (previousNode == null) {
        return null;
      }

      reversedRoute.add(
        previousNode,
      );

      currentNodeId = previousNode;
    }

    return reversedRoute.reversed
        .toList(
      growable: false,
    );
  }
}