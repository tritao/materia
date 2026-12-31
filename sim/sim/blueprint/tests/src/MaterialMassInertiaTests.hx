import materia.cad.authoring.CadPartFormatProvider;
import materia.component.Blueprint;
import materia.component.Blueprint.BlueprintChild;
import materia.component.Blueprint.BlueprintFacet;
import materia.component.Blueprint.BlueprintFeature;
import materia.component.Blueprint.BlueprintPort;
import materia.component.Blueprint.BlueprintPose;
import materia.component.ComponentDescriptor;
import materia.component.ComponentRegistry;
import materia.component.MassBudget.BodyMassProps;
import materia.component.MassBudget.InertiaTensor6;
import materia.sim.assembly.AssemblyArticulationCompiler;
import materia.sim.assembly.AssemblyMjcf;
import materia.sim.blueprint.ui.BlueprintAssemblyExporter;
import materia.sim.blueprint.ui.BlueprintAssemblySession;
import materia.sim.blueprint.ui.BlueprintIntegrityOverlay.MateHealthVisual;
import materia.sim.blueprint.ui.BlueprintMassOverlay;
import materia.project.authoring.AssemblyMassEvaluator;
import materia.project.authoring.ComponentAssembly;
import materia.spatial.Vec3;
import std.expression.Value;

/** Exact B-Rep mass, centre of gravity and inertia, from the solid through to MuJoCo and the 3D overlay. */
class MaterialMassInertiaTests {
  static var failures:Array<String> = [];

  static function check(cond:Bool, label:String):Void {
    if (!cond) {
      failures.push(label);
      println('  FAIL: $label');
    }
  }

  static function near(actual:Float, expected:Float, label:String, tol:Float = 1e-9):Void
    check(Math.isFinite(actual) && Math.abs(actual - expected) <= tol, '$label (expected $expected, got $actual)');

  static function runIsolated(name:String, body:() -> Void):Void {
    final before = CadKit.resourceCountsGetChecked().get_shapeCount();
    body();
    final after = CadKit.resourceCountsGetChecked().get_shapeCount();
    check(after == before, 'Zero OCCT shape handle leaks in $name (before=$before, after=$after)');
  }

  public static function run():Void {
    failures = [];
    runIsolated("exactMassMatchesDensityTimesVolume", exactMassMatchesDensityTimesVolume);
    runIsolated("asymmetricSolidHasItsProductOfInertia", asymmetricSolidHasItsProductOfInertia);
    runIsolated("mujocoInertialIsExact", mujocoInertialIsExact);
    runIsolated("summaryFollowsJointsWithoutMeasuringAgain", summaryFollowsJointsWithoutMeasuringAgain);
    runIsolated("subAssemblyChildrenAreMeasured", subAssemblyChildrenAreMeasured);
    runIsolated("expandedChildrenShareTheirParentsStatedMass", expandedChildrenShareTheirParentsStatedMass);
    runIsolated("reticleShowsCentreOfGravityAndAxes", reticleShowsCentreOfGravityAndAxes);
    if (failures.length > 0) {
      throw 'MaterialMassInertiaTests failed (${failures.length}): ' + failures.join("; ");
    }
    println("MaterialMassInertiaTests passed");
  }

  static function part(id:String, material:String, features:Array<BlueprintFeature>, top:Float):ComponentDescriptor
    return ComponentDescriptor({id: id, label: id, version: "1.0.0", sourceKind: Code}, [], [],
      (_, _) -> Ok(Blueprint(id, "1.0.0", Blueprint.featuresBody(features), [
        BlueprintPort.datum("base", "cadkit.frame", BlueprintPose.identity()),
        BlueprintPort.datum("top", "cadkit.frame", BlueprintPose.translate(0.0, 0.0, top))
      ], [BlueprintFacet("materialkit.material", ["id" => Value.Text(material)])], [])));

  static function box(id:String, size:Vec3):BlueprintFeature
    return BlueprintFeature(id, "box", [
      "x" => Value.Number(size.x, "length"),
      "y" => Value.Number(size.y, "length"),
      "z" => Value.Number(size.z, "length"),
      "centerX" => Value.Boolean(true),
      "centerY" => Value.Boolean(true),
      "centerZ" => Value.Boolean(false)
    ]);

