import 'package:flutter_test/flutter_test.dart';
import 'package:tobii_hub_example/canonical_face.dart';
import 'package:tobii_hub_example/canonical_face_mesh.dart';

void main() {
  group('canonicalFaceTriangles', () {
    test('holds the 898 triangles of the canonical face model', () {
      expect(canonicalFaceTriangles, hasLength(898));
    });

    test('indexes only vertices that canonicalFace has', () {
      expect(canonicalFace, hasLength(468));

      final outOfRange = canonicalFaceTriangles.where(
        (t) =>
            [t.$1, t.$2, t.$3].any((i) => i < 0 || i >= canonicalFace.length),
      );

      expect(outOfRange, isEmpty);
    });

    test('has three distinct corners per triangle', () {
      final degenerate = canonicalFaceTriangles.where(
        (t) => {t.$1, t.$2, t.$3}.length != 3,
      );

      expect(degenerate, isEmpty);
    });

    test('covers every one of the 468 vertices', () {
      final referenced = canonicalFaceTriangles
          .expand((t) => [t.$1, t.$2, t.$3])
          .toSet();

      expect(referenced, hasLength(468));
    });
  });

  group('canonicalFaceEdges', () {
    test('derives the 1365 unique edges of the surface', () {
      expect(canonicalFaceEdges, hasLength(1365));
    });

    test('states each edge once, low index first', () {
      final misordered = canonicalFaceEdges.where((e) => e.$1 >= e.$2);

      expect(misordered, isEmpty);
      expect(canonicalFaceEdges.toSet(), hasLength(canonicalFaceEdges.length));
    });

    test('contains all three edges of every triangle', () {
      final edges = canonicalFaceEdges.toSet();

      (int, int) ordered(int a, int b) => a < b ? (a, b) : (b, a);

      final missing = canonicalFaceTriangles.where(
        (t) =>
            !edges.contains(ordered(t.$1, t.$2)) ||
            !edges.contains(ordered(t.$2, t.$3)) ||
            !edges.contains(ordered(t.$3, t.$1)),
      );

      expect(missing, isEmpty);
    });

    test('closes as one open surface: V - E + F is 1', () {
      final euler =
          canonicalFace.length -
          canonicalFaceEdges.length +
          canonicalFaceTriangles.length;

      expect(euler, 1);
    });

    test('is derived once and reused', () {
      expect(canonicalFaceEdges, same(canonicalFaceEdges));
    });
  });
}
