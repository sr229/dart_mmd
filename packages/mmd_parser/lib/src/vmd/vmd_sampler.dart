import 'dart:math' as math;

import '../model/vectors.dart';
import '../model/vmd_model.dart';
import '../model/vmd_tracks.dart';

/// Which bone key's interpolation block drives a segment: the
/// outgoing (left) key or the incoming (right) key. MMD's own
/// semantics are ambiguous here and reference implementations
/// disagree; pypmxvmd defaults to the right key.
enum BoneCurveSide { right, left }

/// Result of sampling a [VmdModel] at a point in time.
class VmdSample {
  VmdSample({
    required this.frame,
    required Map<String, (Vec3, Vec4)> bonePoses,
    required Map<String, double> morphWeights,
    required this.camera,
    required this.light,
    required this.shadow,
    required Map<String, bool> ikEnabled,
    required this.modelDisplay,
  }) : bonePoses = Map.unmodifiable(bonePoses),
       morphWeights = Map.unmodifiable(morphWeights),
       ikEnabled = Map.unmodifiable(ikEnabled);

  /// The (possibly fractional) frame that was sampled.
  final double frame;

  /// Bone name -> (position, rotation quaternion) for every bone
  /// with a key at or before [frame] (or its earliest key).
  final Map<String, (Vec3, Vec4)> bonePoses;

  /// Morph name -> weight for every morph track.
  final Map<String, double> morphWeights;

  /// Camera pose at [frame], or null when the file has no camera
  /// track. Values are interpolated per-channel.
  final VmdCameraFrame? camera;

  /// Light at [frame], or null when absent.
  final VmdLightFrame? light;

  /// Self-shadow state at [frame], or null when absent.
  final VmdShadowFrame? shadow;

  /// IK bone name -> on/off at [frame] (last toggle at or before
  /// [frame]; bones never toggled keep the caller's default).
  final Map<String, bool> ikEnabled;

  /// Model visibility at [frame] (last show key at or before
  /// [frame]; true before any key).
  final bool modelDisplay;
}

/// Groups a model's frames into per-track sorted key lists and
/// samples them at arbitrary fractional frames.
///
/// Bone segments use the [BoneCurveSide.right] key's interpolation
/// by default (pypmxvmd's default); position lerps per axis with
/// that axis's curve, rotation slerps with the rotation curve's
/// eased factor. Morph weights lerp linearly. Outside a track's
/// key range the end values hold.
class VmdSampler {
  VmdSampler(VmdModel model, {this.boneCurveSide = BoneCurveSide.right}) {
    for (final frame in model.boneFrames) {
      (_boneTracks[frame.boneName] ??= []).add(frame);
    }
    for (final track in _boneTracks.values) {
      track.sort((a, b) => a.frameNumber.compareTo(b.frameNumber));
    }
    for (final frame in model.morphFrames) {
      (_morphTracks[frame.morphName] ??= []).add(frame);
    }
    for (final track in _morphTracks.values) {
      track.sort((a, b) => a.frameNumber.compareTo(b.frameNumber));
    }
    _cameraKeys = [...model.cameraFrames]
      ..sort((a, b) => a.frameNumber.compareTo(b.frameNumber));
    _lightKeys = [...model.lightFrames]
      ..sort((a, b) => a.frameNumber.compareTo(b.frameNumber));
    _shadowKeys = [...model.shadowFrames]
      ..sort((a, b) => a.frameNumber.compareTo(b.frameNumber));
    _ikKeys = [...model.ikFrames]
      ..sort((a, b) => a.frameNumber.compareTo(b.frameNumber));
  }

  final BoneCurveSide boneCurveSide;

  final Map<String, List<VmdBoneFrame>> _boneTracks = {};
  final Map<String, List<VmdMorphFrame>> _morphTracks = {};
  late final List<VmdCameraFrame> _cameraKeys;
  late final List<VmdLightFrame> _lightKeys;
  late final List<VmdShadowFrame> _shadowKeys;
  late final List<VmdIkFrame> _ikKeys;

