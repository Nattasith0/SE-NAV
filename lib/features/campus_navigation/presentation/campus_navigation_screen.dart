import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:se_nav_ar/core/constants/app_colors.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_location_service.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_places_service.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_place_prediction.dart';
import 'campus_search_controller.dart';
import '../data/campus_place.dart';
import '../data/campus_route.dart';
import '../data/campus_route_service.dart';
import 'campus_route_preview_controller.dart';
import 'campus_route_preview_format.dart';
import 'campus_ar_navigation_screen.dart';
import 'campus_navigation_session_controller.dart';
import 'campus_reroute_controller.dart';
import 'drive_navigation_screen.dart';

class CampusNavigationScreen extends StatefulWidget {
  const CampusNavigationScreen({super.key, this.routeService});
  final CampusRouteService? routeService;

  @override
  State<CampusNavigationScreen> createState() => _CampusNavigationScreenState();
}

class _CampusNavigationScreenState extends State<CampusNavigationScreen> {
  final _locationService = CampusLocationService();
  final _search = CampusSearchController(CampusPlacesService());
  final _searchText = TextEditingController();
  late final CampusRouteService _routeService;
  late final CampusRoutePreviewController _preview;
  late final CampusNavigationSessionController _navigationSession;
  late final CampusRerouteController _reroute;
  CampusPlace? _previewDestination;
  GoogleMapController? _mapController;
  CampusLocationResult? _location;
  NavigationTravelMode _mode = NavigationTravelMode.walk;
  bool _loading = false;
  bool _cameraFailed = false;

  @override
  void initState() {
    super.initState();

    _routeService = widget.routeService ?? CampusRouteService();
    _preview = CampusRoutePreviewController(_routeService);
    _preview.addListener(_previewChanged);
    _navigationSession = CampusNavigationSessionController(_locationService);
    _navigationSession.addListener(_navigationSessionChanged);
    _reroute = CampusRerouteController(
      _navigationSession,
      ({
        required originLatitude,
        required originLongitude,
        required destinationLatitude,
        required destinationLongitude,
      }) => _routeService.fetchRoute(
        mode: _navigationSession.mode,
        originLatitude: originLatitude,
        originLongitude: originLongitude,
        destinationLatitude: destinationLatitude,
        destinationLongitude: destinationLongitude,
      ),
    );
    _reroute.addListener(_rerouteChanged);
    _search.addListener(_searchChanged);
    unawaited(_refreshLocation());
  }

  void _searchChanged() {
    if (!identical(_previewDestination, _search.selected)) {
      _previewDestination = _search.selected;
      if (_navigationSession.status != CampusNavigationSessionStatus.idle) {
        unawaited(_endNavigation().then((_) => _requestPreview()));
      } else {
        unawaited(_requestPreview());
      }
    }
    if (mounted) setState(() {});
  }

  LatLng? get _previewOrigin {
    final p = _location?.position;
    if (_location?.status != CampusLocationStatus.connected ||
        p == null ||
        !p.latitude.isFinite ||
        !p.longitude.isFinite ||
        p.latitude.abs() > 90 ||
        p.longitude.abs() > 180) {
      return null;
    }

    return LatLng(p.latitude, p.longitude);
  }

  Future<void> _requestPreview() => _preview.load(
    origin: _previewOrigin,
    destination: _search.selected,
    mode: _mode,
  );

