import '../reader.dart';
import '../writer.dart';
import 'header.dart';

/// Bullet soft-body configuration coefficients (12 floats).
class PmxSoftBodyConfig {
  const PmxSoftBodyConfig({
    required this.velocityCorrection,
    required this.damping,
    required this.drag,
    required this.lift,
    required this.pressure,
    required this.volumeConservation,
    required this.dynamicFriction,
    required this.poseMatching,
    required this.rigidContactHardness,
    required this.kineticContactHardness,
    required this.softContactHardness,
    required this.anchorHardness,
  });

  /// Velocities correction factor (Baumgarte).
  final double velocityCorrection;
  final double damping;
  final double drag;
  final double lift;
  final double pressure;
  final double volumeConservation;
  final double dynamicFriction;
  final double poseMatching;
  final double rigidContactHardness;
  final double kineticContactHardness;
  final double softContactHardness;
  final double anchorHardness;

  static PmxSoftBodyConfig read(PmxReader reader) => PmxSoftBodyConfig(
    velocityCorrection: reader.readFloat32(),
    damping: reader.readFloat32(),
    drag: reader.readFloat32(),
    lift: reader.readFloat32(),
    pressure: reader.readFloat32(),
    volumeConservation: reader.readFloat32(),
    dynamicFriction: reader.readFloat32(),
    poseMatching: reader.readFloat32(),
    rigidContactHardness: reader.readFloat32(),
    kineticContactHardness: reader.readFloat32(),
    softContactHardness: reader.readFloat32(),
    anchorHardness: reader.readFloat32(),
  );

  void write(PmxWriter writer) {
    writer.writeFloat32(velocityCorrection);
    writer.writeFloat32(damping);
    writer.writeFloat32(drag);
    writer.writeFloat32(lift);
    writer.writeFloat32(pressure);
    writer.writeFloat32(volumeConservation);
    writer.writeFloat32(dynamicFriction);
    writer.writeFloat32(poseMatching);
    writer.writeFloat32(rigidContactHardness);
    writer.writeFloat32(kineticContactHardness);
    writer.writeFloat32(softContactHardness);
    writer.writeFloat32(anchorHardness);
  }

  @override
  bool operator ==(Object other) =>
      other is PmxSoftBodyConfig &&
      other.velocityCorrection == velocityCorrection &&
      other.damping == damping &&
      other.drag == drag &&
      other.lift == lift &&
      other.pressure == pressure &&
      other.volumeConservation == volumeConservation &&
      other.dynamicFriction == dynamicFriction &&
      other.poseMatching == poseMatching &&
      other.rigidContactHardness == rigidContactHardness &&
      other.kineticContactHardness == kineticContactHardness &&
      other.softContactHardness == softContactHardness &&
      other.anchorHardness == anchorHardness;

  @override
  int get hashCode => Object.hashAll([
    PmxSoftBodyConfig,
    velocityCorrection,
    damping,
    drag,
    lift,
    pressure,
    volumeConservation,
    dynamicFriction,
    poseMatching,
    rigidContactHardness,
    kineticContactHardness,
    softContactHardness,
    anchorHardness,
  ]);

  @override
  String toString() => 'PmxSoftBodyConfig(damping: $damping)';
}

/// Cluster hardness/impulse-split coefficients (6 floats).
class PmxSoftBodyCluster {
  const PmxSoftBodyCluster({
    required this.softRigidHardness,
    required this.softKineticHardness,
    required this.softSoftHardness,
    required this.softRigidImpulseSplit,
    required this.softKineticImpulseSplit,
    required this.softSoftImpulseSplit,
  });

  final double softRigidHardness;
  final double softKineticHardness;
  final double softSoftHardness;
  final double softRigidImpulseSplit;
  final double softKineticImpulseSplit;
  final double softSoftImpulseSplit;

