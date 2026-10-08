import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_location_service.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_route.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_ar_navigation_screen.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_navigation_session_controller.dart';

class _Session extends CampusNavigationSessionController {
  _Session() : super(CampusLocationService());
  void emit() => notifyListeners();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const right = [LatLng(0, 0), LatLng(0.001, 0), LatLng(0.001, 0.001)];
  const left = [LatLng(0, 0), LatLng(0.001, 0), LatLng(0.001, -0.001)];
  late _Session session;
  late List<String> nativeCalls;
  late int cameraCalls;

  setUp(() {
    session = _Session()
      ..status = CampusNavigationSessionStatus.navigating
      ..routePoints = right
      ..currentPosition = const LatLng(0.00095, 0)
      ..progressMeters = 105;
    nativeCalls = [];
    cameraCalls = 0;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('se_nav_ar/arcore'),
      (call) async {
        nativeCalls.add(call.method);
        return null;
      },
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/camera'),
      (call) async {
        cameraCalls++;
        return <Object>[]; // No physical camera in widget tests.
      },
    );
  });

  tearDown(() {
    session.dispose();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('se_nav_ar/arcore'),
      null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/camera'),
      null,
    );
  });

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(home: CampusArNavigationScreen(session: session)),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    '2D opens Flutter camera without ARCore and offers camera retry',
    (tester) async {
      expect(CampusArNavigationScreen.outdoor3dEnabled, isFalse);
      await open(tester);
      expect(cameraCalls, 1);
      expect(nativeCalls, isEmpty);
      expect(find.text('กล้องนำทาง 2D'), findsOneWidget);
      await tester.tap(find.text('ลองเปิดกล้องอีกครั้ง'));
      await tester.pumpAndSettle();
      expect(cameraCalls, 2);
      expect(nativeCalls, isEmpty);
    },
  );

  testWidgets('D11 uses session progress and refreshes turns after reroute', (
    tester,
  ) async {
    await open(tester);
    expect(find.textContaining('เลี้ยวขวา'), findsOneWidget);
    final mapElement = tester.element(find.byType(GoogleMap));
    expect(
      tester.widget<GoogleMap>(find.byType(GoogleMap)).polylines.single.points,
      right,
    );
    session.replaceRoute(
      route: CampusRoute.fromMap({
        'distanceMeters': 222,
        'duration': '222s',
        'encodedPolyline': 'test',
      }),
      points: left,
      destination: left.last,
    );
    await tester.pump();
    expect(find.textContaining('เลี้ยวขวา'), findsNothing);
    session.progressMeters = 105;
    session.emit();
    await tester.pump();
    expect(find.textContaining('เลี้ยวซ้าย'), findsOneWidget);
    expect(
      identical(tester.element(find.byType(GoogleMap)), mapElement),
      isTrue,
    );
    final map = tester.widget<GoogleMap>(find.byType(GoogleMap));
    expect(map.polylines.single.points, left);
    expect(map.markers.any((m) => m.markerId.value == 'current'), isTrue);
    expect(
      map.markers.any(
        (m) => m.markerId.value == 'destination' && m.position == left.last,
      ),
      isTrue,
    );
    session.isOffRoute = true;
    session.emit();
    await tester.pump();
    expect(find.textContaining('เลี้ยวซ้าย'), findsNothing);
    expect(nativeCalls, isEmpty);
  });

  testWidgets(
    'zero remaining is not arrival; arrived hides guidance and finish ends session',
    (tester) async {
      await open(tester);
      expect(session.remainingDistanceMeters, 0);
      expect(find.text('ใกล้ถึงจุดหมาย'), findsOneWidget);
      expect(find.text('จบการนำทางและกลับไปแผนที่'), findsNothing);
      session.status = CampusNavigationSessionStatus.arrived;
      session.emit();
      await tester.pumpAndSettle();
      expect(find.textContaining('เลี้ยวขวา'), findsNothing);
      expect(find.text('ลองเปิดกล้องอีกครั้ง'), findsNothing);
      expect(find.byType(GoogleMap), findsNothing);
      final beforeResume = cameraCalls;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(cameraCalls, beforeResume);
      await tester.tap(find.text('จบการนำทางและกลับไปแผนที่'));
      await tester.pumpAndSettle();
      expect(session.status, CampusNavigationSessionStatus.idle);
      expect(nativeCalls, isEmpty);
    },
  );
}
