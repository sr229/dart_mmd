/// PMX parser and writer for Dart.
///
/// Reads and writes MikuMikuDance (MMD) PMX 2.0 and 2.1 model files
/// into typed, immutable model classes.
///
/// ```dart
/// import 'dart:io';
/// import 'package:dart_mmd_parser/dart_mmd_parser.dart';
///
/// final bytes = await File('model.pmx').readAsBytes();
/// final model = PmxModel.parse(bytes);
/// print('${model.vertices.length} vertices, ${model.bones.length} bones');
/// await File('roundtrip.pmx').writeAsBytes(model.toBytes());
/// ```
library;

export 'src/errors.dart';
export 'src/model/bone.dart';
export 'src/model/display_frame.dart';
export 'src/model/header.dart';
export 'src/model/joint.dart';
export 'src/model/material.dart';
export 'src/model/morph.dart';
export 'src/model/pmx_model.dart';
export 'src/model/rigid_body.dart';
export 'src/model/soft_body.dart';
export 'src/model/vectors.dart';
export 'src/model/vertex.dart';
export 'src/model/vmd_curves.dart';
export 'src/model/vmd_model.dart';
export 'src/model/vmd_tracks.dart';
export 'src/vmd/vmd_sampler.dart';
export 'src/reader.dart';
export 'src/text_codec.dart';
export 'src/vmd/shift_jis.dart';
export 'src/writer.dart';
