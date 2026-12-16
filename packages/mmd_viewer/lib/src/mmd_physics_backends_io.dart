import 'dart:developer' as developer;

import 'package:dart_mmd_parser/dart_mmd_parser.dart';

import '../mmd_physics_backend.dart';
import 'mmd_physics_pbd.dart';
import 'mmd_physics_rapier.dart';

/// Native builds prefer the Rapier engine; the pure-Dart PBD solver is the
/// fallback for models with nothing to simulate and for environments where
/// the native shim refuses to load (bare test VMs, missing dylib).
MmdPhysicsBackend createMmdPhysicsBackend(PmxModel model) {
  MmdPhysicsBackend backend;
  try {
    backend = MmdRapierBackend.tryCreate(model) ?? MmdPhysicsPbdBackend(model);
  } catch (error, stack) {
    // A native shim that fails to resolve its symbols must not take the
    // viewer down; the PBD solver keeps physics alive at lower fidelity.
    developer.log(
      'rapier backend unavailable, falling back to pbd: $error',
      name: 'mmd_viewer.physics',
      error: error,
      stackTrace: stack,
    );
    backend = MmdPhysicsPbdBackend(model);
  }
  developer.log(
    'physics backend: ${backend.implementationName}',
    name: 'mmd_viewer.physics',
  );
  return backend;
}
