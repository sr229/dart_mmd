import 'dart:typed_data';

import 'package:dart_mmd_parser/dart_mmd_parser.dart';
import 'package:test/test.dart';

void main() {
  group('PmxReader counts', () {
    test('rejects counts larger than the remaining data', () {
      final bytes = Uint8List(8)
        ..buffer.asByteData().setInt32(0, 1_000_000, Endian.little);
      final reader = PmxReader(bytes);
      expect(
        () => reader.readCount('vertices'),
        throwsA(isA<PmxFormatException>()),
      );
    });

    test('rejects negative counts', () {
      final bytes = Uint8List(8)
        ..buffer.asByteData().setInt32(0, -5, Endian.little);
      final reader = PmxReader(bytes);
      expect(
        () => reader.readCount('vertices'),
        throwsA(isA<PmxFormatException>()),
      );
    });
  });

  group('PmxReader overrun', () {
    test('fails on EOF instead of returning zeros', () {
      final reader = PmxReader(Uint8List(2));
      expect(() => reader.readFloat32(), throwsA(isA<PmxFormatException>()));
    });

    test('readText clamps length to remaining bytes', () {
      final bytes = Uint8List(8)
        ..buffer.asByteData().setInt32(0, 100, Endian.little);
      final reader = PmxReader(bytes);
      expect(
        () => reader.readText(PmxTextEncoding.utf8),
        throwsA(isA<PmxFormatException>()),
      );
    });
  });

  group('PmxReader indices', () {
    test('1-byte signed index: 0xFF is nil, others sign-extend', () {
      expect(_readIndices([0xFF, 0x00, 0x7F, 0x80], 1, signed: true), [
        -1,
        0,
        127,
        -128,
      ]);
    });

    test('1-byte unsigned index never returns nil', () {
      expect(_readIndices([0xFF, 0x80], 1, signed: false), [255, 128]);
    });

    test('2-byte signed index: -1 is nil', () {
      expect(
        _readIndices(_int16Bytes([-1, 0, 32767, -32768]), 2, signed: true),
        [-1, 0, 32767, -32768],
      );
    });

    test('2-byte unsigned index reads full range', () {
      expect(_readIndices(_uint16Bytes([0, 40000, 65535]), 2, signed: false), [
        0,
        40000,
        65535,
      ]);
    });

    test('invalid index size throws', () {
      final reader = PmxReader(Uint8List(4));
      expect(
        () => reader.readIndex(3, signed: true, what: 'bone'),
        throwsA(isA<PmxFormatException>()),
      );
    });
  });

  group('text codec', () {
    test('UTF-16LE round-trips Japanese and surrogate pairs', () {
      const text = 'テスト🎀';
      final reader = PmxReader(_encodeText(text, PmxTextEncoding.utf16le));
      expect(reader.readText(PmxTextEncoding.utf16le), text);
    });

    test('UTF-8 round-trips', () {
      const text = 'hello 🎀';
      final reader = PmxReader(_encodeText(text, PmxTextEncoding.utf8));
      expect(reader.readText(PmxTextEncoding.utf8), text);
    });

    test('odd-length UTF-16LE throws instead of truncating', () {
      final bytes = Uint8List.fromList([3, 0, 0, 0, 0x41, 0x00, 0x42]);
      final reader = PmxReader(bytes);
      expect(
        () => reader.readText(PmxTextEncoding.utf16le),
        throwsA(isA<PmxFormatException>()),
      );
    });
  });
}

List<int> _readIndices(List<int> bytes, int size, {required bool signed}) {
  final reader = PmxReader(Uint8List.fromList(bytes));
  return [
    for (var i = 0; i < bytes.length ~/ size; i++)
      reader.readIndex(size, signed: signed, what: 'bone'),
  ];
}

Uint8List _int16Bytes(List<int> values) {
  final bytes = Uint8List(values.length * 2);
  final data = ByteData.view(bytes.buffer);
  for (var i = 0; i < values.length; i++) {
    data.setInt16(i * 2, values[i], Endian.little);
  }
  return bytes;
}

Uint8List _uint16Bytes(List<int> values) {
  final bytes = Uint8List(values.length * 2);
  final data = ByteData.view(bytes.buffer);
  for (var i = 0; i < values.length; i++) {
    data.setUint16(i * 2, values[i], Endian.little);
  }
  return bytes;
}

Uint8List _encodeText(String text, PmxTextEncoding encoding) {
  final writer = PmxWriter();
  writer.writeText(text, encoding);
  return writer.toBytes();
}
