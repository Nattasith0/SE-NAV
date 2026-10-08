import 'dart:math' as math;

import 'package:google_maps_flutter/google_maps_flutter.dart';

enum CampusArTurnDirection { left, right }

class CampusArRouteTurnCandidate {
  const CampusArRouteTurnCandidate({
    required this.vertexIndex,
    required this.position,
    required this.routeProgressMeters,
    required this.beforeBearingDegrees,
    required this.afterBearingDegrees,
    required this.turnAngleDegrees,
  });

  final int vertexIndex;
  final LatLng position;
  final double routeProgressMeters;
  final double beforeBearingDegrees;
  final double afterBearingDegrees;
  final double turnAngleDegrees;

  CampusArTurnDirection get direction => turnAngleDegrees < 0
      ? CampusArTurnDirection.left
      : CampusArTurnDirection.right;
}

class CampusArRouteTurnDetector {
  const CampusArRouteTurnDetector({
    this.lookDistanceMeters = 6.0,
    this.minimumTurnAngleDegrees = 35.0,
    this.minimumTurnSeparationMeters = 6.0,
  }) : assert(lookDistanceMeters > 0),
       assert(minimumTurnAngleDegrees > 0),
       assert(minimumTurnSeparationMeters >= 0);

  // ค่าเริ่มต้นสำหรับพัฒนา ยังไม่ได้ปรับจากการเดินทดสอบจริง
  final double lookDistanceMeters;
  final double minimumTurnAngleDegrees;
  final double minimumTurnSeparationMeters;

  // ค่าบวก = เลี้ยวขวา, ค่าลบ = เลี้ยวซ้าย
  double signedTurnDegrees(double before, double after) {
    return (after - before + 540) % 360 - 180;
  }

  // คำนวณระยะระหว่างพิกัดสองจุด หน่วยเป็นเมตร
  double distanceMeters(LatLng a, LatLng b) {
    const radius = 6371000.0;

    final lat1 = a.latitude * math.pi / 180;
    final lat2 = b.latitude * math.pi / 180;
    final deltaLat = (b.latitude - a.latitude) * math.pi / 180;
    final deltaLon = (b.longitude - a.longitude) * math.pi / 180;

    final sinLat = math.sin(deltaLat / 2);
    final sinLon = math.sin(deltaLon / 2);

    final h =
        (sinLat * sinLat) + (math.cos(lat1) * math.cos(lat2) * sinLon * sinLon);

    return radius * 2 * math.atan2(math.sqrt(h), math.sqrt(1 - h));
  }

  // คำนวณ bearing จากพิกัดต้นทางไปปลายทาง
  // คืน null เมื่อทั้งสองพิกัดเป็นจุดเดียวกัน
  double? bearingDegrees(LatLng from, LatLng to) {
    if (from.latitude == to.latitude && from.longitude == to.longitude) {
      return null;
    }

    final lat1 = from.latitude * math.pi / 180;
    final lat2 = to.latitude * math.pi / 180;
    final deltaLon = (to.longitude - from.longitude) * math.pi / 180;

    final y = math.sin(deltaLon) * math.cos(lat2);

    final x =
        math.cos(lat1) * math.sin(lat2) -
        math.sin(lat1) * math.cos(lat2) * math.cos(deltaLon);

    final bearing = math.atan2(y, x) * 180 / math.pi;

    return (bearing + 360) % 360;
  }

  // คำนวณระยะสะสมจากจุดเริ่มต้นตามแนว route polyline
  List<double> cumulativeDistancesMeters(List<LatLng> routePoints) {
    if (routePoints.isEmpty) {
      return const <double>[];
    }

    final cumulative = <double>[0.0];
    var total = 0.0;

    for (var i = 0; i < routePoints.length - 1; i++) {
      final segmentMeters = distanceMeters(routePoints[i], routePoints[i + 1]);

      total += segmentMeters;
      cumulative.add(total);
    }

    return List<double>.unmodifiable(cumulative);
  }

