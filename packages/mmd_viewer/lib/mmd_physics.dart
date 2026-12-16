import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dart_mmd_parser/dart_mmd_parser.dart';
import 'package:vector_math/vector_math.dart';

/// Lightweight Position-Based Dynamics (Verlet spring-chain + rigid-body
/// collision + joint cone limits) solver for PMX hair, twin-tails, skirts,
/// and ribbons.
///
/// Runs in pure Dart on both Web and Desktop without native Bullet bindings.
/// Optimized for high-performance use: per-bone constants are pre-computed in
/// [_build] and the cone test compares a pre-computed cosine instead of calling
/// math.acos() in the hot loop.
class MmdPhysicsWorld {
  MmdPhysicsWorld(PmxModel model) {
    _build(model);
  }

  /// Whether the physics world has dynamic bones
  bool get hasPhysics => _dynamicBones.isNotEmpty;

  final List<_KinematicCollider> _colliders = [];
  final List<_DynamicBone> _dynamicBones = [];

  /// Build the physics world from a PMX model - compute per-bone constants.
  void _build(PmxModel model) {
    final bones = model.bones;
    if (bones.isEmpty || model.rigidBodies.isEmpty) return;

    // Map bone -> first child bone to determine natural bone tail length.
    final firstChild = List<int>.filled(bones.length, -1);
    for (var i = 0; i < bones.length; i++) {
      final p = bones[i].parentBoneIndex;
      if (p >= 0 && p < bones.length && p != i && firstChild[p] == -1) {
        firstChild[p] = i;
      }
    }

    // Gather joint stiffness and angular limits per rigid body B.
    final bodyStiffness = <int, double>{};
    final bodyMaxAngle = <int, double>{};
    for (final j in model.joints) {
      final bi = j.rigidBodyIndexB;
      if (bi < 0) continue;

      final rotSpring =
          (j.rotationSpring.x.abs() +
              j.rotationSpring.y.abs() +
              j.rotationSpring.z.abs()) /
          3.0;
      final prevSpring = bodyStiffness[bi] ?? 0.0;
      if (rotSpring > prevSpring) bodyStiffness[bi] = rotSpring;

      final maxRot = math.max(
        math.max(j.rotationLowerLimit.x.abs(), j.rotationUpperLimit.x.abs()),
        math.max(j.rotationLowerLimit.z.abs(), j.rotationUpperLimit.z.abs()),
      );
      if (maxRot > 1e-3) {
        final prevAngle = bodyMaxAngle[bi];
        if (prevAngle == null || maxRot < prevAngle) {
          bodyMaxAngle[bi] = maxRot;
        }
      }
    }

    final seenDynamicBones = <int>{};
    for (var rbIdx = 0; rbIdx < model.rigidBodies.length; rbIdx++) {
      final rb = model.rigidBodies[rbIdx];
      final bi = rb.boneIndex;
      if (bi < 0 || bi >= bones.length) continue;
      final bone = bones[bi];

      if (rb.physicsMode == 0) {
        // Kinematic collider attached to a bone.
        final offset = Vector3(
          rb.position.x - bone.position.x,
          rb.position.y - bone.position.y,
          rb.position.z - bone.position.z,
        );
        final rot = Matrix4.identity()
          ..rotateY(rb.rotation.y)
          ..rotateX(rb.rotation.x)
          ..rotateZ(rb.rotation.z);
        final axisY = rot.transform3(Vector3(0.0, 1.0, 0.0)).normalized();

        double radius;
        double halfHeight = 0.0;
        if (rb.shape == 0) {
          // Sphere: size.x = radius.
          radius = rb.size.x.abs() * 0.85;
        } else if (rb.shape == 2) {
          // Capsule: size.x = radius, size.y = cylinder height.
          radius = rb.size.x.abs() * 0.85;
          halfHeight = rb.size.y.abs() * 0.5;
        } else {
          // Box: conservative inner radius so skirts don't pop outward.
          radius = math.min(rb.size.x.abs(), rb.size.z.abs()) * 0.65;
          halfHeight = math.max(0.0, rb.size.y.abs() - radius);
        }
        if (radius > 1e-4) {
          _colliders.add(
            _KinematicCollider(
              rigidBody: rb,
              boneIndex: bi,
              localOffset: offset,
              localAxisY: axisY,
              halfHeight: halfHeight,
              radius: radius,
            ),
          );
        }
      } else if (seenDynamicBones.add(bi)) {
        // Dynamic bone (mode 1: physics, mode 2: physics + bone position).
        final parentIdx = bone.parentBoneIndex;
        final bindOffset = (parentIdx >= 0 && parentIdx < bones.length)
            ? Vector3(
                bone.position.x - bones[parentIdx].position.x,
                bone.position.y - bones[parentIdx].position.y,
                bone.position.z - bones[parentIdx].position.z,
              )
            : Vector3(bone.position.x, bone.position.y, bone.position.z);

        Vector3 localRestTail;
        final childIdx = firstChild[bi];
        if (childIdx >= 0) {
          final cb = bones[childIdx];
          localRestTail = Vector3(
            cb.position.x - bone.position.x,
            cb.position.y - bone.position.y,
            cb.position.z - bone.position.z,
          );
        } else if (bone.tailOffset != null) {
          localRestTail = Vector3(
            bone.tailOffset!.x,
            bone.tailOffset!.y,
            bone.tailOffset!.z,
          );
        } else {
          localRestTail = Vector3(
            (rb.position.x - bone.position.x) * 2.0,
            (rb.position.y - bone.position.y) * 2.0,
            (rb.position.z - bone.position.z) * 2.0,
          );
        }

        if (localRestTail.length2 < 1e-4) {
          localRestTail = Vector3(0.0, -0.5, 0.0);
        }
        final restLen = localRestTail.length;

        final rawSpring = bodyStiffness[rbIdx] ?? 15.0;
        final stiffness = (0.22 + (rawSpring / 100.0) * 0.30).clamp(0.22, 0.55);
        final moveAtten = math
            .max(rb.moveAttenuation, rb.rotationAttenuation)
            .clamp(0.45, 0.99);

        // For box-shaped skirt panels (shape == 1), use thinnest dimension as
        // collision thickness instead of panel width size.x.
        final rawRadius = rb.shape == 1
            ? math.min(
                rb.size.x.abs(),
                math.min(rb.size.y.abs(), rb.size.z.abs()),
              )
            : rb.size.x.abs();
        final radius = rawRadius.clamp(0.03, 0.24);

        // Cap deflection angle from the rest pose using joint limits (~10°–32°).
        final maxCone = (bodyMaxAngle[rbIdx] ?? 0.45).clamp(0.12, 0.58);

        _dynamicBones.add(
          _DynamicBone(
            boneIndex: bi,
            parentBoneIndex: parentIdx,
            rigidBody: rb,
            bindOffsetFromParent: bindOffset,
            localRestTail: localRestTail,
            restLength: restLen,
            stiffness: stiffness,
            moveAttenuation: moveAtten,
            radius: radius,
            maxConeRadians: maxCone,
            // Pre-computed once so the hot loop can compare a dot product
            // instead of calling math.acos per bone per substep.
            cosMaxCone: math.cos(maxCone),
          ),
        );
      }
    }

    // Sort dynamic bones so parents always simulate before children.
    _dynamicBones.sort((a, b) => a.boneIndex.compareTo(b.boneIndex));
  }

