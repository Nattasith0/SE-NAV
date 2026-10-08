import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:se_nav_ar/features/campus_navigation/data/campus_location_service.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_ar_navigation_screen.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_navigation_session_controller.dart';

class _Session extends CampusNavigationSessionController {
  _Session() : super(CampusLocationService());
  void arrive() {
    status = CampusNavigationSessionStatus.arrived;
    notifyListeners();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'fallback map is visible; compass rebuilds only arrow, arrival hides map',
    (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('se_nav_ar/arcore'),
        (_) async => {'ready': false},
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/camera'),
        (_) async => <Object>[],
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('hemanthraj/flutter_compass'),
        (_) async => null,
      );
      final session = _Session()
        ..status = CampusNavigationSessionStatus.navigating
        ..routePoints = const [LatLng(0, 0), LatLng(0.001, 0)]
        ..remainingPoints = const [LatLng(0, 0), LatLng(0.001, 0)]
        ..currentPosition = const LatLng(0, 0);
      await tester.pumpWidget(
        MaterialApp(home: CampusArNavigationScreen(session: session)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(GoogleMap), findsOneWidget);
      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      final map = tester.widget<GoogleMap>(find.byType(GoogleMap));
      for (final heading in [0.0, 90.0]) {
        await messenger.handlePlatformMessage(
          'hemanthraj/flutter_compass',
          const StandardMethodCodec().encodeSuccessEnvelope([
            heading,
            heading,
            1.0,
          ]),
          (_) {},
        );
        await tester.pump();
      }
      expect(find.byIcon(Icons.navigation_rounded), findsOneWidget);
      expect(
        identical(tester.widget<Scaffold>(find.byType(Scaffold)), scaffold),
        isTrue,
      );
      expect(
        identical(tester.widget<GoogleMap>(find.byType(GoogleMap)), map),
        isTrue,
      );
      session.arrive();
      await tester.pump();
      expect(find.byType(GoogleMap), findsNothing);
      expect(find.byIcon(Icons.navigation_rounded), findsNothing);
      await session.end();
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      session.dispose();
      for (final channel in [
        'se_nav_ar/arcore',
        'plugins.flutter.io/camera',
        'hemanthraj/flutter_compass',
      ]) {
        messenger.setMockMethodCallHandler(MethodChannel(channel), null);
      }
    },
  );
}
