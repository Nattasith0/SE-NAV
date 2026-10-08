import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_place.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_polyline_decoder.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_route_service.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_route_preview_controller.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_route_preview_format.dart';

const encoded = r'_p~iF~ps|U_ulLnnqC_mqNvxq`@';
const destination = CampusPlace(
  placeId: 'test',
  name: 'Test',
  formattedAddress: '',
  latitude: 43.252,
  longitude: -126.453,
);
const origin = LatLng(38.5, -120.2);
http.Response success() => http.Response(
  jsonEncode({
    'distanceMeters': 550,
    'duration': '75.5s',
    'encodedPolyline': encoded,
  }),
  200,
);

void main() {
  test('Google reference polyline decodes complete signed deltas', () {
    expect(decodeCampusPolyline(encoded), const [
      LatLng(38.5, -120.2),
      LatLng(40.7, -120.95),
      LatLng(43.252, -126.453),
    ]);
    expect(decodeCampusPolyline('????'), const [LatLng(0, 0), LatLng(0, 0)]);
  });

  test('empty, truncated, illegal and overflowing geometry is rejected', () {
    for (final value in [
      '',
      '?',
      '_',
      '_p~iF',
      '??_',
      '  ',
      '\u0100?',
      '~~~~~~~~?',
      '~~~~~~??',
      encoded.substring(0, encoded.length - 1),
    ]) {
      expect(
        () => decodeCampusPolyline(value),
        throwsFormatException,
        reason: value,
      );
    }
  });

  test('Thai distance and fractional seconds use readable rounding', () {
    expect(formatCampusDistance(0), '0 ม.');
    expect(formatCampusDistance(550), '550 ม.');
    expect(formatCampusDistance(999), '999 ม.');
    expect(formatCampusDistance(1000), '1.0 กม.');
    expect(formatCampusDistance(1550), '1.6 กม.');
    expect(formatCampusWalkingTime('535s'), '9 นาที');
    expect(formatCampusWalkingTime('75.5s'), '2 นาที');
    expect(formatCampusWalkingTime('0s'), 'น้อยกว่า 1 นาที');
    expect(formatCampusWalkingTime('3600s'), '1 ชม.');
    expect(formatCampusWalkingTime('3600.1s'), '1 ชม. 1 นาที');
    for (final invalid in ['', '-1s', 'NaNs', '75', '1e3s']) {
      expect(() => formatCampusWalkingTime(invalid), throwsFormatException);
    }
    expect(() => formatCampusDistance(-1), throwsFormatException);
  });

  late CampusRoutePreviewController controller;
  late List<http.Request> requests;
  late List<Completer<http.Response>> pending;
  setUp(() {
    requests = [];
    pending = [];
    controller = CampusRoutePreviewController(
      CampusRouteService(
        proxyBaseUrl: 'https://proxy.example.test',
        tokenProvider: () async => 'synthetic-token',
        client: MockClient((r) {
          requests.add(r);
          final response = Completer<http.Response>();
          pending.add(response);
          return response.future;
        }),
      ),
    );
  });
  tearDown(() => controller.dispose());
  Future<void> flush() => Future<void>.delayed(Duration.zero);

  test('requires both origin and destination before requesting', () async {
    await controller.load(destination: destination);
    await controller.load(origin: origin);
    await controller.load();
    expect(requests, isEmpty);
    expect(controller.status, CampusRoutePreviewStatus.idle);
  });

  test(
    'existing HTTPS service maps success to geometry and no direct API',
    () async {
      final done = controller.load(origin: origin, destination: destination);
      expect(controller.status, CampusRoutePreviewStatus.loading);
      await flush();
      expect(requests, hasLength(1));
      expect(
        requests.single.url.toString(),
        'https://proxy.example.test/v1/routes/walk',
      );
      expect(requests.single.url.host, isNot('routes.googleapis.com'));
      expect(requests.single.headers['X-Firebase-AppCheck'], 'synthetic-token');
      expect(jsonDecode(requests.single.body)['origin']['latitude'], 38.5);
      pending.single.complete(success());
      await done;
      expect(controller.status, CampusRoutePreviewStatus.success);
      expect(controller.points, hasLength(3));
      expect(controller.route!.distanceMeters, 550);
    },
  );

  test(
    'retry clears old geometry immediately and failure keeps it cleared',
    () async {
      var done = controller.load(origin: origin, destination: destination);
      await flush();
      pending[0].complete(success());
      await done;
      done = controller.load(origin: origin, destination: destination);
      expect(controller.points, isEmpty);
      expect(controller.route, isNull);
      await flush();
      pending[1].complete(http.Response('{"error":"NO_ROUTE"}', 404));
      await done;
      expect(controller.status, CampusRoutePreviewStatus.error);
      expect(controller.error, CampusRouteError.noRoute);
      expect(controller.points, isEmpty);
      expect(requests, hasLength(2));
    },
  );

  test('new selection wins over old success or error', () async {
    for (final old in [success(), http.Response('{"error":"NO_ROUTE"}', 404)]) {
      final first = controller.load(origin: origin, destination: destination);
      await flush();
      final firstResponse = pending.last;
      final second = controller.load(
        origin: origin,
        destination: const CampusPlace(
          placeId: 'second',
          name: 'Second',
          formattedAddress: '',
          latitude: 41,
          longitude: -121,
        ),
      );
      await flush();
      pending.last.complete(success());
      await second;
      final accepted = controller.route;
      firstResponse.complete(old);
      await first;
      expect(controller.status, CampusRoutePreviewStatus.success);
      expect(identical(controller.route, accepted), isTrue);
    }
  });

  test('clear during pending request cannot restore route', () async {
    final done = controller.load(origin: origin, destination: destination);
    await flush();
    controller.clear();
    pending.single.complete(success());
    await done;
    expect(controller.status, CampusRoutePreviewStatus.idle);
    expect(controller.points, isEmpty);
  });

  test('bad geometry becomes sanitized invalidResponse', () async {
    final done = controller.load(origin: origin, destination: destination);
    await flush();
    pending.single.complete(
      http.Response(
        jsonEncode({
          'distanceMeters': 10,
          'duration': '1s',
          'encodedPolyline': '?',
        }),
        200,
      ),
    );
    await done;
    expect(controller.status, CampusRoutePreviewStatus.error);
    expect(controller.error, CampusRouteError.invalidResponse);
    expect(controller.points, isEmpty);
  });
}
