import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../../core/constants/app_colors.dart';
import '../data/campus_place.dart';
import '../data/drive_tts_engine.dart';
import 'campus_ar_route_turn_detector.dart';
import 'campus_navigation_session_controller.dart';
import 'campus_reroute_controller.dart';
import 'campus_route_preview_format.dart';
import 'drive_navigation_controller.dart';
import 'drive_voice_guidance_controller.dart';

class DriveNavigationScreen extends StatefulWidget {
  const DriveNavigationScreen({
    super.key,
    required this.session,
    required this.reroute,
    required this.destination,
    required this.onEnd,
    this.compassStream,
    this.ttsEngine,
  });

  final CampusNavigationSessionController session;
  final CampusRerouteController reroute;
  final CampusPlace? destination;
  final Future<void> Function() onEnd;
  final Stream<double?>? compassStream;
  final DriveTtsEngine? ttsEngine;

  @override
  State<DriveNavigationScreen> createState() => _DriveNavigationScreenState();
}

class _DriveNavigationScreenState extends State<DriveNavigationScreen>
    with WidgetsBindingObserver {
  late final DriveNavigationController _drive;
  late final DriveVoiceGuidanceController _voice;
  GoogleMapController? _map;
  Timer? _cameraTimer;
  bool _cameraBusy = false, _paused = false, _ending = false;
  String? _mapError;
  double _sheetSize = .24;
  final Map<int, Offset> _pointers = {};
  DateTime? _lastTouch;
  Offset? _lastTouchPosition;
  BitmapDescriptor? _vehicleIcon;

  bool get _arrived =>
      widget.session.status == CampusNavigationSessionStatus.arrived;

  bool get _nearArrival =>
      widget.session.isNavigating &&
      !widget.session.isOffRoute &&
      !widget.reroute.isRequesting &&
      widget.session.currentPosition != null &&
      widget.session.remainingDistanceMeters == 0;

  bool get _confirmingTurn {
    final turn = _drive.nextTurn;
    // Progress can pass a corner before the two distinct GPS fixes required
    // by the controller confirm passage. Do not keep commanding that old turn
    // at zero metres, or select the next one from scalar progress alone.
    return turn != null &&
        widget.session.isNavigating &&
        !widget.session.isOffRoute &&
        !widget.reroute.isRequesting &&
        widget.reroute.status != CampusRerouteStatus.error &&
        !widget.reroute.waitingForCooldown &&
        !_nearArrival &&
        widget.session.progressMeters >
            turn.candidate.routeProgressMeters +
                widget.session.progressRegressionToleranceMeters;
  }

  String get _arrivalTime {
    final time = DateTime.now().add(
      Duration(seconds: widget.session.remainingDurationSeconds),
    );
    return '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _drive = DriveNavigationController(
      widget.session,
      compassStream: widget.compassStream,
    );
    _drive.addListener(_changed);
    _voice = DriveVoiceGuidanceController(
      _drive,
      widget.reroute,
      widget.ttsEngine ?? FlutterDriveTtsEngine(),
    );
    widget.reroute.addListener(_changed);
    unawaited(_makeVehicleIcon());
  }

  Future<void> _makeVehicleIcon() async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final arrow = Path()
      ..moveTo(32, 4)
      ..lineTo(56, 56)
      ..lineTo(32, 44)
      ..lineTo(8, 56)
      ..close();
    canvas.drawPath(
      arrow,
      Paint()
        ..color = AppColors.navy
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6,
    );
    canvas.drawPath(arrow, Paint()..color = AppColors.cyan);
    final picture = recorder.endRecording();
    final image = await picture.toImage(64, 64);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    if (!mounted || bytes == null) return;
    setState(
      () => _vehicleIcon = BitmapDescriptor.bytes(
        bytes.buffer.asUint8List(),
        width: 36,
        height: 36,
      ),
    );
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    _scheduleCamera();
  }

  void _scheduleCamera() {
    if (_paused ||
        _map == null ||
        _arrived ||
        !widget.session.isNavigating ||
        _drive.mapState == DriveMapState.exploring) {
      return;
    }
    // Coalesce sensor bursts; always consume the latest position/bearing.
    _cameraTimer ??= Timer(const Duration(milliseconds: 250), () {
      _cameraTimer = null;
      unawaited(_follow());
    });
  }

  Future<void> _follow() async {
    final map = _map;
    final position = widget.session.currentPosition;
    if (!mounted ||
        _paused ||
        map == null ||
        position == null ||
        !widget.session.isNavigating ||
        _drive.mapState == DriveMapState.exploring) {
      return;
    }
    if (_cameraBusy) {
      _scheduleCamera();
      return;
    }
    _cameraBusy = true;
    try {
      final bearing = _drive.bearing ?? 0;
      await map.animateCamera(
        CameraUpdate.newCameraPosition(
          CameraPosition(
            target: DriveNavigationController.cameraTarget(
              position,
              bearing,
              aheadMeters: 60 * (1 - _sheetSize) / .76,
            ),
            bearing: bearing,
            zoom: 17.5,
            tilt: 40,
          ),
        ),
      );
      if (mounted) {
        setState(() => _mapError = null);
        _drive.completeRecenter();
      }
    } catch (_) {
      if (mounted) {
        setState(
          () =>
              _mapError = 'เลื่อนแผนที่ไม่สำเร็จ กดกลับสู่ตำแหน่งเพื่อลองใหม่',
        );
      }
    } finally {
      _cameraBusy = false;
    }
  }

  void _explore() {
    _cameraTimer?.cancel();
    _cameraTimer = null;
    _drive.explore();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _paused = state != AppLifecycleState.resumed;
    _drive.setPaused(_paused);
    if (_paused) {
      _cameraTimer?.cancel();
      _cameraTimer = null;
    } else {
      _scheduleCamera();
    }
  }

  Future<void> _end() async {
    if (_ending) return;
    setState(() => _ending = true);
    try {
      await _voice.stop();
      await widget.onEnd();
    } finally {
      if (mounted) setState(() => _ending = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.reroute.removeListener(_changed);
    _voice.dispose();
    _drive.removeListener(_changed);
    _drive.dispose();
    _cameraTimer?.cancel();
    _map = null; // GoogleMap owns its controller.
    super.dispose();
  }

  String get _instruction {
    if (_arrived) return 'ถึงจุดหมายแล้ว';
    if (widget.session.status == CampusNavigationSessionStatus.error) {
      return 'ไม่สามารถติดตามตำแหน่งได้';
    }
    if (widget.reroute.isRequesting) return 'กำลังค้นหาเส้นทางใหม่';
    if (widget.reroute.status == CampusRerouteStatus.error) {
      return 'ค้นหาเส้นทางใหม่ไม่สำเร็จ';
    }
    if (widget.reroute.waitingForCooldown) return 'กำลังรอค้นหาเส้นทางใหม่';
    if (widget.session.isOffRoute) return 'ออกนอกเส้นทาง';
    if (_nearArrival) return 'ใกล้ถึงจุดหมาย กำลังยืนยันตำแหน่ง';
    if (_confirmingTurn) return 'กำลังยืนยันจุดเลี้ยว';
    final turn = _drive.nextTurn;
    if (turn == null) return 'ตรงไปตามเส้นทาง';
    return turn.direction == CampusArTurnDirection.left
        ? 'เลี้ยวซ้าย'
        : 'เลี้ยวขวา';
  }

  IconData get _maneuverIcon {
    if (_arrived) return Icons.check_circle_outline;
    if (widget.session.isOffRoute) return Icons.route;
    if (_nearArrival) return Icons.flag_outlined;
    if (_confirmingTurn) return Icons.location_searching;
    final turn = _drive.nextTurn;
    if (turn == null) return Icons.straight;
    return turn.direction == CampusArTurnDirection.left
        ? Icons.turn_left
        : Icons.turn_right;
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final height = MediaQuery.sizeOf(context).height;
    final safe = MediaQuery.paddingOf(context);
    final position = session.currentPosition;
    final destination = session.destination;
    final turn = _arrived || _nearArrival || _confirmingTurn
        ? null
        : _drive.nextTurn;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_end());
      },
      child: Scaffold(
        body: Stack(
          children: [
            Positioned.fill(
              child: Listener(
                onPointerDown: (event) {
                  final now = DateTime.now();
                  if (_lastTouch != null &&
                      now.difference(_lastTouch!) <
                          const Duration(milliseconds: 350) &&
                      _lastTouchPosition != null &&
                      (event.position - _lastTouchPosition!).distance < 30) {
                    _explore(); // Double-tap zoom is also a manual camera gesture.
                  }
                  _lastTouch = now;
                  _lastTouchPosition = event.position;
                  _pointers[event.pointer] = event.position;
                  if (_pointers.length > 1) _explore();
                },
                onPointerMove: (event) {
                  final start = _pointers[event.pointer];
                  if (start != null && (event.position - start).distance > 8) {
                    _explore();
                  }
                },
                onPointerUp: (event) => _pointers.remove(event.pointer),
                onPointerCancel: (event) => _pointers.remove(event.pointer),
                child: GoogleMap(
                  key: const ValueKey('drive-map'),
                  initialCameraPosition: CameraPosition(
                    target:
                        position ??
                        session.routePoints.firstOrNull ??
                        destination ??
                        const LatLng(0, 0),
                    zoom: 17.5,
                  ),
                  onMapCreated: (map) {
                    _map = map;
                    _scheduleCamera();
                  },
                  myLocationEnabled: false,
                  myLocationButtonEnabled: false,
                  mapToolbarEnabled: false,
                  zoomControlsEnabled: false,
                  compassEnabled: false,
                  // Padding keeps attribution/controls clear of both HUD panels.
                  padding: EdgeInsets.fromLTRB(
                    12,
                    math.max(
                      safe.top + 110,
                      math.min(height * .30, height * (1 - _sheetSize) * .35),
                    ),
                    12,
                    height * _sheetSize + 12,
                  ),
                  polylines: {
                    if (session.routePoints.length >= 2)
                      Polyline(
                        polylineId: const PolylineId('drive-route'),
                        points: session.routePoints,
                        color: AppColors.muted,
                        width: 5,
                      ),
                    if (session.remainingPoints.length >= 2)
                      Polyline(
                        polylineId: const PolylineId('drive-remaining'),
                        points: session.remainingPoints,
                        color: session.isOffRoute
                            ? AppColors.muted
                            : AppColors.cyan,
                        width: 7,
                        jointType: JointType.round,
                        startCap: Cap.roundCap,
                        endCap: Cap.roundCap,
                      ),
                  },
                  markers: {
                    if (position != null)
                      Marker(
                        markerId: const MarkerId('vehicle'),
                        position: position,
                        icon:
                            _vehicleIcon ??
                            BitmapDescriptor.defaultMarkerWithHue(
                              BitmapDescriptor.hueAzure,
                            ),
                        flat: true,
                        rotation: _drive.bearing ?? 0,
                        anchor: const Offset(.5, .5),
                        zIndexInt: 2,
                      ),
                    if (destination != null)
                      Marker(
                        markerId: const MarkerId('drive-destination'),
                        position: destination,
                        icon: BitmapDescriptor.defaultMarkerWithHue(
                          BitmapDescriptor.hueRed,
                        ),
                      ),
                  },
                ),
              ),
            ),
            Positioned(
              top: safe.top + 12,
              left: 16,
              right: 16,
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.navy.withValues(alpha: .95),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppColors.line),
                ),
                child: Row(
                  children: [
                    Icon(_maneuverIcon, size: 40, color: AppColors.cyan),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _instruction,
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                              color: AppColors.text,
                            ),
                          ),
                          if (turn != null)
                            Text(
                              'อีก ${formatCampusDistance(turn.distanceToTurnMeters.round())}',
                              style: const TextStyle(color: AppColors.cyan),
                            ),
                          if (session.currentPosition == null &&
                              session.isNavigating)
                            const Text(
                              'กำลังรอตำแหน่ง',
                              style: TextStyle(color: AppColors.muted),
                            ),
                          if (widget.reroute.status ==
                              CampusRerouteStatus.error) ...[
                            Text(
                              campusRouteErrorText(widget.reroute.failure),
                              style: const TextStyle(
                                color: Colors.orangeAccent,
                              ),
                            ),
                            if (widget.reroute.waitingForCooldown)
                              const Text(
                                'รอช่วงพักการค้นหาก่อนลองใหม่',
                                style: TextStyle(color: AppColors.muted),
                              ),
                            TextButton(
                              onPressed: widget.reroute.canRetry
                                  ? () => unawaited(widget.reroute.retry())
                                  : null,
                              child: const Text('ลองค้นหาเส้นทางใหม่'),
                            ),
                          ],
                          if (_mapError != null)
                            Text(
                              _mapError!,
                              style: const TextStyle(
                                color: Colors.orangeAccent,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (!_arrived)
              Positioned(
                right: 16,
                bottom: height * _sheetSize + 16,
                child: FloatingActionButton.small(
                  heroTag: 'drive-recenter',
                  tooltip: 'กลับสู่ตำแหน่ง',
                  backgroundColor: AppColors.card,
                  foregroundColor: AppColors.cyan,
                  onPressed: _drive.recenter,
                  child: Icon(
                    _drive.mapState == DriveMapState.exploring
                        ? Icons.my_location_outlined
                        : Icons.navigation,
                  ),
                ),
              ),
            NotificationListener<DraggableScrollableNotification>(
              onNotification: (notification) {
                if ((notification.extent - _sheetSize).abs() > .005) {
                  setState(() => _sheetSize = notification.extent);
                  _scheduleCamera();
                }
                return false;
              },
              child: DraggableScrollableSheet(
                initialChildSize: .24,
                minChildSize: .24,
                maxChildSize: .64,
                snap: true,
                snapSizes: const [.24, .64],
                builder: (context, scroll) => Container(
                  decoration: BoxDecoration(
                    color: AppColors.navy,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(24),
                    ),
                    border: Border.all(color: AppColors.line),
                  ),
                  child: ListView(
                    controller: scroll,
                    padding: EdgeInsets.fromLTRB(20, 10, 20, safe.bottom + 20),
                    children: [
                      Center(
                        child: Container(
                          width: 42,
                          height: 4,
                          decoration: BoxDecoration(
                            color: AppColors.muted,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _arrived
                                      ? 'ถึงจุดหมายแล้ว'
                                      : 'ETA ${formatCampusWalkingTime('${session.remainingDurationSeconds}s')}',
                                  style: const TextStyle(
                                    fontSize: 20,
                                    color: AppColors.cyan,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                Text(
                                  'เหลือ ${formatCampusDistance(session.remainingDistanceMeters)}',
                                  style: const TextStyle(color: AppColors.text),
                                ),
                                if (!_arrived)
                                  Text(
                                    'ถึงประมาณ $_arrivalTime',
                                    style: const TextStyle(
                                      color: AppColors.muted,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          OutlinedButton(
                            onPressed: _ending ? null : _end,
                            child: Text(_arrived ? 'จบการนำทาง' : 'สิ้นสุด'),
                          ),
                        ],
                      ),
                      if (_sheetSize > .30) ...[
                        const Divider(height: 24),
                        Text(
                          widget.destination?.name ?? 'จุดหมาย',
                          style: const TextStyle(
                            fontSize: 18,
                            color: AppColors.text,
                          ),
                        ),
                        if (widget.destination case final place?) ...[
                          Text(
                            place.formattedAddress,
                            style: const TextStyle(color: AppColors.muted),
                          ),
                          if (place.attributions.isNotEmpty)
                            SizedBox(
                              height: 96,
                              child: AndroidView(
                                viewType: 'se_nav_ar/places-attribution',
                                creationParams: {
                                  'html': place.attributions.join('<br>'),
                                },
                                creationParamsCodec:
                                    const StandardMessageCodec(),
                              ),
                            ),
                        ],
                        const SizedBox(height: 16),
                        Text(
                          'ขับรถ • ${_arrived ? 'ถึงจุดหมายแล้ว' : 'ระยะคงเหลือ ${formatCampusDistance(session.remainingDistanceMeters)}'}',
                          style: const TextStyle(color: AppColors.muted),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          turn == null
                              ? _instruction
                              : '$_instruction อีก ${formatCampusDistance(turn.distanceToTurnMeters.round())}',
                          style: const TextStyle(color: AppColors.text),
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'คำแนะนำเลี้ยวคำนวณจากแนวเส้นทาง โปรดปฏิบัติตามป้ายจราจรและสภาพถนนจริง',
                          style: TextStyle(
                            color: AppColors.muted,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
