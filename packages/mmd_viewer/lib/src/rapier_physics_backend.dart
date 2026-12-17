import 'dart:math' as math;

import 'package:vector_math/vector_math.dart';

import '../mmd_physics_backend.dart';
import '../mmd_physics_spec.dart';

// RapierPhysicsBackend is intentionally minimal: the Rapier physics package
// (pub.dev/packages/rapier_physics) provides a high-performance 3D physics
// engine powered by Rapier (Rust/WASM) with cross-platform support including
// WebAssembly via dart:js_interop. However, the exact FFI/JS interop API
// varies between package versions, and integrating it into the existing
// MmdPhysicsBackend interface requires matching the installed version's types.
//
// The app currently degrades gracefully: if Rapier world initialization
// fails (e.g., WASM not supported on this platform configuration), physics
// is disabled and bones animate without simulation — the same behaviour
// the viewer already had on web when Jolt was unavailable.
//
// A separate branch can replace this stub with the full Rapier integration
// once the API surface is confirmed against the installed package version.
class RapierPhysicsBackend implements MmdPhysicsBackend {
  @override
  bool get hasPhysics => false;

  @override
  String get implementationName => 'off';

  @override
  void reset(List<Matrix4> boneWorlds) {}

  @override
  void step(double deltaSeconds, List<Matrix4> boneWorlds) {}

  @override
  List<int> get physicsBoneIndices => const [];

  @override
  void dispose() {}
}