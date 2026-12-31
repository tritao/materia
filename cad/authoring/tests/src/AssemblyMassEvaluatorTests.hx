import materia.component.Blueprint;
import materia.cad.authoring.CadPartFormatProvider;
import materia.component.ComponentDescriptor;
import materia.component.ComponentRegistry;
import materia.component.MassBudget.BodyMassProps;
import materia.component.MassBudget.InertiaTensor6;
import materia.project.authoring.AssemblyMassEvaluator;
import materia.project.authoring.ComponentAssembly;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.spatial.Vec3;
import std.expression.Value;
import std.test.Expect;

function near(a:Float, b:Float, tol:Float = 1e-9):Bool return Math.isFinite(a) && Math.abs(a - b) <= tol;

function massBox(id:String, size:Vec3, facets:Array<BlueprintFacet>):ComponentDescriptor
  return ComponentDescriptor({id: id, label: id, version: "1.0", sourceKind: Code}, [], [],
    (_, _) -> Ok(Blueprint(id, "1.0", Blueprint.featuresBody([
      BlueprintFeature("body", "box", [
        "x" => Number(size.x, "length"),
        "y" => Number(size.y, "length"),
        "z" => Number(size.z, "length")
      ])
    ]), [], facets, [])));

function materialFacet(id:String):BlueprintFacet return BlueprintFacet("materialkit.material", ["id" => Text(id)]);

function purchasing(partNumber:String):BlueprintFacet
  return BlueprintFacet("machinekit.purchasing", ["partNumber" => Text(partNumber), "quantity" => Number(1.0, "")]);

function massRegistry():ComponentRegistry {
  final reg = ComponentRegistry(CadPartFormatProvider());
  final size = Vec3(100, 50, 20); // 1e5 mm3
  reg.register(massBox("t2.steel", size, [materialFacet("steel-1018"), purchasing("PLATE-1")])).unwrap();
  reg.register(massBox("t2.alu", size, [materialFacet("aluminum-6061-t6")])).unwrap();
  reg.register(massBox("t2.motor", size, [
    materialFacet("steel-1018"),
    BlueprintFacet("machinekit.purchasing", ["partNumber" => Text("MOTOR-1"), "mass" => Number(3.2, "mass")])
  ])).unwrap();
  reg.register(massBox("t2.mystery", size, [materialFacet("unobtainium")])).unwrap();
  return reg;
}

function openAssembly(source:String, reg:ComponentRegistry):EvaluatedAssembly {
  final assembly = ComponentAssembly.open(source, reg).unwrap();
  Expect.that(!assembly.hasErrors(), [for (d in assembly.diagnostics) d.describe()].join("; "));
  return assembly;
}

@:test function materialsMassesAndPatternsAddUp():Void {
  final reg = massRegistry();
  final assembly =
    openAssembly('assembly "Budget" #a {
  length_unit = "mm"
  use "steel" { component = "t2.steel" version = "1.0" }
  use "alu" { component = "t2.alu" version = "1.0" }
  use "motor" { component = "t2.motor" version = "1.0" }
  component "Plate" #s1 { of = "steel" x = 0mm y = 0mm z = 0mm }
  component "Block" #a1 { of = "alu" x = 0mm y = 200mm z = 0mm }
  component "Motor" #m1 { of = "motor" x = 0mm y = -200mm z = 0mm }
  pattern "Row" #row { kind = "linear" source = "s1" count = 4 spacing = 150mm axis = [1, 0, 0] }
}',
    reg);
  final summary = AssemblyMassEvaluator.evaluate(assembly, reg);
  Expect.equal(summary.bodies.length, 6);
  Expect.that(near(summary.totalMassKg, 4 * 0.787 + 0.27 + 3.2), 'total ${summary.totalMassKg}');
  Expect.equal(summary.byMaterial[0].materialId, "steel-1018");
  Expect.equal(summary.byMaterial[0].occurrenceCount, 5);
  Expect.equal(summary.byMaterial[1].materialId, "aluminium");
  final motor = summary.bodies.find(b -> b.occurrenceId == "m1");
  Expect.that(motor?.source == ExplicitFacet && motor?.massKg == 3.2);
  Expect.that(summary.bodies[0].source == AnalyticEstimate);
  // The four plates average x = 225; the others sit at x = 0. The box centre adds the same offset to every body.
  final plateX = 4 * 0.787 * 225 / summary.totalMassKg;
  Expect.that(near(summary.worldCogMm.x - summary.bodies[0].localCogMm.x, plateX, 1e-6));

  final byPart = AssemblyMassEvaluator.massByPartNumber(assembly, reg);
  Expect.that(near(byPart.get("PLATE-1") ?? 0.0, 4 * 0.787) && near(byPart.get("MOTOR-1") ?? 0.0, 3.2));
}

