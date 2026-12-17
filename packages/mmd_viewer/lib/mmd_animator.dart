import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dart_mmd_parser/dart_mmd_parser.dart';
import 'package:vector_math/vector_math.dart';

import 'mmd_physics_backend.dart';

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
    this.bytes,
  }) : sampler = VmdSampler(vmd),
       maxFrame = _computeMaxFrame(vmd);

  final String id;
  final String name;
  final VmdModel vmd;

  /// Raw VMD file bytes, kept so a newly added actor's worker can
  /// re-register this motion without re-reading the file.
  final Uint8List? bytes;
  final VmdSampler sampler;
  final int maxFrame;
  MmdAudioTrack? audio;

  bool get hasBones => vmd.boneFrames.isNotEmpty;
  bool get hasMorphs => vmd.morphFrames.isNotEmpty;
  bool get hasCamera => vmd.cameraFrames.isNotEmpty;
  bool get isCameraOnly => hasCamera && !hasBones && !hasMorphs;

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

/// GPU-free submesh descriptor passed to a background compute isolate.
class RawSubmeshSpec {
  const RawSubmeshSpec({
    required this.materialIndex,
    required this.vertexIndices,
    required this.bindTexCoords,
    required this.baseDiffuse,
  });

  final int materialIndex;
  final Int32List vertexIndices;
  final Float32List bindTexCoords;
  final Float32List baseDiffuse; // [r, g, b, a]
}

/// GPU-free output of a single evaluated MMD frame.
class RawFrameOutput {
  const RawFrameOutput({
    required this.positions,
    required this.normals,
    required this.uvUpdates,
    required this.materialColors,
  });

  final List<Float32List> positions;
  final List<Float32List> normals;
  final Map<int, Float32List> uvUpdates;
  final Float32List? materialColors;
}

/// Evaluates [VmdSample] morphs (Group, Flip, Vertex, Bone, UV0, Material),
/// bone poses (Inherit/Grant + CCD IK + optional physics), and CPU Linear Blend
/// Skinning (LBS), pushing compacted per-material updates to [PmxSubmesh]es.
class MmdSkinningEvaluator {
  MmdSkinningEvaluator(this.model)
    : _positions = Float32List(model.vertices.length * 3),
      _normals = Float32List(model.vertices.length * 3),
      _bindPositions = Float32List(model.vertices.length * 3),
      _morphedPositions = Float32List(model.vertices.length * 3),
      _bindNormals = Float32List(model.vertices.length * 3),
      _uvOffsets = Float32List(model.vertices.length * 2),
      _morphIndexByName = {
        for (var i = 0; i < model.morphs.length; i++) model.morphs[i].name: i,
      },
      _effectiveMorphWeights = Float32List(model.morphs.length),
      _bindOffsets = List<Vector3>.generate(model.bones.length, (i) {
        final b = model.bones[i];
        final p = b.parentBoneIndex;
        if (p >= 0 && p < model.bones.length) {
          final pb = model.bones[p].position;
          return Vector3(
            b.position.x - pb.x,
            b.position.y - pb.y,
            b.position.z - pb.z,
          );
        }
        return Vector3(b.position.x, b.position.y, b.position.z);
      }),
      _vmdTrans = List<Vector3>.generate(
        model.bones.length,
        (_) => Vector3.zero(),
      ),
      _vmdRot = List<Quaternion>.generate(
        model.bones.length,
        (_) => Quaternion.identity(),
      ),
      _ikRot = List<Quaternion>.generate(
        model.bones.length,
        (_) => Quaternion.identity(),
      ),
      _finalTrans = List<Vector3>.generate(
        model.bones.length,
        (_) => Vector3.zero(),
      ),
      _finalRot = List<Quaternion>.generate(
        model.bones.length,
        (_) => Quaternion.identity(),
      ),
      _worldMatrices = List<Matrix4>.generate(
        model.bones.length,
        (_) => Matrix4.identity(),
      ),
      _skinMatrices = List<Matrix4>.generate(
        model.bones.length,
        (_) => Matrix4.identity(),
      ),
      _evalOrder = _buildEvalOrder(model.bones),
      _children = _buildChildren(model.bones),
      _physics = createMmdPhysicsBackend(model) {
    for (var i = 0; i < model.vertices.length; i++) {
      final v = model.vertices[i];
      _bindPositions[i * 3] = v.position.x;
      _bindPositions[i * 3 + 1] = v.position.y;
      _bindPositions[i * 3 + 2] = v.position.z;
      _bindNormals[i * 3] = v.normal.x;
      _bindNormals[i * 3 + 1] = v.normal.y;
      _bindNormals[i * 3 + 2] = v.normal.z;
    }
    _morphedPositions.setAll(0, _bindPositions);
  }

