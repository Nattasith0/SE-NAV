import 'dart:async';
import 'dart:convert';

import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:http/http.dart' as http;

import 'campus_route.dart';

enum CampusRouteError {
  configuration,
  unsupportedMode,
  invalidRequest,
  appCheck,
  noRoute,
  resourceExhausted,
  unavailable,
  network,
  invalidResponse,
}

class CampusRouteException implements Exception {
  const CampusRouteException(this.error);
  final CampusRouteError error;

  @override
  String toString() => 'CampusRouteException: ${error.name}';
}

/// HTTPS proxy transport only; callers own UI and route presentation.
class CampusRouteService {
  CampusRouteService({
    http.Client? client,
    Future<String?> Function()? tokenProvider,
    this.proxyBaseUrl = const String.fromEnvironment('SE_NAV_ROUTES_PROXY_URL'),
    this.timeout = const Duration(seconds: 25),
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       _tokenProvider = tokenProvider ?? _currentToken;

  final http.Client _client;
  final bool _ownsClient;
  final Future<String?> Function() _tokenProvider;
  final String proxyBaseUrl;
  final Duration timeout;

  static Future<String?> _currentToken() =>
      FirebaseAppCheck.instance.getToken();

  Uri _endpoint(NavigationTravelMode mode) {
    final base = Uri.tryParse(proxyBaseUrl);
    if (base == null ||
        base.scheme != 'https' ||
        base.host.isEmpty ||
        base.host.toLowerCase() == 'routes.googleapis.com' ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment ||
        (base.path.isNotEmpty && base.path != '/')) {
      throw const CampusRouteException(CampusRouteError.configuration);
    }
    return base.replace(path: '/v1/routes/${mode.name}');
  }

  Future<CampusRoute> fetchRoute({
    required NavigationTravelMode mode,
    required double originLatitude,
    required double originLongitude,
    required double destinationLatitude,
    required double destinationLongitude,
  }) {
    return _fetchRoute(
      mode: mode,
      originLatitude: originLatitude,
      originLongitude: originLongitude,
      destinationLatitude: destinationLatitude,
      destinationLongitude: destinationLongitude,
    );
  }

  Future<CampusRoute> fetchWalkingRoute({
    required double originLatitude,
    required double originLongitude,
    required double destinationLatitude,
    required double destinationLongitude,
  }) => fetchRoute(
    mode: NavigationTravelMode.walk,
    originLatitude: originLatitude,
    originLongitude: originLongitude,
    destinationLatitude: destinationLatitude,
    destinationLongitude: destinationLongitude,
  );

  Future<CampusRoute> _fetchRoute({
    required NavigationTravelMode mode,
    required double originLatitude,
    required double originLongitude,
    required double destinationLatitude,
    required double destinationLongitude,
  }) async {
    final endpoint = _endpoint(mode);
    bool valid(double value, double limit) =>
        value.isFinite && value.abs() <= limit;
    if (!valid(originLatitude, 90) ||
        !valid(destinationLatitude, 90) ||
        !valid(originLongitude, 180) ||
        !valid(destinationLongitude, 180)) {
      throw const CampusRouteException(CampusRouteError.invalidRequest);
    }

    String? token;
    try {
      token = await _tokenProvider().timeout(timeout);
    } catch (_) {
      throw const CampusRouteException(CampusRouteError.appCheck);
    }
    if (token == null ||
        token.trim().isEmpty ||
        token.contains('\r') ||
        token.contains('\n')) {
      throw const CampusRouteException(CampusRouteError.appCheck);
    }

    final request = http.Request('POST', endpoint)
      // Never forward App Check credentials through a redirect.
      ..followRedirects = false
      ..headers.addAll({
        'Content-Type': 'application/json',
        'X-Firebase-AppCheck': token,
      })
      ..body = jsonEncode({
        'origin': {'latitude': originLatitude, 'longitude': originLongitude},
        'destination': {
          'latitude': destinationLatitude,
          'longitude': destinationLongitude,
        },
      });
    late http.Response response;
    try {
      response = await (() async {
        final streamed = await _client.send(request);
        return http.Response.fromStream(streamed);
      })().timeout(timeout);
    } catch (_) {
      // Never carry raw transport exceptions, headers or bodies into UI/logs.
      throw const CampusRouteException(CampusRouteError.network);
    }

    try {
      final data = jsonDecode(response.body);
      if (data is! Map<String, dynamic>) throw const FormatException();
      if (response.statusCode == 200) {
        return CampusRoute.fromMap(data, mode: mode);
      }
      final error = switch ((response.statusCode, data['error'])) {
        (400, 'INVALID_ARGUMENT') => CampusRouteError.invalidRequest,
        (401, 'APP_CHECK_REQUIRED' || 'APP_CHECK_INVALID') =>
          CampusRouteError.appCheck,
        (404, 'NO_ROUTE') => CampusRouteError.noRoute,
        (429, 'RESOURCE_EXHAUSTED') => CampusRouteError.resourceExhausted,
        (502, 'ROUTES_UPSTREAM_ERROR') ||
        (503, 'ROUTES_UNAVAILABLE') => CampusRouteError.unavailable,
        _ => CampusRouteError.invalidResponse,
      };
      throw CampusRouteException(error);
    } on CampusRouteException {
      rethrow;
    } catch (_) {
      throw const CampusRouteException(CampusRouteError.invalidResponse);
    }
  }

  /// An injected client remains owned by its caller.
  void close() {
    if (_ownsClient) _client.close();
  }
}
