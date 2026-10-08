import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_route_service.dart';

void main() {
  const fixtureToken = 'synthetic-test-token';
  const success =
      '{"distanceMeters":150,"duration":"123s","encodedPolyline":"fixture"}';
  late CampusRouteService service;
  late int requests;
  late int tokens;

  void setup({
    String url = 'https://proxy.example.test',
    Future<String?> Function()? token,
    Future<http.Response> Function(http.Request)? handler,
    Duration timeout = const Duration(seconds: 1),
  }) {
    requests = 0;
    tokens = 0;
    service = CampusRouteService(
      proxyBaseUrl: url,
      timeout: timeout,
      tokenProvider: () async {
        tokens++;
        return token == null ? fixtureToken : await token();
      },
      client: MockClient((request) async {
        requests++;
        return handler == null
            ? http.Response(success, 200)
            : await handler(request);
      }),
    );
  }

  Future<Object> fetch() => service.fetchWalkingRoute(
    originLatitude: 13,
    originLongitude: 100,
    destinationLatitude: 13.01,
    destinationLongitude: 100.01,
  );
  Matcher fails(CampusRouteError error) => throwsA(
    isA<CampusRouteException>().having((e) => e.error, 'error', error),
  );

  test('missing or unsafe config makes no token or HTTP request', () async {
    for (final url in [
      '',
      'not a URL',
      'http://proxy.test',
      'https://routes.googleapis.com',
      'https://user:secret@proxy.test',
      'https://proxy.test?token=secret',
      'https://proxy.test#fragment',
      'https://proxy.test/unexpected',
    ]) {
      setup(url: url);
      await expectLater(fetch(), fails(CampusRouteError.configuration));
      expect(requests, 0);
      expect(tokens, 0);
    }
  });

  test('unavailable or failed App Check never sends HTTP', () async {
    for (final token in [null, '', '  ', 'bad\nheader']) {
      setup(token: () async => token);
      await expectLater(fetch(), fails(CampusRouteError.appCheck));
      expect(requests, 0);
    }
    setup(token: () async => throw Exception(fixtureToken));
    await expectLater(fetch(), fails(CampusRouteError.appCheck));
    expect(requests, 0);
  });

  test('success uses proxy POST, header only, no redirects or retry', () async {
    setup(
      handler: (request) async {
        expect(tokens, requests);
        expect(
          request.url.toString(),
          'https://proxy.example.test/v1/routes/walk',
        );
        expect(request.url.host, isNot('routes.googleapis.com'));
        expect(request.method, 'POST');
        expect(request.followRedirects, isFalse);
        expect(request.headers['X-Firebase-AppCheck'], fixtureToken);
        expect(request.headers['Content-Type'], 'application/json');
        expect(request.headers.containsKey('Authorization'), isFalse);
        expect(request.body, isNot(contains(fixtureToken)));
        expect(jsonDecode(request.body), {
          'origin': {'latitude': 13.0, 'longitude': 100.0},
          'destination': {'latitude': 13.01, 'longitude': 100.01},
        });
        return http.Response(success, 200);
      },
    );
    final route = await service.fetchWalkingRoute(
      originLatitude: 13,
      originLongitude: 100,
      destinationLatitude: 13.01,
      destinationLongitude: 100.01,
    );
    expect(route.distanceMeters, 150);
    expect(route.duration, '123s');
    expect(route.encodedPolyline, 'fixture');
    await fetch();
    expect(tokens, 2);
    expect(requests, 2);
  });

  for (final entry in [
    (400, 'INVALID_ARGUMENT', CampusRouteError.invalidRequest),
    (401, 'APP_CHECK_REQUIRED', CampusRouteError.appCheck),
    (401, 'APP_CHECK_INVALID', CampusRouteError.appCheck),
    (404, 'NO_ROUTE', CampusRouteError.noRoute),
    (429, 'RESOURCE_EXHAUSTED', CampusRouteError.resourceExhausted),
    (502, 'ROUTES_UPSTREAM_ERROR', CampusRouteError.unavailable),
    (503, 'ROUTES_UNAVAILABLE', CampusRouteError.unavailable),
    (500, 'PRIVATE', CampusRouteError.invalidResponse),
    (302, 'REDIRECT', CampusRouteError.invalidResponse),
  ]) {
    test('maps ${entry.$1} ${entry.$2} without leaking response', () async {
      setup(
        handler: (_) async => http.Response(
          jsonEncode({'error': entry.$2, 'private': fixtureToken}),
          entry.$1,
        ),
      );
      await expectLater(fetch(), fails(entry.$3));
      expect(requests, 1);
      expect(
        CampusRouteException(entry.$3).toString(),
        isNot(contains(fixtureToken)),
      );
    });
  }

  test('malformed success rejected by existing CampusRoute contract', () async {
    for (final body in [
      '<html>secret</html>',
      'null',
      '[]',
      '{}',
      '{"distanceMeters":-1,"duration":"1s","encodedPolyline":"x"}',
      '{"distanceMeters":1.5,"duration":"1s","encodedPolyline":"x"}',
      '{"distanceMeters":1,"duration":"","encodedPolyline":"x"}',
      '{"distanceMeters":1,"duration":"1s","encodedPolyline":" "}',
    ]) {
      setup(handler: (_) async => http.Response(body, 200));
      await expectLater(fetch(), fails(CampusRouteError.invalidResponse));
    }
  });

  test('network failures sanitized and not retried', () async {
    setup(handler: (_) async => throw http.ClientException(fixtureToken));
    await expectLater(fetch(), fails(CampusRouteError.network));
    expect(requests, 1);
  });

  test('HTTP timeout is bounded without retry', () async {
    setup(
      timeout: const Duration(milliseconds: 5),
      handler: (_) => Completer<http.Response>().future,
    );
    await expectLater(fetch(), fails(CampusRouteError.network));
    expect(requests, 1);
  });

  test('token timeout prevents HTTP', () async {
    setup(
      timeout: const Duration(milliseconds: 5),
      token: () => Completer<String?>().future,
    );
    await expectLater(fetch(), fails(CampusRouteError.appCheck));
    expect(requests, 0);
  });

  test('invalid coordinates fail before App Check or HTTP', () async {
    setup();
    await expectLater(
      service.fetchWalkingRoute(
        originLatitude: double.nan,
        originLongitude: 100,
        destinationLatitude: 13,
        destinationLongitude: 100,
      ),
      fails(CampusRouteError.invalidRequest),
    );
    expect(tokens, 0);
    expect(requests, 0);
  });
}
