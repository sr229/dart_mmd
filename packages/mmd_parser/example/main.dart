import 'dart:io';

import 'package:dart_mmd_parser/dart_mmd_parser.dart';

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln(
      'Usage: dart run example/main.dart <model.pmx> [output.pmx]',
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

  if (args.length > 1) {
    await File(args[1]).writeAsBytes(model.toBytes());
    stdout.writeln('Wrote ${args[1]}');
  }
}
