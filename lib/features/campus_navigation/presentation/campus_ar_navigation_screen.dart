import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:se_nav_ar/core/constants/app_colors.dart';

import '../data/campus_arcore_service.dart';
import 'campus_ar_direction_controller.dart';
import 'campus_camera_mini_map.dart';
import 'campus_arcore_live_view.dart';
import 'campus_ar_guidance_mode.dart';
import 'campus_ar_outdoor_confidence.dart';
import 'campus_ar_multi_waypoint_planner.dart';
import 'campus_ar_route_turn_detector.dart';
import 'campus_ar_route_waypoint_tracker.dart';
import 'campus_ar_turn_guidance_resolver.dart';
import 'campus_ar_route_visibility_gate.dart';
import 'campus_ar_world_arrow_stability.dart';
import 'campus_navigation_session_controller.dart';
import 'campus_route_preview_format.dart';

class CampusArNavigationScreen extends StatefulWidget {
  const CampusArNavigationScreen({
    super.key,
    required this.session,
    this.force2d = false,
  });

  // Debug/profile use the Mobile MVP. Release keeps the existing 3D default.
  // Explicitly opt in/out at build time; this does not change API configuration.
  static const outdoor3dEnabled = bool.fromEnvironment(
    'SE_NAV_OUTDOOR_3D',
    defaultValue: kReleaseMode,
  );

  final bool force2d;
  final CampusNavigationSessionController session;

  @override
  State<CampusArNavigationScreen> createState() =>
      _CampusArNavigationScreenState();
}