  static PmxSoftBodyCluster read(PmxReader reader) => PmxSoftBodyCluster(
    softRigidHardness: reader.readFloat32(),
    softKineticHardness: reader.readFloat32(),
    softSoftHardness: reader.readFloat32(),
    softRigidImpulseSplit: reader.readFloat32(),
    softKineticImpulseSplit: reader.readFloat32(),
    softSoftImpulseSplit: reader.readFloat32(),
  );

  void write(PmxWriter writer) {
    writer.writeFloat32(softRigidHardness);
    writer.writeFloat32(softKineticHardness);
    writer.writeFloat32(softSoftHardness);
    writer.writeFloat32(softRigidImpulseSplit);
    writer.writeFloat32(softKineticImpulseSplit);
    writer.writeFloat32(softSoftImpulseSplit);
  }

  @override
  bool operator ==(Object other) =>
      other is PmxSoftBodyCluster &&
      other.softRigidHardness == softRigidHardness &&
      other.softKineticHardness == softKineticHardness &&
      other.softSoftHardness == softSoftHardness &&
      other.softRigidImpulseSplit == softRigidImpulseSplit &&
      other.softKineticImpulseSplit == softKineticImpulseSplit &&
      other.softSoftImpulseSplit == softSoftImpulseSplit;

  @override
  int get hashCode => Object.hashAll([
    PmxSoftBodyCluster,
    softRigidHardness,
    softKineticHardness,
    softSoftHardness,
    softRigidImpulseSplit,
    softKineticImpulseSplit,
    softSoftImpulseSplit,
  ]);

  @override
  String toString() =>
      'PmxSoftBodyCluster(softRigidHardness: $softRigidHardness)';
}

/// Solver iteration counts (4 ints).
class PmxSoftBodyIteration {
  const PmxSoftBodyIteration({
    required this.velocity,
    required this.position,
    required this.drift,
    required this.cluster,
  });

  final int velocity;
  final int position;
  final int drift;
  final int cluster;

  static PmxSoftBodyIteration read(PmxReader reader) => PmxSoftBodyIteration(
    velocity: reader.readInt32(),
    position: reader.readInt32(),
    drift: reader.readInt32(),
    cluster: reader.readInt32(),
  );

  void write(PmxWriter writer) {
    writer.writeInt32(velocity);
    writer.writeInt32(position);
    writer.writeInt32(drift);
    writer.writeInt32(cluster);
  }

  @override
  bool operator ==(Object other) =>
      other is PmxSoftBodyIteration &&
      other.velocity == velocity &&
      other.position == position &&
      other.drift == drift &&
      other.cluster == cluster;

  @override
  int get hashCode =>
      Object.hash(PmxSoftBodyIteration, velocity, position, drift, cluster);

  @override
  String toString() =>
      'PmxSoftBodyIteration(velocity: $velocity, position: $position, '
      'drift: $drift, cluster: $cluster)';
}

/// Material stiffness coefficients (3 floats: LST/AST/VST).
class PmxSoftBodyMaterial {
  const PmxSoftBodyMaterial({
    required this.linearStiffness,
    required this.angularStiffness,
    required this.volumeStiffness,
  });

  final double linearStiffness;
  final double angularStiffness;
  final double volumeStiffness;

  static PmxSoftBodyMaterial read(PmxReader reader) => PmxSoftBodyMaterial(
    linearStiffness: reader.readFloat32(),
    angularStiffness: reader.readFloat32(),
    volumeStiffness: reader.readFloat32(),
  );

  void write(PmxWriter writer) {
    writer.writeFloat32(linearStiffness);
    writer.writeFloat32(angularStiffness);
    writer.writeFloat32(volumeStiffness);
  }

  @override
  bool operator ==(Object other) =>
      other is PmxSoftBodyMaterial &&
      other.linearStiffness == linearStiffness &&
      other.angularStiffness == angularStiffness &&
      other.volumeStiffness == volumeStiffness;

  @override
  int get hashCode => Object.hash(
    PmxSoftBodyMaterial,
    linearStiffness,
    angularStiffness,
    volumeStiffness,
  );

  @override
  String toString() =>
      'PmxSoftBodyMaterial(linear: $linearStiffness, angular: $angularStiffness, '
      'volume: $volumeStiffness)';
}

