import 'dart:convert';
import 'dart:io';
import 'localization_engine.dart';

const csvFields =
    'timestamp,latitude,longitude,accuracy,altitude,speed,rawX,rawZ,'
    'filteredX,filteredZ,matchedX,matchedZ,nearestNode,nextNode,routeProgress,'
    'status,crossTrack,isMocked,receivedAt';

String csvRow(LocationFix fix, Estimate e, DateTime receivedAt) {
  String cell(Object? value) {
    if (value == null || (value is double && !value.isFinite)) return '';
    final text = value.toString();
    return '"${text.replaceAll('"', '""')}"';
  }

  return [
    fix.timestamp.toUtc().toIso8601String(),
    fix.latitude,
    fix.longitude,
    fix.accuracy,
    fix.altitude,
    fix.speed,
    e.raw?.x,
    e.raw?.z,
    e.filtered?.x,
    e.filtered?.z,
    e.match?.point.x,
    e.match?.point.z,
    e.match?.nearestNode,
    e.match?.nextNode,
    e.match?.progress,
    e.status,
    e.match?.crossTrack,
    fix.mocked,
    receivedAt.toUtc().toIso8601String(),
  ].map(cell).join(',');
}

class CsvRecording {
  CsvRecording._(this.file, this._sink);
  final File file;
  final IOSink _sink;
  int samples = 0;
  Object? writeError;
  Future<void>? _closing;
  static Future<CsvRecording> create(
    Directory folder,
    LocalizationEngine engine,
  ) async {
    await folder.create(recursive: true);
    final name = 'gps_${DateTime.now().toUtc().microsecondsSinceEpoch}';
    final file = File('${folder.path}/$name.csv');
    await File('${folder.path}/$name.json').writeAsString(
      jsonEncode({
        ...engine.reference.toJson(),
        'route': engine.nodes,
        'routeLengthMeters': engine.totalLength,
        'provider':
            'geolocator Android fused preferred; platform may fall back',
        'routeProgressUnit': 'meters',
        'altitudeUnit': 'meters; not floor detection',
      }),
      flush: true,
    );
    final recording = CsvRecording._(file, file.openWrite());
    // Attach immediately so asynchronous storage failures never go unhandled.
    recording._sink.done.catchError((Object e) {
      recording.writeError = e;
    });
    recording._sink.writeln(csvFields);
    return recording;
  }

  void add(LocationFix fix, Estimate estimate, DateTime receivedAt) {
    if (_closing != null || writeError != null) return;
    _sink.writeln(csvRow(fix, estimate, receivedAt));
    samples++;
  }

  Future<void> close() => _closing ??= _close();
  Future<void> _close() async {
    await _sink.flush();
    await _sink.close();
    if (writeError != null) throw FileSystemException('$writeError', file.path);
  }
}
