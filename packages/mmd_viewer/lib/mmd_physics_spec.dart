import 'dart:math' as math;

import 'package:dart_mmd_parser/dart_mmd_parser.dart';
import 'package:vector_math/vector_math.dart';

/// PMX models are authored at roughly 10 MMD units per metre, so a skirt
/// collider that is 0.3 in the file is 3 cm in the real world. Every engine
/// adapter must feed SI-sized numbers, because a solver tuned for metres
/// behaves badly at 10x scale: contact prediction distances, sleep thresholds
/// and joint frequencies are all absolute, so hair bodies either tunnel
/// through the body or never fall asleep. The scaling happens exactly once,
/// here, so the two backends cannot drift apart on it.
const double kMmdUnitsPerMeter = 10.0;

/// Converts an MMD-unit length to metres.
double mmdToMeters(double v) => v / kMmdUnitsPerMeter;

/// Builds the rotation a PMX Euler triple describes.
///
/// Composed Y, then X, then Z, which is the order the rest of the viewer
/// already uses for rigid-body frames. vector_math's own `Quaternion.euler`
/// takes `(yaw, pitch, roll)` rather than an x/y/z triple, so using it here
/// would silently mis-orient every collider by an axis swap.
Quaternion pmxEulerToQuaternion(double x, double y, double z) {
  final m = Matrix4.identity()
    ..rotateY(y)
    ..rotateX(x)
    ..rotateZ(z);
  return Quaternion.fromRotation(m.getRotation());
}

/// What a body does relative to its bone.
enum MmdBodyKind {
  /// Follows its bone exactly; the animated skeleton pushes everything else
  /// (PMX mode 0). These are the legs and torso a skirt collides against.
  kinematic,

  /// Simulated; its bone's rotation is written back from the result
  /// (PMX modes 1 and 2).
  dynamicBody,
}

/// Collider primitive, from the PMX shape byte.
enum MmdColliderShape { sphere, box, capsule }

/// PMX capsule axis byte: which local axis the cylinder runs along.
enum MmdCapsuleAxis { x, y, z }

/// One PMX rigid body, translated into engine-agnostic parameters.
final class MmdBodySpec {
  const MmdBodySpec({
    required this.rigidBodyIndex,
    required this.boneIndex,
    required this.kind,
    required this.shape,
    required this.translation,
    required this.rotation,
    required this.halfExtentOrRadius,
    required this.capsuleHalfHeight,
    required this.capsuleAxis,
    required this.mass,
    required this.friction,
    required this.restitution,
    required this.linearDamping,
    required this.angularDamping,
    required this.memberships,
    required this.filter,
    required this.bonePositionDriven,
  });

  /// Index into `PmxModel.rigidBodies`, for building joint references.
  final int rigidBodyIndex;
  final int boneIndex;
  final MmdBodyKind kind;
  final MmdColliderShape shape;

  /// Bind-pose centre, in metres, model space.
  final Vector3 translation;

  /// Bind-pose orientation.
  final Quaternion rotation;

  /// Sphere/capsule radius, or box half-extent, in metres.
  final Vector3 halfExtentOrRadius;

  /// Capsule cylinder half-height (excluding the end caps), in metres.
  final double capsuleHalfHeight;
  final MmdCapsuleAxis capsuleAxis;

  final double mass;
  final double friction;

  /// PMX 反発力. Bounciness, not a separating force; both engines want it in
  /// 0..1 and MMD authors it near 0.
  final double restitution;

  /// Exponential damping rates in 1/s, derived from PMX's per-frame
  /// attenuation. See [MmdBodySpec.dampingFromAttenuation].
  final double linearDamping;
  final double angularDamping;

  /// Rapier/Jolt interaction group bits: this body's own group, and the set of
  /// groups it may collide with. Both are 16-bit, matching PMX exactly.
  final int memberships;
  final int filter;

  /// PMX mode 2: physics also drives the bone's position, not just its
  /// rotation.
  final bool bonePositionDriven;

