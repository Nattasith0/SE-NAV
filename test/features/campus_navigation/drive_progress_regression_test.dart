import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_location_service.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_route.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_ar_route_turn_detector.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_navigation_session_controller.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/drive_navigation_controller.dart';

class _Feed extends CampusLocationService {
  final samples = StreamController<CampusLocationResult>.broadcast(sync: true);
  @override
  Stream<CampusLocationResult> watchNavigationLocation() => samples.stream;
  void fix(LatLng point, int seconds, {double speed = 5}) {
    samples.add(
      CampusLocationResult(
        CampusLocationStatus.connected,
        position: Position(
          latitude: point.latitude,
          longitude: point.longitude,
          timestamp: DateTime(2026, 10, 7).add(Duration(seconds: seconds)),
          accuracy: 3,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 0,
          headingAccuracy: 1,
          speed: speed,
          speedAccuracy: 1,
        ),
      ),
    );
  }
}

CampusRoute _route(int meters) => CampusRoute.fromMap({
  'distanceMeters': meters,
  'duration': '120s',
  'encodedPolyline': 'fixture',
}, mode: NavigationTravelMode.drive);

void main() {
  late _Feed feed;
  late CampusNavigationSessionController session;
  late DriveNavigationController drive;
  // Final leg returns alongside the first. GPS can be closer to that later
  // leg even while the vehicle is approaching the very first left turn.
  const points = [
    LatLng(0, 0),
    LatLng(.001, 0),
    LatLng(.001, -.001),
    LatLng(.002, -.001),
    LatLng(.002, .0001),
    LatLng(0, .0001),
  ];
  setUp(() async {
    feed = _Feed();
    session = CampusNavigationSessionController(feed);
    await session.start(
      route: _route(700),
      points: points,
      destination: points.last,
    );
    drive = DriveNavigationController(
      session,
      compassStream: const Stream.empty(),
    );
  });
  tearDown(() async {
    drive.dispose();
    session.dispose();
    await feed.samples.close();
  });

  test('parallel/crossing GPS jitter cannot skip the upcoming left turn', () {
    feed.fix(const LatLng(.0006, 0), 0);
    feed.fix(const LatLng(.00078, .00009), 1);
    expect(session.progressMeters, closeTo(86.7, 1));
    expect(drive.nextTurn!.direction, CampusArTurnDirection.left);
    expect(drive.nextTurn!.distanceToTurnMeters, closeTo(24.5, 1));
    feed.fix(const LatLng(.0008, .00012), 2);
    expect(session.progressMeters, lessThan(100));
    expect(drive.nextTurn!.direction, CampusArTurnDirection.left);
    expect(session.status, CampusNavigationSessionStatus.navigating);

    feed.fix(const LatLng(.001, -.00012), 3);
    expect(drive.nextTurn!.direction, CampusArTurnDirection.left);
    feed.fix(
      const LatLng(.001, -.00012),
      3,
    ); // Duplicate GPS is not a confirmation.
    expect(drive.nextTurn!.direction, CampusArTurnDirection.left);
    feed.fix(const LatLng(.001, -.00022), 4);
    expect(drive.nextTurn!.direction, CampusArTurnDirection.right);
    expect(drive.nextTurn!.distanceToTurnMeters, greaterThan(80));
  });

  test(
    'confirmed right turn is replaced on the second distinct outgoing fix',
    () {
      const bends = [
        LatLng(0, 0),
        LatLng(.001, 0),
        LatLng(.001, .001),
        LatLng(.002, .001),
      ];
      session.replaceRoute(
        route: _route(334),
        points: bends,
        destination: bends.last,
      );
      feed.fix(const LatLng(.0008, 0), 0);
      final firstTurn = drive.nextTurn!.candidate;
      expect(drive.nextTurn!.direction, CampusArTurnDirection.right);
      feed.fix(const LatLng(.001, .0002), 5);
      expect(
        session.progressMeters,
        greaterThan(firstTurn.routeProgressMeters),
      );
      expect(drive.nextTurn!.candidate, same(firstTurn));
      expect(drive.nextTurn!.distanceToTurnMeters, 0);
      feed.fix(const LatLng(.001, .0002), 5);
      drive.setPaused(true);
      drive.setPaused(false);
      expect(drive.nextTurn!.candidate, same(firstTurn));
      feed.fix(const LatLng(.001, .0003), 6);
      expect(drive.nextTurn!.candidate.vertexIndex, 2);
      expect(drive.nextTurn!.direction, CampusArTurnDirection.left);
      expect(drive.nextTurn!.distanceToTurnMeters, greaterThan(70));
    },
  );

  test('an unconfirmed fix resets passage evidence for the pending turn', () {
    feed.fix(const LatLng(.0008, 0), 0);
    final firstTurn = drive.nextTurn!.candidate;
    feed.fix(const LatLng(.001, -.0002), 5);
    expect(drive.nextTurn!.candidate, same(firstTurn));
    // Return to the incoming road: monotonic progress must not count as proof.
    feed.fix(const LatLng(.00098, 0), 6);
    expect(drive.nextTurn!.candidate, same(firstTurn));
    feed.fix(const LatLng(.001, -.0002), 7);
    expect(drive.nextTurn!.candidate, same(firstTurn));
    feed.fix(const LatLng(.001, -.0003), 8);
    expect(drive.nextTurn!.candidate.vertexIndex, 2);
  });

  test(
    'approaching the turn or extending the incoming road is not passage',
    () {
      feed.fix(const LatLng(.0008, 0), 0);
      // Simulate a scalar forward jump independently of the guarded projector.
      session.progressMeters = 140;
      feed.fix(const LatLng(.0009, 0), 1);
      feed.fix(const LatLng(.0011, 0), 2);
      expect(drive.nextTurn!.direction, CampusArTurnDirection.left);
    },
  );

  test('a crossing with a closer later segment keeps the first maneuver', () {
    const crossing = [
      LatLng(0, 0),
      LatLng(.001, 0),
      LatLng(.001, -.001),
      LatLng(.0008, -.001),
      LatLng(.0008, .001),
      LatLng(.002, .001),
    ];
    session.replaceRoute(
      route: _route(700),
      points: crossing,
      destination: crossing.last,
    );
    feed.fix(const LatLng(.0006, 0), 0);
    feed.fix(const LatLng(.00079, .00004), 1);
    feed.fix(const LatLng(.0008, .00003), 2);
    expect(session.progressMeters, lessThan(100));
    expect(drive.nextTurn!.candidate.vertexIndex, 1);
    expect(drive.nextTurn!.direction, CampusArTurnDirection.left);
  });

  test('sparse fixes beyond another bend do not leave the old turn stuck', () {
    const bends = [
      LatLng(0, 0),
      LatLng(.001, 0),
      LatLng(.001, -.0001),
      LatLng(.0009, -.0001),
      LatLng(.0009, 0),
      LatLng(.002, 0),
    ];
    session.replaceRoute(
      route: _route(250),
      points: bends,
      destination: bends.last,
    );
    feed.fix(const LatLng(.0008, 0), 0);
    feed.fix(const LatLng(.001, -.00008), 1);
    expect(drive.nextTurn!.candidate.vertexIndex, 1);
    // Already on the third leg; raw bearing from the old corner no longer
    // points along its outgoing westbound segment.
    feed.fix(const LatLng(.0009, 0), 2);
    expect(session.driveProjectedSegmentIndex, greaterThan(1));
    expect(drive.nextTurn!.candidate.vertexIndex, greaterThan(1));
  });

  test(
    'far off-route fixes cannot advance progress while reroute confirms',
    () {
      feed.fix(const LatLng(.0006, 0), 0);
      final before = session.progressMeters;
      for (var i = 1; i <= 3; i++) {
        feed.fix(const LatLng(.0008, .001), i);
        expect(session.progressMeters, before);
      }
      expect(session.isOffRoute, isTrue);
      expect(drive.nextTurn, isNull);
    },
  );

  test('nearby final leg cannot confirm arrival from the start of a loop', () {
    feed.fix(const LatLng(0, 0), 0);
    feed.fix(const LatLng(0, .00009), 1);
    expect(session.status, CampusNavigationSessionStatus.navigating);
    expect(session.progressMeters, lessThan(20));
    expect(session.remainingDistanceMeters, greaterThan(600));
  });

  test(
    'reroute resets continuity and maneuver; short-route arrival needs two fixes',
    () {
      feed.fix(const LatLng(.0008, 0), 0);
      const replacement = [LatLng(.001, -.00098), LatLng(.001, -.001)];
      session.replaceRoute(
        route: _route(2),
        points: replacement,
        destination: replacement.last,
      );
      expect(session.mode, NavigationTravelMode.drive);
      expect(session.progressMeters, 0);
      expect(session.remainingDistanceMeters, 2);
      expect(drive.nextTurn, isNull);
      feed.fix(replacement.last, 1);
      expect(session.remainingDistanceMeters, 0);
      expect(session.status, CampusNavigationSessionStatus.navigating);
      feed.fix(replacement.last, 2);
      expect(session.status, CampusNavigationSessionStatus.arrived);
      expect(session.remainingDistanceMeters, 0);
      expect(feed.samples.hasListener, isFalse);
    },
  );

  test(
    'normal moving fixes cross multiple dense vertices without stalling',
    () {
      final dense = List.generate(51, (i) => LatLng(i * .00001, 0));
      session.replaceRoute(
        route: _route(56),
        points: dense,
        destination: dense.last,
      );
      feed.fix(dense.first, 0);
      feed.fix(dense[20], 1, speed: 22);
      expect(session.progressMeters, greaterThan(15));
      feed.fix(dense[35], 2, speed: 16);
      expect(session.progressMeters, greaterThan(32));
      expect(session.status, CampusNavigationSessionStatus.navigating);
    },
  );
}
