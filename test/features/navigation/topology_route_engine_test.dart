import 'package:flutter_test/flutter_test.dart';
import 'package:se_nav_ar/features/navigation/data/floor4_edges.dart';
import 'package:se_nav_ar/features/navigation/services/topology_route_engine.dart';

void main() {
  const engine = TopologyRouteEngine(edges: floor4Edges);
  group('Topology used by GPS Localization Test', () {
    test('N1 to N8 follows the main corridor', () {
      expect(
        engine.findRoute(startNodeId: 'N1', destinationNodeId: 'N8')?.nodeIds,
        ['N1', 'N2', 'N3', 'N4', 'N5', 'N6', 'N7', 'N8'],
      );
    });
    test('N1 to N12 follows the side corridor', () {
      expect(
        engine.findRoute(startNodeId: 'N1', destinationNodeId: 'N12')?.nodeIds,
        ['N1', 'N2', 'N3', 'N4', 'N5', 'N6', 'N9', 'N10', 'N11', 'N12'],
      );
    });
    test('corridor edges allow returning to N1', () {
      expect(
        engine.findRoute(startNodeId: 'N8', destinationNodeId: 'N1')?.nodeIds,
        ['N8', 'N7', 'N6', 'N5', 'N4', 'N3', 'N2', 'N1'],
      );
    });
    test('unknown destination returns no route', () {
      expect(
        engine.findRoute(startNodeId: 'N1', destinationNodeId: 'missing'),
        isNull,
      );
    });
    test('starting at the destination returns that node', () {
      expect(
        engine.findRoute(startNodeId: 'N1', destinationNodeId: 'N1')?.nodeIds,
        ['N1'],
      );
    });
  });
}
