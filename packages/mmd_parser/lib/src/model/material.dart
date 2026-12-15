import '../reader.dart';
import '../writer.dart';
import 'header.dart';
import 'vectors.dart';

/// A PMX material.
class PmxMaterial {
  const PmxMaterial({
    required this.name,
    required this.englishName,
    required this.diffuse,
    required this.specular,
    required this.specularStrength,
    required this.ambient,
    required this.flags,
    required this.edgeColor,
    required this.edgeScale,
    required this.textureIndex,
    required this.environmentIndex,
    required this.environmentBlendMode,
    required this.toonReference,
    required this.toonValue,
    required this.metadata,
    required this.surfaceCount,
  });

  final String name;
  final String englishName;

  /// RGBA diffuse colour.
  final Vec4 diffuse;

  /// RGB specular colour.
  final Vec3 specular;

  /// Size of the specular highlight.
  final double specularStrength;

  /// RGB ambient colour.
  final Vec3 ambient;

  /// Raw drawing flags byte. Bits: 0 no-cull, 1 ground shadow,
  /// 2 draw shadow, 3 receive shadow, 4 has edge,
  /// 5 vertex colour (2.1), 6 point drawing (2.1), 7 line drawing (2.1).
  final int flags;

  /// RGBA pencil-outline edge colour.
  final Vec4 edgeColor;

  /// Pencil-outline scale (1.0 ≈ 1 pixel).
  final double edgeScale;

  /// Index into the texture table, or −1 for none.
  final int textureIndex;

  /// Environment/sphere texture index, or −1 for none.
  final int environmentIndex;

  /// 0 = disabled, 1 = multiply, 2 = additive, 3 = use additional UV 1.
  final int environmentBlendMode;

  /// 0 = toon is a texture index, 1 = internal toon texture byte.
  final int toonReference;

  /// Texture index ([toonReference] 0) or internal toon number ([toonReference] 1).
  final int toonValue;

  final String metadata;

  /// Number of face indices (a multiple of 3) this material covers.
  final int surfaceCount;

  static PmxMaterial read(PmxReader reader, PmxGlobals globals) {
    final encoding = globals.textEncoding;
    final name = reader.readText(encoding);
    final englishName = reader.readText(encoding);
    final diffuse = reader.readVec4();
    final specular = reader.readVec3();
    final specularStrength = reader.readFloat32();
    final ambient = reader.readVec3();
    final flags = reader.readByte();
    final edgeColor = reader.readVec4();
    final edgeScale = reader.readFloat32();
    final textureIndex = reader.readIndex(
      globals.textureIndexSize,
      signed: true,
      what: 'texture',
    );
    final environmentIndex = reader.readIndex(
      globals.textureIndexSize,
      signed: true,
      what: 'texture',
    );
    final environmentBlendMode = reader.readByte();
    final toonReference = reader.readByte();
    final toonValue = toonReference == 1
        ? reader.readByte()
        : reader.readIndex(
            globals.textureIndexSize,
            signed: true,
            what: 'texture',
          );
    final metadata = reader.readText(encoding);
    final surfaceCount = reader.readInt32();
    return PmxMaterial(
      name: name,
      englishName: englishName,
      diffuse: diffuse,
      specular: specular,
      specularStrength: specularStrength,
      ambient: ambient,
      flags: flags,
      edgeColor: edgeColor,
      edgeScale: edgeScale,
      textureIndex: textureIndex,
      environmentIndex: environmentIndex,
      environmentBlendMode: environmentBlendMode,
      toonReference: toonReference,
      toonValue: toonValue,
      metadata: metadata,
      surfaceCount: surfaceCount,
    );
  }

  void write(PmxWriter writer, PmxGlobals globals) {
    final encoding = globals.textEncoding;
    writer.writeText(name, encoding);
    writer.writeText(englishName, encoding);
    writer.writeVec4(diffuse);
    writer.writeVec3(specular);
    writer.writeFloat32(specularStrength);
    writer.writeVec3(ambient);
    writer.writeByte(flags);
    writer.writeVec4(edgeColor);
    writer.writeFloat32(edgeScale);
    writer.writeIndex(
      globals.textureIndexSize,
      textureIndex,
      signed: true,
      what: 'texture',
    );
    writer.writeIndex(
      globals.textureIndexSize,
      environmentIndex,
      signed: true,
      what: 'texture',
    );
    writer.writeByte(environmentBlendMode);
    writer.writeByte(toonReference);
    if (toonReference == 1) {
      writer.writeByte(toonValue);
    } else {
      writer.writeIndex(
        globals.textureIndexSize,
        toonValue,
        signed: true,
        what: 'texture',
      );
    }
    writer.writeText(metadata, encoding);
    writer.writeInt32(surfaceCount);
  }

  @override
  bool operator ==(Object other) =>
      other is PmxMaterial &&
      other.name == name &&
      other.englishName == englishName &&
      other.diffuse == diffuse &&
      other.specular == specular &&
      other.specularStrength == specularStrength &&
      other.ambient == ambient &&
      other.flags == flags &&
      other.edgeColor == edgeColor &&
      other.edgeScale == edgeScale &&
      other.textureIndex == textureIndex &&
      other.environmentIndex == environmentIndex &&
      other.environmentBlendMode == environmentBlendMode &&
      other.toonReference == toonReference &&
      other.toonValue == toonValue &&
      other.metadata == metadata &&
      other.surfaceCount == surfaceCount;

  @override
  int get hashCode => Object.hashAll([
    PmxMaterial,
    name,
    englishName,
    diffuse,
    specular,
    specularStrength,
    ambient,
    flags,
    edgeColor,
    edgeScale,
    textureIndex,
    environmentIndex,
    environmentBlendMode,
    toonReference,
    toonValue,
    metadata,
    surfaceCount,
  ]);

  @override
  String toString() =>
      'PmxMaterial(name: $name, englishName: $englishName, diffuse: $diffuse, '
      'surfaceCount: $surfaceCount)';
}
