import 'package:dart_mmd_parser/dart_mmd_parser.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mmd_viewer/mmd_physics_spec.dart';
import 'package:vector_math/vector_math.dart';

PmxHeader _header() => const PmxHeader(
  version: 2.1,
  globals: PmxGlobals(
    textEncoding: PmxTextEncoding.utf8,
    additionalUvCount: 0,
    vertexIndexSize: 4,
    textureIndexSize: 4,
    materialIndexSize: 4,
    boneIndexSize: 4,
    morphIndexSize: 4,
    rigidBodyIndexSize: 4,
  ),
);

PmxBone _bone(Vec3 position) => PmxBone(
  name: 'bone',
  englishName: '',
  position: position,
  parentBoneIndex: -1,
  layer: 0,
  flags: 0,
);

PmxModel _model({
  required List<PmxBone> bones,
  List<PmxRigidBody> rigidBodies = const [],
  List<PmxJoint> joints = const [],
}) => PmxModel(
  header: _header(),
  name: 'test',
  englishName: '',
  comment: '',
  englishComment: '',
  vertices: const [],
  faces: const [],
  textures: const [],
  materials: const [],
  bones: bones,
  morphs: const [],
  displayFrames: const [],
  rigidBodies: rigidBodies,
  joints: joints,
);

PmxRigidBody _body({
  int boneIndex = 0,
  int group = 0,
  int nonCollisionMask = 0,
  int shape = 0,
  Vec3? size,
  Vec3? position,
  Vec3? rotation,
  double mass = 1.0,
  double friction = 0.5,
  double repulsion = 0.2,
  double moveAttenuation = 0.95,
  double rotationAttenuation = 0.95,
  int physicsMode = 1,
}) => PmxRigidBody(
  name: 'rb',
  englishName: '',
  boneIndex: boneIndex,
  group: group,
  nonCollisionMask: nonCollisionMask,
  shape: shape,
  size: size ?? Vec3(1, 1, 1),
  position: position ?? Vec3(0, 0, 0),
  rotation: rotation ?? Vec3(0, 0, 0),
  mass: mass,
  moveAttenuation: moveAttenuation,
  rotationAttenuation: rotationAttenuation,
  repulsion: repulsion,
  friction: friction,
  physicsMode: physicsMode,
);

PmxJoint _joint({
  int a = 0,
  int b = 1,
  Vec3? posLower,
  Vec3? posUpper,
  Vec3? rotLower,
  Vec3? rotUpper,
  Vec3? rotSpring,
}) => PmxJoint(
  name: 'j',
  englishName: '',
  type: 0,
  rigidBodyIndexA: a,
  rigidBodyIndexB: b,
  position: Vec3(0, 0, 0),
  rotation: Vec3(0, 0, 0),
  positionLowerLimit: posLower ?? Vec3(0, 0, 0),
  positionUpperLimit: posUpper ?? Vec3(0, 0, 0),
  rotationLowerLimit: rotLower ?? Vec3(0, 0, 0),
  rotationUpperLimit: rotUpper ?? Vec3(0, 0, 0),
  positionSpring: Vec3(0, 0, 0),
  rotationSpring: rotSpring ?? Vec3(0, 0, 0),
);

