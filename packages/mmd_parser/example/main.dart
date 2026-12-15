import 'dart:io';

import 'package:dart_mmd_parser/dart_mmd_parser.dart';

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln(
      'Usage: dart run example/main.dart <model.pmx> [output.pmx] [--vmd motion.vmd]',
    );
    exitCode = 64;
    return;
  }

  final bytes = await File(args[0]).readAsBytes();
  final model = PmxModel.parse(bytes);
  stdout.writeln(
    '${model.name} (${model.englishName}) — PMX ${model.header.version}',
  );
  stdout.writeln(
    '  vertices: ${model.vertices.length}, faces: ${model.faces.length}, '
    'materials: ${model.materials.length}, bones: ${model.bones.length}, '
    'morphs: ${model.morphs.length}',
  );
  stdout.writeln(
    '  rigid bodies: ${model.rigidBodies.length}, joints: ${model.joints.length}, '
    'soft bodies: ${model.softBodies.length}',
  );

  if (args.length > 1 && !args[1].startsWith('--')) {
    await File(args[1]).writeAsBytes(model.toBytes());
    stdout.writeln('Wrote ${args[1]}');
  }

  final vmdFlag = args.indexOf('--vmd');
  if (vmdFlag >= 0 && vmdFlag + 1 < args.length) {
    final motion = VmdModel.parse(await File(args[vmdFlag + 1]).readAsBytes());
    final sampler = VmdSampler(motion);
    stdout.writeln(
      'VMD "${motion.modelName}" (${motion.version.id}): '
      '${motion.boneFrames.length} bone keys, '
      '${motion.morphFrames.length} morph keys, '
      '${motion.cameraFrames.length} camera keys',
    );
    for (final frame in [0.0, 15.0, 30.0]) {
      final pose = sampler.sample(frame);
      final center = pose.bonePoses['センター'];
      stdout.writeln(
        '  frame $frame: ${pose.bonePoses.length} bones posed'
        '${center == null ? '' : ', センター pos ${center.$1.x} rot ${center.$2.w}'}, '
        'まばたき = ${pose.morphWeights['まばたき'] ?? 0}',
      );
    }
  }
}
