import 'package:flutter_test/flutter_test.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_ar_world_arrow_stability.dart';

void main() {
  group('CampusArWorldArrowStability', () {
    test('requires consecutive tracking samples before using world arrow', () {
      final stability = CampusArWorldArrowStability();

      expect(
        stability.addSample(
          worldAnchorTracking: true,
          horizontalAccuracyMeters: 3.0,
        ),
        isFalse,
      );
      expect(
        stability.addSample(
          worldAnchorTracking: true,
          horizontalAccuracyMeters: 3.0,
        ),
        isFalse,
      );
      expect(
        stability.addSample(
          worldAnchorTracking: true,
          horizontalAccuracyMeters: 3.0,
        ),
        isTrue,
      );
    });

    test('one lost sample does not immediately fall back to 2D guidance', () {
      final stability = CampusArWorldArrowStability();

      for (var i = 0; i < 3; i += 1) {
        stability.addSample(
          worldAnchorTracking: true,
          horizontalAccuracyMeters: 3.0,
        );
      }

      expect(stability.useWorldArrow, isTrue);
      expect(
        stability.addSample(
          worldAnchorTracking: false,
          horizontalAccuracyMeters: 3.0,
        ),
        isTrue,
      );
    });

    test('two consecutive lost samples fall back to 2D guidance', () {
      final stability = CampusArWorldArrowStability();

      for (var i = 0; i < 3; i += 1) {
        stability.addSample(
          worldAnchorTracking: true,
          horizontalAccuracyMeters: 3.0,
        );
      }

      stability.addSample(
        worldAnchorTracking: false,
        horizontalAccuracyMeters: 3.0,
      );

      expect(
        stability.addSample(
          worldAnchorTracking: false,
          horizontalAccuracyMeters: 3.0,
        ),
        isFalse,
      );
    });

    test('error can force immediate fallback', () {
      final stability = CampusArWorldArrowStability();

      for (var i = 0; i < 3; i += 1) {
        stability.addSample(
          worldAnchorTracking: true,
          horizontalAccuracyMeters: 3.0,
        );
      }

      expect(stability.useWorldArrow, isTrue);
      expect(
        stability.addSample(
          worldAnchorTracking: false,
          horizontalAccuracyMeters: 3.0,
          forceFallback: true,
        ),
        isFalse,
      );
    });

    test('tracking streak restarts after a lost sample', () {
      final stability = CampusArWorldArrowStability();

      stability.addSample(
        worldAnchorTracking: true,
        horizontalAccuracyMeters: 3.0,
      );
      stability.addSample(
        worldAnchorTracking: true,
        horizontalAccuracyMeters: 3.0,
      );
      stability.addSample(
        worldAnchorTracking: false,
        horizontalAccuracyMeters: 3.0,
      );

      expect(
        stability.addSample(
          worldAnchorTracking: true,
          horizontalAccuracyMeters: 3.0,
        ),
        isFalse,
      );
      expect(
        stability.addSample(
          worldAnchorTracking: true,
          horizontalAccuracyMeters: 3.0,
        ),
        isFalse,
      );
      expect(
        stability.addSample(
          worldAnchorTracking: true,
          horizontalAccuracyMeters: 3.0,
        ),
        isTrue,
      );
    });
  });

  test('poor accuracy prevents entering world-arrow mode', () {
    final stability = CampusArWorldArrowStability();

    for (var i = 0; i < 5; i += 1) {
      stability.addSample(
        worldAnchorTracking: true,
        horizontalAccuracyMeters: 8.0,
      );
    }

    expect(stability.useWorldArrow, isFalse);
  });

  test(
    'accuracy hysteresis keeps world arrow through moderate degradation',
    () {
      final stability = CampusArWorldArrowStability();

      for (var i = 0; i < 3; i += 1) {
        stability.addSample(
          worldAnchorTracking: true,
          horizontalAccuracyMeters: 3.0,
        );
      }

      expect(stability.useWorldArrow, isTrue);

      expect(
        stability.addSample(
          worldAnchorTracking: true,
          horizontalAccuracyMeters: 8.0,
        ),
        isTrue,
      );
    },
  );

  test('very poor accuracy triggers fallback after lost-sample threshold', () {
    final stability = CampusArWorldArrowStability();

    for (var i = 0; i < 3; i += 1) {
      stability.addSample(
        worldAnchorTracking: true,
        horizontalAccuracyMeters: 3.0,
      );
    }

    stability.addSample(
      worldAnchorTracking: true,
      horizontalAccuracyMeters: 15.0,
    );

    expect(
      stability.addSample(
        worldAnchorTracking: true,
        horizontalAccuracyMeters: 15.0,
      ),
      isFalse,
    );
  });
}
