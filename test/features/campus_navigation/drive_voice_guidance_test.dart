import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_location_service.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_route.dart';
import 'package:se_nav_ar/features/campus_navigation/data/drive_tts_engine.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_navigation_session_controller.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_reroute_controller.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/drive_navigation_controller.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/drive_voice_guidance_controller.dart';

class _Session extends CampusNavigationSessionController {
  _Session() : super(CampusLocationService());
  Position? fix;
  NavigationTravelMode travelMode = NavigationTravelMode.drive;
  @override
  Position? get locationFix => fix;
  @override
  NavigationTravelMode get mode => travelMode;
  void emit() => notifyListeners();
}

class _Reroute extends CampusRerouteController {
  _Reroute(CampusNavigationSessionController session)
    : super(
        session,
        ({
          required originLatitude,
          required originLongitude,
          required destinationLatitude,
          required destinationLongitude,
        }) async => throw StateError('No network in voice tests'),
      );
  void requesting(bool value) {
    status = value
        ? CampusRerouteStatus.requesting
        : CampusRerouteStatus.success;
    notifyListeners();
  }
}

class _Speech implements DriveTtsEngine {
  final spoken = <String>[];
  int stops = 0;
  bool available = true;
  Completer<void>? speaking;
  Completer<bool>? initializing;
  @override
  Future<bool> initialize() async =>
      initializing == null ? available : initializing!.future;
  @override
  Future<void> speak(String text) async {
    spoken.add(text);
    await speaking?.future;
  }

  @override
  Future<void> stop() async {
    stops++;
  }
}

Position _fix(int second) => Position(
  latitude: .004,
  longitude: .0002,
  timestamp: DateTime(2026, 10, 7).add(Duration(seconds: second)),
  accuracy: 3,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: 90,
  headingAccuracy: 1,
  speed: 5,
  speedAccuracy: 1,
);

