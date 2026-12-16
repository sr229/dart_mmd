import 'package:dart_mmd_parser/dart_mmd_parser.dart';
import 'package:vector_math/vector_math.dart';

import '../mmd_physics.dart';
import '../mmd_physics_backend.dart';

/// Wraps the pure-Dart spring-chain solver in the engine backend interface.
///
/// This is no longer a platform target: Jolt covers native builds and Rapier
/// covers the web. It stays because a native library can fail to load on a
/// user's machine, and a viewer that renders a model with frozen hair is
/// better than one that throws. It is also what the previous section of this
/// repo's history was, so it remains the reference the engine backends are
/// compared against in the debug HUD.
final class MmdPhysicsPbdBackend implements MmdPhysicsBackend {
  MmdPhysicsPbdBackend(PmxModel model) : _world = MmdPhysicsWorld(model);

  final MmdPhysicsWorld _world;

  @override
  bool get hasPhysics => _world.hasPhysics;

  @override
  String get implementationName => 'pbd';

  @override
  void reset(List<Matrix4> boneWorlds) => _world.reset(boneWorlds);

  @override
  void step(double deltaSeconds, List<Matrix4> boneWorlds) =>
      _world.step(deltaSeconds, boneWorlds);

  @override
  void dispose() {}
}
