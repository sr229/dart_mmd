import 'dart:math' as math;

import 'package:dart_mmd_parser/dart_mmd_parser.dart';
import 'package:test/test.dart';

import 'support/vmd_builder.dart';

/// Reference Bézier easing, transcribed from pypmxvmd's
/// `VmdSampler._bezier` (bisection solve, 0–127 control scale).
double _refBezier(double t, int x1, int y1, int x2, int y2) {
  if (t <= 0) return 0;
  if (t >= 1) return 1;
  if (x1 == y1 && x2 == y2) return t;
  var low = 0.0;
  var high = 1.0;
  double curve(double u, int p1, int p2) {
    final s = 1 - u;
    return 3 * s * u * (s * p1 + u * p2) / 127 + u * u * u;
  }

  for (var i = 0; i < 32; i++) {
    final mid = (low + high) / 2;
    if (curve(mid, x1, x2) < t) {
      low = mid;
    } else {
      high = mid;
    }
  }
  return curve((low + high) / 2, y1, y2);
}

void main() {
  group('BezCurve evaluation', () {
    test('identity curve (x1==y1, x2==y2) is exactly linear', () {
      final curve = BezCurve(20, 20, 107, 107);
      for (final t in [0.0, 0.13, 0.5, 0.87, 1.0]) {
        expect(curve.evaluate(t), t);
      }
    });

    test('endpoints are exact for non-identity curves', () {
      final curve = BezCurve(10, 120, 40, 5);
      expect(curve.evaluate(0), 0);
      expect(curve.evaluate(1), 1);
    });

    test('matches the reference implementation across the range', () {
      final curves = [
        BezCurve(10, 120, 40, 5),
        BezCurve(100, 10, 20, 110),
        BezCurve(0, 127, 127, 0),
        BezCurve(64, 64, 64, 64),
      ];
      for (final curve in curves) {
        for (var i = 0; i <= 10; i++) {
          final t = i / 10;
          expect(
            curve.evaluate(t),
            closeTo(
              _refBezier(t, curve.x1, curve.y1, curve.x2, curve.y2),
              1e-9,
            ),
            reason: '$curve at t=$t',
          );
        }
      }
    });

    test('ease-in-out curve is symmetric about the midpoint', () {
      // (x1,y1)=(0,0)... use a symmetric S: (20,107) mirror is (107,20)
      // normalized: x2 = 127-20 = 107, y2 = 127-107 = 20.
      final curve = BezCurve(20, 107, 107, 20);
      expect(curve.evaluate(0.5), closeTo(0.5, 1e-9));
    });
  });

  group('slerp', () {
    test('endpoints return the inputs', () {
      final a = Vec4(0, 0, 0, 1);
      final b = Vec4(0.5, 0.5, 0.5, 0.5);
      expect(slerp(a, b, 0), a);
      expect(slerp(a, b, 1), b);
    });

    test('midpoint of identity and 180°-about-Z is 90°-about-Z', () {
      final mid = slerp(Vec4(0, 0, 0, 1), Vec4(0, 0, 1, 0), 0.5);
      final s = math.sqrt(0.5);
      // Vec4 stores float32, so sqrt(1/2) lands within float32
      // epsilon (~1.2e-8) of the double value — 1e-6 is the honest
      // tolerance here.
      expect(mid.x, closeTo(0, 1e-12));
      expect(mid.y, closeTo(0, 1e-12));
      expect(mid.z, closeTo(s, 1e-6));
      expect(mid.w, closeTo(s, 1e-6));
    });

    test('antipodal inputs take the shortest arc', () {
      // q and -q are the same rotation; slerp must not spin the long way.
      final q = Vec4(0.5, 0.5, 0.5, 0.5);
      final neg = Vec4(-0.5, -0.5, -0.5, -0.5);
      final mid = slerp(q, neg, 0.5);
      expect(mid, q);
    });
  });

  group('VmdSampler', () {
    late VmdModel model;
    late VmdSampler sampler;

    setUp(() {
      model = VmdModel.parse(buildSampleVmd());
      sampler = VmdSampler(model);
    });

    test('holds the first key before the track starts', () {
      final sample = sampler.sample(-5);
      final pose = sample.bonePoses['センター']!;
      expect(pose.$1, Vec3(0, 0, 0));
      expect(pose.$2, Vec4(0, 0, 0, 1));
    });

    test('holds the last key after the track ends', () {
      final sample = sampler.sample(10_000);
      final pose = sample.bonePoses['センター']!;
      expect(pose.$1.x, 1.0);
      expect(pose.$1.y, 0.5);
      expect(pose.$1.z, -0.25);
    });

    test('linear bone curves interpolate position exactly', () {
      // センター keys at 0 and 30 with linear curves on the right key
      // (physics-disabled marker key still uses (20,20,107,107)).
      final sample = sampler.sample(15);
      final pose = sample.bonePoses['センター']!;
      expect(pose.$1.x, closeTo(0.5, 1e-9));
      expect(pose.$1.y, closeTo(0.25, 1e-9));
      expect(pose.$1.z, closeTo(-0.125, 1e-9));
    });

    test('rotation slerps with the eased factor', () {
      final sample = sampler.sample(15);
      final pose = sample.bonePoses['センター']!;
      // Halfway between identity and 90°-about-Z (the key rotation
      // (0,0,√½,√½) is 90° about Z) is 45° about Z.
      final half = math.sqrt(0.5);
      final expectedZ = math.sin(math.pi / 8);
      final expectedW = math.cos(math.pi / 8);
      expect(pose.$2.x, closeTo(0, 1e-9));
      expect(pose.$2.y, closeTo(0, 1e-9));
      expect(pose.$2.z, closeTo(expectedZ, 1e-6));
      expect(pose.$2.w, closeTo(expectedW, 1e-6));
      expect(half, greaterThan(0));
    });

    test('morph weights lerp linearly and hold outside keys', () {
      expect(sampler.sample(0).morphWeights['まばたき'], 0.0);
      expect(sampler.sample(5).morphWeights['まばたき'], closeTo(0.5, 1e-12));
      expect(sampler.sample(10).morphWeights['まばたき'], 1.0);
      expect(sampler.sample(999).morphWeights['まばたき'], 1.0);
    });

    test('camera blends per channel', () {
      final atStart = sampler.sample(0).camera!;
      expect(atStart.distance, 10.0);
      expect(atStart.position, Vec3(0, 8, 0));
      final atEnd = sampler.sample(60).camera!;
      expect(atEnd.distance, 20.0);
      expect(atEnd.viewAngle, 45);
      expect(atEnd.perspective, isFalse);
    });

    test('IK state is the last toggle at or before the frame', () {
      final at0 = sampler.sample(0);
      expect(at0.ikEnabled['右足IK'], isTrue);
      expect(at0.ikEnabled['左足IK'], isFalse);
      expect(at0.modelDisplay, isTrue);
      final at30 = sampler.sample(30);
      expect(at30.ikEnabled['右足IK'], isFalse);
      // 左足IK not re-toggled: state persists.
      expect(at30.ikEnabled['左足IK'], isFalse);
      expect(at30.modelDisplay, isFalse);
    });

    test('light and shadow sample sensibly', () {
      final sample = sampler.sample(15);
      expect(sample.light!.color, Vec3(1, 0.5, 0.25));
      // Shadow: mode changes 1->2 at frame 30, so at 15 the mode
      // holds 1 with the left distance.
      expect(sample.shadow!.mode, VmdShadowMode.mode1);
      expect(sample.shadow!.distance, 0.5);
      expect(sampler.sample(30).shadow!.mode, VmdShadowMode.mode2);
    });

    test('unkeyed bones are absent from the pose map', () {
      final sample = sampler.sample(15);
      expect(sample.bonePoses.containsKey('存在しない'), isFalse);
      expect(sample.bonePoses['右腕']!.$1.x, closeTo(0.25, 1e-12));
    });
  });
}
