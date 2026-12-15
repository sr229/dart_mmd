import 'dart:typed_data';

Float32List _copy(Float32List source) => Float32List.fromList(source);

/// Two-component single-precision vector (UV coordinates).
class Vec2 {
  Vec2(double x, double y) : values = Float32List.fromList([x, y]);

  Vec2._(this.values);

  factory Vec2.fromFloat32List(Float32List values) {
    if (values.length != 2) {
      throw ArgumentError.value(
        values.length,
        'values',
        'Vec2 requires exactly 2 components',
      );
    }
    return Vec2._(_copy(values));
  }

  final Float32List values;

  double get x => values[0];
  double get y => values[1];

  @override
  bool operator ==(Object other) =>
      other is Vec2 && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(Vec2, x, y);

  @override
  String toString() => 'Vec2($x, $y)';
}

/// Three-component single-precision vector (position, normal, colour).
class Vec3 {
  Vec3(double x, double y, double z) : values = Float32List.fromList([x, y, z]);

  Vec3._(this.values);

  factory Vec3.fromFloat32List(Float32List values) {
    if (values.length != 3) {
      throw ArgumentError.value(
        values.length,
        'values',
        'Vec3 requires exactly 3 components',
      );
    }
    return Vec3._(_copy(values));
  }

  final Float32List values;

  double get x => values[0];
  double get y => values[1];
  double get z => values[2];

  @override
  bool operator ==(Object other) =>
      other is Vec3 && other.x == x && other.y == y && other.z == z;

  @override
  int get hashCode => Object.hash(Vec3, x, y, z);

  @override
  String toString() => 'Vec3($x, $y, $z)';
}

/// Four-component single-precision vector (RGBA colour, quaternion, additional UV).
class Vec4 {
  Vec4(double x, double y, double z, double w)
    : values = Float32List.fromList([x, y, z, w]);

  Vec4._(this.values);

  factory Vec4.fromFloat32List(Float32List values) {
    if (values.length != 4) {
      throw ArgumentError.value(
        values.length,
        'values',
        'Vec4 requires exactly 4 components',
      );
    }
    return Vec4._(_copy(values));
  }

  final Float32List values;

  double get x => values[0];
  double get y => values[1];
  double get z => values[2];
  double get w => values[3];

  @override
  bool operator ==(Object other) =>
      other is Vec4 &&
      other.x == x &&
      other.y == y &&
      other.z == z &&
      other.w == w;

  @override
  int get hashCode => Object.hash(Vec4, x, y, z, w);

  @override
  String toString() => 'Vec4($x, $y, $z, $w)';
}

/// Zero is the identity rotation in PMX bone morphs and a valid
/// "no offset" value elsewhere, so it has a handy constant.
final Vec4 identityQuaternion = Vec4(0, 0, 0, 1);
