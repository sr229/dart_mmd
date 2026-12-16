import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';

import 'pmx_to_scene.dart';
import 'texture_loader_stub.dart' if (dart.library.io) 'texture_loader_io.dart';

/// A single `.pmx` or `.vmd` entry extracted from a ZIP archive.
class ZipModelEntry {
  const ZipModelEntry({required this.path, required this.bytes});

  final String path;
  final Uint8List bytes;

  String get fileName => path.split('/').last;
  String get directory {
    final idx = path.lastIndexOf('/');
    return idx < 0 ? '' : path.substring(0, idx);
  }
}

/// Audio file extensions supported for MMD playback.
const List<String> kSupportedAudioExtensions = [
  'mp3',
  'wav',
  'ogg',
  'm4a',
  'aac',
  'flac',
];

bool isAudioFileName(String name) {
  final lower = name.toLowerCase();
  return kSupportedAudioExtensions.any((ext) => lower.endsWith('.$ext'));
}

String? mimeTypeForAudioFile(String name) {
  final lower = name.toLowerCase();
  if (lower.endsWith('.mp3')) return 'audio/mpeg';
  if (lower.endsWith('.wav')) return 'audio/wav';
  if (lower.endsWith('.ogg')) return 'audio/ogg';
  if (lower.endsWith('.m4a')) return 'audio/mp4';
  if (lower.endsWith('.aac')) return 'audio/aac';
  if (lower.endsWith('.flac')) return 'audio/flac';
  return null;
}

/// Contents extracted from an MMD `.zip` bundle.
class MmdZipBundle {
  MmdZipBundle({
    required this.pmxEntries,
    required this.vmdEntries,
    required this.audioEntries,
    required Map<String, Uint8List> filesByPath,
  }) : _filesByPath = filesByPath,
       _filesByLowerPath = {
         for (final e in filesByPath.entries) e.key.toLowerCase(): e.value,
       };

  final List<ZipModelEntry> pmxEntries;
  final List<ZipModelEntry> vmdEntries;
  final List<ZipModelEntry> audioEntries;
  final Map<String, Uint8List> _filesByPath;
  final Map<String, Uint8List> _filesByLowerPath;

  /// Looks up a texture/file relative to [baseDir] inside the ZIP archive.
  Uint8List? resolveRelativeBytes(String baseDir, String relativePath) {
    final normalized = normalizeRelativePath(baseDir, relativePath);
    if (normalized.isEmpty) return null;
    return _filesByPath[normalized] ??
        _filesByLowerPath[normalized.toLowerCase()];
  }
}

/// Extracts PMX models, VMD motions, and texture/asset bytes from a ZIP.
MmdZipBundle extractMmdZip(Uint8List zipBytes) {
  final archive = ZipDecoder().decodeBytes(zipBytes);
  final pmxEntries = <ZipModelEntry>[];
  final vmdEntries = <ZipModelEntry>[];
  final audioEntries = <ZipModelEntry>[];
  final filesByPath = <String, Uint8List>{};

  for (final file in archive) {
    if (!file.isFile) continue;
    final normPath = normalizeRelativePath('', file.name);
    if (normPath.isEmpty) continue;
    final bytes = Uint8List.fromList(file.content);
    final lower = normPath.toLowerCase();

    if (lower.endsWith('.pmx')) {
      pmxEntries.add(ZipModelEntry(path: normPath, bytes: bytes));
    } else if (lower.endsWith('.vmd')) {
      vmdEntries.add(ZipModelEntry(path: normPath, bytes: bytes));
    } else if (isAudioFileName(lower)) {
      audioEntries.add(ZipModelEntry(path: normPath, bytes: bytes));
    } else {
      filesByPath[normPath] = bytes;
    }
  }

  return MmdZipBundle(
    pmxEntries: pmxEntries,
    vmdEntries: vmdEntries,
    audioEntries: audioEntries,
    filesByPath: filesByPath,
  );
}

/// Normalizes [relativePath] against [baseDir] using `/` separators and
/// resolving `.` and `..`.
String normalizeRelativePath(String baseDir, String relativePath) {
  final combined = baseDir.isEmpty ? relativePath : '$baseDir/$relativePath';
  final parts = combined.replaceAll('\\', '/').split('/');
  final stack = <String>[];
  for (final part in parts) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') {
      if (stack.isNotEmpty) stack.removeLast();
    } else {
      stack.add(part);
    }
  }
  return stack.join('/');
}

/// Resolves and decodes textures for a PMX model, caching decoded RGBA
/// [ResolvedPmxTexture] instances by normalized path.
class PmxTextureResolver {
  PmxTextureResolver._(this._loadBytes);

  /// Resolves textures from a ZIP bundle relative to [pmxDir].
  factory PmxTextureResolver.fromZip(MmdZipBundle bundle, String pmxDir) {
    return PmxTextureResolver._(
      (relPath) async => bundle.resolveRelativeBytes(pmxDir, relPath),
    );
  }

  /// Resolves textures from the local filesystem relative to [pmxFilePath].
  factory PmxTextureResolver.fromDisk(String? pmxFilePath) {
    return PmxTextureResolver._(
      (relPath) => readRelativeFileBytes(pmxFilePath, relPath),
    );
  }

