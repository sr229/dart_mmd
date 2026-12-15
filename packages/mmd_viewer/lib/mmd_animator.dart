import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dart_mmd_parser/dart_mmd_parser.dart';
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart';

/// Standard MMD playback frame rate (30 frames per second).
const double kMmdFps = 30.0;

/// Loop behavior for MMD sequence playback.
enum MmdLoopMode {
  off('No Loop'),
  single('Loop Track'),
  sequence('Loop Sequence');

  const MmdLoopMode(this.label);
  final String label;
}

/// An audio file paired with an [MmdSequenceItem].
class MmdAudioTrack {
  MmdAudioTrack({
    required this.name,
    required this.bytes,
    this.mimeType,
    this.offsetMs = 0,
  });

  final String name;
  final Uint8List bytes;
  final String? mimeType;

  /// Sync offset in milliseconds: `audioPositionMs = frameTimeMs + offsetMs`.
  int offsetMs;
}

/// A loaded VMD motion clip in the MMD sequence playlist.
class MmdSequenceItem {
  MmdSequenceItem({
    required this.id,
    required this.name,
    required this.vmd,
    this.audio,
  }) : sampler = VmdSampler(vmd),
       maxFrame = _computeMaxFrame(vmd);

  final String id;
  final String name;
  final VmdModel vmd;
  final VmdSampler sampler;
  final int maxFrame;
  MmdAudioTrack? audio;

  bool get hasBones => vmd.boneFrames.isNotEmpty;
  bool get hasMorphs => vmd.morphFrames.isNotEmpty;
  bool get hasCamera => vmd.cameraFrames.isNotEmpty;

  double get durationSeconds => maxFrame / kMmdFps;

  static int _computeMaxFrame(VmdModel vmd) {
    var maxF = 0;
    for (final f in vmd.boneFrames) {
      if (f.frameNumber > maxF) maxF = f.frameNumber;
    }
    for (final f in vmd.morphFrames) {
      if (f.frameNumber > maxF) maxF = f.frameNumber;
    }
    for (final f in vmd.cameraFrames) {
      if (f.frameNumber > maxF) maxF = f.frameNumber;
    }
    for (final f in vmd.lightFrames) {
      if (f.frameNumber > maxF) maxF = f.frameNumber;
    }
    for (final f in vmd.shadowFrames) {
      if (f.frameNumber > maxF) maxF = f.frameNumber;
    }
    for (final f in vmd.ikFrames) {
      if (f.frameNumber > maxF) maxF = f.frameNumber;
    }
    return maxF;
  }
}

/// Evaluates [VmdSample] bone poses onto a [PmxModel] via CPU Linear Blend
/// Skinning (LBS) and pushes updated positions/normals to updatable
/// [MeshGeometry] buffers.
class MmdSkinningEvaluator {
  MmdSkinningEvaluator(this.model)
    : _positions = Float32List(model.vertices.length * 3),
      _normals = Float32List(model.vertices.length * 3),
      _bindPositions = Float32List(model.vertices.length * 3),
      _bindNormals = Float32List(model.vertices.length * 3),
      _worldMatrices = List<Matrix4>.generate(
        model.bones.length,
        (_) => Matrix4.identity(),
      ),
      _skinMatrices = List<Matrix4>.generate(
        model.bones.length,
        (_) => Matrix4.identity(),
      ),
      _visited = List<int>.filled(model.bones.length, 0) {
    for (var i = 0; i < model.vertices.length; i++) {
      final v = model.vertices[i];
      _bindPositions[i * 3] = v.position.x;
      _bindPositions[i * 3 + 1] = v.position.y;
      _bindPositions[i * 3 + 2] = v.position.z;
      _bindNormals[i * 3] = v.normal.x;
      _bindNormals[i * 3 + 1] = v.normal.y;
      _bindNormals[i * 3 + 2] = v.normal.z;
    }
  }

  final PmxModel model;
  final Float32List _positions;
  final Float32List _normals;
  final Float32List _bindPositions;
  final Float32List _bindNormals;
  final List<Matrix4> _worldMatrices;
  final List<Matrix4> _skinMatrices;
  final List<int> _visited;
  int _visitStamp = 0;

  /// Resets all [geometries] back to the model's bind pose.
  void resetToBindPose(List<MeshGeometry> geometries) {
    for (final g in geometries) {
      g.updatePositions(_bindPositions);
      g.updateNormals(_bindNormals);
    }
  }

