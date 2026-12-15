import '../errors.dart';
import '../reader.dart';
import '../writer.dart';
import 'header.dart';
import 'vectors.dart';

/// A PMX joint connecting two rigid bodies.
///
/// All six joint types (0 Spring 6DOF through 5 Hinge) share the
/// same on-disk layout; only the Bullet constraint constructed from
/// them differs, which is an evaluation concern. Fields are
/// preserved verbatim.
class PmxJoint {
  const PmxJoint({
    required this.name,
    required this.englishName,
    required this.type,
    required this.rigidBodyIndexA,
    required this.rigidBodyIndexB,
    required this.position,
    required this.rotation,
    required this.positionLowerLimit,
    required this.positionUpperLimit,
    required this.rotationLowerLimit,
    required this.rotationUpperLimit,
    required this.positionSpring,
    required this.rotationSpring,
  });

  final String name;
  final String englishName;

  /// Joint type byte: 0 Spring 6DOF, 1 6DOF, 2 P2P, 3 ConeTwist,
  /// 4 Slider, 5 Hinge. Types 1–5 require PMX 2.1.
  final int type;

  final int rigidBodyIndexA;
  final int rigidBodyIndexB;

  final Vec3 position;

  /// Rotation angle in radians (vec3).
  final Vec3 rotation;

  final Vec3 positionLowerLimit;
  final Vec3 positionUpperLimit;
  final Vec3 rotationLowerLimit;
  final Vec3 rotationUpperLimit;
  final Vec3 positionSpring;
  final Vec3 rotationSpring;

  static PmxJoint read(
    PmxReader reader,
    PmxGlobals globals, {
    required bool isVersion21,
  }) {
    final encoding = globals.textEncoding;
    final name = reader.readText(encoding);
    final englishName = reader.readText(encoding);
    final typeOffset = reader.offset;
    final type = reader.readByte();
    if (type > 5 || (type != 0 && !isVersion21)) {
      throw PmxFormatException(
        'Unknown joint type: $type (expected 0–5'
        '${isVersion21 ? '' : ', 1–5 require PMX 2.1'})',
        offset: typeOffset,
        section: 'joints',
      );
    }
    return PmxJoint(
      name: name,
      englishName: englishName,
      type: type,
      rigidBodyIndexA: reader.readIndex(
        globals.rigidBodyIndexSize,
        signed: true,
        what: 'rigid body',
      ),
      rigidBodyIndexB: reader.readIndex(
        globals.rigidBodyIndexSize,
        signed: true,
        what: 'rigid body',
      ),
      position: reader.readVec3(),
      rotation: reader.readVec3(),
      positionLowerLimit: reader.readVec3(),
      positionUpperLimit: reader.readVec3(),
      rotationLowerLimit: reader.readVec3(),
      rotationUpperLimit: reader.readVec3(),
      positionSpring: reader.readVec3(),
      rotationSpring: reader.readVec3(),
    );
  }

  void write(PmxWriter writer, PmxGlobals globals) {
    final encoding = globals.textEncoding;
    writer.writeText(name, encoding);
    writer.writeText(englishName, encoding);
    writer.writeByte(type);
    writer.writeIndex(
      globals.rigidBodyIndexSize,
      rigidBodyIndexA,
      signed: true,
      what: 'rigid body',
    );
    writer.writeIndex(
      globals.rigidBodyIndexSize,
      rigidBodyIndexB,
      signed: true,
      what: 'rigid body',
    );
    writer.writeVec3(position);
    writer.writeVec3(rotation);
    writer.writeVec3(positionLowerLimit);
    writer.writeVec3(positionUpperLimit);
    writer.writeVec3(rotationLowerLimit);
    writer.writeVec3(rotationUpperLimit);
    writer.writeVec3(positionSpring);
    writer.writeVec3(rotationSpring);
  }

  @override
  bool operator ==(Object other) =>
      other is PmxJoint &&
      other.name == name &&
      other.englishName == englishName &&
      other.type == type &&
      other.rigidBodyIndexA == rigidBodyIndexA &&
      other.rigidBodyIndexB == rigidBodyIndexB &&
      other.position == position &&
      other.rotation == rotation &&
      other.positionLowerLimit == positionLowerLimit &&
      other.positionUpperLimit == positionUpperLimit &&
      other.rotationLowerLimit == rotationLowerLimit &&
      other.rotationUpperLimit == rotationUpperLimit &&
      other.positionSpring == positionSpring &&
      other.rotationSpring == rotationSpring;

  @override
  int get hashCode => Object.hashAll([
    PmxJoint,
    name,
    englishName,
    type,
    rigidBodyIndexA,
    rigidBodyIndexB,
    position,
    rotation,
    positionLowerLimit,
    positionUpperLimit,
    rotationLowerLimit,
    rotationUpperLimit,
    positionSpring,
    rotationSpring,
  ]);

  @override
  String toString() => 'PmxJoint(name: $name, type: $type)';
}
