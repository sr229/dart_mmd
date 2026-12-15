import 'dart:typed_data';

import '../reader.dart';
import '../writer.dart';

/// One cubic Bézier easing curve in the VMD (0,0),(x1,y1),(x2,y2),(1,1)
/// convention. Control values are stored on disk scaled to 0–127.
class BezCurve {
  BezCurve(this.x1, this.y1, this.x2, this.y2) {
    for (final v in [x1, y1, x2, y2]) {
      RangeError.checkValueInInterval(v, 0, 127, 'controlPoint');
    }
  }

  final int x1;
  final int y1;
  final int x2;
  final int y2;

  /// Evaluates the easing at [t] in [0, 1]: solves `x(u) = t` for the
  /// cubic Bézier parameter `u` by bisection, then returns `y(u)`.
  /// Control points are on the 0–127 scale, matching the file format.
  double evaluate(double t) {
    if (t <= 0) return 0;
    if (t >= 1) return 1;
    if (x1 == y1 && x2 == y2) return t;
    var low = 0.0;
    var high = 1.0;
    for (var i = 0; i < 32; i++) {
      final mid = (low + high) / 2;
      if (_curve(mid, x1, x2) < t) {
        low = mid;
      } else {
        high = mid;
      }
    }
    final u = (low + high) / 2;
    return _curve(u, y1, y2);
  }

  static double _curve(double u, int p1, int p2) {
    final s = 1 - u;
    return 3 * s * u * (s * p1 + u * p2) / 127 + u * u * u;
  }

  Uint8List toBytes() => Uint8List.fromList([x1, y1, x2, y2]);

  @override
  bool operator ==(Object other) =>
      other is BezCurve &&
      other.x1 == x1 &&
      other.y1 == y1 &&
      other.x2 == x2 &&
      other.y2 == y2;

  @override
  int get hashCode => Object.hash(BezCurve, x1, y1, x2, y2);

  @override
  String toString() => 'BezCurve($x1, $y1, $x2, $y2)';
}

/// The 64-byte bone interpolation block: four curves (position X/Y/Z
/// and rotation) packed per-parameter across the first 19 bytes
/// (bytes 19–63 are padding), plus the physics on/off marker at
/// bytes 2–3.
///
/// On-disk packing (verified against pypmxvmd's encoder/decoder):
/// - byte 0 = X.x1, byte 1 = Y.x1, bytes 2–3 = physics marker,
///   byte 4 = X.y1, byte 5 = Y.y1, byte 6 = Z.y1, byte 7 = R.y1,
///   byte 8 = X.x2, byte 9 = Y.x2, byte 10 = Z.x2, byte 11 = R.x2,
///   byte 12 = X.y2, byte 13 = Y.y2, byte 14 = Z.y2, byte 15 = R.y2,
///   byte 16 = padding, byte 17 = Z.x1, byte 18 = R.x1,
///   bytes 19–63 = padding.
///
/// The block is preserved verbatim so parse→write is byte-identical;
/// use [curveFor] to access the interpreted curves.
class BoneInterpolation {
  BoneInterpolation.fromBytes(Uint8List bytes)
    : _bytes = Uint8List.fromList(bytes) {
    if (_bytes.length != 64) {
      throw ArgumentError.value(
        _bytes.length,
        'bytes',
        'BoneInterpolation requires exactly 64 bytes',
      );
    }
  }

  /// Builds a block from four curves and a physics marker, writing
  /// the canonical padding (zeros outside the curve/marker bytes).
  factory BoneInterpolation({
    required BezCurve x,
    required BezCurve y,
    required BezCurve z,
    required BezCurve rotation,
    (int, int) physicsMarker = (0, 0),
  }) {
    final bytes = Uint8List(64);
    bytes[0] = x.x1;
    bytes[1] = y.x1;
    bytes[2] = physicsMarker.$1;
    bytes[3] = physicsMarker.$2;
    bytes[4] = x.y1;
    bytes[5] = y.y1;
    bytes[6] = z.y1;
    bytes[7] = rotation.y1;
    bytes[8] = x.x2;
    bytes[9] = y.x2;
    bytes[10] = z.x2;
    bytes[11] = rotation.x2;
    bytes[12] = x.y2;
    bytes[13] = y.y2;
    bytes[14] = z.y2;
    bytes[15] = rotation.y2;
    bytes[17] = z.x1;
    bytes[18] = rotation.x1;
    return BoneInterpolation.fromBytes(bytes);
  }

