import 'dart:developer' as developer;

import 'package:dart_mmd_parser/dart_mmd_parser.dart';

import '../mmd_physics_backend.dart';
import 'mmd_physics_pbd.dart';

/// Native builds use the pure-Dart PBD/Verlet solver.
MmdPhysicsBackend createMmdPhysicsBackend(PmxModel model) {
  final backend = MmdPhysicsPbdBackend(model);
  developer.log(
    'physics backend: ${backend.implementationName}',
    name: 'mmd_viewer.physics',
  );
  return backend;
}
