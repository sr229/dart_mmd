import 'dart:typed_data';

import '../errors.dart';
import '../reader.dart';
import '../writer.dart';
import 'bone.dart';
import 'display_frame.dart';
import 'header.dart';
import 'joint.dart';
import 'material.dart';
import 'morph.dart';
import 'rigid_body.dart';
import 'soft_body.dart';
import 'vertex.dart';

/// A complete PMX model (Polygon Model eXtended), versions 2.0 and 2.1.
///
/// Parse with [PmxModel.parse] and serialize back with [toBytes].
/// Round-tripping is lossless for well-formed input: the header's
/// index sizes and text encoding are preserved, so
/// `PmxModel.parse(model.toBytes())` equals the original model and,
/// for canonical input, is byte-identical to it.
class PmxModel {
  PmxModel({
    required this.header,
    required this.name,
    required this.englishName,
    required this.comment,
    required this.englishComment,
    required List<PmxVertex> vertices,
    required List<(int, int, int)> faces,
    required List<String> textures,
    required List<PmxMaterial> materials,
    required List<PmxBone> bones,
    required List<PmxMorph> morphs,
    required List<PmxDisplayFrame> displayFrames,
    required List<PmxRigidBody> rigidBodies,
    required List<PmxJoint> joints,
    List<PmxSoftBody> softBodies = const [],
  }) : vertices = List.unmodifiable(vertices),
       faces = List.unmodifiable(faces),
       textures = List.unmodifiable(textures),
       materials = List.unmodifiable(materials),
       bones = List.unmodifiable(bones),
       morphs = List.unmodifiable(morphs),
       displayFrames = List.unmodifiable(displayFrames),
       rigidBodies = List.unmodifiable(rigidBodies),
       joints = List.unmodifiable(joints),
       softBodies = List.unmodifiable(softBodies);

  final PmxHeader header;

  /// Model name (usually Japanese).
  final String name;

  /// Model name (usually English).
  final String englishName;
  final String comment;
  final String englishComment;

  final List<PmxVertex> vertices;

  /// Triangle faces as vertex-index triples (clockwise winding).
  final List<(int, int, int)> faces;

  /// Raw texture path strings, preserved verbatim.
  final List<String> textures;

  final List<PmxMaterial> materials;
  final List<PmxBone> bones;
  final List<PmxMorph> morphs;
  final List<PmxDisplayFrame> displayFrames;
  final List<PmxRigidBody> rigidBodies;
  final List<PmxJoint> joints;

  /// Soft bodies; non-empty only in PMX 2.1 files.
  final List<PmxSoftBody> softBodies;

  PmxGlobals get globals => header.globals;
  bool get isVersion21 => header.isVersion21;

  /// Parses [bytes] as a PMX 2.0 or 2.1 model.
  ///
  /// Throws [PmxFormatException] with the byte offset and section
  /// name on any structural problem.
  factory PmxModel.parse(Uint8List bytes) {
    final reader = PmxReader(bytes);
    final header = PmxHeader.read(reader);
    final globals = header.globals;
    final encoding = globals.textEncoding;
    final is21 = header.isVersion21;

    reader.section = 'model info';
    final name = reader.readText(encoding);
    final englishName = reader.readText(encoding);
    final comment = reader.readText(encoding);
    final englishComment = reader.readText(encoding);

    reader.section = 'vertices';
    final vertexCount = reader.readCount('vertices');
    final vertices = [
      for (var i = 0; i < vertexCount; i++)
        PmxVertex.read(reader, globals, isVersion21: is21),
    ];

    reader.section = 'faces';
    final faceIndexCount = reader.readCount('face indices');
    final faceCountOffset = reader.offset - 4;
    if (faceIndexCount % 3 != 0) {
      throw PmxFormatException(
        'Face index count $faceIndexCount is not divisible by 3',
        offset: faceCountOffset,
        section: 'faces',
      );
    }
    final faces = <(int, int, int)>[
      for (var i = 0; i < faceIndexCount ~/ 3; i++)
        (
          reader.readIndex(
            globals.vertexIndexSize,
            signed: false,
            what: 'vertex',
          ),
          reader.readIndex(
            globals.vertexIndexSize,
            signed: false,
            what: 'vertex',
          ),
          reader.readIndex(
            globals.vertexIndexSize,
            signed: false,
            what: 'vertex',
          ),
        ),
    ];

    reader.section = 'textures';
    final textureCount = reader.readCount('textures');
    final textures = [
      for (var i = 0; i < textureCount; i++) reader.readText(encoding),
    ];

    reader.section = 'materials';
    final materialCount = reader.readCount('materials');
    final materials = [
      for (var i = 0; i < materialCount; i++) PmxMaterial.read(reader, globals),
    ];

    reader.section = 'bones';
    final boneCount = reader.readCount('bones');
    final bones = [
      for (var i = 0; i < boneCount; i++) PmxBone.read(reader, globals),
    ];

    reader.section = 'morphs';
    final morphCount = reader.readCount('morphs');
    final morphs = [
      for (var i = 0; i < morphCount; i++)
        PmxMorph.read(reader, globals, isVersion21: is21),
    ];

    reader.section = 'display frames';
    final frameCount = reader.readCount('display frames');
    final displayFrames = [
      for (var i = 0; i < frameCount; i++)
        PmxDisplayFrame.read(reader, globals),
    ];

    reader.section = 'rigid bodies';
    final rigidBodyCount = reader.readCount('rigid bodies');
    final rigidBodies = [
      for (var i = 0; i < rigidBodyCount; i++)
        PmxRigidBody.read(reader, globals),
    ];

    reader.section = 'joints';
    final jointCount = reader.readCount('joints');
    final joints = [
      for (var i = 0; i < jointCount; i++)
        PmxJoint.read(reader, globals, isVersion21: is21),
    ];

    var softBodies = const <PmxSoftBody>[];
    if (is21) {
      reader.section = 'soft bodies';
      final softBodyCount = reader.readCount('soft bodies');
      softBodies = [
        for (var i = 0; i < softBodyCount; i++)
          PmxSoftBody.read(reader, globals),
      ];
    }

    reader.expectEnd();

    return PmxModel(
      header: header,
      name: name,
      englishName: englishName,
      comment: comment,
      englishComment: englishComment,
      vertices: vertices,
      faces: faces,
      textures: textures,
      materials: materials,
      bones: bones,
      morphs: morphs,
      displayFrames: displayFrames,
      rigidBodies: rigidBodies,
      joints: joints,
      softBodies: softBodies,
    );
  }