  /// Resets all dynamic bone particles to match the current [boneWorlds].
  void reset(List<Matrix4> boneWorlds) {
    for (final db in _dynamicBones) {
      if (db.boneIndex >= boneWorlds.length) continue;
      final tail = boneWorlds[db.boneIndex].transform3(
        db.localRestTail.clone(),
      );
      db.tailPos.setFrom(tail);
      db.prevTailPos.setFrom(tail);
      db.initialized = true;
    }
  }

  // Scratch vectors reused across bones and substeps. vector_math's
  // Matrix4.transform3 / Vector3 operators always allocate, and this loop runs
  // per dynamic bone per substep, so the point transforms are done against the
  // raw column-major storage into these instead.
  final Vector3 _headPos = Vector3.zero();
  final Vector3 _restTail = Vector3.zero();
  final Vector3 _restDir = Vector3.zero();
  final Vector3 _curVec = Vector3.zero();

  /// Advances the physics simulation by [deltaSeconds] and writes dynamic
  /// bone transforms back into [boneWorlds].
  void step(double deltaSeconds, List<Matrix4> boneWorlds) {
    if (_dynamicBones.isEmpty || boneWorlds.isEmpty) return;

    final clampedDt = deltaSeconds.clamp(1 / 240.0, 1 / 30.0);
    const substeps = 2;
    final dt = clampedDt / substeps;
    // MMD scale is ~10 units/meter, so Earth gravity pulls hair/skirts down
    // firmly rather than letting them float sideways on quick turns.
    final gravityY = -55.0 * dt * dt;

    // 1. Update kinematic colliders from current animated bone transforms.
    for (final c in _colliders) {
      if (c.boneIndex >= boneWorlds.length) continue;
      final s = boneWorlds[c.boneIndex].storage;
      _transformPoint(s, c.localOffset, c.worldCenter);
      _transformDirection(s, c.localAxisY, c.worldAxisY);
    }

    // 2. Integrate dynamic bone chains in parent-before-child order.
    for (var s = 0; s < substeps; s++) {
      for (final db in _dynamicBones) {
        if (db.boneIndex >= boneWorlds.length) continue;

        final hasParent =
            db.parentBoneIndex >= 0 && db.parentBoneIndex < boneWorlds.length;
        final parentWorld = hasParent
            ? boneWorlds[db.parentBoneIndex]
            : Matrix4.identity();
        final pm = parentWorld.storage;

        _transformPoint(pm, db.bindOffsetFromParent, _headPos);
        _scratchA.setValues(
          db.bindOffsetFromParent.x + db.localRestTail.x,
          db.bindOffsetFromParent.y + db.localRestTail.y,
          db.bindOffsetFromParent.z + db.localRestTail.z,
        );
        _transformPoint(pm, _scratchA, _restTail);

        if (!db.initialized) {
          db.tailPos.setFrom(_restTail);
          db.prevTailPos.setFrom(_restTail);
          db.initialized = true;
        }

        // Frame-rate independent damping & velocity clamp to prevent blowups.
        final dragBase = 1.0 - db.moveAttenuation * 0.85;
        final drag = math.pow(dragBase, dt * 24.0).toDouble().clamp(0.32, 0.78);
        var vx = (db.tailPos.x - db.prevTailPos.x) * drag;
        var vy = (db.tailPos.y - db.prevTailPos.y) * drag;
        var vz = (db.tailPos.z - db.prevTailPos.z) * drag;

        final maxDisp = db.restLength * 0.14;
        final vLenSq = vx * vx + vy * vy + vz * vz;
        if (vLenSq > maxDisp * maxDisp) {
          final inv = maxDisp / math.sqrt(vLenSq);
          vx *= inv;
          vy *= inv;
          vz *= inv;
        }

        db.prevTailPos.setFrom(db.tailPos);
        db.tailPos.x += vx + (_restTail.x - db.tailPos.x) * db.stiffness;
        db.tailPos.y +=
            vy + gravityY + (_restTail.y - db.tailPos.y) * db.stiffness;
        db.tailPos.z += vz + (_restTail.z - db.tailPos.z) * db.stiffness;

        // Distance constraint from anchor headPos.
        _constrainDistance(_headPos, db.tailPos, db.restLength);

        // Clamp cone angle BEFORE collider push-out so skirts/hair don't fly
        // up in open air, while kinematic leg/body colliders still win and
        // push the skirt cleanly outside kicking legs.
        // On [0,π] angle > maxCone <=> dot(restDir, curDir) < cosMaxCone, which
        // is monotonic and equivalent, so no acos is needed here.
        final parentRot = Quaternion.fromRotation(parentWorld.getRotation());
        _restDir
          ..setFrom(parentRot.rotated(db.localRestTail))
          ..normalize();
        _curVec.setValues(
          db.tailPos.x - _headPos.x,
          db.tailPos.y - _headPos.y,
          db.tailPos.z - _headPos.z,
        );
        if (_curVec.length2 > 1e-10) {
          final curLen = math.sqrt(_curVec.length2);
          final cx = _curVec.x / curLen;
          final cy = _curVec.y / curLen;
          final cz = _curVec.z / curLen;
          final dot = (_restDir.x * cx + _restDir.y * cy + _restDir.z * cz)
              .clamp(-1.0, 1.0);
          if (dot < db.cosMaxCone) {
            final ax = _restDir.y * cz - _restDir.z * cy;
            final ay = _restDir.z * cx - _restDir.x * cz;
            final az = _restDir.x * cy - _restDir.y * cx;
            final axisLenSq = ax * ax + ay * ay + az * az;
            if (axisLenSq > 1e-10) {
              final invAxis = 1.0 / math.sqrt(axisLenSq);
              _scratchB.setValues(ax * invAxis, ay * invAxis, az * invAxis);
              final clampedDir = Quaternion.axisAngle(
                _scratchB,
                db.maxConeRadians,
              ).rotated(_restDir.clone());
              db.tailPos.setFrom(_headPos);
              db.tailPos.addScaled(clampedDir, db.restLength);
            } else {
              db.tailPos.setFrom(_headPos);
              db.tailPos.addScaled(_restDir, db.restLength);
            }
          }
        }

        // Resolve collisions against kinematic body colliders + ground plane.
        final mask = db.rigidBody.nonCollisionMask;
        for (final col in _colliders) {
          // PMX collision group bit: 1 = collide, 0 = ignore.
          if ((mask & (1 << col.rigidBody.group)) == 0) continue;
          _resolveCollider(db.tailPos, db.radius, col);
        }
        if (db.tailPos.y < db.radius) {
          db.tailPos.y = db.radius;
        }
        _constrainDistance(_headPos, db.tailPos, db.restLength);

        _scratchA.setValues(
          db.tailPos.x - _headPos.x,
          db.tailPos.y - _headPos.y,
          db.tailPos.z - _headPos.z,
        );
        if (_scratchA.length2 > 1e-10) {
          final finalDir = _scratchA.normalized();
          final delta = _fromToQuaternion(_restDir, finalDir);
          final worldRot = (delta * parentRot)..normalize();
          boneWorlds[db.boneIndex].setFrom(
            Matrix4.compose(_headPos, worldRot, Vector3(1.0, 1.0, 1.0)),
          );
        } else {
          boneWorlds[db.boneIndex].setFrom(
            Matrix4.compose(_headPos, parentRot, Vector3(1.0, 1.0, 1.0)),
          );
        }
      }
    }
  }

