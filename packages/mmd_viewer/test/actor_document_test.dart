import 'package:flutter_test/flutter_test.dart';
import 'package:mmd_viewer/src/actor_document.dart';
import 'package:vector_math/vector_math.dart' as vm;

vm.Aabb3 _box(double lo, double hi) =>
    vm.Aabb3.minMax(vm.Vector3(lo, 0, lo), vm.Vector3(hi, 10, hi));

void main() {
  group('ActorDocument', () {
    test('adds actors with stable ids and selects the newest', () {
      final doc = ActorDocument();
      final a = doc.addActor(name: 'Miku');
      final b = doc.addActor(name: 'Luka');

      expect(doc.length, 2);
      expect(a!.id, isNot(b!.id));
      expect(doc.selected?.name, 'Luka');
      expect(doc.actors.map((x) => x.name), ['Miku', 'Luka']);
    });

    test('respects the max actor cap', () {
      final doc = ActorDocument(maxActors: 2);
      expect(doc.addActor(name: 'A'), isNotNull);
      expect(doc.addActor(name: 'B'), isNotNull);
      expect(doc.canAddActor, isFalse);
      expect(doc.addActor(name: 'C'), isNull);
      expect(doc.length, 2);
    });

    test('removeActor reassigns selection to a remaining actor', () {
      final doc = ActorDocument();
      final a = doc.addActor(name: 'A')!;
      final b = doc.addActor(name: 'B')!;
      doc.removeActor(b.id);
      expect(doc.length, 1);
      expect(doc.selected?.id, a.id);
    });

    test('removeActor clears selection when last actor is removed', () {
      final doc = ActorDocument();
      final a = doc.addActor(name: 'A')!;
      doc.removeActor(a.id);
      expect(doc.isEmpty, isTrue);
      expect(doc.selected, isNull);
      expect(doc.canAddActor, isTrue);
    });

    test('primary prefers the first dancer over backdrops', () {
      final doc = ActorDocument();
      doc.addActor(name: 'Stage', role: ActorRole.backdrop);
      final dancer = doc.addActor(name: 'Miku');
      doc.addActor(name: 'Prop', role: ActorRole.backdrop);

      expect(doc.primary?.id, dancer!.id);
    });

    test('primary falls back to first actor when no dancer exists', () {
      final doc = ActorDocument();
      final stage = doc.addActor(name: 'Stage', role: ActorRole.backdrop);
      expect(doc.primary?.id, stage!.id);
    });

    test('backdrop role disables physics and rejects re-enabling', () {
      final doc = ActorDocument();
      final a = doc.addActor(name: 'A')!;
      expect(a.physicsEnabled, isTrue);

      doc.setRole(a.id, ActorRole.backdrop);
      expect(a.physicsEnabled, isFalse);

      doc.setPhysicsEnabled(a.id, true);
      expect(a.physicsEnabled, isFalse);

      doc.setRole(a.id, ActorRole.dancer);
      doc.setPhysicsEnabled(a.id, true);
      expect(a.physicsEnabled, isTrue);
    });

    test('framingBounds merges dancer bounds and ignores backdrops', () {
      final doc = ActorDocument();
      final stage = doc.addActor(name: 'Stage', role: ActorRole.backdrop);
      final a = doc.addActor(name: 'A');
      final b = doc.addActor(name: 'B');
      stage!.bounds = _box(-50, 50);
      a!.bounds = _box(0, 2);
      b!.bounds = _box(-1, 1);

      final merged = doc.framingBounds!;
      expect(merged.min.x, -1);
      expect(merged.max.x, 2);
    });

    test('framingBounds includes backdrops when no dancer has bounds', () {
      final doc = ActorDocument();
      final stage = doc.addActor(name: 'Stage', role: ActorRole.backdrop);
      stage!.bounds = _box(-9, 9);

      final merged = doc.framingBounds!;
      expect(merged.min.x, -9);
      expect(merged.max.x, 9);
    });

    test('framingBounds is null when no actor has bounds', () {
      final doc = ActorDocument();
      doc.addActor(name: 'A');
      expect(doc.framingBounds, isNull);
    });
  });
}