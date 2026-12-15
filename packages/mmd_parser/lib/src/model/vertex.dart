import '../errors.dart';
import '../reader.dart';
import '../writer.dart';
import 'header.dart';
import 'vectors.dart';

/// How a vertex's position is blended between bones.
sealed class VertexDeform {
  const VertexDeform();

  /// On-disk deform type byte (0–4).
  int get typeByte;

  static VertexDeform read(
    PmxReader reader,
    PmxGlobals globals, {
    required bool isVersion21,
  }) {
    final typeOffset = reader.offset;
    final type = reader.readByte();
    int bone() =>
        reader.readIndex(globals.boneIndexSize, signed: true, what: 'bone');
    switch (type) {
      case 0:
        return Bdef1(bone());
      case 1:
        final bone1 = bone();
        final bone2 = bone();
        final weight = reader.readFloat32();
        return Bdef2(bone1, bone2, weight);
      case 2:
        final bones = [bone(), bone(), bone(), bone()];
        final weights = [for (var i = 0; i < 4; i++) reader.readFloat32()];
        return Bdef4(bones, weights);
      case 3:
        final bone1 = bone();
        final bone2 = bone();
        final weight = reader.readFloat32();
        final c = reader.readVec3();
        final r0 = reader.readVec3();
        final r1 = reader.readVec3();
        return Sdef(bone1, bone2, weight, c, r0, r1);
      case 4:
        if (!isVersion21) {
          throw PmxFormatException(
            'QDEF vertex deform requires PMX 2.1',
            offset: typeOffset,
            section: 'vertices',
          );
        }
        final bones = [bone(), bone(), bone(), bone()];
        final weights = [for (var i = 0; i < 4; i++) reader.readFloat32()];
        return Qdef(bones, weights);
      default:
        throw PmxFormatException(
          'Unknown vertex deform type: $type (expected 0–4)',
          offset: typeOffset,
          section: 'vertices',
        );
    }
  }

  void write(PmxWriter writer, PmxGlobals globals);

  void writeBone(PmxWriter writer, PmxGlobals globals, int boneIndex) {
    writer.writeIndex(
      globals.boneIndexSize,
      boneIndex,
      signed: true,
      what: 'bone',
    );
  }
}

/// Weight 1.0 to a single bone.
class Bdef1 extends VertexDeform {
  const Bdef1(this.boneIndex);

  final int boneIndex;

  @override
  int get typeByte => 0;

  @override
  void write(PmxWriter writer, PmxGlobals globals) {
    writer.writeByte(typeByte);
    writeBone(writer, globals, boneIndex);
  }

  @override
  bool operator ==(Object other) =>
      other is Bdef1 && other.boneIndex == boneIndex;

  @override
  int get hashCode => Object.hash(Bdef1, boneIndex);

  @override
  String toString() => 'Bdef1($boneIndex)';
}

/// Blend of two bones; bone 2's weight is `1 - weight`.
class Bdef2 extends VertexDeform {
  const Bdef2(this.bone1, this.bone2, this.weight);

  final int bone1;
  final int bone2;
  final double weight;

  @override
  int get typeByte => 1;

  @override
  void write(PmxWriter writer, PmxGlobals globals) {
    writer.writeByte(typeByte);
    writeBone(writer, globals, bone1);
    writeBone(writer, globals, bone2);
    writer.writeFloat32(weight);
  }

  @override
  bool operator ==(Object other) =>
      other is Bdef2 &&
      other.bone1 == bone1 &&
      other.bone2 == bone2 &&
      other.weight == weight;

  @override
  int get hashCode => Object.hash(Bdef2, bone1, bone2, weight);

  @override
  String toString() => 'Bdef2($bone1, $bone2, $weight)';
}

/// Blend of up to four bones with individual weights.
class Bdef4 extends VertexDeform {
  Bdef4(List<int> boneIndices, List<double> weights)
    : boneIndices = List.unmodifiable(boneIndices),
      weights = List.unmodifiable(weights) {
    if (boneIndices.length != 4 || weights.length != 4) {
      throw ArgumentError(
        'Bdef4 requires exactly 4 bone indices and 4 weights',
      );
    }
  }

  final List<int> boneIndices;
  final List<double> weights;

  @override
  int get typeByte => 2;

  @override
  void write(PmxWriter writer, PmxGlobals globals) {
    writer.writeByte(typeByte);
    for (final bone in boneIndices) {
      writeBone(writer, globals, bone);
    }
    for (final weight in weights) {
      writer.writeFloat32(weight);
    }
  }

  @override
  bool operator ==(Object other) =>
      other is Bdef4 &&
      _listEquals(other.boneIndices, boneIndices) &&
      _listEquals(other.weights, weights);

  @override
  int get hashCode =>
      Object.hash(Bdef4, Object.hashAll(boneIndices), Object.hashAll(weights));

  @override
  String toString() => 'Bdef4($boneIndices, $weights)';
}