  final PmxModel model;
  final Float32List _positions;
  final Float32List _normals;
  final Float32List _bindPositions;
  final Float32List _morphedPositions;
  final Float32List _bindNormals;
  final Float32List _uvOffsets;
  final Map<String, int> _morphIndexByName;
  final Float32List _effectiveMorphWeights;
  final List<Vector3> _bindOffsets;
  final List<Vector3> _vmdTrans;
  final List<Quaternion> _vmdRot;
  final List<Quaternion> _ikRot;
  final List<Vector3> _finalTrans;
  final List<Quaternion> _finalRot;
  final List<Matrix4> _worldMatrices;
  final List<Matrix4> _skinMatrices;
  final List<int> _evalOrder;
  final List<List<int>> _children;
  final MmdPhysicsBackend _physics;

  bool _hasActiveUvMorph = false;
  bool _hasActiveMaterialMorph = false;
  List<bool> _rawSubmeshUvDirty = const [];

  final Stopwatch _perfStopwatch = Stopwatch();
  int lastMorphPassMicros = 0;
  int lastBonePassMicros = 0;
  int lastPhysicsMicros = 0;
  int lastSkinPassMicros = 0;

  bool get hasPhysics => _physics.hasPhysics;

  /// Which engine is actually driving the bones — `jolt`, `rapier`, or `pbd`
  /// when a native library refused to load. Worth showing: the whole point of
  /// the backend split is invisible at runtime otherwise, and a silent fallback
  /// to the old solver looks exactly like "Jolt is running but feels wrong".
  String get physicsImplementation => _physics.implementationName;

  /// Resets simulated physics bones to their current animated rest pose.
  void resetPhysics() {
    _physics.reset(_worldMatrices);
  }

  /// Frees the physics backend's native world.
  ///
  /// Loading another PMX replaces the evaluator, and Jolt keeps its world in
  /// process-wide native memory that the Dart garbage collector cannot reach,
  /// so every model switch without this leaks a world until the app exits.
  void dispose() => _physics.dispose();

  static List<int> _buildEvalOrder(List<PmxBone> bones) {
    final indices = List<int>.generate(bones.length, (i) => i);
    indices.sort((a, b) {
      final layerCmp = bones[a].layer.compareTo(bones[b].layer);
      return layerCmp != 0 ? layerCmp : a.compareTo(b);
    });
    return indices;
  }

  static List<List<int>> _buildChildren(List<PmxBone> bones) {
    final children = List<List<int>>.generate(bones.length, (_) => <int>[]);
    for (var i = 0; i < bones.length; i++) {
      final p = bones[i].parentBoneIndex;
      if (p >= 0 && p < bones.length && p != i) {
        children[p].add(i);
      }
    }
    return children;
  }

  /// Expands raw [morphWeights] (by morph name) into per-morph effective
  /// weights, resolving Group (type 0) and Flip (type 9) morphs recursively.
  Float32List evaluateMorphWeights(Map<String, double> morphWeights) {
    _effectiveMorphWeights.fillRange(0, _effectiveMorphWeights.length, 0.0);
    if (morphWeights.isEmpty || model.morphs.isEmpty) {
      return _effectiveMorphWeights;
    }
    for (final entry in morphWeights.entries) {
      final weight = entry.value;
      if (weight.abs() <= 1e-5) continue;
      final idx = _morphIndexByName[entry.key];
      if (idx == null) continue;
      _accumulateMorphWeight(idx, weight, 0);
    }
    return _effectiveMorphWeights;
  }

  void _accumulateMorphWeight(int morphIndex, double weight, int depth) {
    if (depth > 8 ||
        morphIndex < 0 ||
        morphIndex >= model.morphs.length ||
        weight.abs() <= 1e-5) {
      return;
    }
    final morph = model.morphs[morphIndex];
    if (morph.type == 0) {
      // Group morph: recursively distribute weighted influence to children.
      for (final off in morph.offsets) {
        if (off is GroupMorphOffset) {
          _accumulateMorphWeight(
            off.morphIndex,
            weight * off.influence,
            depth + 1,
          );
        }
      }
    } else if (morph.type == 9) {
      // Flip morph (PMX 2.1): select discrete child based on weight in [0, 1].
      if (morph.offsets.isNotEmpty) {
        final clamped = weight.clamp(0.0, 1.0);
        final pick = (clamped * morph.offsets.length).floor().clamp(
          0,
          morph.offsets.length - 1,
        );
        final off = morph.offsets[pick];
        if (off is FlipMorphOffset) {
          _accumulateMorphWeight(off.morphIndex, off.influence, depth + 1);
        }
      }
    } else {
      _effectiveMorphWeights[morphIndex] += weight;
    }
  }