  /// Samples every track at fractional [frame] (30 fps timeline).
  VmdSample sample(double frame) {
    final bonePoses = <String, (Vec3, Vec4)>{};
    for (final entry in _boneTracks.entries) {
      bonePoses[entry.key] = _sampleBone(entry.value, frame);
    }
    final morphWeights = <String, double>{};
    for (final entry in _morphTracks.entries) {
      morphWeights[entry.key] = _sampleMorph(entry.value, frame);
    }

    // IK: discrete state from the last frame at or before [frame].
    final ikEnabled = <String, bool>{};
    var display = true;
    for (final key in _ikKeys) {
      if (key.frameNumber > frame) break;
      display = key.display;
      for (final toggle in key.toggles) {
        ikEnabled[toggle.boneName] = toggle.enabled;
      }
    }

    return VmdSample(
      frame: frame,
      bonePoses: bonePoses,
      morphWeights: morphWeights,
      camera: _sampleCamera(frame),
      light: _sampleLight(frame),
      shadow: _sampleShadow(frame),
      ikEnabled: ikEnabled,
      modelDisplay: display,
    );
  }

  static int _segmentIndex(List<int> times, double frame) {
    // Index of the last key with time <= frame, or -1 before the
    // first key.
    var lo = 0;
    var hi = times.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (times[mid] <= frame) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo - 1;
  }

  (Vec3, Vec4) _sampleBone(List<VmdBoneFrame> keys, double frame) {
    final times = [for (final k in keys) k.frameNumber];
    final i = _segmentIndex(times, frame);
    if (i < 0) return (keys.first.position, keys.first.rotation);
    if (i == keys.length - 1 || keys[i].frameNumber == frame) {
      return (keys[i].position, keys[i].rotation);
    }
    final left = keys[i];
    final right = keys[i + 1];
    final ratio =
        (frame - left.frameNumber) / (right.frameNumber - left.frameNumber);
    final block = boneCurveSide == BoneCurveSide.right
        ? right.interpolation
        : left.interpolation;
    final fx = block.curveFor(0).evaluate(ratio);
    final fy = block.curveFor(1).evaluate(ratio);
    final fz = block.curveFor(2).evaluate(ratio);
    final fr = block.curveFor(3).evaluate(ratio);
    final position = Vec3(
      _lerp(left.position.x, right.position.x, fx),
      _lerp(left.position.y, right.position.y, fy),
      _lerp(left.position.z, right.position.z, fz),
    );
    final rotation = slerp(left.rotation, right.rotation, fr);
    return (position, rotation);
  }

  double _sampleMorph(List<VmdMorphFrame> keys, double frame) {
    final times = [for (final k in keys) k.frameNumber];
    final i = _segmentIndex(times, frame);
    if (i < 0) return keys.first.weight;
    if (i == keys.length - 1 || keys[i].frameNumber == frame) {
      return keys[i].weight;
    }
    final left = keys[i];
    final right = keys[i + 1];
    final ratio =
        (frame - left.frameNumber) / (right.frameNumber - left.frameNumber);
    return _lerp(left.weight, right.weight, ratio);
  }

  VmdCameraFrame? _sampleCamera(double frame) {
    if (_cameraKeys.isEmpty) return null;
    final times = [for (final k in _cameraKeys) k.frameNumber];
    final i = _segmentIndex(times, frame);
    if (i < 0) return _cameraKeys.first;
    if (i == _cameraKeys.length - 1 || _cameraKeys[i].frameNumber == frame) {
      return _cameraKeys[i];
    }
    final left = _cameraKeys[i];
    final right = _cameraKeys[i + 1];
    final ratio =
        (frame - left.frameNumber) / (right.frameNumber - left.frameNumber);
    double ease(int channel) =>
        right.interpolation.curveFor(channel).evaluate(ratio);
    final fx = ease(0);
    final fy = ease(1);
    final fz = ease(2);
    final fr = ease(3);
    final fd = ease(4);
    final ff = ease(5);
    return VmdCameraFrame(
      frameNumber: left.frameNumber,
      distance: _lerp(left.distance, right.distance, fd),
      position: Vec3(
        _lerp(left.position.x, right.position.x, fx),
        _lerp(left.position.y, right.position.y, fy),
        _lerp(left.position.z, right.position.z, fz),
      ),
      rotation: Vec3(
        _lerp(left.rotation.x, right.rotation.x, fr),
        _lerp(left.rotation.y, right.rotation.y, fr),
        _lerp(left.rotation.z, right.rotation.z, fr),
      ),
      interpolation: left.interpolation,
      viewAngle: _lerp(
        left.viewAngle.toDouble(),
        right.viewAngle.toDouble(),
        ff,
      ).round(),
      perspective: left.perspective,
    );
  }

