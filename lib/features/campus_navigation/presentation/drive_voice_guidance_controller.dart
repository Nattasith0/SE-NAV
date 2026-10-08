import 'dart:async';

import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../data/campus_route.dart';
import '../data/drive_tts_engine.dart';
import 'campus_ar_route_turn_detector.dart';
import 'campus_navigation_session_controller.dart';
import 'campus_reroute_controller.dart';
import 'drive_navigation_controller.dart';

/// Voice presentation of the confirmed DRIVE maneuver. Does not select turns,
/// project GPS, or change session/arrival/reroute decisions.
class DriveVoiceGuidanceController {
  DriveVoiceGuidanceController(this.drive, this.reroute, this.engine) {
    _ready = _initialize();
    drive.addListener(_update);
    reroute.addListener(_update);
    _update();
  }

  final DriveNavigationController drive;
  final CampusRerouteController reroute;
  final DriveTtsEngine engine;
  late final Future<bool> _ready;
  Future<void> _work = Future.value();
  Future<void> _cancellation = Future.value();
  Future<void>? _stopFuture;
  List<LatLng>? _route;
  CampusArRouteTurnCandidate? _turn;
  int _stage = 0, _revision = 0;
  bool _rerouteSpoken = false, _silenced = false, _stopped = false;
  bool _straightSpoken = false, _nearSpoken = false, _arrivedSpoken = false;

  Future<bool> _initialize() async {
    try {
      return await engine.initialize().timeout(const Duration(seconds: 5));
    } catch (_) {
      return false;
    }
  }

  void _update() {
    if (_stopped) return;
    final session = drive.session;
    if (session.mode != NavigationTravelMode.drive) {
      // Session.end() clears its route and restores the default WALK mode.
      if (!_silenced) _cancelPending();
      _silenced = true;
      return;
    }
    if (!identical(_route, session.routePoints)) {
      if (_route != null) _cancelPending();
      _route = session.routePoints;
      _turn = null;
      _stage = 0;
      _straightSpoken = false;
    }
    if (session.status == CampusNavigationSessionStatus.arrived) {
      if (!_arrivedSpoken) {
        _arrivedSpoken = true;
        _announce('ถึงจุดหมายแล้ว');
      }
      return;
    }
    if (!session.isNavigating) {
      if (!_silenced) _cancelPending();
      _silenced = true;
      return;
    }
    if (reroute.isRequesting) {
      if (!_rerouteSpoken) {
        _rerouteSpoken = true;
        _announce('กำลังคำนวณเส้นทางใหม่');
      }
      return;
    }
    if (session.isOffRoute) {
      if (!_silenced) _cancelPending();
      _silenced = true;
      return;
    }
    _rerouteSpoken = false;
    _silenced = false;
    if (session.currentPosition == null) return;
    if (session.remainingDistanceMeters == 0) {
      if (!_nearSpoken) {
        _nearSpoken = true;
        _announce('ใกล้ถึงจุดหมาย');
      }
      return;
    }
    final upcoming = drive.nextTurn;
    if (!identical(_turn, upcoming?.candidate)) {
      if (_turn != null) _cancelPending();
      _turn = upcoming?.candidate;
      _stage = 0;
    }
    final distance = upcoming?.distanceToTurnMeters;
    if (upcoming == null || (distance != null && distance > 300)) {
      if (!_straightSpoken && _stage == 0) {
        _straightSpoken = true;
        _announce('ตรงไปตามเส้นทาง');
      }
      return;
    }
    if (distance == null || !distance.isFinite) return;
    final stage = distance <= 30
        ? 3
        : distance <= 100
        ? 2
        : 1;
    if (stage <= _stage) return;
    _stage =
        stage; // Skip missed earlier stages, never burst all three prompts.
    final direction = upcoming.direction == CampusArTurnDirection.left
        ? 'เลี้ยวซ้าย'
        : 'เลี้ยวขวา';
    // Speak the current rounded distance; sparse fixes must not claim a turn
    // is still 300m away when the first usable sample was already at 180m.
    final meters = (distance / 10).round() * 10;
    _announce(stage == 3 ? direction : 'อีก $meters เมตร $direction');
  }

  Future<void> _safeStop() async {
    try {
      await engine.stop().timeout(const Duration(seconds: 2));
    } catch (_) {
      // Speech failures never interrupt navigation or End.
    }
  }

  void _cancelPending() {
    _revision++;
    unawaited(_interrupt());
  }

  Future<void> _interrupt() {
    final previous = _cancellation;
    final current = _safeStop();
    // A slower earlier stop must finish before the latest prompt can start.
    return _cancellation = Future.wait([previous, current]).then((_) {});
  }

  void _announce(String text) {
    final revision = ++_revision;
    // Interrupt native playback immediately, even if an old Dart job is
    // awaiting a platform result. Serialized jobs discard obsolete revisions.
    final cancelled = _interrupt();
    _work = _work.then((_) async {
      await cancelled;
      if (_stopped || revision != _revision || !await _ready) return;
      if (_stopped || revision != _revision) return;
      try {
        await engine.speak(text).timeout(const Duration(seconds: 2));
      } catch (_) {
        // No retries or cloud fallback.
      }
    });
  }

  Future<void> stop() {
    if (_stopFuture != null) return _stopFuture!;
    _stopped = true;
    _revision++;
    return _stopFuture = _interrupt();
  }

  void dispose() {
    drive.removeListener(_update);
    reroute.removeListener(_update);
    unawaited(stop());
  }
}
