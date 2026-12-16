import 'package:dart_mmd_parser/dart_mmd_parser.dart';

import '../mmd_physics_backend.dart';
import 'mmd_physics_pbd.dart';

/// Web builds use the pure-Dart PBD/Verlet solver.
MmdPhysicsBackend createMmdPhysicsBackend(PmxModel model) {
  return MmdPhysicsPbdBackend(model);
}