  /// Serializes this model back to PMX bytes using the header's
  /// preserved index sizes and text encoding.
  Uint8List toBytes() {
    final writer = PmxWriter();
    final globals = header.globals;
    final encoding = globals.textEncoding;

    header.write(writer);
    writer.writeText(name, encoding);
    writer.writeText(englishName, encoding);
    writer.writeText(comment, encoding);
    writer.writeText(englishComment, encoding);

    writer.writeInt32(vertices.length);
    for (final vertex in vertices) {
      vertex.write(writer, globals);
    }

    writer.writeInt32(faces.length * 3);
    for (final face in faces) {
      writer.writeIndex(
        globals.vertexIndexSize,
        face.$1,
        signed: false,
        what: 'vertex',
      );
      writer.writeIndex(
        globals.vertexIndexSize,
        face.$2,
        signed: false,
        what: 'vertex',
      );
      writer.writeIndex(
        globals.vertexIndexSize,
        face.$3,
        signed: false,
        what: 'vertex',
      );
    }

    writer.writeInt32(textures.length);
    for (final texture in textures) {
      writer.writeText(texture, encoding);
    }

    writer.writeInt32(materials.length);
    for (final material in materials) {
      material.write(writer, globals);
    }

    writer.writeInt32(bones.length);
    for (final bone in bones) {
      bone.write(writer, globals);
    }

    writer.writeInt32(morphs.length);
    for (final morph in morphs) {
      morph.write(writer, globals);
    }

    writer.writeInt32(displayFrames.length);
    for (final frame in displayFrames) {
      frame.write(writer, globals);
    }

    writer.writeInt32(rigidBodies.length);
    for (final rigidBody in rigidBodies) {
      rigidBody.write(writer, globals);
    }

    writer.writeInt32(joints.length);
    for (final joint in joints) {
      joint.write(writer, globals);
    }

    if (isVersion21) {
      writer.writeInt32(softBodies.length);
      for (final softBody in softBodies) {
        softBody.write(writer, globals);
      }
    }

    return writer.toBytes();
  }

  @override
  bool operator ==(Object other) =>
      other is PmxModel &&
      other.header == header &&
      other.name == name &&
      other.englishName == englishName &&
      other.comment == comment &&
      other.englishComment == englishComment &&
      _listEquals(other.vertices, vertices) &&
      _listEquals(other.faces, faces) &&
      _listEquals(other.textures, textures) &&
      _listEquals(other.materials, materials) &&
      _listEquals(other.bones, bones) &&
      _listEquals(other.morphs, morphs) &&
      _listEquals(other.displayFrames, displayFrames) &&
      _listEquals(other.rigidBodies, rigidBodies) &&
      _listEquals(other.joints, joints) &&
      _listEquals(other.softBodies, softBodies);

  @override
  int get hashCode => Object.hashAll([
    PmxModel,
    header,
    name,
    englishName,
    comment,
    englishComment,
    Object.hashAll(vertices),
    Object.hashAll(faces),
    Object.hashAll(textures),
    Object.hashAll(materials),
    Object.hashAll(bones),
    Object.hashAll(morphs),
    Object.hashAll(displayFrames),
    Object.hashAll(rigidBodies),
    Object.hashAll(joints),
    Object.hashAll(softBodies),
  ]);

  @override
  String toString() =>
      'PmxModel(name: $name, version: ${header.version}, '
      'vertices: ${vertices.length}, faces: ${faces.length}, '
      'materials: ${materials.length}, bones: ${bones.length}, '
      'morphs: ${morphs.length})';
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