  void _previewChanged() {
    if (!mounted) return;
    setState(() {});
    if (_preview.status == CampusRoutePreviewStatus.success) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _preview.status == CampusRoutePreviewStatus.success) {
          unawaited(_moveToLocation());
        }
      });
    }
  }

  void _navigationSessionChanged() {
    if (!mounted) return;
    setState(() {});
  }

  void _rerouteChanged() {
    if (!mounted) return;
    setState(() {});
  }

  bool get _canStartNavigation =>
      _navigationSession.status == CampusNavigationSessionStatus.idle &&
      _preview.status == CampusRoutePreviewStatus.success &&
      _preview.route?.mode == _mode &&
      _preview.points.length >= 2 &&
      _previewOrigin != null &&
      _search.selected != null;

  Future<void> _startNavigation() async {
    if (!_canStartNavigation) return;

    final route = _preview.route;
    final destination = _search.selected;

    if (route == null || destination == null) return;

    await _navigationSession.start(
      route: route,
      points: _preview.points,
      destination: LatLng(destination.latitude, destination.longitude),
    );
    if (mounted &&
        _navigationSession.isNavigating &&
        _navigationSession.mode == NavigationTravelMode.walk) {
      await _openArNavigation();
    }
  }

  Future<void> _endNavigation() => _navigationSession.end();

  Future<void> _openArNavigation() async {
    if (!mounted ||
        !_navigationSession.isNavigating ||
        _navigationSession.mode != NavigationTravelMode.walk) {
      return;
    }

    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CampusArNavigationScreen(
          session: _navigationSession,
          force2d: true,
        ),
      ),
    );
  }

  void _queryChanged(String query) {
    final position = _location?.position;
    _search.search(
      query,
      latitude: position?.latitude,
      longitude: position?.longitude,
    );
  }

  Future<void> _selectPrediction(CampusPlacePrediction prediction) async {
    final selected = await _search.select(prediction);
    if (!mounted || !selected) return;
    _searchText.text = _search.selected!.name;
    FocusScope.of(context).unfocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_moveToLocation());
    });
  }

  Future<void> _refreshLocation() async {
    if (_loading) return;
    _preview.clear();
    setState(() {
      _loading = true;
      _location = null;
      _cameraFailed = false;
    });
    final result = await _locationService.getCurrentLocation();
    if (!mounted) return;
    setState(() {
      _location = result;
      _loading = false;
    });
    unawaited(_requestPreview());
    await _moveToLocation();
  }

  Future<void> _moveToLocation() async {
    final controller = _mapController;
    final position = _location?.position;
    final destination = _search.selected;
    if (!mounted ||
        controller == null ||
        (position == null && destination == null)) {
      return;
    }
    try {
      CameraUpdate update;
      if (_preview.points.isNotEmpty) {
        final destinationPoint = destination == null
            ? null
            : LatLng(destination.latitude, destination.longitude);

        final points = [..._preview.points, ?_previewOrigin, ?destinationPoint];
        final south = points.map((p) => p.latitude).reduce(math.min);
        final north = points.map((p) => p.latitude).reduce(math.max);
        final longitudes = points.map((p) => p.longitude).toList()..sort();
        // Exclude the largest longitude gap, including routes across the dateline.
        var gap = -1.0;
        var west = longitudes.first;
        var east = longitudes.last;
        for (var i = 0; i < longitudes.length; i++) {
          final next = (i + 1) % longitudes.length;
          final size =
              (next == 0 ? longitudes.first + 360 : longitudes[next]) -
              longitudes[i];
          if (size > gap) {
            gap = size;
            west = longitudes[next];
            east = longitudes[i];
          }
        }
        update = north - south < 0.00001 && 360 - gap < 0.00001
            ? CameraUpdate.newLatLngZoom(points.first, 17)
            : CameraUpdate.newLatLngBounds(
                LatLngBounds(
                  southwest: LatLng(south, west),
                  northeast: LatLng(north, east),
                ),
                48,
              );
      } else if (destination != null &&
          position != null &&
          ((destination.latitude - position.latitude).abs() > 0.00001 ||
              (destination.longitude - position.longitude).abs() > 0.00001)) {
        var west = math.min(destination.longitude, position.longitude);
        var east = math.max(destination.longitude, position.longitude);
        if (east - west > 180) {
          final swap = west;
          west = east;
          east = swap;
        }
        update = CameraUpdate.newLatLngBounds(
          LatLngBounds(
            southwest: LatLng(
              math.min(destination.latitude, position.latitude),
              west,
            ),
            northeast: LatLng(
              math.max(destination.latitude, position.latitude),
              east,
            ),
          ),
          48,
        );
      } else {
        update = CameraUpdate.newLatLngZoom(
          LatLng(
            destination?.latitude ?? position!.latitude,
            destination?.longitude ?? position!.longitude,
          ),
          17.0,
        );
      }
      await controller.animateCamera(update);
    } catch (_) {
      if (mounted && identical(controller, _mapController)) {
        setState(() => _cameraFailed = true);
      }
    }
  }

  @override
  void dispose() {
    _preview.removeListener(_previewChanged);
    _preview.dispose();
    _reroute.removeListener(_rerouteChanged);
    _reroute.dispose();
    _navigationSession.removeListener(_navigationSessionChanged);
    _navigationSession.dispose();
    if (widget.routeService == null) _routeService.close();
    _search.removeListener(_searchChanged);
    _search.dispose();
    _searchText.dispose();
    // GoogleMap owns and disposes its controller; release our borrowed reference.
    _mapController = null;
    super.dispose();
  }

  String get _locationText {
    if (_loading) return 'กำลังค้นหาตำแหน่ง...';
    return switch (_location?.status) {
      CampusLocationStatus.connected => 'เชื่อมต่อแล้ว',
      CampusLocationStatus.servicesDisabled => 'ปิดบริการตำแหน่ง',
      CampusLocationStatus.denied => 'ไม่ได้รับอนุญาตให้เข้าถึงตำแหน่ง',
      _ => 'ไม่สามารถค้นหาตำแหน่งได้ กรุณาลองใหม่',
    };
  }

  @override
  Widget build(BuildContext context) {
    if (_navigationSession.mode == NavigationTravelMode.drive &&
        _navigationSession.status != CampusNavigationSessionStatus.idle) {
      return DriveNavigationScreen(
        session: _navigationSession,
        reroute: _reroute,
        destination: _search.selected,
        onEnd: _endNavigation,
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('SE-NAV')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              'Navigation',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            const SizedBox(height: 8),
            const Text(
              'ค้นหาสถานที่และวางเส้นทาง',
              style: TextStyle(color: AppColors.muted),
            ),
            const SizedBox(height: 16),
            SegmentedButton<NavigationTravelMode>(
              segments: const [
                ButtonSegment(
                  value: NavigationTravelMode.walk,
                  label: Text('เดิน'),
                  icon: Icon(Icons.directions_walk),
                ),
                ButtonSegment(
                  value: NavigationTravelMode.drive,
                  label: Text('ขับรถ'),
                  icon: Icon(Icons.directions_car),
                ),
              ],
              selected: {_mode},
              onSelectionChanged: _navigationSession.isActive
                  ? null
                  : (values) {
                      setState(() => _mode = values.single);
                      unawaited(_requestPreview());
                    },
            ),
            const SizedBox(height: 24),
            TextField(
              controller: _searchText,
              onChanged: _queryChanged,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'ค้นหาสถานที่หรือที่อยู่...',
                filled: true,
                fillColor: AppColors.card,
                prefixIcon: const Icon(
                  Icons.search_rounded,
                  color: AppColors.cyan,
                ),
                suffixIcon: _searchText.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'ล้างการค้นหา',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () {
                          _searchText.clear();
                          _queryChanged('');
                        },
                      ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: const BorderSide(color: AppColors.line),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: const BorderSide(color: AppColors.cyan),
                ),
              ),
            ),
            if (_search.status != CampusSearchStatus.idle)
              _buildSearchResults(),
            const SizedBox(height: 16),
            Container(
              height: 300,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: AppColors.card,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppColors.line),
              ),
              child: GoogleMap(
                // Initial fallback only, until Current Fused Location is available.
                initialCameraPosition: const CameraPosition(
                  target: LatLng(15.8700, 100.9925),
                  zoom: 5.5,
                ),
                onMapCreated: (controller) {
                  if (!mounted) return;
                  _mapController = controller;
                  unawaited(_moveToLocation());
                },
                // A successful fix implies foreground permission was granted.
                myLocationEnabled:
                    _location?.status == CampusLocationStatus.connected,
                myLocationButtonEnabled: false,
                mapToolbarEnabled: false,
                zoomControlsEnabled: false,
                compassEnabled: false,
                // The summary panel is below the map, so it never covers geometry.
                polylines: {
                  if (_navigationSession.status !=
                      CampusNavigationSessionStatus.idle) ...{
                    if (_navigationSession.traveledPoints.length >= 2)
                      Polyline(
                        polylineId: const PolylineId('walking-traveled'),
                        points: _navigationSession.traveledPoints,
                        color: AppColors.muted,
                        width: 4,
                        startCap: Cap.roundCap,
                        endCap: Cap.roundCap,
                        jointType: JointType.round,
                      ),
                    if (_navigationSession.remainingPoints.length >= 2)
                      Polyline(
                        polylineId: const PolylineId('walking-remaining'),
                        points: _navigationSession.remainingPoints,
                        color: AppColors.cyan,
                        width: 5,
                        startCap: Cap.roundCap,
                        endCap: Cap.roundCap,
                        jointType: JointType.round,
                      ),
                  } else if (_preview.status ==
                      CampusRoutePreviewStatus.success)
                    Polyline(
                      polylineId: const PolylineId('walking-preview'),
                      points: _preview.points,
                      color: AppColors.cyan,
                      width: 5,
                      startCap: Cap.roundCap,
                      endCap: Cap.roundCap,
                      jointType: JointType.round,
                    ),
                },
                markers: {
                  if (_search.selected case final place?)
                    Marker(
                      markerId: const MarkerId('destination'),
                      position: LatLng(place.latitude, place.longitude),
                      icon: BitmapDescriptor.defaultMarkerWithHue(
                        BitmapDescriptor.hueRed,
                      ),
                    ),
                },
              ),
            ),
            const SizedBox(height: 20),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(
                Icons.my_location_outlined,
                color: AppColors.muted,
              ),
              title: const Text('ตำแหน่งปัจจุบัน'),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _locationText,
                    style: const TextStyle(color: AppColors.muted),
                  ),
                  if (_location?.position case final position?)
                    if (position.accuracy.isFinite && position.accuracy >= 0)
                      Text(
                        'ความแม่นยำ ±${position.accuracy.round()} ม.',
                        style: const TextStyle(
                          color: AppColors.muted,
                          fontSize: 12,
                        ),
                      ),
                  if (_cameraFailed)
                    const Text('เลื่อนแผนที่ไม่สำเร็จ กรุณาลองใหม่'),
                ],
              ),
              trailing: IconButton(
                tooltip: 'ค้นหาตำแหน่งอีกครั้ง',
                onPressed:
                    _loading ||
                        _navigationSession.status !=
                            CampusNavigationSessionStatus.idle
                    ? null
                    : _refreshLocation,
                icon: const Icon(Icons.refresh_rounded),
                color: AppColors.cyan,
              ),
            ),
            const SizedBox(height: 16),
            if (_search.selected case final place?)
              Container(
                margin: const EdgeInsets.only(bottom: 16),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.card,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.line),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'จุดหมาย',
                      style: TextStyle(color: AppColors.muted),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      place.name,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    if (place.formattedAddress.isNotEmpty)
                      Text(place.formattedAddress),
                    const SizedBox(height: 12),
                    _buildRouteSummary(),
                    // Compact attribution remains visible even when the map scrolls off-screen.
                    const Padding(
                      padding: EdgeInsets.only(top: 12),
                      child: _GoogleMapsAttribution(),
                    ),
                    if (place.attributions.isNotEmpty)
                      SizedBox(
                        height: 96,
                        child: AndroidView(
                          key: ValueKey(place.placeId),
                          viewType: 'se_nav_ar/places-attribution',
                          creationParams: {
                            'html': place.attributions.join('<br>'),
                          },
                          creationParamsCodec: const StandardMessageCodec(),
                        ),
                      ),
                  ],
                ),
              ),
            if (_navigationSession.isNavigating &&
                _navigationSession.mode == NavigationTravelMode.walk) ...[
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: _openArNavigation,
                  icon: const Icon(Icons.camera_alt_outlined),
                  label: const Text('เปิดกล้องนำทาง 2D'),
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (_navigationSession.status == CampusNavigationSessionStatus.idle)
              ElevatedButton(
                onPressed: _canStartNavigation ? _startNavigation : null,
                child: const Text('เริ่มนำทาง'),
              )
            else
              OutlinedButton(
                onPressed: _endNavigation,
                child: const Text('สิ้นสุดการนำทาง'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildRouteSummary() {
    if (_navigationSession.status != CampusNavigationSessionStatus.idle) {
      return _buildNavigationSummary();
    }

    switch (_preview.status) {
      case CampusRoutePreviewStatus.idle:
        return const Text(
          'ต้องมีตำแหน่งปัจจุบันเพื่อดูเส้นทาง',
          style: TextStyle(color: AppColors.muted),
        );
      case CampusRoutePreviewStatus.loading:
        return const Row(
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 12),
            Expanded(child: Text('กำลังค้นหาเส้นทาง...')),
          ],
        );
      case CampusRoutePreviewStatus.error:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(campusRouteErrorText(_preview.error)),
            TextButton(
              onPressed: _previewOrigin == null ? null : _requestPreview,
              child: const Text('ลองค้นหาเส้นทางอีกครั้ง'),
            ),
          ],
        );
      case CampusRoutePreviewStatus.success:
        final route = _preview.route!;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${route.mode.label} • ETA ${formatCampusWalkingTime(route.duration)}',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(color: AppColors.cyan),
            ),
            Text('ระยะทาง ${formatCampusDistance(route.distanceMeters)}'),
            const SizedBox(height: 8),
            Text(
              route.mode == NavigationTravelMode.walk
                  ? 'เส้นทางเดินอาจแตกต่างจากสภาพทางจริง โปรดสังเกตทางเดินและสภาพแวดล้อม'
                  : 'โปรดปฏิบัติตามป้ายจราจรและสภาพถนนจริง',
              style: TextStyle(color: AppColors.muted, fontSize: 12),
            ),
          ],
        );
    }
  }

  Widget _buildNavigationSummary() {
    switch (_navigationSession.status) {
      case CampusNavigationSessionStatus.idle:
        return const SizedBox.shrink();
      case CampusNavigationSessionStatus.navigating:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'กำลังนำทาง • ${_navigationSession.mode.label}',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(color: AppColors.cyan),
            ),
            const SizedBox(height: 4),

            if (_navigationSession.isOffRoute) ...[
              const Text(
                'ออกนอกเส้นทาง',
                style: TextStyle(
                  color: Colors.orangeAccent,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'ห่างจากเส้นทางประมาณ '
                '${_navigationSession.distanceFromRouteMeters.round()} ม.',
                style: const TextStyle(color: AppColors.muted),
              ),
              const SizedBox(height: 6),
              if (_reroute.status == CampusRerouteStatus.requesting)
                const Row(
                  children: [
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 8),
                    Expanded(child: Text('กำลังค้นหาเส้นทางใหม่...')),
                  ],
                )
              else if (_reroute.status == CampusRerouteStatus.error)
                const Text(
                  'ค้นหาเส้นทางใหม่ไม่สำเร็จ ระบบจะลองอีกครั้งเมื่อครบช่วงรอ',
                  style: TextStyle(color: Colors.orangeAccent, fontSize: 12),
                )
              else
                const Text(
                  'กำลังตรวจสอบเส้นทางใหม่',
                  style: TextStyle(color: AppColors.muted, fontSize: 12),
                ),
              const SizedBox(height: 8),
            ],

            Text(
              _navigationSession.remainingDistanceMeters == 0
                  ? 'ใกล้ถึงจุดหมาย'
                  : 'เหลือประมาณ ${formatCampusDistance(_navigationSession.remainingDistanceMeters)}',
            ),
            Text(
              'ประมาณ '
              '${formatCampusWalkingTime('${_navigationSession.remainingDurationSeconds}s')}',
            ),
            const SizedBox(height: 8),
            Text(
              _navigationSession.mode == NavigationTravelMode.walk
                  ? 'ระบบกำลังติดตามตำแหน่งขณะเดิน โปรดสังเกตทางเดินและสภาพแวดล้อม'
                  : 'ระบบกำลังติดตามตำแหน่งขณะขับรถ โปรดปฏิบัติตามป้ายจราจรและสภาพถนนจริง',
              style: TextStyle(color: AppColors.muted, fontSize: 12),
            ),
          ],
        );
      case CampusNavigationSessionStatus.arrived:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'ถึงจุดหมายแล้ว',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(color: AppColors.cyan),
            ),
            const SizedBox(height: 4),
            const Text(
              'การติดตามตำแหน่งสำหรับการนำทางหยุดแล้ว',
              style: TextStyle(color: AppColors.muted, fontSize: 12),
            ),
          ],
        );
      case CampusNavigationSessionStatus.error:
        final message = switch (_navigationSession.locationError) {
          CampusLocationStatus.servicesDisabled =>
            'บริการตำแหน่งถูกปิด จึงไม่สามารถนำทางต่อได้',
          CampusLocationStatus.denied =>
            'ไม่ได้รับอนุญาตให้เข้าถึงตำแหน่ง จึงไม่สามารถนำทางต่อได้',
          _ => 'ไม่สามารถติดตามตำแหน่งสำหรับการนำทางได้',
        };
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'การนำทางหยุดชั่วคราว',
              style: TextStyle(color: AppColors.muted),
            ),
            const SizedBox(height: 4),
            Text(message),
          ],
        );
    }
  }

  Widget _buildSearchResults() => Container(
    margin: const EdgeInsets.only(top: 8),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: AppColors.line),
    ),
    // Paint prediction ink above the panel's existing decorated background.
    child: Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_search.status == CampusSearchStatus.loading ||
              _search.status == CampusSearchStatus.selecting)
            Row(
              children: [
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _search.status == CampusSearchStatus.selecting
                        ? 'กำลังโหลดจุดหมาย...'
                        : 'กำลังค้นหา...',
                  ),
                ),
              ],
            ),
          if (_search.status == CampusSearchStatus.empty)
            const Text('ไม่พบสถานที่ที่ตรงกับคำค้น'),
          if (_search.status == CampusSearchStatus.error) ...[
            const Text('ค้นหาสถานที่ไม่สำเร็จ กรุณาลองใหม่'),
            TextButton(
              onPressed: () => _queryChanged(_searchText.text),
              child: const Text('ลองใหม่'),
            ),
          ],
          if (_search.predictions.isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: ListView(
                shrinkWrap: true,
                primary: false,
                children: [
                  for (final item in _search.predictions)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(
                        Icons.place_outlined,
                        color: AppColors.cyan,
                      ),
                      title: Text(item.primaryText),
                      subtitle: item.secondaryText.isEmpty
                          ? null
                          : Text(item.secondaryText),
                      onTap: () => _selectPrediction(item),
                    ),
                ],
              ),
            ),
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: _GoogleMapsAttribution(),
          ),
        ],
      ),
    ),
  );
}

class _GoogleMapsAttribution extends StatelessWidget {
  const _GoogleMapsAttribution();
  @override
  Widget build(BuildContext context) => const Text(
    'Google Maps',
    maxLines: 1,
    style: TextStyle(
      color: Colors.white,
      fontSize: 12,
      fontWeight: FontWeight.w400,
      fontStyle: FontStyle.normal,
      letterSpacing: 0,
    ),
  );
}
