import '../reader.dart';
import '../writer.dart';
import 'vectors.dart';
import 'vmd_curves.dart';

/// One bone keyframe in a VMD file (111 bytes on disk).
class VmdBoneFrame {
  const VmdBoneFrame({
    required this.boneName,
    required this.frameNumber,
    required this.position,
    required this.rotation,
    required this.interpolation,
  });

  final String boneName;

  /// Frame number on the 30 fps VMD timeline.
  final int frameNumber;

  /// Bone position offset relative to its rest position.
  final Vec3 position;

  /// Bone rotation quaternion (x, y, z, w).
  final Vec4 rotation;

  /// Easing curves + physics marker, preserved verbatim.
  final BoneInterpolation interpolation;

  static VmdBoneFrame read(PmxReader reader) {
    reader.section = 'vmd-bones';
    final boneName = reader.readFixedName(15);
    final frameNumber = reader.readUint32();
    final position = reader.readVec3();
    final rotation = reader.readVec4();
    final interpolation = BoneInterpolation.read(reader);
    return VmdBoneFrame(
      boneName: boneName,
      frameNumber: frameNumber,
      position: position,
      rotation: rotation,
      interpolation: interpolation,
    );
  }

  void write(PmxWriter writer) {
    writer.writeFixedName(boneName, 15);
    writer.writeUint32(frameNumber);
    writer.writeVec3(position);
    writer.writeVec4(rotation);
    interpolation.write(writer);
  }

  @override
  bool operator ==(Object other) =>
      other is VmdBoneFrame &&
      other.boneName == boneName &&
      other.frameNumber == frameNumber &&
      other.position == position &&
      other.rotation == rotation &&
      other.interpolation == interpolation;

  @override
  int get hashCode => Object.hash(
    VmdBoneFrame,
    boneName,
    frameNumber,
    position,
    rotation,
    interpolation,
  );

  @override
  String toString() =>
      'VmdBoneFrame($boneName @$frameNumber, pos: $position, rot: $rotation)';
}

/// One morph (expression) keyframe in a VMD file (23 bytes on disk).
class VmdMorphFrame {
  const VmdMorphFrame({
    required this.morphName,
    required this.frameNumber,
    required this.weight,
  });

  final String morphName;
  final int frameNumber;

  /// Morph weight (0–1 in well-formed files; preserved verbatim).
  final double weight;

  static VmdMorphFrame read(PmxReader reader) {
    reader.section = 'vmd-morphs';
    final morphName = reader.readFixedName(15);
    final frameNumber = reader.readUint32();
    final weight = reader.readFloat32();
    return VmdMorphFrame(
      morphName: morphName,
      frameNumber: frameNumber,
      weight: weight,
    );
  }

  void write(PmxWriter writer) {
    writer.writeFixedName(morphName, 15);
    writer.writeUint32(frameNumber);
    writer.writeFloat32(weight);
  }

  @override
  bool operator ==(Object other) =>
      other is VmdMorphFrame &&
      other.morphName == morphName &&
      other.frameNumber == frameNumber &&
      other.weight == weight;

  @override
  int get hashCode =>
      Object.hash(VmdMorphFrame, morphName, frameNumber, weight);

  @override
  String toString() => 'VmdMorphFrame($morphName @$frameNumber, $weight)';
}

/// One camera keyframe in a VMD file (61 bytes on disk).
class VmdCameraFrame {
  const VmdCameraFrame({
    required this.frameNumber,
    required this.distance,
    required this.position,
    required this.rotation,
    required this.interpolation,
    required this.viewAngle,
    required this.perspective,
  });

  final int frameNumber;

  /// Distance from target position to camera (can be negative when
  /// the camera sits in front of the target).
  final double distance;

  /// Target position the camera looks at.
  final Vec3 position;

  /// Camera rotation in radians (x is negated vs MMD's input sign).
  final Vec3 rotation;

  final CameraInterpolation interpolation;

  /// Field of view in degrees.
  final int viewAngle;

  /// True for perspective projection, false for orthographic.
  /// On disk the byte is 0 = perspective ON, 1 = OFF.
  final bool perspective;

  static VmdCameraFrame read(PmxReader reader) {
    reader.section = 'vmd-camera';
    final frameNumber = reader.readUint32();
    final distance = reader.readFloat32();
    final position = reader.readVec3();
    final rotation = reader.readVec3();
    final interpolation = CameraInterpolation.read(reader);
    final viewAngle = reader.readUint32();
    final flag = reader.readByte();
    return VmdCameraFrame(
      frameNumber: frameNumber,
      distance: distance,
      position: position,
      rotation: rotation,
      interpolation: interpolation,
      viewAngle: viewAngle,
      perspective: flag == 0,
    );
  }

  void write(PmxWriter writer) {
    writer.writeUint32(frameNumber);
    writer.writeFloat32(distance);
    writer.writeVec3(position);
    writer.writeVec3(rotation);
    interpolation.write(writer);
    writer.writeUint32(viewAngle);
    writer.writeByte(perspective ? 0 : 1);
  }

  @override
  bool operator ==(Object other) =>
      other is VmdCameraFrame &&
      other.frameNumber == frameNumber &&
      other.distance == distance &&
      other.position == position &&
      other.rotation == rotation &&
      other.interpolation == interpolation &&
      other.viewAngle == viewAngle &&
      other.perspective == perspective;

  @override
  int get hashCode => Object.hash(
    VmdCameraFrame,
    frameNumber,
    distance,
    position,
    rotation,
    interpolation,
    viewAngle,
    perspective,
  );

  @override
  String toString() =>
      'VmdCameraFrame(@$frameNumber, dist: $distance, pos: $position)';
}

