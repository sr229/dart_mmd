import 'package:dart_mmd_parser/dart_mmd_parser.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mmd_viewer/mmd_animator.dart';
import 'package:mmd_viewer/pmx_to_scene.dart';

PmxModel _buildTestModel() {
  const header = PmxHeader(
    version: 2.1,
    globals: PmxGlobals(
      textEncoding: PmxTextEncoding.utf8,
      additionalUvCount: 0,
      vertexIndexSize: 2,
      textureIndexSize: 1,
      materialIndexSize: 1,
      boneIndexSize: 1,
      morphIndexSize: 1,
      rigidBodyIndexSize: 1,
    ),
  );

  PmxVertex makeVert(double x, double y, double z) => PmxVertex(
    position: Vec3(x, y, z),
    normal: Vec3(0, 0, -1),
    uv: Vec2(0.5, 0.5),
    additionalUvs: const [],
    deform: const Bdef1(0),
    edgeScale: 1.0,
  );

  final vertices = [
    makeVert(0, 0, 0),
    makeVert(1, 0, 0),
    makeVert(0, 1, 0),
    makeVert(2, 0, 0),
    makeVert(3, 0, 0),
    makeVert(2, 1, 0),
  ];

  final bones = [
    PmxBone(
      name: 'root',
      englishName: 'root',
      position: Vec3(0, 0, 0),
      parentBoneIndex: -1,
      layer: 0,
      flags: PmxBoneFlags.rotatable | PmxBoneFlags.translatable,
    ),
  ];

  final morphs = [
    // [0] Vertex morph: moves vertex 2 by (0, +2, 0)
    PmxMorph(
      name: 'smile',
      englishName: 'smile',
      panel: 3,
      type: 1,
      offsets: [VertexMorphOffset(2, Vec3(0, 2, 0))],
    ),
    // [1] Group morph: drives morph 0 with influence 0.5
    PmxMorph(
      name: 'happy_group',
      englishName: 'happy_group',
      panel: 3,
      type: 0,
      offsets: const [GroupMorphOffset(0, 0.5)],
    ),
    // [2] Bone morph: translates bone 0 by (1, 0, 0)
    PmxMorph(
      name: 'shift_root',
      englishName: 'shift_root',
      panel: 4,
      type: 2,
      offsets: [BoneMorphOffset(0, Vec3(1, 0, 0), Vec4(0, 0, 0, 1))],
    ),
  ];

  return PmxModel(
    header: header,
    name: 'Test',
    englishName: 'Test',
    comment: '',
    englishComment: '',
    vertices: vertices,
    faces: const [(0, 1, 2), (3, 4, 5)],
    textures: const [],
    materials: const [],
    bones: bones,
    morphs: morphs,
    displayFrames: const [],
    rigidBodies: const [],
    joints: const [],
    softBodies: const [],
  );
}

void main() {
  test(
    'compactSubmeshData keeps only referenced vertices and remaps indices',
    () {
      final model = _buildTestModel();
      final sub = PmxSceneConverter.compactSubmeshData(model.vertices, const [
        (3, 4, 5),
      ]);
      expect(sub.vertexIndices, [3, 4, 5]);
      expect(sub.indices, [0, 1, 2]);
      expect(sub.positions.length, 9);
      expect(sub.positions[0], closeTo(2.0, 1e-6));
    },
  );

  test('MmdSkinningEvaluator expands Group, Vertex, and Bone morphs', () {
    final model = _buildTestModel();
    final evaluator = MmdSkinningEvaluator(model);

    // Group morph 'happy_group' (weight 1.0) -> 'smile' (0.5) -> vertex 2 y += 1.0
    final morphed = evaluator.evaluateMorphedPositions({'happy_group': 1.0});
    expect(morphed[2 * 3 + 1], closeTo(2.0, 1e-5));

    // Direct + group morph combine additively: 0.5 + 0.5 = 1.0 -> y = 1 + 2 = 3.0
    final combined = evaluator.evaluateMorphedPositions({
      'smile': 0.5,
      'happy_group': 1.0,
    });
    expect(combined[2 * 3 + 1], closeTo(3.0, 1e-5));

    // Bone morph 'shift_root' (weight 0.5) translates bone 0 by (0.5, 0, 0)
    final sample = VmdSample(
      frame: 0,
      bonePoses: const {},
      morphWeights: const {'shift_root': 0.5},
      camera: null,
      light: null,
      shadow: null,
      ikEnabled: const {},
      modelDisplay: true,
    );
    final worlds = evaluator.evaluateBoneWorlds(sample);
    expect(worlds[0].getTranslation().x, closeTo(0.5, 1e-5));
  });
}