class _CampusArNavigationScreenState extends State<CampusArNavigationScreen>
    with WidgetsBindingObserver {
  bool get _outdoor3dEnabled =>
      CampusArNavigationScreen.outdoor3dEnabled && !widget.force2d;
  CameraController? _cameraController;
  late final CampusArDirectionController _direction;
  final CampusArCoreService _arCoreService = CampusArCoreService();
  CampusArCoreAvailability? _arCoreAvailability;
  CampusArCoreGeospatialSupport? _geospatialSupport;
  bool _arCoreChecking = true;
  bool _geospatialChecking = false;
  bool _geospatialSessionChecking = false;
  bool _geospatialSessionConfigured = false;
  String? _arCoreError;
  String? _geospatialError;
  String? _geospatialSessionError;
  bool _cameraLoading = true;
  String? _cameraError;
  int _cameraGeneration = 0;
  bool _nativeArCoreActive = false;
  CampusArCoreLiveState? _liveArCoreState;
  final CampusArWorldArrowStability _worldArrowStability =
      CampusArWorldArrowStability();
  final CampusArGuidanceModeResolver _guidanceModeResolver =
      const CampusArGuidanceModeResolver();
  bool _useWorldArrowGuidance = false;
  final CampusArRouteWaypointTracker _routeWaypointTracker =
      CampusArRouteWaypointTracker();
  final CampusArRouteTurnDetector _turnDetector =
      const CampusArRouteTurnDetector();
  final CampusArTurnGuidanceResolver _turnGuidanceResolver =
      const CampusArTurnGuidanceResolver();
  List<LatLng>? _turnRouteIdentity;
  List<CampusArRouteTurnCandidate> _turnCandidates =
      const <CampusArRouteTurnCandidate>[];
  CampusArUpcomingTurn? _upcomingTurn;
  final CampusArMultiWaypointPlanner _multiWaypointPlanner =
      const CampusArMultiWaypointPlanner();
  final CampusArRouteVisibilityGate _routeVisibilityGate =
      CampusArRouteVisibilityGate();
  final CampusArOutdoorConfidence _outdoorConfidence =
      CampusArOutdoorConfidence();
  CampusArRouteGuidance? _routeGuidance;
  List<CampusArWaypointRenderTarget> _waypointRenderPlan =
      const <CampusArWaypointRenderTarget>[];
  bool _routeVisible = false;
  bool _outdoorConfirmed = false;
  CampusArGuidanceDecision _guidanceDecision = const CampusArGuidanceDecision(
    mode: CampusArGuidanceMode.acquiring,
    reason: CampusArFallbackReason.waitingForEarth,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _direction = CampusArDirectionController(
      widget.session,
      useSessionRouteProgress: !_outdoor3dEnabled,
    );
    widget.session.addListener(_handleSessionChanged);
    if (_outdoor3dEnabled) {
      unawaited(_checkArCoreAvailability());
    }
    _handleSessionChanged();
    if (widget.session.status != CampusNavigationSessionStatus.arrived) {
      unawaited(_initializeCamera());
    }
  }

  void _handleSessionChanged() {
    if (widget.session.status == CampusNavigationSessionStatus.arrived) {
      unawaited(_disposeCamera());
    }
    if (_outdoor3dEnabled) {
      final guidance = _refresh3dRouteGuidance(_liveArCoreState);
      setState(() {
        _routeGuidance = guidance;
        _waypointRenderPlan = guidance == null
            ? const <CampusArWaypointRenderTarget>[]
            : _multiWaypointPlanner.build(_routeWaypointTracker);
      });
      return;
    }
    final session = widget.session;
    if (!identical(_turnRouteIdentity, session.routePoints)) {
      _turnRouteIdentity = session.routePoints;
      _turnCandidates = _turnDetector.detectTurns(session.routePoints);
    }
    _upcomingTurn = _turnGuidanceResolver.resolve(
      turns: _turnCandidates,
      routeProgressMeters: session.progressMeters,
      isWithinRouteCorridor:
          session.isNavigating &&
          session.currentPosition != null &&
          session.locationError == null &&
          !session.isOffRoute,
    );
  }

  Future<void> _checkArCoreAvailability() async {
    if (mounted) {
      setState(() {
        _arCoreChecking = true;
        _arCoreError = null;
        _geospatialSupport = null;
        _geospatialChecking = false;
        _geospatialSessionChecking = false;
        _geospatialSessionConfigured = false;
        _geospatialError = null;
        _geospatialSessionError = null;
      });
    }

    try {
      final availability = await _arCoreService.checkAvailability();

      if (!mounted) return;

      setState(() {
        _arCoreAvailability = availability;
        _arCoreChecking = false;
        _arCoreError = null;
      });

      if (availability.ready) {
        await _checkGeospatialSupport();
      }
    } on PlatformException catch (error) {
      if (!mounted) return;

      setState(() {
        _arCoreChecking = false;
        _arCoreError = error.code;
      });
    } catch (_) {
      if (!mounted) return;

      setState(() {
        _arCoreChecking = false;
        _arCoreError = 'ARCORE_CHECK_FAILED';
      });
    }
  }

  Future<void> _checkGeospatialSupport() async {
    if (!mounted) return;

    setState(() {
      _geospatialChecking = true;
      _geospatialError = null;
    });

    try {
      final support = await _arCoreService.checkGeospatialSupport();

      if (!mounted) return;

      setState(() {
        _geospatialSupport = support;
        _geospatialChecking = false;
        _geospatialError = null;
      });

      if (support.supported) {
        await _validateGeospatialSession();
      }
    } on PlatformException catch (error) {
      if (!mounted) return;

      setState(() {
        _geospatialChecking = false;
        _geospatialError = error.code;
      });
    } catch (_) {
      if (!mounted) return;

      setState(() {
        _geospatialChecking = false;
        _geospatialError = 'ARCORE_GEOSPATIAL_CHECK_FAILED';
      });
    }
  }

  Future<void> _validateGeospatialSession() async {
    if (!mounted) return;

    setState(() {
      _geospatialSessionChecking = true;
      _geospatialSessionConfigured = false;
      _geospatialSessionError = null;
    });

    try {
      final configured = await _arCoreService.validateGeospatialSession();

      if (!mounted) return;

      setState(() {
        _geospatialSessionChecking = false;
        _geospatialSessionConfigured = configured;
        _geospatialSessionError = configured
            ? null
            : 'ARCORE_GEOSPATIAL_NOT_CONFIGURED';
      });

      if (configured) {
        await _activateNativeArCore();
      }
    } on PlatformException catch (error) {
      if (!mounted) return;

      setState(() {
        _geospatialSessionChecking = false;
        _geospatialSessionConfigured = false;
        _geospatialSessionError = error.code;
      });
    } catch (_) {
      if (!mounted) return;

      setState(() {
        _geospatialSessionChecking = false;
        _geospatialSessionConfigured = false;
        _geospatialSessionError = 'ARCORE_GEOSPATIAL_SESSION_FAILED';
      });
    }
  }

  Future<void> _activateNativeArCore() async {
    if (_nativeArCoreActive ||
        widget.session.status == CampusNavigationSessionStatus.arrived) {
      return;
    }

    // ARCore must own the physical camera. Release the Flutter camera first.
    await _disposeCamera();

    if (!mounted) return;

    _worldArrowStability.reset();
    _routeVisibilityGate.reset();
    _outdoorConfidence.reset();

    setState(() {
      _nativeArCoreActive = true;
      _liveArCoreState = null;
      _routeGuidance = null;
      _upcomingTurn = null;
      _waypointRenderPlan = const <CampusArWaypointRenderTarget>[];
      _routeVisible = false;
      _outdoorConfirmed = false;
      _useWorldArrowGuidance = false;
      _guidanceDecision = const CampusArGuidanceDecision(
        mode: CampusArGuidanceMode.acquiring,
        reason: CampusArFallbackReason.waitingForEarth,
      );
      _cameraLoading = false;
      _cameraError = null;
    });
  }

  CampusArRouteGuidance? _refresh3dRouteGuidance(CampusArCoreLiveState? state) {
    final routePoints = widget.session.routePoints;

    if (!identical(_turnRouteIdentity, routePoints)) {
      _turnRouteIdentity = routePoints;
      _turnCandidates = _turnDetector.detectTurns(routePoints);
    }

    _routeWaypointTracker.syncRoute(routePoints);

    CampusArRouteGuidance? routeGuidance;
    final latitude = state?.latitude;
    final longitude = state?.longitude;

    if (widget.session.isNavigating &&
        state?.isTracking == true &&
        latitude != null &&
        longitude != null) {
      routeGuidance = _routeWaypointTracker.updatePose(
        LatLng(latitude, longitude),
        routeProgressMeters: widget.session.progressMeters,
      );
    }

    return routeGuidance;
  }

  void _handleLiveArCoreState(CampusArCoreLiveState state) {
    if (!mounted) return;

    final routeGuidance = _refresh3dRouteGuidance(state);

    final waypointRenderPlan = routeGuidance == null
        ? const <CampusArWaypointRenderTarget>[]
        : _multiWaypointPlanner.build(_routeWaypointTracker);

    final routeVisible = _routeVisibilityGate.addSample(
      distanceFromRouteMeters: routeGuidance?.distanceFromRouteMeters,
    );

    final outdoorConfirmed = _outdoorConfidence.addSample(
      earthTracking: state.isTracking,
      withinOutdoorRouteCorridor: routeVisible,
      gnssStatusAvailable: state.gnssStatusAvailable == true,
      satellitesVisible: state.gnssSatellitesVisible,
      satellitesUsedInFix: state.gnssSatellitesUsedInFix,
      strongSatellitesUsedInFix: state.gnssStrongSatellitesUsedInFix,
      averageUsedCn0DbHz: state.gnssAverageUsedCn0DbHz,
      horizontalAccuracyMeters: state.horizontalAccuracy,
    );

    final upcomingTurn = _turnGuidanceResolver.resolve(
      turns: _turnCandidates,
      routeProgressMeters: routeGuidance?.routeProgressMeters,
      isWithinRouteCorridor:
          routeGuidance?.isWithinRouteCorridor == true &&
          routeVisible &&
          outdoorConfirmed,
    );

    final useWorldArrow = _worldArrowStability.addSample(
      worldAnchorTracking:
          state.isTracking &&
          state.isWorldAnchorTracking &&
          routeVisible &&
          outdoorConfirmed,
      horizontalAccuracyMeters: state.horizontalAccuracy,
      forceFallback: state.isError || !outdoorConfirmed,
    );

    final guidanceDecision = _guidanceModeResolver.resolve(
      nativeArCoreActive: _nativeArCoreActive,
      liveStateAvailable: true,
      earthTracking: state.isTracking,
      worldAnchorTracking: state.isWorldAnchorTracking,
      worldArrowStable: useWorldArrow,
      withinOutdoorRouteCorridor: routeVisible,
      outdoorConfirmed: outdoorConfirmed,
      arCoreError: state.isError,
      horizontalAccuracyMeters: state.horizontalAccuracy,
    );

    setState(() {
      _liveArCoreState = state;
      _routeGuidance = routeGuidance;
      _upcomingTurn = upcomingTurn;
      _waypointRenderPlan = waypointRenderPlan;
      _routeVisible = routeVisible;
      _outdoorConfirmed = outdoorConfirmed;
      _useWorldArrowGuidance = guidanceDecision.usesWorldArrow;
      _guidanceDecision = guidanceDecision;
    });
  }

  Future<void> _initializeCamera() async {
    if (!mounted ||
        _nativeArCoreActive ||
        widget.session.status == CampusNavigationSessionStatus.arrived) {
      return;
    }
    final generation = ++_cameraGeneration;

    if (mounted) {
      setState(() {
        _cameraLoading = true;
        _cameraError = null;
      });
    }

    CameraController? controller;

    try {
      final cameras = await availableCameras();

      if (cameras.isEmpty) {
        throw CameraException(
          'no_camera',
          'No camera is available on this device.',
        );
      }

      final backCameras = cameras
          .where((camera) => camera.lensDirection == CameraLensDirection.back)
          .toList();

      final selectedCamera = backCameras.isNotEmpty
          ? backCameras.first
          : cameras.first;

      controller = CameraController(
        selectedCamera,
        ResolutionPreset.high,
        enableAudio: false,
      );

      await controller.initialize();

      if (!mounted || generation != _cameraGeneration) {
        await controller.dispose();
        return;
      }

      final previous = _cameraController;
      _cameraController = controller;

      if (previous != null) {
        await previous.dispose();
      }

      setState(() {
        _cameraLoading = false;
        _cameraError = null;
      });
    } on CameraException catch (error) {
      if (controller != null) {
        await controller.dispose();
      }

      if (!mounted || generation != _cameraGeneration) {
        return;
      }

      setState(() {
        _cameraLoading = false;
        _cameraError = _cameraErrorText(error);
      });
    } catch (_) {
      if (controller != null) {
        await controller.dispose();
      }

      if (!mounted || generation != _cameraGeneration) {
        return;
      }

      setState(() {
        _cameraLoading = false;
        _cameraError = 'ไม่สามารถเปิดกล้องได้ กรุณาลองใหม่';
      });
    }
  }

  String _cameraErrorText(CameraException error) {
    return switch (error.code) {
      'CameraAccessDenied' ||
      'CameraAccessDeniedWithoutPrompt' ||
      'CameraAccessRestricted' =>
        'ไม่ได้รับอนุญาตให้ใช้กล้อง กรุณาอนุญาต Camera แล้วลองใหม่',
      _ => 'ไม่สามารถเปิดกล้องได้ กรุณาลองใหม่',
    };
  }

  Future<void> _disposeCamera() async {
    ++_cameraGeneration;
    final controller = _cameraController;
    _cameraController = null;

    if (controller != null) {
      await controller.dispose();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_disposeCamera());
      return;
    }

    if (state == AppLifecycleState.resumed &&
        !_nativeArCoreActive &&
        _cameraController == null) {
      unawaited(_initializeCamera());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.session.removeListener(_handleSessionChanged);
    _direction.dispose();
    unawaited(_disposeCamera());
    super.dispose();
  }

  Future<void> _finishNavigation() async {
    await widget.session.end();

    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.session,
      builder: (context, _) {
        final isArrived =
            widget.session.status == CampusNavigationSessionStatus.arrived;

        final show2dGuidance = !_nativeArCoreActive || !_useWorldArrowGuidance;

        return Scaffold(
          appBar: AppBar(
            title: Text(
              isArrived
                  ? 'ถึงจุดหมายแล้ว'
                  : _outdoor3dEnabled
                  ? 'Outdoor AR'
                  : 'กล้องนำทาง 2D',
            ),
          ),
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Expanded(
                    child: Container(
                      width: double.infinity,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: AppColors.card,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: AppColors.line),
                      ),
                      child: isArrived
                          ? const _ArArrivalPanel()
                          : Stack(
                              fit: StackFit.expand,
                              children: [
                                _buildCameraLayer(),
                                const _CameraPreviewScrim(),
                                Positioned(
                                  left: 16,
                                  right: !show2dGuidance
                                      ? 16
                                      : MediaQuery.sizeOf(context).width *
                                                0.30 +
                                            24,
                                  top: 16,
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _ArStatusCard(session: widget.session),
                                      if ((!CampusArNavigationScreen
                                                  .outdoor3dEnabled ||
                                              (_nativeArCoreActive &&
                                                  _outdoorConfirmed &&
                                                  _routeVisible)) &&
                                          widget.session.status ==
                                              CampusNavigationSessionStatus
                                                  .navigating &&
                                          _upcomingTurn != null) ...[
                                        const SizedBox(height: 8),
                                        _ArTurnBanner(turn: _upcomingTurn!),
                                      ],
                                    ],
                                  ),
                                ),
                                if (show2dGuidance)
                                  Positioned(
                                    right: 8,
                                    top: 16,
                                    width:
                                        MediaQuery.sizeOf(context).width * 0.30,
                                    height:
                                        MediaQuery.sizeOf(context).height *
                                        0.25,
                                    child: CampusCameraMiniMap(
                                      session: widget.session,
                                    ),
                                  ),
                                if (show2dGuidance)
                                  Center(
                                    child: RepaintBoundary(
                                      child: AnimatedBuilder(
                                        animation: _direction,
                                        builder: (context, _) =>
                                            _ArDirectionOverlay(
                                              direction: _direction,
                                            ),
                                      ),
                                    ),
                                  ),
                                if (_nativeArCoreActive &&
                                    _guidanceDecision.usesFallback2d)
                                  Positioned(
                                    left: 24,
                                    right: 24,
                                    bottom: 86,
                                    child: _ArFallbackBanner(
                                      reason: _guidanceDecision.reason,
                                    ),
                                  ),
                                if (_outdoor3dEnabled)
                                  Positioned(
                                    left: 16,
                                    right: 16,
                                    bottom: 16,
                                    child: _nativeArCoreActive
                                        ? _ArCoreLiveTrackingBadge(
                                            state: _liveArCoreState,
                                            routeGuidance: _routeGuidance,
                                            waypointRenderPlan:
                                                _waypointRenderPlan,
                                            routeVisible: _routeVisible,
                                            outdoorConfirmed: _outdoorConfirmed,
                                          )
                                        : _ArCoreStatusBadge(
                                            checking: _arCoreChecking,
                                            availability: _arCoreAvailability,
                                            geospatialChecking:
                                                _geospatialChecking,
                                            geospatialSupport:
                                                _geospatialSupport,
                                            geospatialSessionChecking:
                                                _geospatialSessionChecking,
                                            geospatialSessionConfigured:
                                                _geospatialSessionConfigured,
                                            error: _arCoreError,
                                            geospatialError: _geospatialError,
                                            geospatialSessionError:
                                                _geospatialSessionError,
                                            onRetry: _checkArCoreAvailability,
                                          ),
                                  ),
                              ],
                            ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: isArrived
                          ? _finishNavigation
                          : () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.map_outlined),
                      label: Text(
                        isArrived
                            ? 'จบการนำทางและกลับไปแผนที่'
                            : 'กลับไปแผนที่',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildCameraLayer() {
    if (_nativeArCoreActive) {
      final allowWorldTargets = _outdoorConfirmed && _routeVisible;

      final guidanceTargets = allowWorldTargets
          ? <CampusArCoreGuidanceTarget>[
              for (final target in _waypointRenderPlan)
                CampusArCoreGuidanceTarget(
                  stableId: target.stableId,
                  latitude: target.waypoint.position.latitude,
                  longitude: target.waypoint.position.longitude,
                  routeBearingDegrees: target.waypoint.bearingDegrees,
                  scale: target.scale,
                  opacity: target.opacity,
                ),
            ]
          : const <CampusArCoreGuidanceTarget>[];

      return CampusArCoreLiveView(
        onStateChanged: _handleLiveArCoreState,
        guidanceTargets: guidanceTargets,
      );
    }

    final controller = _cameraController;

    if (_cameraLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_cameraError case final error?) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.no_photography_outlined,
                size: 56,
                color: AppColors.muted,
              ),
              const SizedBox(height: 16),
              Text(
                error,
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.muted),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: _initializeCamera,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('ลองเปิดกล้องอีกครั้ง'),
              ),
            ],
          ),
        ),
      );
    }

    if (controller == null || !controller.value.isInitialized) {
      return const Center(
        child: Text(
          'กล้องยังไม่พร้อม',
          style: TextStyle(color: AppColors.muted),
        ),
      );
    }

    return Center(child: CameraPreview(controller));
  }
}

