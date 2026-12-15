import '../errors.dart';
import '../reader.dart';
import '../writer.dart';
import 'header.dart';
import 'vectors.dart';

/// Bit flags stored with each bone (raw 16-bit value).
abstract final class PmxBoneFlags {
  /// Tail position is a bone index instead of a vec3 offset.
  static const int indexedTailPosition = 0x0001;

  static const int rotatable = 0x0002;
  static const int translatable = 0x0004;
  static const int visible = 0x0008;
  static const int enabled = 0x0010;
  static const int ik = 0x0020;

  /// Grant is applied in the parent's local space (both inherit flags unset).
  static const int localGrant = 0x0080;

  static const int inheritRotation = 0x0100;
  static const int inheritTranslation = 0x0200;
  static const int fixedAxis = 0x0400;
  static const int localAxis = 0x0800;
  static const int physicsAfterDeform = 0x1000;
  static const int externalParentDeform = 0x2000;

  static bool has(int flags, int bit) => flags & bit != 0;
}

/// One link of a bone's IK chain.
class PmxIkLink {
  const PmxIkLink({
    required this.boneIndex,
    required this.hasAngleLimits,
    this.lowerLimit,
    this.upperLimit,
  });

  final int boneIndex;
  final bool hasAngleLimits;

  /// Lower angle limits (radians); present only when [hasAngleLimits].
  final Vec3? lowerLimit;

  /// Upper angle limits (radians); present only when [hasAngleLimits].
  final Vec3? upperLimit;

  static PmxIkLink read(PmxReader reader, PmxGlobals globals) {
    final boneIndex = reader.readIndex(
      globals.boneIndexSize,
      signed: true,
      what: 'bone',
    );
    final limitOffset = reader.offset;
    final limitByte = reader.readByte();
    if (limitByte != 0 && limitByte != 1) {
      throw PmxFormatException(
        'Invalid IK link angle-limit flag: $limitByte (expected 0 or 1)',
        offset: limitOffset,
        section: 'bones',
      );
    }
    final hasLimits = limitByte == 1;
    return PmxIkLink(
      boneIndex: boneIndex,
      hasAngleLimits: hasLimits,
      lowerLimit: hasLimits ? reader.readVec3() : null,
      upperLimit: hasLimits ? reader.readVec3() : null,
    );
  }

  void write(PmxWriter writer, PmxGlobals globals) {
    writer.writeIndex(
      globals.boneIndexSize,
      boneIndex,
      signed: true,
      what: 'bone',
    );
    writer.writeByte(hasAngleLimits ? 1 : 0);
    if (hasAngleLimits) {
      writer.writeVec3(lowerLimit!);
      writer.writeVec3(upperLimit!);
    }
  }

  @override
  bool operator ==(Object other) =>
      other is PmxIkLink &&
      other.boneIndex == boneIndex &&
      other.hasAngleLimits == hasAngleLimits &&
      other.lowerLimit == lowerLimit &&
      other.upperLimit == upperLimit;

  @override
  int get hashCode =>
      Object.hash(PmxIkLink, boneIndex, hasAngleLimits, lowerLimit, upperLimit);

  @override
  String toString() =>
      'PmxIkLink(bone: $boneIndex, limits: $lowerLimit..$upperLimit)';
}

/// IK data for a bone; present only when the IK flag is set.
class PmxIk {
  PmxIk({
    required this.targetBoneIndex,
    required this.loopCount,
    required this.limitRadians,
    required List<PmxIkLink> links,
  }) : links = List.unmodifiable(links);

  final int targetBoneIndex;
  final int loopCount;

  /// Angle limit per IK iteration, in radians.
  final double limitRadians;

  final List<PmxIkLink> links;

  static PmxIk read(PmxReader reader, PmxGlobals globals) {
    final target = reader.readIndex(
      globals.boneIndexSize,
      signed: true,
      what: 'bone',
    );
    final loopCount = reader.readInt32();
    final limitRadians = reader.readFloat32();
    final linkCount = reader.readCount('IK links');
    return PmxIk(
      targetBoneIndex: target,
      loopCount: loopCount,
      limitRadians: limitRadians,
      links: [
        for (var i = 0; i < linkCount; i++) PmxIkLink.read(reader, globals),
      ],
    );
  }