/// Spherical deform (SDEF): two bones plus C/R0/R1 control vectors.
/// Evaluation is application-defined; values are preserved verbatim.
class Sdef extends VertexDeform {
  const Sdef(
    this.bone1,
    this.bone2,
    this.weight,
    this.center,
    this.r0,
    this.r1,
  );

  final int bone1;
  final int bone2;
  final double weight;
  final Vec3 center;
  final Vec3 r0;
  final Vec3 r1;

  @override
  int get typeByte => 3;

  @override
  void write(PmxWriter writer, PmxGlobals globals) {
    writer.writeByte(typeByte);
    writeBone(writer, globals, bone1);
    writeBone(writer, globals, bone2);
    writer.writeFloat32(weight);
    writer.writeVec3(center);
    writer.writeVec3(r0);
    writer.writeVec3(r1);
  }

  @override
  bool operator ==(Object other) =>
      other is Sdef &&
      other.bone1 == bone1 &&
      other.bone2 == bone2 &&
      other.weight == weight &&
      other.center == center &&
      other.r0 == r0 &&
      other.r1 == r1;

  @override
  int get hashCode => Object.hash(Sdef, bone1, bone2, weight, center, r0, r1);

  @override
  String toString() => 'Sdef($bone1, $bone2, $weight, $center, $r0, $r1)';
}

/// Dual-quaternion deform (PMX 2.1 only). Same on-disk layout as [Bdef4].
class Qdef extends VertexDeform {
  Qdef(List<int> boneIndices, List<double> weights)
    : boneIndices = List.unmodifiable(boneIndices),
      weights = List.unmodifiable(weights) {
    if (boneIndices.length != 4 || weights.length != 4) {
      throw ArgumentError('Qdef requires exactly 4 bone indices and 4 weights');
    }
  }

  final List<int> boneIndices;
  final List<double> weights;

  @override
  int get typeByte => 4;

  @override
  void write(PmxWriter writer, PmxGlobals globals) {
    writer.writeByte(typeByte);
    for (final bone in boneIndices) {
      writeBone(writer, globals, bone);
    }
    for (final weight in weights) {
      writer.writeFloat32(weight);
    }
  }

  @override
  bool operator ==(Object other) =>
      other is Qdef &&
      _listEquals(other.boneIndices, boneIndices) &&
      _listEquals(other.weights, weights);

  @override
  int get hashCode =>
      Object.hash(Qdef, Object.hashAll(boneIndices), Object.hashAll(weights));

  @override
  String toString() => 'Qdef($boneIndices, $weights)';
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// A single PMX vertex.
class PmxVertex {
  PmxVertex({
    required this.position,
    required this.normal,
    required this.uv,
    required List<Vec4> additionalUvs,
    required this.deform,
    required this.edgeScale,
  }) : additionalUvs = List.unmodifiable(additionalUvs);

  final Vec3 position;
  final Vec3 normal;
  final Vec2 uv;

  /// Extra vec4 payloads; length equals the header's additional UV count.
  final List<Vec4> additionalUvs;

  final VertexDeform deform;

  /// Pencil-outline scale (1.0 ≈ 1 pixel).
  final double edgeScale;

  static PmxVertex read(
    PmxReader reader,
    PmxGlobals globals, {
    required bool isVersion21,
  }) {
    final position = reader.readVec3();
    final normal = reader.readVec3();
    final uv = reader.readVec2();
    final additionalUvs = [
      for (var i = 0; i < globals.additionalUvCount; i++) reader.readVec4(),
    ];
    final deform = VertexDeform.read(reader, globals, isVersion21: isVersion21);
    final edgeScale = reader.readFloat32();
    return PmxVertex(
      position: position,
      normal: normal,
      uv: uv,
      additionalUvs: additionalUvs,
      deform: deform,
      edgeScale: edgeScale,
    );
  }

  void write(PmxWriter writer, PmxGlobals globals) {
    writer.writeVec3(position);
    writer.writeVec3(normal);
    writer.writeVec2(uv);
    if (additionalUvs.length != globals.additionalUvCount) {
      throw ArgumentError(
        'Vertex has ${additionalUvs.length} additional UVs but the header '
        'declares ${globals.additionalUvCount}',
      );
    }
    for (final additional in additionalUvs) {
      writer.writeVec4(additional);
    }
    deform.write(writer, globals);
    writer.writeFloat32(edgeScale);
  }

  @override
  bool operator ==(Object other) =>
      other is PmxVertex &&
      other.position == position &&
      other.normal == normal &&
      other.uv == uv &&
      _listEquals(other.additionalUvs, additionalUvs) &&
      other.deform == deform &&
      other.edgeScale == edgeScale;

  @override
  int get hashCode => Object.hash(
    PmxVertex,
    position,
    normal,
    uv,
    Object.hashAll(additionalUvs),
    deform,
    edgeScale,
  );

  @override
  String toString() =>
      'PmxVertex(position: $position, normal: $normal, uv: $uv, '
      'additionalUvs: $additionalUvs, deform: $deform, edgeScale: $edgeScale)';
}