/// One rigid-body anchor pinning a soft body to a vertex.
class PmxSoftBodyAnchor {
  const PmxSoftBodyAnchor({
    required this.rigidBodyIndex,
    required this.vertexIndex,
    required this.nearMode,
  });

  final int rigidBodyIndex;
  final int vertexIndex;

  /// Raw near-mode byte, preserved verbatim.
  final int nearMode;

  static PmxSoftBodyAnchor read(PmxReader reader, PmxGlobals globals) =>
      PmxSoftBodyAnchor(
        rigidBodyIndex: reader.readIndex(
          globals.rigidBodyIndexSize,
          signed: true,
          what: 'rigid body',
        ),
        vertexIndex: reader.readIndex(
          globals.vertexIndexSize,
          signed: false,
          what: 'vertex',
        ),
        nearMode: reader.readByte(),
      );

  void write(PmxWriter writer, PmxGlobals globals) {
    writer.writeIndex(
      globals.rigidBodyIndexSize,
      rigidBodyIndex,
      signed: true,
      what: 'rigid body',
    );
    writer.writeIndex(
      globals.vertexIndexSize,
      vertexIndex,
      signed: false,
      what: 'vertex',
    );
    writer.writeByte(nearMode);
  }

  @override
  bool operator ==(Object other) =>
      other is PmxSoftBodyAnchor &&
      other.rigidBodyIndex == rigidBodyIndex &&
      other.vertexIndex == vertexIndex &&
      other.nearMode == nearMode;

  @override
  int get hashCode =>
      Object.hash(PmxSoftBodyAnchor, rigidBodyIndex, vertexIndex, nearMode);

  @override
  String toString() =>
      'PmxSoftBodyAnchor(rigidBody: $rigidBodyIndex, vertex: $vertexIndex)';
}

/// A Bullet soft body (PMX 2.1 only).
class PmxSoftBody {
  PmxSoftBody({
    required this.name,
    required this.englishName,
    required this.shape,
    required this.materialIndex,
    required this.group,
    required this.nonCollisionMask,
    required this.flags,
    required this.bLinkDistance,
    required this.clusterCount,
    required this.totalMass,
    required this.collisionMargin,
    required this.aerodynamicsModel,
    required this.config,
    required this.cluster,
    required this.iteration,
    required this.material,
    required List<PmxSoftBodyAnchor> anchors,
    required List<int> pinVertexIndices,
  }) : anchors = List.unmodifiable(anchors),
       pinVertexIndices = List.unmodifiable(pinVertexIndices);

  final String name;
  final String englishName;

  /// Shape type byte: 0 TriMesh, 1 Rope.
  final int shape;

  /// Material index, or −1 for none.
  final int materialIndex;

  final int group;

  /// 16-bit bitmask of groups this body does not collide with.
  final int nonCollisionMask;

  /// Raw flags byte: bit 0 B-Link, bit 1 cluster creation, bit 2 link crossing.
  final int flags;

  final int bLinkDistance;
  final int clusterCount;
  final double totalMass;
  final double collisionMargin;

  /// Aerodynamics model int: 0 V_Point … 4 F_OneSided.
  final int aerodynamicsModel;

  final PmxSoftBodyConfig config;
  final PmxSoftBodyCluster cluster;
  final PmxSoftBodyIteration iteration;
  final PmxSoftBodyMaterial material;

  final List<PmxSoftBodyAnchor> anchors;
  final List<int> pinVertexIndices;