  void write(PmxWriter writer, PmxGlobals globals) {
    writer.writeIndex(
      globals.boneIndexSize,
      targetBoneIndex,
      signed: true,
      what: 'bone',
    );
    writer.writeInt32(loopCount);
    writer.writeFloat32(limitRadians);
    writer.writeInt32(links.length);
    for (final link in links) {
      link.write(writer, globals);
    }
  }

  @override
  bool operator ==(Object other) =>
      other is PmxIk &&
      other.targetBoneIndex == targetBoneIndex &&
      other.loopCount == loopCount &&
      other.limitRadians == limitRadians &&
      _listEquals(other.links, links);

  @override
  int get hashCode => Object.hash(
    PmxIk,
    targetBoneIndex,
    loopCount,
    limitRadians,
    Object.hashAll(links),
  );

  @override
  String toString() =>
      'PmxIk(target: $targetBoneIndex, links: ${links.length})';
}

/// A PMX bone. Conditional fields are present exactly when their
/// flag bit is set; the flag word itself is preserved verbatim.
class PmxBone {
  PmxBone({
    required this.name,
    required this.englishName,
    required this.position,
    required this.parentBoneIndex,
    required this.layer,
    required this.flags,
    this.tailBoneIndex,
    this.tailOffset,
    this.inheritParentBoneIndex,
    this.inheritRatio,
    this.fixedAxis,
    this.localAxisX,
    this.localAxisZ,
    this.externalParentBoneIndex,
    this.ik,
  });

  final String name;
  final String englishName;
  final Vec3 position;

  /// Parent bone index, or −1 for a root bone.
  final int parentBoneIndex;

  /// Deformation hierarchy layer.
  final int layer;

  /// Raw 16-bit flag word; see [PmxBoneFlags].
  final int flags;

  /// Tail bone index; present when [PmxBoneFlags.indexedTailPosition] is set.
  final int? tailBoneIndex;

  /// Tail offset; present when [PmxBoneFlags.indexedTailPosition] is clear.
  final Vec3? tailOffset;

  /// Inherit parent bone; present when either inherit flag is set.
  final int? inheritParentBoneIndex;
  final double? inheritRatio;

  /// Fixed-axis direction; present when [PmxBoneFlags.fixedAxis] is set.
  final Vec3? fixedAxis;

  /// Local-space axes; present when [PmxBoneFlags.localAxis] is set.
  final Vec3? localAxisX;
  final Vec3? localAxisZ;

  /// External parent bone index; always stored as int32 on disk.
  /// Present when [PmxBoneFlags.externalParentDeform] is set.
  final int? externalParentBoneIndex;

  /// IK data; present when [PmxBoneFlags.ik] is set.
  final PmxIk? ik;

