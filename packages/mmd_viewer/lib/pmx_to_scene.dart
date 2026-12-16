import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dart_mmd_parser/dart_mmd_parser.dart';
import 'package:thermion_flutter/thermion_flutter.dart' as thermion;
import 'package:vector_math/vector_math.dart';

/// A decoded PMX texture in straight RGBA8 format together with its alpha
/// characteristics.
class ResolvedPmxTexture {
  const ResolvedPmxTexture({
    required this.pixels,
    required this.width,
    required this.height,
    this.hasAlpha = false,
    this.hasPartialAlpha = false,
  });

  final Uint8List pixels;
  final int width;
  final int height;
  final bool hasAlpha;
  final bool hasPartialAlpha;
}

/// Compacted per-material submesh backed by a Thermion/Filament renderable
/// asset with directly writable vertex buffers for skinning and morphs.
class PmxSubmesh {
  PmxSubmesh({
    required this.materialIndex,
    required this.asset,
    required this.vertexBuffer,
    required this.material,
    required this.baseDiffuse,
    required this.baseAlphaMode,
    required this.doubleSided,
    required this.hasTexture,
    required this.hasTextureAlpha,
    required this.texture,
    required this.vertexIndices,
    required this.bindPositions,
    required this.bindNormals,
    required this.bindTexCoords,
    required bool initiallyVisible,
  }) : positions = Float32List.fromList(bindPositions),
       normals = Float32List.fromList(bindNormals),
       tangentQuats = Float32List((bindNormals.length ~/ 3) * 4),
       texCoords = Float32List.fromList(bindTexCoords),
       _visible = initiallyVisible {
    packNormalsToTangentQuats(bindNormals, tangentQuats);
  }

  final int materialIndex;
  final thermion.ThermionAsset asset;
  final thermion.VertexBuffer? vertexBuffer;
  thermion.UbershaderMaterialInstance material;
  final Vector4 baseDiffuse;
  thermion.AlphaMode baseAlphaMode;
  final bool doubleSided;
  final bool hasTexture;
  final bool hasTextureAlpha;
  final thermion.Texture? texture;

  /// Maps local vertex index `0..vertexCount-1` -> global [PmxModel.vertices] index.
  final Int32List vertexIndices;
  final Float32List bindPositions;
  final Float32List bindNormals;
  final Float32List bindTexCoords;
  final Float32List positions;
  final Float32List normals;
  final Float32List tangentQuats;
  final Float32List texCoords;

  /// Tracks whether [texCoords] currently deviates from [bindTexCoords].
  bool uvDirty = false;
  bool _visible;
  double _lastR = double.nan;
  double _lastG = double.nan;
  double _lastB = double.nan;
  double _lastA = double.nan;

  bool get visible => _visible;

  /// Uploads deformed vertex positions to buffer 0 (POSITION).
  Future<void> uploadPositions(Float32List pos) async {
    final vb = vertexBuffer;
    if (vb == null || !vb.supportsSetBufferAt) return;
    await vb.setBufferAt(0, pos);
  }

  /// Uploads pre-packed Filament tangent-space quaternions to buffer 1 (TANGENTS).
  Future<void> uploadTangentQuats(Float32List quats) async {
    final vb = vertexBuffer;
    if (vb == null || !vb.supportsSetBufferAt) return;
    await vb.setBufferAt(1, quats);
  }

  /// Encodes deformed vertex normals as Filament tangent-space quaternions and
  /// uploads them to buffer 1 (TANGENTS).
  Future<void> uploadNormals(Float32List norm) async {
    final vb = vertexBuffer;
    if (vb == null || !vb.supportsSetBufferAt) return;
    packNormalsToTangentQuats(norm, tangentQuats);
    await vb.setBufferAt(1, tangentQuats);
  }

  /// Uploads morphed UV0 coordinates to buffer 2 (UV0).
  Future<void> uploadTexCoords(Float32List uv) async {
    final vb = vertexBuffer;
    if (vb == null || !vb.supportsSetBufferAt) return;
    await vb.setBufferAt(2, uv);
  }

