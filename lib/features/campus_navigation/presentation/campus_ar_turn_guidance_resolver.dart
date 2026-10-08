import 'campus_ar_route_turn_detector.dart';

class CampusArUpcomingTurn {
  const CampusArUpcomingTurn({
    required this.candidate,
    required this.distanceToTurnMeters,
  });

  final CampusArRouteTurnCandidate candidate;
  final double distanceToTurnMeters;

  CampusArTurnDirection get direction => candidate.direction;
}

class CampusArTurnGuidanceResolver {
  const CampusArTurnGuidanceResolver({this.noticeDistanceMeters = 12.0})
    : assert(noticeDistanceMeters > 0);

  // ค่าเริ่มต้นระหว่างพัฒนา ยังไม่ใช่ค่าที่ผ่าน field test
  final double noticeDistanceMeters;

  CampusArUpcomingTurn? resolve({
    required List<CampusArRouteTurnCandidate> turns,
    required double? routeProgressMeters,
    required bool isWithinRouteCorridor,
  }) {
    if (routeProgressMeters == null ||
        !routeProgressMeters.isFinite ||
        !isWithinRouteCorridor) {
      return null;
    }

    // turns เรียงตามระยะสะสมจาก detectTurns() อยู่แล้ว
    for (final turn in turns) {
      final remainingMeters = turn.routeProgressMeters - routeProgressMeters;

      // ผ่านจุดเลี้ยวนี้ไปแล้ว ให้มองหาจุดถัดไป
      if (remainingMeters < 0) {
        continue;
      }

      // ยังไกลเกินระยะแจ้งเตือน
      if (remainingMeters > noticeDistanceMeters) {
        return null;
      }

      return CampusArUpcomingTurn(
        candidate: turn,
        distanceToTurnMeters: remainingMeters,
      );
    }

    return null;
  }
}
