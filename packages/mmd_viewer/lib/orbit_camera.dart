import 'dart:math' as math;

import 'package:thermion_flutter/thermion_flutter.dart' as thermion;
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vector_math/vector_math_64.dart' as vm64;

/// Pure-Dart orbit/pan/dolly camera controller targeting a Thermion [Camera].
class OrbitCameraController {
  OrbitCameraController({
    vm.Vector3? target,
    this.distance = 28.0,
    this.azimuth = 0.0,
    this.polar = 0.15,
    this.minDistance = 0.5,
    this.maxDistance = 250.0,
  }) : target = target?.clone() ?? vm.Vector3(0.0, 10.0, 0.0);

  vm.Vector3 target;
  double distance;
  double azimuth;
  double polar;
  final double minDistance;
  final double maxDistance;

  static const double _maxPolar = math.pi / 2 - 0.02;

  /// Computes the camera eye position in world space.
  ///
  /// At `azimuth == 0`, the camera sits on the `-Z` side looking toward `+Z`
  /// (the standard MMD/PMX front view).
  vm64.Vector3 get eyePosition {
    final cosP = math.cos(polar);
    final sinP = math.sin(polar);
    final sinA = math.sin(azimuth);
    final cosA = math.cos(azimuth);
    return vm64.Vector3(
      target.x + distance * sinA * cosP,
      target.y + distance * sinP,
      target.z - distance * cosA * cosP,
    );
  }

  void orbitBy(double deltaAzimuth, double deltaPolar) {
    azimuth = (azimuth + deltaAzimuth) % (math.pi * 2.0);
    polar = (polar + deltaPolar).clamp(-_maxPolar, _maxPolar);
  }

  void setAngles(double newAzimuth, double newPolar) {
    azimuth = newAzimuth;
    polar = newPolar.clamp(-_maxPolar, _maxPolar);
  }

  void dollyBy(double delta) {
    // Positive delta zooms in (reduces distance), matching CameraHud buttons.
    final factor = math.exp(-delta * 0.12);
    distance = (distance * factor).clamp(minDistance, maxDistance);
  }

  void panBy(double dx, double dy) {
    final eye = eyePosition;
    final forward = vm64.Vector3(
      target.x - eye.x,
      target.y - eye.y,
      target.z - eye.z,
    );
    if (forward.length2 < 1e-10) return;
    forward.normalize();
    final up = vm64.Vector3(0.0, 1.0, 0.0);
    final right = forward.cross(up);
    if (right.length2 < 1e-10) return;
    right.normalize();
    final camUp = right.cross(forward)..normalize();

    final scale = distance * 0.0018;
    target.x += (-right.x * dx + camUp.x * dy) * scale;
    target.y += (-right.y * dx + camUp.y * dy) * scale;
    target.z += (-right.z * dx + camUp.z * dy) * scale;
  }

  void frame(vm.Aabb3 bounds, {double margin = 1.4, double fovDegrees = 45.0}) {
    final center = bounds.center;
    final halfExtents = vm.Vector3.zero();
    bounds.copyCenterAndHalfExtents(vm.Vector3.zero(), halfExtents);
    final radius = math.max(halfExtents.length, 0.5);
    final halfFovRad = (fovDegrees * 0.5) * vm.degrees2Radians;
    final sinHalf = math.sin(halfFovRad).clamp(0.1, 0.99);
    target = center;
    distance = ((radius / sinHalf) * margin).clamp(minDistance, maxDistance);
    azimuth = 0.0;
    polar = 0.12;
  }

  Future<void> applyToCamera(
    thermion.Camera camera, {
    required double fovDegrees,
    required double aspect,
    double near = 0.05,
    double far = 500.0,
  }) async {
    final safeAspect = aspect.isFinite && aspect > 0.01 ? aspect : 1.0;
    await camera.setProjectionFromVerticalFieldOfView(
      fovDegrees.clamp(10.0, 120.0),
      near,
      far,
      safeAspect,
    );
    await camera.lookAt(
      eyePosition,
      focus: vm64.Vector3(target.x, target.y, target.z),
      up: vm64.Vector3(0.0, 1.0, 0.0),
    );
  }
}
