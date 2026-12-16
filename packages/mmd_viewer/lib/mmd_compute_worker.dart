import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'mmd_animator.dart';
import 'mmd_compute_worker_web.dart'
    if (dart.library.isolate) 'mmd_compute_worker_native.dart';

/// Packs unit vertex normals (`FLOAT3`) into Filament's tangent-space
/// quaternion attribute (`FLOAT4` `(x, y, z, w)` where `q * (0, 0, 1) * q^-1 = N`).
Float32List packNormalsToTangentQuats(Float32List normals) {
  final count = normals.length ~/ 3;
  final outQuats = Float32List(count * 4);
  for (var i = 0; i < count; i++) {
    final nOff = i * 3;
    final qOff = i * 4;
    var nx = normals[nOff];
    var ny = normals[nOff + 1];
    var nz = normals[nOff + 2];
    final nLenSq = nx * nx + ny * ny + nz * nz;
    if (nLenSq > 1e-12) {
      final invN = 1.0 / math.sqrt(nLenSq);
      nx *= invN;
      ny *= invN;
      nz *= invN;
    } else {
      nx = 0.0;
      ny = 0.0;
      nz = 1.0;
    }

    if (nz >= -0.9999) {
      final qx = -ny;
      final qy = nx;
      final qw = 1.0 + nz;
      final invQ = 1.0 / math.sqrt(qx * qx + qy * qy + qw * qw);
      outQuats[qOff] = qx * invQ;
      outQuats[qOff + 1] = qy * invQ;
      outQuats[qOff + 2] = 0.0;
      outQuats[qOff + 3] = qw * invQ;
    } else {
      outQuats[qOff] = 1.0;
      outQuats[qOff + 1] = 0.0;
      outQuats[qOff + 2] = 0.0;
      outQuats[qOff + 3] = 0.0;
    }
  }
  return outQuats;
}

/// Result of evaluating a single MMD frame (morphs + bones + IK + physics +
/// CPU skinning + optional camera VMD) off the UI thread.
class MmdFrameResult {
  const MmdFrameResult({
    required this.modelGeneration,
    required this.positions,
    required this.normals,
    required this.tangentQuats,
    required this.uvUpdates,
    required this.materialColors,
    required this.camera,
    required this.vmdMicros,
    required this.morphMicros,
    required this.boneMicros,
    required this.physicsMicros,
    required this.skinMicros,
  });

  /// Matches the model generation that produced these buffers so stale
  /// in-flight frames after a model switch are safely ignored.
  final int modelGeneration;
  final List<Float32List> positions;
  final List<Float32List> normals;
  final List<Float32List> tangentQuats;
  final Map<int, Float32List> uvUpdates;
  final Float32List? materialColors;

  /// Optional camera pose `[eyeX, eyeY, eyeZ, tgtX, tgtY, tgtZ, upX, upY, upZ, fovRad]`.
  final Float32List? camera;

  final int vmdMicros;
  final int morphMicros;
  final int boneMicros;
  final int physicsMicros;
  final int skinMicros;
}

/// Asynchronous MMD compute worker: runs VMD sampling, morphs, Grant/IK,
/// physics, and CPU skinning on a persistent background `Isolate` on
/// Desktop/Mobile, or synchronously on Web.
abstract class MmdComputeWorker {
  factory MmdComputeWorker.create() => createPlatformComputeWorker();

  bool get isBusy;
  Stream<MmdFrameResult> get results;

  Future<void> init();

  void setModel({
    required int generation,
    required Uint8List pmxBytes,
    required List<RawSubmeshSpec> submeshes,
  });

  void registerMotion(String id, Uint8List vmdBytes);
  void unregisterMotion(String id);
  void clearMotions();
  void setCameraVmd(Uint8List? vmdBytes);
  void resetPhysics();

  /// Fires a non-blocking frame evaluation request if the worker is idle.
  /// Returns true if dispatched, false if a previous frame is still in flight.
  bool requestFrame({
    required String? motionId,
    required double frame,
    required double deltaSeconds,
    required bool physicsEnabled,
  });

  void dispose();
}
