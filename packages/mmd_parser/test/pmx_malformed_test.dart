import 'dart:typed_data';

import 'package:dart_mmd_parser/dart_mmd_parser.dart';
import 'package:test/test.dart';

import 'support/pmx_builder.dart';

void main() {
  final valid = sampleBytes();

  group('truncation', () {
    test('empty input throws PmxFormatException', () {
      expect(
        () => PmxModel.parse(Uint8List(0)),
        throwsA(isA<PmxFormatException>()),
      );
    });

    test('truncated at many offsets always throws PmxFormatException', () {
      for (final cut in [
        1,
        4,
        9,
        18,
        40,
        valid.length ~/ 2,
        valid.length - 1,
      ]) {
        expect(
          () => PmxModel.parse(Uint8List.sublistView(valid, 0, cut)),
          throwsA(isA<PmxFormatException>()),
          reason: 'cut at $cut',
        );
      }
    });
  });

  group('header validation', () {
    test('bad magic throws', () {
      final bytes = Uint8List.fromList(valid)..[0] = 0x51; // 'Q'
      expect(() => PmxModel.parse(bytes), throwsA(isA<PmxFormatException>()));
    });

    test('unsupported version throws', () {
      final bytes = Uint8List.fromList(valid);
      bytes.buffer.asByteData().setFloat32(4, 3.0, Endian.little);
      expect(() => PmxModel.parse(bytes), throwsA(isA<PmxFormatException>()));
    });

    test('invalid index size in globals throws', () {
      final bytes = Uint8List.fromList(valid);
      bytes[11] = 3; // vertex index size
      expect(() => PmxModel.parse(bytes), throwsA(isA<PmxFormatException>()));
    });

    test('extra UV count above 4 throws', () {
      final bytes = Uint8List.fromList(valid);
      bytes[10] = 5; // additional UV count
      expect(() => PmxModel.parse(bytes), throwsA(isA<PmxFormatException>()));
    });

    test('globals count below 8 throws', () {
      final bytes = Uint8List.fromList(valid);
      bytes[8] = 4;
      expect(() => PmxModel.parse(bytes), throwsA(isA<PmxFormatException>()));
    });
  });

  group('trailing data', () {
    test('trailing bytes throw', () {
      final bytes = Uint8List.fromList([...valid, 0]);
      expect(() => PmxModel.parse(bytes), throwsA(isA<PmxFormatException>()));
    });
  });

  group('version gating', () {
    PmxModel buildWith({double? version, VertexDeform? deform}) {
      final base = buildSampleModel();
      return PmxModel(
        header: PmxHeader(
          version: version ?? base.header.version,
          globals: base.globals,
        ),
        name: base.name,
        englishName: base.englishName,
        comment: base.comment,
        englishComment: base.englishComment,
        vertices: deform == null
            ? base.vertices
            : [
                PmxVertex(
                  position: base.vertices[0].position,
                  normal: base.vertices[0].normal,
                  uv: base.vertices[0].uv,
                  additionalUvs: base.vertices[0].additionalUvs,
                  deform: deform,
                  edgeScale: base.vertices[0].edgeScale,
                ),
                ...base.vertices.skip(1),
              ],
        faces: base.faces,
        textures: base.textures,
        materials: base.materials,
        bones: base.bones,
        morphs: base.morphs,
        displayFrames: base.displayFrames,
        rigidBodies: base.rigidBodies,
        joints: base.joints,
      );
    }

    test('QDEF in a 2.0 file throws', () {
      final model = buildWith(
        deform: Qdef([0, 1, 2, 3], [0.25, 0.25, 0.25, 0.25]),
      );
      expect(
        () => PmxModel.parse(model.toBytes()),
        throwsA(isA<PmxFormatException>()),
      );
    });

    test('unknown deform type byte throws', () {
      final bytes = Uint8List.fromList(valid);
      // The first vertex deform byte sits after the model-info texts;
      // locate it via the known vertex layout instead of hardcoding.
      final reader = PmxReader(bytes);
      PmxHeader.read(reader);
      final encoding = PmxTextEncoding.utf16le;
      for (var i = 0; i < 4; i++) {
        reader.readText(encoding);
      }
      reader.readInt32(); // vertex count
      reader.skip(12 + 12 + 8 + 16); // pos, normal, uv, 1 extra vec4
      bytes[reader.offset] = 99;
      expect(() => PmxModel.parse(bytes), throwsA(isA<PmxFormatException>()));
    });
  });

  group('absurd counts', () {
    test('huge vertex count throws instead of allocating', () {
      final bytes = Uint8List.fromList(valid);
      final reader = PmxReader(bytes);
      PmxHeader.read(reader);
      final encoding = PmxTextEncoding.utf16le;
      for (var i = 0; i < 4; i++) {
        reader.readText(encoding);
      }
      bytes.buffer.asByteData().setInt32(
        reader.offset,
        0x7FFFFFFF,
        Endian.little,
      );
      expect(() => PmxModel.parse(bytes), throwsA(isA<PmxFormatException>()));
    });

    test('face count not divisible by 3 throws', () {
      final model = buildSampleModel();
      final bad = PmxModel(
        header: model.header,
        name: model.name,
        englishName: model.englishName,
        comment: model.comment,
        englishComment: model.englishComment,
        vertices: model.vertices,
        faces: model.faces,
        textures: model.textures,
        materials: model.materials,
        bones: model.bones,
        morphs: model.morphs,
        displayFrames: model.displayFrames,
        rigidBodies: model.rigidBodies,
        joints: model.joints,
      );
      final bytes = bad.toBytes();
      // Bump the face index count by 1 (3k -> 3k+1).
      final reader = PmxReader(bytes);
      PmxHeader.read(reader);
      final encoding = model.globals.textEncoding;
      for (var i = 0; i < 4; i++) {
        reader.readText(encoding);
      }
      reader.readInt32(); // vertex count
      // Skip every vertex: pos/normal/uv/extras/deform/edge per vertex.
      for (final vertex in model.vertices) {
        reader.skip(12 + 12 + 8);
        for (var i = 0; i < model.globals.additionalUvCount; i++) {
          reader.skip(16);
        }
        final deform = vertex.deform;
        reader.skip(1); // type byte
        if (deform is Bdef1) {
          reader.skip(model.globals.boneIndexSize);
        } else if (deform is Bdef2) {
          reader.skip(model.globals.boneIndexSize * 2 + 4);
        } else if (deform is Bdef4 || deform is Qdef) {
          reader.skip(model.globals.boneIndexSize * 4 + 16);
        } else if (deform is Sdef) {
          reader.skip(model.globals.boneIndexSize * 2 + 4 + 36);
        }
        reader.skip(4); // edge scale
      }
      final data = bytes.buffer.asByteData();
      final count = data.getInt32(reader.offset, Endian.little);
      data.setInt32(reader.offset, count + 1, Endian.little);
      expect(() => PmxModel.parse(bytes), throwsA(isA<PmxFormatException>()));
    });
  });
}
