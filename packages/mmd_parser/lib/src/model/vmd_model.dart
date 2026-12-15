import 'dart:typed_data';

import '../errors.dart';
import '../reader.dart';
import '../writer.dart';
import 'vmd_tracks.dart';

/// VMD file version, from the 4-byte version string in the header.
enum VmdVersion {
  /// `"Vocaloid Motion Data file"` — MMD ≤ 2.x era; 10-byte model name.
  v1('file'),

  /// `"Vocaloid Motion Data 0002"` — current; 20-byte model name.
  v2('0002');

  const VmdVersion(this.id);

  /// The 4 characters written after `"Vocaloid Motion Data "`.
  final String id;

  static VmdVersion fromId(String id, {int? offset, String? section}) {
    for (final version in values) {
      if (version.id == id) return version;
    }
    throw PmxFormatException(
      'Unsupported VMD version: "$id" (expected "0002" or "file")',
      offset: offset,
      section: section,
    );
  }
}

/// A complete VMD (Vocaloid Motion Data) motion file: bone, morph,
/// camera, light, self-shadow, and display/IK keyframe tracks.
///
/// Parse with [VmdModel.parse], serialize with [toBytes]. Parsing is
/// strict about record boundaries (counts are validated against the
/// bytes that remain before any list is allocated) but tolerant of
/// the two known real-world quirks: files that end right after the
/// morph section, and an opaque `Nuthouse01` tail written by the
/// PMX-VMD-Scripting-Tools. Trailing bytes are otherwise an error.
class VmdModel {
  VmdModel({
    required this.version,
    required this.modelName,
    required List<VmdBoneFrame> boneFrames,
    required List<VmdMorphFrame> morphFrames,
    required List<VmdCameraFrame> cameraFrames,
    required List<VmdLightFrame> lightFrames,
    required List<VmdShadowFrame> shadowFrames,
    required List<VmdIkFrame> ikFrames,
    this.tailBytes,
  }) : boneFrames = List.unmodifiable(boneFrames),
       morphFrames = List.unmodifiable(morphFrames),
       cameraFrames = List.unmodifiable(cameraFrames),
       lightFrames = List.unmodifiable(lightFrames),
       shadowFrames = List.unmodifiable(shadowFrames),
       ikFrames = List.unmodifiable(ikFrames);

  final VmdVersion version;

  /// Target model name from the header (Shift-JIS decoded).
  final String modelName;

  final List<VmdBoneFrame> boneFrames;
  final List<VmdMorphFrame> morphFrames;
  final List<VmdCameraFrame> cameraFrames;
  final List<VmdLightFrame> lightFrames;
  final List<VmdShadowFrame> shadowFrames;
  final List<VmdIkFrame> ikFrames;

  /// Opaque trailing bytes after the last section, preserved so a
  /// parse→write cycle is byte-identical. Null when the file ended
  /// exactly at the last section (the normal case).
  final Uint8List? tailBytes;

  static const _signatureMagic = 'Vocaloid Motion Data ';
  static const _signatureWidth = 30;
  static const _v2NameWidth = 20;
  static const _v1NameWidth = 10;

  factory VmdModel.parse(Uint8List bytes) {
    final reader = PmxReader(bytes, section: 'vmd-header');
    if (bytes.length < _signatureWidth) {
      throw PmxFormatException(
        'VMD data is ${bytes.length} byte(s), shorter than the '
        '$_signatureWidth-byte header',
        offset: 0,
        section: 'vmd-header',
      );
    }
    // Magic: the 21-byte prefix must match exactly; the version
    // string (bytes 21–24) selects v1/v2 and hence the name width.
    final prefix = String.fromCharCodes(bytes.sublist(0, 21));
    if (prefix != _signatureMagic) {
      throw PmxFormatException(
        'Invalid VMD signature (expected "$_signatureMagic...")',
        offset: 0,
        section: 'vmd-header',
      );
    }
    final versionId = String.fromCharCodes(bytes.sublist(21, 25));
    final version = VmdVersion.fromId(
      versionId,
      offset: 21,
      section: 'vmd-header',
    );
    reader.skip(_signatureWidth);
    final nameWidth = version == VmdVersion.v2 ? _v2NameWidth : _v1NameWidth;
    final modelName = reader.readFixedName(nameWidth);

    // Bone + morph sections are mandatory; camera/light/shadow/IK
    // may be absent when the file ends cleanly at a section boundary
    // (pre-v6.19 files stop after light, older shape files stop
    // after morph).
    reader.section = 'vmd-bones';
    final boneCount = reader.readCount('bone frames', minBytesPerElement: 111);
    final boneFrames = [
      for (var i = 0; i < boneCount; i++) VmdBoneFrame.read(reader),
    ];

    reader.section = 'vmd-morphs';
    final morphCount = reader.readCount('morph frames', minBytesPerElement: 23);
    final morphFrames = [
      for (var i = 0; i < morphCount; i++) VmdMorphFrame.read(reader),
    ];

    final cameraFrames = <VmdCameraFrame>[];
    final lightFrames = <VmdLightFrame>[];
    final shadowFrames = <VmdShadowFrame>[];
    final ikFrames = <VmdIkFrame>[];

    if (!reader.isAtEnd) {
      reader.section = 'vmd-camera';
      final cameraCount = reader.readCount(
        'camera frames',
        minBytesPerElement: 61,
      );
      cameraFrames.addAll([
        for (var i = 0; i < cameraCount; i++) VmdCameraFrame.read(reader),
      ]);
    }
    if (!reader.isAtEnd) {
      reader.section = 'vmd-light';
      final lightCount = reader.readCount(
        'light frames',
        minBytesPerElement: 28,
      );
      lightFrames.addAll([
        for (var i = 0; i < lightCount; i++) VmdLightFrame.read(reader),
      ]);
    }
    if (!reader.isAtEnd) {
      reader.section = 'vmd-shadow';
      final shadowCount = reader.readCount(
        'shadow frames',
        minBytesPerElement: 9,
      );
      shadowFrames.addAll([
        for (var i = 0; i < shadowCount; i++) VmdShadowFrame.read(reader),
      ]);
    }
    if (!reader.isAtEnd) {
      reader.section = 'vmd-ik';
      final ikCount = reader.readCount('IK frames', minBytesPerElement: 9);
      ikFrames.addAll([
        for (var i = 0; i < ikCount; i++) VmdIkFrame.read(reader),
      ]);
    }

    Uint8List? tail;
    if (!reader.isAtEnd) {
      tail = reader.readBytes(reader.remaining);
    }

    return VmdModel(
      version: version,
      modelName: modelName,
      boneFrames: boneFrames,
      morphFrames: morphFrames,
      cameraFrames: cameraFrames,
      lightFrames: lightFrames,
      shadowFrames: shadowFrames,
      ikFrames: ikFrames,
      tailBytes: tail,
    );
  }

