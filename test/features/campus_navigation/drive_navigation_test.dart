import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_location_service.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_place.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_route.dart';
import 'package:se_nav_ar/features/campus_navigation/data/drive_tts_engine.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_ar_route_turn_detector.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_navigation_session_controller.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_reroute_controller.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/drive_navigation_controller.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/drive_navigation_screen.dart';

class _Session extends CampusNavigationSessionController {
  _Session() : super(CampusLocationService());
  Position? fix;
  @override
  Position? get locationFix => fix;
  @override
  NavigationTravelMode get mode => NavigationTravelMode.drive;
  void emit() => notifyListeners();
}

class _LocationFeed extends CampusLocationService {
  final samples = StreamController<CampusLocationResult>.broadcast(sync: true);
  @override
  Stream<CampusLocationResult> watchNavigationLocation() => samples.stream;
}

class _Speech implements DriveTtsEngine {
  final spoken = <String>[];
  int stops = 0;
  @override
  Future<bool> initialize() async => true;
  @override
  Future<void> speak(String text) async => spoken.add(text);
  @override
  Future<void> stop() async {
    stops++;
  }
}

Position _fix(double heading, double speed, DateTime timestamp) => Position(
  latitude: 0,
  longitude: 0,
  timestamp: timestamp,
  accuracy: 3,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: heading,
  headingAccuracy: 1,
  speed: speed,
  speedAccuracy: 1,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const right = [LatLng(0, 0), LatLng(.001, 0), LatLng(.001, .001)];
  const left = [LatLng(0, 0), LatLng(.001, 0), LatLng(.001, -.001)];
  late _Session session;
  late StreamController<double?> compass;
  late DateTime now;

  setUp(() {
    now = DateTime(2026, 10, 5, 12);
    session = _Session()
      ..status = CampusNavigationSessionStatus.navigating
      ..routePoints = right
      ..remainingPoints = right
      ..currentPosition = right.first
      ..destination = right.last
      ..remainingDistanceMeters = 220
      ..remainingDurationSeconds = 60;
    compass = StreamController<double?>.broadcast(sync: true);
  });
  tearDown(() async {
    session.dispose();
    await compass.close();
  });

  DriveNavigationController controller() {
    final drive = DriveNavigationController(
      session,
      compassStream: compass.stream,
      now: () => now,
    );
    addTearDown(drive.dispose);
    return drive;
  }

  test(
    'DRIVE reads sensor metadata from the existing session GPS subscription',
    () async {
      final feed = _LocationFeed();
      final real = CampusNavigationSessionController(feed);
      addTearDown(() async {
        real.dispose();
        await feed.samples.close();
      });
      await real.start(
        route: CampusRoute.fromMap({
          'distanceMeters': 220,
          'duration': '60s',
          'encodedPolyline': 'fixture',
        }, mode: NavigationTravelMode.drive),
        points: right,
        destination: right.last,
      );
      final drive = DriveNavigationController(
        real,
        compassStream: const Stream.empty(),
        now: () => now,
      );
      addTearDown(drive.dispose);
      final fix = _fix(90, 5, now);
      feed.samples.add(
        CampusLocationResult(CampusLocationStatus.connected, position: fix),
      );
      expect(real.locationFix, same(fix));
      expect(drive.bearing, 90);
      await real.end();
      expect(real.locationFix, isNull);
      expect(feed.samples.hasListener, isFalse);
    },
  );

  test(
    'GPS course wins while moving; compass handles stopped and stale fixes',
    () {
      session.fix = _fix(90, 5, now);
      final drive = controller();
      expect(drive.bearing, 90);
      compass.add(180);
      expect(drive.bearing, 90);
      session.fix = _fix(90, 0, now);
      session.emit();
      expect(drive.bearing, closeTo(115.2, .001));
      session.fix = _fix(0, 5, now.subtract(const Duration(seconds: 11)));
      session.emit();
      expect(drive.bearing!, greaterThan(115.2));
    },
  );

  test(
    'heading smooths across north and keeps last bearing without sensors',
    () {
      session.fix = _fix(359, 5, now);
      final drive = controller();
      session.fix = _fix(1, 5, now);
      session.emit();
      expect(drive.bearing, closeTo(359.56, .001));
      session.fix = _fix(-1, 0, now);
      session.emit();
      expect(drive.bearing, closeTo(359.56, .001));
    },
  );

  test(
    'gestures suspend follow until recenter; gesture wins animation race',
    () {
      final drive = controller();
      expect(drive.mapState, DriveMapState.following);
      drive.explore();
      session.emit();
      compass.add(40);
      expect(drive.mapState, DriveMapState.exploring);
      drive.recenter();
      expect(drive.mapState, DriveMapState.recenter);
      drive.completeRecenter();
      expect(drive.mapState, DriveMapState.following);
      drive.recenter();
      drive.explore();
      drive.completeRecenter();
      expect(drive.mapState, DriveMapState.exploring);
    },
  );

  test('next turn follows session progress and real replacement route', () {
    final drive = controller();
    expect(drive.nextTurn!.direction, CampusArTurnDirection.right);
    final distance = drive.nextTurn!.distanceToTurnMeters;
    session.progressMeters = 100;
    session.emit();
    expect(drive.nextTurn!.distanceToTurnMeters, closeTo(distance - 100, .001));
    session.replaceRoute(
      route: CampusRoute.fromMap({
        'distanceMeters': 220,
        'duration': '60s',
        'encodedPolyline': 'fixture',
      }, mode: NavigationTravelMode.drive),
      points: left,
      destination: left.last,
    );
    expect(session.mode, NavigationTravelMode.drive);
    expect(drive.nextTurn!.direction, CampusArTurnDirection.left);
    session.progressMeters = 120;
    session.emit();
    expect(drive.nextTurn!.direction, CampusArTurnDirection.left);
    session.currentPosition = const LatLng(.001, -.0002);
    session.fix = _fix(270, 5, now);
    session.emit();
    session.emit(); // Repeated notifications cannot confirm passage.
    expect(drive.nextTurn, isNotNull);
    session.fix = _fix(270, 5, now.add(const Duration(seconds: 1)));
    session.emit();
    expect(drive.nextTurn, isNull);
    session.isOffRoute = true;
    session.progressMeters = 0;
    session.emit();
    expect(drive.nextTurn, isNull);
  });

  test('arrival and background release compass; camera framing aims ahead', () {
    final drive = controller();
    expect(compass.hasListener, isTrue);
    drive.setPaused(true);
    expect(compass.hasListener, isFalse);
    drive.setPaused(false);
    expect(compass.hasListener, isTrue);
    session.status = CampusNavigationSessionStatus.arrived;
    session.emit();
    expect(compass.hasListener, isFalse);
    expect(drive.nextTurn, isNull);
    expect(
      DriveNavigationController.cameraTarget(const LatLng(0, 0), 0).latitude,
      greaterThan(0),
    );
    expect(
      DriveNavigationController.cameraTarget(const LatLng(0, 0), 90).longitude,
      greaterThan(0),
    );
  });

  testWidgets(
    'DRIVE shows pending confirmation without a stale zero-meter turn or early switch',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const bends = [
        LatLng(0, 0),
        LatLng(.001, 0),
        LatLng(.001, .001),
        LatLng(.002, .001),
      ];
      session.routePoints = bends;
      session.remainingPoints = bends;
      session.destination = bends.last;
      final turnProgress = const CampusArRouteTurnDetector()
          .detectTurns(bends)
          .first
          .routeProgressMeters;
      session.progressMeters = turnProgress - .2;
      session.currentPosition = bends[1];
      session.fix = _fix(0, 5, now);
      final reroute = CampusRerouteController(
        session,
        ({
          required originLatitude,
          required originLongitude,
          required destinationLatitude,
          required destinationLongitude,
        }) async => throw StateError('No requests in widget test'),
      );
      addTearDown(reroute.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: DriveNavigationScreen(
            session: session,
            reroute: reroute,
            compassStream: compass.stream,
            ttsEngine: _Speech(),
            destination: null,
            onEnd: () async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final mapElement = tester.element(find.byType(GoogleMap));
      // Rounding to zero before the corner does not prove turn passage.
      expect(find.text('เลี้ยวขวา'), findsOneWidget);
      expect(find.text('กำลังยืนยันจุดเลี้ยว'), findsNothing);

      session.progressMeters = turnProgress + 22;
      session.currentPosition = const LatLng(.001, .0002);
      session.fix = _fix(90, 5, now.add(const Duration(seconds: 1)));
      session.emit();
      await tester.pumpAndSettle();
      expect(find.text('กำลังยืนยันจุดเลี้ยว'), findsOneWidget);
      expect(find.text('เลี้ยวขวา'), findsNothing);
      expect(find.text('อีก 0 ม.'), findsNothing);
      expect(find.text('เลี้ยวซ้าย'), findsNothing);

      session.emit(); // One fix plus repeated notifications is not passage.
      compass.add(90);
      await tester.pumpAndSettle();
      expect(find.text('กำลังยืนยันจุดเลี้ยว'), findsOneWidget);
      expect(find.text('เลี้ยวซ้าย'), findsNothing);

      session.progressMeters = turnProgress + 33;
      session.currentPosition = const LatLng(.001, .0003);
      session.fix = _fix(90, 5, now.add(const Duration(seconds: 2)));
      session.emit();
      await tester.pumpAndSettle();
      expect(find.text('กำลังยืนยันจุดเลี้ยว'), findsNothing);
      expect(find.text('เลี้ยวซ้าย'), findsOneWidget);
      expect(find.text('เลี้ยวขวา'), findsNothing);
      expect(
        identical(mapElement, tester.element(find.byType(GoogleMap))),
        isTrue,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'DRIVE keeps one map through reroute, draggable sheet and arrival; no Camera/AR',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var cameraCalls = 0, arCalls = 0, endCalls = 0;
      final speech = _Speech();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/camera'),
        (_) async {
          cameraCalls++;
          return null;
        },
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('se_nav_ar/arcore'),
        (_) async {
          arCalls++;
          return null;
        },
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/camera'),
          null,
        );
        messenger.setMockMethodCallHandler(
          const MethodChannel('se_nav_ar/arcore'),
          null,
        );
      });
      final reroute = CampusRerouteController(
        session,
        ({
          required originLatitude,
          required originLongitude,
          required destinationLatitude,
          required destinationLongitude,
        }) async => throw StateError('No requests in widget test'),
      );
      addTearDown(reroute.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: DriveNavigationScreen(
            session: session,
            reroute: reroute,
            compassStream: compass.stream,
            ttsEngine: speech,
            destination: const CampusPlace(
              placeId: 'test',
              name: 'จุดหมายทดสอบ',
              formattedAddress: '',
              latitude: .001,
              longitude: .001,
            ),
            onEnd: () async {
              endCalls++;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final mapElement = tester.element(find.byType(GoogleMap));
      expect(find.text('เลี้ยวขวา'), findsOneWidget);
      expect(find.byType(DraggableScrollableSheet), findsOneWidget);
      expect(find.text('สิ้นสุด').hitTestable(), findsOneWidget);
      expect(find.text('จุดหมายทดสอบ'), findsNothing);
      expect(find.textContaining('ถึงประมาณ'), findsOneWidget);
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(GoogleMap)),
      );
      await gesture.moveBy(const Offset(50, 0));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.my_location_outlined), findsOneWidget);
      await tester.tap(find.byTooltip('กลับสู่ตำแหน่ง'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.navigation), findsOneWidget);
      session.routePoints = left;
      session.remainingPoints = left;
      session.emit();
      await tester.pumpAndSettle();
      expect(
        identical(mapElement, tester.element(find.byType(GoogleMap))),
        isTrue,
      );
      expect(
        tester.widget<GoogleMap>(find.byType(GoogleMap)).polylines.first.points,
        left,
      );
      expect(find.text('เลี้ยวซ้าย'), findsOneWidget);
      await tester.drag(find.text('ETA 1 นาที'), const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(
        tester.widget<GoogleMap>(find.byType(GoogleMap)).padding.bottom,
        greaterThan(844 * .5),
      );
      expect(find.text('จุดหมายทดสอบ').hitTestable(), findsOneWidget);
      // A short replacement route is not the original trip's total distance.
      session.routeGeometryMeters = 8300;
      session.emit();
      await tester.pumpAndSettle();
      expect(find.textContaining('เส้นทางทั้งหมด'), findsNothing);
      session.replaceRoute(
        route: CampusRoute.fromMap({
          'distanceMeters': 2,
          'duration': '1s',
          'encodedPolyline': 'fixture',
        }, mode: NavigationTravelMode.drive),
        points: const [LatLng(.001, -.00098), LatLng(.001, -.001)],
        destination: left.last,
      );
      await tester.pumpAndSettle();
      expect(find.text('ขับรถ • ระยะคงเหลือ 2 ม.'), findsOneWidget);
      expect(find.textContaining('เส้นทางทั้งหมด'), findsNothing);
      session.remainingDistanceMeters = 0;
      session.remainingDurationSeconds = 0;
      session.emit();
      await tester.pumpAndSettle();
      expect(find.text('ใกล้ถึงจุดหมาย กำลังยืนยันตำแหน่ง'), findsWidgets);
      expect(find.text('ตรงไปตามเส้นทาง'), findsNothing);
      expect(find.text('ถึงจุดหมายแล้ว'), findsNothing);
      expect(find.text('สิ้นสุด').hitTestable(), findsOneWidget);
      expect(compass.hasListener, isTrue);
      session.status = CampusNavigationSessionStatus.arrived;
      session.remainingDistanceMeters = 0;
      session.remainingDurationSeconds = 0;
      session.emit();
      await tester.pumpAndSettle();
      expect(find.text('ถึงจุดหมายแล้ว'), findsWidgets);
      expect(find.byType(GoogleMap), findsOneWidget);
      expect(find.byTooltip('กลับสู่ตำแหน่ง'), findsNothing);
      expect(compass.hasListener, isFalse);
      expect(speech.spoken.where((s) => s == 'ถึงจุดหมายแล้ว'), hasLength(1));
      final stopsBeforeEnd = speech.stops;
      await tester.tap(find.text('จบการนำทาง'));
      await tester.pumpAndSettle();
      expect(endCalls, 1);
      expect(speech.stops, greaterThan(stopsBeforeEnd));
      expect(cameraCalls, 0);
      expect(arCalls, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