  /// Translates PMX's 減衰 (the fraction of motion a body keeps per frame at
  /// MMD's 30 Hz) into the continuous damping rate the engines expect. If
  /// velocity decays by `a` each 1/30 s, the rate is `-30 ln a`.
  ///
  /// Zero attenuation means "no damping stated", which in MMD still means a
  /// hair body settles, so a floor keeps jitter from accumulating; values
  /// outside 0..1 (some models store 0 for "unset") fall back to that floor.
  static double dampingFromAttenuation(double attenuation) {
    if (attenuation <= 0.0 || attenuation >= 1.0) return _minDamping;
    final rate = -30.0 * math.log(attenuation);
    return rate.clamp(_minDamping, 40.0);
  }

  static const double _minDamping = 0.4;
}

/// What one degree of freedom of a joint permits.
enum MmdAxisMotion { free, limited, locked }

/// One PMX joint, as six per-axis constraints plus a spring target.
final class MmdJointSpec {
  const MmdJointSpec({
    required this.bodyA,
    required this.bodyB,
    required this.pivot,
    required this.basis,
    required this.axisModes,
    required this.axisMin,
    required this.axisMax,
    required this.linearFrequency,
    required this.angularFrequency,
    required this.linearStiffness,
    required this.angularStiffness,
    required this.dampingRatio,
  });

  /// `MmdBodySpec.rigidBodyIndex` values.
  final int bodyA;
  final int bodyB;

  /// Joint pivot, in metres, model space.
  final Vector3 pivot;

  /// Joint frame orientation; the axes [axisMin]/[axisMax] are expressed in it.
  final Quaternion basis;

  /// Six entries: translation X, Y, Z then rotation X, Y, Z.
  final List<MmdAxisMotion> axisModes;

  /// Limit bounds for the [MmdAxisMotion.limited] axes, metres then radians.
  final List<double> axisMin;
  final List<double> axisMax;

  /// Spring pull toward zero, as a natural frequency in Hz, for the three
  /// translation axes and the three rotation axes. PMX stores a spring
  /// constant in kg, which is mass-dependent, so this converts through the
  /// driven body's mass: `f = sqrt(k / m) / 2 pi`.
  final double linearFrequency;
  final double angularFrequency;

  /// The PMX spring constants as authored, before the mass-dependent
  /// conversion above. Rapier's `JointMotor` takes a stiffness directly, so it
  /// uses these; Jolt's joint settings take a frequency, so it uses the pair
  /// above. Keeping both avoids a lossy round-trip through either engine.
  final double linearStiffness;
  final double angularStiffness;

  /// 1 is critically damped, so the spring settles without overshoot.
  final double dampingRatio;
}

/// Everything a physics backend needs from a PMX model, computed once at load.
///
/// Pure data with no engine or GPU types in it, which is what makes the
/// PMX-to-engine mapping testable: the failure mode of a wrong value here is a
/// skirt that passes through a leg, or hair that flies off, and neither shows
/// up in a stack trace.
final class MmdPhysicsSpec {
  MmdPhysicsSpec({required this.bodies, required this.joints});

