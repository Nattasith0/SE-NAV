import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_place.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_place_prediction.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_places_service.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_search_controller.dart';

const prediction = CampusPlacePrediction(
  placeId: 'test-id',
  primaryText: 'Library',
  secondaryText: 'Address',
  fullText: 'Library Address',
);
const place = CampusPlace(
  placeId: 'test-id',
  name: 'Library',
  formattedAddress: 'Address',
  latitude: 15,
  longitude: 100,
);

class FakePlaces extends CampusPlacesService {
  final queries = <String>[];
  final responses = <Completer<List<CampusPlacePrediction>>>[];
  final details = Completer<CampusPlace>();
  int ends = 0;
  @override
  Future<List<CampusPlacePrediction>> searchAutocomplete(
    String query, {
    double? latitude,
    double? longitude,
  }) {
    queries.add(query);
    final response = Completer<List<CampusPlacePrediction>>();
    responses.add(response);
    return response.future;
  }

  @override
  Future<CampusPlace> fetchPlace(String placeId) => details.future;
  @override
  Future<void> endSession() async {
    ends++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('threshold trims whitespace and counts Unicode characters', () {
    expect(CampusPlacesService.canSearch('  ab  '), false);
    expect(CampusPlacesService.canSearch('  abc  '), true);
    expect(CampusPlacesService.canSearch('😀😀'), false);
  });
  test('prediction mapping preserves text and ID', () {
    final value = CampusPlacePrediction.fromMap({
      'placeId': 'p',
      'primaryText': 'ห้องสมุด',
      'secondaryText': 'กรุงเทพ',
      'fullText': 'ห้องสมุด กรุงเทพ',
    });
    expect(value.placeId, 'p');
    expect(value.fullText, 'ห้องสมุด กรุงเทพ');
    expect(value.secondaryText, 'กรุงเทพ');
    expect(
      () => CampusPlacePrediction.fromMap({'placeId': ''}),
      throwsFormatException,
    );
  });
  test(
    'place mapping retains HTML attribution and rejects missing location',
    () {
      final data = <Object?, Object?>{
        'placeId': 'p',
        'name': 'Library',
        'formattedAddress': 'Address',
        'latitude': 15,
        'longitude': 100.5,
        'attributions': [
          'Listings by <a href="https://example.com">Provider</a>',
        ],
      };
      final result = CampusPlace.fromMap(data);
      expect(result.latitude, 15.0);
      expect(result.longitude, 100.5);
      expect(result.attributions.single, contains('<a href='));
      data.remove('latitude');
      expect(() => CampusPlace.fromMap(data), throwsFormatException);
      data['latitude'] = double.nan;
      expect(() => CampusPlace.fromMap(data), throwsFormatException);
    },
  );
  test(
    'channel uses one session for queries and selection, then rotates',
    () async {
      const channel = MethodChannel('se_nav_ar/places');
      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'searchAutocomplete') return <Object>[];
        if (call.method == 'fetchPlace') {
          return {
            'placeId': 'p',
            'name': 'Library',
            'latitude': 15.0,
            'longitude': 100.0,
          };
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final service = CampusPlacesService();
      await service.searchAutocomplete('ab');
      expect(calls, isEmpty);
      await service.searchAutocomplete('abc', latitude: 15, longitude: 100);
      await service.searchAutocomplete('abcd');
      await service.fetchPlace('p');
      await service.searchAutocomplete('new');
      final searches = calls
          .where((c) => c.method == 'searchAutocomplete')
          .toList();
      final fetch = calls.singleWhere((c) => c.method == 'fetchPlace');
      expect(
        searches[0].arguments['sessionId'],
        searches[1].arguments['sessionId'],
      );
      expect(fetch.arguments['sessionId'], searches[0].arguments['sessionId']);
      expect(
        searches[2].arguments['sessionId'],
        isNot(searches[0].arguments['sessionId']),
      );
      expect(searches[0].arguments['latitude'], 15);
      await service.endSession();
    },
  );
  testWidgets('debounce waits 400ms and older response cannot replace newer', (
    tester,
  ) async {
    final service = FakePlaces();
    final controller = CampusSearchController(service);
    addTearDown(controller.dispose);
    controller.search('ab');
    await tester.pump(const Duration(milliseconds: 500));
    expect(service.queries, isEmpty);
    controller.search('abc');
    await tester.pump(const Duration(milliseconds: 399));
    expect(service.queries, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    controller.search('abcd');
    await tester.pump(const Duration(milliseconds: 400));
    service.responses[1].complete([prediction]);
    await tester.pump();
    service.responses[0].complete([]);
    await tester.pump();
    expect(controller.predictions.single.placeId, 'test-id');
    expect(controller.status, CampusSearchStatus.results);
  });
  testWidgets('clear cancels timer and ignores an in-flight response', (
    tester,
  ) async {
    final service = FakePlaces();
    final controller = CampusSearchController(service);
    addTearDown(controller.dispose);
    controller.search('abc');
    await tester.pump(const Duration(milliseconds: 400));
    controller.search('');
    service.responses.single.complete([prediction]);
    await tester.pump();
    expect(controller.status, CampusSearchStatus.idle);
    expect(controller.predictions, isEmpty);
    expect(service.ends, 1);
  });
  testWidgets('new query invalidates in-flight selection', (tester) async {
    final service = FakePlaces();
    final controller = CampusSearchController(service);
    addTearDown(controller.dispose);
    controller.search('abc');
    await tester.pump(const Duration(milliseconds: 400));
    service.responses.single.complete([prediction]);
    await tester.pump();
    final selected = controller.select(prediction);
    controller.search('new');
    service.details.complete(place);
    await tester.pump();
    expect(await selected, false);
    expect(controller.selected, isNull);
    controller.search('');
  });
  testWidgets(
    'selection stores only details; disposal ignores pending errors',
    (tester) async {
      final service = FakePlaces();
      final controller = CampusSearchController(service);
      controller.search('abc');
      await tester.pump(const Duration(milliseconds: 400));
      service.responses.single.complete([prediction]);
      await tester.pump();
      final selection = controller.select(prediction);
      service.details.complete(place);
      await tester.pump();
      expect(await selection, true);
      expect(controller.predictions, isEmpty);
      expect(controller.selected, same(place));
      controller.search('next');
      await tester.pump(const Duration(milliseconds: 400));
      controller.dispose();
      service.responses.last.completeError(StateError('test failure'));
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );
}
