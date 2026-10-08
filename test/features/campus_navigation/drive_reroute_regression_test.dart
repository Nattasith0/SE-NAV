import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_location_service.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_route.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_route_service.dart';
import 'package:se_nav_ar/features/campus_navigation/data/drive_tts_engine.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_navigation_session_controller.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_reroute_controller.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/drive_navigation_screen.dart';

const _original = [LatLng(0, 0), LatLng(0, .002), LatLng(.002, .002)];
const _replacement = [
  LatLng(.0006, .0005),
  LatLng(.0015, .0005),
  LatLng(.0015, .002),
  LatLng(.002, .002),
];

String _encode(List<LatLng> points) {
  final result = StringBuffer();
  var previousLat = 0, previousLon = 0;
  void number(int value) {
    var encoded = value < 0 ? ~(value << 1) : value << 1;
    while (encoded >= 32) {
      result.writeCharCode((encoded & 31 | 32) + 63);
      encoded >>= 5;
    }
    result.writeCharCode(encoded + 63);
  }

  for (final point in points) {
    final lat = (point.latitude * 100000).round();
    final lon = (point.longitude * 100000).round();
    number(lat - previousLat);
    number(lon - previousLon);
    previousLat = lat;
    previousLon = lon;
  }
  return result.toString();
}

class _Feed extends CampusLocationService {
  final samples = StreamController<CampusLocationResult>.broadcast(sync: true);
  int sequence = 0;
  @override
  Stream<CampusLocationResult> watchNavigationLocation() => samples.stream;
  void emit([LatLng point = const LatLng(.0006, .0005)]) {
    samples.add(
      CampusLocationResult(
        CampusLocationStatus.connected,
        position: Position(
          latitude: point.latitude,
          longitude: point.longitude,
          timestamp: DateTime(2026, 10, 8).add(Duration(seconds: sequence++)),
          accuracy: 3,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 0,
          headingAccuracy: 1,
          speed: 0,
          speedAccuracy: 1,
        ),
      ),
    );
  }
}

http.Response _success() => http.Response(
  jsonEncode({
    'distanceMeters': 325,
    'duration': '90s',
    'encodedPolyline': _encode(_replacement),
  }),
  200,
);

http.Response _failure() => http.Response(
  '{"error":"ROUTES_UNAVAILABLE","private":"MUST_NOT_APPEAR_IN_UI"}',
  503,
);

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

class _Rig {
  _Rig(this.tester, {required Future<http.Response> Function(int) response}) {
    session = CampusNavigationSessionController(feed);
    client = MockClient((request) async {
      requests++;
      sent.add(request);
      return response(requests);
    });
    service = CampusRouteService(
      client: client,
      proxyBaseUrl: 'https://proxy.example.test',
      tokenProvider: () async {
        tokens++;
        return 'synthetic-test-token';
      },
    );
    reroute = CampusRerouteController(
      session,
      ({
        required originLatitude,
        required originLongitude,
        required destinationLatitude,
        required destinationLongitude,
      }) => service.fetchRoute(
        mode: session.mode,
        originLatitude: originLatitude,
        originLongitude: originLongitude,
        destinationLatitude: destinationLatitude,
        destinationLongitude: destinationLongitude,
      ),
      now: tester.binding.clock.now,
    );
    addTearDown(() async {
      disposeReroute();
      session.dispose();
      service.close();
      client.close();
      await feed.samples.close();
    });
  }
  final WidgetTester tester;
  final feed = _Feed();
  late final CampusNavigationSessionController session;
  late final CampusRouteService service;
  late final http.Client client;
  late final CampusRerouteController reroute;
  int requests = 0, tokens = 0;
  final sent = <http.Request>[];
  bool _rerouteDisposed = false;
  void disposeReroute() {
    if (_rerouteDisposed) return;
    _rerouteDisposed = true;
    reroute.dispose();
  }

  Future<void> start() => session.start(
    route: CampusRoute.fromMap({
      'distanceMeters': 440,
      'duration': '120s',
      'encodedPolyline': _encode(_original),
    }, mode: NavigationTravelMode.drive),
    points: _original,
    destination: _original.last,
  );
  Future<void> confirmOffRoute([
    LatLng point = const LatLng(.0006, .0005),
  ]) async {
    for (var i = 0; i < 3; i++) {
      feed.emit(point);
      await tester.pump();
    }
  }
}