  /// Applies a column-major [Matrix4] point transform into [out], without the
  /// allocation that [Matrix4.transform3] performs.
  static void _transformPoint(Float32List s, Vector3 p, Vector3 out) {
    final x = p.x, y = p.y, z = p.z;
    out.setValues(
      s[0] * x + s[4] * y + s[8] * z + s[12],
      s[1] * x + s[5] * y + s[9] * z + s[13],
      s[2] * x + s[6] * y + s[10] * z + s[14],
    );
  }

  /// Same as [_transformPoint] for a direction: rotation only, no translation,
  /// re-normalized because the source matrix may carry scale on its axes.
  static void _transformDirection(Float32List s, Vector3 d, Vector3 out) {
    final x = d.x, y = d.y, z = d.z;
    out.setValues(
      s[0] * x + s[4] * y + s[8] * z,
      s[1] * x + s[5] * y + s[9] * z,
      s[2] * x + s[6] * y + s[10] * z,
    );
    final len = math.sqrt(out.x * out.x + out.y * out.y + out.z * out.z);
    if (len > 1e-8) {
      final inv = 1.0 / len;
      out.x *= inv;
      out.y *= inv;
      out.z *= inv;
    }
  }

  final Vector3 _scratchA = Vector3.zero();
  final Vector3 _scratchB = Vector3.zero();

