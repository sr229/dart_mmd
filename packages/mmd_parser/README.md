# dart_mmd_parser

A PMX parser and writer for Dart. Reads and writes MikuMikuDance (MMD)
**PMX 2.0 and 2.1** model files into typed, immutable model classes.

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

## What is covered

- Header globals (text encoding, additional UVs, all six index sizes)
- Vertices with BDEF1/BDEF2/BDEF4/SDEF/QDEF (2.1) deform types
- Faces, textures, materials (incl. conditional toon width)
- Bones with inherit/fixed-axis/local-axis/external-parent/IK blocks
- Morphs: group, vertex, bone, UV channels, material, flip/impulse (2.1)
- Display frames, rigid bodies, joints (types 0–5)
- Soft bodies (PMX 2.1)
- Byte-identical serialization for canonical input

Physics/skinning evaluation (Bullet, SDEF/QDEF blending, IK solving)
is out of scope — this package is a faithful structural representation.

## License

MIT. The original TypeScript port this project started from was based on
[kanryu/pmx](https://github.com/kanryu/pmx) (Apache-2.0); the rewrite is
an independent implementation against the public PMX specification.
