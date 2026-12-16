import 'dart:async';
import 'dart:typed_data';

import 'package:dart_mmd_parser/dart_mmd_parser.dart';

import 'mmd_animator.dart';
import 'mmd_compute_worker.dart';

MmdComputeWorker createPlatformComputeWorker() => _WebMmdComputeWorker();

/// In-process fallback for Flutter Web where `Isolate.spawn` is unavailable.
class _WebMmdComputeWorker implements MmdComputeWorker {
  final StreamController<MmdFrameResult> _resultsController =
      StreamController<MmdFrameResult>.broadcast();
  final Map<String, VmdSampler> _motionSamplers = {};
  final Stopwatch _vmdWatch = Stopwatch();

  MmdSkinningEvaluator? _evaluator;
  List<RawSubmeshSpec> _submeshes = const [];
  VmdSampler? _cameraSampler;
  int _modelGeneration = 0;
  bool _disposed = false;

  @override
  bool get isBusy => false;

  @override
  Stream<MmdFrameResult> get results => _resultsController.stream;

  @override
  Future<void> init() async {}

  @override
  void setModel({
    required int generation,
    required Uint8List pmxBytes,
    required List<RawSubmeshSpec> submeshes,
  }) {
    _modelGeneration = generation;
    // Rapier keeps its world on the WASM heap, which the Dart collector does
    // not own, so the outgoing evaluator has to retire explicitly.
    _evaluator?.dispose();
    _evaluator = MmdSkinningEvaluator(PmxModel.parse(pmxBytes));
    _submeshes = submeshes;
  }

  @override
  void registerMotion(String id, Uint8List vmdBytes) {
    _motionSamplers[id] = VmdSampler(VmdModel.parse(vmdBytes));
  }

  @override
  void unregisterMotion(String id) {
    _motionSamplers.remove(id);
  }

  @override
  void clearMotions() {
    _motionSamplers.clear();
  }

  @override
  void setCameraVmd(Uint8List? vmdBytes) {
    _cameraSampler = vmdBytes == null
        ? null
        : VmdSampler(VmdModel.parse(vmdBytes));
  }

  @override
  void resetPhysics() {
    _evaluator?.resetPhysics();
  }

  @override
  bool requestFrame({
    required String? motionId,
    required double frame,
    required double deltaSeconds,
    required bool physicsEnabled,
  }) {
    if (_disposed) return false;
    final ev = _evaluator;
    final motionSampler = motionId == null ? null : _motionSamplers[motionId];

    _vmdWatch
      ..reset()
      ..start();
    final sample = motionSampler?.sample(frame);
    VmdCameraFrame? camFrame = sample?.camera;
    if (_cameraSampler != null) {
      camFrame = _cameraSampler!.sample(frame).camera;
    }
    final vmdMicros = _vmdWatch.elapsedMicroseconds;

    Float32List? camData;
    if (camFrame != null) {
      final c = vmdCameraTransform(camFrame);
      camData = Float32List.fromList([
        c.eye.x,
        c.eye.y,
        c.eye.z,
        c.target.x,
        c.target.y,
        c.target.z,
        c.up.x,
        c.up.y,
        c.up.z,
        c.fovRadians,
      ]);
    }

    if (ev == null || _submeshes.isEmpty || sample == null) {
      _resultsController.add(
        MmdFrameResult(
          modelGeneration: _modelGeneration,
          positions: const [],
          normals: const [],
          tangentQuats: const [],
          uvUpdates: const {},
          materialColors: null,
          camera: camData,
          vmdMicros: vmdMicros,
          morphMicros: 0,
          boneMicros: 0,
          physicsMicros: 0,
          skinMicros: 0,
        ),
      );
      return true;
    }

    final out = ev.evaluateRawFrame(
      sample,
      _submeshes,
      deltaSeconds: deltaSeconds,
      physicsEnabled: physicsEnabled,
    );

    _resultsController.add(
      MmdFrameResult(
        modelGeneration: _modelGeneration,
        positions: out.positions,
        normals: out.normals,
        tangentQuats: [
          for (final n in out.normals) packNormalsToTangentQuats(n),
        ],
        uvUpdates: out.uvUpdates,
        materialColors: out.materialColors,
        camera: camData,
        vmdMicros: vmdMicros,
        morphMicros: ev.lastMorphPassMicros,
        boneMicros: ev.lastBonePassMicros,
        physicsMicros: ev.lastPhysicsMicros,
        skinMicros: ev.lastSkinPassMicros,
      ),
    );
    return true;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _evaluator?.dispose();
    _evaluator = null;
    _resultsController.close();
  }
}
