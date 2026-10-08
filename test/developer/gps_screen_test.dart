import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:se_nav_ar/developer/localization_experiment/gps_localization_screen.dart';
import 'package:se_nav_ar/developer/localization_experiment/location_source.dart';

class FakeLocation extends ExperimentLocationSource {
  int checks = 0, requests = 0, listens = 0;
  bool enabled = true;
  LocationPermission permission = LocationPermission.denied;
  final stream = StreamController<Position>.broadcast();
  final status = StreamController<ServiceStatus>.broadcast();
  @override
  bool get supported => true;
  @override
  Future<bool> servicesEnabled() async {
    checks++;
    return enabled;
  }

  @override
  Future<LocationPermission> checkPermission() async => permission;
  @override
  Future<LocationPermission> requestPermission() async {
    requests++;
    return permission;
  }

  @override
  Stream<Position> positions() {
    listens++;
    return stream.stream;
  }

  @override
  Stream<ServiceStatus> services() => status.stream;
}

void main() {
  // Real CSV filesystem work is outside the widget test's fake clock. Yield
  // the event loop until the observable state completes, with a failure bound.
  Future<void> waitFor(
    WidgetTester tester,
    FutureOr<bool> Function() completed, {
    required String reason,
  }) async {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    var done = false;
    while (!done && DateTime.now().isBefore(deadline)) {
      done = (await tester.runAsync(() async => await completed()))!;
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    expect(done, isTrue, reason: reason);
  }

  bool startEnabled(WidgetTester tester) {
    final button = find.widgetWithText(FilledButton, 'Start Recording');
    return button.evaluate().isNotEmpty &&
        tester.widget<FilledButton>(button).onPressed != null;
  }

  Future<void> show(
    WidgetTester tester,
    FakeLocation source,
    Directory dir,
  ) async {
    SharedPreferences.setMockInitialValues({
      'gps_experiment_lat': '13.0',
      'gps_experiment_lon': '100.0',
    });
    await tester.pumpWidget(
      MaterialApp(
        home: GpsLocalizationScreen(
          locationSource: source,
          recordingDirectory: dir,
        ),
      ),
    );
    await waitFor(
      tester,
      () => startEnabled(tester),
      reason: 'Screen loading must complete before starting',
    );
    await tester.ensureVisible(find.text('Start Recording'));
    await tester.pumpAndSettle();
  }

  for (final permanent in [false, true]) {
    testWidgets('permission denied, permanent=$permanent: no stream or CSV', (
      tester,
    ) async {
      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('gps_screen'),
      ))!;
      final source = FakeLocation()
        ..permission = permanent
            ? LocationPermission.deniedForever
            : LocationPermission.denied;
      await show(tester, source, dir);
      expect(source.checks, 0); // Opening the screen itself requests nothing.
      await tester.runAsync(() => tester.tap(find.text('Start Recording')));
      await tester.pumpAndSettle();
      expect(source.listens, 0);
      expect(source.requests, permanent ? 0 : 1);
      expect(find.textContaining('permission denied'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await source.stream.close();
      await source.status.close();
      await tester.runAsync(() => dir.delete(recursive: true));
    });
  }
  testWidgets('disabled services diagnostic; no permission prompt', (
    tester,
  ) async {
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('gps_disabled'),
    ))!;
    final source = FakeLocation()..enabled = false;
    await show(tester, source, dir);
    await tester.runAsync(() => tester.tap(find.text('Start Recording')));
    await tester.pumpAndSettle();
    expect(find.textContaining('location services disabled'), findsOneWidget);
    expect(source.requests, 0);
    expect(source.listens, 0);
    await tester.pumpWidget(const SizedBox());
    await source.stream.close();
    await source.status.close();
    await tester.runAsync(() => dir.delete(recursive: true));
  });
  testWidgets('start/stop and leaving screen release location subscriptions', (
    tester,
  ) async {
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('gps_lifecycle'),
    ))!;
    final source = FakeLocation()..permission = LocationPermission.whileInUse;
    await show(tester, source, dir);
    await tester.runAsync(() => tester.tap(find.text('Start Recording')));
    await waitFor(
      tester,
      () => source.stream.hasListener && source.status.hasListener,
      reason: 'Starting must subscribe to positions and service status',
    );
    await tester.pumpAndSettle();
    expect(
      source.stream.hasListener,
      isTrue,
      reason: tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data)
          .join(' | '),
    );
    expect(find.textContaining('no location available'), findsOneWidget);
    await tester.ensureVisible(find.text('Stop Recording'));
    await tester.pumpAndSettle();
    await tester.runAsync(() => tester.tap(find.text('Stop Recording')));
    await tester.scrollUntilVisible(
      find.text('Start Recording'),
      -160,
      scrollable: find.byType(Scrollable).first,
    );
    await waitFor(
      tester,
      () => startEnabled(tester),
      reason: 'Stop must finish CSV close before allowing restart',
    );
    expect(source.stream.hasListener, isFalse);
    expect(source.status.hasListener, isFalse);
    await tester.scrollUntilVisible(
      find.text('Start Recording'),
      -160,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.runAsync(() => tester.tap(find.text('Start Recording')));
    await waitFor(
      tester,
      () => source.stream.hasListener && source.status.hasListener,
      reason: 'Starting must subscribe to positions and service status',
    );
    await tester.pumpAndSettle();
    expect(
      source.stream.hasListener,
      isTrue,
      reason: tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data)
          .join(' | '),
    );
    await tester.pumpWidget(const SizedBox());
    await waitFor(
      tester,
      () => !source.stream.hasListener && !source.status.hasListener,
      reason: 'Leaving the screen must cancel both subscriptions',
    );
    expect(source.stream.hasListener, isFalse);
    expect(source.status.hasListener, isFalse);
    expect(source.listens, 2);
    await source.stream.close();
    await source.status.close();
    // dispose closes the CSV asynchronously. Windows holds its file handle
    // until that close finishes; wait for actual release, not a fixed delay.
    await waitFor(tester, () async {
      try {
        await dir.delete(recursive: true);
        return true;
      } on FileSystemException catch (error) {
        if (error.osError?.errorCode != 32) rethrow;
        return false;
      }
    }, reason: 'Leaving must release the CSV file handle');
  });
}
