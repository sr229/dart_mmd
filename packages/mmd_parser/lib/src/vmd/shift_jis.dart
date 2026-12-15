import 'dart:typed_data';

import '../errors.dart';

part 'sjis_table.dart';

/// Whether [byte] starts a two-byte CP932 character.
bool isShiftJisLeadByte(int byte) =>
    (byte >= 0x81 && byte <= 0x9F) || (byte >= 0xE0 && byte <= 0xFC);

bool _isShiftJisTrailByte(int byte) =>
    (byte >= 0x40 && byte <= 0x7E) || (byte >= 0x80 && byte <= 0xFC);

/// Decodes CP932 bytes starting at [offset] for [length] bytes.
///
/// Throws [PmxFormatException] on truncated or unmapped sequences,
/// matching the strict behaviour of the reference implementations:
/// a name that cannot be decoded must not silently shift bytes.
String decodeShiftJis(
  Uint8List data,
  int offset,
  int length, {
  String? section,
}) {
  final units = <int>[];
  var i = offset;
  final end = offset + length;
  while (i < end) {
    final byte = data[i];
    if (isShiftJisLeadByte(byte)) {
      if (i + 1 >= end) {
        throw PmxFormatException(
          'Truncated Shift_JIS character at end of field',
          offset: i,
          section: section,
        );
      }
      final trail = data[i + 1];
      if (!_isShiftJisTrailByte(trail)) {
        throw PmxFormatException(
          'Invalid Shift_JIS trail byte 0x${trail.toRadixString(16)}',
          offset: i + 1,
          section: section,
        );
      }
      final codeUnit = _sjisDoubleByte[(byte - 0x81) * 189 + (trail - 0x40)];
      if (codeUnit == 0xFFFF) {
        throw PmxFormatException(
          'Unmapped Shift_JIS code 0x${byte.toRadixString(16)}'
          '${trail.toRadixString(16).padLeft(2, '0')}',
          offset: i,
          section: section,
        );
      }
      units.add(codeUnit);
      i += 2;
    } else {
      final codeUnit = _sjisSingleByte[byte];
      if (codeUnit == 0xFFFF) {
        throw PmxFormatException(
          'Unmapped Shift_JIS byte 0x${byte.toRadixString(16)}',
          offset: i,
          section: section,
        );
      }
      units.add(codeUnit);
      i++;
    }
  }
  try {
    return String.fromCharCodes(units);
  } on ArgumentError catch (e) {
    throw PmxFormatException(
      'Invalid Shift_JIS text: ${e.message}',
      offset: offset,
      section: section,
    );
  }
}

/// Decodes a fixed-width VMD name field: reads up to the first NUL
/// byte (or the whole field when no terminator is present) and
/// decodes the result as CP932.
///
/// Padding bytes after the terminator are ignored, so both 0x00
/// padding (PMX-era files) and 0xFD padding (PMD-era files) work.
/// A trailing half character at the field boundary is dropped by
/// decoding only the complete prefix, mirroring how MMD itself
/// matches names that overflow the field.
String decodeFixedSjisName(
  Uint8List data,
  int offset,
  int width, {
  String? section,
}) {
  var end = offset + width;
  for (var i = offset; i < end; i++) {
    if (data[i] == 0x00) {
      end = i;
      break;
    }
  }
  // Never split a two-byte character at the field edge.
  var scan = offset;
  var lastComplete = offset;
  while (scan < end) {
    final byte = data[scan];
    if (isShiftJisLeadByte(byte)) {
      if (scan + 1 >= end) break;
      scan += 2;
    } else {
      scan++;
    }
    lastComplete = scan;
  }
  return decodeShiftJis(data, offset, lastComplete - offset, section: section);
}

/// Encodes [text] into a fixed-width VMD name field, NUL-padded.
/// Throws [ArgumentError] when the text is unencodable in CP932,
/// contains a NUL, or exceeds [width] bytes.
Uint8List encodeFixedShiftJisName(
  String text,
  int width, {
  String what = 'name',
}) {
  if (text.contains('\x00')) {
    throw ArgumentError.value(text, what, 'Name must not contain NUL');
  }
  final encoded = tryEncodeShiftJis(text);
  if (encoded == null) {
    throw ArgumentError.value(
      text,
      what,
      'Name cannot be encoded in Shift_JIS (CP932)',
    );
  }
  if (encoded.length > width) {
    throw ArgumentError.value(
      text,
      what,
      'Name encodes to ${encoded.length} bytes, exceeds field width $width',
    );
  }
  final field = Uint8List(width);
  field.setAll(0, encoded);
  return field;
}

/// Encodes [text] as CP932, or returns null when a character has no
/// mapping. Used by the encoder so unencodable names fail loudly
/// instead of producing a file whose names shift on reload.
Uint8List? tryEncodeShiftJis(String text) {
  final bytes = BytesBuilder(copy: false);
  for (var i = 0; i < text.length; i++) {
    final unit = text.codeUnitAt(i);
    // Surrogate pairs have no CP932 representation.
    if (unit >= 0xD800 && unit <= 0xDFFF) return null;
    final encoded = sjisEncodeLookup[unit];
    if (encoded == null) return null;
    if (encoded > 0xFF) {
      bytes.addByte(encoded >> 8);
      bytes.addByte(encoded & 0xFF);
    } else {
      bytes.addByte(encoded);
    }
  }
  return bytes.takeBytes();
}