  VmdLightFrame? _sampleLight(double frame) {
    if (_lightKeys.isEmpty) return null;
    final times = [for (final k in _lightKeys) k.frameNumber];
    final i = _segmentIndex(times, frame);
    if (i < 0) return _lightKeys.first;
    if (i == _lightKeys.length - 1 || _lightKeys[i].frameNumber == frame) {
      return _lightKeys[i];
    }
    final left = _lightKeys[i];
    final right = _lightKeys[i + 1];
    final ratio =
        (frame - left.frameNumber) / (right.frameNumber - left.frameNumber);
    return VmdLightFrame(
      frameNumber: left.frameNumber,
      color: Vec3(
        _lerp(left.color.x, right.color.x, ratio),
        _lerp(left.color.y, right.color.y, ratio),
        _lerp(left.color.z, right.color.z, ratio),
      ),
      position: Vec3(
        _lerp(left.position.x, right.position.x, ratio),
        _lerp(left.position.y, right.position.y, ratio),
        _lerp(left.position.z, right.position.z, ratio),
      ),
    );
  }

  VmdShadowFrame? _sampleShadow(double frame) {
    if (_shadowKeys.isEmpty) return null;
    final times = [for (final k in _shadowKeys) k.frameNumber];
    final i = _segmentIndex(times, frame);
    if (i < 0) return _shadowKeys.first;
    if (i == _shadowKeys.length - 1 || _shadowKeys[i].frameNumber == frame) {
      return _shadowKeys[i];
    }
    final left = _shadowKeys[i];
    final right = _shadowKeys[i + 1];
    final ratio =
        (frame - left.frameNumber) / (right.frameNumber - left.frameNumber);
    // Mode is discrete; distance only blends within the same mode.
    final distance = left.mode == right.mode
        ? _lerp(left.distance, right.distance, ratio)
        : left.distance;
    return VmdShadowFrame(
      frameNumber: left.frameNumber,
      mode: left.mode,
      modeByte: left.modeByte,
      distance: distance,
    );
  }

  static double _lerp(double a, double b, double t) => a + (b - a) * t;
}

/// Spherical linear interpolation between unit quaternions [a] and
/// [b] (x, y, z, w), taking the shortest arc. Near-parallel inputs
/// fall back to normalized linear interpolation.
Vec4 slerp(Vec4 a, Vec4 b, double t) {
  final (ax, ay, az, aw) = _unit(a);
  var (bx, by, bz, bw) = _unit(b);
  var dot = ax * bx + ay * by + az * bz + aw * bw;
  if (dot < 0) {
    bx = -bx;
    by = -by;
    bz = -bz;
    bw = -bw;
    dot = -dot;
  }
  double x, y, z, w;
  if (dot > 0.9995) {
    final wa = 1 - t;
    x = ax * wa + bx * t;
    y = ay * wa + by * t;
    z = az * wa + bz * t;
    w = aw * wa + bw * t;
  } else {
    final angle = math.acos(dot.clamp(-1.0, 1.0));
    final divisor = math.sin(angle);
    final wa = math.sin((1 - t) * angle) / divisor;
    final wb = math.sin(t * angle) / divisor;
    x = ax * wa + bx * wb;
    y = ay * wa + by * wb;
    z = az * wa + bz * wb;
    w = aw * wa + bw * wb;
  }
  final length = math.sqrt(x * x + y * y + z * z + w * w);
  if (length == 0) return a;
  return Vec4(x / length, y / length, z / length, w / length);
}

(double, double, double, double) _unit(Vec4 q) {
  final length = math.sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w);
  if (length == 0) return (0, 0, 0, 1);
  return (q.x / length, q.y / length, q.z / length, q.w / length);
}
