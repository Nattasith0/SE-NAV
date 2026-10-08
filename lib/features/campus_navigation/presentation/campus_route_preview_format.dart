import '../data/campus_route_service.dart';

String formatCampusDistance(int meters) {
  if (meters < 0) throw const FormatException('Invalid distance');
  return meters < 1000
      ? '$meters ม.'
      : '${(meters / 1000).toStringAsFixed(1)} กม.';
}

String formatCampusWalkingTime(String duration) {
  if (!RegExp(r'^\d+(?:\.\d{1,9})?s$').hasMatch(duration)) {
    throw const FormatException('Invalid duration');
  }
  final seconds = double.tryParse(duration.substring(0, duration.length - 1));
  if (seconds == null || !seconds.isFinite) {
    throw const FormatException('Invalid duration');
  }
  final minutes = (seconds / 60).ceil();
  if (minutes < 1) return 'น้อยกว่า 1 นาที';
  if (minutes < 60) return '$minutes นาที';
  final remainder = minutes % 60;
  return '${minutes ~/ 60} ชม.${remainder == 0 ? '' : ' $remainder นาที'}';
}

String campusRouteErrorText(CampusRouteError? error) => switch (error) {
  CampusRouteError.unsupportedMode => 'เส้นทางขับรถยังไม่พร้อมใช้งาน',
  CampusRouteError.appCheck => 'ไม่สามารถยืนยันการเชื่อมต่อได้',
  CampusRouteError.noRoute => 'ไม่พบเส้นทางไปยังจุดหมายนี้',
  CampusRouteError.resourceExhausted ||
  CampusRouteError.unavailable => 'ระบบเส้นทางไม่พร้อมใช้งานชั่วคราว',
  CampusRouteError.network => 'ไม่สามารถเชื่อมต่อระบบเส้นทางได้',
  CampusRouteError.configuration => 'ระบบเส้นทางยังไม่ได้ตั้งค่าพร้อมใช้งาน',
  CampusRouteError.invalidRequest =>
    'ตำแหน่งหรือจุดหมายไม่ถูกต้อง กรุณาเลือกใหม่',
  _ => 'ไม่สามารถอ่านข้อมูลเส้นทางได้',
};