  static void _constrainDistance(Vector3 anchor, Vector3 point, double length) {
    final dx = point.x - anchor.x;
    final dy = point.y - anchor.y;
    final dz = point.z - anchor.z;
    final distSq = dx * dx + dy * dy + dz * dz;
    if (distSq < 1e-12) {
      point.setValues(anchor.x, anchor.y - length, anchor.z);
      return;
    }
    final scale = length / math.sqrt(distSq);
    point.setValues(
      anchor.x + dx * scale,
      anchor.y + dy * scale,
      anchor.z + dz * scale,
    );
  }

  /// Resolves collision between a dynamic bone tail and a kinematic collider.
  static void _resolveCollider(
    Vector3 point,
    double pointRadius,
    _KinematicCollider col,
  ) {
    final minDist = pointRadius + col.radius;
    Vector3 closest;
    if (col.halfHeight > 1e-4) {
      // Capsule segment projection along worldAxisY.
      final relX = point.x - col.worldCenter.x;
      final relY = point.y - col.worldCenter.y;
      final relZ = point.z - col.worldCenter.z;
      final proj =
          (relX * col.worldAxisY.x +
                  relY * col.worldAxisY.y +
                  relZ * col.worldAxisY.z)
              .clamp(-col.halfHeight, col.halfHeight);
      closest = Vector3(
        col.worldCenter.x + col.worldAxisY.x * proj,
        col.worldCenter.y + col.worldAxisY.y * proj,
        col.worldCenter.z + col.worldAxisY.z * proj,
      );
    } else {
      closest = col.worldCenter;
    }
    final dx = point.x - closest.x;
    final dy = point.y - closest.y;
    final dz = point.z - closest.z;
    final distSq = dx * dx + dy * dy + dz * dz;
    if (distSq < minDist * minDist && distSq > 1e-10) {
      final dist = math.sqrt(distSq);
      final push = (minDist - dist) / dist;
      point.x += dx * push;
      point.y += dy * push;
      point.z += dz * push;
    }
  }

