import '../reader.dart';
import '../writer.dart';
import 'header.dart';
import 'vectors.dart';

/// A PMX rigid body (physics collision shape tied to a bone).
class PmxRigidBody {
  const PmxRigidBody({
    required this.name,
    required this.englishName,
    required this.boneIndex,
    required this.group,
    required this.nonCollisionMask,
    required this.shape,
    required this.size,
    required this.position,
    required this.rotation,
    required this.mass,
    required this.moveAttenuation,
    required this.rotationAttenuation,
    required this.repulsion,
    required this.friction,
    required this.physicsMode,
  });

  final String name;
  final String englishName;

  /// Associated bone index, or −1 when unassociated.
  final int boneIndex;

  /// Group id (0–15).
  final int group;

  /// 16-bit bitmask of groups this body does not collide with.
  final int nonCollisionMask;

  /// Shape type byte: 0 sphere, 1 box, 2 capsule.
  final int shape;

  /// Shape size (vec3).
  final Vec3 size;

  final Vec3 position;

  /// Rotation angles in radians (vec3).
  final Vec3 rotation;

  final double mass;
  final double moveAttenuation;
  final double rotationAttenuation;
  final double repulsion;
  final double friction;

  /// Physics mode byte: 0 follow bone, 1 physics, 2 physics + bone.
  final int physicsMode;

  static PmxRigidBody read(PmxReader reader, PmxGlobals globals) {
    final encoding = globals.textEncoding;
    return PmxRigidBody(
      name: reader.readText(encoding),
      englishName: reader.readText(encoding),
      boneIndex: reader.readIndex(
        globals.boneIndexSize,
        signed: true,
        what: 'bone',
      ),
      group: reader.readByte(),
      nonCollisionMask: reader.readUint16(),
      shape: reader.readByte(),
      size: reader.readVec3(),
      position: reader.readVec3(),
      rotation: reader.readVec3(),
      mass: reader.readFloat32(),
      moveAttenuation: reader.readFloat32(),
      rotationAttenuation: reader.readFloat32(),
      repulsion: reader.readFloat32(),
      friction: reader.readFloat32(),
      physicsMode: reader.readByte(),
    );
  }

  void write(PmxWriter writer, PmxGlobals globals) {
    final encoding = globals.textEncoding;
    writer.writeText(name, encoding);
    writer.writeText(englishName, encoding);
    writer.writeIndex(
      globals.boneIndexSize,
      boneIndex,
      signed: true,
      what: 'bone',
    );
    writer.writeByte(group);
    writer.writeUint16(nonCollisionMask);
    writer.writeByte(shape);
    writer.writeVec3(size);
    writer.writeVec3(position);
    writer.writeVec3(rotation);
    writer.writeFloat32(mass);
    writer.writeFloat32(moveAttenuation);
    writer.writeFloat32(rotationAttenuation);
    writer.writeFloat32(repulsion);
    writer.writeFloat32(friction);
    writer.writeByte(physicsMode);
  }

  @override
  bool operator ==(Object other) =>
      other is PmxRigidBody &&
      other.name == name &&
      other.englishName == englishName &&
      other.boneIndex == boneIndex &&
      other.group == group &&
      other.nonCollisionMask == nonCollisionMask &&
      other.shape == shape &&
      other.size == size &&
      other.position == position &&
      other.rotation == rotation &&
      other.mass == mass &&
      other.moveAttenuation == moveAttenuation &&
      other.rotationAttenuation == rotationAttenuation &&
      other.repulsion == repulsion &&
      other.friction == friction &&
      other.physicsMode == physicsMode;

  @override
  int get hashCode => Object.hashAll([
    PmxRigidBody,
    name,
    englishName,
    boneIndex,
    group,
    nonCollisionMask,
    shape,
    size,
    position,
    rotation,
    mass,
    moveAttenuation,
    rotationAttenuation,
    repulsion,
    friction,
    physicsMode,
  ]);

  @override
  String toString() =>
      'PmxRigidBody(name: $name, bone: $boneIndex, shape: $shape)';
}
