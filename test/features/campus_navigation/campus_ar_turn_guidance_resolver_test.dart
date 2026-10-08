import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_ar_route_turn_detector.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_ar_turn_guidance_resolver.dart';

void main() {
  group('CampusArTurnGuidanceResolver', () {
    const resolver = CampusArTurnGuidanceResolver();

    const turn = CampusArRouteTurnCandidate(
      vertexIndex: 1,
      position: LatLng(0, 0.0002),
      routeProgressMeters: 30.0,
      beforeBearingDegrees: 90.0,
      afterBearingDegrees: 0.0,
      turnAngleDegrees: -90.0,
    );

    const turns = <CampusArRouteTurnCandidate>[turn];

    test('ยังไกลกว่า 12 เมตร ไม่แจ้งเลี้ยว', () {
      final result = resolver.resolve(
        turns: turns,
        routeProgressMeters: 10.0,
        isWithinRouteCorridor: true,
      );

      expect(result, isNull);
    });

    test('ก่อนถึงจุดเลี้ยว 10 เมตร แจ้งเลี้ยวซ้าย', () {
      final result = resolver.resolve(
        turns: turns,
        routeProgressMeters: 20.0,
        isWithinRouteCorridor: true,
      );

      expect(result, isNotNull);
      expect(result!.direction, CampusArTurnDirection.left);
      expect(result.distanceToTurnMeters, closeTo(10.0, 0.001));
    });

    test('ผ่านจุดเลี้ยวแล้ว ไม่แจ้งจุดเดิม', () {
      final result = resolver.resolve(
        turns: turns,
        routeProgressMeters: 31.0,
        isWithinRouteCorridor: true,
      );

      expect(result, isNull);
    });

    test('อยู่นอก route corridor ไม่แจ้งเลี้ยว', () {
      final result = resolver.resolve(
        turns: turns,
        routeProgressMeters: 25.0,
        isWithinRouteCorridor: false,
      );

      expect(result, isNull);
    });

    test('ยังไม่มี route progress ไม่แจ้งเลี้ยว', () {
      final result = resolver.resolve(
        turns: turns,
        routeProgressMeters: null,
        isWithinRouteCorridor: true,
      );

      expect(result, isNull);
    });
  });
}
