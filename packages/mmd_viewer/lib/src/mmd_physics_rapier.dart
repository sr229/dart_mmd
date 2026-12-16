import 'dart:math' as math;

import 'package:dart_mmd_parser/dart_mmd_parser.dart';
import 'package:flutter_scene_rapier/flutter_scene_rapier.dart';
import 'package:scene/physics.dart';
import 'package:vector_math/vector_math.dart';

import '../mmd_physics_backend.dart';
import '../mmd_physics_spec.dart';

/// Rapier engine backend for [MmdPhysicsBackend].
///
/// The engine runs in SI units (see [kMmdUnitsPerMeter]); the conversion
/// happens exactly here, at the seam between the engine's metres and the
/// MMD-unit [boneWorlds] the skinning pass consumes:
///
/// * kinematic bodies (PMX mode 0) are pushed to the pose their bone
///   currently holds, every step, via [RapierWorld.setBodyKinematicTargetPose];
/// * dynamic bodies (PMX modes 1 and 2) are simulated freely, and their
///   result is written back onto the bone: the rotation through
///   [boneDeviation] (which removes the constant body-to-bone bind offset),
///   and for mode 2 the translation as well;
/// * PMX joints become six-axis [GenericJointDesc]s with per-axis motion
///   (free / limited / locked), limits, and springs as motors pulling
///   toward zero.
///
/// The world must be constructed off the UI thread's frame budget like any
/// other backend: [tryCreate] returns null when the model has nothing to
/// simulate or the native shim refuses to load, and the caller falls back to
/// the pure-Dart PBD solver.
final class MmdRapierBackend implements MmdPhysicsBackend {
  MmdRapierBackend(PmxModel model)
    : this._(buildPhysicsSpec(model), model.bones);

  MmdRapierBackend._(this._spec, this._bones) {
    _build();
  }

  /// Builds the backend when [model] has dynamic bodies and the native shim
  /// loads; throws whatever the shim throws on failure so the factory can
  /// label the fallback honestly.
  static MmdRapierBackend? tryCreate(PmxModel model) {
    final spec = buildPhysicsSpec(model);
    if (!spec.hasPhysics) return null;
    return MmdRapierBackend._(spec, model.bones);
  }

  final MmdPhysicsSpec _spec;
  final List<PmxBone> _bones;

  late final RapierWorld _world;
  final List<_BodyRuntime> _bodies = [];

  /// PMX rigid-body index -> runtime, for resolving joint endpoints.
  final Map<int, _BodyRuntime> _byRigidBody = {};
  final List<int> _joints = [];

  /// Bind-pose bone positions in metres, memoized per bone.
  late final List<Vector3?> _bindBoneCache = List<Vector3?>.filled(
    _bones.length,
    null,
  );
  final Set<int> _resolving = {};

  double _accumulator = 0;
  bool _disposed = false;

  static const double _fixedDt = 1.0 / 60.0;
  static const int _maxStepsPerCall = 5;

  void _build() {
    _world = RapierWorld(gravity: Vector3(0, -9.81, 0));

    for (final body in _spec.bodies) {
      final target = SimplePoseTarget(
        translation: body.translation.clone(),
        rotation: body.rotation.clone(),
      );
      final handle = _world.createBody(
        target: target,
        type: body.kind == MmdBodyKind.kinematic
            ? BodyType.kinematic
            : BodyType.dynamic_,
        // A PMX mass of 0 means "derive from the collider volume", which is
        // what Rapier does when no additional mass is set.
        additionalMass: body.mass > 0 ? body.mass : null,
      );

      final runtime = _BodyRuntime(
        spec: body,
        handle: handle,
        target: target,
      );
      // The constant body-to-bone frame: boneWorld * offset == bodyWorld.
      // PMX bones carry no rotation, so the bind bone's world rotation is
      // the identity and the offset rotation is just the body's bind one.
      runtime.relPos
        ..setFrom(body.translation)
        ..sub(_bindBoneMetres(body.boneIndex));
      runtime.relRot.setFrom(body.rotation);
      _bodies.add(runtime);
      _byRigidBody[body.rigidBodyIndex] = runtime;

      final shape = switch (body.shape) {
        MmdColliderShape.sphere => SphereShape(
          radius: body.halfExtentOrRadius.x,
        ),
        MmdColliderShape.box => BoxShape(
          halfExtents: body.halfExtentOrRadius.clone(),
        ),
        MmdColliderShape.capsule => CapsuleShape(
          radius: body.halfExtentOrRadius.x,
          halfHeight: body.capsuleHalfHeight,
        ),
      };
      _world.createColliders(
        handle,
        shape,
        material: PhysicsMaterial(
          friction: body.friction,
          restitution: body.restitution,
        ),
        localPose: _capsuleAxisPose(body),
        collisionLayer: body.memberships,
        collisionMask: body.filter,
      );

      if (body.kind == MmdBodyKind.dynamicBody) {
        _world.setBodyLinearDamping(handle, body.linearDamping);
        _world.setBodyAngularDamping(handle, body.angularDamping);
      }
    }

    _buildJoints();
    _warmUp();
  }