  /// Parses [model] into body and joint parameters.
  ///
  /// Bodies with no bone, a degenerate size, or a bone index the model does
  /// not have are dropped rather than clamped, because a zero-radius collider
  /// still generates contacts and an out-of-range bone index would corrupt the
  /// write-back.
  factory MmdPhysicsSpec.fromModel(PmxModel model) {
    final bones = model.bones;
    final bodies = <MmdBodySpec>[];
    // PMX rigid-body index -> position in [bodies], for joint endpoints.
    final kept = <int, int>{};

    for (var i = 0; i < model.rigidBodies.length; i++) {
      final rb = model.rigidBodies[i];
      final bi = rb.boneIndex;
      if (bi < 0 || bi >= bones.length) continue;

      final shape = switch (rb.shape) {
        0 => MmdColliderShape.sphere,
        1 => MmdColliderShape.box,
        2 => MmdColliderShape.capsule,
        _ => null,
      };
      if (shape == null) continue;

      final radius = mmdToMeters(rb.size.x.abs());
      Vector3 extent;
      double halfHeight;
      MmdCapsuleAxis axis;
      if (shape == MmdColliderShape.box) {
        // PMX stores box size as full width/height/depth.
        extent = Vector3(
          mmdToMeters(rb.size.x.abs() * 0.5),
          mmdToMeters(rb.size.y.abs() * 0.5),
          mmdToMeters(rb.size.z.abs() * 0.5),
        );
        halfHeight = 0.0;
        axis = MmdCapsuleAxis.y;
      } else if (shape == MmdColliderShape.capsule) {
        extent = Vector3.all(radius);
        halfHeight = mmdToMeters(rb.size.y.abs() * 0.5);
        // PMX stores the capsule's axis in the size vector's third slot.
        axis = switch (rb.size.z.round()) {
          0 => MmdCapsuleAxis.x,
          2 => MmdCapsuleAxis.z,
          _ => MmdCapsuleAxis.y,
        };
      } else {
        extent = Vector3.all(radius);
        halfHeight = 0.0;
        axis = MmdCapsuleAxis.y;
      }

      final smallest = shape == MmdColliderShape.box
          ? math.min(extent.x, math.min(extent.y, extent.z))
          : radius;
      if (smallest <= 1e-4) continue;

      final g = rb.group.clamp(0, 15);
      bodies.add(
        MmdBodySpec(
          rigidBodyIndex: i,
          boneIndex: bi,
          kind: rb.physicsMode == 0
              ? MmdBodyKind.kinematic
              : MmdBodyKind.dynamicBody,
          shape: shape,
          translation: Vector3(
            mmdToMeters(rb.position.x),
            mmdToMeters(rb.position.y),
            mmdToMeters(rb.position.z),
          ),
          rotation: pmxEulerToQuaternion(
            rb.rotation.x,
            rb.rotation.y,
            rb.rotation.z,
          ),
          halfExtentOrRadius: extent,
          capsuleHalfHeight: halfHeight,
          capsuleAxis: axis,
          // A 0 mass means "derive from volume", which both engines do
          // themselves when handed 0.
          mass: rb.mass > 0 ? rb.mass : (extent.x * extent.y * extent.z).abs(),
          friction: rb.friction,
          restitution: rb.repulsion.clamp(0.0, 1.0),
          linearDamping: MmdBodySpec.dampingFromAttenuation(rb.moveAttenuation),
          angularDamping: MmdBodySpec.dampingFromAttenuation(
            rb.rotationAttenuation,
          ),
          memberships: 1 << g,
          // PMX stores the groups to IGNORE; the engines want the ones to
          // allow, so it is inverted into 16 bits.
          filter: (~rb.nonCollisionMask) & 0xFFFF,
          bonePositionDriven: rb.physicsMode == 2,
        ),
      );
      kept[i] = bodies.length - 1;
    }

    final joints = <MmdJointSpec>[];
    for (final j in model.joints) {
      final a = kept[j.rigidBodyIndexA];
      final b = kept[j.rigidBodyIndexB];
      if (a == null || b == null) continue;

      final modes = List<MmdAxisMotion>.filled(6, MmdAxisMotion.free);
      final lo = List<double>.filled(6, 0.0);
      final hi = List<double>.filled(6, 0.0);

      // A pair that is exactly (0, 0) is "unconstrained" in the models this
      // viewer loads; a degenerate pair that spans nothing still has to lock
      // the axis, or the body drifts through the joint.
      //
      // [isLength] marks the difference between a translational axis, whose
      // bounds are MMD units and must reach metres, and an angular one, whose
      // bounds are already radians. Running both through the metre factor
      // shrinks every hinge tenfold, which looks like a skirt that has simply
      // stopped swinging rather than like a unit error.
      void setAxis(
        int idx,
        Vec3 lower,
        Vec3 upper,
        int comp, {
        required bool isLength,
      }) {
        final l = isLength
            ? mmdToMeters(lower.values[comp])
            : lower.values[comp];
        final u = isLength
            ? mmdToMeters(upper.values[comp])
            : upper.values[comp];
        if (l == 0.0 && u == 0.0) {
          modes[idx] = MmdAxisMotion.free;
        } else if (l >= u) {
          modes[idx] = MmdAxisMotion.locked;
          lo[idx] = l;
          hi[idx] = l;
        } else {
          modes[idx] = MmdAxisMotion.limited;
          lo[idx] = l;
          hi[idx] = u;
        }
      }

      setAxis(0, j.positionLowerLimit, j.positionUpperLimit, 0, isLength: true);
      setAxis(1, j.positionLowerLimit, j.positionUpperLimit, 1, isLength: true);
      setAxis(2, j.positionLowerLimit, j.positionUpperLimit, 2, isLength: true);
      setAxis(
        3,
        j.rotationLowerLimit,
        j.rotationUpperLimit,
        0,
        isLength: false,
      );
      setAxis(
        4,
        j.rotationLowerLimit,
        j.rotationUpperLimit,
        1,
        isLength: false,
      );
      setAxis(
        5,
        j.rotationLowerLimit,
        j.rotationUpperLimit,
        2,
        isLength: false,
      );

      final massForSpring = _springMass(bodies, a, b);
      joints.add(
        MmdJointSpec(
          bodyA: j.rigidBodyIndexA,
          bodyB: j.rigidBodyIndexB,
          pivot: Vector3(
            mmdToMeters(j.position.x),
            mmdToMeters(j.position.y),
            mmdToMeters(j.position.z),
          ),
          basis: pmxEulerToQuaternion(j.rotation.x, j.rotation.y, j.rotation.z),
          axisModes: modes,
          axisMin: lo,
          axisMax: hi,
          linearFrequency: _hzFromSpring(j.positionSpring, massForSpring),
          angularFrequency: _hzFromSpring(j.rotationSpring, massForSpring),
          linearStiffness: _meanAbs(j.positionSpring),
          angularStiffness: _meanAbs(j.rotationSpring),
          dampingRatio: 0.5,
        ),
      );
    }

    return MmdPhysicsSpec(bodies: bodies, joints: joints);
  }

