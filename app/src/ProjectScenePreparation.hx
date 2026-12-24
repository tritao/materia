package app;

import materia.assembly.AssemblyPhysical.AssemblyPhysicalPart;
import materia.project.MaterialLibrary;
import materia.project.MeshMassProperties;
import materia.project.SceneArtifact.SceneArtifactPart;

/** Portable render and physics preparation; owns no files or native geometry handles. */
class ProjectScenePreparation {
  /** Authored mass is artifact data, independent of cached mesh and hull preparation. */
  public static function restoreAuthoredMass(source:SceneArtifactPart,
      physical:AssemblyPhysicalPart):AssemblyPhysicalPart return {
        id: physical.id,
        materialId: physical.materialId,
        volume: physical.volume,
        centerOfMass: physical.centerOfMass,
        inertia: physical.inertia,
        density: physical.density,
        physicalMassKg: source.physicalMassKg,
        physicalMassDeclared: source.physicalMassDeclared,
        physicalInertiaKgM2: source.physicalInertiaKgM2 == null ? null : source.physicalInertiaKgM2.copy(),
        collisionHull: physical.collisionHull,
        collisionWarning: physical.collisionWarning,
        collisionErrorRatio: physical.collisionErrorRatio
      };

  /** Target meshes are comparison data, not physical bodies; used on host and browser worker. */
  public static function components(artifact:materia.project.SceneArtifact.SceneArtifactData):Array<SceneArtifactPart> {
    var targets = new Map<String, Bool>();
    if (artifact.machining != null) {
      if (artifact.machining.target != null) targets.set(artifact.machining.target, true);
      if (artifact.machining.targets != null) for (entry in artifact.machining.targets) targets.set(entry.part, true);
    }
    var wire = artifact.wireCutting;
    if (wire != null && wire.program.target != null) targets.set(wire.program.target, true);
    return [for (part in artifact.parts) if (!targets.exists(part.id)) part];
  }

  public static function prepare(components:Array<SceneArtifactPart>,
      scale:Float, ?control:ProjectLoadControl):Array<PreparedProjectPart> {
    var prepared:Array<PreparedProjectPart> = [];
    var physicsSeconds = 0.0;
    for (component in components) {
      if (control != null) control.throwIfCancelled();
      var label = component.name;
      var minimum = [1e300, 1e300, 1e300], maximum = [-1e300, -1e300, -1e300];
      for (vertex in 0...component.vertexCount) for (axis in 0...3) {
        var coordinate = component.vertices.getDouble(vertex * 24 + axis * 8);
        if (!Math.isFinite(coordinate)) throw 'Project component "$label" has a non-finite vertex';
        minimum[axis] = Math.min(minimum[axis], coordinate);
        maximum[axis] = Math.max(maximum[axis], coordinate);
      }
      var geometry = PortableCadGeometry.prepare(component, minimum, maximum, scale);
      var physicsStarted = std.time.Clock.unixTime();
      var properties = MeshMassProperties.compute(component.vertices, component.indices);
      var materialId = component.materialId == null ? "neutral" : component.materialId;
      var collision = cadkit.ConvexHullVertices.safeFromMesh(component.vertices, component.vertexCount, 0.0005 / scale);
      var physical:AssemblyPhysicalPart = {
        id: component.id,
        materialId: materialId,
        collisionHull: collision.vertices,
        collisionWarning: collision.warning,
        collisionErrorRatio: collision.errorRatio,
        volume: component.volume == null ? properties.volume : component.volume,
        centerOfMass: component.centerOfMass == null ? properties.centerOfMass : component.centerOfMass.copy(),
        inertia: component.inertia == null ? properties.inertia : component.inertia.copy(),
        density: component.materialDensity
          == null ? MaterialLibrary.require(materialId).physical.density : component.materialDensity
      };
      physical = restoreAuthoredMass(component, physical);
      physicsSeconds += std.time.Clock.unixTime() - physicsStarted;
      prepared.push({id: component.id, geometry: geometry, physical: physical});
    }
    if (control != null) control.measure("Physics preparation (within geometry preparation)", physicsSeconds);
    return prepared;
  }
}
