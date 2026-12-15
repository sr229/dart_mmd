import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dart_mmd_parser/dart_mmd_parser.dart';
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart';

/// Result of converting a [PmxModel] into `flutter_scene` resources.
class PmxSceneResult {
  const PmxSceneResult({
    required this.node,
    required this.primitives,
    required this.geometries,
    required this.bounds,
  });

  final Node node;
  final List<MeshPrimitive> primitives;
  final List<MeshGeometry> geometries;
  final Aabb3 bounds;
}

/// Converts parser output to `flutter_scene` resources.
///
/// Builds updatable [MeshGeometry] buffers so CPU skinning can update vertex
/// positions and normals each frame during VMD playback.
class PmxSceneConverter {
  const PmxSceneConverter({this.resolveTexture});

  /// Loads a texture by its PMX-relative path, or returns null when
  /// unavailable.
  final Future<Texture2D?> Function(String path)? resolveTexture;

  /// Builds one [MeshGeometry] per material plus its material, and computes
  /// the bind-pose bounding box.
  Future<PmxSceneResult> toPrimitives(PmxModel model) async {
    final primitives = <MeshPrimitive>[];
    final geometries = <MeshGeometry>[];
    final bounds = _computeBounds(model.vertices);
    var faceCursor = 0;

    for (final material in model.materials) {
      final triCount = material.surfaceCount ~/ 3;
      if (triCount <= 0) continue;
      final end = math.min(faceCursor + triCount, model.faces.length);
      if (faceCursor >= end) break;
      final tris = model.faces.sublist(faceCursor, end);
      faceCursor = end;

      final geometry = _buildGeometry(model.vertices, tris, bounds);
      final pbr = await _buildMaterial(model, material);
      geometries.add(geometry);
      primitives.add(MeshPrimitive(geometry, pbr));
    }

    final node = Node(name: model.name.isNotEmpty ? model.name : 'PMX model');
    if (primitives.isNotEmpty) {
      node.mesh = Mesh.primitives(primitives: primitives);
    }
    return PmxSceneResult(
      node: node,
      primitives: primitives,
      geometries: geometries,
      bounds: bounds,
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

  MeshGeometry _buildGeometry(
    List<PmxVertex> vertices,
    List<(int, int, int)> tris,
    Aabb3 bounds,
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
      indices
        ..add(a)
        ..add(c)
        ..add(b);
    }

    return MeshGeometry.fromArrays(
      positions: positions,
      normals: normals,
      texCoords: texCoords,
      indices: indices,
      bounds: bounds,
      storage: GeometryStorage.updatable,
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
