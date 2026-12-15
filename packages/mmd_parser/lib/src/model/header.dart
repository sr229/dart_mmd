import 'dart:typed_data';

import '../reader.dart';
import '../text_codec.dart';
import '../writer.dart';
import '../errors.dart';

/// PMX file header: signature, version, and the 8 global settings
/// that determine index sizes and text encoding for the whole file.
class PmxHeader {
  const PmxHeader({required this.version, required this.globals});

  /// PMX format version as stored (2.0 or 2.1).
  final double version;

  final PmxGlobals globals;

  bool get isVersion21 => version >= 2.1;

  static double? _snapVersion(double raw) {
    if ((raw - 2.0).abs() < 1e-4) return 2.0;
    if ((raw - 2.1).abs() < 1e-4) return 2.1;
    return null;
  }

  static PmxHeader read(PmxReader reader) {
    reader.section = 'header';
    final signature = reader.readBytes(4);
    const expected = [0x50, 0x4D, 0x58, 0x20]; // "PMX "
    for (var i = 0; i < 4; i++) {
      if (signature[i] != expected[i]) {
        throw PmxFormatException(
          'Invalid PMX signature (expected "PMX ")',
          offset: 0,
          section: 'header',
        );
      }
    }
    final rawVersion = reader.readFloat32();
    // 2.1 is not exactly representable in float32, so compare
    // tolerantly and snap to the canonical value (written back
    // out on serialization).
    final version = _snapVersion(rawVersion);
    if (version == null) {
      throw PmxFormatException(
        'Unsupported PMX version: $rawVersion (expected 2.0 or 2.1)',
        offset: 4,
        section: 'header',
      );
    }
    final globalCount = reader.readByte();
    if (globalCount < 8) {
      throw PmxFormatException(
        'PMX globals count $globalCount is less than the required 8',
        offset: 9,
        section: 'header',
      );
    }
    final globals = PmxGlobals.read(reader);
    // Skip any future globals beyond the 8 defined by PMX 2.0/2.1.
    reader.skip(globalCount - 8);
    return PmxHeader(version: version, globals: globals);
  }

  void write(PmxWriter writer) {
    writer.writeBytes(Uint8List.fromList(const [0x50, 0x4D, 0x58, 0x20]));
    writer.writeFloat32(version);
    writer.writeByte(8);
    globals.write(writer);
  }

  @override
  bool operator ==(Object other) =>
      other is PmxHeader &&
      other.version == version &&
      other.globals == globals;

  @override
  int get hashCode => Object.hash(PmxHeader, version, globals);

  @override
  String toString() => 'PmxHeader(version: $version, globals: $globals)';
}

/// The 8 header globals. Index sizes are always 1, 2, or 4.
class PmxGlobals {
  const PmxGlobals({
    required this.textEncoding,
    required this.additionalUvCount,
    required this.vertexIndexSize,
    required this.textureIndexSize,
    required this.materialIndexSize,
    required this.boneIndexSize,
    required this.morphIndexSize,
    required this.rigidBodyIndexSize,
  });

  final PmxTextEncoding textEncoding;

  /// Number of extra vec4 values per vertex (0–4).
  final int additionalUvCount;
  final int vertexIndexSize;
  final int textureIndexSize;
  final int materialIndexSize;
  final int boneIndexSize;
  final int morphIndexSize;
  final int rigidBodyIndexSize;

  static PmxGlobals read(PmxReader reader) {
    final encodingId = reader.readByte();
    final textEncoding = PmxTextEncoding.fromId(
      encodingId,
      offset: reader.offset - 1,
      section: 'header',
    );
    final additionalUvCount = reader.readByte();
    if (additionalUvCount > 4) {
      throw PmxFormatException(
        'Invalid additional UV count: $additionalUvCount (expected 0–4)',
        offset: reader.offset - 1,
        section: 'header',
      );
    }
    int readIndexSize(String name) {
      final sizeOffset = reader.offset;
      final size = reader.readByte();
      if (size != 1 && size != 2 && size != 4) {
        throw PmxFormatException(
          'Invalid $name index size: $size (expected 1, 2, or 4)',
          offset: sizeOffset,
          section: 'header',
        );
      }
      return size;
    }

    return PmxGlobals(
      textEncoding: textEncoding,
      additionalUvCount: additionalUvCount,
      vertexIndexSize: readIndexSize('vertex'),
      textureIndexSize: readIndexSize('texture'),
      materialIndexSize: readIndexSize('material'),
      boneIndexSize: readIndexSize('bone'),
      morphIndexSize: readIndexSize('morph'),
      rigidBodyIndexSize: readIndexSize('rigid body'),
    );
  }

  void write(PmxWriter writer) {
    writer.writeByte(textEncoding.id);
    writer.writeByte(additionalUvCount);
    writer.writeByte(vertexIndexSize);
    writer.writeByte(textureIndexSize);
    writer.writeByte(materialIndexSize);
    writer.writeByte(boneIndexSize);
    writer.writeByte(morphIndexSize);
    writer.writeByte(rigidBodyIndexSize);
  }

  @override
  bool operator ==(Object other) =>
      other is PmxGlobals &&
      other.textEncoding == textEncoding &&
      other.additionalUvCount == additionalUvCount &&
      other.vertexIndexSize == vertexIndexSize &&
      other.textureIndexSize == textureIndexSize &&
      other.materialIndexSize == materialIndexSize &&
      other.boneIndexSize == boneIndexSize &&
      other.morphIndexSize == morphIndexSize &&
      other.rigidBodyIndexSize == rigidBodyIndexSize;

  @override
  int get hashCode => Object.hashAll([
    PmxGlobals,
    textEncoding,
    additionalUvCount,
    vertexIndexSize,
    textureIndexSize,
    materialIndexSize,
    boneIndexSize,
    morphIndexSize,
    rigidBodyIndexSize,
  ]);

  @override
  String toString() =>
      'PmxGlobals(encoding: $textEncoding, additionalUVs: $additionalUvCount, '
      'vertex: $vertexIndexSize, texture: $textureIndexSize, '
      'material: $materialIndexSize, bone: $boneIndexSize, '
      'morph: $morphIndexSize, rigidBody: $rigidBodyIndexSize)';
}
