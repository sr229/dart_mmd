import 'package:dart_mmd_parser/dart_mmd_parser.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../mmd_compute_worker.dart';
import '../pmx_to_scene.dart';

/// The narrative role an actor plays in the scene document.
enum ActorRole {
  /// A performance model driven by VMD bone/morph motion.
  dancer('Dancer'),

  /// A PMX loaded for staging (backdrop, prop set). No physics, no motion.
  backdrop('Backdrop');

  const ActorRole(this.label);

  /// Human-readable label shown in the UI.
  final String label;
}

/// One loaded PMX in the scene: model data, GPU scene result, and its own
/// compute worker. Actors are immutable except through [ActorDocument]
/// mutators so the document stays the single source of truth.
class Actor {
  Actor({
    required this.id,
    required this.name,
    required this.generation,
    this.role = ActorRole.dancer,
  });

  /// Stable identity used for worker subscriptions and UI selection.
  final String id;

  /// Display name (PMX name or file label).
  String name;

  /// Monotonic model generation; guards stale worker frames per actor.
  final int generation;

  ActorRole role;

  bool visible = true;
  bool physicsEnabled = true;
  bool useTextureAlpha = false;

  /// Last texture-load status line reported by the converter, if any.
  String? textureStatus;

  PmxModel? model;
  PmxSceneResult? sceneResult;
  List<PmxSubmesh> submeshes = const [];
  vm.Aabb3? bounds;

  /// Compute worker owned by this actor; created on load, disposed on remove.
  MmdComputeWorker? worker;

  /// True once [MmdComputeWorker.init] completed for [worker].
  bool workerReady = false;

  int get vertexCount => model?.vertices.length ?? 0;
  int get boneCount => model?.bones.length ?? 0;
  int get materialCount => model?.materials.length ?? 0;
  int get morphCount => model?.morphs.length ?? 0;
  int get rigidBodyCount => model?.rigidBodies.length ?? 0;

  bool get hasPhysics => rigidBodyCount > 0;
}

/// The scene document: an ordered list of actors plus selection state.
///
/// All mutation flows through this class so panels and the viewport observe
/// one consistent structure. The document is UI-agnostic (no Flutter imports
/// beyond the scene/converter types) and unit-testable on its own.
class ActorDocument {
  ActorDocument({this.maxActors = 4});

  /// Hard cap on simultaneous actors (web compute workers are expensive).
  final int maxActors;

  final List<Actor> _actors = [];
  String? selectedId;
  int _nextActorNumber = 1;
  int _nextGeneration = 1;

  List<Actor> get actors => List<Actor>.unmodifiable(_actors);
  int get length => _actors.length;
  bool get isEmpty => _actors.isEmpty;
  bool get canAddActor => _actors.length < maxActors;

  Actor? actorById(String? id) {
    if (id == null) return null;
    for (final actor in _actors) {
      if (actor.id == id) return actor;
    }
    return null;
  }

  Actor? get selected => actorById(selectedId);

  /// The actor whose camera VMD frames drive the viewport camera: the first
  /// dancer, falling back to the first actor when no dancer is loaded.
  Actor? get primary {
    for (final actor in _actors) {
      if (actor.role == ActorRole.dancer) return actor;
    }
    return _actors.isEmpty ? null : _actors.first;
  }

  /// Adds a new actor and selects it. Returns null when at the actor cap.
  Actor? addActor({required String name, ActorRole role = ActorRole.dancer}) {
    if (!canAddActor) return null;
    final actor = Actor(
      id: 'actor_$_nextActorNumber',
      name: name,
      generation: _nextGeneration++,
      role: role,
    );
    _nextActorNumber++;
    _actors.add(actor);
    selectedId = actor.id;
    return actor;
  }

  /// Removes an actor by id; selection falls back to a remaining actor.
  void removeActor(String id) {
    _actors.removeWhere((actor) => actor.id == id);
    if (selectedId == id) {
      selectedId = _actors.isEmpty ? null : _actors.first.id;
    }
  }

  void select(String? id) {
    selectedId = id;
  }

  /// Switches role; backdrops never simulate physics.
  void setRole(String id, ActorRole role) {
    final actor = actorById(id);
    if (actor == null) return;
    actor.role = role;
    if (role == ActorRole.backdrop) actor.physicsEnabled = false;
  }

  void setVisible(String id, bool visible) {
    actorById(id)?.visible = visible;
  }

  void setPhysicsEnabled(String id, bool enabled) {
    final actor = actorById(id);
    if (actor == null || actor.role == ActorRole.backdrop) return;
    actor.physicsEnabled = enabled;
  }

  void setTextureAlpha(String id, bool enabled) {
    actorById(id)?.useTextureAlpha = enabled;
  }

  /// Combined bounds used to frame the viewport camera: dancers only when at
  /// least one dancer exists, otherwise every actor with bounds.
  vm.Aabb3? get framingBounds {
    final dancers = _actors.where(
      (a) => a.role == ActorRole.dancer && a.bounds != null,
    );
    final source = dancers.isNotEmpty
        ? dancers
        : _actors.where((a) => a.bounds != null);
    vm.Vector3? lo;
    vm.Vector3? hi;
    for (final actor in source) {
      final b = actor.bounds!;
      if (lo == null) {
        lo = vm.Vector3.copy(b.min);
        hi = vm.Vector3.copy(b.max);
      } else {
        final l = lo;
        final h = hi!;
        lo = vm.Vector3(
          l.x < b.min.x ? l.x : b.min.x,
          l.y < b.min.y ? l.y : b.min.y,
          l.z < b.min.z ? l.z : b.min.z,
        );
        hi = vm.Vector3(
          h.x > b.max.x ? h.x : b.max.x,
          h.y > b.max.y ? h.y : b.max.y,
          h.z > b.max.z ? h.z : b.max.z,
        );
      }
    }
    if (lo == null || hi == null) return null;
    return vm.Aabb3.minMax(lo, hi);
  }
}

/// Whether [actor]'s PMX model name matches the model name recorded in a
/// VMD header ([vmdModelName]), ignoring case and surrounding whitespace.
/// Both the Japanese and English PMX names are considered, since VMDs are
/// recorded against whichever name the model was registered under.
bool actorTargetsVmdModel(Actor actor, String vmdModelName) {
  final target = vmdModelName.trim().toLowerCase();
  if (target.isEmpty) return false;
  String norm(String s) => s.trim().toLowerCase();
  final model = actor.model;
  if (model == null) return norm(actor.name) == target;
  if (norm(model.name) == target) return true;
  return model.englishName.isNotEmpty && norm(model.englishName) == target;
}