  static PmxSoftBody read(PmxReader reader, PmxGlobals globals) {
    final encoding = globals.textEncoding;
    final name = reader.readText(encoding);
    final englishName = reader.readText(encoding);
    final shape = reader.readByte();
    final materialIndex = reader.readIndex(
      globals.materialIndexSize,
      signed: true,
      what: 'material',
    );
    final group = reader.readByte();
    final nonCollisionMask = reader.readUint16();
    final flags = reader.readByte();
    final bLinkDistance = reader.readInt32();
    final clusterCount = reader.readInt32();
    final totalMass = reader.readFloat32();
    final collisionMargin = reader.readFloat32();
    final aerodynamicsModel = reader.readInt32();
    final config = PmxSoftBodyConfig.read(reader);
    final cluster = PmxSoftBodyCluster.read(reader);
    final iteration = PmxSoftBodyIteration.read(reader);
    final material = PmxSoftBodyMaterial.read(reader);
    final anchorCount = reader.readCount('soft body anchors');
    final anchors = [
      for (var i = 0; i < anchorCount; i++)
        PmxSoftBodyAnchor.read(reader, globals),
    ];
    final pinCount = reader.readCount('soft body vertex pins');
    final pins = [
      for (var i = 0; i < pinCount; i++)
        reader.readIndex(
          globals.vertexIndexSize,
          signed: false,
          what: 'vertex',
        ),
    ];
    return PmxSoftBody(
      name: name,
      englishName: englishName,
      shape: shape,
      materialIndex: materialIndex,
      group: group,
      nonCollisionMask: nonCollisionMask,
      flags: flags,
      bLinkDistance: bLinkDistance,
      clusterCount: clusterCount,
      totalMass: totalMass,
      collisionMargin: collisionMargin,
      aerodynamicsModel: aerodynamicsModel,
      config: config,
      cluster: cluster,
      iteration: iteration,
      material: material,
      anchors: anchors,
      pinVertexIndices: pins,
    );
  }

  void write(PmxWriter writer, PmxGlobals globals) {
    final encoding = globals.textEncoding;
    writer.writeText(name, encoding);
    writer.writeText(englishName, encoding);
    writer.writeByte(shape);
    writer.writeIndex(
      globals.materialIndexSize,
      materialIndex,
      signed: true,
      what: 'material',
    );
    writer.writeByte(group);
    writer.writeUint16(nonCollisionMask);
    writer.writeByte(flags);
    writer.writeInt32(bLinkDistance);
    writer.writeInt32(clusterCount);
    writer.writeFloat32(totalMass);
    writer.writeFloat32(collisionMargin);
    writer.writeInt32(aerodynamicsModel);
    config.write(writer);
    cluster.write(writer);
    iteration.write(writer);
    material.write(writer);
    writer.writeInt32(anchors.length);
    for (final anchor in anchors) {
      anchor.write(writer, globals);
    }
    writer.writeInt32(pinVertexIndices.length);
    for (final pin in pinVertexIndices) {
      writer.writeIndex(
        globals.vertexIndexSize,
        pin,
        signed: false,
        what: 'vertex',
      );
    }
  }

  @override
  bool operator ==(Object other) =>
      other is PmxSoftBody &&
      other.name == name &&
      other.englishName == englishName &&
      other.shape == shape &&
      other.materialIndex == materialIndex &&
      other.group == group &&
      other.nonCollisionMask == nonCollisionMask &&
      other.flags == flags &&
      other.bLinkDistance == bLinkDistance &&
      other.clusterCount == clusterCount &&
      other.totalMass == totalMass &&
      other.collisionMargin == collisionMargin &&
      other.aerodynamicsModel == aerodynamicsModel &&
      other.config == config &&
      other.cluster == cluster &&
      other.iteration == iteration &&
      other.material == material &&
      _listEquals(other.anchors, anchors) &&
      _listEquals(other.pinVertexIndices, pinVertexIndices);

  @override
  int get hashCode => Object.hashAll([
    PmxSoftBody,
    name,
    englishName,
    shape,
    materialIndex,
    group,
    nonCollisionMask,
    flags,
    bLinkDistance,
    clusterCount,
    totalMass,
    collisionMargin,
    aerodynamicsModel,
    config,
    cluster,
    iteration,
    material,
    Object.hashAll(anchors),
    Object.hashAll(pinVertexIndices),
  ]);

  @override
  String toString() => 'PmxSoftBody(name: $name, anchors: ${anchors.length})';
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
