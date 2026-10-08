import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'csv_recording.dart';
import 'localization_engine.dart';
import 'location_source.dart';

class GpsLocalizationScreen extends StatefulWidget {
  const GpsLocalizationScreen({
    super.key,
    this.locationSource = const ExperimentLocationSource(),
    this.recordingDirectory,
  });
  final ExperimentLocationSource locationSource;
  final Directory? recordingDirectory;
  @override
  State<GpsLocalizationScreen> createState() => _GpsLocalizationScreenState();
}

class _GpsLocalizationScreenState extends State<GpsLocalizationScreen>
    with WidgetsBindingObserver {
  final _form = GlobalKey<FormState>();
  final _lat = TextEditingController(), _lon = TextEditingController();
  final _heading = TextEditingController(text: '0');
  final _accuracy = TextEditingController(text: '10');
  final _alpha = TextEditingController(text: '0.25');
  String _destination = 'N8', _status = 'พร้อมตั้งค่า — ยังไม่อ่านตำแหน่ง';
  bool _busy = false, _loading = true, _active = false;
  Future<void>? _stopTask;
  int _generation = 0;
  StreamSubscription<Position>? _locations;
  StreamSubscription<ServiceStatus>? _services;
  Timer? _watchdog;
  DateTime? _lastReceived;
  LocalizationEngine? _engine;
  LocationFix? _fix;
  Estimate? _estimate;
  CsvRecording? _recording;
  List<File> _files = [];
  Directory? _folder;
  int _samples = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final docs =
          widget.recordingDirectory ?? await getApplicationDocumentsDirectory();
      if (!mounted) return;
      _folder = Directory('${docs.path}/gps_localization_tests');
      for (final entry in {
        'lat': _lat,
        'lon': _lon,
        'heading': _heading,
        'accuracy': _accuracy,
        'alpha': _alpha,
      }.entries) {
        entry.value.text =
            prefs.getString('gps_experiment_${entry.key}') ?? entry.value.text;
      }
      await _refreshFiles();
    } catch (e) {
      _status = 'เปิดพื้นที่บันทึกไม่ได้: $e';
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _refreshFiles() async {
    if (_folder != null && await _folder!.exists()) {
      final files = await _folder!
          .list()
          .where((f) => f is File && f.path.endsWith('.csv'))
          .cast<File>()
          .toList();
      files.sort((a, b) => b.path.compareTo(a.path));
      if (mounted) setState(() => _files = files);
    }
  }

  Future<void> _start() async {
    if (_busy || _active || !_form.currentState!.validate()) return;
    if (!widget.locationSource.supported) {
      setState(() => _status = 'การทดลองนี้รองรับ Android เท่านั้น');
      return;
    }
    final generation = ++_generation;
    bool current() => mounted && generation == _generation;
    setState(() {
      _busy = true;
      _status = 'กำลังตรวจสิทธิ์และบริการตำแหน่ง';
    });
    try {
      final reference = GpsReference(
        double.parse(_lat.text),
        double.parse(_lon.text),
        double.parse(_heading.text),
        accuracyLimit: double.parse(_accuracy.text),
        alpha: double.parse(_alpha.text),
      );
      if (!await widget.locationSource.servicesEnabled()) {
        if (current()) {
          setState(
            () =>
                _status = 'location services disabled — เปิดบริการตำแหน่งก่อน',
          );
        }
        return;
      }
      if (!current()) return;
      var permission = await widget.locationSource.checkPermission();
      if (!current()) return;
      if (permission == LocationPermission.denied) {
        permission = await widget.locationSource.requestPermission();
      }
      if (!current()) return;
      if (permission != LocationPermission.whileInUse &&
          permission != LocationPermission.always) {
        setState(
          () => _status = permission == LocationPermission.deniedForever
              ? 'permission denied permanently — เปิดสิทธิ์ใน App Settings'
              : 'permission denied — ยังไม่ได้เริ่มบันทึก',
        );
        return;
      }
      final prefs = await SharedPreferences.getInstance();
      if (!current()) return;
      final saved = {
        'lat': _lat.text,
        'lon': _lon.text,
        'heading': _heading.text,
        'accuracy': _accuracy.text,
        'alpha': _alpha.text,
      };
      for (final entry in saved.entries) {
        await prefs.setString('gps_experiment_${entry.key}', entry.value);
      }
      if (!current()) return;
      _engine = LocalizationEngine(reference, destination: _destination);
      final recording = await CsvRecording.create(_folder!, _engine!);
      if (!current()) {
        await recording.close();
        return;
      }
      _recording = recording;
      _samples = 0;
      _fix = null;
      _estimate = null;
      _active = true;
      _lastReceived = DateTime.now();
      _status = 'no location available — รอสัญญาณตำแหน่ง';
      _locations = widget.locationSource.positions().listen(
        _onPosition,
        onError: (Object error) {
          unawaited(_stop('location error: $error'));
        },
        onDone: () {
          if (_active) unawaited(_stop('location stream ended'));
        },
      );
      _services = widget.locationSource.services().listen(
        (status) {
          if (status == ServiceStatus.disabled) {
            unawaited(_stop('location services disabled'));
          }
        },
        onError: (Object e) {
          unawaited(_stop('service status error: $e'));
        },
      );
      _watchdog = Timer.periodic(const Duration(seconds: 2), (_) {
        if (_active &&
            mounted &&
            DateTime.now().difference(_lastReceived!).inSeconds >= 15) {
          setState(() {
            _status = 'no location available — ไม่มี sample ใหม่ ≥15 วินาที';
            _estimate = null;
          });
        }
        if (_recording?.writeError != null) {
          unawaited(_stop('บันทึกผิดพลาด: ${_recording!.writeError}'));
        }
      });
    } catch (e) {
      if (current()) await _stop('เริ่มไม่ได้: $e');
    } finally {
      if (current()) setState(() => _busy = false);
    }
  }

  void _onPosition(Position p) {
    if (!_active || !mounted) return;
    final now = DateTime.now();
    final fix = LocationFix(
      timestamp: p.timestamp,
      latitude: p.latitude,
      longitude: p.longitude,
      accuracy: p.accuracy,
      // Geolocator's Android adapter encodes missing altitude as zero. Without
      // a hasAltitude flag, positive altitudeAccuracy is conservative evidence.
      altitude: p.altitude.isFinite && p.altitudeAccuracy > 0
          ? p.altitude
          : null,
      speed: p.speed.isFinite && p.speed >= 0 && p.speedAccuracy > 0
          ? p.speed
          : null,
      mocked: p.isMocked,
    );
    final estimate = _engine!.process(fix, now);
    _recording!.add(fix, estimate, now);
    setState(() {
      _fix = fix;
      _estimate = estimate;
      _lastReceived = now;
      _samples = _recording!.samples;
      _status = estimate.status;
    });
  }

  Future<void> _stop(String reason) =>
      _stopTask ??= _finishStop(reason).whenComplete(() => _stopTask = null);

  Future<void> _finishStop(String reason) async {
    ++_generation;
    _active = false;
    _watchdog?.cancel();
    _watchdog = null;
    final locations = _locations;
    _locations = null;
    final services = _services;
    _services = null;
    final recording = _recording;
    _recording = null;
    if (mounted) {
      setState(() {
        _busy = true;
        _status = reason;
      });
    }
    try {
      await locations?.cancel();
      await services?.cancel();
      await recording?.close();
      await _refreshFiles();
    } catch (e) {
      if (mounted) setState(() => _status = 'บันทึก/ปิด stream ไม่สำเร็จ: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if ((state == AppLifecycleState.paused ||
            state == AppLifecycleState.detached) &&
        (_active || _busy)) {
      unawaited(_stop('หยุดเมื่อแอปอยู่เบื้องหลัง — กด Start ใหม่ที่ N1'));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ++_generation;
    _active = false;
    _watchdog?.cancel();
    unawaited(_locations?.cancel());
    unawaited(_services?.cancel());
    final recording = _recording;
    if (recording != null) {
      unawaited(recording.close().catchError((Object _) {}));
    }
    for (final c in [_lat, _lon, _heading, _accuracy, _alpha]) {
      c.dispose();
    }
    super.dispose();
  }

  String _point(FloorPoint? p) => p == null
      ? '—'
      : '${p.x.toStringAsFixed(2)}, ${p.z.toStringAsFixed(2)} ม.';
  Widget _field(
    String label,
    TextEditingController controller,
    double min,
    double max,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: controller,
      enabled: !_active && !_busy,
      keyboardType: const TextInputType.numberWithOptions(
        decimal: true,
        signed: true,
      ),
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
      validator: (s) {
        final n = double.tryParse(s ?? '');
        return n == null || !n.isFinite || n < min || n > max
            ? 'กรอกค่าระหว่าง $min ถึง $max'
            : null;
      },
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('GPS Localization Test')),
    body: _loading
        ? const Center(child: CircularProgressIndicator())
        : SafeArea(
            child: Form(
              key: _form,
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  const Text(
                    'Developer experiment • ไม่ควบคุม AR\nเริ่มแต่ละรอบที่ N1 ใช้เฉพาะขณะเปิดหน้านี้',
                  ),
                  const Text(
                    'Android Fused Location preferred; อาจ fallback หากไม่มี Google Play services',
                  ),
                  const SizedBox(height: 16),
                  _field('N1 reference latitude', _lat, -84.999, 84.999),
                  _field('N1 reference longitude', _lon, -180, 180),
                  _field(
                    'Bearing ของ +Z / N1 → N2 จากทิศเหนือจริง (°)',
                    _heading,
                    0,
                    359.999,
                  ),
                  _field('Accuracy threshold (m)', _accuracy, .1, 100),
                  _field('Smoothing alpha (0–1)', _alpha, .01, 1),
                  DropdownButtonFormField<String>(
                    initialValue: _destination,
                    decoration: const InputDecoration(
                      labelText: 'เส้นทางทดลองจาก N1 (draft)',
                    ),
                    items: draftFloor4.keys
                        .where((id) => id != 'N1')
                        .map(
                          (id) => DropdownMenuItem(
                            value: id,
                            child: Text('N1 → $id'),
                          ),
                        )
                        .toList(),
                    onChanged: _active || _busy
                        ? null
                        : (v) => setState(() => _destination = v!),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _active || _busy || _folder == null
                        ? null
                        : _start,
                    child: const Text('Start Recording'),
                  ),
                  OutlinedButton(
                    onPressed: _active
                        ? () => _stop('หยุดแล้ว — บันทึก CSV อัตโนมัติ')
                        : null,
                    child: const Text('Stop Recording'),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _status,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: _active && _status == 'acceptable_accuracy'
                          ? Colors.greenAccent
                          : Colors.amberAccent,
                    ),
                  ),
                  const Text(
                    'acceptable_accuracy = ผ่าน threshold เท่านั้น ไม่ยืนยันว่าตำแหน่งจริงถูกต้อง',
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      TextButton(
                        onPressed: _active || _busy
                            ? null
                            : () async {
                                await Geolocator.openAppSettings();
                              },
                        child: const Text('App Settings'),
                      ),
                      TextButton(
                        onPressed: _active || _busy
                            ? null
                            : () async {
                                await Geolocator.openLocationSettings();
                              },
                        child: const Text('Location Settings'),
                      ),
                    ],
                  ),
                  SelectableText(
                    'Samples: $_samples\n'
                    'Latitude: ${_fix?.latitude ?? "—"}\nLongitude: ${_fix?.longitude ?? "—"}\n'
                    'Horizontal accuracy: ${_fix?.accuracy ?? "—"} m\n'
                    'Altitude: ${_fix?.altitude ?? "unavailable"} m\nSpeed: ${_fix?.speed ?? "unavailable"} m/s\n'
                    'Timestamp (UTC): ${_fix?.timestamp.toUtc().toIso8601String() ?? "—"}\n'
                    'Raw X/Z: ${_point(_estimate?.raw)}\nFiltered X/Z: ${_point(_estimate?.filtered)}\n'
                    'Map-matched X/Z: ${_point(_estimate?.match?.point)}\n'
                    'Nearest node: ${_estimate?.match?.nearestNode ?? "—"}\nNext node: ${_estimate?.match?.nextNode ?? "—"}\n'
                    'Progress: ${_estimate?.match?.progress.toStringAsFixed(1) ?? "—"} / ${_engine?.totalLength ?? "—"} m\n'
                    'Cross-track: ${_estimate?.match?.crossTrack.toStringAsFixed(1) ?? "—"} m\n'
                    'Mock location: ${_fix?.mocked ?? false}',
                  ),
                  const Divider(),
                  const Text(
                    'ไฟล์ใน app-private storage • ไม่ upload\nกด Copy CSV แล้ววางในไฟล์ .csv เพื่อวิเคราะห์',
                  ),
                  SelectableText(_folder?.path ?? 'ไม่มีพื้นที่บันทึก'),
                  for (final file in _files.take(20))
                    ListTile(
                      title: Text(file.uri.pathSegments.last),
                      subtitle: const Text('Copy CSV'),
                      enabled: !_active && !_busy,
                      onTap: () async {
                        try {
                          await Clipboard.setData(
                            ClipboardData(text: await file.readAsString()),
                          );
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('คัดลอก CSV แล้ว')),
                            );
                          }
                        } catch (e) {
                          if (mounted) {
                            setState(() => _status = 'อ่าน CSV ไม่ได้: $e');
                          }
                        }
                      },
                    ),
                ],
              ),
            ),
          ),
  );
}