  final Future<Uint8List?> Function(String relativePath) _loadBytes;
  final Map<String, Future<ResolvedPmxTexture?>> _cache = {};

  int resolvedCount = 0;
  int totalRequested = 0;

  Future<ResolvedPmxTexture?> resolve(String relativePath) {
    final key = relativePath.replaceAll('\\', '/').toLowerCase();
    return _cache.putIfAbsent(key, () async {
      totalRequested++;
      final bytes = await _loadBytes(relativePath);
      if (bytes == null || bytes.isEmpty) return null;
      final tex = await _decodeTexture(bytes, relativePath);
      if (tex != null) resolvedCount++;
      return tex;
    });
  }

  Future<ResolvedPmxTexture?> _decodeTexture(
    Uint8List bytes,
    String path,
  ) async {
    try {
      if (path.toLowerCase().endsWith('.tga')) {
        final tga = _decodeTgaToRgba(bytes);
        if (tga != null) {
          final alpha = _inspectAlpha(tga.pixels);
          return ResolvedPmxTexture(
            pixels: tga.pixels,
            width: tga.width,
            height: tga.height,
            hasAlpha: alpha.hasAlpha,
            hasPartialAlpha: alpha.hasPartialAlpha,
          );
        }
      }
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final image = frame.image;
      final width = image.width;
      final height = image.height;
      final byteData = await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      image.dispose();
      codec.dispose();
      if (byteData == null) return null;
      final rgba = byteData.buffer.asUint8List(
        byteData.offsetInBytes,
        byteData.lengthInBytes,
      );
      final alpha = _inspectAlpha(rgba);
      return ResolvedPmxTexture(
        pixels: rgba,
        width: width,
        height: height,
        hasAlpha: alpha.hasAlpha,
        hasPartialAlpha: alpha.hasPartialAlpha,
      );
    } catch (_) {
      return null;
    }
  }

  static ({bool hasAlpha, bool hasPartialAlpha}) _inspectAlpha(Uint8List rgba) {
    var hasAlpha = false;
    var hasPartialAlpha = false;
    for (var i = 3; i < rgba.length; i += 4) {
      final a = rgba[i];
      if (a < 255) {
        hasAlpha = true;
        if (a > 8 && a < 247) {
          hasPartialAlpha = true;
          break;
        }
      }
    }
    return (hasAlpha: hasAlpha, hasPartialAlpha: hasPartialAlpha);
  }
}

/// Minimal 24/32-bit uncompressed and RLE TGA decoder for common MMD textures.
({Uint8List pixels, int width, int height})? _decodeTgaToRgba(Uint8List data) {
  if (data.length < 18) return null;
  final idLength = data[0];
  final colorMapType = data[1];
  final imageType = data[2];
  if (colorMapType != 0 || (imageType != 2 && imageType != 10)) {
    return null;
  }
  final width = data[12] | (data[13] << 8);
  final height = data[14] | (data[15] << 8);
  final bpp = data[16];
  final descriptor = data[17];
  if (width <= 0 || height <= 0 || (bpp != 24 && bpp != 32)) {
    return null;
  }

  final bytesPerPixel = bpp ~/ 8;
  final pixelCount = width * height;
  final out = Uint8List(pixelCount * 4);
  var src = 18 + idLength;
  if (src >= data.length) return null;

  final topToBottom = (descriptor & 0x20) != 0;

  void writePixel(int pixelIdx, int r, int g, int b, int a) {
    final row = pixelIdx ~/ width;
    final col = pixelIdx % width;
    final dstRow = topToBottom ? row : (height - 1 - row);
    final dst = (dstRow * width + col) * 4;
    out[dst] = r;
    out[dst + 1] = g;
    out[dst + 2] = b;
    out[dst + 3] = a;
  }

  var p = 0;
  if (imageType == 2) {
    while (p < pixelCount && src + bytesPerPixel <= data.length) {
      final b = data[src];
      final g = data[src + 1];
      final r = data[src + 2];
      final a = bytesPerPixel == 4 ? data[src + 3] : 255;
      writePixel(p++, r, g, b, a);
      src += bytesPerPixel;
    }
  } else {
    while (p < pixelCount && src < data.length) {
      final header = data[src++];
      final count = (header & 0x7F) + 1;
      if ((header & 0x80) != 0) {
        if (src + bytesPerPixel > data.length) break;
        final b = data[src];
        final g = data[src + 1];
        final r = data[src + 2];
        final a = bytesPerPixel == 4 ? data[src + 3] : 255;
        src += bytesPerPixel;
        for (var i = 0; i < count && p < pixelCount; i++) {
          writePixel(p++, r, g, b, a);
        }
      } else {
        for (var i = 0; i < count && p < pixelCount; i++) {
          if (src + bytesPerPixel > data.length) break;
          final b = data[src];
          final g = data[src + 1];
          final r = data[src + 2];
          final a = bytesPerPixel == 4 ? data[src + 3] : 255;
          writePixel(p++, r, g, b, a);
          src += bytesPerPixel;
        }
      }
    }
  }

  return (pixels: out, width: width, height: height);
}
