import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class CampusArCoreLiveState {
  const CampusArCoreLiveState({
    required this.status,
    this.earthTrackingState,
    this.earthState,
    this.cameraTrackingState,
    this.latitude,
    this.longitude,
    this.altitude,
    this.horizontalAccuracy,
    this.verticalAccuracy,
    this.gnssStatusAvailable,
    this.gnssSatellitesVisible,
    this.gnssSatellitesUsedInFix,
    this.gnssStrongSatellitesUsedInFix,
    this.gnssAverageUsedCn0DbHz,
    this.depthSupported,
    this.depthEnabled,
    this.depthAvailable,
    this.depthWidth,
    this.depthHeight,
    this.depthLastSampleAgeMs,
    this.depthOcclusionActive,
    this.guidanceTargetCount,
    this.worldAnchorTrackingCount,
    this.worldAnchorTrackingState,
    this.worldAnchorType,
    this.terrainAnchorState,
    this.errorCode,
    this.message,
  });

  final String status;
  final String? earthTrackingState;
  final String? earthState;
  final String? cameraTrackingState;
  final double? latitude;
  final double? longitude;
  final double? altitude;
  final double? horizontalAccuracy;
  final double? verticalAccuracy;
  final bool? gnssStatusAvailable;
  final int? gnssSatellitesVisible;
  final int? gnssSatellitesUsedInFix;
  final int? gnssStrongSatellitesUsedInFix;
  final double? gnssAverageUsedCn0DbHz;
  final bool? depthSupported;
  final bool? depthEnabled;
  final bool? depthAvailable;
  final int? depthWidth;
  final int? depthHeight;
  final int? depthLastSampleAgeMs;
  final bool? depthOcclusionActive;
  final int? guidanceTargetCount;
  final int? worldAnchorTrackingCount;
  final String? worldAnchorTrackingState;
  final String? worldAnchorType;
  final String? terrainAnchorState;
  final String? errorCode;
  final String? message;

  bool get isTracking =>
      status == 'tracking' && earthTrackingState == 'tracking';

  bool get isError => status == 'error';

  bool get isWorldAnchorTracking => worldAnchorTrackingState == 'tracking';

  factory CampusArCoreLiveState.fromMap(Map<Object?, Object?> map) {
    double? asDouble(Object? value) {
      if (value is num) return value.toDouble();
      return null;
    }

    int? asInt(Object? value) {
      if (value is num) return value.toInt();
      return null;
    }

    return CampusArCoreLiveState(
      status: map['status'] as String? ?? 'unknown',
      earthTrackingState: map['earthTrackingState'] as String?,
      earthState: map['earthState'] as String?,
      cameraTrackingState: map['cameraTrackingState'] as String?,
      latitude: asDouble(map['latitude']),
      longitude: asDouble(map['longitude']),
      altitude: asDouble(map['altitude']),
      horizontalAccuracy: asDouble(map['horizontalAccuracy']),
      verticalAccuracy: asDouble(map['verticalAccuracy']),
      gnssStatusAvailable: map['gnssStatusAvailable'] as bool?,
      gnssSatellitesVisible: asInt(map['gnssSatellitesVisible']),
      gnssSatellitesUsedInFix: asInt(map['gnssSatellitesUsedInFix']),
      gnssStrongSatellitesUsedInFix: asInt(
        map['gnssStrongSatellitesUsedInFix'],
      ),
      gnssAverageUsedCn0DbHz: asDouble(map['gnssAverageUsedCn0DbHz']),
      depthSupported: map['depthSupported'] as bool?,
      depthEnabled: map['depthEnabled'] as bool?,
      depthAvailable: map['depthAvailable'] as bool?,
      depthWidth: asInt(map['depthWidth']),
      depthHeight: asInt(map['depthHeight']),
      depthLastSampleAgeMs: asInt(map['depthLastSampleAgeMs']),
      depthOcclusionActive: map['depthOcclusionActive'] as bool?,
      guidanceTargetCount: asInt(map['guidanceTargetCount']),
      worldAnchorTrackingCount: asInt(map['worldAnchorTrackingCount']),
      worldAnchorTrackingState: map['worldAnchorTrackingState'] as String?,
      worldAnchorType: map['worldAnchorType'] as String?,
      terrainAnchorState: map['terrainAnchorState'] as String?,
      errorCode: map['errorCode'] as String?,
      message: map['message'] as String?,
    );
  }
}

