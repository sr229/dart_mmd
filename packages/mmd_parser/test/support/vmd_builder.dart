import 'dart:typed_data';

import 'package:dart_mmd_parser/dart_mmd_parser.dart';

/// Halfwidth katakana ｱｲｳ (U+FF71, U+FF72, U+FF73) as raw CP932 bytes,
/// deliberately written as bytes so the fixture does not depend on
/// source-file encoding being Shift-JIS.
const _halfwidthBytes = [0xB1, 0xB2, 0xB3];

/// Builds a minimal but fully valid VMD file exercising every
/// section, without any copyrighted fixture file.
///
/// Knobs: [version] (v1 'file' / v2 '0002'), tail-section presence,
/// and an opaque tail. Byte output is canonical (zero padding), so
/// `parse → toBytes` must be byte-identical.
Uint8List buildSampleVmd({
  VmdVersion version = VmdVersion.v2,
  String modelName = 'テストモデル',
  bool includeCamera = true,
  bool includeLight = true,
  bool includeShadow = true,
  bool includeIk = true,
  Uint8List? opaqueTail,
  bool omitTailSections = false,
}) {
  final writer = PmxWriter();

  // 30-byte signature: magic + version + NUL padding.
  final signature = Uint8List(30);
  signature.setAll(0, 'Vocaloid Motion Data '.codeUnits);
  signature.setAll(21, version.id.codeUnits);
  writer.writeBytes(signature);
  writer.writeFixedName(modelName, version == VmdVersion.v2 ? 20 : 10);

  // Bone frames: two keys for センター (0 and 30), one for 右腕.
  final linear = BoneInterpolation.linear;
  final disabled = BoneInterpolation(
    x: BezCurve(20, 20, 107, 107),
    y: BezCurve(20, 20, 107, 107),
    z: BezCurve(20, 20, 107, 107),
    rotation: BezCurve(20, 20, 107, 107),
    physicsMarker: (99, 15),
  );
  writer.writeUint32(3);
  _bone(writer, 'センター', 0, Vec3(0, 0, 0), Vec4(0, 0, 0, 1), linear);
  _bone(
    writer,
    'センター',
    30,
    Vec3(1, 0.5, -0.25),
    Vec4(0, 0, 0.7071067811865476, 0.7071067811865476),
    disabled,
  );
  _bone(writer, '右腕', 15, Vec3(0.25, 0, 0), Vec4(0, 0, 0, 1), linear);

  // Morph frames: まばたき 0->1->0, ｱｲｳ halfwidth name.
  writer.writeUint32(3);
  _morph(writer, 'まばたき', 0, 0.0);
  _morph(writer, 'まばたき', 10, 1.0);
  _morphBytes(writer, _halfwidthBytes, 5, 0.5);

  if (omitTailSections) {
    if (opaqueTail != null) writer.writeBytes(opaqueTail);
    return writer.toBytes();
  }

  // Camera frames.
  writer.writeUint32(includeCamera ? 2 : 0);
  if (includeCamera) {
    _camera(
      writer,
      0,
      10.0,
      Vec3(0, 8, 0),
      Vec3(0, 0, 0),
      CameraInterpolation.linear,
      30,
      true,
    );
    _camera(
      writer,
      60,
      20.0,
      Vec3(0, 10, 0),
      Vec3(0.5, 0, 0),
      CameraInterpolation.fromBytes(
        Uint8List.fromList(List<int>.generate(24, (i) => [i, i, i, i][i % 4])),
      ),
      45,
      false,
    );
  }

  // Light frames.
  writer.writeUint32(includeLight ? 1 : 0);
  if (includeLight) {
    _light(writer, 0, Vec3(1, 0.5, 0.25), Vec3(10, 20, 30));
  }

  // Self-shadow frames.
  writer.writeUint32(includeShadow ? 2 : 0);
  if (includeShadow) {
    _shadow(writer, 0, 1, 0.5);
    _shadow(writer, 30, 2, 0.25);
  }

  // Display/IK frames.
  writer.writeUint32(includeIk ? 2 : 0);
  if (includeIk) {
    _ikFrame(writer, 0, true, [('右足IK', true), ('左足IK', false)]);
    _ikFrame(writer, 30, false, [('右足IK', false)]);
  }

  if (opaqueTail != null) writer.writeBytes(opaqueTail);
  return writer.toBytes();
}

void _bone(
  PmxWriter writer,
  String name,
  int frame,
  Vec3 position,
  Vec4 rotation,
  BoneInterpolation interpolation,
) {
  writer.writeFixedName(name, 15);
  writer.writeUint32(frame);
  writer.writeVec3(position);
  writer.writeVec4(rotation);
  interpolation.write(writer);
}

void _morph(PmxWriter writer, String name, int frame, double weight) {
  writer.writeFixedName(name, 15);
  writer.writeUint32(frame);
  writer.writeFloat32(weight);
}