  static Quaternion _fromToQuaternion(Vector3 from, Vector3 to) {
    final dot = from.dot(to).clamp(-1.0, 1.0);
    if (dot > 0.99999) return Quaternion.identity();
    if (dot < -0.99999) {
      final ortho = from.x.abs() < 0.9
          ? Vector3(1.0, 0.0, 0.0)
          : Vector3(0.0, 1.0, 0.0);
      final axis = from.cross(ortho)..normalize();
      return Quaternion.axisAngle(axis, math.pi);
    }
    final axis = from.cross(to);
    final q = Quaternion(axis.x, axis.y, axis.z, 1.0 + dot);
    return q..normalize();
  }
}

/// Kinematic collider attached to a bone.
class _KinematicCollider {
  _KinematicCollider({
    required this.rigidBody,
    required this.boneIndex,
    required this.localOffset,
    required this.localAxisY,
    required this.halfHeight,
    required this.radius,
  });

  final PmxRigidBody rigidBody;
  final int boneIndex;
  final Vector3 localOffset;
  final Vector3 localAxisY;
  final double halfHeight;
  final double radius;

  final Vector3 worldCenter = Vector3.zero();
  final Vector3 worldAxisY = Vector3(0.0, 1.0, 0.0);
}

/// One simulated chain: constants fixed at load, particle state per frame.
class _DynamicBone {
  _DynamicBone({
    required this.boneIndex,
    required this.parentBoneIndex,
    required this.rigidBody,
    required this.bindOffsetFromParent,
    required this.localRestTail,
    required this.restLength,
    required this.stiffness,
    required this.moveAttenuation,
    required this.radius,
    required this.maxConeRadians,
    required this.cosMaxCone,
  }) : assert(boneIndex >= 0),
       assert(radius > 0),
       assert(stiffness > 0.0 && stiffness <= 1.0),
       assert(moveAttenuation >= 0.0 && moveAttenuation <= 1.0);

  final int boneIndex;
  final int parentBoneIndex;
  final PmxRigidBody rigidBody;
  final Vector3 bindOffsetFromParent;
  final Vector3 localRestTail;
  final double restLength;
  final double stiffness;
  final double moveAttenuation;
  final double radius;
  final double maxConeRadians;

  /// cos([maxConeRadians]), pre-computed in [_DynamicBone] construction.
  /// Comparing the rest/current dot against this is equivalent to an angle
  /// test but avoids math.acos in the per-bone, per-substep loop.
  final double cosMaxCone;

  final Vector3 tailPos = Vector3.zero();
  final Vector3 prevTailPos = Vector3.zero();
  bool initialized = false;
}