  /// Scene capsules run along local +Y; PMX stores the axis byte instead, so
  /// rotate the collider frame when the model says otherwise.
  static Matrix4? _capsuleAxisPose(MmdBodySpec body) {
    if (body.shape != MmdColliderShape.capsule) return null;
    return switch (body.capsuleAxis) {
      MmdCapsuleAxis.x => Matrix4.rotationZ(-math.pi / 2),
      MmdCapsuleAxis.z => Matrix4.rotationX(math.pi / 2),
      MmdCapsuleAxis.y => null,
    };
  }

  /// Bind-pose world position of a bone, in metres, as the chain of its
  /// ancestor bone translations. Cycles in a malformed rig resolve to the
  /// bone's own local offset rather than recursing forever.
  Vector3 _bindBoneMetres(int index) {
    final cached = _bindBoneCache[index];
    if (cached != null) return cached;
    if (!_resolving.add(index)) return Vector3.zero();

    final bone = _bones[index];
    final local =
        Vector3(bone.position.x, bone.position.y, bone.position.z) *
        (1.0 / kMmdUnitsPerMeter);
    final parent = bone.parentBoneIndex;
    final world =
        (parent >= 0 && parent < _bones.length && parent != index)
        ? _bindBoneMetres(parent) + local
        : local;
    _resolving.remove(index);
    _bindBoneCache[index] = world;
    return world;
  }

  void _buildJoints() {
    for (final joint in _spec.joints) {
      // [MmdJointSpec.bodyA]/[bodyB] are raw PMX rigid-body indices, because
      // the spec drops unusable bodies; resolve them through the runtime map.
      final a = _byRigidBody[joint.bodyA];
      final b = _byRigidBody[joint.bodyB];
      if (a == null || b == null) continue;

      // Local anchors: the pivot expressed in each body's bind frame.
      final bindInvA = Matrix4.inverted(
        Matrix4.compose(a.spec.translation, a.spec.rotation, Vector3.all(1.0)),
      );
      final bindInvB = Matrix4.inverted(
        Matrix4.compose(b.spec.translation, b.spec.rotation, Vector3.all(1.0)),
      );

      // Local bases: the joint frame expressed in each body's bind frame.
      final basisA = (a.spec.rotation.clone()..inverse()) * joint.basis;
      final basisB = (b.spec.rotation.clone()..inverse()) * joint.basis;

      // PMX springs are authored as force constants; the motor damping makes
      // the response settle at [MmdJointSpec.dampingRatio] instead of
      // oscillating forever: c = 2 * ratio * sqrt(k * m).
      final massB = b.spec.mass > 0 ? b.spec.mass : 1.0;
      final linearMotor = joint.linearStiffness > 1e-6
          ? JointMotor(
              stiffness: joint.linearStiffness,
              damping: _motorDamping(
                joint.linearStiffness,
                massB,
                joint.dampingRatio,
              ),
              model: JointMotorModel.force,
            )
          : null;
      final angularMotor = joint.angularStiffness > 1e-6
          ? JointMotor(
              stiffness: joint.angularStiffness,
              damping: _motorDamping(
                joint.angularStiffness,
                massB,
                joint.dampingRatio,
              ),
              model: JointMotorModel.force,
            )
          : null;

      final axes = List<JointAxisConfig>.generate(6, (i) {
        final motor = i < 3 ? linearMotor : angularMotor;
        return switch (joint.axisModes[i]) {
          MmdAxisMotion.free => JointAxisConfig.free(motor: motor),
          MmdAxisMotion.limited => JointAxisConfig.limited(
            joint.axisMin[i],
            joint.axisMax[i],
            motor: motor,
          ),
          MmdAxisMotion.locked => const JointAxisConfig.locked(),
        };
      });

      _joints.add(
        _world.createJoint(
          GenericJointDesc(
            bodyA: a.handle,
            bodyB: b.handle,
            localAnchorA: bindInvA.transform3(joint.pivot),
            localAnchorB: bindInvB.transform3(joint.pivot),
            localBasisA: basisA,
            localBasisB: basisB,
            axes: axes,
          ),
        ),
      );
    }
  }

  static double _motorDamping(
    double stiffness,
    double mass,
    double ratio,
  ) => 2.0 * ratio * math.sqrt(stiffness * mass);

  /// Exercises every native entry point once against a synthetic pose, so a
  /// shim that links partially fails inside the factory's try/catch instead
  /// of mid-animation on the user's machine.
  void _warmUp() {
    final synthetic = List<Matrix4>.filled(
      math.max(_bones.length, 1),
      Matrix4.identity(),
    );
    reset(synthetic);
    step(_fixedDt * 2, synthetic);
    reset(synthetic);
  }

  @override
  bool get hasPhysics => _spec.hasPhysics;

  @override
  String get implementationName => 'rapier';

  @override
  void reset(List<Matrix4> boneWorlds) {
    if (_disposed) return;
    _accumulator = 0;
    final zero = Vector3.zero();
    for (final runtime in _bodies) {
      _teleportToBone(runtime, boneWorlds);
      if (runtime.spec.kind == MmdBodyKind.kinematic) {
        _driveKinematic(runtime, boneWorlds);
      } else {
        _world.setBodyLinearVelocity(runtime.handle, zero);
        _world.setBodyAngularVelocity(runtime.handle, zero);
        _world.wakeBody(runtime.handle);
      }
    }
  }