  // หาพิกัดบน polyline ณ ระยะสะสมที่กำหนด
  LatLng? pointAtProgress(List<LatLng> routePoints, double progressMeters) {
    if (routePoints.isEmpty) {
      return null;
    }

    if (routePoints.length == 1) {
      return routePoints.first;
    }

    final cumulative = cumulativeDistancesMeters(routePoints);
    final total = cumulative.last;
    final target = progressMeters.clamp(0.0, total);

    for (var i = 0; i < routePoints.length - 1; i++) {
      final startProgress = cumulative[i];
      final endProgress = cumulative[i + 1];

      if (target > endProgress) {
        continue;
      }

      final segmentMeters = endProgress - startProgress;

      // ข้ามช่วงพิกัดซ้ำที่มีระยะ 0 เมตร
      if (segmentMeters <= 0) {
        continue;
      }

      final t = ((target - startProgress) / segmentMeters).clamp(0.0, 1.0);

      final a = routePoints[i];
      final b = routePoints[i + 1];

      return LatLng(
        a.latitude + (b.latitude - a.latitude) * t,
        a.longitude + (b.longitude - a.longitude) * t,
      );
    }

    return routePoints.last;
  }

  // ตรวจจุดเปลี่ยนทิศจาก route polyline ที่ API ส่งมา
  List<CampusArRouteTurnCandidate> detectTurns(List<LatLng> routePoints) {
    if (routePoints.length < 3) {
      return const <CampusArRouteTurnCandidate>[];
    }

    final cumulative = cumulativeDistancesMeters(routePoints);
    final totalMeters = cumulative.last;

    final turns = <CampusArRouteTurnCandidate>[];

    // ไม่ตรวจจุดเริ่มต้นและจุดปลายทาง
    for (var i = 1; i < routePoints.length - 1; i++) {
      final progressMeters = cumulative[i];

      // ต้องมีระยะให้มองก่อนและหลังจุดเลี้ยวครบทั้งสองด้าน
      if (progressMeters < lookDistanceMeters ||
          totalMeters - progressMeters < lookDistanceMeters) {
        continue;
      }

      // ข้ามพิกัดซ้ำที่มีระยะสะสมเท่ากับจุดก่อนหน้า
      if (cumulative[i] == cumulative[i - 1]) {
        continue;
      }

      final beforePoint = pointAtProgress(
        routePoints,
        progressMeters - lookDistanceMeters,
      );

      final afterPoint = pointAtProgress(
        routePoints,
        progressMeters + lookDistanceMeters,
      );

      if (beforePoint == null || afterPoint == null) {
        continue;
      }

      final position = routePoints[i];

      final beforeBearing = bearingDegrees(beforePoint, position);

      final afterBearing = bearingDegrees(position, afterPoint);

      if (beforeBearing == null || afterBearing == null) {
        continue;
      }

      final angle = signedTurnDegrees(beforeBearing, afterBearing);

      // มุมเล็กเกินไป ยังไม่ถือเป็น turn candidate
      if (angle.abs() < minimumTurnAngleDegrees) {
        continue;
      }

      final candidate = CampusArRouteTurnCandidate(
        vertexIndex: i,
        position: position,
        routeProgressMeters: progressMeters,
        beforeBearingDegrees: beforeBearing,
        afterBearingDegrees: afterBearing,
        turnAngleDegrees: angle,
      );

      // หาก candidate อยู่ชิดกับจุดก่อนหน้า
      // เก็บจุดที่มีมุมเปลี่ยนทิศเด่นกว่า
      if (turns.isNotEmpty) {
        final previous = turns.last;

        final separationMeters =
            candidate.routeProgressMeters - previous.routeProgressMeters;

        if (separationMeters < minimumTurnSeparationMeters) {
          if (candidate.turnAngleDegrees.abs() >
              previous.turnAngleDegrees.abs()) {
            turns[turns.length - 1] = candidate;
          }

          continue;
        }
      }

      turns.add(candidate);
    }

    return List<CampusArRouteTurnCandidate>.unmodifiable(turns);
  }
}