  /// Shows or hides this submesh using Filament's visibility layer mask.
  Future<void> setVisible(thermion.ThermionViewer viewer, bool visible) async {
    if (_visible == visible) return;
    _visible = visible;
    await viewer.app.renderableManager.setLayerMask(
      asset.entity,
      0xFF,
      visible ? 1 : 0,
    );
  }

  /// Updates the material base color factor and visibility from a material morph.
  /// Skips all FFI calls when the color has not changed since the last upload.
  Future<void> applyMaterialColor(
    thermion.ThermionViewer viewer,
    double r,
    double g,
    double b,
    double a,
  ) async {
    if ((r - _lastR).abs() < 1e-4 &&
        (g - _lastG).abs() < 1e-4 &&
        (b - _lastB).abs() < 1e-4 &&
        (a - _lastA).abs() < 1e-4) {
      return;
    }
    _lastR = r;
    _lastG = g;
    _lastB = b;
    _lastA = a;
    await material.setBaseColorFactor(r, g, b, a);
    // Scale emissive ambient floor with diffuse and alpha so shadowed areas
    // stay softly lit (MMD-style) while faded overlays do not glow.
    const amb = PmxSceneConverter.mmdAmbientStrength;
    await material.setEmissiveFactor(r * amb * a, g * amb * a, b * amb * a, 0.0);
    await setVisible(viewer, a > 0.001);
  }

  /// Restores bind-pose geometry, UVs, and material color.
  Future<void> resetToBindPose(thermion.ThermionViewer viewer) async {
    positions.setAll(0, bindPositions);
    normals.setAll(0, bindNormals);
    await uploadPositions(positions);
    await uploadNormals(normals);
    if (uvDirty) {
      texCoords.setAll(0, bindTexCoords);
      await uploadTexCoords(texCoords);
      uvDirty = false;
    }
    await applyMaterialColor(
      viewer,
      baseDiffuse.x,
      baseDiffuse.y,
      baseDiffuse.z,
      baseDiffuse.w,
    );
  }

  /// Packs unit vertex normals (`FLOAT3`) into Filament's tangent-space
  /// quaternion attribute (`FLOAT4` `(x, y, z, w)` where `q * (0, 0, 1) * q^-1 = N`).
  static void packNormalsToTangentQuats(
    Float32List normals,
    Float32List outQuats,
  ) {
    final count = normals.length ~/ 3;
    for (var i = 0; i < count; i++) {
      final nOff = i * 3;
      final qOff = i * 4;
      var nx = normals[nOff];
      var ny = normals[nOff + 1];
      var nz = normals[nOff + 2];
      final nLenSq = nx * nx + ny * ny + nz * nz;
      if (nLenSq > 1e-12) {
        final invN = 1.0 / math.sqrt(nLenSq);
        nx *= invN;
        ny *= invN;
        nz *= invN;
      } else {
        nx = 0.0;
        ny = 0.0;
        nz = 1.0;
      }

      if (nz >= -0.9999) {
        final qx = -ny;
        final qy = nx;
        final qw = 1.0 + nz;
        final invQ = 1.0 / math.sqrt(qx * qx + qy * qy + qw * qw);
        outQuats[qOff] = qx * invQ;
        outQuats[qOff + 1] = qy * invQ;
        outQuats[qOff + 2] = 0.0;
        outQuats[qOff + 3] = qw * invQ;
      } else {
        // 180-degree rotation around X maps (0, 0, 1) to (0, 0, -1).
        outQuats[qOff] = 1.0;
        outQuats[qOff + 1] = 0.0;
        outQuats[qOff + 2] = 0.0;
        outQuats[qOff + 3] = 0.0;
      }
    }
  }
}

/// Result of converting a [PmxModel] into Thermion/Filament resources.
class PmxSceneResult {
  const PmxSceneResult({
    required this.submeshes,
    required this.bounds,
    required this.sampler,
    required this.textures,
  });

  final List<PmxSubmesh> submeshes;
  final Aabb3 bounds;
  final thermion.TextureSampler sampler;
  final List<thermion.Texture> textures;

  /// Releases all Filament assets, material instances, textures, and samplers.
  Future<void> dispose(thermion.ThermionViewer viewer) async {
    for (final s in submeshes) {
      try {
        await viewer.destroyAsset(s.asset);
      } catch (_) {}
      try {
        await s.material.materialInstance.destroy();
      } catch (_) {}
    }
    for (final t in textures) {
      try {
        await t.destroy();
      } catch (_) {}
    }
    try {
      await sampler.dispose();
    } catch (_) {}
  }
}