void _morphBytes(PmxWriter writer, List<int> nameBytes, int frame, double w) {
  final field = Uint8List(15);
  field.setAll(0, nameBytes);
  writer.writeBytes(field);
  writer.writeUint32(frame);
  writer.writeFloat32(w);
}

void _camera(
  PmxWriter writer,
  int frame,
  double distance,
  Vec3 position,
  Vec3 rotation,
  CameraInterpolation interpolation,
  int viewAngle,
  bool perspective,
) {
  writer.writeUint32(frame);
  writer.writeFloat32(distance);
  writer.writeVec3(position);
  writer.writeVec3(rotation);
  interpolation.write(writer);
  writer.writeUint32(viewAngle);
  writer.writeByte(perspective ? 0 : 1);
}

void _light(PmxWriter writer, int frame, Vec3 color, Vec3 position) {
  writer.writeUint32(frame);
  writer.writeVec3(color);
  writer.writeVec3(position);
}

void _shadow(PmxWriter writer, int frame, int modeByte, double distance) {
  writer.writeUint32(frame);
  writer.writeByte(modeByte);
  writer.writeFloat32(distance);
}

void _ikFrame(
  PmxWriter writer,
  int frame,
  bool display,
  List<(String, bool)> toggles,
) {
  writer.writeUint32(frame);
  writer.writeByte(display ? 1 : 0);
  writer.writeUint32(toggles.length);
  for (final (name, enabled) in toggles) {
    writer.writeFixedName(name, 20);
    writer.writeByte(enabled ? 1 : 0);
  }
}

/// A sample model built through the typed API, for comparing
/// against [buildSampleVmd]'s bytes.
VmdModel buildSampleModel({
  VmdVersion version = VmdVersion.v2,
  String modelName = 'テストモデル',
}) {
  final linear = BoneInterpolation.linear;
  return VmdModel(
    version: version,
    modelName: modelName,
    boneFrames: [
      VmdBoneFrame(
        boneName: 'センター',
        frameNumber: 0,
        position: Vec3(0, 0, 0),
        rotation: Vec4(0, 0, 0, 1),
        interpolation: linear,
      ),
      VmdBoneFrame(
        boneName: 'センター',
        frameNumber: 30,
        position: Vec3(1, 0.5, -0.25),
        rotation: Vec4(0, 0, 0.7071067811865476, 0.7071067811865476),
        interpolation: BoneInterpolation(
          x: BezCurve(20, 20, 107, 107),
          y: BezCurve(20, 20, 107, 107),
          z: BezCurve(20, 20, 107, 107),
          rotation: BezCurve(20, 20, 107, 107),
          physicsMarker: (99, 15),
        ),
      ),
      VmdBoneFrame(
        boneName: '右腕',
        frameNumber: 15,
        position: Vec3(0.25, 0, 0),
        rotation: Vec4(0, 0, 0, 1),
        interpolation: linear,
      ),
    ],
    morphFrames: [
      VmdMorphFrame(morphName: 'まばたき', frameNumber: 0, weight: 0.0),
      VmdMorphFrame(morphName: 'まばたき', frameNumber: 10, weight: 1.0),
      VmdMorphFrame(
        morphName: String.fromCharCodes([0xFF71, 0xFF72, 0xFF73]),
        frameNumber: 5,
        weight: 0.5,
      ),
    ],
    cameraFrames: [
      VmdCameraFrame(
        frameNumber: 0,
        distance: 10.0,
        position: Vec3(0, 8, 0),
        rotation: Vec3(0, 0, 0),
        interpolation: CameraInterpolation.linear,
        viewAngle: 30,
        perspective: true,
      ),
      VmdCameraFrame(
        frameNumber: 60,
        distance: 20.0,
        position: Vec3(0, 10, 0),
        rotation: Vec3(0.5, 0, 0),
        interpolation: CameraInterpolation.fromBytes(
          Uint8List.fromList(
            List<int>.generate(24, (i) => [i, i, i, i][i % 4]),
          ),
        ),
        viewAngle: 45,
        perspective: false,
      ),
    ],
    lightFrames: [
      VmdLightFrame(
        frameNumber: 0,
        color: Vec3(1, 0.5, 0.25),
        position: Vec3(10, 20, 30),
      ),
    ],
    shadowFrames: [
      VmdShadowFrame(
        frameNumber: 0,
        mode: VmdShadowMode.mode1,
        modeByte: 1,
        distance: 0.5,
      ),
      VmdShadowFrame(
        frameNumber: 30,
        mode: VmdShadowMode.mode2,
        modeByte: 2,
        distance: 0.25,
      ),
    ],
    ikFrames: [
      VmdIkFrame(
        frameNumber: 0,
        display: true,
        toggles: [
          VmdIkToggle(boneName: '右足IK', enabled: true),
          VmdIkToggle(boneName: '左足IK', enabled: false),
        ],
      ),
      VmdIkFrame(
        frameNumber: 30,
        display: false,
        toggles: [VmdIkToggle(boneName: '右足IK', enabled: false)],
      ),
    ],
  );
}