  Uint8List toBytes() {
    final writer = PmxWriter();
    // 30-byte signature: magic + version id + NUL padding.
    final signature = Uint8List(_signatureWidth);
    final magicBytes = _signatureMagic.codeUnits;
    signature.setAll(0, magicBytes);
    signature.setAll(21, version.id.codeUnits);
    writer.writeBytes(signature);
    writer.writeFixedName(
      modelName,
      version == VmdVersion.v2 ? _v2NameWidth : _v1NameWidth,
    );

    writer.writeUint32(boneFrames.length);
    for (final frame in boneFrames) {
      frame.write(writer);
    }
    writer.writeUint32(morphFrames.length);
    for (final frame in morphFrames) {
      frame.write(writer);
    }
    // Tail sections are written when they carry data or when a later
    // section exists, so an all-empty tail (old files) stays absent.
    final hasTail =
        cameraFrames.isNotEmpty ||
        lightFrames.isNotEmpty ||
        shadowFrames.isNotEmpty ||
        ikFrames.isNotEmpty ||
        tailBytes != null;
    if (hasTail) {
      writer.writeUint32(cameraFrames.length);
      for (final frame in cameraFrames) {
        frame.write(writer);
      }
      writer.writeUint32(lightFrames.length);
      for (final frame in lightFrames) {
        frame.write(writer);
      }
      writer.writeUint32(shadowFrames.length);
      for (final frame in shadowFrames) {
        frame.write(writer);
      }
      writer.writeUint32(ikFrames.length);
      for (final frame in ikFrames) {
        frame.write(writer);
      }
      if (tailBytes != null) {
        writer.writeBytes(tailBytes!);
      }
    }
    return writer.toBytes();
  }

  @override
  bool operator ==(Object other) =>
      other is VmdModel &&
      other.version == version &&
      other.modelName == modelName &&
      _listEquals(other.boneFrames, boneFrames) &&
      _listEquals(other.morphFrames, morphFrames) &&
      _listEquals(other.cameraFrames, cameraFrames) &&
      _listEquals(other.lightFrames, lightFrames) &&
      _listEquals(other.shadowFrames, shadowFrames) &&
      _listEquals(other.ikFrames, ikFrames) &&
      _bytesEqualNullable(other.tailBytes, tailBytes);

  @override
  int get hashCode => Object.hashAll([
    VmdModel,
    version,
    modelName,
    Object.hashAll(boneFrames),
    Object.hashAll(morphFrames),
    Object.hashAll(cameraFrames),
    Object.hashAll(lightFrames),
    Object.hashAll(shadowFrames),
    Object.hashAll(ikFrames),
    tailBytes == null ? null : Object.hashAll(tailBytes!),
  ]);

  @override
  String toString() =>
      'VmdModel($version, "$modelName", ${boneFrames.length} bones, '
      '${morphFrames.length} morphs, ${cameraFrames.length} camera, '
      '${lightFrames.length} light, ${shadowFrames.length} shadow, '
      '${ikFrames.length} ik)';
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _bytesEqualNullable(Uint8List? a, Uint8List? b) {
  if (identical(a, b)) return true;
  if (a == null || b == null) return false;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
