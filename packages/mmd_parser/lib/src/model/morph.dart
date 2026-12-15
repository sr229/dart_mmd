import '../errors.dart';
import '../reader.dart';
import '../writer.dart';
import 'header.dart';
import 'vectors.dart';

/// One morph offset entry; the concrete type depends on the morph's type.
sealed class MorphOffset {
  const MorphOffset();

  /// On-disk morph type byte this offset belongs to (0–10).
  int get morphType;

  static MorphOffset read(
    PmxReader reader,
    PmxGlobals globals,
    int morphType, {
    required bool isVersion21,
  }) {
    final offset = reader.offset;
    int index(int size, String what) =>
        reader.readIndex(size, signed: true, what: what);
    return switch (morphType) {
      0 => GroupMorphOffset(
        index(globals.morphIndexSize, 'morph'),
        reader.readFloat32(),
      ),
      1 => VertexMorphOffset(
        reader.readIndex(
          globals.vertexIndexSize,
          signed: false,
          what: 'vertex',
        ),
        reader.readVec3(),
      ),
      2 => BoneMorphOffset(
        index(globals.boneIndexSize, 'bone'),
        reader.readVec3(),
        reader.readVec4(),
      ),
      >= 3 && <= 7 => UvMorphOffset(
        reader.readIndex(
          globals.vertexIndexSize,
          signed: false,
          what: 'vertex',
        ),
        reader.readVec4(),
      ),
      8 => MaterialMorphOffset(
        materialIndex: index(globals.materialIndexSize, 'material'),
        operation: reader.readByte(),
        diffuse: reader.readVec4(),
        specular: reader.readVec3(),
        specularStrength: reader.readFloat32(),
        ambient: reader.readVec3(),
        edgeColor: reader.readVec4(),
        edgeScale: reader.readFloat32(),
        textureTint: reader.readVec4(),
        environmentTint: reader.readVec4(),
        toonTint: reader.readVec4(),
      ),
      9 when isVersion21 => FlipMorphOffset(
        index(globals.morphIndexSize, 'morph'),
        reader.readFloat32(),
      ),
      10 when isVersion21 => ImpulseMorphOffset(
        rigidBodyIndex: index(globals.rigidBodyIndexSize, 'rigid body'),
        local: reader.readByte(),
        velocity: reader.readVec3(),
        torque: reader.readVec3(),
      ),
      _ => throw PmxFormatException(
        'Unknown morph type: $morphType (expected 0–10'
        '${isVersion21 ? '' : ', 9/10 require PMX 2.1'})',
        offset: offset,
        section: 'morphs',
      ),
    };
  }

  void write(PmxWriter writer, PmxGlobals globals);
}

/// Group morph (type 0): weighted blend of another morph.
class GroupMorphOffset extends MorphOffset {
  const GroupMorphOffset(this.morphIndex, this.influence);

  final int morphIndex;
  final double influence;

  @override
  int get morphType => 0;

  @override
  void write(PmxWriter writer, PmxGlobals globals) {
    writer.writeIndex(
      globals.morphIndexSize,
      morphIndex,
      signed: true,
      what: 'morph',
    );
    writer.writeFloat32(influence);
  }

  @override
  bool operator ==(Object other) =>
      other is GroupMorphOffset &&
      other.morphIndex == morphIndex &&
      other.influence == influence;

  @override
  int get hashCode => Object.hash(GroupMorphOffset, morphIndex, influence);

  @override
  String toString() => 'GroupMorphOffset($morphIndex, $influence)';
}

/// Vertex morph (type 1): position offset for one vertex.
class VertexMorphOffset extends MorphOffset {
  const VertexMorphOffset(this.vertexIndex, this.translation);

  final int vertexIndex;
  final Vec3 translation;

  @override
  int get morphType => 1;

  @override
  void write(PmxWriter writer, PmxGlobals globals) {
    writer.writeIndex(
      globals.vertexIndexSize,
      vertexIndex,
      signed: false,
      what: 'vertex',
    );
    writer.writeVec3(translation);
  }

  @override
  bool operator ==(Object other) =>
      other is VertexMorphOffset &&
      other.vertexIndex == vertexIndex &&
      other.translation == translation;

  @override
  int get hashCode => Object.hash(VertexMorphOffset, vertexIndex, translation);

  @override
  String toString() => 'VertexMorphOffset($vertexIndex, $translation)';
}

/// Bone morph (type 2): translation + quaternion rotation for one bone.
class BoneMorphOffset extends MorphOffset {
  const BoneMorphOffset(this.boneIndex, this.translation, this.rotation);

