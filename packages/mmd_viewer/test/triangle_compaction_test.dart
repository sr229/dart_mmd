import 'package:flutter_test/flutter_test.dart';
import 'package:mmd_viewer/pmx_to_scene.dart';

void main() {
  group('compactTriangles', () {
    test('gathers vertices in first-appearance order', () {
      final (:sourceVertices, :indices) = PmxSceneConverter.compactTriangles([
        (7, 3, 5),
        (3, 1, 7),
      ]);

      expect(sourceVertices, [7, 3, 5, 1]);
      expect(indices, [0, 1, 2, 1, 3, 0]);
    });

    test('rebuilds the exact input triangles through the remapped indices', () {
      // The invariant that matters: positions[n] is filled from
      // vertices[sourceVertices[n]], so decoding a local triangle back through
      // sourceVertices must reproduce the PMX triangle. A wrong remap scrambles
      // the mesh silently instead of throwing.
      final tris = <(int, int, int)>[
        (12, 4, 90),
        (4, 55, 12),
        (90, 4, 12),
        (3, 3, 3),
        (55, 12, 4),
      ];
      final (:sourceVertices, :indices) = PmxSceneConverter.compactTriangles(
        tris,
      );

      expect(indices.length, tris.length * 3);
      for (var i = 0; i < indices.length; i++) {
        expect(indices[i], lessThan(sourceVertices.length));
      }
      for (var t = 0; t < tris.length; t++) {
        final (a, b, c) = tris[t];
        expect(
          (
            sourceVertices[indices[t * 3]],
            sourceVertices[indices[t * 3 + 1]],
            sourceVertices[indices[t * 3 + 2]],
          ),
          (a, b, c),
        );
      }
    });

    test('never emits a local index for an unreferenced vertex', () {
      final tris = [(5, 6, 7)];
      final (:sourceVertices, :indices) = PmxSceneConverter.compactTriangles(
        tris,
      );

      expect(sourceVertices.length, 3);
      expect(sourceVertices.toSet().length, 3);
      expect(indices.toSet(), {0, 1, 2});
    });

    test('splits a shared vertex across materials without losing it', () {
      // Two materials that both reference vertex 100: each slice must carry its
      // own copy, because each geometry only knows its local numbering.
      final faceA = PmxSceneConverter.compactTriangles([(100, 1, 2)]);
      final faceB = PmxSceneConverter.compactTriangles([(100, 3, 4)]);

      expect(faceA.sourceVertices.first, 100);
      expect(faceB.sourceVertices.first, 100);
      expect(faceA.indices.first, faceB.indices.first);
    });
  });
}
