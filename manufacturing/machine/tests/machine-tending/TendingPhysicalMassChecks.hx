import materia.assembly.AssemblyPhysical.AssemblyPhysicalPart;
import materia.cadbridge.AssemblyPhysicalPartView;

/** Analytic unit/override checks for the free-stock mass data used by physical tending. */
class TendingPhysicalMassChecks {
  static function near(actual:Float, expected:Float):Void {
    if (!Math.isFinite(actual)
      || Math.abs(actual - expected) > 1e-12) {
      throw 'Mass-property mismatch: $actual versus $expected';
    }
  }
  public static function main():Void {
    // A 60 x 60 x 20 mm solid; CAD tensor is centroidal at unit density, in mm^5.
    var part:AssemblyPhysicalPart = {
      id: "blank",
      materialId: "aluminium",
      density: 2700,
      volume: 72000,
      centerOfMass: [0, 0, 10],
      inertia: [24000000, 0, 0, 0, 24000000, 0, 0, 0, 43200000]
    };
    final resolved = AssemblyPhysicalPartView.massProperties(part,
      0.001);
    final tensor:materia.robot.spatial.Inertia3 = resolved.inertia ?? throw Exception("Missing inertia");
    near(resolved.massKg, 0.1944);
    near(resolved.centerOfMass.z, 0.01);
    near(tensor.xx, 0.0000648);
    near(tensor.yy, 0.0000648);
    near(tensor.zz, 0.00011664);
    part = {
      id: part.id,
      materialId: part.materialId,
      density: part.density,
      volume: part.volume,
      centerOfMass: part.centerOfMass,
      inertia: part.inertia,
      physicalMassKg: 0.3888
    };
    final declared = AssemblyPhysicalPartView.massProperties(part,
      0.001);
    final scaled:materia.robot.spatial.Inertia3 = declared.inertia ?? throw Exception("Missing inertia");
    near(declared.massKg, 0.3888);
    near(scaled.xx, 0.0001296);
    part = {
      id: part.id,
      materialId: part.materialId,
      density: part.density,
      volume: part.volume,
      centerOfMass: [2, 3, 10],
      inertia: part.inertia,
      physicalMassKg: part.physicalMassKg,
      physicalInertiaKgM2: [0.0002, 0, 0, 0, 0.0003, 0, 0, 0, 0.0004]
    };
    final explicit = AssemblyPhysicalPartView.massProperties(part,
      0.001);
    final chosen:materia.robot.spatial.Inertia3 = explicit.inertia ?? throw Exception("Missing inertia");
    near(chosen.xx, 0.0002);
    near(chosen.zz, 0.0004);
    near(explicit.centerOfMass.x, 0.002);
    near(explicit.centerOfMass.y, 0.003);
    var rejected = false;
    try AssemblyPhysicalPartView.massProperties(part, 0) catch (_:Exception) rejected = true;
    if (!rejected) throw "Invalid length scale accepted";
    part = {
      id: part.id,
      materialId: part.materialId,
      density: part.density,
      volume: part.volume,
      centerOfMass: part.centerOfMass,
      inertia: part.inertia,
      physicalMassKg: -1,
      physicalInertiaKgM2: part.physicalInertiaKgM2
    };
    rejected = false;
    try AssemblyPhysicalPartView.massProperties(part, 0.001) catch (_:Exception) rejected = true;
    if (!rejected) throw "Invalid physical mass accepted";
    final report = {
      passed: true,
      analyticBoxUnits: true,
      declaredMassPreserved: true,
      explicitSIInertiaPreserved: true,
      centerOfMassFramePreserved: true,
      invalidInputsRejected: true
    };
    std.fs.Files.writeText("build/electric-mass-properties-checks.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(report), "  ")).unwrap();
    println(materia.project.CanonicalJson.write(report));
  }
}