/// Converts parser output to Thermion/Filament resources.
///
/// Compacts each material into its own [PmxSubmesh] with directly writable
/// Filament vertex buffers so CPU skinning and morph evaluation only upload
/// vertices belonging to each material.
class PmxSceneConverter {
  const PmxSceneConverter({
    this.resolveTexture,
    this.useTextureAlpha = false,
  });

  /// Loads a texture by its PMX-relative path, or returns null when
  /// unavailable.
  final Future<ResolvedPmxTexture?> Function(String path)? resolveTexture;

  /// When true, applies alpha-cutout ([thermion.AlphaMode.MASK]) to textured
  /// materials even when `material.diffuse.w == 1.0`. Off by default because
  /// many PMX models (e.g. game rips) pack non-opacity masks into the texture
  /// alpha channel and expect opaque depth-writing draws.
  final bool useTextureAlpha;

  /// Builds one compacted [PmxSubmesh] per material and uploads them into
  /// [viewer].
  Future<PmxSceneResult> toThermionScene(
    PmxModel model,
    thermion.ThermionViewer viewer,
  ) async {
    final app = viewer.app;
    final submeshes = <PmxSubmesh>[];
    final bounds = _computeBounds(model.vertices);
    final sampler = await app.createTextureSampler(
      minFilter: thermion.TextureMinFilter.LINEAR,
      magFilter: thermion.TextureMagFilter.LINEAR,
      wrapS: thermion.TextureWrapMode.REPEAT,
      wrapT: thermion.TextureWrapMode.REPEAT,
    );
    final uploadedTextures = <int, ({thermion.Texture tex, bool hasAlpha})>{};
    final ownedTextures = <thermion.Texture>[];
    var faceCursor = 0;

    for (var matIdx = 0; matIdx < model.materials.length; matIdx++) {
      final material = model.materials[matIdx];
      final triCount = material.surfaceCount ~/ 3;
      if (triCount <= 0) continue;
      final end = math.min(faceCursor + triCount, model.faces.length);
      if (faceCursor >= end) break;
      final tris = model.faces.sublist(faceCursor, end);
      faceCursor = end;

      final data = compactSubmeshData(model.vertices, tris);
      if (data.indices.isEmpty || data.positions.isEmpty) continue;

      final uploadedTex = await _resolveAndUploadTexture(
        model,
        material,
        app,
        uploadedTextures,
        ownedTextures,
      );

      final d = material.diffuse;
      final doubleSided = (material.flags & 0x01) != 0;
      final alphaMode = _chooseAlphaMode(
        diffuseAlpha: d.w,
        hasTextureAlpha: uploadedTex?.hasAlpha ?? false,
      );

      final ubershader = await _createMaterialInstance(
        app: app,
        sampler: sampler,
        diffuse: Vector4(d.x, d.y, d.z, d.w),
        doubleSided: doubleSided,
        alphaMode: alphaMode,
        texture: uploadedTex?.tex,
      );

      final geometry = thermion.Geometry(
        Float32List.fromList(data.positions),
        data.indices,
        normals: Float32List.fromList(data.normals),
        uvs: Float32List.fromList(data.texCoords),
        indexType: data.vertexIndices.length > 65535
            ? thermion.IndexType.UINT
            : thermion.IndexType.USHORT,
      );

      final asset = await viewer.createGeometry(
        geometry,
        materialInstances: [ubershader.materialInstance],
      );

      // Disable frustum culling so animated bones/physics never clip out of the
      // bind-pose bounding box.
      await app.renderableManager.setCulling(asset.entity, false);

      // Hide materials whose bind-pose alpha is 0 (often morph-controlled
      // overlays such as blush, tears, or alternate outfit parts).
      final initiallyVisible = d.w > 0.001;
      if (!initiallyVisible) {
        await app.renderableManager.setLayerMask(asset.entity, 0xFF, 0);
      }

      submeshes.add(
        PmxSubmesh(
          materialIndex: matIdx,
          asset: asset,
          vertexBuffer: asset.getVertexBuffer(),
          material: ubershader,
          baseDiffuse: Vector4(d.x, d.y, d.z, d.w),
          baseAlphaMode: alphaMode,
          doubleSided: doubleSided,
          hasTexture: uploadedTex != null,
          hasTextureAlpha: uploadedTex?.hasAlpha ?? false,
          texture: uploadedTex?.tex,
          vertexIndices: data.vertexIndices,
          bindPositions: data.positions,
          bindNormals: data.normals,
          bindTexCoords: data.texCoords,
          initiallyVisible: initiallyVisible,
        ),
      );
    }

    return PmxSceneResult(
      submeshes: submeshes,
      bounds: bounds,
      sampler: sampler,
      textures: ownedTextures,
    );
  }

