import 'dart:async';
import 'package:flutter/foundation.dart';
import '../data/campus_place.dart';
import '../data/campus_place_prediction.dart';
import '../data/campus_places_service.dart';

enum CampusSearchStatus { idle, loading, results, empty, selecting, error }

/// Only active-screen data; revisions invalidate timers, searches and selections.
class CampusSearchController extends ChangeNotifier {
  CampusSearchController(this.service);
  final CampusPlacesService service;
  Timer? _timer;
  int _revision = 0;
  bool _disposed = false;
  CampusSearchStatus status = CampusSearchStatus.idle;
  List<CampusPlacePrediction> predictions = [];
  CampusPlace? selected;

  void search(String query, {double? latitude, double? longitude}) {
    if (_disposed) return;
    _timer?.cancel();
    final revision = ++_revision;
    if (status == CampusSearchStatus.selecting ||
        !CampusPlacesService.canSearch(query)) {
      unawaited(service.endSession());
    }
    selected = null;
    predictions = [];
    status = CampusPlacesService.canSearch(query)
        ? CampusSearchStatus.loading
        : CampusSearchStatus.idle;
    notifyListeners();
    if (status == CampusSearchStatus.idle) return;
    _timer = Timer(const Duration(milliseconds: 400), () async {
      try {
        final items = await service.searchAutocomplete(
          query,
          latitude: latitude,
          longitude: longitude,
        );
        if (_disposed || revision != _revision) return;
        predictions = items;
        status = items.isEmpty
            ? CampusSearchStatus.empty
            : CampusSearchStatus.results;
      } catch (_) {
        if (_disposed || revision != _revision) return;
        status = CampusSearchStatus.error;
      }
      notifyListeners();
    });
  }

  Future<bool> select(CampusPlacePrediction prediction) async {
    if (_disposed || status != CampusSearchStatus.results) return false;
    _timer?.cancel();
    final revision = ++_revision;
    predictions = [];
    status = CampusSearchStatus.selecting;
    notifyListeners();
    try {
      final place = await service.fetchPlace(prediction.placeId);
      if (_disposed || revision != _revision) return false;
      selected = place;
      status = CampusSearchStatus.idle;
      notifyListeners();
      return true;
    } catch (_) {
      if (_disposed || revision != _revision) return false;
      status = CampusSearchStatus.error;
      notifyListeners();
      return false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _revision++;
    _timer?.cancel();
    predictions = [];
    selected = null;
    unawaited(service.endSession());
    super.dispose();
  }
}
