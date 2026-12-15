import 'dart:typed_data';

import 'package:dart_mmd_parser/dart_mmd_parser.dart';
import 'package:test/test.dart';

import 'support/vmd_builder.dart';

void main() {
  group('VMD malformed inputs', () {
    test('rejects data shorter than the header', () {
      expect(
        () => VmdModel.parse(Uint8List(10)),
        throwsA(isA<PmxFormatException>()),
      );
    });

    test('rejects a bad magic prefix', () {
      final bytes = buildSampleVmd();
      bytes[0] = 0x58; // 'X'olcaloid...
      expect(() => VmdModel.parse(bytes), throwsA(isA<PmxFormatException>()));
    });

    test('rejects an unsupported version string', () {
      final bytes = buildSampleVmd();
      bytes.setAll(21, '0007'.codeUnits);
      expect(() => VmdModel.parse(bytes), throwsA(isA<PmxFormatException>()));
    });

    test('rejects truncation inside the bone section', () {
      final bytes = buildSampleVmd();
      final truncated = Uint8List.sublistView(bytes, 0, 80);
      expect(
        () => VmdModel.parse(truncated),
        throwsA(isA<PmxFormatException>()),
      );
    });

    test('rejects truncation inside the camera section', () {
      final bytes = buildSampleVmd();
      final truncated = Uint8List.sublistView(bytes, 0, bytes.length - 5);
      expect(
        () => VmdModel.parse(truncated),
        throwsA(isA<PmxFormatException>()),
      );
    });

    test('rejects absurd bone counts without allocating', () {
      final bytes = buildSampleVmd();
      // Bone count sits right after the 30-byte signature + 20-byte name.
      bytes.buffer.asByteData().setUint32(50, 0xFFFFFFFF, Endian.little);
      expect(() => VmdModel.parse(bytes), throwsA(isA<PmxFormatException>()));
    });

    test('rejects an invalid Shift-JIS name', () {
      final bytes = buildSampleVmd();
      // First byte of the first bone name: 0x83 lead with an invalid
      // trail byte 0x20.
      bytes[50] = 0x83;
      bytes[51] = 0x20;
      expect(() => VmdModel.parse(bytes), throwsA(isA<PmxFormatException>()));
    });

    test('error carries the failing section and offset', () {
      final bytes = buildSampleVmd();
      final truncated = Uint8List.sublistView(bytes, 0, 80);
      try {
        VmdModel.parse(truncated);
        fail('expected PmxFormatException');
      } on PmxFormatException catch (e) {
        expect(e.section, isNotNull);
        expect(e.offset, isNotNull);
      }
    });
  });
}
