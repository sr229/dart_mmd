import 'dart:typed_data';

import 'package:dart_mmd_parser/dart_mmd_parser.dart';

/// Builds a minimal but fully valid PMX model exercising every
/// conditional branch, without any copyrighted fixture file.
PmxModel buildSampleModel({
  double version = 2.0,
  PmxTextEncoding encoding = PmxTextEncoding.utf16le,
  int additionalUvCount = 1,
  int vertexIndexSize = 2,
  int textureIndexSize = 1,
  int materialIndexSize = 1,
  int boneIndexSize = 1,
  int morphIndexSize = 1,
  int rigidBodyIndexSize = 1,
}) {
  final is21 = version >= 2.1;
  final header = PmxHeader(
    version: version,
    globals: PmxGlobals(
      textEncoding: encoding,
      additionalUvCount: additionalUvCount,
      vertexIndexSize: vertexIndexSize,
      textureIndexSize: textureIndexSize,
      materialIndexSize: materialIndexSize,
      boneIndexSize: boneIndexSize,
      morphIndexSize: morphIndexSize,
      rigidBodyIndexSize: rigidBodyIndexSize,
    ),
  );

  List<Vec4> extras(int seed) => [
    for (var i = 0; i < additionalUvCount; i++)
      Vec4(
        seed + i + 0.5,
        seed + i + 0.25,
        seed + i + 0.125,
        seed + i + 0.0625,
      ),
  ];

  final vertices = <PmxVertex>[
    PmxVertex(
      position: Vec3(0, 1, 0),
      normal: Vec3(0, 1, 0),
      uv: Vec2(0.5, 0.5),
      additionalUvs: extras(10),
      deform: Bdef1(0),
      edgeScale: 1.0,
    ),
    PmxVertex(
      position: Vec3(-1, 0, 0),
      normal: Vec3(-1, 0, 0),
      uv: Vec2(0, 0),
      additionalUvs: extras(20),
      deform: Bdef2(0, 1, 0.25),
      edgeScale: 1.5,
    ),
    PmxVertex(
      position: Vec3(1, 0, 0),
      normal: Vec3(1, 0, 0),
      uv: Vec2(1, 0),
      additionalUvs: extras(30),
      deform: Bdef4(
        [0, 1, 2, 3],
        [
          0.4000000059604645,
          0.30000001192092896,
          0.20000000298023224,
          0.10000000149011612,
        ],
      ),
      edgeScale: 2.0,
    ),
    PmxVertex(
      position: Vec3(0, -1, 0),
      normal: Vec3(0, -1, 0),
      uv: Vec2(0.5, 1),
      additionalUvs: extras(40),
      deform: Sdef(
        1,
        2,
        0.75,
        Vec3(0, 0.5, 0),
        Vec3(0, 1, 0),
        Vec3(0, 0.25, 0),
      ),
      edgeScale: 1.0,
    ),
    if (is21)
      PmxVertex(
        position: Vec3(0, 2, 1),
        normal: Vec3(0, 0, 1),
        uv: Vec2(0.25, 0.75),
        additionalUvs: extras(50),
        deform: Qdef(
          [0, 1, 2, -1],
          [
            0.4000000059604645,
            0.30000001192092896,
            0.20000000298023224,
            0.10000000149011612,
          ],
        ),
        edgeScale: 1.25,
      ),
  ];

  final materials = <PmxMaterial>[
    PmxMaterial(
      name: 'マテリアル',
      englishName: 'Material',
      diffuse: Vec4(0.8, 0.2, 0.4, 1.0),
      specular: Vec3(0.1, 0.1, 0.1),
      specularStrength: 5.0,
      ambient: Vec3(0.2, 0.2, 0.2),
      flags: 0x1F,
      edgeColor: Vec4(0, 0, 0, 1),
      edgeScale: 1.0,
      textureIndex: 0,
      environmentIndex: -1,
      environmentBlendMode: 0,
      toonReference: 1,
      toonValue: 3,
      metadata: 'meta',
      surfaceCount: 3,
    ),
    PmxMaterial(
      name: 'マテリアル2',
      englishName: 'Material2',
      diffuse: Vec4(0.1, 0.8, 0.2, 0.5),
      specular: Vec3(0.3, 0.3, 0.3),
      specularStrength: 10.0,
      ambient: Vec3(0.1, 0.1, 0.1),
      flags: is21 ? 0xE0 : 0x00,
      edgeColor: Vec4(1, 1, 1, 0.5),
      edgeScale: 2.0,
      textureIndex: -1,
      environmentIndex: 0,
      environmentBlendMode: 2,
      toonReference: 0,
      toonValue: 1,
      metadata: '',
      surfaceCount: 3,
    ),
  ];

  final bones = <PmxBone>[
    PmxBone(
      name: 'root・ルート',
      englishName: 'root',
      position: Vec3(0, 0, 0),
      parentBoneIndex: -1,
      layer: 0,
      flags: 0x001E,
      tailOffset: Vec3(0, 1, 0),
    ),
    PmxBone(
      name: 'child',
      englishName: 'child',
      position: Vec3(0, 1, 0),
      parentBoneIndex: 0,
      layer: 1,
      flags: 0x1701,
      tailBoneIndex: 2,
      inheritParentBoneIndex: 0,
      inheritRatio: 0.5,
      fixedAxis: Vec3(0, 0, 1),
    ),
    PmxBone(
      name: 'ik',
      englishName: 'ik',
      position: Vec3(0, 2, 0),
      parentBoneIndex: 1,
      layer: 2,
      flags: 0x282E,
      tailOffset: Vec3(0, 0.5, 0),
      localAxisX: Vec3(1, 0, 0),
      localAxisZ: Vec3(0, 0, 1),
      externalParentBoneIndex: 0,
      ik: PmxIk(
        targetBoneIndex: 0,
        loopCount: 10,
        limitRadians: 0.25,
        links: [
          PmxIkLink(boneIndex: 2, hasAngleLimits: false),
          PmxIkLink(
            boneIndex: 1,
            hasAngleLimits: true,
            lowerLimit: Vec3(-0.5, -0.25, -0.125),
            upperLimit: Vec3(0.5, 0.25, 0.125),
          ),
        ],
      ),
    ),
    PmxBone(
      name: 'tail',
      englishName: 'tail',
      position: Vec3(0, 3, 0),
      parentBoneIndex: 2,
      layer: 3,
      flags: 0x0002,
      tailOffset: Vec3(0, 0.25, 0),
    ),
  ];

  final morphs = <PmxMorph>[
    PmxMorph(
      name: 'group',
      englishName: 'group',
      panel: 4,
      type: 0,
      offsets: [GroupMorphOffset(1, 0.5)],
    ),
    PmxMorph(
      name: 'vertex',
      englishName: 'vertex',
      panel: 4,
      type: 1,
      offsets: [VertexMorphOffset(0, Vec3(0.1, 0.2, 0.3))],
    ),
    PmxMorph(
      name: 'bone',
      englishName: 'bone',
      panel: 0,
      type: 2,
      offsets: [
        BoneMorphOffset(1, Vec3(0, 0.1, 0), Vec4(0, 0, 0.7071068, 0.7071068)),
      ],
    ),
    PmxMorph(
      name: 'uv',
      englishName: 'uv',
      panel: 2,
      type: 3,
      offsets: [UvMorphOffset(1, Vec4(0.5, 0.25, 0, 0))],
    ),
    PmxMorph(
      name: 'material',
      englishName: 'material',
      panel: 4,
      type: 8,
      offsets: [
        MaterialMorphOffset(
          materialIndex: -1,
          operation: 1,
          diffuse: Vec4(0.1, 0.1, 0.1, 0),
          specular: Vec3(0.2, 0.2, 0.2),
          specularStrength: 1.0,
          ambient: Vec3(0.05, 0.05, 0.05),
          edgeColor: Vec4(0, 0, 0, 0),
          edgeScale: 0.5,
          textureTint: Vec4(1, 1, 1, 1),
          environmentTint: Vec4(1, 1, 1, 1),
          toonTint: Vec4(1, 1, 1, 1),
        ),
      ],
    ),
    if (is21) ...[
      PmxMorph(
        name: 'flip',
        englishName: 'flip',
        panel: 4,
        type: 9,
        offsets: [FlipMorphOffset(0, 1.0)],
      ),
      PmxMorph(
        name: 'impulse',
        englishName: 'impulse',
        panel: 4,
        type: 10,
        offsets: [
          ImpulseMorphOffset(
            rigidBodyIndex: 0,
            local: 1,
            velocity: Vec3(0, 1, 0),
            torque: Vec3(0, 0.1, 0),
          ),
        ],
      ),
    ],
  ];

  return PmxModel(
    header: header,
    name: 'テストモデル',
    englishName: 'Test Model',
    comment: 'コメント',
    englishComment: 'Comment',
    vertices: vertices,
    faces: [(0, 1, 2), (1, 3, 2)],
    textures: ['textures/diffuse.png', 'textures\\sphere.bmp'],
    materials: materials,
    bones: bones,
    morphs: morphs,
    displayFrames: [
      PmxDisplayFrame(
        name: 'root',
        englishName: 'root',
        isSpecial: 1,
        elements: [BoneElement(0), MorphElement(1)],
      ),
      PmxDisplayFrame(
        name: 'other',
        englishName: 'other',
        isSpecial: 0,
        elements: [BoneElement(2)],
      ),
    ],
    rigidBodies: [
      PmxRigidBody(
        name: 'body1',
        englishName: 'body1',
        boneIndex: 1,
        group: 2,
        nonCollisionMask: 0xFFFF,
        shape: 2,
        size: Vec3(0.5, 0.5, 0.5),
        position: Vec3(0, 1, 0),
        rotation: Vec3(0, 0, 0),
        mass: 1.0,
        moveAttenuation: 0.5,
        rotationAttenuation: 0.5,
        repulsion: 0.10000000149011612,
        friction: 0.8999999761581421,
        physicsMode: 2,
      ),
    ],
    joints: [
      PmxJoint(
        name: 'joint1',
        englishName: 'joint1',
        type: is21 ? 5 : 0,
        rigidBodyIndexA: 0,
        rigidBodyIndexB: 0,
        position: Vec3(0, 1, 0),
        rotation: Vec3(0, 0, 0),
        positionLowerLimit: Vec3(-0.1, -0.1, -0.1),
        positionUpperLimit: Vec3(0.1, 0.1, 0.1),
        rotationLowerLimit: Vec3(-0.2, -0.2, -0.2),
        rotationUpperLimit: Vec3(0.2, 0.2, 0.2),
        positionSpring: Vec3(10, 10, 10),
        rotationSpring: Vec3(5, 5, 5),
      ),
    ],
    softBodies: is21
        ? [
            PmxSoftBody(
              name: 'soft1',
              englishName: 'soft1',
              shape: 0,
              materialIndex: 0,
              group: 1,
              nonCollisionMask: 0xFFFE,
              flags: 0x3,
              bLinkDistance: 7,
              clusterCount: 2,
              totalMass: 3.5,
              collisionMargin: 0.20000000298023224,
              aerodynamicsModel: 4,
              config: PmxSoftBodyConfig(
                velocityCorrection: 0.10000000149011612,
                damping: 0.20000000298023224,
                drag: 0.30000001192092896,
                lift: 0.4000000059604645,
                pressure: 0.5,
                volumeConservation: 0.6000000238418579,
                dynamicFriction: 0.699999988079071,
                poseMatching: 0.800000011920929,
                rigidContactHardness: 0.8999999761581421,
                kineticContactHardness: 1.0,
                softContactHardness: 1.100000023841858,
                anchorHardness: 1.2000000476837158,
              ),
              cluster: PmxSoftBodyCluster(
                softRigidHardness: 0.15000000596046448,
                softKineticHardness: 0.25,
                softSoftHardness: 0.3499999940395355,
                softRigidImpulseSplit: 0.44999998807907104,
                softKineticImpulseSplit: 0.550000011920929,
                softSoftImpulseSplit: 0.6499999761581421,
              ),
              iteration: PmxSoftBodyIteration(
                velocity: 11,
                position: 22,
                drift: 33,
                cluster: 44,
              ),
              material: PmxSoftBodyMaterial(
                linearStiffness: 0.75,
                angularStiffness: 0.8500000238418579,
                volumeStiffness: 0.949999988079071,
              ),
              anchors: [
                PmxSoftBodyAnchor(
                  rigidBodyIndex: 0,
                  vertexIndex: 4,
                  nearMode: 1,
                ),
              ],
              pinVertexIndices: [0, 2],
            ),
          ]
        : const [],
  );
}

/// Encodes [model] to PMX bytes.
Uint8List sampleBytes({Map<String, Object?> params = const {}}) {
  final model = buildSampleModel(
    version: params['version'] as double? ?? 2.0,
    encoding: params['encoding'] as PmxTextEncoding? ?? PmxTextEncoding.utf16le,
    additionalUvCount: params['additionalUvCount'] as int? ?? 1,
    vertexIndexSize: params['vertexIndexSize'] as int? ?? 2,
    textureIndexSize: params['textureIndexSize'] as int? ?? 1,
    materialIndexSize: params['materialIndexSize'] as int? ?? 1,
    boneIndexSize: params['boneIndexSize'] as int? ?? 1,
    morphIndexSize: params['morphIndexSize'] as int? ?? 1,
    rigidBodyIndexSize: params['rigidBodyIndexSize'] as int? ?? 1,
  );
  return model.toBytes();
}
