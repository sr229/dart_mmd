import 'dart:typed_data';

import 'package:dart_mmd_parser/dart_mmd_parser.dart';
import 'package:flutter_scene/flutter_scene.dart';
import 'package:vector_math/vector_math.dart';

/// Converts parser output to flutter_scene resources.
///
/// Phase A renders the mesh in bind pose with per-material diffuse
/// colours. CPU skinning (LBS over BDEF1/2/4, SDEF approximated as
/// LBS) lands in Phase B; VMD playback in Phase C.
class PmxSceneConverter {
  const PmxSceneConverter({this.resolveTexture});

  /// Loads a texture by its PMX-relative path, or returns null when
  /// unavailable. The app supplies this (file picker / assets).
  final Future<Texture2D?> Function(String path)? resolveTexture;

  /// Builds one [MeshGeometry] per material plus its material.
  ///
  /// Returns primitives (geometry + material) in material order and a
  /// single combined node for the model.
  Future<({Node node, List<MeshPrimitive> primitives})> toPrimitives(
    PmxModel model,
  ) async {
    final primitives = <MeshPrimitive>[];
    var faceCursor = 0;

    for (final material in model.materials) {
      final triCount = material.surfaceCount ~/ 3;
      if (triCount <= 0) continue;
      final tris = model.faces.sublist(faceCursor, faceCursor + triCount);
      faceCursor += triCount;

      final geometry = _buildGeometry(model.vertices, tris);
      final pbr = await _buildMaterial(model, material);
      primitives.add(MeshPrimitive(geometry, pbr));
    }

    final node = Node(name: model.name.isNotEmpty ? model.name : 'PMX model');
    node.mesh = Mesh.primitives(primitives: primitives);
    return (node: node, primitives: primitives);
  }

  MeshGeometry _buildGeometry(
    List<PmxVertex> vertices,
    List<(int, int, int)> tris,
  ) {
    final positions = Float32List(vertices.length * 3);
    final normals = Float32List(vertices.length * 3);
    final texCoords = Float32List(vertices.length * 2);

    for (var i = 0; i < vertices.length; i++) {
      final v = vertices[i];
      positions[i * 3] = v.position.x;
      positions[i * 3 + 1] = v.position.y;
      positions[i * 3 + 2] = v.position.z;
      normals[i * 3] = v.normal.x;
      normals[i * 3 + 1] = v.normal.y;
      normals[i * 3 + 2] = v.normal.z;
      // PMX UV origin is bottom-left; flutter_scene samples top-left.
      texCoords[i * 2] = v.uv.x;
      texCoords[i * 2 + 1] = 1.0 - v.uv.y;
    }

    final indices = <int>[];
    for (final (a, b, c) in tris) {
      // PMX faces are clockwise when viewed from outside; reverse to
      // counter-clockwise for the renderer's front-face convention.
      indices..add(a)..add(c)..add(b);
    }

    return MeshGeometry.fromArrays(
      positions: positions,
      normals: normals,
      texCoords: texCoords,
      indices: indices,
    );
  }

  Future<PhysicallyBasedMaterial> _buildMaterial(
    PmxModel model,
    PmxMaterial material,
  ) async {
    Texture2D? texture;
    final texIndex = material.textureIndex;
    if (resolveTexture != null &&
        texIndex >= 0 &&
        texIndex < model.textures.length) {
      texture = await resolveTexture!(model.textures[texIndex]);
    }

    final mat = PhysicallyBasedMaterial(baseColorTexture: texture);
    final d = material.diffuse;
    mat.baseColorFactor = Vector4(d.x, d.y, d.z, d.w);
    mat.metallicFactor = 0.0;
    mat.roughnessFactor = 0.85;
    // PMX flag bit 0: disable back-face culling.
    mat.doubleSided = (material.flags & 0x01) != 0;
    if (material.name.isNotEmpty) mat.name = material.name;
    return mat;
  }
}
