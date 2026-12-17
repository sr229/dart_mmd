import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dart_mmd_parser/dart_mmd_parser.dart';

import 'mmd_animator.dart';
import 'mmd_compute_worker.dart';

MmdComputeWorker createPlatformComputeWorker() => _NativeMmdComputeWorker();

class _NativeMmdComputeWorker implements MmdComputeWorker {
  Isolate? _isolate;
  ReceivePort? _receivePort;
  SendPort? _workerSendPort;
  final StreamController<MmdFrameResult> _resultsController =
      StreamController<MmdFrameResult>.broadcast();
  Completer<void>? _readyCompleter;

  bool _busy = false;
  bool _disposed = false;
  int _modelGeneration = 0;

  /// Messages sent before the isolate answers are queued here and flushed
  /// in order once [init] receives the worker's send port, so callers may
  /// configure the worker (model, motions, camera) before calling [init].
  final List<Map<String, Object?>> _pendingMessages = [];

  void _send(Map<String, Object?> message) {
    final port = _workerSendPort;
    if (port == null) {
      if (!_disposed) _pendingMessages.add(message);
      return;
    }
    port.send(message);
  }

  @override
  bool get isBusy => _busy;

  @override
  Stream<MmdFrameResult> get results => _resultsController.stream;

  @override
  Future<void> init() async {
    if (_isolate != null || _disposed) return;
    _readyCompleter = Completer<void>();
    _receivePort = ReceivePort();
    _receivePort!.listen(_handleWorkerMessage);
    _isolate = await Isolate.spawn(
      _workerEntryPoint,
      _receivePort!.sendPort,
      debugName: 'mmd_compute_worker',
    );
    await _readyCompleter!.future;
    if (_pendingMessages.isNotEmpty) {
      final queued = List<Map<String, Object?>>.of(_pendingMessages);
      _pendingMessages.clear();
      for (final message in queued) {
        _send(message);
      }
    }
  }

  void _handleWorkerMessage(dynamic message) {
    if (_disposed) return;
    if (message is SendPort) {
      _workerSendPort = message;
      if (_readyCompleter != null && !_readyCompleter!.isCompleted) {
        _readyCompleter!.complete();
      }
      return;
    }
    if (message is Map<String, Object?> && message['type'] == 'frame') {
      _busy = false;
      final gen = message['gen'] as int;
      if (gen != _modelGeneration) return;

      final posTransfers = message['pos'] as List<Object?>;
      final normTransfers = message['norm'] as List<Object?>;
      final quatTransfers = message['quats'] as List<Object?>;
      final positions = [
        for (final t in posTransfers)
          (t as TransferableTypedData).materialize().asFloat32List(),
      ];
      final normals = [
        for (final t in normTransfers)
          (t as TransferableTypedData).materialize().asFloat32List(),
      ];
      final tangentQuats = [
        for (final t in quatTransfers)
          (t as TransferableTypedData).materialize().asFloat32List(),
      ];

      final rawUvs = message['uvs'] as Map<Object?, Object?>;
      final uvUpdates = <int, Float32List>{
        for (final e in rawUvs.entries)
          e.key as int: (e.value as TransferableTypedData)
              .materialize()
              .asFloat32List(),
      };

      final matTransfer = message['mat'] as TransferableTypedData?;
      final materialColors = matTransfer?.materialize().asFloat32List();
      final cam = message['cam'] as Float32List?;
      final timings = message['timings'] as Int32List;

      _resultsController.add(
        MmdFrameResult(
          modelGeneration: gen,
          positions: positions,
          normals: normals,
          tangentQuats: tangentQuats,
          uvUpdates: uvUpdates,
          materialColors: materialColors,
          camera: cam,
          vmdMicros: timings[0],
          morphMicros: timings[1],
          boneMicros: timings[2],
          physicsMicros: timings[3],
          skinMicros: timings[4],
        ),
      );
    }
  }

  @override
  void setModel({
    required int generation,
    required Uint8List pmxBytes,
    required List<RawSubmeshSpec> submeshes,
  }) {
    _modelGeneration = generation;
    _busy = false;
    if (_disposed) return;

    _send(<String, Object?>{
      'type': 'setModel',
      'gen': generation,
      'pmx': TransferableTypedData.fromList([pmxBytes]),
      'matIndices': Int32List.fromList([
        for (final s in submeshes) s.materialIndex,
      ]),
      'vertIndices': [
        for (final s in submeshes)
          TransferableTypedData.fromList([s.vertexIndices]),
      ],
      'bindUvs': [
        for (final s in submeshes)
          TransferableTypedData.fromList([s.bindTexCoords]),
      ],
      'baseDiffuses': [
        for (final s in submeshes) Float32List.fromList(s.baseDiffuse),
      ],
    });
  }

  @override
  void registerMotion(String id, Uint8List vmdBytes) {
    if (_disposed) return;
    _send(<String, Object?>{
      'type': 'registerMotion',
      'id': id,
      'vmd': TransferableTypedData.fromList([vmdBytes]),
    });
  }

  @override
  void unregisterMotion(String id) {
    _send(<String, Object?>{'type': 'unregisterMotion', 'id': id});
  }

  @override
  void clearMotions() {
    _send(const <String, Object?>{'type': 'clearMotions'});
  }

  @override
  void setCameraVmd(Uint8List? vmdBytes) {
    if (_disposed) return;
    _send(<String, Object?>{
      'type': 'setCameraVmd',
      'vmd': vmdBytes == null
          ? null
          : TransferableTypedData.fromList([vmdBytes]),
    });
  }

  @override
  void resetPhysics() {
    _send(const <String, Object?>{'type': 'resetPhysics'});
  }

