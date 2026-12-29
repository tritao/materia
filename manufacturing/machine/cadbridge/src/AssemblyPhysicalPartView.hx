package materia.cadbridge;

import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalPart;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.spatial.ConvexHullVertices;

/** One physical-part view shared by simulation and future collision planning. */
class AssemblyPhysicalPartView {
  /** Resolved homogeneous-part mass properties in SI, preserving declared physical overrides. */
  public static function massProperties(part:AssemblyPhysicalPart,
      metresPerUnit:Float):materia.robot.tool.MassProperties {
    if (part == null || !Math.isFinite(metresPerUnit)
      || metresPerUnit <= 0 || !Math.isFinite(part.volume) || part.volume <= 0 || !Math.isFinite(part.density)
      || part.density <= 0 || part.centerOfMass == null || part.centerOfMass.length != 3 || part.inertia == null
      || part.inertia.length != 9) {
      throw "Physical mass properties require a valid solid and unit scale";
    }
    final physicalMassKg = part.physicalMassKg;
    final mass = physicalMassKg ?? part.volume * part.density * Math.pow(metresPerUnit, 3);
    if (!Math.isFinite(mass) || mass < 0) throw "Invalid resolved physical mass";
    final center = materia.spatial.Vec3(part.centerOfMass[0] * metresPerUnit,
      part.centerOfMass[1] * metresPerUnit,
      part.centerOfMass[2] * metresPerUnit);
    if (mass == 0) return materia.robot.tool.MassProperties(0, center, materia.robot.spatial.Inertia3.zero());
    var tensor = part.physicalInertiaKgM2;
    if (tensor
      == null) {
      tensor = [for (value in part.inertia) value * (mass / part.volume) * metresPerUnit * metresPerUnit];
    }
    if (tensor.length != 9) throw "Physical inertia requires nine centroidal tensor entries";
    for (value in tensor) {
      if (!Math.isFinite(value)) throw "Physical inertia must be finite";
    }
    for (pair in [[1, 3], [2,
      6], [5, 7]]) {
      if (Math.abs(tensor[pair[0]] - tensor[pair[1]]) > 1e-12) throw "Physical inertia must be symmetric";
    }
    return materia.robot.tool.MassProperties(mass,
      center,
      materia.robot.spatial.Inertia3(tensor[0], tensor[1], tensor[2], tensor[4], tensor[5], tensor[8]));
  }

  public static function fromSceneArtifact(scene:SceneArtifactData):AssemblyPhysicalData {
    if (scene == null || !Math.isFinite(scene.metresPerUnit)
      || scene.metresPerUnit <= 0.0 || scene.parts == null) {
      throw "Physical-part view needs a valid scene artifact";
    }
    final parts:Array<AssemblyPhysicalPart> = [];
    for (part in scene.parts) {
      final materialId = part.materialId;
      final materialDensity = part.materialDensity;
      final volume = part.volume;
      final centerOfMass = part.centerOfMass;
      final inertia = part.inertia;
      if (materialId == null || materialDensity == null || volume == null || centerOfMass == null
        || inertia == null) {
        throw 'Physical-part view needs resolved material and mass for "${part.id}"';
      }
      final physicalInertiaKgM2 = part.physicalInertiaKgM2;
      final hull = ConvexHullVertices.fromMesh(part.vertices, part.vertexCount);
      parts.push({
        id: part.id,
        materialId: materialId,
        volume: volume,
        centerOfMass: centerOfMass.copy(),
        inertia: inertia.copy(),
        density: materialDensity,
        physicalMassKg: part.physicalMassKg,
        physicalMassDeclared: part.physicalMassDeclared,
        physicalInertiaKgM2: physicalInertiaKgM2?.copy(),
        collisionHull: hull
      });
    }
    return {metresPerUnit: scene.metresPerUnit, parts: parts};
  }
}