class CampusArCoreGuidanceTarget {
  const CampusArCoreGuidanceTarget({
    required this.stableId,
    required this.latitude,
    required this.longitude,
    required this.routeBearingDegrees,
    this.scale = 1.0,
    this.opacity = 0.92,
  });

  final int stableId;
  final double latitude;
  final double longitude;
  final double routeBearingDegrees;
  final double scale;
  final double opacity;

  Map<String, Object> toChannelMap({required int order}) {
    return <String, Object>{
      'id': stableId,
      'latitude': latitude,
      'longitude': longitude,
      'routeBearingDegrees': routeBearingDegrees,
      'scale': scale,
      'opacity': opacity,
      'order': order,
    };
  }

  bool sameTarget(CampusArCoreGuidanceTarget other) {
    return stableId == other.stableId &&
        latitude == other.latitude &&
        longitude == other.longitude &&
        routeBearingDegrees == other.routeBearingDegrees &&
        scale == other.scale &&
        opacity == other.opacity;
  }
}

class CampusArCoreLiveView extends StatefulWidget {
  const CampusArCoreLiveView({
    super.key,
    required this.onStateChanged,
    this.guidanceTargets = const <CampusArCoreGuidanceTarget>[],
    this.guidanceTargetLatitude,
    this.guidanceTargetLongitude,
    this.routeBearingDegrees,
  });

  final ValueChanged<CampusArCoreLiveState> onStateChanged;
  final List<CampusArCoreGuidanceTarget> guidanceTargets;

  // Backward-compatible single-target fields. D10B uses [guidanceTargets].
  final double? guidanceTargetLatitude;
  final double? guidanceTargetLongitude;
  final double? routeBearingDegrees;

  @override
  State<CampusArCoreLiveView> createState() => _CampusArCoreLiveViewState();
}

class _CampusArCoreLiveViewState extends State<CampusArCoreLiveView> {
  MethodChannel? _channel;

  @override
  void didUpdateWidget(covariant CampusArCoreLiveView oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (!_sameEffectiveTargets(oldWidget, widget)) {
      unawaited(_syncGuidanceTargets());
    }
  }

  @override
  Widget build(BuildContext context) {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return const ColoredBox(
        color: Colors.black,
        child: Center(
          child: Text(
            'ARCore Live View รองรับเฉพาะ Android',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    return AndroidView(
      viewType: 'se_nav_ar/arcore-live',
      onPlatformViewCreated: _onPlatformViewCreated,
    );
  }

  void _onPlatformViewCreated(int viewId) {
    final channel = MethodChannel('se_nav_ar/arcore_live/$viewId');
    _channel = channel;
    unawaited(_syncGuidanceTargets());

    channel.setMethodCallHandler((call) async {
      if (call.method != 'onState') return;

      final arguments = call.arguments;
      if (arguments is! Map) return;

      widget.onStateChanged(CampusArCoreLiveState.fromMap(arguments));
    });
  }

  List<CampusArCoreGuidanceTarget> _effectiveTargets(
    CampusArCoreLiveView widget,
  ) {
    if (widget.guidanceTargets.isNotEmpty) {
      return widget.guidanceTargets;
    }

    final latitude = widget.guidanceTargetLatitude;
    final longitude = widget.guidanceTargetLongitude;
    final bearing = widget.routeBearingDegrees;

    if (latitude == null || longitude == null || bearing == null) {
      return const <CampusArCoreGuidanceTarget>[];
    }

    return <CampusArCoreGuidanceTarget>[
      CampusArCoreGuidanceTarget(
        stableId: 0,
        latitude: latitude,
        longitude: longitude,
        routeBearingDegrees: bearing,
      ),
    ];
  }

  bool _sameEffectiveTargets(CampusArCoreLiveView a, CampusArCoreLiveView b) {
    final left = _effectiveTargets(a);
    final right = _effectiveTargets(b);

    if (left.length != right.length) return false;

    for (var index = 0; index < left.length; index++) {
      if (!left[index].sameTarget(right[index])) return false;
    }

    return true;
  }

  Future<void> _syncGuidanceTargets() async {
    final channel = _channel;
    if (channel == null) return;

    final targets = _effectiveTargets(widget);

    if (targets.isEmpty) {
      await channel.invokeMethod<void>('clearGuidanceTargets');
      return;
    }

    await channel.invokeMethod<void>('setGuidanceTargets', <String, Object>{
      'targets': <Map<String, Object>>[
        for (var index = 0; index < targets.length; index++)
          targets[index].toChannelMap(order: index),
      ],
    });
  }

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    _channel = null;
    super.dispose();
  }
}
