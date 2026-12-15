import 'dart:typed_data';

import 'model/vectors.dart';
import 'text_codec.dart';
import 'vmd/shift_jis.dart';

/// Little-endian byte builder mirroring [PmxReader].
class PmxWriter {
  final BytesBuilder _builder = BytesBuilder(copy: false);

  Uint8List toBytes() => _builder.takeBytes();

  void writeByte(int value) {
    RangeError.checkValueInInterval(value, 0, 0xFF, 'value');
    _builder.addByte(value);
  }

  void writeBytes(Uint8List bytes) => _builder.add(bytes);

  void writeInt16(int value) {
    RangeError.checkValueInInterval(value, -0x8000, 0x7FFF, 'value');
    final bytes = Uint8List(2);
    ByteData.view(bytes.buffer).setInt16(0, value, Endian.little);
    _builder.add(bytes);
  }

  void writeUint16(int value) {
    RangeError.checkValueInInterval(value, 0, 0xFFFF, 'value');
    final bytes = Uint8List(2);
    ByteData.view(bytes.buffer).setUint16(0, value, Endian.little);
    _builder.add(bytes);
  }

  void writeInt32(int value) {
    final bytes = Uint8List(4);
    ByteData.view(bytes.buffer).setInt32(0, value, Endian.little);
    _builder.add(bytes);
  }

  void writeUint32(int value) {
    RangeError.checkValueInInterval(value, 0, 0xFFFFFFFF, 'value');
    final bytes = Uint8List(4);
    ByteData.view(bytes.buffer).setUint32(0, value, Endian.little);
    _builder.add(bytes);
  }

  /// Writes [text] as a fixed-width Shift-JIS name field (VMD style),
  /// NUL-padded to [width] bytes.
  void writeFixedName(String text, int width) {
    _builder.add(encodeFixedShiftJisName(text, width, what: 'name'));
  }

  void writeFloat32(double value) {
    final bytes = Uint8List(4);
    ByteData.view(bytes.buffer).setFloat32(0, value, Endian.little);
    _builder.add(bytes);
  }

  void writeVec2(Vec2 value) {
    writeFloat32(value.x);
    writeFloat32(value.y);
  }

  void writeVec3(Vec3 value) {
    writeFloat32(value.x);
    writeFloat32(value.y);
    writeFloat32(value.z);
  }

  void writeVec4(Vec4 value) {
    writeFloat32(value.x);
    writeFloat32(value.y);
    writeFloat32(value.z);
    writeFloat32(value.w);
  }

  /// Writes a variable-size index. Mirrors the reader: signed −1 is
  /// written as the all-ones pattern for [size]; signed values are
  /// range-checked (1-byte: −1..127, 2-byte: −32767..32767 per the
  /// PMX spec's nil-value table, 4-byte: full int32).
  void writeIndex(
    int size,
    int value, {
    required bool signed,
    required String what,
  }) {
    switch (size) {
      case 1:
        if (!signed) {
          RangeError.checkValueInInterval(value, 0, 0xFF, what);
          writeByte(value);
        } else if (value == -1) {
          writeByte(0xFF);
        } else {
          RangeError.checkValueInInterval(value, -128, 127, what);
          writeByte(value & 0xFF);
        }
      case 2:
        if (!signed) {
          writeUint16(value);
        } else if (value == -1) {
          writeInt16(-1);
        } else {
          RangeError.checkValueInInterval(value, -32767, 32767, what);
          writeInt16(value);
        }
      case 4:
        writeInt32(value);
      default:
        throw ArgumentError.value(
          size,
          'size',
          'Invalid $what index size (expected 1, 2, or 4)',
        );
    }
  }

  void writeText(String text, PmxTextEncoding encoding) {
    final bytes = encodePmxText(text, encoding);
    writeInt32(bytes.length);
    _builder.add(bytes);
  }
}
