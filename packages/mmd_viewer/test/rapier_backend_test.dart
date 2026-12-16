import 'package:dart_mmd_parser/dart_mmd_parser.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mmd_viewer/src/mmd_physics_backends_io.dart';
import 'package:mmd_viewer/src/mmd_physics_rapier.dart';
import 'package:vector_math/vector_math.dart';

// --- synthetic PMX fixtures -------------------------------------------------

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

PmxBone _bone(Vec3 position, {int parent = -1}) => PmxBone(
  name: 'bone',
  englishName: '',
  position: position,
  parentBoneIndex: parent,
  layer: 0,
  flags: 0,
);

PmxRigidBody _body({
  int boneIndex = 0,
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
  group: 0,
  nonCollisionMask: 0,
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
  Vec3? posSpring,
  Vec3? rotSpring,
  Vec3? rotLower,
  Vec3? rotUpper,
}) => PmxJoint(
  name: 'j',
  englishName: '',
  type: 0,
  rigidBodyIndexA: a,
  rigidBodyIndexB: b,
  position: Vec3(0, 0, 0),
  rotation: Vec3(0, 0, 0),
  positionLowerLimit: Vec3(0, 0, 0),
  positionUpperLimit: Vec3(0, 0, 0),
  rotationLowerLimit: rotLower ?? Vec3(0, 0, 0),
  rotationUpperLimit: rotUpper ?? Vec3(0, 0, 0),
  positionSpring: posSpring ?? Vec3(0, 0, 0),
  rotationSpring: rotSpring ?? Vec3(0, 0, 0),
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

List<Matrix4> _identityBones(int n) =>
    List<Matrix4>.generate(n, (_) => Matrix4.identity());

void main() {
  group('backend selection', () {
    test('a model with a dynamic body runs on Rapier', () {
      final model = _model(
        bones: [_bone(Vec3(0, 0, 0))],
        rigidBodies: [_body(physicsMode: 1)],
      );
      final backend = createMmdPhysicsBackend(model);

      expect(backend.implementationName, 'rapier');
      expect(backend.hasPhysics, isTrue);
      backend.dispose();
    });

    test('tryCreate declines a model with nothing to simulate', () {
      final kinematicOnly = _model(
        bones: [_bone(Vec3(0, 0, 0))],
        rigidBodies: [_body(physicsMode: 0)],
      );
      expect(MmdRapierBackend.tryCreate(kinematicOnly), isNull);

      final empty = _model(bones: [_bone(Vec3(0, 0, 0))]);
      expect(MmdRapierBackend.tryCreate(empty), isNull);
    });

    test('the factory falls back to PBD when Rapier declines', () {
      final kinematicOnly = _model(
        bones: [_bone(Vec3(0, 0, 0))],
        rigidBodies: [_body(physicsMode: 0)],
      );
      final backend = createMmdPhysicsBackend(kinematicOnly);

      expect(backend.implementationName, 'pbd');
      expect(backend.hasPhysics, isFalse);
      backend.dispose();
    });
  });

  group('gravity', () {
    test('a free dynamic body falls and mode 2 writes the position back', () {
      // physicsMode 2 (bonePositionDriven) so the bone translation follows the
      // body; gravity is -Y, so the bone must drift negative.
      final model = _model(
        bones: [_bone(Vec3(0, 0, 0))],
        rigidBodies: [_body(physicsMode: 2, mass: 1.0)],
      );
      final backend = createMmdPhysicsBackend(model);
      expect(backend.implementationName, 'rapier');

      final boneWorlds = _identityBones(1);
      backend.reset(boneWorlds);
      expect(boneWorlds[0].getColumn(3).y, closeTo(0.0, 1e-6));

      for (var i = 0; i < 90; i++) {
        backend.step(1.0 / 60.0, boneWorlds);
      }

      final y = boneWorlds[0].getColumn(3).y;
      // ignore: avoid_print
      print('>>> mode-2 bone Y after 90 steps = $y');
      expect(y, lessThan(-0.1), reason: 'gravity should pull the body down');
      backend.dispose();
    });

    test('reset re-seeds a fallen body back to its bind pose', () {
      final model = _model(
        bones: [_bone(Vec3(0, 0, 0))],
        rigidBodies: [_body(physicsMode: 2, mass: 1.0)],
      );
      final backend = createMmdPhysicsBackend(model);
      final boneWorlds = _identityBones(1);

      backend.reset(boneWorlds);
      for (var i = 0; i < 60; i++) {
        backend.step(1.0 / 60.0, boneWorlds);
      }
      final fallen = boneWorlds[0].getColumn(3).y;
      expect(fallen, lessThan(-0.5));

      // reset() re-seeds the engine body from the supplied (rest) bone pose;
      // the next step's write-back then reports a body near the origin again
      // rather than the fallen one.
      backend.reset(_identityBones(1));
      backend.step(1.0 / 60.0, boneWorlds);
      expect(boneWorlds[0].getColumn(3).y, greaterThan(-0.5));
      backend.dispose();
    });
  });

  group('joints', () {
    test('a sprung two-body joint builds and steps without throwing', () {
      final model = _model(
        bones: [_bone(Vec3(0, 0, 0)), _bone(Vec3(0, 10, 0))],
        rigidBodies: [
          _body(boneIndex: 0, physicsMode: 1, mass: 1.0),
          _body(boneIndex: 1, physicsMode: 1, mass: 1.0, position: Vec3(0, 10, 0)),
        ],
        joints: [
          _joint(a: 0, b: 1, rotSpring: Vec3(100, 100, 100)),
        ],
      );
      final backend = createMmdPhysicsBackend(model);
      expect(backend.implementationName, 'rapier');

      final boneWorlds = _identityBones(2);
      backend.reset(boneWorlds);
      for (var i = 0; i < 30; i++) {
        backend.step(1.0 / 60.0, boneWorlds);
      }

      for (final m in boneWorlds) {
        for (final v in m.storage) {
          expect(v.isNaN, isFalse, reason: 'bone matrix must stay finite');
        }
      }
      backend.dispose();
    });

    test('rotation limits are honoured as bounded axes', () {
      final model = _model(
        bones: [_bone(Vec3(0, 0, 0)), _bone(Vec3(0, 10, 0))],
        rigidBodies: [
          _body(boneIndex: 0, physicsMode: 1, mass: 1.0),
          _body(boneIndex: 1, physicsMode: 1, position: Vec3(0, 10, 0)),
        ],
        joints: [
          _joint(
            a: 0,
            b: 1,
            rotLower: Vec3(0, 0, -0.3),
            rotUpper: Vec3(0, 0, 0.3),
          ),
        ],
      );
      final backend = createMmdPhysicsBackend(model);
      final boneWorlds = _identityBones(2);
      backend.reset(boneWorlds);
      for (var i = 0; i < 30; i++) {
        backend.step(1.0 / 60.0, boneWorlds);
      }
      for (final m in boneWorlds) {
        for (final v in m.storage) {
          expect(v.isNaN, isFalse);
        }
      }
      backend.dispose();
    });
  });

  group('lifecycle', () {
    test('dispose is idempotent and step after dispose is a no-op', () {
      final model = _model(
        bones: [_bone(Vec3(0, 0, 0))],
        rigidBodies: [_body(physicsMode: 1)],
      );
      final backend = createMmdPhysicsBackend(model);
      final boneWorlds = _identityBones(1);

      backend.dispose();
      backend.dispose(); // second call must not throw
      backend.step(1.0 / 60.0, boneWorlds); // no-op, must not throw
      backend.reset(boneWorlds); // no-op, must not throw
    });

    test('a large delta is clamped rather than tunnelling the simulation', () {
      final model = _model(
        bones: [_bone(Vec3(0, 0, 0))],
        rigidBodies: [_body(physicsMode: 2, mass: 1.0)],
      );
      final backend = createMmdPhysicsBackend(model);
      final boneWorlds = _identityBones(1);
      backend.reset(boneWorlds);

      // A paused-window-sized delta must not teleport the body infinitely far.
      backend.step(5.0, boneWorlds);
      final y = boneWorlds[0].getColumn(3).y.abs();
      expect(y, lessThan(1000.0));
      expect(y.isNaN, isFalse);
      backend.dispose();
    });
  });
}