  /// Computes morphed bind-space vertex positions from [morphWeights].
  Float32List evaluateMorphedPositions(Map<String, double> morphWeights) {
    evaluateMorphWeights(morphWeights);
    _morphedPositions.setAll(0, _bindPositions);
    final vertCount = model.vertices.length;
    for (var mi = 0; mi < model.morphs.length; mi++) {
      final w = _effectiveMorphWeights[mi];
      if (w.abs() <= 1e-5) continue;
      final morph = model.morphs[mi];
      if (morph.type != 1) continue;
      for (final off in morph.offsets) {
        if (off is VertexMorphOffset) {
          final vi = off.vertexIndex;
          if (vi < 0 || vi >= vertCount) continue;
          final i3 = vi * 3;
          _morphedPositions[i3] += off.translation.x * w;
          _morphedPositions[i3 + 1] += off.translation.y * w;
          _morphedPositions[i3 + 2] += off.translation.z * w;
        }
      }
    }
    return _morphedPositions;
  }

  /// Evaluates bone world matrices for [sample] (including Bone morphs,
  /// Inherit/Grant, and CCD IK).
  List<Matrix4> evaluateBoneWorlds(
    VmdSample sample, {
    bool morphsAlreadyExpanded = false,
  }) {
    final bones = model.bones;
    final boneCount = bones.length;
    if (boneCount == 0) return _worldMatrices;

    if (!morphsAlreadyExpanded) {
      evaluateMorphWeights(sample.morphWeights);
    }

    // 1. Seed per-bone VMD local translation & rotation, reset IK rotations.
    for (var i = 0; i < boneCount; i++) {
      _ikRot[i].setValues(0.0, 0.0, 0.0, 1.0);
      final pose = sample.bonePoses[bones[i].name];
      if (pose != null) {
        final (pos, q) = pose;
        _vmdTrans[i].setValues(pos.x, pos.y, pos.z);
        _vmdRot[i].setValues(q.x, q.y, q.z, q.w);
        if (_vmdRot[i].length2 > 1e-12) {
          _vmdRot[i].normalize();
        } else {
          _vmdRot[i].setValues(0.0, 0.0, 0.0, 1.0);
        }
      } else {
        _vmdTrans[i].setZero();
        _vmdRot[i].setValues(0.0, 0.0, 0.0, 1.0);
      }
      _finalTrans[i].setFrom(_vmdTrans[i]);
      _finalRot[i].setFrom(_vmdRot[i]);
    }

    // 1b. Apply Bone morphs (type 2) onto local bone translation/rotation.
    for (var mi = 0; mi < model.morphs.length; mi++) {
      final w = _effectiveMorphWeights[mi];
      if (w.abs() <= 1e-5) continue;
      final morph = model.morphs[mi];
      if (morph.type != 2) continue;
      for (final off in morph.offsets) {
        if (off is BoneMorphOffset) {
          final bi = off.boneIndex;
          if (bi < 0 || bi >= boneCount) continue;
          _vmdTrans[bi].x += off.translation.x * w;
          _vmdTrans[bi].y += off.translation.y * w;
          _vmdTrans[bi].z += off.translation.z * w;
          final mq = Quaternion(
            off.rotation.x,
            off.rotation.y,
            off.rotation.z,
            off.rotation.w,
          );
          if (mq.length2 > 1e-12) {
            mq.normalize();
            final scaled = _scaleQuaternion(mq, w);
            _vmdRot[bi]
              ..setFrom(_vmdRot[bi] * scaled)
              ..normalize();
          }
        }
      }
    }

    // 2. Initial FK + Grant world pass so every effector bone (even when its
    //    index is higher than its IK bone, e.g. 左つま先 [13] > 左つま先ＩＫ [12])
    //    has an up-to-date current-frame world transform before IK runs.
    for (final i in _evalOrder) {
      _applyGrant(i);
      _updateBoneWorldSingle(i);
    }

    // 3. Evaluate bones in PMX (layer, index) order: Grant -> World -> CCD IK.
    for (final i in _evalOrder) {
      _applyGrant(i);
      _updateBoneWorldSingle(i);
      final bone = bones[i];
      if (PmxBoneFlags.has(bone.flags, PmxBoneFlags.ik) && bone.ik != null) {
        final enabled = sample.ikEnabled[bone.name] ?? true;
        if (enabled) {
          _solveCcdIk(i, bone.ik!);
        }
      }
    }

    // 4. Final Grant + World pass so any inherit bone referencing an IK link
    //    (regardless of index order) picks up the solved IK transforms.
    for (final i in _evalOrder) {
      _applyGrant(i);
      _updateBoneWorldSingle(i);
    }

    return _worldMatrices;
  }