  /// Applies [sample] bone poses to [geometries] using CPU LBS.
  void applySample(VmdSample sample, List<MeshGeometry> geometries) {
    if (model.bones.isEmpty || geometries.isEmpty) return;

    _visitStamp++;
    final bones = model.bones;
    for (var i = 0; i < bones.length; i++) {
      _computeBoneWorld(i, sample);
    }

    for (var i = 0; i < bones.length; i++) {
      final b = bones[i].position;
      // skin = world * translate(-bindPos)
      final m = _skinMatrices[i]..setFrom(_worldMatrices[i]);
      m.translateByDouble(-b.x, -b.y, -b.z, 1.0);
    }

    final vertices = model.vertices;
    final boneCount = bones.length;
    for (var i = 0; i < vertices.length; i++) {
      final v = vertices[i];
      final vx = v.position.x;
      final vy = v.position.y;
      final vz = v.position.z;
      final nx = v.normal.x;
      final ny = v.normal.y;
      final nz = v.normal.z;

      var sx = 0.0;
      var sy = 0.0;
      var sz = 0.0;
      var snx = 0.0;
      var sny = 0.0;
      var snz = 0.0;

      void accumBone(int boneIndex, double w) {
        if (w == 0.0 || boneIndex < 0 || boneIndex >= boneCount) {
          sx += vx * w;
          sy += vy * w;
          sz += vz * w;
          snx += nx * w;
          sny += ny * w;
          snz += nz * w;
          return;
        }
        final s = _skinMatrices[boneIndex].storage;
        sx += (s[0] * vx + s[4] * vy + s[8] * vz + s[12]) * w;
        sy += (s[1] * vx + s[5] * vy + s[9] * vz + s[13]) * w;
        sz += (s[2] * vx + s[6] * vy + s[10] * vz + s[14]) * w;
        snx += (s[0] * nx + s[4] * ny + s[8] * nz) * w;
        sny += (s[1] * nx + s[5] * ny + s[9] * nz) * w;
        snz += (s[2] * nx + s[6] * ny + s[10] * nz) * w;
      }

      switch (v.deform) {
        case Bdef1(:final boneIndex):
          accumBone(boneIndex, 1.0);
        case Bdef2(:final bone1, :final bone2, :final weight):
          accumBone(bone1, weight);
          accumBone(bone2, 1.0 - weight);
        case Sdef(:final bone1, :final bone2, :final weight):
          // Phase B LBS approximation for SDEF.
          accumBone(bone1, weight);
          accumBone(bone2, 1.0 - weight);
        case Bdef4(:final boneIndices, :final weights):
        case Qdef(:final boneIndices, :final weights):
          var total = 0.0;
          for (var k = 0; k < 4; k++) {
            final w = weights[k];
            total += w;
            accumBone(boneIndices[k], w);
          }
          if (total > 1e-6 && (total - 1.0).abs() > 1e-3) {
            final inv = 1.0 / total;
            sx *= inv;
            sy *= inv;
            sz *= inv;
          }
      }

      final i3 = i * 3;
      _positions[i3] = sx;
      _positions[i3 + 1] = sy;
      _positions[i3 + 2] = sz;

      final nLen = math.sqrt(snx * snx + sny * sny + snz * snz);
      if (nLen > 1e-6) {
        final invN = 1.0 / nLen;
        _normals[i3] = snx * invN;
        _normals[i3 + 1] = sny * invN;
        _normals[i3 + 2] = snz * invN;
      } else {
        _normals[i3] = nx;
        _normals[i3 + 1] = ny;
        _normals[i3 + 2] = nz;
      }
    }

    for (final g in geometries) {
      g.updatePositions(_positions);
      g.updateNormals(_normals);
    }
  }

  void _computeBoneWorld(int index, VmdSample sample) {
    // State: 0 = unvisited, _visitStamp = done, -_visitStamp = visiting (cycle guard).
    final state = _visited[index];
    if (state == _visitStamp || state == -_visitStamp) return;
    _visited[index] = -_visitStamp;

    final bone = model.bones[index];
    final parentIdx = bone.parentBoneIndex;
    final hasParent = parentIdx >= 0 && parentIdx < model.bones.length;

    var lx = bone.position.x;
    var ly = bone.position.y;
    var lz = bone.position.z;
    if (hasParent) {
      _computeBoneWorld(parentIdx, sample);
      final parentPos = model.bones[parentIdx].position;
      lx -= parentPos.x;
      ly -= parentPos.y;
      lz -= parentPos.z;
    }

    final pose = sample.bonePoses[bone.name];
    final rot = Quaternion.identity();
    if (pose != null) {
      final (pos, q) = pose;
      lx += pos.x;
      ly += pos.y;
      lz += pos.z;
      rot.setValues(q.x, q.y, q.z, q.w);
      if (rot.length2 > 1e-12) {
        rot.normalize();
      } else {
        rot.setValues(0.0, 0.0, 0.0, 1.0);
      }
    }

    final local = Matrix4.compose(
      Vector3(lx, ly, lz),
      rot,
      Vector3(1.0, 1.0, 1.0),
    );
    if (hasParent) {
      _worldMatrices[index]
        ..setFrom(_worldMatrices[parentIdx])
        ..multiply(local);
    } else {
      _worldMatrices[index].setFrom(local);
    }
    _visited[index] = _visitStamp;
  }
}

/// Converts a [VmdCameraFrame] into eye position, look-at target, up vector,
/// vertical FOV (radians), and perspective flag for `flutter_scene`.
({
  Vector3 eye,
  Vector3 target,
  Vector3 up,
  double fovRadians,
  bool perspective,
}) vmdCameraTransform(VmdCameraFrame frame) {
  final target = Vector3(frame.position.x, frame.position.y, frame.position.z);
  final rot = Matrix4.identity()
    ..rotateY(frame.rotation.y)
    ..rotateX(frame.rotation.x)
    ..rotateZ(frame.rotation.z);
  final offset = rot.transform3(Vector3(0.0, 0.0, frame.distance));
  final up = rot.transform3(Vector3(0.0, 1.0, 0.0)).normalized();
  final eye = target + offset;
  final fov = (frame.viewAngle.clamp(10, 120)) * degrees2Radians;
  return (
    eye: eye,
    target: target,
    up: up,
    fovRadians: fov,
    perspective: frame.perspective,
  );
}
