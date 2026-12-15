import 'dart:typed_data';

import 'package:dart_mmd_parser/dart_mmd_parser.dart';
import 'package:test/test.dart';

import 'support/vmd_builder.dart';

void main() {
  group('VMD round-trip', () {
    test('parse → write → parse preserves the model', () {
      final bytes = buildSampleVmd();
      final model = VmdModel.parse(bytes);
      final reparsed = VmdModel.parse(model.toBytes());
      expect(reparsed, model);
    });

    test('write is byte-identical for canonical input', () {
      final bytes = buildSampleVmd();
      final model = VmdModel.parse(bytes);
      expect(model.toBytes(), bytes);
    });

    test('typed builder model encodes to the same bytes', () {
      expect(buildSampleModel().toBytes(), buildSampleVmd());
    });

    test('parses all six sections', () {
      final model = VmdModel.parse(buildSampleVmd());
      expect(model.version, VmdVersion.v2);
      expect(model.modelName, 'テストモデル');
      expect(model.boneFrames.length, 3);
      expect(model.morphFrames.length, 3);
      expect(model.cameraFrames.length, 2);
      expect(model.lightFrames.length, 1);
      expect(model.shadowFrames.length, 2);
      expect(model.ikFrames.length, 2);
    });

    test('bone interpolation curves unpack per the on-disk packing', () {
      final model = VmdModel.parse(buildSampleVmd());
      final linear = model.boneFrames.first.interpolation;
      expect(linear.curveFor(0), BezCurve(20, 20, 107, 107));
      expect(linear.curveFor(1), BezCurve(20, 20, 107, 107));
      expect(linear.curveFor(2), BezCurve(20, 20, 107, 107));
      expect(linear.curveFor(3), BezCurve(20, 20, 107, 107));
      expect(linear.physicsDisabled, isFalse);
    });

    test('physics marker (99, 15) means physics disabled', () {
      final model = VmdModel.parse(buildSampleVmd());
      final disabled = model.boneFrames[1].interpolation;
      expect(disabled.physicsMarker, (99, 15));
      expect(disabled.physicsDisabled, isTrue);
    });

    test('halfwidth katakana morph names decode and re-encode', () {
      final model = VmdModel.parse(buildSampleVmd());
      final half = model.morphFrames.last;
      expect(half.morphName, String.fromCharCodes([0xFF71, 0xFF72, 0xFF73]));
      expect(model.toBytes(), buildSampleVmd());
    });

    test('camera perspective byte inverts on round-trip', () {
      final model = VmdModel.parse(buildSampleVmd());
      expect(model.cameraFrames[0].perspective, isTrue);
      expect(model.cameraFrames[1].perspective, isFalse);
    });

    test('IK toggles survive', () {
      final model = VmdModel.parse(buildSampleVmd());
      expect(model.ikFrames[0].toggles.length, 2);
      expect(model.ikFrames[0].toggles[0].boneName, '右足IK');
      expect(model.ikFrames[0].toggles[0].enabled, isTrue);
      expect(model.ikFrames[0].toggles[1].enabled, isFalse);
      expect(model.ikFrames[1].display, isFalse);
    });

    test('v1 (file) header with 10-byte model name round-trips', () {
      // 'テスト' is 6 CP932 bytes, fitting the v1 10-byte field;
      // the default fixture name is 12 bytes and would not.
      final bytes = buildSampleVmd(version: VmdVersion.v1, modelName: 'テスト');
      final model = VmdModel.parse(bytes);
      expect(model.version, VmdVersion.v1);
      expect(model.modelName, 'テスト');
      expect(model.toBytes(), bytes);
    });

    test('file ending after morphs parses with empty tail sections', () {
      final bytes = buildSampleVmd(omitTailSections: true);
      final model = VmdModel.parse(bytes);
      expect(model.cameraFrames, isEmpty);
      expect(model.lightFrames, isEmpty);
      expect(model.shadowFrames, isEmpty);
      expect(model.ikFrames, isEmpty);
      expect(model.toBytes(), bytes);
    });

    test('opaque Nuthouse01 tail is preserved verbatim', () {
      final tail = Uint8List.fromList('Nuthouse01'.codeUnits);
      final bytes = buildSampleVmd(opaqueTail: tail);
      final model = VmdModel.parse(bytes);
      expect(model.tailBytes, tail);
      expect(model.toBytes(), bytes);
    });

    test('unknown shadow mode byte is preserved', () {
      final bytes = buildSampleVmd();
      // Patch the first shadow frame's mode byte: shadow section
      // starts after camera+light; find it by scanning for the
      // known record pattern is overkill — instead build a model
      // with modeByte 7 and check the round-trip.
      final model = buildSampleModel();
      final patched = VmdModel(
        version: model.version,
        modelName: model.modelName,
        boneFrames: model.boneFrames,
        morphFrames: model.morphFrames,
        cameraFrames: model.cameraFrames,
        lightFrames: model.lightFrames,
        shadowFrames: [
          VmdShadowFrame(
            frameNumber: 0,
            mode: VmdShadowMode.mode2,
            modeByte: 7,
            distance: 0.5,
          ),
        ],
        ikFrames: model.ikFrames,
      );
      final reparsed = VmdModel.parse(patched.toBytes());
      expect(reparsed.shadowFrames.single.modeByte, 7);
      expect(reparsed.toBytes(), patched.toBytes());
      expect(bytes.length, greaterThan(0));
    });
  });
}