  /// The linear (identity-easing) block MMD writes for keys that
  /// carry no animation curve: every curve is (20, 20, 107, 107)
  /// and the physics marker copies the Z/R x1 values (enabled).
  static final BoneInterpolation linear = BoneInterpolation(
    x: BezCurve(20, 20, 107, 107),
    y: BezCurve(20, 20, 107, 107),
    z: BezCurve(20, 20, 107, 107),
    rotation: BezCurve(20, 20, 107, 107),
    physicsMarker: (20, 20),
  );

  final Uint8List _bytes;

  Uint8List get bytes => Uint8List.fromList(_bytes);

  /// Raw bytes at offsets 2–3: MMD's physics on/off marker for this
  /// key. Physics is enabled when the marker is (0, 0) or copies the
  /// (Z.x1, R.x1) pair at bytes 17–18; `(99, 15)` disables it.
  (int, int) get physicsMarker => (_bytes[2], _bytes[3]);

  bool get physicsDisabled {
    final (a, b) = physicsMarker;
    if (a == 0 && b == 0) return false;
    if (a == _bytes[17] && b == _bytes[18]) return false;
    return true;
  }

  /// The curve for channel [index]: 0 = position X, 1 = Y, 2 = Z,
  /// 3 = rotation.
  BezCurve curveFor(int index) {
    final b = _bytes;
    return switch (index) {
      0 => BezCurve(b[0], b[4], b[8], b[12]),
      1 => BezCurve(b[1], b[5], b[9], b[13]),
      2 => BezCurve(b[17], b[6], b[10], b[14]),
      3 => BezCurve(b[18], b[7], b[11], b[15]),
      _ => throw RangeError.range(index, 0, 3, 'index'),
    };
  }

  void write(PmxWriter writer) {
    writer.writeBytes(_bytes);
  }

  static BoneInterpolation read(PmxReader reader) =>
      BoneInterpolation.fromBytes(reader.readBytes(64));

  @override
  bool operator ==(Object other) =>
      other is BoneInterpolation && _bytesEqual(other._bytes, _bytes);

  @override
  int get hashCode => Object.hash(BoneInterpolation, Object.hashAll(_bytes));

  @override
  String toString() => 'BoneInterpolation(bytes: ${_bytes.length})';
}

bool _bytesEqual(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// The 24-byte camera interpolation block: six curves (target X/Y/Z,
/// rotation, distance, view angle), each stored as (x1, x2, y1, y2).
class CameraInterpolation {
  CameraInterpolation.fromBytes(Uint8List bytes)
    : _bytes = Uint8List.fromList(bytes) {
    if (_bytes.length != 24) {
      throw ArgumentError.value(
        _bytes.length,
        'bytes',
        'CameraInterpolation requires exactly 24 bytes',
      );
    }
  }

  static final CameraInterpolation linear = CameraInterpolation.fromBytes(
    Uint8List.fromList(
      List<int>.generate(24, (i) => [20, 107, 20, 107][i % 4]),
    ),
  );

  final Uint8List _bytes;

  Uint8List get bytes => Uint8List.fromList(_bytes);

  /// Channel curves: 0 = target X, 1 = Y, 2 = Z, 3 = rotation,
  /// 4 = distance, 5 = view angle. On-disk order per curve is
  /// (x1, x2, y1, y2), unlike the bone packing.
  BezCurve curveFor(int index) {
    if (index < 0 || index > 5) {
      throw RangeError.range(index, 0, 5, 'index');
    }
    final o = index * 4;
    return BezCurve(_bytes[o], _bytes[o + 2], _bytes[o + 1], _bytes[o + 3]);
  }

  void write(PmxWriter writer) {
    writer.writeBytes(_bytes);
  }

  static CameraInterpolation read(PmxReader reader) =>
      CameraInterpolation.fromBytes(reader.readBytes(24));

  @override
  bool operator ==(Object other) =>
      other is CameraInterpolation && _bytesEqual(other._bytes, _bytes);

  @override
  int get hashCode => Object.hash(CameraInterpolation, Object.hashAll(_bytes));

  @override
  String toString() => 'CameraInterpolation(bytes: ${_bytes.length})';
}
