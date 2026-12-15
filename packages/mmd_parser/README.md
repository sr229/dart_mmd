# dart_mmd_parser

Parsers and writers for MikuMikuDance (MMD) files in Dart. Reads and
writes **PMX 2.0 and 2.1** model files and **VMD** motion files into
typed, immutable model classes.

## Usage

```dart
import 'dart:io';
import 'package:dart_mmd_parser/dart_mmd_parser.dart';

final bytes = await File('model.pmx').readAsBytes();
final model = PmxModel.parse(bytes);

print('${model.name}: ${model.vertices.length} vertices, '
      '${model.faces.length} faces, ${model.bones.length} bones');

// Lossless round-trip: header index sizes and encoding are preserved.
await File('roundtrip.pmx').writeAsBytes(model.toBytes());
```

Malformed input throws a [PmxFormatException] carrying the byte offset
and section name where parsing failed.

## VMD motion files

```dart
final motion = VmdModel.parse(await File('dance.vmd').readAsBytes());
final sampler = VmdSampler(motion);
final pose = sampler.sample(15); // fractional frames allowed
print(pose.bonePoses['センター']); // (Vec3 position, Vec4 rotation)
print(pose.morphWeights['まばたき']); // 0.5
print(pose.camera?.distance);
await File('roundtrip.vmd').writeAsBytes(motion.toBytes());
```

Both VMD header versions are supported (`0002` with a 20-byte model
name, and the legacy `file` with 10 bytes). Names are Shift-JIS
(CP932); truncated fields and 0xFD padding are handled the way MMD
itself handles them. Bone interpolation uses the incoming (right)
key's curves by default — see `BoneCurveSide` — and rotation is
slerped with the eased factor, never per-component Bézier.

## What is covered

- Header globals (text encoding, additional UVs, all six index sizes)
- Vertices with BDEF1/BDEF2/BDEF4/SDEF/QDEF (2.1) deform types
- Faces, textures, materials (incl. conditional toon width)
- Bones with inherit/fixed-axis/local-axis/external-parent/IK blocks
- Morphs: group, vertex, bone, UV channels, material, flip/impulse (2.1)
- Display frames, rigid bodies, joints (types 0–5)
- Soft bodies (PMX 2.1)
- Byte-identical serialization for canonical input
- VMD: all six track types (bone, morph, camera, light, self-shadow,
  display/IK), Shift-JIS names, both header versions, opaque-tail
  preservation, and a fractional-frame sampler (`VmdSampler`)

Pose evaluation (FK/IK solving, skinning, Bullet physics) is out of
scope — this package is a faithful structural representation plus
VMD track sampling.

## License

MIT. The original TypeScript port this project started from was based on
[kanryu/pmx](https://github.com/kanryu/pmx) (Apache-2.0); the rewrite is
an independent implementation against the public PMX specification.