  static PmxBone read(PmxReader reader, PmxGlobals globals) {
    final encoding = globals.textEncoding;
    final name = reader.readText(encoding);
    final englishName = reader.readText(encoding);
    final position = reader.readVec3();
    final parentBoneIndex = reader.readIndex(
      globals.boneIndexSize,
      signed: true,
      what: 'bone',
    );
    final layer = reader.readInt32();
    final flags = reader.readUint16();

    final int? tailBoneIndex;
    final Vec3? tailOffset;
    if (PmxBoneFlags.has(flags, PmxBoneFlags.indexedTailPosition)) {
      tailBoneIndex = reader.readIndex(
        globals.boneIndexSize,
        signed: true,
        what: 'bone',
      );
      tailOffset = null;
    } else {
      tailBoneIndex = null;
      tailOffset = reader.readVec3();
    }

    int? inheritParent;
    double? inheritRatio;
    if (PmxBoneFlags.has(flags, PmxBoneFlags.inheritRotation) ||
        PmxBoneFlags.has(flags, PmxBoneFlags.inheritTranslation)) {
      inheritParent = reader.readIndex(
        globals.boneIndexSize,
        signed: true,
        what: 'bone',
      );
      inheritRatio = reader.readFloat32();
    }

    final fixedAxis = PmxBoneFlags.has(flags, PmxBoneFlags.fixedAxis)
        ? reader.readVec3()
        : null;

    Vec3? localX;
    Vec3? localZ;
    if (PmxBoneFlags.has(flags, PmxBoneFlags.localAxis)) {
      localX = reader.readVec3();
      localZ = reader.readVec3();
    }

    int? externalParent;
    if (PmxBoneFlags.has(flags, PmxBoneFlags.externalParentDeform)) {
      // Always int32 on disk, regardless of the bone index size.
      externalParent = reader.readInt32();
    }

    final ik = PmxBoneFlags.has(flags, PmxBoneFlags.ik)
        ? PmxIk.read(reader, globals)
        : null;

    return PmxBone(
      name: name,
      englishName: englishName,
      position: position,
      parentBoneIndex: parentBoneIndex,
      layer: layer,
      flags: flags,
      tailBoneIndex: tailBoneIndex,
      tailOffset: tailOffset,
      inheritParentBoneIndex: inheritParent,
      inheritRatio: inheritRatio,
      fixedAxis: fixedAxis,
      localAxisX: localX,
      localAxisZ: localZ,
      externalParentBoneIndex: externalParent,
      ik: ik,
    );
  }

  void write(PmxWriter writer, PmxGlobals globals) {
    final encoding = globals.textEncoding;
    writer.writeText(name, encoding);
    writer.writeText(englishName, encoding);
    writer.writeVec3(position);
    writer.writeIndex(
      globals.boneIndexSize,
      parentBoneIndex,
      signed: true,
      what: 'bone',
    );
    writer.writeInt32(layer);
    writer.writeUint16(flags);

    if (PmxBoneFlags.has(flags, PmxBoneFlags.indexedTailPosition)) {
      writer.writeIndex(
        globals.boneIndexSize,
        tailBoneIndex!,
        signed: true,
        what: 'bone',
      );
    } else {
      writer.writeVec3(tailOffset!);
    }

    if (inheritParentBoneIndex != null) {
      writer.writeIndex(
        globals.boneIndexSize,
        inheritParentBoneIndex!,
        signed: true,
        what: 'bone',
      );
      writer.writeFloat32(inheritRatio!);
    }

    if (fixedAxis != null) writer.writeVec3(fixedAxis!);

    if (localAxisX != null) {
      writer.writeVec3(localAxisX!);
      writer.writeVec3(localAxisZ!);
    }

    if (externalParentBoneIndex != null) {
      writer.writeInt32(externalParentBoneIndex!);
    }

    ik?.write(writer, globals);
  }

  @override
  bool operator ==(Object other) =>
      other is PmxBone &&
      other.name == name &&
      other.englishName == englishName &&
      other.position == position &&
      other.parentBoneIndex == parentBoneIndex &&
      other.layer == layer &&
      other.flags == flags &&
      other.tailBoneIndex == tailBoneIndex &&
      other.tailOffset == tailOffset &&
      other.inheritParentBoneIndex == inheritParentBoneIndex &&
      other.inheritRatio == inheritRatio &&
      other.fixedAxis == fixedAxis &&
      other.localAxisX == localAxisX &&
      other.localAxisZ == localAxisZ &&
      other.externalParentBoneIndex == externalParentBoneIndex &&
      other.ik == ik;

  @override
  int get hashCode => Object.hashAll([
    PmxBone,
    name,
    englishName,
    position,
    parentBoneIndex,
    layer,
    flags,
    tailBoneIndex,
    tailOffset,
    inheritParentBoneIndex,
    inheritRatio,
    fixedAxis,
    localAxisX,
    localAxisZ,
    externalParentBoneIndex,
    ik,
  ]);

  @override
  String toString() =>
      'PmxBone(name: $name, parent: $parentBoneIndex, layer: $layer)';
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