  /// Pure-Dart (GPU-free) frame evaluation for use inside a background Isolate.
  ///
  /// Returns freshly allocated per-submesh [Float32List] buffers ready to wrap
  /// in `TransferableTypedData` with zero GPU/UI-thread calls.
  RawFrameOutput evaluateRawFrame(
    VmdSample sample,
    List<RawSubmeshSpec> specs, {
    double deltaSeconds = 0.0,
    bool physicsEnabled = true,
  }) {
    final bones = model.bones;
    final boneCount = bones.length;

    // 1. Expand morphs & Vertex morphs.
    _perfStopwatch
      ..reset()
      ..start();
    evaluateMorphedPositions(sample.morphWeights);
    final uvUpdates = _computeRawUvMorphs(specs);
    final materialColors = _computeRawMaterialMorphs(specs);
    lastMorphPassMicros = _perfStopwatch.elapsedMicroseconds;

    // 2. Bone hierarchy + Grant + CCD IK + Physics.
    if (boneCount > 0) {
      _perfStopwatch
        ..reset()
        ..start();
      evaluateBoneWorlds(sample, morphsAlreadyExpanded: true);
      lastBonePassMicros = _perfStopwatch.elapsedMicroseconds;

      _perfStopwatch
        ..reset()
        ..start();
      if (physicsEnabled && _physics.hasPhysics && deltaSeconds > 0.0) {
        _physics.step(deltaSeconds, _worldMatrices);
      }
      lastPhysicsMicros = _perfStopwatch.elapsedMicroseconds;

      _perfStopwatch
        ..reset()
        ..start();
      for (var i = 0; i < boneCount; i++) {
        final b = bones[i].position;
        final m = _skinMatrices[i]..setFrom(_worldMatrices[i]);
        m.translateByDouble(-b.x, -b.y, -b.z, 1.0);
      }
    } else {
      lastBonePassMicros = 0;
      lastPhysicsMicros = 0;
      _perfStopwatch
        ..reset()
        ..start();
    }

    // 3. CPU Linear Blend Skinning.
    _skinVerticesToGlobalBuffers(boneCount);

    // 4. Pack per-submesh Float32Lists for zero-copy transfer.
    final outPositions = <Float32List>[];
    final outNormals = <Float32List>[];
    for (final spec in specs) {
      final vIdx = spec.vertexIndices;
      final pos = Float32List(vIdx.length * 3);
      final norm = Float32List(vIdx.length * 3);
      for (var i = 0; i < vIdx.length; i++) {
        final g3 = vIdx[i] * 3;
        final l3 = i * 3;
        pos[l3] = _positions[g3];
        pos[l3 + 1] = _positions[g3 + 1];
        pos[l3 + 2] = _positions[g3 + 2];
        norm[l3] = _normals[g3];
        norm[l3 + 1] = _normals[g3 + 1];
        norm[l3 + 2] = _normals[g3 + 2];
      }
      outPositions.add(pos);
      outNormals.add(norm);
    }
    lastSkinPassMicros = _perfStopwatch.elapsedMicroseconds;

    return RawFrameOutput(
      positions: outPositions,
      normals: outNormals,
      uvUpdates: uvUpdates,
      materialColors: materialColors,
    );
  }