  final int boneIndex;
  final Vec3 translation;

  /// Quaternion (x, y, z, w).
  final Vec4 rotation;

  @override
  int get morphType => 2;

  @override
  void write(PmxWriter writer, PmxGlobals globals) {
    writer.writeIndex(
      globals.boneIndexSize,
      boneIndex,
      signed: true,
      what: 'bone',
    );
    writer.writeVec3(translation);
    writer.writeVec4(rotation);
  }

  @override
  bool operator ==(Object other) =>
      other is BoneMorphOffset &&
      other.boneIndex == boneIndex &&
      other.translation == translation &&
      other.rotation == rotation;

  @override
  int get hashCode =>
      Object.hash(BoneMorphOffset, boneIndex, translation, rotation);

  @override
  String toString() => 'BoneMorphOffset($boneIndex, $translation, $rotation)';
}

/// UV morphs (types 3–7): vec4 offset for one vertex's UV channel.
class UvMorphOffset extends MorphOffset {
  const UvMorphOffset(this.vertexIndex, this.uvOffset);

  final int vertexIndex;
  final Vec4 uvOffset;

  @override
  int get morphType => 3; // Concrete type (3–7) lives on PmxMorph.type.

  @override
  void write(PmxWriter writer, PmxGlobals globals) {
    writer.writeIndex(
      globals.vertexIndexSize,
      vertexIndex,
      signed: false,
      what: 'vertex',
    );
    writer.writeVec4(uvOffset);
  }

  @override
  bool operator ==(Object other) =>
      other is UvMorphOffset &&
      other.vertexIndex == vertexIndex &&
      other.uvOffset == uvOffset;

  @override
  int get hashCode => Object.hash(UvMorphOffset, vertexIndex, uvOffset);

  @override
  String toString() => 'UvMorphOffset($vertexIndex, $uvOffset)';
}

/// Material morph (type 8): colour coefficients for one material
/// (index −1 targets all materials).
class MaterialMorphOffset extends MorphOffset {
  const MaterialMorphOffset({
    required this.materialIndex,
    required this.operation,
    required this.diffuse,
    required this.specular,
    required this.specularStrength,
    required this.ambient,
    required this.edgeColor,
    required this.edgeScale,
    required this.textureTint,
    required this.environmentTint,
    required this.toonTint,
  });

  final int materialIndex;

  /// 0 = multiply coefficients, 1 = add.
  final int operation;

  final Vec4 diffuse;
  final Vec3 specular;
  final double specularStrength;
  final Vec3 ambient;
  final Vec4 edgeColor;
  final double edgeScale;
  final Vec4 textureTint;
  final Vec4 environmentTint;
  final Vec4 toonTint;

  @override
  int get morphType => 8;

  @override
  void write(PmxWriter writer, PmxGlobals globals) {
    writer.writeIndex(
      globals.materialIndexSize,
      materialIndex,
      signed: true,
      what: 'material',
    );
    writer.writeByte(operation);
    writer.writeVec4(diffuse);
    writer.writeVec3(specular);
    writer.writeFloat32(specularStrength);
    writer.writeVec3(ambient);
    writer.writeVec4(edgeColor);
    writer.writeFloat32(edgeScale);
    writer.writeVec4(textureTint);
    writer.writeVec4(environmentTint);
    writer.writeVec4(toonTint);
  }

  @override
  bool operator ==(Object other) =>
      other is MaterialMorphOffset &&
      other.materialIndex == materialIndex &&
      other.operation == operation &&
      other.diffuse == diffuse &&
      other.specular == specular &&
      other.specularStrength == specularStrength &&
      other.ambient == ambient &&
      other.edgeColor == edgeColor &&
      other.edgeScale == edgeScale &&
      other.textureTint == textureTint &&
      other.environmentTint == environmentTint &&
      other.toonTint == toonTint;

  @override
  int get hashCode => Object.hashAll([
    MaterialMorphOffset,
    materialIndex,
    operation,
    diffuse,
    specular,
    specularStrength,
    ambient,
    edgeColor,
    edgeScale,
    textureTint,
    environmentTint,
    toonTint,
  ]);

  @override
  String toString() =>
      'MaterialMorphOffset(material: $materialIndex, operation: $operation)';
}

/// Flip morph (type 9, PMX 2.1): same layout as a group morph.
class FlipMorphOffset extends MorphOffset {
  const FlipMorphOffset(this.morphIndex, this.influence);

  final int morphIndex;
  final double influence;