/// One light keyframe in a VMD file (28 bytes on disk).
class VmdLightFrame {
  const VmdLightFrame({
    required this.frameNumber,
    required this.color,
    required this.position,
  });

  final int frameNumber;

  /// Light colour (MMD input divided by 256).
  final Vec3 color;

  /// Light position/direction in MMD units.
  final Vec3 position;

  static VmdLightFrame read(PmxReader reader) {
    reader.section = 'vmd-light';
    final frameNumber = reader.readUint32();
    final color = reader.readVec3();
    final position = reader.readVec3();
    return VmdLightFrame(
      frameNumber: frameNumber,
      color: color,
      position: position,
    );
  }

  void write(PmxWriter writer) {
    writer.writeUint32(frameNumber);
    writer.writeVec3(color);
    writer.writeVec3(position);
  }

  @override
  bool operator ==(Object other) =>
      other is VmdLightFrame &&
      other.frameNumber == frameNumber &&
      other.color == color &&
      other.position == position;

  @override
  int get hashCode => Object.hash(VmdLightFrame, frameNumber, color, position);

  @override
  String toString() => 'VmdLightFrame(@$frameNumber, color: $color)';
}

/// Kind of self-shadow effect (VMD shadow frame mode byte).
enum VmdShadowMode {
  off(0),
  mode1(1),
  mode2(2);

  const VmdShadowMode(this.id);

  final int id;

  static VmdShadowMode fromId(int id) {
    for (final mode in values) {
      if (mode.id == id) return mode;
    }
    // Unknown modes are preserved as mode2-equivalent by pypmxvmd's
    // ShadowMode(int) call; we keep the raw byte on the frame instead
    // of throwing, so round-trips never lose data.
    return mode2;
  }
}

/// One self-shadow keyframe in a VMD file (9 bytes on disk).
class VmdShadowFrame {
  const VmdShadowFrame({
    required this.frameNumber,
    required this.mode,
    required this.modeByte,
    required this.distance,
  });

  final int frameNumber;
  final VmdShadowMode mode;

  /// The raw mode byte, preserved so unknown values round-trip.
  final int modeByte;

  /// Shadow distance ((10000 − L) / 100000 in MMD input units).
  final double distance;

  static VmdShadowFrame read(PmxReader reader) {
    reader.section = 'vmd-shadow';
    final frameNumber = reader.readUint32();
    final modeByte = reader.readByte();
    final distance = reader.readFloat32();
    return VmdShadowFrame(
      frameNumber: frameNumber,
      mode: VmdShadowMode.fromId(modeByte),
      modeByte: modeByte,
      distance: distance,
    );
  }

  void write(PmxWriter writer) {
    writer.writeUint32(frameNumber);
    writer.writeByte(modeByte);
    writer.writeFloat32(distance);
  }

  @override
  bool operator ==(Object other) =>
      other is VmdShadowFrame &&
      other.frameNumber == frameNumber &&
      other.mode == mode &&
      other.modeByte == modeByte &&
      other.distance == distance;

  @override
  int get hashCode =>
      Object.hash(VmdShadowFrame, frameNumber, mode, modeByte, distance);

  @override
  String toString() =>
      'VmdShadowFrame(@$frameNumber, mode: $mode, dist: $distance)';
}

/// On/off state for one IK bone inside a display/IK frame.
class VmdIkToggle {
  const VmdIkToggle({required this.boneName, required this.enabled});

  final String boneName;
  final bool enabled;

  static VmdIkToggle read(PmxReader reader) {
    reader.section = 'vmd-ik';
    final boneName = reader.readFixedName(20);
    final enabled = reader.readByte() != 0;
    return VmdIkToggle(boneName: boneName, enabled: enabled);
  }

  void write(PmxWriter writer) {
    writer.writeFixedName(boneName, 20);
    writer.writeByte(enabled ? 1 : 0);
  }

  @override
  bool operator ==(Object other) =>
      other is VmdIkToggle &&
      other.boneName == boneName &&
      other.enabled == enabled;

  @override
  int get hashCode => Object.hash(VmdIkToggle, boneName, enabled);

  @override
  String toString() => 'VmdIkToggle($boneName, $enabled)';
}

/// One model-display / IK on-off keyframe (variable width on disk).
class VmdIkFrame {
  VmdIkFrame({
    required this.frameNumber,
    required this.display,
    required List<VmdIkToggle> toggles,
  }) : toggles = List.unmodifiable(toggles);

  final int frameNumber;

  /// Whether the model is shown at this frame.
  final bool display;

  final List<VmdIkToggle> toggles;

  static VmdIkFrame read(PmxReader reader) {
    reader.section = 'vmd-ik';
    final frameNumber = reader.readUint32();
    final display = reader.readByte() != 0;
    final count = reader.readCount('IK toggles', minBytesPerElement: 21);
    return VmdIkFrame(
      frameNumber: frameNumber,
      display: display,
      toggles: [for (var i = 0; i < count; i++) VmdIkToggle.read(reader)],
    );
  }

  void write(PmxWriter writer) {
    writer.writeUint32(frameNumber);
    writer.writeByte(display ? 1 : 0);
    writer.writeUint32(toggles.length);
    for (final toggle in toggles) {
      toggle.write(writer);
    }
  }

  @override
  bool operator ==(Object other) =>
      other is VmdIkFrame &&
      other.frameNumber == frameNumber &&
      other.display == display &&
      _listEquals(other.toggles, toggles);

  @override
  int get hashCode =>
      Object.hash(VmdIkFrame, frameNumber, display, Object.hashAll(toggles));

  @override
  String toString() =>
      'VmdIkFrame(@$frameNumber, display: $display, toggles: ${toggles.length})';
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