  void _skinVerticesToGlobalBuffers(int boneCount) {
    final vertices = model.vertices;
    final vertCount = vertices.length;
    for (var i = 0; i < vertCount; i++) {
      final i3 = i * 3;
      final vx = _morphedPositions[i3];
      final vy = _morphedPositions[i3 + 1];
      final vz = _morphedPositions[i3 + 2];
      final v = vertices[i];
      final nx = v.normal.x;
      final ny = v.normal.y;
      final nz = v.normal.z;

      if (boneCount == 0) {
        _positions[i3] = vx;
        _positions[i3 + 1] = vy;
        _positions[i3 + 2] = vz;
        _normals[i3] = nx;
        _normals[i3 + 1] = ny;
        _normals[i3 + 2] = nz;
        continue;
      }

      double sx = 0.0;
      double sy = 0.0;
      double sz = 0.0;
      double snx = 0.0;
      double sny = 0.0;
      double snz = 0.0;

      final deform = v.deform;
      if (deform is Bdef1) {
        final bi = deform.boneIndex;
        if (bi >= 0 && bi < boneCount) {
          final s = _skinMatrices[bi].storage;
          sx = s[0] * vx + s[4] * vy + s[8] * vz + s[12];
          sy = s[1] * vx + s[5] * vy + s[9] * vz + s[13];
          sz = s[2] * vx + s[6] * vy + s[10] * vz + s[14];
          snx = s[0] * nx + s[4] * ny + s[8] * nz;
          sny = s[1] * nx + s[5] * ny + s[9] * nz;
          snz = s[2] * nx + s[6] * ny + s[10] * nz;
        } else {
          sx = vx;
          sy = vy;
          sz = vz;
          snx = nx;
          sny = ny;
          snz = nz;
        }
      } else if (deform is Bdef2) {
        final b1 = deform.bone1;
        final b2 = deform.bone2;
        final w1 = deform.weight;
        final w2 = 1.0 - w1;
        if (b1 >= 0 && b1 < boneCount) {
          final s = _skinMatrices[b1].storage;
          sx += (s[0] * vx + s[4] * vy + s[8] * vz + s[12]) * w1;
          sy += (s[1] * vx + s[5] * vy + s[9] * vz + s[13]) * w1;
          sz += (s[2] * vx + s[6] * vy + s[10] * vz + s[14]) * w1;
          snx += (s[0] * nx + s[4] * ny + s[8] * nz) * w1;
          sny += (s[1] * nx + s[5] * ny + s[9] * nz) * w1;
          snz += (s[2] * nx + s[6] * ny + s[10] * nz) * w1;
        } else {
          sx += vx * w1;
          sy += vy * w1;
          sz += vz * w1;
          snx += nx * w1;
          sny += ny * w1;
          snz += nz * w1;
        }
        if (w2 != 0.0) {
          if (b2 >= 0 && b2 < boneCount) {
            final s = _skinMatrices[b2].storage;
            sx += (s[0] * vx + s[4] * vy + s[8] * vz + s[12]) * w2;
            sy += (s[1] * vx + s[5] * vy + s[9] * vz + s[13]) * w2;
            sz += (s[2] * vx + s[6] * vy + s[10] * vz + s[14]) * w2;
            snx += (s[0] * nx + s[4] * ny + s[8] * nz) * w2;
            sny += (s[1] * nx + s[5] * ny + s[9] * nz) * w2;
            snz += (s[2] * nx + s[6] * ny + s[10] * nz) * w2;
          } else {
            sx += vx * w2;
            sy += vy * w2;
            sz += vz * w2;
            snx += nx * w2;
            sny += ny * w2;
            snz += nz * w2;
          }
        }
      } else if (deform is Sdef) {
        final b1 = deform.bone1;
        final b2 = deform.bone2;
        final w1 = deform.weight;
        final w2 = 1.0 - w1;
        if (b1 >= 0 && b1 < boneCount) {
          final s = _skinMatrices[b1].storage;
          sx += (s[0] * vx + s[4] * vy + s[8] * vz + s[12]) * w1;
          sy += (s[1] * vx + s[5] * vy + s[9] * vz + s[13]) * w1;
          sz += (s[2] * vx + s[6] * vy + s[10] * vz + s[14]) * w1;
          snx += (s[0] * nx + s[4] * ny + s[8] * nz) * w1;
          sny += (s[1] * nx + s[5] * ny + s[9] * nz) * w1;
          snz += (s[2] * nx + s[6] * ny + s[10] * nz) * w1;
        } else {
          sx += vx * w1;
          sy += vy * w1;
          sz += vz * w1;
          snx += nx * w1;
          sny += ny * w1;
          snz += nz * w1;
        }
        if (w2 != 0.0) {
          if (b2 >= 0 && b2 < boneCount) {
            final s = _skinMatrices[b2].storage;
            sx += (s[0] * vx + s[4] * vy + s[8] * vz + s[12]) * w2;
            sy += (s[1] * vx + s[5] * vy + s[9] * vz + s[13]) * w2;
            sz += (s[2] * vx + s[6] * vy + s[10] * vz + s[14]) * w2;
            snx += (s[0] * nx + s[4] * ny + s[8] * nz) * w2;
            sny += (s[1] * nx + s[5] * ny + s[9] * nz) * w2;
            snz += (s[2] * nx + s[6] * ny + s[10] * nz) * w2;
          } else {
            sx += vx * w2;
            sy += vy * w2;
            sz += vz * w2;
            snx += nx * w2;
            sny += ny * w2;
            snz += nz * w2;
          }
        }
      } else {
        final List<int> boneIndices;
        final List<double> weights;
        if (deform is Bdef4) {
          boneIndices = deform.boneIndices;
          weights = deform.weights;
        } else {
          final q = deform as Qdef;
          boneIndices = q.boneIndices;
          weights = q.weights;
        }
        var total = 0.0;
        for (var k = 0; k < 4; k++) {
          final w = weights[k];
          if (w == 0.0) continue;
          total += w;
          final bi = boneIndices[k];
          if (bi >= 0 && bi < boneCount) {
            final s = _skinMatrices[bi].storage;
            sx += (s[0] * vx + s[4] * vy + s[8] * vz + s[12]) * w;
            sy += (s[1] * vx + s[5] * vy + s[9] * vz + s[13]) * w;
            sz += (s[2] * vx + s[6] * vy + s[10] * vz + s[14]) * w;
            snx += (s[0] * nx + s[4] * ny + s[8] * nz) * w;
            sny += (s[1] * nx + s[5] * ny + s[9] * nz) * w;
            snz += (s[2] * nx + s[6] * ny + s[10] * nz) * w;
          } else {
            sx += vx * w;
            sy += vy * w;
            sz += vz * w;
            snx += nx * w;
            sny += ny * w;
            snz += nz * w;
          }
        }
        if (total > 1e-6 && (total - 1.0).abs() > 1e-3) {
          final inv = 1.0 / total;
          sx *= inv;
          sy *= inv;
          sz *= inv;
        }
      }

      _positions[i3] = sx;
      _positions[i3 + 1] = sy;
      _positions[i3 + 2] = sz;

      final nLenSq = snx * snx + sny * sny + snz * snz;
      if (nLenSq > 1e-12) {
        final invN = 1.0 / math.sqrt(nLenSq);
        _normals[i3] = snx * invN;
        _normals[i3 + 1] = sny * invN;
        _normals[i3 + 2] = snz * invN;
      } else {
        _normals[i3] = nx;
        _normals[i3 + 1] = ny;
        _normals[i3 + 2] = nz;
      }
    }
  }