class _ArArrivalPanel extends StatelessWidget {
  const _ArArrivalPanel();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.check_circle_rounded,
              size: 82,
              color: AppColors.cyan,
            ),
            const SizedBox(height: 20),
            Text(
              'ถึงจุดหมายแล้ว',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                color: AppColors.cyan,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'การนำทาง Outdoor เสร็จสิ้น\n'
              'กดปุ่มด้านล่างเพื่อกลับไปแผนที่',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.muted, fontSize: 14),
            ),
          ],
        ),
      ),
    );
  }
}

class _ArTurnBanner extends StatelessWidget {
  const _ArTurnBanner({required this.turn});

  final CampusArUpcomingTurn turn;

  @override
  Widget build(BuildContext context) {
    final isLeft = turn.direction == CampusArTurnDirection.left;
    final icon = isLeft ? Icons.turn_left_rounded : Icons.turn_right_rounded;
    final directionText = isLeft ? 'เลี้ยวซ้าย' : 'เลี้ยวขวา';
    final distanceMeters = turn.distanceToTurnMeters.ceil();

    return IgnorePointer(
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: AppColors.card.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.cyan),
        ),
        child: Row(
          children: [
            Icon(icon, color: AppColors.cyan, size: 30),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'อีก $distanceMeters ม. $directionText',
                style: const TextStyle(
                  color: AppColors.cyan,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ArFallbackBanner extends StatelessWidget {
  const _ArFallbackBanner({required this.reason});

  final CampusArFallbackReason reason;

  @override
  Widget build(BuildContext context) {
    final message = switch (reason) {
      CampusArFallbackReason.waitingForEarth =>
        'AR กำลังหาตำแหน่ง — ใช้ลูกศร 2D ชั่วคราว',
      CampusArFallbackReason.weakAccuracy =>
        'ความแม่น AR ยังไม่พอ — ใช้ลูกศร 2D ชั่วคราว',
      CampusArFallbackReason.waitingForAnchor =>
        'กำลังล็อกจุด AR — ใช้ลูกศร 2D ชั่วคราว',
      CampusArFallbackReason.offOutdoorRoute =>
        'อยู่นอกแนวเส้นทาง Outdoor — ซ่อนลูกศร 3D ชั่วคราว',
      CampusArFallbackReason.indoorOrUncertain =>
        'อยู่ในอาคารหรือสัญญาณกลางแจ้งยังไม่ชัด — ใช้ลูกศร 2D',
      CampusArFallbackReason.arCoreError => 'AR ขัดข้อง — การนำทาง 2D ยังทำงาน',
      CampusArFallbackReason.none => '',
    };

    if (message.isEmpty) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: AppColors.card.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.navigation_rounded, size: 16, color: AppColors.cyan),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.muted,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ArCoreLiveTrackingBadge extends StatelessWidget {
  const _ArCoreLiveTrackingBadge({
    required this.state,
    required this.routeGuidance,
    required this.waypointRenderPlan,
    required this.routeVisible,
    required this.outdoorConfirmed,
  });

  final CampusArCoreLiveState? state;
  final CampusArRouteGuidance? routeGuidance;
  final List<CampusArWaypointRenderTarget> waypointRenderPlan;
  final bool routeVisible;
  final bool outdoorConfirmed;

  @override
  Widget build(BuildContext context) {
    final state = this.state;

    String title;
    String? detail;
    IconData icon;
    Color color;

    if (state == null) {
      title = 'ARCore Live กำลังเริ่มต้น...';
      icon = Icons.view_in_ar_rounded;
      color = AppColors.muted;
    } else if (state.isError) {
      title = 'ARCore Live เกิดข้อผิดพลาด';
      detail = state.errorCode ?? state.message;
      icon = Icons.error_outline_rounded;
      color = Colors.orangeAccent;
    } else if (state.isTracking) {
      title = 'Earth TRACKING';

      final latitude = state.latitude;
      final longitude = state.longitude;
      final accuracy = state.horizontalAccuracy;

      final coordinateText = latitude != null && longitude != null
          ? '${latitude.toStringAsFixed(6)}, ${longitude.toStringAsFixed(6)}'
          : null;
      final accuracyText = accuracy != null
          ? 'H ±${accuracy.toStringAsFixed(1)} m'
          : null;
      final verticalAccuracy = state.verticalAccuracy;
      final verticalAccuracyText = verticalAccuracy != null
          ? 'V ±${verticalAccuracy.toStringAsFixed(1)} m'
          : null;

      final anchorText = state.isWorldAnchorTracking
          ? 'Anchor: tracking'
          : 'Anchor: ${state.worldAnchorTrackingState ?? 'none'}';

      final terrainText = switch (state.terrainAnchorState) {
        'success' => 'Terrain: success',
        'resolving' => 'Terrain: resolving',
        'error_unsupported_location' => 'Terrain: unsupported',
        'error_not_authorized' => 'Terrain: auth error',
        'error_internal' => 'Terrain: retrying',
        'error_exception' => 'Terrain: error',
        _ => state.worldAnchorType == 'terrain' ? 'Terrain: waiting' : null,
      };

      final qualityText = accuracy == null
          ? 'AR Quality: unknown'
          : accuracy <= 6.0
          ? 'AR Quality: good'
          : accuracy <= 10.0
          ? 'AR Quality: fair'
          : 'AR Quality: weak';

      final usedSatellites = state.gnssSatellitesUsedInFix;
      final visibleSatellites = state.gnssSatellitesVisible;
      final strongSatellites = state.gnssStrongSatellitesUsedInFix;
      final averageCn0 = state.gnssAverageUsedCn0DbHz;
      final gnssText =
          state.gnssStatusAvailable == true &&
              usedSatellites != null &&
              visibleSatellites != null
          ? 'GNSS: $usedSatellites/$visibleSatellites'
                '${strongSatellites != null ? ' strong $strongSatellites' : ''}'
                '${averageCn0 != null ? ' ${averageCn0.toStringAsFixed(0)} dB-Hz' : ''}'
          : 'GNSS: waiting';

      final routeGuidance = this.routeGuidance;
      final outdoorText = 'Outdoor: ${outdoorConfirmed ? 'YES' : 'NO'}';
      final routeVisibleText =
          'Route AR: ${routeVisible ? 'VISIBLE' : 'HIDDEN'}';
      final routeOffsetText = routeGuidance == null
          ? 'Route offset: --'
          : 'Route offset: '
                '${routeGuidance.distanceFromRouteMeters.toStringAsFixed(1)} m';
      final waypointText = routeGuidance == null
          ? 'WP: --'
          : 'WP: ${routeGuidance.waypoint.index + 1}'
                ' (${routeGuidance.distanceToWaypointMeters.toStringAsFixed(1)} m)';

      final multiWaypointText = waypointRenderPlan.isEmpty
          ? 'AR WPs: --'
          : 'AR WPs: ${waypointRenderPlan.map((target) => target.waypoint.index + 1).join(' → ')}';

      final depthText = switch ((
        state.depthSupported,
        state.depthEnabled,
        state.depthAvailable,
      )) {
        (false, _, _) => 'Depth: unsupported',
        (true, false, _) => 'Depth: disabled',
        (true, true, true) =>
          'Depth: ${state.depthWidth ?? '?'}x${state.depthHeight ?? '?'}',
        (true, true, false) => 'Depth: waiting',
        _ => 'Depth: unknown',
      };

      final occlusionText = state.depthOcclusionActive == true
          ? 'Occlusion: ACTIVE'
          : 'Occlusion: standby';

      final nativeAnchorText =
          'AR anchors: ${state.worldAnchorTrackingCount ?? 0}'
          '/${state.guidanceTargetCount ?? 0}';

      detail = [
        ?coordinateText,
        ?accuracyText,
        ?verticalAccuracyText,
        anchorText,
        ?terrainText,
        qualityText,
        gnssText,
        outdoorText,
        routeVisibleText,
        routeOffsetText,
        waypointText,
        multiWaypointText,
        depthText,
        occlusionText,
        nativeAnchorText,
      ].join('  •  ');

      icon = Icons.my_location_rounded;
      color = AppColors.cyan;
    } else {
      final earth = state.earthTrackingState ?? 'unavailable';
      final earthState = state.earthState ?? 'unavailable';
      final camera = state.cameraTrackingState ?? 'unknown';

      title = 'กำลังล็อกตำแหน่ง AR...';
      detail = 'Earth: $earth  •  State: $earthState  •  Camera: $camera';
      icon = Icons.location_searching_rounded;
      color = AppColors.muted;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.card.withValues(alpha: 0.90),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: color,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (detail != null && detail.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    detail,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: AppColors.muted,
                      fontSize: 10,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CameraPreviewScrim extends StatelessWidget {
  const _CameraPreviewScrim();

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.black.withValues(alpha: 0.42),
              Colors.transparent,
              Colors.transparent,
              Colors.black.withValues(alpha: 0.32),
            ],
            stops: const [0, 0.24, 0.72, 1],
          ),
        ),
      ),
    );
  }
}

class _ArDirectionOverlay extends StatelessWidget {
  const _ArDirectionOverlay({required this.direction});

  final CampusArDirectionController direction;

  @override
  Widget build(BuildContext context) {
    if (!direction.hasGuidance) {
      return IgnorePointer(
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 36),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: AppColors.card.withValues(alpha: 0.82),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.line),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.explore_outlined, size: 18, color: AppColors.cyan),
              SizedBox(width: 8),
              Flexible(
                child: Text(
                  'กำลังรอสัญญาณทิศทางจากเข็มทิศ...',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.muted, fontSize: 12),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final turn = direction.relativeTurnDegrees ?? 0;
    final turnText = switch (turn) {
      >= -12 && <= 12 => 'ตรงไปตามเส้นทาง',
      > 12 => 'เบนขวา ${turn.abs().round()}°',
      _ => 'เบนซ้าย ${turn.abs().round()}°',
    };

    return IgnorePointer(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 150,
            height: 150,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.18),
              shape: BoxShape.circle,
              border: Border.all(color: AppColors.cyan.withValues(alpha: 0.32)),
            ),
            child: Center(
              child: Transform.rotate(
                angle: direction.arrowRotationRadians,
                child: const Icon(
                  Icons.navigation_rounded,
                  size: 104,
                  color: AppColors.cyan,
                  shadows: [Shadow(blurRadius: 18, color: Colors.black54)],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
            decoration: BoxDecoration(
              color: AppColors.card.withValues(alpha: 0.88),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.line),
            ),
            child: Text(
              turnText,
              style: const TextStyle(
                color: AppColors.cyan,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ArCoreStatusBadge extends StatelessWidget {
  const _ArCoreStatusBadge({
    required this.checking,
    required this.availability,
    required this.geospatialChecking,
    required this.geospatialSupport,
    required this.geospatialSessionChecking,
    required this.geospatialSessionConfigured,
    required this.error,
    required this.geospatialError,
    required this.geospatialSessionError,
    required this.onRetry,
  });

  final bool checking;
  final CampusArCoreAvailability? availability;
  final bool geospatialChecking;
  final CampusArCoreGeospatialSupport? geospatialSupport;
  final bool geospatialSessionChecking;
  final bool geospatialSessionConfigured;
  final String? error;
  final String? geospatialError;
  final String? geospatialSessionError;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final availability = this.availability;

    String text;
    IconData icon;
    Color color;

    if (checking) {
      text = 'กำลังตรวจสอบ ARCore...';
      icon = Icons.hourglass_top_rounded;
      color = AppColors.muted;
    } else if (error != null) {
      text = 'ตรวจสอบ ARCore ไม่สำเร็จ';
      icon = Icons.error_outline_rounded;
      color = Colors.orangeAccent;
    } else if (availability == null) {
      text = 'ยังไม่มีข้อมูล ARCore';
      icon = Icons.help_outline_rounded;
      color = AppColors.muted;
    } else if (availability.needsInstallOrUpdate) {
      text = 'ARCore ต้องติดตั้งหรืออัปเดต';
      icon = Icons.system_update_alt_rounded;
      color = Colors.orangeAccent;
    } else if (!availability.supported) {
      text = 'อุปกรณ์นี้ไม่รองรับ ARCore';
      icon = Icons.phone_android_rounded;
      color = Colors.orangeAccent;
    } else if (availability.ready && geospatialChecking) {
      text = 'ARCore พร้อม — กำลังตรวจสอบ Geospatial...';
      icon = Icons.public_rounded;
      color = AppColors.muted;
    } else if (availability.ready && geospatialError != null) {
      text = 'ARCore พร้อม แต่ตรวจสอบ Geospatial ไม่สำเร็จ';
      icon = Icons.error_outline_rounded;
      color = Colors.orangeAccent;
    } else if (availability.ready &&
        geospatialSupport?.supported == true &&
        geospatialSessionChecking) {
      text = 'Geospatial รองรับ — กำลังทดสอบ Session...';
      icon = Icons.view_in_ar_rounded;
      color = AppColors.muted;
    } else if (availability.ready &&
        geospatialSupport?.supported == true &&
        geospatialSessionError != null) {
      text = 'Geospatial รองรับ แต่ Session configure ไม่สำเร็จ';
      icon = Icons.error_outline_rounded;
      color = Colors.orangeAccent;
    } else if (availability.ready &&
        geospatialSupport?.supported == true &&
        geospatialSessionConfigured) {
      text = 'ARCore + Geospatial Session พร้อม';
      icon = Icons.view_in_ar_rounded;
      color = AppColors.cyan;
    } else if (availability.ready && geospatialSupport?.supported == true) {
      text = 'ARCore + Geospatial พร้อม — รอทดสอบ Session';
      icon = Icons.public_rounded;
      color = AppColors.muted;
    } else if (availability.ready && geospatialSupport?.supported == false) {
      text = 'ARCore พร้อม แต่อุปกรณ์ไม่รองรับ Geospatial';
      icon = Icons.public_off_rounded;
      color = Colors.orangeAccent;
    } else if (availability.ready) {
      text = 'ARCore พร้อม — รอผล Geospatial';
      icon = Icons.info_outline_rounded;
      color = AppColors.muted;
    } else {
      text = 'ARCore ยังไม่พร้อม';
      icon = Icons.info_outline_rounded;
      color = AppColors.muted;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.card.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        children: [
          if (checking || geospatialChecking || geospatialSessionChecking)
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (!checking &&
              !geospatialChecking &&
              !geospatialSessionChecking &&
              (error != null ||
                  geospatialError != null ||
                  geospatialSessionError != null ||
                  availability == null))
            IconButton(
              tooltip: 'ตรวจสอบอีกครั้ง',
              onPressed: onRetry,
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.refresh_rounded, size: 18),
            ),
        ],
      ),
    );
  }
}

class _ArStatusCard extends StatelessWidget {
  const _ArStatusCard({required this.session});

  final CampusNavigationSessionController session;

  @override
  Widget build(BuildContext context) {
    final statusText = switch (session.status) {
      CampusNavigationSessionStatus.idle => 'ยังไม่ได้เริ่มนำทาง',
      CampusNavigationSessionStatus.navigating =>
        session.isOffRoute ? 'ออกนอกเส้นทาง' : 'กำลังนำทาง',
      CampusNavigationSessionStatus.arrived => 'ถึงจุดหมายแล้ว',
      CampusNavigationSessionStatus.error => 'การนำทางมีปัญหา',
    };

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.card.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            statusText,
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(color: AppColors.cyan),
          ),
          if (session.status == CampusNavigationSessionStatus.navigating) ...[
            const SizedBox(height: 4),
            Text(
              session.remainingDistanceMeters == 0
                  ? 'ใกล้ถึงจุดหมาย'
                  : 'เหลือประมาณ ${formatCampusDistance(session.remainingDistanceMeters)}',
            ),
            Text(
              'ประมาณ '
              '${formatCampusWalkingTime('${session.remainingDurationSeconds}s')}',
            ),
            if (session.isOffRoute) ...[
              const SizedBox(height: 6),
              Text(
                'ห่างจากเส้นทางประมาณ '
                '${session.distanceFromRouteMeters.round()} ม.',
                style: const TextStyle(
                  color: Colors.orangeAccent,
                  fontSize: 12,
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
