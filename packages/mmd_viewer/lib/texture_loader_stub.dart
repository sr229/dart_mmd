import 'dart:typed_data';

/// Web stub: local filesystem paths are not directly readable on web;
/// use ZIP bundles instead.
Future<Uint8List?> readRelativeFileBytes(
  String? baseFilePath,
  String relativePath,
) async => null;