  Map<int, Float32List> _computeRawUvMorphs(List<RawSubmeshSpec> specs) {
    final updates = <int, Float32List>{};
    if (_rawSubmeshUvDirty.length != specs.length) {
      _rawSubmeshUvDirty = List<bool>.filled(specs.length, false);
    }

    var anyUv = false;
    final vertCount = model.vertices.length;
    for (var mi = 0; mi < model.morphs.length; mi++) {
      final w = _effectiveMorphWeights[mi];
      if (w.abs() <= 1e-5) continue;
      final morph = model.morphs[mi];
      if (morph.type != 3) continue;
      if (!anyUv) {
        _uvOffsets.fillRange(0, _uvOffsets.length, 0.0);
        anyUv = true;
      }
      for (final off in morph.offsets) {
        if (off is UvMorphOffset) {
          final vi = off.vertexIndex;
          if (vi < 0 || vi >= vertCount) continue;
          final i2 = vi * 2;
          _uvOffsets[i2] += off.uvOffset.x * w;
          _uvOffsets[i2 + 1] += off.uvOffset.y * w;
        }
      }
    }

    if (!anyUv && !_hasActiveUvMorph) return updates;
    _hasActiveUvMorph = anyUv;

    for (var si = 0; si < specs.length; si++) {
      final spec = specs[si];
      if (!anyUv) {
        if (_rawSubmeshUvDirty[si]) {
          updates[si] = Float32List.fromList(spec.bindTexCoords);
          _rawSubmeshUvDirty[si] = false;
        }
        continue;
      }
      final vIdx = spec.vertexIndices;
      final bindUv = spec.bindTexCoords;
      final outUv = Float32List(bindUv.length);
      var changed = false;
      for (var i = 0; i < vIdx.length; i++) {
        final g2 = vIdx[i] * 2;
        final du = _uvOffsets[g2];
        final dv = _uvOffsets[g2 + 1];
        final l2 = i * 2;
        outUv[l2] = bindUv[l2] + du;
        outUv[l2 + 1] = bindUv[l2 + 1] + dv;
        if (du != 0.0 || dv != 0.0) changed = true;
      }
      if (changed || _rawSubmeshUvDirty[si]) {
        updates[si] = outUv;
        _rawSubmeshUvDirty[si] = changed;
      }
    }
    return updates;
  }

  Float32List? _computeRawMaterialMorphs(List<RawSubmeshSpec> specs) {
    var anyMat = false;
    for (var mi = 0; mi < model.morphs.length; mi++) {
      if (_effectiveMorphWeights[mi].abs() > 1e-5 &&
          model.morphs[mi].type == 8) {
        anyMat = true;
        break;
      }
    }
    if (!anyMat && !_hasActiveMaterialMorph) return null;
    _hasActiveMaterialMorph = anyMat;

    final out = Float32List(specs.length * 4);
    for (var si = 0; si < specs.length; si++) {
      final b = specs[si].baseDiffuse;
      out[si * 4] = b[0];
      out[si * 4 + 1] = b[1];
      out[si * 4 + 2] = b[2];
      out[si * 4 + 3] = b[3];
    }

    if (anyMat) {
      for (var mi = 0; mi < model.morphs.length; mi++) {
        final w = _effectiveMorphWeights[mi];
        if (w.abs() <= 1e-5) continue;
        final morph = model.morphs[mi];
        if (morph.type != 8) continue;
        for (final off in morph.offsets) {
          if (off is MaterialMorphOffset && off.operation == 0) {
            final d = off.diffuse;
            final mr = 1.0 + (d.x - 1.0) * w;
            final mg = 1.0 + (d.y - 1.0) * w;
            final mb = 1.0 + (d.z - 1.0) * w;
            final ma = 1.0 + (d.w - 1.0) * w;
            for (var si = 0; si < specs.length; si++) {
              if (off.materialIndex == -1 ||
                  off.materialIndex == specs[si].materialIndex) {
                final o = si * 4;
                out[o] *= mr;
                out[o + 1] *= mg;
                out[o + 2] *= mb;
                out[o + 3] *= ma;
              }
            }
          }
        }
      }
      for (var mi = 0; mi < model.morphs.length; mi++) {
        final w = _effectiveMorphWeights[mi];
        if (w.abs() <= 1e-5) continue;
        final morph = model.morphs[mi];
        if (morph.type != 8) continue;
        for (final off in morph.offsets) {
          if (off is MaterialMorphOffset && off.operation == 1) {
            final d = off.diffuse;
            for (var si = 0; si < specs.length; si++) {
              if (off.materialIndex == -1 ||
                  off.materialIndex == specs[si].materialIndex) {
                final o = si * 4;
                out[o] += d.x * w;
                out[o + 1] += d.y * w;
                out[o + 2] += d.z * w;
                out[o + 3] += d.w * w;
              }
            }
          }
        }
      }
    }

    for (var si = 0; si < specs.length; si++) {
      final o = si * 4;
      out[o] = out[o].clamp(0.0, 2.0);
      out[o + 1] = out[o + 1].clamp(0.0, 2.0);
      out[o + 2] = out[o + 2].clamp(0.0, 2.0);
      out[o + 3] = out[o + 3].clamp(0.0, 1.0);
    }
    return out;
  }