  @override
  int get morphType => 9;

  @override
  void write(PmxWriter writer, PmxGlobals globals) {
    writer.writeIndex(
      globals.morphIndexSize,
      morphIndex,
      signed: true,
      what: 'morph',
    );
    writer.writeFloat32(influence);
  }

  @override
  bool operator ==(Object other) =>
      other is FlipMorphOffset &&
      other.morphIndex == morphIndex &&
      other.influence == influence;

  @override
  int get hashCode => Object.hash(FlipMorphOffset, morphIndex, influence);

  @override
  String toString() => 'FlipMorphOffset($morphIndex, $influence)';
}

/// Impulse morph (type 10, PMX 2.1): velocity/torque impulse to a rigid body.
class ImpulseMorphOffset extends MorphOffset {
  const ImpulseMorphOffset({
    required this.rigidBodyIndex,
    required this.local,
    required this.velocity,
    required this.torque,
  });

  final int rigidBodyIndex;

  /// Raw local-flag byte, preserved verbatim.
  final int local;

  final Vec3 velocity;
  final Vec3 torque;

  @override
  int get morphType => 10;

  @override
  void write(PmxWriter writer, PmxGlobals globals) {
    writer.writeIndex(
      globals.rigidBodyIndexSize,
      rigidBodyIndex,
      signed: true,
      what: 'rigid body',
    );
    writer.writeByte(local);
    writer.writeVec3(velocity);
    writer.writeVec3(torque);
  }

  @override
  bool operator ==(Object other) =>
      other is ImpulseMorphOffset &&
      other.rigidBodyIndex == rigidBodyIndex &&
      other.local == local &&
      other.velocity == velocity &&
      other.torque == torque;

  @override
  int get hashCode =>
      Object.hash(ImpulseMorphOffset, rigidBodyIndex, local, velocity, torque);

  @override
  String toString() =>
      'ImpulseMorphOffset(rigidBody: $rigidBodyIndex, local: $local)';
}

/// A PMX morph. [type] is the raw type byte (0–10); [offsets] are
/// typed per the type's layout (see [MorphOffset]).
class PmxMorph {
  PmxMorph({
    required this.name,
    required this.englishName,
    required this.panel,
    required this.type,
    required List<MorphOffset> offsets,
  }) : offsets = List.unmodifiable(offsets);

  final String name;
  final String englishName;

  /// Operation panel: 0 system, 1 eyebrows, 2 eyes, 3 mouth, 4 other.
  final int panel;

  /// Morph type byte: 0 group, 1 vertex, 2 bone, 3–7 UV channels,
  /// 8 material, 9 flip (2.1), 10 impulse (2.1).
  final int type;

  final List<MorphOffset> offsets;

  static PmxMorph read(
    PmxReader reader,
    PmxGlobals globals, {
    required bool isVersion21,
  }) {
    final encoding = globals.textEncoding;
    final name = reader.readText(encoding);
    final englishName = reader.readText(encoding);
    final panel = reader.readByte();
    final typeOffset = reader.offset;
    final type = reader.readByte();
    if (type > 10 || (type >= 9 && !isVersion21)) {
      throw PmxFormatException(
        'Unknown morph type: $type (expected 0–10'
        '${isVersion21 ? '' : ', 9/10 require PMX 2.1'})',
        offset: typeOffset,
        section: 'morphs',
      );
    }
    final count = reader.readCount('morph offsets');
    return PmxMorph(
      name: name,
      englishName: englishName,
      panel: panel,
      type: type,
      offsets: [
        for (var i = 0; i < count; i++)
          MorphOffset.read(reader, globals, type, isVersion21: isVersion21),
      ],
    );
  }

  void write(PmxWriter writer, PmxGlobals globals) {
    final encoding = globals.textEncoding;
    writer.writeText(name, encoding);
    writer.writeText(englishName, encoding);
    writer.writeByte(panel);
    writer.writeByte(type);
    writer.writeInt32(offsets.length);
    for (final offset in offsets) {
      offset.write(writer, globals);
    }
  }

  @override
  bool operator ==(Object other) =>
      other is PmxMorph &&
      other.name == name &&
      other.englishName == englishName &&
      other.panel == panel &&
      other.type == type &&
      _listEquals(other.offsets, offsets);

  @override
  int get hashCode => Object.hash(
    PmxMorph,
    name,
    englishName,
    panel,
    type,
    Object.hashAll(offsets),
  );

  @override
  String toString() =>
      'PmxMorph(name: $name, type: $type, offsets: ${offsets.length})';
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