  /// Rebuilds a submesh's material instance with a new [alphaMode] (for
  /// toggling texture alpha cutout at runtime).
  static Future<void> swapSubmeshAlphaMode({
    required thermion.ThermionViewer viewer,
    required thermion.TextureSampler sampler,
    required PmxSubmesh submesh,
    required thermion.AlphaMode alphaMode,
  }) async {
    if (submesh.baseAlphaMode == alphaMode) return;
    final oldMat = submesh.material;
    final newMat = await _createMaterialInstance(
      app: viewer.app,
      sampler: sampler,
      diffuse: submesh.baseDiffuse,
      doubleSided: submesh.doubleSided,
      alphaMode: alphaMode,
      texture: submesh.texture,
    );
    await submesh.asset.setMaterialInstanceAt(newMat.materialInstance);
    submesh.material = newMat;
    submesh.baseAlphaMode = alphaMode;
    try {
      await oldMat.materialInstance.destroy();
    } catch (_) {}
  }

  thermion.AlphaMode _chooseAlphaMode({
    required double diffuseAlpha,
    required bool hasTextureAlpha,
  }) {
    if (diffuseAlpha < 0.999) {
      return thermion.AlphaMode.BLEND;
    }
    if (useTextureAlpha && hasTextureAlpha) {
      return thermion.AlphaMode.MASK;
    }
    return thermion.AlphaMode.OPAQUE;
  }

  Future<({thermion.Texture tex, bool hasAlpha})?> _resolveAndUploadTexture(
    PmxModel model,
    PmxMaterial material,
    thermion.FilamentApp app,
    Map<int, ({thermion.Texture tex, bool hasAlpha})> cache,
    List<thermion.Texture> ownedTextures,
  ) async {
    final texIndex = material.textureIndex;
    if (resolveTexture == null ||
        texIndex < 0 ||
        texIndex >= model.textures.length) {
      return null;
    }
    final cached = cache[texIndex];
    if (cached != null) return cached;

    final resolved = await resolveTexture!(model.textures[texIndex]);
    if (resolved == null) return null;

    final tex = await app.createTexture(
      resolved.width,
      resolved.height,
      levels: 1,
      flags: const {
        thermion.TextureUsage.TEXTURE_USAGE_SAMPLEABLE,
        thermion.TextureUsage.TEXTURE_USAGE_UPLOADABLE,
      },
      textureFormat: thermion.TextureFormat.SRGB8_A8,
    );
    await tex.setImage(
      0,
      resolved.pixels,
      resolved.width,
      resolved.height,
      thermion.PixelDataFormat.RGBA,
      thermion.PixelDataType.UBYTE,
    );
    final entry = (tex: tex, hasAlpha: resolved.hasAlpha);
    cache[texIndex] = entry;
    ownedTextures.add(tex);
    return entry;
  }

  /// Ambient/emissive floor applied to PMX materials so shadowed regions match
  /// MMD's bright toon aesthetic instead of crushing to pitch black under PBR.
  static const double mmdAmbientStrength = 0.58;