void main() {
  testWidgets(
    'DRIVE retries a failed request after cooldown without more GPS',
    (tester) async {
      final rig = _Rig(
        tester,
        response: (n) async => n == 1 ? _failure() : _success(),
      );
      await rig.start();
      await rig.confirmOffRoute();
      expect(rig.session.isOffRoute, isTrue);
      expect(rig.requests, 1);
      final request = rig.sent.single;
      expect(request.url.path, '/v1/routes/drive');
      expect(request.method, 'POST');
      expect(request.followRedirects, isFalse);
      expect(request.headers['X-Firebase-AppCheck'], 'synthetic-test-token');
      expect(request.headers.containsKey('Authorization'), isFalse);
      expect(jsonDecode(request.body), {
        'origin': {
          'latitude': rig.session.currentPosition!.latitude,
          'longitude': rig.session.currentPosition!.longitude,
        },
        'destination': {
          'latitude': rig.session.destination!.latitude,
          'longitude': rig.session.destination!.longitude,
        },
      });
      expect(rig.reroute.failure, CampusRouteError.unavailable);
      await tester.pump(const Duration(seconds: 29));
      expect(rig.requests, 1);
      await tester.pump(const Duration(seconds: 1));
      expect(rig.requests, 2);
      expect(rig.tokens, 2);
      expect(rig.reroute.status, CampusRerouteStatus.success);
      expect(rig.session.routePoints, _replacement);
      expect(rig.session.mode, NavigationTravelMode.drive);
      expect(rig.session.progressMeters, 0);
      expect(rig.session.remainingDistanceMeters, 325);
      expect(rig.session.remainingDurationSeconds, 90);
      expect(rig.session.isOffRoute, isFalse);
      expect(rig.feed.samples.hasListener, isTrue);
    },
  );

  testWidgets(
    'stationary fixes confirm off-route; an in-flight request stays single',
    (tester) async {
      final pending = Completer<http.Response>();
      final rig = _Rig(tester, response: (_) => pending.future);
      await rig.start();
      for (var i = 0; i < 2; i++) {
        rig.feed.emit();
        await tester.pump();
      }
      expect(rig.session.isOffRoute, isFalse);
      expect(rig.requests, 0);
      rig.feed.emit();
      await tester.pump();
      expect(rig.requests, 1);
      expect(rig.reroute.isRequesting, isTrue);
      for (var i = 0; i < 6; i++) {
        rig.feed.emit();
        await tester.pump();
      }
      await rig.reroute.retry();
      await tester.pump(const Duration(seconds: 10));
      expect(rig.requests, 1);
      pending.complete(_success());
      await tester.pump();
      expect(rig.reroute.status, CampusRerouteStatus.success);
    },
  );

  testWidgets('new off-route inside cooldown wakes even if the vehicle stops', (
    tester,
  ) async {
    final rig = _Rig(tester, response: (_) async => _success());
    await rig.start();
    await rig.confirmOffRoute();
    expect(rig.requests, 1);
    await rig.confirmOffRoute(const LatLng(.0006, -.0002));
    expect(rig.session.isOffRoute, isTrue);
    expect(rig.reroute.waitingForCooldown, isTrue);
    expect(rig.requests, 1);
    await tester.pump(const Duration(seconds: 30));
    expect(rig.requests, 2);
    expect(rig.reroute.status, CampusRerouteStatus.success);
  });

  testWidgets(
    'two failures stop automatic retries; manual retry obeys cooldown and dedupes',
    (tester) async {
      final pending = Completer<http.Response>();
      final rig = _Rig(
        tester,
        response: (n) async => n < 3 ? _failure() : pending.future,
      );
      await rig.start();
      await rig.confirmOffRoute();
      expect(rig.reroute.canRetry, isFalse);
      await rig.reroute.retry();
      expect(rig.requests, 1);
      await tester.pump(const Duration(seconds: 30));
      expect(rig.requests, 2);
      expect(rig.reroute.status, CampusRerouteStatus.error);
      await tester.pump(const Duration(seconds: 30));
      expect(rig.requests, 2);
      expect(rig.reroute.canRetry, isTrue);
      for (var i = 0; i < 3; i++) {
        rig.feed.emit();
        await tester.pump();
      }
      expect(rig.requests, 2);
      final retry = rig.reroute.retry();
      await tester.pump();
      await rig.reroute.retry();
      expect(rig.requests, 3);
      pending.complete(_success());
      await retry;
      expect(rig.reroute.status, CampusRerouteStatus.success);
    },
  );

  testWidgets('returning to old route cancels the scheduled DRIVE retry', (
    tester,
  ) async {
    final rig = _Rig(tester, response: (_) async => _failure());
    await rig.start();
    await rig.confirmOffRoute();
    for (var i = 0; i < 2; i++) {
      rig.feed.emit(const LatLng(0, .0005));
      await tester.pump();
    }
    expect(rig.session.isOffRoute, isFalse);
    await tester.pump(const Duration(seconds: 31));
    expect(rig.requests, 1);
    expect(rig.reroute.status, CampusRerouteStatus.idle);
  });

  testWidgets(
    'End and disposal cancel scheduled retry without more API calls',
    (tester) async {
      final rig = _Rig(tester, response: (_) async => _failure());
      await rig.start();
      await rig.confirmOffRoute();
      await tester.runAsync(rig.session.end);
      await tester.pump(const Duration(seconds: 31));
      expect(rig.requests, 1);
      expect(rig.reroute.status, CampusRerouteStatus.idle);
    },
  );

  testWidgets('disposing reroute cancels its stationary retry timer', (
    tester,
  ) async {
    final rig = _Rig(tester, response: (_) async => _failure());
    await rig.start();
    await rig.confirmOffRoute();
    rig.disposeReroute();
    await tester.pump(const Duration(seconds: 31));
    expect(rig.requests, 1);
    expect(rig.session.isNavigating, isTrue);
  });

  testWidgets('restarting DRIVE cannot overlap an old in-flight reroute', (
    tester,
  ) async {
    final pending = Completer<http.Response>();
    final rig = _Rig(
      tester,
      response: (n) => n == 1 ? pending.future : Future.value(_success()),
    );
    await rig.start();
    await rig.confirmOffRoute();
    expect(rig.requests, 1);
    await tester.runAsync(rig.session.end);
    await rig.start();
    await rig.confirmOffRoute();
    expect(rig.requests, 1);
    pending.complete(_success());
    await tester.pump();
    expect(rig.requests, 2);
    expect(rig.reroute.status, CampusRerouteStatus.success);
    expect(rig.session.routePoints, _replacement);
  });

  testWidgets(
    'malformed reroute keeps old route and exposes a sanitized failure',
    (tester) async {
      final rig = _Rig(
        tester,
        response: (_) async => http.Response(
          jsonEncode({
            'distanceMeters': 325,
            'duration': '90s',
            'encodedPolyline': 'x',
          }),
          200,
        ),
      );
      await rig.start();
      await rig.confirmOffRoute();
      expect(rig.reroute.status, CampusRerouteStatus.error);
      expect(rig.reroute.failure, CampusRouteError.invalidResponse);
      expect(rig.session.routePoints, _original);
      expect(rig.session.isOffRoute, isTrue);
      await tester.runAsync(rig.session.end);
    },
  );

  testWidgets('late failure cannot leave a replaced route stuck requesting', (
    tester,
  ) async {
    final pending = Completer<http.Response>();
    final rig = _Rig(tester, response: (_) => pending.future);
    await rig.start();
    await rig.confirmOffRoute();
    rig.session.replaceRoute(
      route: CampusRoute.fromMap({
        'distanceMeters': 325,
        'duration': '90s',
        'encodedPolyline': _encode(_replacement),
      }, mode: NavigationTravelMode.drive),
      points: _replacement,
      destination: _original.last,
    );
    pending.complete(_failure());
    await tester.pump();
    expect(rig.reroute.status, CampusRerouteStatus.idle);
    expect(rig.session.routePoints, _replacement);
    expect(rig.session.remainingDistanceMeters, 325);
    await tester.pump(const Duration(seconds: 31));
    expect(rig.requests, 1);
  });

  testWidgets('a wrong-mode response is an error, never a false success', (
    tester,
  ) async {
    final feed = _Feed();
    final session = CampusNavigationSessionController(feed);
    final reroute = CampusRerouteController(
      session,
      ({
        required originLatitude,
        required originLongitude,
        required destinationLatitude,
        required destinationLongitude,
      }) async => CampusRoute.fromMap({
        'distanceMeters': 325,
        'duration': '90s',
        'encodedPolyline': _encode(_replacement),
      }, mode: NavigationTravelMode.walk),
      now: tester.binding.clock.now,
    );
    addTearDown(() async {
      reroute.dispose();
      session.dispose();
      await feed.samples.close();
    });
    await session.start(
      route: CampusRoute.fromMap({
        'distanceMeters': 440,
        'duration': '120s',
        'encodedPolyline': _encode(_original),
      }, mode: NavigationTravelMode.drive),
      points: _original,
      destination: _original.last,
    );
    for (var i = 0; i < 3; i++) {
      feed.emit();
      await tester.pump();
    }
    expect(reroute.status, CampusRerouteStatus.error);
    expect(reroute.failure, CampusRouteError.invalidResponse);
    expect(session.mode, NavigationTravelMode.drive);
    expect(session.routePoints, _original);
    await tester.runAsync(session.end);
  });

  testWidgets(
    'DRIVE retry UI replaces the same map, maneuver, ETA and voice once',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final first = Completer<http.Response>(),
          second = Completer<http.Response>();
      final rig = _Rig(
        tester,
        response: (n) => n == 1
            ? first.future
            : n == 2
            ? second.future
            : Future.value(_success()),
      );
      await rig.start();
      final speech = _Speech();
      var endCalls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: DriveNavigationScreen(
            session: rig.session,
            reroute: rig.reroute,
            destination: null,
            compassStream: const Stream.empty(),
            ttsEngine: speech,
            onEnd: () async {
              endCalls++;
            },
          ),
        ),
      );
      final mapElement = tester.element(find.byType(GoogleMap));
      await rig.confirmOffRoute();
      await tester.pump();
      expect(
        speech.spoken.where((s) => s == 'กำลังคำนวณเส้นทางใหม่'),
        hasLength(1),
      );
      first.complete(_failure());
      await tester.pumpAndSettle();
      expect(find.text('ค้นหาเส้นทางใหม่ไม่สำเร็จ'), findsOneWidget);
      expect(find.text('ระบบเส้นทางไม่พร้อมใช้งานชั่วคราว'), findsOneWidget);
      expect(find.textContaining('MUST_NOT_APPEAR_IN_UI'), findsNothing);
      expect(
        tester
            .widget<TextButton>(
              find.widgetWithText(TextButton, 'ลองค้นหาเส้นทางใหม่'),
            )
            .onPressed,
        isNull,
      );
      await tester.pump(const Duration(seconds: 30));
      expect(rig.requests, 2);
      second.complete(_failure());
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 30));
      expect(rig.requests, 2);
      expect(
        tester
            .widget<TextButton>(
              find.widgetWithText(TextButton, 'ลองค้นหาเส้นทางใหม่'),
            )
            .onPressed,
        isNotNull,
      );
      await tester.tap(find.text('ลองค้นหาเส้นทางใหม่'));
      await tester.pumpAndSettle();
      expect(rig.requests, 3);
      expect(rig.session.mode, NavigationTravelMode.drive);
      expect(
        identical(mapElement, tester.element(find.byType(GoogleMap))),
        isTrue,
      );
      final map = tester.widget<GoogleMap>(find.byType(GoogleMap));
      expect(
        map.polylines
            .singleWhere((p) => p.polylineId.value == 'drive-remaining')
            .points,
        _replacement,
      );
      expect(find.text('เลี้ยวขวา'), findsOneWidget);
      expect(find.text('เหลือ 325 ม.'), findsOneWidget);
      expect(find.text('ETA 2 นาที'), findsOneWidget);
      expect(rig.session.progressMeters, 0);
      expect(
        speech.spoken.where((s) => s == 'กำลังคำนวณเส้นทางใหม่'),
        hasLength(1),
      );
      expect(speech.spoken.last, contains('เลี้ยวขวา'));
      final stops = speech.stops;
      await tester.tap(find.text('สิ้นสุด'));
      await tester.pumpAndSettle();
      expect(speech.stops, greaterThan(stops));
      expect(endCalls, 1);
      await tester.runAsync(rig.session.end);
      expect(rig.session.status, CampusNavigationSessionStatus.idle);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );
}
