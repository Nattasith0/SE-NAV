import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_place.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_route.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_route_service.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_location_service.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_ar_navigation_screen.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_navigation_session_controller.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_route_preview_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('V1 WALK forces Camera 2D even with global 3D enabled', (
    tester,
  ) async {
    var arCalls = 0;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('se_nav_ar/arcore'),
      (_) async {
        arCalls++;
        return null;
      },
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/camera'),
      (_) async => <Object>[],
    );
    final session = CampusNavigationSessionController(CampusLocationService())
      ..status = CampusNavigationSessionStatus.navigating
      ..routePoints = const [LatLng(0, 0), LatLng(0.001, 0)]
      ..currentPosition = const LatLng(0, 0);
    await tester.pumpWidget(
      MaterialApp(
        home: CampusArNavigationScreen(session: session, force2d: true),
      ),
    );
    await tester.pumpAndSettle();
    expect(arCalls, 0);
    expect(find.text('กล้องนำทาง 2D'), findsOneWidget);
    expect(find.byType(GoogleMap), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    session.dispose();
    messenger.setMockMethodCallHandler(
      const MethodChannel('se_nav_ar/arcore'),
      null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/camera'),
      null,
    );
  });
  for (final mode in NavigationTravelMode.values) {
    test('${mode.name} preview uses its endpoint and retains mode', () async {
      var tokenCalls = 0;
      var requests = 0;
      final service = CampusRouteService(
        proxyBaseUrl: 'https://example.test',
        tokenProvider: () async {
          tokenCalls++;
          return 'synthetic';
        },
        client: MockClient((request) async {
          requests++;
          expect(request.url.path, '/v1/routes/${mode.name}');
          expect(request.method, 'POST');
          expect(request.headers['X-Firebase-AppCheck'], 'synthetic');
          expect(request.headers.containsKey('Authorization'), isFalse);
          return http.Response(
            r'{"distanceMeters":100,"duration":"60s","encodedPolyline":"_p~iF~ps|U_ulLnnqC_mqNvxq`@"}',
            200,
          );
        }),
      );
      final preview = CampusRoutePreviewController(service);
      await preview.load(
        origin: const LatLng(0, 0),
        destination: CampusPlace.fromMap({
          'placeId': 'test',
          'displayName': 'test',
          'formattedAddress': '',
          'latitude': 0.01,
          'longitude': 0.01,
        }),
        mode: mode,
      );
      expect(preview.status, CampusRoutePreviewStatus.success);
      expect(preview.route!.mode, mode);
      expect(preview.route!.distanceMeters, 100);
      expect(preview.route!.duration, '60s');
      expect(preview.points.length, 3);
      expect(tokenCalls, 1);
      expect(requests, 1);
      preview.dispose();
      service.close();
    });
    test('${mode.name} requires App Check before HTTP', () async {
      var requests = 0;
      final service = CampusRouteService(
        proxyBaseUrl: 'https://example.test',
        tokenProvider: () async => null,
        client: MockClient((_) async {
          requests++;
          return http.Response('{}', 200);
        }),
      );
      await expectLater(
        service.fetchRoute(
          mode: mode,
          originLatitude: 0,
          originLongitude: 0,
          destinationLatitude: 0.01,
          destinationLongitude: 0.01,
        ),
        throwsA(
          isA<CampusRouteException>().having(
            (error) => error.error,
            'error',
            CampusRouteError.appCheck,
          ),
        ),
      );
      expect(requests, 0);
      service.close();
    });
  }
}
