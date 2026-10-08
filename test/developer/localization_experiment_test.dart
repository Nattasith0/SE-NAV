import 'dart:io';
import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:se_nav_ar/developer/localization_experiment/localization_engine.dart';
import 'package:se_nav_ar/developer/localization_experiment/csv_recording.dart';

void main() {
  final start = DateTime.utc(2026, 9, 7);
  LocationFix fix(double x, double z, int second, {double accuracy = 3}) =>
      LocationFix(
        timestamp: start.add(Duration(seconds: second)),
        latitude: z / 6378137 * 180 / math.pi,
        longitude: x / 6378137 * 180 / math.pi,
        accuracy: accuracy,
      );
  Estimate feed(
    LocalizationEngine engine,
    double x,
    double z,
    int second, {
    double accuracy = 3,
  }) => engine.process(
    fix(x, z, second, accuracy: accuracy),
    start.add(Duration(seconds: second)),
  );

  test('reference origin, east/north and clockwise true bearing signs', () {
    final north = GpsReference(0, 0, 0);
    expect(north.toFloor(0, 0).distance(const FloorPoint(0, 0)), 0);
    final n = north.toFloor(.0001, 0);
    expect(n.z, closeTo(11.132, .001));
    expect(n.x, 0);
    final eastHeading = GpsReference(0, 0, 90).toFloor(.0001, 0);
    expect(eastHeading.x, closeTo(-11.132, .001));
    expect(eastHeading.z, closeTo(0, .001));
    expect(GpsReference(0, 0, 90).toFloor(0, .0001).z, closeTo(11.132, .001));
    expect(() => GpsReference(double.nan, 0, 0), throwsArgumentError);
    expect(() => GpsReference(0, 0, 360), throwsArgumentError);
  });
  test('boundary jitter cannot accumulate non-consecutive segment votes', () {
    final e = LocalizationEngine(GpsReference(0, 0, 0, alpha: 1));
    for (var z = 0; z <= 10; z++) {
      feed(e, 0, z.toDouble(), z);
    }
    for (var t = 11; t < 30; t++) {
      final value = feed(e, 0, t.isOdd ? 11 : 9, t);
      expect(value.match!.nextNode, 'N2');
    }
  });
  test('connected branch walk reaches N12 without global segment search', () {
    final e = LocalizationEngine(
      GpsReference(0, 0, 0, alpha: 1),
      destination: 'N12',
    );
    var t = 0;
    for (var z = 0; z <= 40; z++) {
      feed(e, 0, z.toDouble(), t++);
    }
    for (var x = 1; x <= 30; x++) {
      feed(e, -x.toDouble(), 40, t++);
    }
    Estimate? last;
    for (var z = 39; z >= 35; z--) {
      last = feed(e, -30, z.toDouble(), t++);
    }
    expect(last!.match!.nearestNode, 'N12');
    expect(last.match!.progress, closeTo(75, .001));
  });
  test('reuse topology: N1-N8 length 70; N12 includes actual N6 branch', () {
    final e = LocalizationEngine(GpsReference(0, 0, 0));
    expect(e.nodes, ['N1', 'N2', 'N3', 'N4', 'N5', 'N6', 'N7', 'N8']);
    expect(e.totalLength, 70);
    expect(
      LocalizationEngine(GpsReference(0, 0, 0), destination: 'N12').nodes,
      ['N1', 'N2', 'N3', 'N4', 'N5', 'N6', 'N9', 'N10', 'N11', 'N12'],
    );
  });
  test('poor accuracy and stale fixes never seed or advance estimate', () {
    final e = LocalizationEngine(GpsReference(0, 0, 0));
    final poor = feed(e, 0, 0, 0, accuracy: 30);
    expect(poor.raw, isNotNull);
    expect(poor.filtered, isNull);
    expect(poor.match, isNull);
    expect(poor.status, 'poor_accuracy');
    expect(
      e.process(fix(0, 0, 0), start.add(const Duration(seconds: 30))).status,
      'stale_or_out_of_order',
    );
    expect(feed(e, 0, 0, 1).match!.progress, 0);
    expect(feed(e, 0, 0, 1).match, isNull);
  });
  test(
    'outlier, off-route, incorrect starting position and long gap rejected',
    () {
      final e = LocalizationEngine(GpsReference(0, 0, 0, alpha: 1));
      expect(feed(e, 0, 60, 0).status, 'start_near_N1');
      feed(e, 0, 0, 1);
      expect(feed(e, 0, 60, 2).status, 'outlier_jump');
      expect(feed(e, 0, 1, 3).match!.progress, closeTo(1, .001));
      expect(feed(e, 0, 1, 30).status, 'gap_restart_required');
      expect(
        feed(LocalizationEngine(GpsReference(0, 0, 0)), 10, 0, 0).status,
        'off_route',
      );
    },
  );
  test(
    'smoothing distinguishes raw from filtered and preserves bounded progress',
    () {
      final e = LocalizationEngine(GpsReference(0, 0, 0, alpha: .25));
      feed(e, 0, 0, 0);
      final v = feed(e, 0, 4, 1);
      expect(v.raw!.z, closeTo(4, .001));
      expect(v.filtered!.z, closeTo(1, .001));
      expect(v.match!.progress, closeTo(1, .001));
    },
  );
  test(
    'three consecutive adjacent votes; no distant segment jumps; whole walk',
    () {
      final e = LocalizationEngine(GpsReference(0, 0, 0, alpha: 1));
      for (var z = 0; z <= 10; z++) {
        feed(e, 0, z.toDouble(), z);
      }
      expect(feed(e, 0, 11, 11).match!.nextNode, 'N2');
      expect(feed(e, 0, 12, 12).match!.nextNode, 'N2');
      expect(feed(e, 0, 13, 13).match!.nextNode, 'N3');
      expect(feed(e, 0, 65, 14).match, isNull);
      Estimate? result;
      for (var z = 14; z <= 70; z++) {
        result = feed(e, 0, z.toDouble(), z + 1);
      }
      expect(result!.match!.progress, closeTo(70, .001));
      expect(result.match!.nearestNode, 'N8');
    },
  );
  test(
    'CSV retains rejected raw sample, blank match, metadata and disk file',
    () async {
      final dir = await Directory.systemTemp.createTemp('gps_csv_test');
      try {
        final e = LocalizationEngine(GpsReference(0, 0, 0));
        final recording = await CsvRecording.create(dir, e);
        recording.add(
          fix(1, 2, 0, accuracy: 50),
          feed(e, 1, 2, 0, accuracy: 50),
          start,
        );
        await recording.close();
        await recording.close();
        final lines = await recording.file.readAsLines();
        expect(lines.length, 2);
        expect(lines.first, csvFields);
        final row = lines[1].split(',');
        expect(row.length, 19);
        expect(row[6], isNotEmpty);
        expect(row[8], '');
        expect(row[10], '');
        expect(row[15], '"poor_accuracy"');
        expect(
          await File(recording.file.path.replaceAll('.csv', '.json')).exists(),
          isTrue,
        );
      } finally {
        await dir.delete(recursive: true);
      }
    },
  );
}
