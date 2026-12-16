import 'dart:typed_data';

import 'package:dart_mmd_parser/dart_mmd_parser.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mmd_viewer/mmd_animator.dart';
import 'package:mmd_viewer/mmd_compute_worker.dart';

void main() {
  test('MmdComputeWorker evaluates PMX + VMD morphs off-thread', () async {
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

    final model = PmxModel(
      header: header,
      name: 'WorkerTest',
      englishName: 'WorkerTest',
      comment: '',
      englishComment: '',
      vertices: [
        PmxVertex(
          position: Vec3(0, 0, 0),
          normal: Vec3(0, 0, -1),
          uv: Vec2(0, 0),
          additionalUvs: const [],
          deform: const Bdef1(0),
          edgeScale: 1.0,
        ),
        PmxVertex(
          position: Vec3(1, 0, 0),
          normal: Vec3(0, 0, -1),
          uv: Vec2(1, 0),
          additionalUvs: const [],
          deform: const Bdef1(0),
          edgeScale: 1.0,
        ),
        PmxVertex(
          position: Vec3(0, 1, 0),
          normal: Vec3(0, 0, -1),
          uv: Vec2(0, 1),
          additionalUvs: const [],
          deform: const Bdef1(0),
          edgeScale: 1.0,
        ),
      ],
      faces: const [(0, 1, 2)],
      textures: const [],
      materials: const [],
      bones: [
        PmxBone(
          name: 'root',
          englishName: 'root',
          position: Vec3(0, 0, 0),
          parentBoneIndex: -1,
          layer: 0,
          flags: PmxBoneFlags.rotatable | PmxBoneFlags.translatable,
          tailOffset: Vec3(0, 1, 0),
        ),
      ],
      morphs: [
        PmxMorph(
          name: 'smile',
          englishName: 'smile',
          panel: 3,
          type: 1,
          offsets: [VertexMorphOffset(2, Vec3(0, 2, 0))],
        ),
      ],
      displayFrames: const [],
      rigidBodies: const [],
      joints: const [],
      softBodies: const [],
    );

    final vmd = VmdModel(
      version: VmdVersion.v2,
      modelName: 'WorkerTest',
      boneFrames: const [],
      morphFrames: const [
        VmdMorphFrame(morphName: 'smile', frameNumber: 0, weight: 0.5),
      ],
      cameraFrames: const [],
      lightFrames: const [],
      shadowFrames: const [],
      ikFrames: const [],
    );

    final worker = MmdComputeWorker.create();
    addTearDown(worker.dispose);

    await worker.init();
    worker.setModel(
      generation: 1,
      pmxBytes: model.toBytes(),
      submeshes: [
        RawSubmeshSpec(
          materialIndex: 0,
          vertexIndices: Int32List.fromList([0, 1, 2]),
          bindTexCoords: Float32List.fromList([0, 0, 1, 0, 0, 1]),
          baseDiffuse: Float32List.fromList([1, 1, 1, 1]),
        ),
      ],
    );
    worker.registerMotion('m0', vmd.toBytes());

    final futureResult = worker.results.first;
    final dispatched = worker.requestFrame(
      motionId: 'm0',
      frame: 0.0,
      deltaSeconds: 1 / 60,
      physicsEnabled: false,
    );
    expect(dispatched, isTrue);

    final res = await futureResult.timeout(const Duration(seconds: 10));
    expect(res.modelGeneration, 1);
    expect(res.positions.length, 1);
    // Vertex 2 bind y=1.0 + 0.5 * 2.0 = 2.0
    expect(res.positions.first[2 * 3 + 1], closeTo(2.0, 1e-5));
  });
}