  void _applyGrant(int index) {
    final bone = model.bones[index];
    final baseRot = _vmdRot[index] * _ikRot[index];
    _finalRot[index].setFrom(baseRot);
    _finalTrans[index].setFrom(_vmdTrans[index]);

    final srcIdx = bone.inheritParentBoneIndex;
    final ratio = bone.inheritRatio ?? 0.0;
    if (srcIdx == null ||
        srcIdx < 0 ||
        srcIdx >= model.bones.length ||
        srcIdx == index ||
        ratio == 0.0) {
      return;
    }

    if (PmxBoneFlags.has(bone.flags, PmxBoneFlags.inheritRotation)) {
      final srcRot = _finalRot[srcIdx];
      final grantRot = _scaleQuaternion(srcRot, ratio);
      final combined = grantRot * _finalRot[index];
      if (combined.length2 > 1e-12) combined.normalize();
      _finalRot[index].setFrom(combined);
    }

    if (PmxBoneFlags.has(bone.flags, PmxBoneFlags.inheritTranslation)) {
      final srcTrans = _finalTrans[srcIdx];
      _finalTrans[index].addScaled(srcTrans, ratio);
    }
  }

  void _updateBoneWorldSingle(int index) {
    final bone = model.bones[index];
    final parentIdx = bone.parentBoneIndex;
    final offset = _bindOffsets[index];
    final trans = _finalTrans[index];
    final local = Matrix4.compose(
      Vector3(offset.x + trans.x, offset.y + trans.y, offset.z + trans.z),
      _finalRot[index],
      Vector3(1.0, 1.0, 1.0),
    );
    if (parentIdx >= 0 &&
        parentIdx < model.bones.length &&
        parentIdx != index) {
      _worldMatrices[index]
        ..setFrom(_worldMatrices[parentIdx])
        ..multiply(local);
    } else {
      _worldMatrices[index].setFrom(local);
    }
  }

  void _updateSubtreeWorld(int rootIdx) {
    _updateBoneWorldSingle(rootIdx);
    for (final child in _children[rootIdx]) {
      _updateSubtreeWorld(child);
    }
  }

  void _solveCcdIk(int ikBoneIndex, PmxIk ik) {
    final boneCount = model.bones.length;
    final effectorIdx = ik.targetBoneIndex;
    if (effectorIdx < 0 || effectorIdx >= boneCount) return;

    final targetPos = _worldMatrices[ikBoneIndex].getTranslation();
    final maxLoops = ik.loopCount.clamp(1, 20);

    for (var iter = 0; iter < maxLoops; iter++) {
      var moved = false;
      for (final link in ik.links) {
        final linkIdx = link.boneIndex;
        if (linkIdx < 0 || linkIdx >= boneCount) continue;

        final effectorPos = _worldMatrices[effectorIdx].getTranslation();
        if ((targetPos - effectorPos).length2 < 1e-4) return;

        final invLink = Matrix4.copy(_worldMatrices[linkIdx]);
        if (invLink.invert() == 0.0) continue;

        final localEff = invLink.transform3(effectorPos.clone());
        final localTgt = invLink.transform3(targetPos.clone());
        if (localEff.length2 < 1e-10 || localTgt.length2 < 1e-10) continue;
        localEff.normalize();
        localTgt.normalize();

        final dot = localEff.dot(localTgt).clamp(-1.0, 1.0);
        var angle = math.acos(dot);
        if (angle < 1e-5) continue;
        if (angle > ik.limitRadians) angle = ik.limitRadians;

        var axis = localEff.cross(localTgt);
        if (axis.length2 < 1e-10) continue;
        axis.normalize();

        // For 1-axis X-hinge joints (e.g. knees), restrict iteration 0 to the
        // hinge axis so the knee bends cleanly without twisting or flipping.
        final isXHinge =
            link.hasAngleLimits &&
            link.lowerLimit != null &&
            link.upperLimit != null &&
            link.lowerLimit!.y.abs() < 1e-5 &&
            link.upperLimit!.y.abs() < 1e-5 &&
            link.lowerLimit!.z.abs() < 1e-5 &&
            link.upperLimit!.z.abs() < 1e-5;
        if (isXHinge && iter == 0) {
          axis = Vector3(axis.x >= 0 ? 1.0 : -1.0, 0.0, 0.0);
        }

        final delta = Quaternion.axisAngle(axis, angle);
        final nextIk = (_ikRot[linkIdx] * delta)..normalize();

        if (link.hasAngleLimits &&
            link.lowerLimit != null &&
            link.upperLimit != null) {
          final totalRot = (_vmdRot[linkIdx] * nextIk)..normalize();
          final clamped = _clampQuaternionEulerXyz(
            totalRot,
            link.lowerLimit!,
            link.upperLimit!,
          );
          final invVmd = _vmdRot[linkIdx].conjugated();
          _ikRot[linkIdx]
            ..setFrom(invVmd * clamped)
            ..normalize();
        } else {
          _ikRot[linkIdx].setFrom(nextIk);
        }

        _applyGrant(linkIdx);
        _updateSubtreeWorld(linkIdx);
        moved = true;
      }
      if (!moved) break;
    }
  }