  /// Places a body exactly where its bone's current animated pose puts it,
  /// in metres, and syncs the pose target the write-back reads.
  void _teleportToBone(_BodyRuntime runtime, List<Matrix4> boneWorlds) {
    final boneIndex = runtime.spec.boneIndex;
    if (boneIndex < 0 || boneIndex >= boneWorlds.length) return;
    final bone = boneWorlds[boneIndex];
    final translation = bone.getColumn(3);
    final animated = matrixRotation(bone);

    final position =
        Vector3(translation.x, translation.y, translation.z) *
        (1.0 / kMmdUnitsPerMeter);
    position.add(animated.rotate(runtime.relPos));
    final rotation = (animated * runtime.relRot)..normalize();

    _world.setBodyPose(runtime.handle, position, rotation);
    runtime.target.setWorldPose(position, rotation);
  }

  void _driveKinematic(_BodyRuntime runtime, List<Matrix4> boneWorlds) {
    final boneIndex = runtime.spec.boneIndex;
    if (boneIndex < 0 || boneIndex >= boneWorlds.length) return;
    final bone = boneWorlds[boneIndex];
    final translation = bone.getColumn(3);
    final animated = matrixRotation(bone);

    final position =
        Vector3(translation.x, translation.y, translation.z) *
        (1.0 / kMmdUnitsPerMeter);
    position.add(animated.rotate(runtime.relPos));
    final rotation = (animated * runtime.relRot)..normalize();

    _world.setBodyKinematicTargetPose(runtime.handle, position, rotation);
  }

  @override
  void step(double deltaSeconds, List<Matrix4> boneWorlds) {
    if (_disposed || boneWorlds.isEmpty) return;

    // Kinematic colliders ride the animated skeleton; push this frame's
    // poses in before stepping so contacts resolve against them.
    for (final runtime in _bodies) {
      if (runtime.spec.kind == MmdBodyKind.kinematic) {
        _driveKinematic(runtime, boneWorlds);
      }
    }

    // Same clamp as the PBD solver: a huge delta (a paused window, a seek)
    // must not teleport simulated bodies through the model.
    _accumulator += deltaSeconds.clamp(1.0 / 240.0, 1.0 / 30.0);
    var steps = 0;
    while (_accumulator >= _fixedDt && steps < _maxStepsPerCall) {
      _world.step(_fixedDt);
      _accumulator -= _fixedDt;
      steps++;
    }
    if (steps == 0) return;

    // alpha 1.0 reads each dynamic body's post-step pose; the interpolated
    // value is only meaningful against a render clock this backend has none.
    _world.interpolatePoses(1.0);
    _writeBack(boneWorlds);
  }

  void _writeBack(List<Matrix4> boneWorlds) {
    for (final runtime in _bodies) {
      if (runtime.spec.kind != MmdBodyKind.dynamicBody) continue;
      final boneIndex = runtime.spec.boneIndex;
      if (boneIndex < 0 || boneIndex >= boneWorlds.length) continue;
      final bone = boneWorlds[boneIndex];

      final simulated = Quaternion.copy(runtime.target.worldRotation)
        ..normalize();
      // A PMX bone chain is pure translation, so a bone's bind world
      // rotation is the identity; the bind-body frame then *is* the
      // constant body-to-bone offset.
      final result = boneDeviation(
        animatedBone: matrixRotation(bone),
        bindBone: Quaternion.identity(),
        bindBody: runtime.spec.rotation,
        simulatedBody: simulated,
      );

      if (runtime.spec.bonePositionDriven) {
        // PMX mode 2: the body's position also drives the bone. Undo the
        // constant offset so the body, not the bone origin, lands where the
        // simulation put it.
        final offset = Vector3.copy(runtime.relPos)
          ..scale(kMmdUnitsPerMeter);
        final position = Vector3.copy(runtime.target.worldTranslation)
          ..scale(kMmdUnitsPerMeter)
          ..sub(result.rotate(offset));
        final storage = bone.storage;
        storage[12] = position.x;
        storage[13] = position.y;
        storage[14] = position.z;
      }
      setMatrixRotation(bone, result);
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final joint in _joints) {
      _world.destroyJoint(joint);
    }
    _joints.clear();
    for (final runtime in _bodies) {
      _world.destroyBody(runtime.handle);
    }
    _bodies.clear();
    _byRigidBody.clear();
    _world.dispose();
  }
}

/// One PMX rigid body's engine-side state.
final class _BodyRuntime {
  _BodyRuntime({
    required this.spec,
    required this.handle,
    required this.target,
  });

  final MmdBodySpec spec;
  final int handle;
  final SimplePoseTarget target;

  /// Constant body-to-bone frame in metres: boneWorld * offset == bodyWorld.
  final Vector3 relPos = Vector3.zero();
  final Quaternion relRot = Quaternion.identity();
}