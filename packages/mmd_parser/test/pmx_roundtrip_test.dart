import 'package:dart_mmd_parser/dart_mmd_parser.dart';
import 'package:test/test.dart';

import 'support/pmx_builder.dart';

void main() {
  group('PMX 2.0 round-trip', () {
    test('parse → write → parse preserves the model', () {
      final model = buildSampleModel();
      final reparsed = PmxModel.parse(model.toBytes());
      expect(reparsed, model);
    });

    test('write is byte-identical for canonical input', () {
      final bytes = sampleBytes();
      expect(PmxModel.parse(bytes).toBytes(), bytes);
    });

    test('parses all sections (textures included)', () {
      final model = PmxModel.parse(sampleBytes());
      expect(model.textures, ['textures/diffuse.png', 'textures\\sphere.bmp']);
      expect(model.vertices.length, 4);
      expect(model.faces, [(0, 1, 2), (1, 3, 2)]);
      expect(model.materials.length, 2);
      expect(model.bones.length, 4);
      expect(model.morphs.length, 5);
      expect(model.displayFrames.length, 2);
      expect(model.rigidBodies.length, 1);
      expect(model.joints.length, 1);
      expect(model.softBodies, isEmpty);
    });

    test('vertex deform variants survive', () {
      final model = PmxModel.parse(sampleBytes());
      expect(model.vertices[0].deform, Bdef1(0));
      expect(model.vertices[1].deform, Bdef2(0, 1, 0.25));
      expect(
        model.vertices[2].deform,
        Bdef4(
          [0, 1, 2, 3],
          [
            0.4000000059604645,
            0.30000001192092896,
            0.20000000298023224,
            0.10000000149011612,
          ],
        ),
      );
      final sdef = model.vertices[3].deform as Sdef;
      expect(sdef.bone1, 1);
      expect(sdef.bone2, 2);
      expect(sdef.weight, 0.75);
      expect(sdef.center, Vec3(0, 0.5, 0));
      expect(model.vertices[0].additionalUvs.length, 1);
    });

    test('bone conditional fields survive', () {
      final model = PmxModel.parse(sampleBytes());
      final root = model.bones[0];
      expect(root.parentBoneIndex, -1);
      expect(root.tailOffset, Vec3(0, 1, 0));
      expect(root.tailBoneIndex, isNull);

      final child = model.bones[1];
      expect(child.tailBoneIndex, 2);
      expect(child.inheritParentBoneIndex, 0);
      expect(child.inheritRatio, 0.5);
      expect(child.fixedAxis, Vec3(0, 0, 1));

      final ikBone = model.bones[2];
      expect(ikBone.externalParentBoneIndex, 0);
      expect(ikBone.localAxisX, Vec3(1, 0, 0));
      expect(ikBone.ik!.targetBoneIndex, 0);
      expect(ikBone.ik!.links.length, 2);
      expect(ikBone.ik!.links[0].hasAngleLimits, isFalse);
      expect(ikBone.ik!.links[1].lowerLimit, Vec3(-0.5, -0.25, -0.125));
      expect(ikBone.ik!.links[1].upperLimit, Vec3(0.5, 0.25, 0.125));
    });

    test('morph offset types survive', () {
      final model = PmxModel.parse(sampleBytes());
      expect(model.morphs[0].offsets.single, GroupMorphOffset(1, 0.5));
      expect(
        model.morphs[1].offsets.single,
        VertexMorphOffset(0, Vec3(0.1, 0.2, 0.3)),
      );
      expect(model.morphs[2].offsets.single, isA<BoneMorphOffset>());
      expect(model.morphs[3].offsets.single, isA<UvMorphOffset>());
      final material = model.morphs[4].offsets.single as MaterialMorphOffset;
      expect(material.materialIndex, -1);
      expect(material.operation, 1);
    });

    test('material fields survive (flags is a byte, toon widths differ)', () {
      final model = PmxModel.parse(sampleBytes());
      expect(model.materials[0].flags, 0x1F);
      expect(model.materials[0].toonReference, 1);
      expect(model.materials[0].toonValue, 3);
      expect(model.materials[0].surfaceCount, 3);
      expect(model.materials[1].toonReference, 0);
      expect(model.materials[1].toonValue, 1);
    });

    test('rigid body and joint survive', () {
      final model = PmxModel.parse(sampleBytes());
      final body = model.rigidBodies.single;
      expect(body.nonCollisionMask, 0xFFFF);
      expect(body.size, Vec3(0.5, 0.5, 0.5));
      expect(body.rotationAttenuation, 0.5);
      expect(model.joints.single.type, 0);
    });
  });

  group('PMX 2.1 round-trip', () {
    test('parse → write → parse preserves the model', () {
      final model = buildSampleModel(version: 2.1);
      expect(PmxModel.parse(model.toBytes()), model);
    });

    test('QDEF, Flip/Impulse, soft bodies, and joint types survive', () {
      final model = PmxModel.parse(sampleBytes(params: {'version': 2.1}));
      expect(model.vertices.length, 5);
      expect(
        model.vertices[4].deform,
        Qdef(
          [0, 1, 2, -1],
          [
            0.4000000059604645,
            0.30000001192092896,
            0.20000000298023224,
            0.10000000149011612,
          ],
        ),
      );
      expect(model.morphs[5].offsets.single, FlipMorphOffset(0, 1.0));
      expect(model.morphs[6].offsets.single, isA<ImpulseMorphOffset>());
      expect(model.joints.single.type, 5);
      final soft = model.softBodies.single;
      expect(soft.material.linearStiffness, 0.75);
      expect(soft.iteration.velocity, 11);
      expect(soft.anchors.single.vertexIndex, 4);
      expect(soft.pinVertexIndices, [0, 2]);
      expect(soft.config.anchorHardness, 1.2000000476837158);
      expect(soft.cluster.softSoftImpulseSplit, 0.6499999761581421);
    });
  });

  group('header variations', () {
    test('UTF-8 encoding round-trips', () {
      final model = buildSampleModel(encoding: PmxTextEncoding.utf8);
      expect(PmxModel.parse(model.toBytes()), model);
    });

    test('wide (4-byte) indices round-trip', () {
      final model = buildSampleModel(
        vertexIndexSize: 4,
        boneIndexSize: 4,
        textureIndexSize: 4,
        materialIndexSize: 4,
        morphIndexSize: 4,
        rigidBodyIndexSize: 4,
      );
      expect(PmxModel.parse(model.toBytes()), model);
    });

    test('zero extra UVs round-trips', () {
      final model = buildSampleModel(additionalUvCount: 0);
      final reparsed = PmxModel.parse(model.toBytes());
      expect(reparsed, model);
      expect(reparsed.vertices.first.additionalUvs, isEmpty);
    });

    test('four extra UVs round-trip', () {
      final model = buildSampleModel(additionalUvCount: 4);
      final reparsed = PmxModel.parse(model.toBytes());
      expect(reparsed, model);
      expect(reparsed.vertices.first.additionalUvs.length, 4);
    });
  });
}
