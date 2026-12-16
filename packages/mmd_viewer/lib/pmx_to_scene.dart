import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dart_mmd_parser/dart_mmd_parser.dart';
import 'package:flutter_scene/scene.dart';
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

/// Compacted per-material submesh backed by a [Mesh] whose geometry keeps a
/// CPU-side copy so skinning and morph evaluation can upload deformed
/// attributes every frame.
class PmxSubmesh {
  PmxSubmesh({
    required this.materialIndex,
    required this.node,
    required this.mesh,
    required this.geometry,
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
  }) : _visible = initiallyVisible;

  final int materialIndex;
  final Node node;
  final Mesh mesh;
  final MeshGeometry geometry;
  final PhysicallyBasedMaterial material;
  final Vector4 baseDiffuse;
  AlphaMode baseAlphaMode;
  final bool doubleSided;
  final bool hasTexture;
  final bool hasTextureAlpha;
  final Texture2D? texture;

  /// Maps local vertex index `0..vertexCount-1` -> global [PmxModel.vertices] index.
  final Int32List vertexIndices;
  final Float32List bindPositions;
  final Float32List bindNormals;
  final Float32List bindTexCoords;

  /// Tracks whether [bindTexCoords] has been superseded by morphed UVs, so
  /// [resetToBindPose] knows whether the UV buffer needs restoring.
  bool uvDirty = false;
  bool _visible;
  double _lastR = double.nan;
  double _lastG = double.nan;
  double _lastB = double.nan;
  double _lastA = double.nan;

  bool get visible => _visible;

  /// Uploads deformed vertex positions. The geometry copies the array, so the
  /// caller may reuse its buffer.
  void uploadPositions(Float32List pos) {
    geometry.updatePositions(pos);
  }

  /// Uploads deformed vertex normals.
  void uploadNormals(Float32List norm) {
    geometry.updateNormals(norm);
  }

  /// Uploads morphed UV0 coordinates.
  void uploadTexCoords(Float32List uv) {
    geometry.updateTexCoords(uv);
    uvDirty = true;
  }

  /// Shows or hides every primitive of this submesh.
  void setVisible(bool visible) {
    if (_visible == visible) return;
    _visible = visible;
    for (final primitive in mesh.primitives) {
      primitive.visible = visible;
    }
  }

  /// Updates the material base color factor and visibility from a material
  /// morph. Skips all work when the color has not changed since the last
  /// upload.
  void applyMaterialColor(double r, double g, double b, double a) {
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
    material.baseColorFactor = Vector4(r, g, b, a);
    // Scale emissive ambient floor with diffuse and alpha so shadowed areas
    // stay softly lit (MMD-style) while faded overlays do not glow.
    const amb = PmxSceneConverter.mmdAmbientStrength;
    material.emissiveFactor = Vector4(r * amb * a, g * amb * a, b * amb * a, 0.0);
    setVisible(a > 0.001);
  }

  /// Restores bind-pose geometry, UVs, and material color.
  void resetToBindPose() {
    geometry.updatePositions(bindPositions);
    geometry.updateNormals(bindNormals);
    if (uvDirty) {
      geometry.updateTexCoords(bindTexCoords);
      uvDirty = false;
    }
    // Force the material refresh even when the base color is unchanged.
    _lastR = _lastG = _lastB = _lastA = double.nan;
    applyMaterialColor(
      baseDiffuse.x,
      baseDiffuse.y,
      baseDiffuse.z,
      baseDiffuse.w,
    );
  }

  /// Toggles texture-alpha cutout at runtime. Blend materials keep blending;
  /// everything else falls back to opaque unless [enabled] and the texture
  /// actually uses alpha.
  void setUseTextureAlpha(bool enabled) {
    final mode = baseDiffuse.w < 0.999
        ? AlphaMode.blend
        : (enabled && hasTexture && hasTextureAlpha
              ? AlphaMode.mask
              : AlphaMode.opaque);
    if (material.alphaMode == mode) return;
    material.alphaMode = mode;
    baseAlphaMode = mode;
  }
}

/// Result of converting a [PmxModel] into flutter_scene resources.
class PmxSceneResult {
  const PmxSceneResult({
    required this.submeshes,
    required this.bounds,
    required this.textures,
  });

  final List<PmxSubmesh> submeshes;
  final Aabb3 bounds;
  final List<Texture2D> textures;

  /// Detaches all model nodes from the scene graph.
  void detach() {
    for (final s in submeshes) {
      final node = s.node;
      final parent = node.parent;
      if (parent != null) parent.remove(node);
    }
  }
}

/// Converts parser output to flutter_scene resources.
///
/// Compacts each material into its own [PmxSubmesh] with updatable geometry
/// so CPU skinning and morph evaluation only upload vertices belonging to
/// each material.
class PmxSceneConverter {
  const PmxSceneConverter({this.resolveTexture, this.useTextureAlpha = false});

