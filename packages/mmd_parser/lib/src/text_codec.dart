import 'dart:convert';
import 'dart:typed_data';

import 'errors.dart';

/// Text encoding declared in the PMX header globals.
enum PmxTextEncoding {
  /// UTF-16LE (globals[0] == 0). The PMX specification default.
  utf16le(0),

  /// UTF-8 (globals[0] == 1).
  utf8(1);

  const PmxTextEncoding(this.id);

  final int id;

  static PmxTextEncoding fromId(int id, {int? offset, String? section}) {
    for (final encoding in values) {
      if (encoding.id == id) return encoding;
    }
    throw PmxFormatException(
      'Invalid PMX text encoding id: $id (expected 0 or 1)',
      offset: offset,
      section: section,
    );
  }
}

/// Decodes [length] bytes starting at [offset] in [data].
String decodePmxText(
  Uint8List data,
  int offset,
  int length,
  PmxTextEncoding encoding, {
  String? section,
}) {
  final bytes = Uint8List.sublistView(data, offset, offset + length);
  return switch (encoding) {
    PmxTextEncoding.utf8 => _decodeUtf8(bytes, offset, section),
    PmxTextEncoding.utf16le => _decodeUtf16le(bytes, offset, section),
  };
}

/// Encodes [text] using [encoding], without a length prefix.
Uint8List encodePmxText(String text, PmxTextEncoding encoding) {
  return switch (encoding) {
    PmxTextEncoding.utf8 => utf8.encode(text),
    PmxTextEncoding.utf16le => _encodeUtf16le(text),
  };
}

String _decodeUtf8(Uint8List bytes, int offset, String? section) {
  try {
    return utf8.decode(bytes);
  } on FormatException catch (e) {
    throw PmxFormatException(
      'Invalid UTF-8 text: ${e.message}',
      offset: offset + (e.offset ?? 0),
      section: section,
    );
  }
}

String _decodeUtf16le(Uint8List bytes, int offset, String? section) {
  if (bytes.lengthInBytes.isOdd) {
    throw PmxFormatException(
      'UTF-16LE text has an odd byte length: ${bytes.lengthInBytes}',
      offset: offset,
      section: section,
    );
  }
  final units = Uint16List(bytes.lengthInBytes ~/ 2);
  final view = ByteData.sublistView(bytes);
  for (var i = 0; i < units.length; i++) {
    units[i] = view.getUint16(i * 2, Endian.little);
  }
  try {
    return String.fromCharCodes(units);
  } on ArgumentError catch (e) {
    throw PmxFormatException(
      'Invalid UTF-16LE text: ${e.message}',
      offset: offset,
      section: section,
    );
  }
}

Uint8List _encodeUtf16le(String text) {
  final units = Int32List(text.length);
  for (var i = 0; i < text.length; i++) {
    units[i] = text.codeUnitAt(i);
  }
  final bytes = Uint8List(units.length * 2);
  final view = ByteData.view(bytes.buffer);
  for (var i = 0; i < units.length; i++) {
    view.setUint16(i * 2, units[i], Endian.little);
  }
  return bytes;
}
