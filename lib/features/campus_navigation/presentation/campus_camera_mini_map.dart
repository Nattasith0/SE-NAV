import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:se_nav_ar/core/constants/app_colors.dart';

import 'campus_navigation_session_controller.dart';

class CampusCameraMiniMap extends StatefulWidget {
  const CampusCameraMiniMap({super.key, required this.session});
  final CampusNavigationSessionController session;

  @override
  State<CampusCameraMiniMap> createState() => _CampusCameraMiniMapState();
}

class _CampusCameraMiniMapState extends State<CampusCameraMiniMap> {
  GoogleMapController? _controller;
  LatLng? _lastTarget;

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_update);
  }

  @override
  void didUpdateWidget(CampusCameraMiniMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      oldWidget.session.removeListener(_update);
      widget.session.addListener(_update);
      _update();
    }
  }

  void _update() {
    if (!mounted) return;
    setState(() {});
    unawaited(_follow());
  }

  Future<void> _follow() async {
    final target = widget.session.currentPosition;
    final controller = _controller;
    if (controller == null || target == null || target == _lastTarget) return;
    _lastTarget = target;
    try {
      await controller.moveCamera(CameraUpdate.newLatLng(target));
    } catch (_) {
      // The platform view may be closing at arrival or when returning to map.
      if (mounted) _lastTarget = null;
    }
  }

  @override
  void dispose() {
    widget.session.removeListener(_update);
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    if (session.status == CampusNavigationSessionStatus.arrived) {
      return const SizedBox.shrink();
    }
    final current = session.currentPosition;
    final target = current ?? session.routePoints.firstOrNull;
    if (target == null) return const SizedBox.shrink();
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: GoogleMap(
        initialCameraPosition: CameraPosition(target: target, zoom: 18.5),
        onMapCreated: (controller) {
          _controller = controller;
          unawaited(_follow());
        },
        myLocationEnabled: false,
        myLocationButtonEnabled: false,
        zoomControlsEnabled: false,
        compassEnabled: false,
        mapToolbarEnabled: false,
        scrollGesturesEnabled: false,
        rotateGesturesEnabled: false,
        tiltGesturesEnabled: false,
        zoomGesturesEnabled: false,
        markers: {
          if (current != null)
            Marker(
              markerId: const MarkerId('current'),
              position: current,
              icon: BitmapDescriptor.defaultMarkerWithHue(
                BitmapDescriptor.hueCyan,
              ),
            ),
          if (session.destination case final destination?)
            Marker(
              markerId: const MarkerId('destination'),
              position: destination,
            ),
        },
        polylines: {
          Polyline(
            polylineId: const PolylineId('route'),
            points: session.routePoints,
            color: AppColors.cyan,
            width: 4,
          ),
        },
      ),
    );
  }
}
