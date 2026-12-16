import 'package:dart_mmd_parser/dart_mmd_parser.dart';
import 'package:vector_math/vector_math.dart';

import 'mmd_physics_spec.dart';

export 'src/mmd_physics_backends_io.dart'
    if (dart.library.js_interop) 'src/mmd_physics_backends_web.dart'
    show createMmdPhysicsBackend;

/// A physics backend that drives MMD bones.
///
/// The shape of this interface is deliberately identical to the historical
/// pure-Dart [MmdPhysicsWorld], so the skinning pass does not care which
/// engine is under it: the animated bone matrices go in, physics-adjusted
/// matrices come out.
abstract interface class MmdPhysicsBackend {
  /// Whether this model has anything to simulate. False means [step] is a
  /// no-op and the caller may skip it entirely.
  bool get hasPhysics;

  /// Which implementation is actually running, for the debug HUD. Reports
  /// `jolt`, `rapier`, or `pbd` when the native engine could not load.
  String get implementationName;

  /// Re-seeds bodies from the current animated pose. Called on load, on
  /// seeking, and when physics is toggled on, so a skirt does not snap in
  /// from wherever it was left.
  void reset(List<Matrix4> boneWorlds);

  /// Advances the simulation by [deltaSeconds] and writes the result back
  /// into the bones of [boneWorlds].
  ///
  /// [boneWorlds] must already hold the fully animated FK pose, and is
  /// updated parent-before-child, so a chain of physics bones propagates
  /// within one call rather than lagging a frame.
  void step(double deltaSeconds, List<Matrix4> boneWorlds);

  /// Frees the native world. Idempotent.
  void dispose();
}

/// Rotational deviation of a simulated body from where its bone expects it.
///
/// A rigid body's bind rotation is not its bone's bind rotation: a skirt panel
/// body is usually rotated relative to the waist bone it hangs from. Copying
/// the body's simulated world rotation straight onto the bone therefore adds a
/// constant offset error to every frame of the pose. Instead, per frame:
///
/// * the bone's animated world rotation is `animated`,
/// * the constant body-relative-to-bone frame is `bindBone.inverse * bindBody`,
/// * so the pose the body *should* have if it followed the animation exactly is
///   `expected = animated * relative`,
/// * the measured deviation is `deviation = simulated * expected.inverse`, and
/// * the bone is turned by it: `result = deviation * animated`.
///
/// When the simulation faithfully follows the animation `simulated == expected`
/// and the deviation is the identity, which is the property that keeps a
/// settled skirt from being permanently twisted.
Quaternion boneDeviation({
  required Quaternion animatedBone,
  required Quaternion bindBone,
  required Quaternion bindBody,
  required Quaternion simulatedBody,
}) {
  final bindBoneInverse = bindBone.clone()..inverse();
  final relative = bindBoneInverse * bindBody;
  final expected = (animatedBone.clone() * relative)..inverse();
  final deviation = (simulatedBody.clone() * expected)..normalize();
  return deviation * animatedBone;
}

/// Converts an engine-space (metre) translation into the MMD-unit space the
/// skinning pass and [boneWorlds] use.
Vector3 metersToMmd(Vector3 metres) => Vector3(
  metres.x * kMmdUnitsPerMeter,
  metres.y * kMmdUnitsPerMeter,
  metres.z * kMmdUnitsPerMeter,
);

/// Extracts a bone's world rotation as a quaternion from a column-major
/// [Matrix4], tolerating the axis-flip some rigs carry by re-normalizing.
Quaternion matrixRotation(Matrix4 m) {
  final q = Quaternion.fromRotation(m.getRotation());
  final len = q.length;
  if (len > 1e-6) q.scale(1.0 / len);
  return q;
}

/// Replaces [target]'s rotation with [rotation], keeping its translation and
/// scale. Written against the raw matrix storage to avoid the allocation of a
/// full `Matrix4.compose` per physics bone per frame.
void setMatrixRotation(Matrix4 target, Quaternion rotation) {
  final s = target.storage;
  // Only the 3x3 rotation block is rewritten; column 3 (translation) and the
  // bottom row are left exactly as the animation pass put them.
  final qx = rotation.x, qy = rotation.y, qz = rotation.z, qw = rotation.w;
  final xx = qx * qx, yy = qy * qy, zz = qz * qz;
  final xy = qx * qy, xz = qx * qz, yz = qy * qz;
  final wx = qw * qx, wy = qw * qy, wz = qw * qz;
  s[0] = 1.0 - 2.0 * (yy + zz);
  s[1] = 2.0 * (xy + wz);
  s[2] = 2.0 * (xz - wy);
  s[4] = 2.0 * (xy - wz);
  s[5] = 1.0 - 2.0 * (xx + zz);
  s[6] = 2.0 * (yz + wx);
  s[8] = 2.0 * (xz + wy);
  s[9] = 2.0 * (yz - wx);
  s[10] = 1.0 - 2.0 * (xx + yy);
}

/// The PMX parameters both adapters need, parsed once by whoever builds the
/// backend, so a malformed model is rejected identically per platform.
MmdPhysicsSpec buildPhysicsSpec(PmxModel model) =>
    MmdPhysicsSpec.fromModel(model);