@:test function unknownMaterialKeepsItsNameAtTheDefaultDensity():Void {
  final reg = massRegistry();
  final assembly =
    openAssembly('assembly "Mystery" #a {
  length_unit = "mm"
  use "m" { component = "t2.mystery" version = "1.0" }
  component "M" #m1 { of = "m" x = 0mm y = 0mm z = 0mm }
}',
    reg);
  final summary = AssemblyMassEvaluator.evaluate(assembly, reg, {defaultDensityKgM3: 5000.0});
  Expect.that(near(summary.totalMassKg, 0.5));
  Expect.equal(summary.byMaterial[0].materialName, "unobtainium");
}

@:test function exactSolidsReplaceTheBoxAndKeepStatedMass():Void {
  final reg = massRegistry();
  final assembly =
    openAssembly('assembly "Exact" #a {
  length_unit = "mm"
  use "steel" { component = "t2.steel" version = "1.0" }
  use "motor" { component = "t2.motor" version = "1.0" }
  component "Plate" #s1 { of = "steel" x = 0mm y = 0mm z = 0mm }
  component "Motor" #m1 { of = "motor" x = 300mm y = 0mm z = 0mm }
}',
    reg);
  final solid = BodyMassProps.solid(40000.0, Vec3(1, 2, 3), InertiaTensor6(1e7, 2e7, 2.5e7, 1e6));
  final summary = AssemblyMassEvaluator.evaluate(assembly, reg, {exact: ["s1" => solid, "m1" => solid]});
  final plate = summary.bodies[0];
  Expect.that(plate.source == ExactBRep && near(plate.massKg, 40000.0 * 7870e-9));
  Expect.that(near(plate.localInertiaKgM2.iyy, 2e7 * 7870e-15) && near(plate.localInertiaKgM2.ixy, 1e6 * 7870e-15));
  final motor = summary.bodies[1];
  Expect.that(motor.source == ExplicitFacet && near(motor.massKg, 3.2));
  // Same shape, so the inertia follows the stated mass.
  Expect.that(near(motor.localInertiaKgM2.ixx / motor.massKg, plate.localInertiaKgM2.ixx / plate.massKg));
}

@:test function mirroredInstancesReflectTheirCentreOfGravity():Void {
  final reg = massRegistry();
  final assembly =
    openAssembly('assembly "Mirror" #a {
  length_unit = "mm"
  use "steel" { component = "t2.steel" version = "1.0" }
  component "Plate" #s1 { of = "steel" x = 100mm y = 0mm z = 0mm }
  pattern "Flip" #flip { kind = "mirror" source = "s1" plane_normal = [1, 0, 0] }
}',
    reg);
  Expect.equal(assembly.resolved.length, 2);
  // An off-centre solid with a product of inertia: the pair must come out symmetric about x = 0.
  final solid = BodyMassProps.solid(40000.0, Vec3(10, 5, 3), InertiaTensor6(1e7, 2e7, 2.5e7, 1e6, 2e6));
  final exact = [for (occ in assembly.resolved) occ.id => solid];
  final summary = AssemblyMassEvaluator.evaluate(assembly, reg, {exact: exact});
  Expect.that(near(summary.worldCogMm.x, 0.0) && near(summary.worldCogMm.y, 5.0) && near(summary.worldCogMm.z, 3.0));
  final inertia = summary.worldInertiaKgM2;
  Expect.that(near(inertia.ixy, 0.0, 1e-15) && near(inertia.ixz, 0.0, 1e-15));
}

@:test function flexibleSubAssembliesMoveTheirMass():Void {
  final reg = massRegistry();
  ComponentAssembly.registerSubAssembly(reg, "t2.slide", "1.0",
    'assembly "Slide" #sub {
  length_unit = "mm"
  use "steel" { component = "t2.steel" version = "1.0" }
  use "alu" { component = "t2.alu" version = "1.0" }
  component "Rail" #rail { of = "steel" x = 0mm y = 0mm z = 0mm }
  component "Cart" #cart { of = "alu" x = 60mm y = 0mm z = 20mm }
}',
    "Slide").unwrap();
  final assembly =
    openAssembly('assembly "Cell" #a {
  length_unit = "mm"
  use "slide" { component = "t2.slide" version = "1.0" }
  component "Left" #l { of = "slide" x = 0mm y = 0mm z = 0mm }
  component "Right" #r { of = "slide" x = 500mm y = 0mm z = 0mm flexible = true }
}',
    reg);
  final summary = AssemblyMassEvaluator.evaluate(assembly, reg);
  Expect.equal([for (b in summary.bodies) b.occurrenceId].join(","), "l/rail,l/cart,r/rail,r/cart");
  Expect.that(near(summary.totalMassKg, 2 * (0.787 + 0.27)));
  final right = assembly.occurrence("r");
  if (right == null) throw Exception("missing occurrence r");
  final own = AssemblyMassEvaluator.evaluateOccurrence(right, reg);
  Expect.that(near(own.totalMassKg, 0.787 + 0.27));
  // Seen in its own frame, the right slide's centre is the left one's.
  Expect.that(near(own.worldCogMm.x, summary.worldCogMm.x - 250.0, 1e-6));
  // The rolled-up part number belongs to the rail alone.
  final byPart = AssemblyMassEvaluator.massByPartNumber(assembly, reg);
  Expect.that(near(byPart.get("PLATE-1") ?? 0.0, 2 * 0.787));
}