  static Future<thermion.UbershaderMaterialInstance> _createMaterialInstance({
    required thermion.FilamentApp app,
    required thermion.TextureSampler sampler,
    required Vector4 diffuse,
    required bool doubleSided,
    required thermion.AlphaMode alphaMode,
    required thermion.Texture? texture,
  }) async {
    final hasTex = texture != null;
    final mat = await app.createUbershaderMaterial(
      doubleSided: doubleSided,
      hasBaseColorTexture: hasTex,
      baseColorUV: hasTex ? 0 : -1,
      hasEmissiveTexture: hasTex,
      emissiveUV: hasTex ? 0 : -1,
      alphaMode: alphaMode,
    );
    await mat.setBaseColorFactor(diffuse.x, diffuse.y, diffuse.z, diffuse.w);
    await mat.setEmissiveFactor(
      diffuse.x * mmdAmbientStrength * diffuse.w,
      diffuse.y * mmdAmbientStrength * diffuse.w,
      diffuse.z * mmdAmbientStrength * diffuse.w,
      0.0,
    );
    await mat.setMetallicFactor(0.0);
    await mat.setRoughnessFactor(1.0);
    await mat.setDoubleSided(doubleSided);
    if (texture != null) {
      await mat.setBaseColorTexture(texture, sampler);
      await mat.setEmissiveTexture(texture, sampler);
    }
    return mat;
  }

  /// Remaps [tris] into compact local vertex indices in first-appearance order.
  static ({Int32List sourceVertices, List<int> indices}) compactTriangles(
    List<(int, int, int)> tris,
  ) {
    final globalToLocal = <int, int>{};
    final localToGlobal = <int>[];
    final indices = <int>[];

    int mapVertex(int globalIdx) {
      return globalToLocal.putIfAbsent(globalIdx, () {
        final localIdx = localToGlobal.length;
        localToGlobal.add(globalIdx);
        return localIdx;
      });
    }

    for (final (a, b, c) in tris) {
      // PMX stores left-handed CW triangles; without negating Z, (a, b, c) is
      // already right-handed CCW (cross(b - a, c - a) aligns with vertex normals).
      indices
        ..add(mapVertex(a))
        ..add(mapVertex(b))
        ..add(mapVertex(c));
    }

    return (
      sourceVertices: Int32List.fromList(localToGlobal),
      indices: indices,
    );
  }

  /// Compacts [tris] so only vertices actually referenced by this material are
  /// stored in the submesh's vertex buffer.
  static ({
    Int32List vertexIndices,
    Float32List positions,
    Float32List normals,
    Float32List texCoords,
    List<int> indices,
  })
  compactSubmeshData(
    List<PmxVertex> vertices,
    List<(int, int, int)> tris,
  ) {
    final (:sourceVertices, :indices) = compactTriangles(tris);
    final maxVert = vertices.length;
    final count = sourceVertices.length;
    final positions = Float32List(count * 3);
    final normals = Float32List(count * 3);
    final texCoords = Float32List(count * 2);

    for (var i = 0; i < count; i++) {
      final safeIdx = sourceVertices[i].clamp(0, maxVert - 1);
      sourceVertices[i] = safeIdx;
      final v = vertices[safeIdx];
      positions[i * 3] = v.position.x;
      positions[i * 3 + 1] = v.position.y;
      positions[i * 3 + 2] = v.position.z;
      normals[i * 3] = v.normal.x;
      normals[i * 3 + 1] = v.normal.y;
      normals[i * 3 + 2] = v.normal.z;
      // PMX (DirectX) UV origin is top-left (v = 0 at top).
      texCoords[i * 2] = v.uv.x;
      texCoords[i * 2 + 1] = v.uv.y;
    }

    return (
      vertexIndices: sourceVertices,
      positions: positions,
      normals: normals,
      texCoords: texCoords,
      indices: indices,
    );
  }

  Aabb3 _computeBounds(List<PmxVertex> vertices) {
    if (vertices.isEmpty) {
      return Aabb3.minMax(Vector3(-1, 0, -1), Vector3(1, 2, 1));
    }
    var minX = double.infinity;
    var minY = double.infinity;
    var minZ = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;
    var maxZ = double.negativeInfinity;
    for (final v in vertices) {
      final p = v.position;
      if (p.x < minX) minX = p.x;
      if (p.y < minY) minY = p.y;
      if (p.z < minZ) minZ = p.z;
      if (p.x > maxX) maxX = p.x;
      if (p.y > maxY) maxY = p.y;
      if (p.z > maxZ) maxZ = p.z;
    }
    return Aabb3.minMax(
      Vector3(minX, minY, minZ),
      Vector3(maxX, maxY, maxZ),
    );
  }
}
