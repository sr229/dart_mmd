import 'dart:typed_data';

import 'errors.dart';
import 'model/vectors.dart';
import 'text_codec.dart';
import 'vmd/shift_jis.dart';

/// Bounds-checked little-endian cursor over a PMX byte buffer.
///
/// Every read validates against the remaining bytes and throws
/// [PmxFormatException] on overrun, so malformed input fails fast
/// with an offset instead of silently desynchronizing.
class PmxReader {
  PmxReader(Uint8List bytes, {this.section})
    : _bytes = bytes,
      _data = ByteData.sublistView(bytes);

  final Uint8List _bytes;
  final ByteData _data;
  int _offset = 0;

  /// Name of the section currently being parsed; stamped onto errors.
  String? section;

  int get offset => _offset;
  int get length => _bytes.length;
  int get remaining => _bytes.length - _offset;
  bool get isAtEnd => _offset >= _bytes.length;

  Never _fail(String message, [int? offset]) {
    throw PmxFormatException(
      message,
      offset: offset ?? _offset,
      section: section,
    );
  }

  void _require(int count, String what) {
    if (count < 0 || count > remaining) {
      _fail(
        'Unexpected end of PMX data while reading $what '
        '(need $count byte(s), $remaining remain)',
      );
    }
  }

  /// Reads a count and validates it against the bytes that remain
  /// before any list is allocated. [minBytesPerElement] is the
  /// smallest on-disk size of one element (1 for index/text calls,
  /// more for fixed-size records); passing a tighter bound catches
  /// absurd counts earlier, but 1 is always safe.
  int readCount(String what, {int minBytesPerElement = 1}) {
    if (remaining < 4) {
      _fail('Unexpected end of PMX data while reading $what count');
    }
    final count = _data.getInt32(_offset, Endian.little);
    _offset += 4;
    if (count < 0) {
      _fail('Negative count for $what: $count', _offset - 4);
    }
    if (minBytesPerElement > 0 && count > remaining ~/ minBytesPerElement) {
      _fail(
        'Count for $what ($count) exceeds available data '
        '($remaining byte(s) remain)',
        _offset - 4,
      );
    }
    return count;
  }

  int readByte() {
    _require(1, 'byte');
    final value = _data.getUint8(_offset);
    _offset += 1;
    return value;
  }

  Uint8List readBytes(int count) {
    _require(count, '$count byte(s)');
    final value = Uint8List.sublistView(_bytes, _offset, _offset + count);
    _offset += count;
    return value;
  }

  int readInt16() {
    _require(2, 'int16');
    final value = _data.getInt16(_offset, Endian.little);
    _offset += 2;
    return value;
  }

  int readUint16() {
    _require(2, 'uint16');
    final value = _data.getUint16(_offset, Endian.little);
    _offset += 2;
    return value;
  }

  int readInt32() {
    _require(4, 'int32');
    final value = _data.getInt32(_offset, Endian.little);
    _offset += 4;
    return value;
  }

  int readUint32() {
    _require(4, 'uint32');
    final value = _data.getUint32(_offset, Endian.little);
    _offset += 4;
    return value;
  }

  /// Reads a fixed-width Shift-JIS (CP932) name field of [width]
  /// bytes (VMD style): up to the first NUL, never splitting a
  /// two-byte character at the field edge.
  String readFixedName(int width) {
    _require(width, 'fixed-width name');
    final value = decodeFixedSjisName(_bytes, _offset, width, section: section);
    _offset += width;
    return value;
  }

  double readFloat32() {
    _require(4, 'float32');
    final value = _data.getFloat32(_offset, Endian.little);
    _offset += 4;
    return value;
  }

  Vec2 readVec2() => Vec2(readFloat32(), readFloat32());

  Vec3 readVec3() => Vec3(readFloat32(), readFloat32(), readFloat32());

  Vec4 readVec4() =>
      Vec4(readFloat32(), readFloat32(), readFloat32(), readFloat32());

  /// Reads a variable-size index. [signed] indices use −1 as nil and
  /// sign-extend; unsigned vertex indices never do.
  int readIndex(int size, {required bool signed, required String what}) {
    switch (size) {
      case 1:
        final value = readByte();
        return signed && value == 0xFF
            ? -1
            : (signed ? _signExtend8(value) : value);
      case 2:
        if (signed) {
          final value = readInt16();
          return value == -1 ? -1 : value;
        }
        return readUint16();
      case 4:
        final value = readInt32();
        return signed && value == -1 ? -1 : value;
      default:
        _fail('Invalid $what index size: $size (expected 1, 2, or 4)');
    }
  }

  int _signExtend8(int value) => value >= 0x80 ? value - 0x100 : value;

  /// Reads an int32-length-prefixed text value per [encoding].
  String readText(PmxTextEncoding encoding) {
    if (remaining < 4) {
      _fail('Unexpected end of PMX data while reading text length');
    }
    final lengthOffset = _offset;
    final length = _data.getInt32(_offset, Endian.little);
    _offset += 4;
    if (length < 0) {
      _fail('Negative text length: $length', lengthOffset);
    }
    if (length > remaining) {
      _fail(
        'Text length $length exceeds available data '
        '($remaining byte(s) remain)',
        lengthOffset,
      );
    }
    final value = decodePmxText(
      _bytes,
      _offset,
      length,
      encoding,
      section: section,
    );
    _offset += length;
    return value;
  }

  void skip(int count) {
    _require(count, 'skip of $count byte(s)');
    _offset += count;
  }

  void expectEnd() {
    if (!isAtEnd) {
      _fail('$remaining trailing byte(s) after end of PMX data');
    }
  }
}
