import 'dart:math' as math;

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart';

/// Pure-Dart orbit/pan/dolly camera controller targeting a [PerspectiveCamera].
class OrbitCameraController {
  OrbitCameraController({
    Vector3? target,
    this.distance = 28.0,
    this.azimuth = 0.0,
    this.polar = 0.15,
    this.minDistance = 0.5,
    this.maxDistance = 250.0,
  }) : target = target?.clone() ?? Vector3(0.0, 10.0, 0.0);

  Vector3 target;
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
  Vector3 get eyePosition {
    final cosP = math.cos(polar);
    final sinP = math.sin(polar);
    final sinA = math.sin(azimuth);
    final cosA = math.cos(azimuth);
    return Vector3(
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
    final forward = Vector3(
      target.x - eye.x,
      target.y - eye.y,
      target.z - eye.z,
    );
    if (forward.length2 < 1e-10) return;
    forward.normalize();
    final up = Vector3(0.0, 1.0, 0.0);
    final right = forward.cross(up);
    if (right.length2 < 1e-10) return;
    right.normalize();
    final camUp = right.cross(forward)..normalize();

    final scale = distance * 0.0018;
    target.x += (-right.x * dx + camUp.x * dy) * scale;
    target.y += (-right.y * dx + camUp.y * dy) * scale;
    target.z += (-right.z * dx + camUp.z * dy) * scale;
  }

  void frame(Aabb3 bounds, {double margin = 1.4, double fovDegrees = 45.0}) {
    final center = bounds.center;
    final halfExtents = Vector3.zero();
    bounds.copyCenterAndHalfExtents(Vector3.zero(), halfExtents);
    final radius = math.max(halfExtents.length, 0.5);
    final halfFovRad = (fovDegrees * 0.5) * degrees2Radians;
    final sinHalf = math.sin(halfFovRad).clamp(0.1, 0.99);
    target = center;
    distance = ((radius / sinHalf) * margin).clamp(minDistance, maxDistance);
    azimuth = 0.0;
    polar = 0.12;
  }

  /// Applies the orbit and vertical FOV to the renderer's camera without I/O.
  void applyToCamera(
    PerspectiveCamera camera, {
    required double fovDegrees,
    double near = 0.05,
    double far = 500.0,
  }) {
    camera.position.setFrom(eyePosition);
    camera.target.setFrom(target);
    camera.up.setValues(0.0, 1.0, 0.0);
    camera.fovRadiansY = fovDegrees.clamp(10.0, 120.0) * degrees2Radians;
    camera.fovNear = near;
    camera.fovFar = far;
  }
}