import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:se_nav_ar/core/theme/app_theme.dart';
import 'package:se_nav_ar/features/home/presentation/home_screen.dart';

const screenshotDirectory = String.fromEnvironment('SE_NAV_UI_SNAPSHOTS');
const thaiFontPath = String.fromEnvironment('SE_NAV_TEST_FONT');
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (thaiFontPath.isNotEmpty) {
      final font = FontLoader('Roboto')
        ..addFont(
          File(thaiFontPath).readAsBytes().then((b) => ByteData.sublistView(b)),
        );
      await font.load();
      final fallback = FontLoader('Ahem')
        ..addFont(
          File(thaiFontPath).readAsBytes().then((b) => ByteData.sublistView(b)),
        );
      await fallback.load();
      final icons = FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await icons.load();
    }
  });
  Future<GoRouter> show(
    WidgetTester tester,
    Widget screen, {
    double scale = 1,
    Size size = const Size(360, 800),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => screen),
        GoRoute(path: '/home', builder: (_, _) => const Text('HOME')),
        GoRoute(
          path: '/navigation',
          builder: (_, _) => const Text('NAVIGATION'),
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp.router(
        theme: AppTheme.lightTheme,
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: RepaintBoundary(key: const ValueKey('capture'), child: child!),
        ),
      ),
    );
    await tester.pumpAndSettle();
    addTearDown(router.dispose);
    for (final image in tester.widgetList<Image>(find.byType(Image))) {
      await tester.runAsync(
        () => precacheImage(
          image.image,
          tester.element(find.byType(Scaffold).first),
          onError: (_, _) {},
        ),
      );
    }
    await tester.pumpAndSettle();
    return router;
  }

  Future<void> screenshot(WidgetTester tester, String name) async {
    if (screenshotDirectory.isEmpty) return;
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('capture')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final directory = Directory(screenshotDirectory);
      await directory.create(recursive: true);
      await File(
        '${directory.path}/$name.png',
      ).writeAsBytes(data!.buffer.asUint8List());
      image.dispose();
    });
  }

  testWidgets('home has destination-first entry and no duplicate QR scanning', (
    tester,
  ) async {
    await show(tester, const HomeScreen());
    expect(find.text('Navigation'), findsOneWidget);
    expect(find.text('นำทางภายในอาคาร'), findsNothing);
    expect(find.text('LOCKED'), findsNothing);
    expect(find.text('Scan QR'), findsNothing);
    expect(tester.takeException(), isNull);
    await screenshot(tester, 'flutter-home');
  });
  testWidgets('V1 Home remains usable with large text and opens navigation', (
    tester,
  ) async {
    final router = await show(
      tester,
      const HomeScreen(),
      scale: 1.5,
      size: const Size(320, 640),
    );
    await tester.ensureVisible(find.text('เริ่มนำทาง'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('เริ่มนำทาง'));
    await tester.pumpAndSettle();
    expect(find.text('NAVIGATION'), findsOneWidget);
    expect(router.canPop(), isTrue);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('Navigation'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