void main() {
  group('scale', () {
    test('converts MMD units to metres exactly once', () {
      final spec = MmdPhysicsSpec.fromModel(
        _model(
          bones: [_bone(Vec3(0, 0, 0))],
          rigidBodies: [
            _body(position: Vec3(0, 10, -5), size: Vec3(2, 4, 6), shape: 1),
          ],
        ),
      );

      final b = spec.bodies.single;
      expect(b.translation.x, closeTo(0.0, 1e-6));
      expect(b.translation.y, closeTo(1.0, 1e-6));
      expect(b.translation.z, closeTo(-0.5, 1e-6));
      // PMX box size is full extent; engines want half-extents in metres.
      expect(b.halfExtentOrRadius.x, closeTo(0.1, 1e-6));
      expect(b.halfExtentOrRadius.y, closeTo(0.2, 1e-6));
      expect(b.halfExtentOrRadius.z, closeTo(0.3, 1e-6));
    });

    test('a sphere radius is scaled but mass is not', () {
      final spec = MmdPhysicsSpec.fromModel(
        _model(
          bones: [_bone(Vec3(0, 0, 0))],
          rigidBodies: [_body(size: Vec3(3, 0, 0), mass: 2.5)],
        ),
      );

      expect(spec.bodies.single.halfExtentOrRadius.x, closeTo(0.3, 1e-6));
      expect(spec.bodies.single.mass, 2.5);
    });
  });

  group('collision filtering', () {
    test('memberships is the body group bit and filter inverts the mask', () {
      final spec = MmdPhysicsSpec.fromModel(
        _model(
          bones: [_bone(Vec3(0, 0, 0))],
          rigidBodies: [_body(group: 3, nonCollisionMask: 0x0006)],
        ),
      );

      final b = spec.bodies.single;
      expect(b.memberships, 1 << 3);
      // PMX stores groups to IGNORE; the engines want groups to ALLOW.
      expect(b.filter, 0xFFF9);
    });

    test('an all-ones non-collision mask allows nothing', () {
      final spec = MmdPhysicsSpec.fromModel(
        _model(
          bones: [_bone(Vec3(0, 0, 0))],
          rigidBodies: [_body(nonCollisionMask: 0xFFFF)],
        ),
      );

      expect(spec.bodies.single.filter, 0);
    });
  });

  group('body kind', () {
    test(
      'mode 0 is a kinematic collider, mode 1 dynamic, mode 2 positioned',
      () {
        final spec = MmdPhysicsSpec.fromModel(
          _model(
            bones: [_bone(Vec3(0, 0, 0))],
            rigidBodies: [
              _body(physicsMode: 0),
              _body(physicsMode: 1),
              _body(physicsMode: 2),
            ],
          ),
        );

        expect(spec.bodies[0].kind, MmdBodyKind.kinematic);
        expect(spec.bodies[1].kind, MmdBodyKind.dynamicBody);
        expect(spec.bodies[2].kind, MmdBodyKind.dynamicBody);
        expect(spec.bodies[0].bonePositionDriven, isFalse);
        expect(spec.bodies[1].bonePositionDriven, isFalse);
        expect(spec.bodies[2].bonePositionDriven, isTrue);
      },
    );

    test('colliders alone are not physics', () {
      final spec = MmdPhysicsSpec.fromModel(
        _model(
          bones: [_bone(Vec3(0, 0, 0))],
          rigidBodies: [_body(physicsMode: 0)],
        ),
      );

      expect(spec.hasPhysics, isFalse);
    });
  });

  group('damping', () {
    test('maps per-frame attenuation to a continuous rate', () {
      // velocity decays by `a` every 1/30 s => rate -30 ln a, which is positive
      expect(
        MmdBodySpec.dampingFromAttenuation(0.5),
        closeTo(30.0 * 0.6931471805599453, 1e-6),
      );
    });

    test('unset (0) and non-decaying (1) attenuation both get a floor', () {
      // Zero must not mean "no damping": hair would jitter forever.
      final zero = MmdBodySpec.dampingFromAttenuation(0.0);
      final one = MmdBodySpec.dampingFromAttenuation(1.0);
      expect(zero, greaterThan(0.0));
      expect(one, zero);
    });
  });

  group('rejecting unusable bodies', () {
    test('drops a degenerate radius instead of making a zero collider', () {
      final spec = MmdPhysicsSpec.fromModel(
        _model(
          bones: [_bone(Vec3(0, 0, 0))],
          rigidBodies: [
            _body(size: Vec3(0, 0, 0)),
            _body(size: Vec3(1, 1, 1)),
          ],
        ),
      );

      expect(spec.bodies.length, 1);
    });

    test('drops an out-of-range bone rather than clamping it', () {
      final spec = MmdPhysicsSpec.fromModel(
        _model(
          bones: [_bone(Vec3(0, 0, 0))],
          rigidBodies: [_body(boneIndex: 99), _body(boneIndex: -1)],
        ),
      );

      expect(spec.bodies, isEmpty);
    });

    test('a surviving body keeps its PMX index after a drop', () {
      final spec = MmdPhysicsSpec.fromModel(
        _model(
          bones: [_bone(Vec3(0, 0, 0))],
          rigidBodies: [
            _body(size: Vec3(0, 0, 0)),
            _body(size: Vec3(1, 1, 1)),
          ],
        ),
      );

      // Adapters resolve a joint's endpoints by PMX rigid-body index, not by
      // position in [bodies], so the survivor must still report index 1.
      expect(spec.bodies.single.rigidBodyIndex, 1);
    });

    test('drops a joint whose endpoint was dropped', () {
      final spec = MmdPhysicsSpec.fromModel(
        _model(
          bones: [_bone(Vec3(0, 0, 0))],
          rigidBodies: [
            _body(size: Vec3(0, 0, 0)),
            _body(size: Vec3(1, 1, 1)),
          ],
          joints: [_joint(a: 0, b: 1)],
        ),
      );

      // Body 0 was degenerate, so the joint referencing it must not exist.
      expect(spec.joints, isEmpty);
    });
  });

  group('joint axes', () {
    test('a zero limit pair is free, a spanning pair is limited', () {
      final spec = MmdPhysicsSpec.fromModel(
        _model(
          bones: [_bone(Vec3(0, 0, 0)), _bone(Vec3(0, 1, 0))],
          rigidBodies: [_body(), _body(boneIndex: 1)],
          joints: [
            _joint(rotLower: Vec3(0, 0, -0.5), rotUpper: Vec3(0, 0, 0.5)),
          ],
        ),
      );

      final j = spec.joints.single;
      expect(j.axisModes[0], MmdAxisMotion.free);
      expect(j.axisModes[5], MmdAxisMotion.limited);
      expect(j.axisMin[5], closeTo(-0.5, 1e-6));
      expect(j.axisMax[5], closeTo(0.5, 1e-6));
    });

    test('rotation limits stay radians while translation scales to metres', () {
      final spec = MmdPhysicsSpec.fromModel(
        _model(
          bones: [_bone(Vec3(0, 0, 0)), _bone(Vec3(0, 1, 0))],
          rigidBodies: [_body(), _body(boneIndex: 1)],
          joints: [
            _joint(
              posLower: Vec3(-10, 0, 0),
              posUpper: Vec3(10, 0, 0),
              rotLower: Vec3(0, 0, -0.25),
              rotUpper: Vec3(0, 0, 0.25),
            ),
          ],
        ),
      );

      final j = spec.joints.single;
      expect(j.axisModes[0], MmdAxisMotion.limited);
      expect(j.axisMin[0], closeTo(-1.0, 1e-6));
      expect(j.axisMax[0], closeTo(1.0, 1e-6));
      expect(j.axisMin[5], closeTo(-0.25, 1e-6));
    });

    test('an inverted limit pair locks the axis', () {
      final spec = MmdPhysicsSpec.fromModel(
        _model(
          bones: [_bone(Vec3(0, 0, 0)), _bone(Vec3(0, 1, 0))],
          rigidBodies: [_body(), _body(boneIndex: 1)],
          joints: [
            _joint(rotLower: Vec3(0, 0, 0.5), rotUpper: Vec3(0, 0, 0.2)),
          ],
        ),
      );

      expect(spec.joints.single.axisModes[5], MmdAxisMotion.locked);
    });

    test(
      'a spring converts to a bounded frequency and keeps raw stiffness',
      () {
        final spec = MmdPhysicsSpec.fromModel(
          _model(
            bones: [_bone(Vec3(0, 0, 0)), _bone(Vec3(0, 1, 0))],
            rigidBodies: [_body(mass: 1), _body(boneIndex: 1, mass: 1)],
            joints: [_joint(rotSpring: Vec3(100, 100, 100))],
          ),
        );

        final j = spec.joints.single;
        expect(j.angularStiffness, closeTo(100.0, 1e-6));
        expect(
          j.angularFrequency,
          closeTo((10.0 / (2.0 * 3.141592653589793)).clamp(0.0, 12.0), 1e-6),
        );
      },
    );
  });

  group('capsule axis', () {
    test('radius comes from size X and half-height from size Y', () {
      final spec = MmdPhysicsSpec.fromModel(
        _model(
          bones: [_bone(Vec3(0, 0, 0))],
          rigidBodies: [_body(shape: 2, size: Vec3(1, 4, 1))],
        ),
      );

      final b = spec.bodies.single;
      expect(b.halfExtentOrRadius.x, closeTo(0.1, 1e-6));
      expect(b.capsuleHalfHeight, closeTo(0.2, 1e-6));
    });

    test('reads the axis from the size vector third slot', () {
      MmdCapsuleAxis axisOf(double z) => MmdPhysicsSpec.fromModel(
        _model(
          bones: [_bone(Vec3(0, 0, 0))],
          rigidBodies: [_body(shape: 2, size: Vec3(1, 4, z))],
        ),
      ).bodies.single.capsuleAxis;

      expect(axisOf(0), MmdCapsuleAxis.x);
      expect(axisOf(1), MmdCapsuleAxis.y);
      expect(axisOf(2), MmdCapsuleAxis.z);
      // An out-of-range axis byte falls back to Y rather than corrupting it.
      expect(axisOf(7), MmdCapsuleAxis.y);
    });
  });

  group('pmxEulerToQuaternion', () {
    test('zero rotation is the identity', () {
      final q = pmxEulerToQuaternion(0, 0, 0);
      expect(q.x, closeTo(0, 1e-9));
      expect(q.y, closeTo(0, 1e-9));
      expect(q.z, closeTo(0, 1e-9));
      expect(q.w, closeTo(1, 1e-9));
    });

    test('applies the axis triple itself, not yaw-pitch-roll', () {
      // A pure X turn must produce a rotation about X. vector_math's
      // Quaternion.euler(yaw, pitch, roll) would route the first argument to
      // Z, which is the bug this helper exists to avoid.
      final q = pmxEulerToQuaternion(0.5, 0, 0);
      final expected = Quaternion.axisAngle(Vector3(1, 0, 0), 0.5);
      expect(q.x.abs(), closeTo(expected.x.abs(), 1e-9));
      expect(q.y.abs(), closeTo(expected.y.abs(), 1e-9));
      expect(q.z.abs(), closeTo(expected.z.abs(), 1e-9));
      expect(q.w, closeTo(expected.w, 1e-9));
    });
  });
}