Future<void> _flush() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const route = [
    LatLng(0, 0),
    LatLng(.004, 0),
    LatLng(.004, .004),
    LatLng(.008, .004),
  ];
  late _Session session;
  late _Reroute reroute;
  late DriveNavigationController drive;
  late _Speech speech;
  late DriveVoiceGuidanceController voice;
  setUp(() {
    session = _Session()
      ..status = CampusNavigationSessionStatus.navigating
      ..routePoints = route
      ..remainingDistanceMeters = 1300;
    reroute = _Reroute(session);
    drive = DriveNavigationController(
      session,
      compassStream: const Stream.empty(),
    );
    speech = _Speech();
    voice = DriveVoiceGuidanceController(drive, reroute, speech);
  });
  tearDown(() {
    voice.dispose();
    drive.dispose();
    reroute.dispose();
    session.dispose();
  });

  Future<void> approach(double meters) async {
    final progress = drive.nextTurn!.candidate.routeProgressMeters;
    session.currentPosition = route.first;
    session.progressMeters = progress - meters;
    session.emit();
    await _flush();
  }

  test(
    'each maneuver stage speaks once despite jitter and repeated updates',
    () async {
      await approach(300);
      await approach(280);
      await approach(310);
      await approach(290);
      await approach(100);
      await approach(90);
      await approach(110);
      await approach(30);
      await approach(20);
      session.emit();
      await _flush();
      expect(speech.spoken, [
        'อีก 300 เมตร เลี้ยวขวา',
        'อีก 100 เมตร เลี้ยวขวา',
        'เลี้ยวขวา',
      ]);
    },
  );

  test('entering inside urgent range skips older distance stages', () async {
    await approach(25);
    expect(speech.spoken, ['เลี้ยวขวา']);
  });

  test(
    'a new maneuver resets stages only after the controller confirms passage',
    () async {
      await approach(100);
      await approach(25);
      final first = drive.nextTurn!.candidate;
      // A scalar jump cannot make voice select the later left turn.
      session.progressMeters = first.routeProgressMeters + 350;
      session.emit();
      await _flush();
      expect(drive.nextTurn!.candidate, same(first));
      expect(speech.spoken, ['อีก 100 เมตร เลี้ยวขวา', 'เลี้ยวขวา']);
      session.currentPosition = const LatLng(.004, .0002);
      session.fix = _fix(1);
      session.emit();
      await _flush();
      expect(drive.nextTurn!.candidate, same(first));
      session.fix = _fix(2);
      session.emit();
      await _flush();
      expect(drive.nextTurn!.candidate, isNot(same(first)));
      expect(speech.spoken.last, 'อีก 90 เมตร เลี้ยวซ้าย');
      await approach(25);
      expect(speech.spoken.last, 'เลี้ยวซ้าย');
    },
  );

  test(
    'reroute immediately stops playback, cancels queued stages and announces once',
    () async {
      speech.speaking = Completer<void>();
      await approach(300);
      final stops = speech.stops;
      await approach(100); // Queued behind the outstanding platform result.
      reroute.requesting(true);
      reroute.requesting(true);
      session.emit();
      expect(speech.stops, greaterThan(stops));
      speech.speaking!.complete();
      await _flush();
      expect(speech.spoken, [
        'อีก 300 เมตร เลี้ยวขวา',
        'กำลังคำนวณเส้นทางใหม่',
      ]);
      const newRoute = [LatLng(0, 0), LatLng(.004, 0), LatLng(.004, -.004)];
      session.routePoints = newRoute;
      session.progressMeters = 0;
      session.emit();
      reroute.requesting(false);
      await _flush();
      await approach(100);
      expect(speech.spoken.last, 'อีก 100 เมตร เลี้ยวซ้าย');
      expect(
        speech.spoken.where((s) => s == 'กำลังคำนวณเส้นทางใหม่'),
        hasLength(1),
      );
    },
  );

  test(
    'near arrival and confirmed arrival each speak once and override maneuvers',
    () async {
      await approach(100);
      session.remainingDistanceMeters = 0;
      session.emit();
      await _flush();
      session.emit();
      await _flush();
      expect(speech.spoken.last, 'ใกล้ถึงจุดหมาย');
      expect(session.status, CampusNavigationSessionStatus.navigating);
      session.status = CampusNavigationSessionStatus.arrived;
      session.emit();
      await _flush();
      session.emit();
      await _flush();
      expect(speech.spoken.where((s) => s == 'ใกล้ถึงจุดหมาย'), hasLength(1));
      expect(speech.spoken.where((s) => s == 'ถึงจุดหมายแล้ว'), hasLength(1));
    },
  );

  test(
    'End cancels speech, invalidates queued prompts and prevents new voice',
    () async {
      speech.speaking = Completer<void>();
      await approach(300);
      await approach(100);
      final stops = speech.stops;
      await voice.stop();
      expect(speech.stops, greaterThan(stops));
      speech.speaking!.complete();
      await _flush();
      await approach(25);
      expect(speech.spoken, ['อีก 300 เมตร เลี้ยวขวา']);
    },
  );

  test('late engine initialization cannot speak after End', () async {
    voice.dispose();
    speech = _Speech()..initializing = Completer<bool>();
    voice = DriveVoiceGuidanceController(drive, reroute, speech);
    await approach(100);
    await voice.stop();
    speech.initializing!.complete(true);
    await _flush();
    expect(speech.spoken, isEmpty);
  });

  test(
    'external session End cancels voice even after its mode resets to WALK',
    () async {
      speech.speaking = Completer<void>();
      await approach(300);
      await approach(100);
      final stops = speech.stops;
      session.status = CampusNavigationSessionStatus.idle;
      session.travelMode = NavigationTravelMode.walk;
      session.emit();
      expect(speech.stops, greaterThan(stops));
      speech.speaking!.complete();
      await _flush();
      expect(speech.spoken, ['อีก 300 เมตร เลี้ยวขวา']);
    },
  );

  test(
    'unavailable TTS leaves navigation and confirmed arrival working',
    () async {
      voice.dispose();
      speech = _Speech()..available = false;
      voice = DriveVoiceGuidanceController(drive, reroute, speech);
      await approach(100);
      expect(drive.nextTurn, isNotNull);
      expect(session.status, CampusNavigationSessionStatus.navigating);
      session.status = CampusNavigationSessionStatus.arrived;
      session.emit();
      await _flush();
      expect(speech.spoken, isEmpty);
      expect(session.status, CampusNavigationSessionStatus.arrived);
    },
  );

  test('straight instruction is sparse, not repeated on GPS updates', () async {
    session.currentPosition = route.first;
    for (var i = 0; i < 5; i++) {
      session.emit();
      await _flush();
    }
    expect(speech.spoken, ['ตรงไปตามเส้นทาง']);
  });

  group('Android offline adapter', () {
    const channel = MethodChannel('flutter_tts');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test(
      'selects installed offline Thai voice, uses flush queue and never cloud voice',
      () async {
        final calls = <MethodCall>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'getVoices') {
            return [
              {
                'name': 'cloud-thai',
                'locale': 'th-TH',
                'network_required': '1',
              },
              {
                'name': 'not-downloaded',
                'locale': 'th-TH',
                'network_required': '0',
                'features': 'notInstalled',
              },
              {
                'name': 'offline-thai',
                'locale': 'th-TH',
                'network_required': '0',
                'features': '',
              },
            ];
          }
          if (call.method == 'isLanguageInstalled') return true;
          return 1;
        });
        final engine = FlutterDriveTtsEngine();
        expect(await engine.initialize(), isTrue);
        expect(await engine.initialize(), isTrue);
        expect(calls.where((c) => c.method == 'getVoices'), hasLength(1));
        expect(calls.singleWhere((c) => c.method == 'setVoice').arguments, {
          'name': 'offline-thai',
          'locale': 'th-TH',
        });
        expect(
          calls.singleWhere((c) => c.method == 'setQueueMode').arguments,
          0,
        );
        await engine.speak('เลี้ยวซ้าย');
        await engine.stop();
        expect(calls.where((c) => c.method == 'speak'), hasLength(1));
        expect(calls.last.method, 'stop');
      },
    );

    test(
      'cloud-only Thai or a missing plugin disables speech without throwing',
      () async {
        var speaks = 0;
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'getVoices') {
            return [
              {'name': 'cloud', 'locale': 'th-TH', 'network_required': '1'},
            ];
          }
          if (call.method == 'speak') speaks++;
          return 1;
        });
        final cloudOnly = FlutterDriveTtsEngine();
        expect(await cloudOnly.initialize(), isFalse);
        await cloudOnly.speak('เลี้ยวซ้าย');
        expect(speaks, 0);
        messenger.setMockMethodCallHandler(
          channel,
          (_) async => throw MissingPluginException(),
        );
        expect(await FlutterDriveTtsEngine().initialize(), isFalse);
      },
    );

    test(
      'speech failure still allows stopping the initialized native engine',
      () async {
        var stops = 0;
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'getVoices') {
            return [
              {
                'name': 'offline',
                'locale': 'th-TH',
                'network_required': '0',
                'features': '',
              },
            ];
          }
          if (call.method == 'isLanguageInstalled') return true;
          if (call.method == 'speak') {
            throw PlatformException(code: 'ttsUnavailable');
          }
          if (call.method == 'stop') stops++;
          return 1;
        });
        final engine = FlutterDriveTtsEngine();
        expect(await engine.initialize(), isTrue);
        await engine.speak('เลี้ยวซ้าย');
        await engine.stop();
        expect(stops, 1);
      },
    );
  });
}