  static function cylinder(id:String, diameter:Float, height:Float):BlueprintFeature
    return BlueprintFeature(id, "cylinder", [
      "diameter" => Value.Number(diameter, "length"),
      "height" => Value.Number(height, "length")
    ]);

  static function registry():ComponentRegistry {
    final reg = ComponentRegistry(CadPartFormatProvider());
    reg.register(part("t2.base", "steel-1018", [box("body", Vec3(200.0, 100.0, 20.0))], 20.0)).unwrap();
    reg.register(part("t2.cart", "aluminum-6061", [box("body", Vec3(60.0, 40.0, 30.0))], 30.0)).unwrap();
    reg.register(part("t2.disc", "brass-c360", [cylinder("body", 40.0, 25.0)], 25.0)).unwrap();
    return reg;
  }

  static final slideSource =
    'assembly "Slide" #t2_slide {
  length_unit = "mm"
  use "base" { component = "t2.base" version = "1.0.0" }
  use "cart" { component = "t2.cart" version = "1.0.0" }
  component "Base" #base { of = "base" grounded = true x = 0mm y = 0mm z = 0mm }
  component "Cart" #cart { of = "cart" }
  mate "Travel" #j_x {
    from = "base.top" to = "cart.base" kind = "prismatic" axis = "x" min = -50mm max = 50mm value = 0mm
  }
}';

  static function body(session:BlueprintAssemblySession, id:String):BodyMassProps
    return session.massSummary?.bodies?.find(b -> b.occurrenceId == id) ?? throw Exception('No mass for "$id"');

  static function exactMassMatchesDensityTimesVolume():Void {
    final session = BlueprintAssemblySession();
    defer session.dispose();
    session.open('assembly "Disc" #t2_disc {
  length_unit = "mm"
  use "disc" { component = "t2.disc" version = "1.0.0" }
  component "Disc" #d { of = "disc" x = 0mm y = 0mm z = 0mm }
}',
      registry()).unwrap();
    final disc = body(session, "d");
    final volume = Math.PI * 20.0 * 20.0 * 25.0;
    final mass = 8500.0 * volume * 1e-9;
    check(disc.source == ExactBRep, "The disc is measured, not boxed");
    near(disc.volumeMm3, volume, "Disc volume", volume * 1e-6);
    near(disc.massKg, mass, "Disc mass", mass * 1e-6);
    // m·r²/2 about the axis.
    near(disc.localInertiaKgM2.izz, mass * 0.02 * 0.02 / 2.0, "Disc polar inertia", 1e-10);
  }

  static function asymmetricSolidHasItsProductOfInertia():Void {
    final reg = registry();
    // An L of two boxes, turned so neither leg is symmetric about the other's axis.
    reg.register(ComponentDescriptor({id: "t2.pair", label: "Pair", version: "1.0.0", sourceKind: HxonPart}, [], [],
      (_, _) -> Ok(Blueprint("t2.pair", "1.0.0", Blueprint.hxonBody("t2.pair",
      'part "Ell" #ell {
  length_unit = "mm"
  output = #u
  material = "steel-1018"
  sketch "Long" #sa { profile = "rectangle" width = 100mm height = 20mm plane = "XY" x = 50mm y = 10mm }
  sketch "Short" #sb { profile = "rectangle" width = 20mm height = 80mm plane = "XY" x = 10mm y = 40mm }
  extrude "Long" #a { operation = "new" source = #sa amount = 10mm direction = [0, 0, 1] }
  extrude "Short" #b { operation = "new" source = #sb amount = 10mm direction = [0, 0, 1] }
  boolean "Ell" #u { operation = "fuse" first = #a second = #b }
}',
      Map()), [], [], [])))).unwrap();
    final session = BlueprintAssemblySession();
    defer session.dispose();
    session.open('assembly "Ell" #t2_ell {
  length_unit = "mm"
  use "pair" { component = "t2.pair" version = "1.0.0" }
  component "Ell" #e { of = "pair" x = 0mm y = 0mm z = 0mm }
}',
      reg).unwrap();
    final ell = body(session, "e");
    // The corner square belongs to the long leg, so the short one starts at y = 20.
    final long = legInertia(Vec3(100, 20, 10), Vec3(50, 10, 5));
    final short = legInertia(Vec3(20, 60, 10), Vec3(10, 50, 5));
    final mass = long.mass + short.mass;
    final cog = long.at.scale(long.mass / mass).add(short.at.scale(short.mass / mass));
    final expected = long.inertia.shifted(long.mass, long.at.sub(cog).scale(1e-3))
      .add(short.inertia.shifted(short.mass, short.at.sub(cog).scale(1e-3)));
    check(ell.source == ExactBRep && ell.materialId == "steel-1018", "The part header names its material");
    near(ell.massKg, mass, "Ell mass", 1e-7);
    check(ell.localCogMm.distanceTo(cog) < 1e-5, "Ell centre of gravity");
    near(ell.localInertiaKgM2.ixy, expected.ixy, "Ell product of inertia", 1e-9);
    near(ell.localInertiaKgM2.ixx, expected.ixx, "Ell Ixx", 1e-9);
    check(expected.ixy > 0.0, "The Ell's product of inertia is not zero");
  }

  static function legInertia(size:Vec3, at:Vec3):{mass:Float, at:Vec3, inertia:InertiaTensor6} {
    final mass = 7870.0 * size.x * size.y * size.z * 1e-9;
    return {mass: mass, at: at, inertia: InertiaTensor6.solidBox(mass, size)};
  }

  static function mujocoInertialIsExact():Void {
    final session = BlueprintAssemblySession();
    defer session.dispose();
    session.open(slideSource, registry()).unwrap();
    final model = BlueprintAssemblyExporter.compileSimModel(session).unwrap();
    final cart = model.body("cart") ?? throw Exception("No cart body");
    final mass = 2700.0 * 60.0 * 40.0 * 30.0 * 1e-9;
    final expected = InertiaTensor6.solidBox(mass, Vec3(60, 40, 30));
    near(cart.massKg, mass, "MuJoCo cart mass", 1e-9);
    near(cart.centerOfMassM[2], 0.015, "MuJoCo cart centre of mass", 1e-9);
    near(cart.inertiaTensorKgM2[0], expected.ixx, "MuJoCo cart Ixx", 1e-10);
    near(cart.inertiaTensorKgM2[8], expected.izz, "MuJoCo cart Izz", 1e-10);
    final xml = AssemblyMjcf.emit(model).unwrap();
    check(xml.contains('mass="0.1944" fullinertia="'), "MJCF has the exact mass and a full inertia tensor");
    check(!xml.contains("diaginertia"), "MJCF drops the diagonal form");
  }

  static function summaryFollowsJointsWithoutMeasuringAgain():Void {
    final session = BlueprintAssemblySession();
    defer session.dispose();
    session.open(slideSource, registry()).unwrap();
    final before = session.massSummary ?? throw Exception("No mass summary");
    check(session.massSummary?.totalMassKg == before.totalMassKg, "Reading the summary again gives the same mass");
    check(session.massMeasurements == 2, "Each solid is measured once, however often the summary is read");
    near(before.worldCogMm.x, 0.0, "Centred cart leaves the centre of gravity at x = 0", 1e-6);

    check(session.setJointPreview("j_x", 40.0).isOk(), "Move the cart");
    final after = session.massSummary ?? throw Exception("No mass summary after the move");
    near(after.totalMassKg, before.totalMassKg, "Moving a joint keeps the mass");
    near(after.worldCogMm.x, 40.0 * 0.1944 / after.totalMassKg, "The centre of gravity follows the cart", 1e-5);
    check(session.massMeasurements == 2, "Moving a joint measures nothing again");
  }

  static function subAssemblyChildrenAreMeasured():Void {
    final reg = registry();
    ComponentAssembly.registerSubAssembly(reg, "t2.slide", "1.0.0", slideSource, "Slide").unwrap();
    final session = BlueprintAssemblySession();
    defer session.dispose();
    session.open('assembly "Cell" #t2_cell {
  length_unit = "mm"
  use "slide" { component = "t2.slide" version = "1.0.0" }
  component "One" #one { of = "slide" x = 0mm y = 0mm z = 0mm }
  component "Two" #two { of = "slide" x = 300mm y = 0mm z = 0mm }
}',
      reg).unwrap();
    final summary = session.massSummary ?? throw Exception("No mass summary");
    check(summary.bodies.length == 4, "Each sub-assembly contributes its two parts");
    check(!summary.bodies.any(b -> b.source != ExactBRep), "Every nested part is measured");
    check(session.massMeasurements == 2, "Repeated parts are measured once");
    near(summary.worldCogMm.x, 150.0, "Centre of gravity lies midway", 1e-5);
  }

  static function expandedChildrenShareTheirParentsStatedMass():Void {
    final reg = registry();
    final children = [
      BlueprintChild("near", "t2.cart", "1.0.0", Map(), BlueprintPose.identity()),
      BlueprintChild("far", "t2.cart", "1.0.0", Map(), BlueprintPose.translate(100.0, 0.0, 0.0))
    ];
    reg.register(ComponentDescriptor({id: "t2.bought", label: "Bought", version: "1.0.0", sourceKind: Code}, [], [],
      (_, _) -> Ok(Blueprint("t2.bought", "1.0.0", SubAssembly(children), [], [
        BlueprintFacet("machinekit.purchasing",
          ["partNumber" => Value.Text("B-1"), "mass" => Value.Number(3.0, "mass")])
      ], [])))).unwrap();
    final assembly =
      ComponentAssembly.open('assembly "Bought" #t2_b {
  length_unit = "mm"
  use "bought" { component = "t2.bought" version = "1.0.0" }
  component "Bought" #b { of = "bought" x = 0mm y = 0mm z = 0mm }
}',
      reg).unwrap();
    final model = AssemblyArticulationCompiler.compile(assembly, reg).unwrap();
    near(model.body("b/near")?.massKg ?? 0.0, 1.5, "Near child's share");
    near(model.body("b/far")?.massKg ?? 0.0, 1.5, "Far child's share");
    near(AssemblyMassEvaluator.evaluate(assembly, reg).totalMassKg, 3.0, "The budget keeps the stated mass");
  }

  static function reticleShowsCentreOfGravityAndAxes():Void {
    final session = BlueprintAssemblySession();
    defer session.dispose();
    session.open(slideSource, registry()).unwrap();
    final overlay = session.integrityOverlay;
    check(overlay.massVisuals.length == 0, "The reticle starts hidden");
    session.setMassOverlayVisible(true);
    check(overlay.massVisuals.length == 4 && overlay.hasConstraintOverlays(), "Three axes and a marker");
    check(overlay.impliedMateVisuals.length == 4, "The viewport's painted list includes the reticle");

    final summary = session.massSummary ?? throw Exception("No mass summary");
    final marker = visual(overlay.massVisuals, "cog");
    near(marker.midpointM[2], summary.worldCogMm.z * 1e-3, "Marker height");
    check(marker.label == 'CoG ${BlueprintMassOverlay.formatMass(summary.totalMassKg)}', "Marker shows the mass");
    // The smallest moment is about the plate's long side, x.
    final axis = visual(overlay.massVisuals, "axis-1");
    final along = Vec3(axis.toPointM[0], axis.toPointM[1], axis.toPointM[2])
      .sub(Vec3(axis.fromPointM[0], axis.fromPointM[1], axis.fromPointM[2])).normalized();
    near(Math.abs(along.x), 1.0, "First principal axis", 1e-6);

    check(session.setJointPreview("j_x", 40.0).isOk(), "Move the cart");
    check(visual(overlay.massVisuals, "cog").midpointM[0] > marker.midpointM[0] + 1e-4, "The marker follows");
    session.setMassOverlayVisible(false);
    check(overlay.massVisuals.length == 0 && overlay.impliedMateVisuals.length == 0, "The reticle hides again");
  }

  static function visual(items:Array<MateHealthVisual>, name:String):MateHealthVisual
    return items.find(v -> v.mateId == BlueprintMassOverlay.ID_PREFIX + name) ?? throw Exception('No "$name" visual');
}
