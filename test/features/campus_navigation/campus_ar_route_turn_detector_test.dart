import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_ar_route_turn_detector.dart';

void main() {
  group('signedTurnDegrees', () {
    const detector = CampusArRouteTurnDetector();

    test('เลี้ยวซ้าย 90 องศา', () {
      expect(detector.signedTurnDegrees(90, 0), -90);
    });

    test('เลี้ยวขวา 90 องศา', () {
      expect(detector.signedTurnDegrees(0, 90), 90);
    });

    test('ข้ามมุม 360 องศาไปทางขวา', () {
      expect(detector.signedTurnDegrees(350, 10), 20);
    });

    test('ข้ามมุม 0 องศาไปทางซ้าย', () {
      expect(detector.signedTurnDegrees(10, 350), -20);
    });

    test('ไม่เปลี่ยนทิศ', () {
      expect(detector.signedTurnDegrees(90, 90), 0);
    });
  });

  group('bearingDegrees', () {
    const detector = CampusArRouteTurnDetector();
    const origin = LatLng(0, 0);

    test('ทิศเหนือ', () {
      expect(
        detector.bearingDegrees(origin, const LatLng(0.001, 0)),
        closeTo(0, 0.1),
      );
    });

    test('ทิศตะวันออก', () {
      expect(
        detector.bearingDegrees(origin, const LatLng(0, 0.001)),
        closeTo(90, 0.1),
      );
    });

    test('ทิศใต้', () {
      expect(
        detector.bearingDegrees(origin, const LatLng(-0.001, 0)),
        closeTo(180, 0.1),
      );
    });

    test('ทิศตะวันตก', () {
      expect(
        detector.bearingDegrees(origin, const LatLng(0, -0.001)),
        closeTo(270, 0.1),
      );
    });

    test('พิกัดซ้ำไม่มี bearing', () {
      expect(detector.bearingDegrees(origin, origin), isNull);
    });
  });

  group('distanceMeters', () {
    const detector = CampusArRouteTurnDetector();

    test('พิกัดซ้ำมีระยะทางประมาณศูนย์เมตร', () {
      const coordinate = LatLng(0, 0);

      expect(
        detector.distanceMeters(coordinate, coordinate),
        closeTo(0, 0.001),
      );
    });

    test('ละติจูดต่างกัน 0.001 องศามีระยะทางประมาณ 111.2 เมตร', () {
      expect(
        detector.distanceMeters(const LatLng(0, 0), const LatLng(0.001, 0)),
        closeTo(111.2, 0.1),
      );
    });
  });

  group('cumulativeDistancesMeters', () {
    const detector = CampusArRouteTurnDetector();

    test('route ว่างคืนรายการว่าง', () {
      final result = detector.cumulativeDistancesMeters(const <LatLng>[]);

      expect(result, isEmpty);
    });

    test('route ที่มีจุดเดียวมีระยะสะสม 0', () {
      final result = detector.cumulativeDistancesMeters(const <LatLng>[
        LatLng(0, 0),
      ]);

      expect(result, <double>[0.0]);
    });

    test('ระยะสะสมเพิ่มตามแนว route', () {
      final result = detector.cumulativeDistancesMeters(const <LatLng>[
        LatLng(0, 0),
        LatLng(0.001, 0),
        LatLng(0.002, 0),
      ]);

      expect(result, hasLength(3));
      expect(result[0], closeTo(0, 0.001));
      expect(result[1], closeTo(111.2, 0.5));
      expect(result[2], closeTo(222.4, 0.5));
    });

    test('พิกัดซ้ำไม่ทำให้ index ของระยะสะสมหายไป', () {
      final result = detector.cumulativeDistancesMeters(const <LatLng>[
        LatLng(0, 0),
        LatLng(0, 0),
        LatLng(0.001, 0),
      ]);

      expect(result, hasLength(3));
      expect(result[0], closeTo(0, 0.001));
      expect(result[1], closeTo(0, 0.001));
      expect(result[2], closeTo(111.2, 0.5));
    });
  });

  group('pointAtProgress', () {
    const detector = CampusArRouteTurnDetector();

    const route = <LatLng>[LatLng(0, 0), LatLng(0.001, 0)];

    test('route ว่างคืน null', () {
      expect(detector.pointAtProgress(const <LatLng>[], 5), isNull);
    });

    test('ระยะ 0 คืนจุดเริ่มต้น', () {
      expect(detector.pointAtProgress(route, 0), route.first);
    });

    test('ระยะครึ่งทางคืนพิกัดกึ่งกลาง', () {
      final total = detector.distanceMeters(route.first, route.last);

      final point = detector.pointAtProgress(route, total / 2);

      expect(point, isNotNull);
      expect(point!.latitude, closeTo(0.0005, 0.000001));
      expect(point.longitude, closeTo(0, 0.000001));
    });

    test('ระยะเกินเส้นทางคืนจุดปลายทาง', () {
      expect(detector.pointAtProgress(route, 1000), route.last);
    });
  });
  group('detectTurns', () {
    const detector = CampusArRouteTurnDetector();

    test('route ตรงไม่มีจุดเลี้ยว', () {
      const route = <LatLng>[
        LatLng(0, 0),
        LatLng(0, 0.0002),
        LatLng(0, 0.0004),
      ];

      expect(detector.detectTurns(route), isEmpty);
    });

    test('route เลี้ยวซ้าย 90 องศา', () {
      const route = <LatLng>[
        LatLng(0, 0),
        LatLng(0, 0.0002),
        LatLng(0.0002, 0.0002),
      ];

      final turns = detector.detectTurns(route);

      expect(turns, hasLength(1));
      expect(turns.first.vertexIndex, 1);
      expect(turns.first.direction, CampusArTurnDirection.left);
      expect(turns.first.turnAngleDegrees, closeTo(-90, 1));
    });

    test('route เลี้ยวขวา 90 องศา', () {
      const route = <LatLng>[
        LatLng(0, 0),
        LatLng(0.0002, 0),
        LatLng(0.0002, 0.0002),
      ];

      final turns = detector.detectTurns(route);

      expect(turns, hasLength(1));
      expect(turns.first.direction, CampusArTurnDirection.right);
      expect(turns.first.turnAngleDegrees, closeTo(90, 1));
    });

    test('route สั้นเกินไปไม่มีจุดเลี้ยว', () {
      expect(detector.detectTurns(const <LatLng>[]), isEmpty);

      expect(
        detector.detectTurns(const <LatLng>[LatLng(0, 0), LatLng(0, 0.0001)]),
        isEmpty,
      );
    });

    test('พิกัดซ้ำที่มุมเลี้ยวไม่สร้างจุดเลี้ยวซ้ำ', () {
      const route = <LatLng>[
        LatLng(0, 0),
        LatLng(0, 0.0002),
        LatLng(0, 0.0002),
        LatLng(0.0002, 0.0002),
      ];

      final turns = detector.detectTurns(route);

      expect(turns, hasLength(1));
      expect(turns.first.direction, CampusArTurnDirection.left);
    });
    test('เส้นตรงที่มีจุดถี่และส่ายเล็กน้อยไม่เกิด turn', () {
      const route = <LatLng>[
        LatLng(0, 0),
        LatLng(0.000001, 0.00005),
        LatLng(-0.000001, 0.00010),
        LatLng(0.000001, 0.00015),
        LatLng(0, 0.00020),
      ];

      expect(detector.detectTurns(route), isEmpty);
    });

    test('โค้งเล็กต่ำกว่า 35 องศาไม่เกิด turn', () {
      const route = <LatLng>[
        LatLng(0, 0),
        LatLng(0, 0.00020),
        LatLng(0.0000684, 0.000388),
      ];

      expect(detector.detectTurns(route), isEmpty);
    });

    test('เส้นทางที่มีสองมุมเลี้ยวห่างกันตรวจพบทั้งสองจุด', () {
      const route = <LatLng>[
        LatLng(0, 0),
        LatLng(0, 0.00020),
        LatLng(0.00020, 0.00020),
        LatLng(0.00020, 0.00040),
      ];

      final turns = detector.detectTurns(route);

      expect(turns, hasLength(2));
      expect(turns[0].direction, CampusArTurnDirection.left);
      expect(turns[1].direction, CampusArTurnDirection.right);
      expect(
        turns[0].routeProgressMeters,
        lessThan(turns[1].routeProgressMeters),
      );
    });
  });
}