  /// True when there is anything to simulate. Kinematic colliders alone are
  /// useless, so a model needs at least one dynamic body.
  bool get hasPhysics => bodies.any((b) => b.kind == MmdBodyKind.dynamicBody);

  List<MmdBodySpec> bodies;
  List<MmdJointSpec> joints;

  static double _springMass(List<MmdBodySpec> bodies, int a, int b) {
    final ma = bodies[a].mass;
    final mb = bodies[b].mass;
    if (ma > 0 && mb > 0) return (ma + mb) * 0.5;
    if (ma > 0) return ma;
    if (mb > 0) return mb;
    return 1.0;
  }

  /// PMX states a spring as one Vec3 whose components are the three axes of a
  /// group; models author them equal, so the mean is the safe summary.
  static double _meanAbs(Vec3 v) => (v.x.abs() + v.y.abs() + v.z.abs()) / 3.0;

  /// Natural frequency of a mass-spring system, `sqrt(k / m) / 2 pi`, clamped
  /// to what a 30-60 Hz solver can integrate without exploding. A frequency
  /// above the step rate is unresolvable, so the clamp is also the "this
  /// spring is effectively rigid" signal.
  static double _hzFromSpring(Vec3 spring, double mass) {
    final k = _meanAbs(spring);
    if (k <= 1e-6 || mass <= 1e-6) return 0.0;
    final hz = math.sqrt(k / mass) / (2.0 * math.pi);
    return hz.clamp(0.0, 12.0);
  }
}
