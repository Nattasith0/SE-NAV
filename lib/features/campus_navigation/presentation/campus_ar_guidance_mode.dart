enum CampusArGuidanceMode {
  acquiring,
  worldArrow,
  fallback2d,
}

enum CampusArFallbackReason {
  none,
  waitingForEarth,
  weakAccuracy,
  waitingForAnchor,
  offOutdoorRoute,
  indoorOrUncertain,
  arCoreError,
}

class CampusArGuidanceDecision {
  const CampusArGuidanceDecision({
    required this.mode,
    required this.reason,
  });

  final CampusArGuidanceMode mode;
  final CampusArFallbackReason reason;

  bool get usesWorldArrow => mode == CampusArGuidanceMode.worldArrow;
  bool get usesFallback2d => mode == CampusArGuidanceMode.fallback2d;
}

class CampusArGuidanceModeResolver {
  const CampusArGuidanceModeResolver({
    this.goodAccuracyMeters = 6.0,
  });

  final double goodAccuracyMeters;

  CampusArGuidanceDecision resolve({
    required bool nativeArCoreActive,
    required bool liveStateAvailable,
    required bool earthTracking,
    required bool worldAnchorTracking,
    required bool worldArrowStable,
    required bool withinOutdoorRouteCorridor,
    required bool outdoorConfirmed,
    required bool arCoreError,
    required double? horizontalAccuracyMeters,
  }) {
    if (!nativeArCoreActive || !liveStateAvailable) {
      return const CampusArGuidanceDecision(
        mode: CampusArGuidanceMode.acquiring,
        reason: CampusArFallbackReason.waitingForEarth,
      );
    }

    if (arCoreError) {
      return const CampusArGuidanceDecision(
        mode: CampusArGuidanceMode.fallback2d,
        reason: CampusArFallbackReason.arCoreError,
      );
    }

    if (!earthTracking) {
      return const CampusArGuidanceDecision(
        mode: CampusArGuidanceMode.fallback2d,
        reason: CampusArFallbackReason.waitingForEarth,
      );
    }

    if (!withinOutdoorRouteCorridor) {
      return const CampusArGuidanceDecision(
        mode: CampusArGuidanceMode.fallback2d,
        reason: CampusArFallbackReason.offOutdoorRoute,
      );
    }

    if (!outdoorConfirmed) {
      return const CampusArGuidanceDecision(
        mode: CampusArGuidanceMode.fallback2d,
        reason: CampusArFallbackReason.indoorOrUncertain,
      );
    }

    final accuracy = horizontalAccuracyMeters;
    if (accuracy == null ||
        !accuracy.isFinite ||
        accuracy < 0 ||
        accuracy > goodAccuracyMeters) {
      return const CampusArGuidanceDecision(
        mode: CampusArGuidanceMode.fallback2d,
        reason: CampusArFallbackReason.weakAccuracy,
      );
    }

    if (!worldAnchorTracking || !worldArrowStable) {
      return const CampusArGuidanceDecision(
        mode: CampusArGuidanceMode.fallback2d,
        reason: CampusArFallbackReason.waitingForAnchor,
      );
    }

    return const CampusArGuidanceDecision(
      mode: CampusArGuidanceMode.worldArrow,
      reason: CampusArFallbackReason.none,
    );
  }
}
