import 'package:flutter/services.dart';

enum CampusArCoreStatus {
  supportedInstalled,
  supportedNotInstalled,
  supportedApkTooOld,
  unsupportedDeviceNotCapable,
  unknownChecking,
  unknownTimedOut,
  unknownError,
  installed,
  installRequested,
}

class CampusArCoreAvailability {
  const CampusArCoreAvailability({
    required this.status,
    required this.supported,
    required this.transient,
    required this.installed,
    required this.needsInstallOrUpdate,
    required this.ready,
  });

  final CampusArCoreStatus status;
  final bool supported;
  final bool transient;
  final bool installed;
  final bool needsInstallOrUpdate;
  final bool ready;

  factory CampusArCoreAvailability.fromMap(Map<Object?, Object?> map) {
    return CampusArCoreAvailability(
      status: _statusFromString(map['status'] as String?),
      supported: map['supported'] as bool? ?? false,
      transient: map['transient'] as bool? ?? false,
      installed: map['installed'] as bool? ?? false,
      needsInstallOrUpdate: map['needsInstallOrUpdate'] as bool? ?? false,
      ready: map['ready'] as bool? ?? false,
    );
  }

  static CampusArCoreStatus _statusFromString(String? value) {
    return switch (value) {
      'supported_installed' => CampusArCoreStatus.supportedInstalled,
      'supported_not_installed' => CampusArCoreStatus.supportedNotInstalled,
      'supported_apk_too_old' => CampusArCoreStatus.supportedApkTooOld,
      'unsupported_device_not_capable' =>
        CampusArCoreStatus.unsupportedDeviceNotCapable,
      'unknown_checking' => CampusArCoreStatus.unknownChecking,
      'unknown_timed_out' => CampusArCoreStatus.unknownTimedOut,
      'installed' => CampusArCoreStatus.installed,
      'install_requested' => CampusArCoreStatus.installRequested,
      _ => CampusArCoreStatus.unknownError,
    };
  }
}

class CampusArCoreGeospatialSupport {
  const CampusArCoreGeospatialSupport({
    required this.supported,
    required this.mode,
  });

  final bool supported;
  final String mode;

  factory CampusArCoreGeospatialSupport.fromMap(Map<Object?, Object?> map) {
    return CampusArCoreGeospatialSupport(
      supported: map['supported'] as bool? ?? false,
      mode: map['mode'] as String? ?? 'unknown',
    );
  }
}

class CampusArCoreService {
  CampusArCoreService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('se_nav_ar/arcore');

  final MethodChannel _channel;

  Future<CampusArCoreAvailability> checkAvailability() async {
    final result = await _channel.invokeMethod<Object?>('checkAvailability');

    if (result is! Map) {
      throw const FormatException('Invalid ARCore availability response.');
    }

    return CampusArCoreAvailability.fromMap(result);
  }

  Future<CampusArCoreGeospatialSupport> checkGeospatialSupport() async {
    final result = await _channel.invokeMethod<Object?>(
      'checkGeospatialSupport',
    );

    if (result is! Map) {
      throw const FormatException('Invalid ARCore Geospatial response.');
    }

    return CampusArCoreGeospatialSupport.fromMap(result);
  }

  Future<bool> validateGeospatialSession() async {
    final result = await _channel.invokeMethod<Object?>(
      'validateGeospatialSession',
    );

    if (result is! Map) {
      throw const FormatException(
        'Invalid ARCore Geospatial session validation response.',
      );
    }

    return result['configured'] as bool? ?? false;
  }

  Future<CampusArCoreAvailability> requestInstall({
    bool userRequestedInstall = true,
  }) async {
    final result = await _channel.invokeMethod<Object?>(
      'requestInstall',
      <String, Object?>{'userRequestedInstall': userRequestedInstall},
    );

    if (result is! Map) {
      throw const FormatException('Invalid ARCore install response.');
    }

    return CampusArCoreAvailability.fromMap(result);
  }
}
