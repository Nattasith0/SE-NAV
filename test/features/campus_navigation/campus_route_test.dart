import 'package:flutter_test/flutter_test.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_route.dart';

void main() {
  const valid = {
    'distanceMeters': 250,
    'duration': '180.5s',
    'encodedPolyline': 'test-encoded',
  };
  test('parses only requested route fields without decoding', () {
    final route = CampusRoute.fromMap(valid);
    expect(route.distanceMeters, 250);
    expect(route.duration, '180.5s');
    expect(route.encodedPolyline, 'test-encoded');
  });
  test('rejects invalid distances, durations and absent polylines', () {
    for (final bad in [
      {...valid, 'distanceMeters': -1},
      {...valid, 'distanceMeters': 1.2},
      {...valid, 'duration': '-1s'},
      {...valid, 'duration': '1 minute'},
      {...valid, 'duration': 'NaNs'},
      {...valid, 'duration': '1.1234567890s'},
      {...valid, 'encodedPolyline': ''},
      {...valid, 'encodedPolyline': null},
    ]) {
      expect(() => CampusRoute.fromMap(bad), throwsFormatException);
    }
  });
}