  static Quaternion _scaleQuaternion(Quaternion q, double ratio) {
    final t = ratio.abs().clamp(0.0, 1.0);
    final target = ratio >= 0.0 ? q : q.conjugated();
    var w = target.w;
    var x = target.x;
    var y = target.y;
    var z = target.z;
    if (w < 0.0) {
      w = -w;
      x = -x;
      y = -y;
      z = -z;
    }
    w = w.clamp(-1.0, 1.0);
    final halfAngle = math.acos(w);
    if (halfAngle.abs() < 1e-6) {
      return Quaternion.identity();
    }
    final sinHalf = math.sin(halfAngle);
    final scaledHalf = halfAngle * t;
    final scale = math.sin(scaledHalf) / sinHalf;
    return Quaternion(x * scale, y * scale, z * scale, math.cos(scaledHalf))
      ..normalize();
  }

  static Quaternion _clampQuaternionEulerXyz(
    Quaternion q,
    Vec3 lower,
    Vec3 upper,
  ) {
    final minX = math.min(lower.x, upper.x);
    final maxX = math.max(lower.x, upper.x);
    final minY = math.min(lower.y, upper.y);
    final maxY = math.max(lower.y, upper.y);
    final minZ = math.min(lower.z, upper.z);
    final maxZ = math.max(lower.z, upper.z);

    // Direct 1-axis hinge clamping (avoids Euler gimbal flips on MMD knees).
    if (minY.abs() < 1e-5 &&
        maxY.abs() < 1e-5 &&
        minZ.abs() < 1e-5 &&
        maxZ.abs() < 1e-5) {
      var rx = 2.0 * math.atan2(q.x, q.w);
      if (rx > math.pi) rx -= 2.0 * math.pi;
      if (rx < -math.pi) rx += 2.0 * math.pi;
      rx = rx.clamp(minX, maxX);
      return Quaternion.axisAngle(Vector3(1.0, 0.0, 0.0), rx);
    }

    // Extract XYZ Euler angles from quaternion.
    final m = q.asRotationMatrix();
    final m00 = m.entry(0, 0);
    final m01 = m.entry(0, 1);
    final m02 = m.entry(0, 2);
    final m11 = m.entry(1, 1);
    final m12 = m.entry(1, 2);
    final m21 = m.entry(2, 1);
    final m22 = m.entry(2, 2);

    double rx, ry, rz;
    final sinY = m02.clamp(-1.0, 1.0);
    ry = math.asin(sinY);
    if (sinY.abs() < 0.99999) {
      rx = math.atan2(-m12, m22);
      rz = math.atan2(-m01, m00);
    } else {
      rx = math.atan2(m21, m11);
      rz = 0.0;
    }

    rx = rx.clamp(minX, maxX);
    ry = ry.clamp(minY, maxY);
    rz = rz.clamp(minZ, maxZ);

    final qx = Quaternion.axisAngle(Vector3(1, 0, 0), rx);
    final qy = Quaternion.axisAngle(Vector3(0, 1, 0), ry);
    final qz = Quaternion.axisAngle(Vector3(0, 0, 1), rz);
    return (qx * qy * qz)..normalize();
  }
}

/// Converts a [VmdCameraFrame] into eye position, look-at target, up vector,
/// vertical FOV (radians), and perspective flag for the 3D camera.
({Vector3 eye, Vector3 target, Vector3 up, double fovRadians, bool perspective})
vmdCameraTransform(VmdCameraFrame frame) {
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
