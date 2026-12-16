import 'dart:io';
import 'dart:typed_data';

/// Desktop/mobile implementation: resolves [relativePath] relative to
/// [baseFilePath]'s parent directory, with case-insensitive fallback.
Future<Uint8List?> readRelativeFileBytes(
  String? baseFilePath,
  String relativePath,
) async {
  if (baseFilePath == null || baseFilePath.isEmpty || relativePath.isEmpty) {
    return null;
  }

  final baseDir = File(baseFilePath).parent;
  final segments = relativePath
      .replaceAll('\\', '/')
      .split('/')
      .where((s) => s.isNotEmpty && s != '.')
      .toList();

  var currentDir = baseDir;
  for (var i = 0; i < segments.length - 1; i++) {
    final seg = segments[i];
    if (seg == '..') {
      currentDir = currentDir.parent;
      continue;
    }
    final exactDir = Directory(
      '${currentDir.path}${Platform.pathSeparator}$seg',
    );
    if (await exactDir.exists()) {
      currentDir = exactDir;
      continue;
    }
    final matched = await _findEntryCaseInsensitive(
      currentDir,
      seg,
      isDir: true,
    );
    if (matched is Directory) {
      currentDir = matched;
    } else {
      return null;
    }
  }

  if (segments.isEmpty) return null;
  final fileName = segments.last;
  final exactFile = File(
    '${currentDir.path}${Platform.pathSeparator}$fileName',
  );
  if (await exactFile.exists()) {
    return exactFile.readAsBytes();
  }
  final matched = await _findEntryCaseInsensitive(
    currentDir,
    fileName,
    isDir: false,
  );
  if (matched is File) {
    return matched.readAsBytes();
  }
  return null;
}

Future<FileSystemEntity?> _findEntryCaseInsensitive(
  Directory dir,
  String targetName, {
  required bool isDir,
}) async {
  if (!await dir.exists()) return null;
  final lower = targetName.toLowerCase();
  await for (final entity in dir.list(followLinks: false)) {
    final name = entity.uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull;
    if (name != null && name.toLowerCase() == lower) {
      if (isDir && entity is Directory) return entity;
      if (!isDir && entity is File) return entity;
    }
  }
  return null;
}