  /// Loads a texture by its PMX-relative path, or returns null when
  /// unavailable.
  final Future<ResolvedPmxTexture?> Function(String path)? resolveTexture;

  /// When true, applies alpha-cutout ([AlphaMode.mask]) to textured materials
  /// even when `material.diffuse.w == 1.0`. Off by default because many PMX
  /// models (e.g. game rips) pack non-opacity masks into the texture alpha
  /// channel and expect opaque depth-writing draws.
  final bool useTextureAlpha;

  /// Builds one compacted [PmxSubmesh] per material and optionally attaches
  /// the resulting nodes to [scene].
  Future<PmxSceneResult> toFlutterScene(
    PmxModel model, {
    Scene? scene,
  }) async {
    final submeshes = <PmxSubmesh>[];
    final bounds = _computeBounds(model.vertices);
    final ownedTextures = <int, ({Texture2D tex, bool hasAlpha})>{};
    final textures = <Texture2D>[];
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

      final uploadedTex = await _resolveTexture(model, material, ownedTextures);
      if (uploadedTex != null) textures.add(uploadedTex.tex);

      final d = material.diffuse;
      final diffuse = Vector4(d.x, d.y, d.z, d.w);
      final doubleSided = (material.flags & 0x01) != 0;
      final alphaMode = _chooseAlphaMode(
        diffuseAlpha: d.w,
        hasTextureAlpha: uploadedTex?.hasAlpha ?? false,
      );

      // MeshGeometry copies the attribute arrays into its own CPU buffers,
      // so `data.*` doubles safely as the bind-pose references.
      final geometry = MeshGeometry.fromArrays(
        positions: data.positions,
        normals: data.normals,
        texCoords: data.texCoords,
        indices: data.indices,
        storage: GeometryStorage.updatable,
      );

      final tex = uploadedTex?.tex;
      final pbr = PhysicallyBasedMaterial(baseColorTexture: tex);
      pbr.baseColorFactor = diffuse;
      // MMD models are toon-shaded diffuse surfaces, not metals.
      pbr.metallicFactor = 0.0;
      pbr.roughnessFactor = 1.0;
      pbr.doubleSided = doubleSided;
      pbr.alphaMode = alphaMode;
      pbr.alphaCutoff = 0.5;
      if (tex != null) {
        // Unlit areas keep a soft tinted glow so shadowed regions match
        // MMD's bright aesthetic instead of crushing to black.
        pbr.emissiveFactor = Vector4(
          diffuse.x * mmdAmbientStrength * diffuse.w,
          diffuse.y * mmdAmbientStrength * diffuse.w,
          diffuse.z * mmdAmbientStrength * diffuse.w,
          0.0,
        );
        pbr.emissiveTexture = tex;
      }

      final mesh = Mesh(geometry, pbr);
      final node = Node(name: material.name, mesh: mesh);

      // Hide materials whose bind-pose alpha is 0 (often morph-controlled
      // overlays such as blush, tears, or alternate outfit parts).
      final initiallyVisible = d.w > 0.001;

      submeshes.add(
        PmxSubmesh(
          materialIndex: matIdx,
          node: node,
          mesh: mesh,
          geometry: geometry,
          material: pbr,
          baseDiffuse: diffuse,
          baseAlphaMode: alphaMode,
          doubleSided: doubleSided,
          hasTexture: uploadedTex != null,
          hasTextureAlpha: uploadedTex?.hasAlpha ?? false,
          texture: tex,
          vertexIndices: data.vertexIndices,
          bindPositions: data.positions,
          bindNormals: data.normals,
          bindTexCoords: data.texCoords,
          initiallyVisible: initiallyVisible,
        ),
      );
    }

    if (scene != null) {
      for (final s in submeshes) {
        scene.add(s.node);
        if (!s.visible) s.setVisible(false);
      }
    }

    return PmxSceneResult(submeshes: submeshes, bounds: bounds, textures: textures);
  }

  AlphaMode _chooseAlphaMode({
    required double diffuseAlpha,
    required bool hasTextureAlpha,
  }) {
    if (diffuseAlpha < 0.999) {
      return AlphaMode.blend;
    }
    if (useTextureAlpha && hasTextureAlpha) {
      return AlphaMode.mask;
    }
    return AlphaMode.opaque;
  }

  Future<({Texture2D tex, bool hasAlpha})?> _resolveTexture(
    PmxModel model,
    PmxMaterial material,
    Map<int, ({Texture2D tex, bool hasAlpha})> cache,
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

    final tex = Texture2D.fromPixels(
      resolved.pixels,
      resolved.width,
      resolved.height,
    );
    final entry = (tex: tex, hasAlpha: resolved.hasAlpha);
    cache[texIndex] = entry;
    return entry;
  }

  /// Ambient/emissive floor applied to PMX materials so shadowed regions match
  /// MMD's bright toon aesthetic instead of crushing to pitch black under PBR.
  static const double mmdAmbientStrength = 0.58;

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