  @override
  bool requestFrame({
    required String? motionId,
    required double frame,
    required double deltaSeconds,
    required bool physicsEnabled,
  }) {
    if (_busy || _disposed) return false;
    _busy = true;
    _send(<String, Object?>{
      'type': 'evaluate',
      'gen': _modelGeneration,
      'motionId': motionId,
      'frame': frame,
      'dt': deltaSeconds,
      'physics': physicsEnabled,
    });
    return true;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _workerSendPort?.send(const <String, Object?>{'type': 'shutdown'});
    _receivePort?.close();
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _receivePort = null;
    _workerSendPort = null;
    _resultsController.close();
  }
}

void _workerEntryPoint(SendPort mainPort) {
  final workerPort = ReceivePort();
  mainPort.send(workerPort.sendPort);

  MmdSkinningEvaluator? evaluator;
  List<RawSubmeshSpec> submeshes = const [];
  int currentGen = 0;
  final Map<String, VmdSampler> motionSamplers = {};
  VmdSampler? cameraSampler;
  final vmdWatch = Stopwatch();

  workerPort.listen((dynamic message) {
    if (message is! Map<String, Object?>) return;
    switch (message['type']) {
      case 'shutdown':
        // The physics backend holds a native world the collector cannot
        // reach; killing the isolate would drop the Dart side only.
        evaluator?.dispose();
        evaluator = null;
        workerPort.close();
        return;

      case 'setModel':
        currentGen = message['gen'] as int;
        final pmxBytes = (message['pmx'] as TransferableTypedData)
            .materialize()
            .asUint8List();
        final model = PmxModel.parse(pmxBytes);
        // Replacing the evaluator must retire its physics world first, or
        // every model loaded in a session leaves one behind.
        evaluator?.dispose();
        evaluator = MmdSkinningEvaluator(model);

        final matIndices = message['matIndices'] as Int32List;
        final vertIndicesList = message['vertIndices'] as List<Object?>;
        final bindUvsList = message['bindUvs'] as List<Object?>;
        final baseDiffusesList = message['baseDiffuses'] as List<Object?>;
        submeshes = [
          for (var i = 0; i < matIndices.length; i++)
            RawSubmeshSpec(
              materialIndex: matIndices[i],
              vertexIndices: (vertIndicesList[i] as TransferableTypedData)
                  .materialize()
                  .asInt32List(),
              bindTexCoords: (bindUvsList[i] as TransferableTypedData)
                  .materialize()
                  .asFloat32List(),
              baseDiffuse: baseDiffusesList[i] as Float32List,
            ),
        ];
        return;

      case 'registerMotion':
        final id = message['id'] as String;
        final vmdBytes = (message['vmd'] as TransferableTypedData)
            .materialize()
            .asUint8List();
        motionSamplers[id] = VmdSampler(VmdModel.parse(vmdBytes));
        return;

      case 'unregisterMotion':
        motionSamplers.remove(message['id'] as String);
        return;

      case 'clearMotions':
        motionSamplers.clear();
        return;

      case 'setCameraVmd':
        final raw = message['vmd'] as TransferableTypedData?;
        if (raw == null) {
          cameraSampler = null;
        } else {
          cameraSampler = VmdSampler(
            VmdModel.parse(raw.materialize().asUint8List()),
          );
        }
        return;

      case 'resetPhysics':
        evaluator?.resetPhysics();
        return;

      case 'evaluate':
        final reqGen = message['gen'] as int;
        final motionId = message['motionId'] as String?;
        final frame = message['frame'] as double;
        final dt = message['dt'] as double;
        final physics = message['physics'] as bool;

        final ev = evaluator;
        final motionSampler = motionId == null
            ? null
            : motionSamplers[motionId];

        vmdWatch
          ..reset()
          ..start();
        final sample = motionSampler?.sample(frame);
        VmdCameraFrame? camFrame = sample?.camera;
        if (cameraSampler != null) {
          camFrame = cameraSampler!.sample(frame).camera;
        }
        final vmdMicros = vmdWatch.elapsedMicroseconds;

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

        if (ev == null ||
            submeshes.isEmpty ||
            sample == null ||
            reqGen != currentGen) {
          mainPort.send(<String, Object?>{
            'type': 'frame',
            'gen': reqGen,
            'pos': const <TransferableTypedData>[],
            'norm': const <TransferableTypedData>[],
            'quats': const <TransferableTypedData>[],
            'uvs': const <int, TransferableTypedData>{},
            'mat': null,
            'cam': camData,
            'timings': Int32List.fromList([vmdMicros, 0, 0, 0, 0]),
          });
          return;
        }

        final out = ev.evaluateRawFrame(
          sample,
          submeshes,
          deltaSeconds: dt,
          physicsEnabled: physics,
        );

        final quats = [
          for (final n in out.normals) packNormalsToTangentQuats(n),
        ];

        mainPort.send(<String, Object?>{
          'type': 'frame',
          'gen': reqGen,
          'pos': [
            for (final p in out.positions) TransferableTypedData.fromList([p]),
          ],
          'norm': [
            for (final n in out.normals) TransferableTypedData.fromList([n]),
          ],
          'quats': [
            for (final q in quats) TransferableTypedData.fromList([q]),
          ],
          'uvs': {
            for (final e in out.uvUpdates.entries)
              e.key: TransferableTypedData.fromList([e.value]),
          },
          'mat': out.materialColors == null
              ? null
              : TransferableTypedData.fromList([out.materialColors!]),
          'cam': camData,
          'timings': Int32List.fromList([
            vmdMicros,
            ev.lastMorphPassMicros,
            ev.lastBonePassMicros,
            ev.lastPhysicsMicros,
            ev.lastSkinPassMicros,
          ]),
        });
        return;
    }
  });
}
