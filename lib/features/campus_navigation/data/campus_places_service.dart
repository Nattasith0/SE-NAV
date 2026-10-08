import 'package:flutter/services.dart';
import 'campus_place.dart';
import 'campus_place_prediction.dart';

class CampusPlacesService {
  static const _channel = MethodChannel('se_nav_ar/places');
  static int _sequence = 0;
  String? _sessionId;

  static bool canSearch(String query) => query.trim().runes.length >= 3;

  Future<List<CampusPlacePrediction>> searchAutocomplete(
    String query, {
    double? latitude,
    double? longitude,
  }) async {
    if (!canSearch(query)) return [];
    final id = _sessionId ??=
        '${DateTime.now().microsecondsSinceEpoch}-${++_sequence}';
    final data = await _channel
        .invokeListMethod<Object?>('searchAutocomplete', {
          'sessionId': id,
          'query': query.trim(),
          'latitude': latitude,
          'longitude': longitude,
        })
        .timeout(const Duration(seconds: 20));
    return (data ?? [])
        .map(
          (value) =>
              CampusPlacePrediction.fromMap(value as Map<Object?, Object?>),
        )
        .toList(growable: false);
  }

  Future<CampusPlace> fetchPlace(String placeId) async {
    final id = _sessionId;
    if (id == null || placeId.trim().isEmpty) {
      throw const FormatException('Search again before selecting a place');
    }
    try {
      final data = await _channel
          .invokeMapMethod<Object?, Object?>('fetchPlace', {
            'sessionId': id,
            'placeId': placeId,
          })
          .timeout(const Duration(seconds: 20));
      if (data == null) throw const FormatException('Missing place');
      return CampusPlace.fromMap(data);
    } finally {
      if (_sessionId == id) _sessionId = null;
      await _end(id);
    }
  }

  Future<void> endSession() async {
    final id = _sessionId;
    _sessionId = null;
    if (id != null) await _end(id);
  }

  Future<void> _end(String id) async {
    try {
      await _channel
          .invokeMethod<void>('endSession', {'sessionId': id})
          .timeout(const Duration(seconds: 3));
    } catch (_) {
      // Closing a screen must also work when the native bridge is unavailable.
    }
  }
}
