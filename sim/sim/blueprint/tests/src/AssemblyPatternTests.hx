import materia.cad.authoring.CadPartFormatProvider;
import materia.component.Blueprint;
import materia.component.Blueprint.BlueprintFacet;
import materia.component.Blueprint.BlueprintFeature;
import materia.component.Blueprint.BlueprintPort;
import materia.component.Blueprint.BlueprintPose;
import materia.component.ComponentDescriptor;
import materia.component.ComponentRegistry;
import materia.sim.assembly.AssemblyArticulationCompiler;
import materia.sim.assembly.AssemblyMjcf;
import materia.sim.blueprint.ui.BlueprintAssemblySession;
import materia.project.authoring.ComponentAssembly;
import std.expression.Value;

/** Declarative `block "pattern"` arrays, and flexible sub-assemblies whose instances move independently and export to MJCF. */
class AssemblyPatternTests {
  static var failures:Array<String> = [];

  static function check(cond:Bool, label:String):Void {
    if (!cond) {
      failures.push(label);
      println('  FAIL: $label');
    }
  }

  static function near(actual:Float, expected:Float, label:String, tol:Float = 1e-2):Void {
    if (!Math.isFinite(actual) || Math.abs(actual - expected) > tol) {
      final msg = '$label (expected $expected, got $actual, tol $tol)';
      failures.push(msg);
      println('  FAIL: $msg');
    }
  }

  static function runIsolated(name:String, body:() -> Void):Void {
    final before = CadKit.resourceCountsGetChecked().get_shapeCount();
    body();
    final after = CadKit.resourceCountsGetChecked().get_shapeCount();
    check(after == before, 'Zero OCCT shape handle leaks in $name (before=$before, after=$after)');
  }

  static function makeBox(id:String, label:String, sx:Float, sy:Float, sz:Float,
      ?partNumber:String):ComponentDescriptor {
    return ComponentDescriptor({id: id, label: label, version: "1.0.0", sourceKind: Code}, [], [], (_, _) -> {
      final facets:Array<BlueprintFacet> = partNumber == null ? [] : [
        BlueprintFacet("machinekit.purchasing", [
          "partNumber" => Value.Text(partNumber),
          "quantity" => Value.Number(1.0, ""),
          "unit" => Value.Text("ea")
        ])
      ];
      Ok(Blueprint(id, "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("body", "box", [
          "x" => Value.Number(sx, "length"),
          "y" => Value.Number(sy, "length"),
          "z" => Value.Number(sz, "length"),
          "centerX" => Value.Boolean(true),
          "centerY" => Value.Boolean(true),
          "centerZ" => Value.Boolean(false)
        ])
      ]), [
        BlueprintPort.datum("base", "cadkit.frame", BlueprintPose.identity()),
        BlueprintPort.datum("top", "cadkit.frame", BlueprintPose.translate(0.0, 0.0, sz))
      ], facets, []));
    });
  }

  static function declarativePatternsInSession():Void {
    final reg = ComponentRegistry(CadPartFormatProvider());
    reg.register(makeBox("w3.post", "Post", 20.0, 20.0, 40.0, "POST-20x40")).unwrap();

    final src =
      'assembly "Pattern Cell" #w3_pat {
  length_unit = "mm"
  use "post" { component = "w3.post" version = "1.0.0" }
  component "Post" #p1 { of = "post" grounded = true x = 10mm y = 0mm z = 0mm }
  pattern "Grid" #g1 {
    kind = "linear" source = "p1"
    count = 3 spacing = 50mm axis = [1, 0, 0]
    count2 = 2 spacing2 = 60mm axis2 = [0, 1, 0]
    skip = [2]
  }
}';
    final session = BlueprintAssemblySession();
    defer session.dispose();
    final ev = session.open(src, reg).unwrap();
    check(!ev.hasErrors(), "Pattern assembly opened cleanly");
    check(ev.resolved.length == 5, "2D grid (3x2) minus skip[2] = 5 occurrences");
    check(ev.occurrence("p1#2") == null, "Skipped index 2 omitted");
    near(ev.occurrence("p1#5")?.pose?.ox ?? -1.0, 110.0, "p1#5 X position");
    near(ev.occurrence("p1#5")?.pose?.oy ?? -1.0, 60.0, "p1#5 Y position");
    check(ev.billOfMaterials().length == 1, "Single BOM line");
    near(ev.billOfMaterials()[0].quantity, 5.0, "BOM quantity rolls up all pattern instances");

    // Add circular pattern and undo cleanly
    final circId = session.addPattern("circular", "p1", {
      id: "cpat",
      count: 4,
      centerMm: [0.0, 0.0, 0.0],
      axis: [0.0, 0.0, 1.0],
      totalAngleDeg: 360.0,
      rotateInstances: true
    }).unwrap();
    check(circId == "cpat", "addPattern returns id");
    check((session.evaluated()?.resolved?.length ?? 0) == 8, "Circular pattern adds 3 occurrences");
    check(session.undo().unwrap(), "Undo circular pattern");
    check((session.evaluated()?.resolved?.length ?? 0) == 5, "Undo restores 5 occurrences");
    check(session.removePattern("g1").unwrap(), "Remove linear pattern");
    check((session.evaluated()?.resolved?.length ?? 0) == 1, "Only seed remains after removing grid");
  }

  static function flexibleSubAssembliesAndMjcf():Void {
    final reg = ComponentRegistry(CadPartFormatProvider());
    reg.register(makeBox("w3.body", "Actuator Body", 40.0, 30.0, 20.0)).unwrap();
    reg.register(makeBox("w3.slide", "Actuator Carriage", 20.0, 30.0, 15.0)).unwrap();

    final actuatorSub =
      'assembly "Actuator" #w3_act {
  length_unit = "mm"
  use "body" { component = "w3.body" version = "1.0.0" }
  use "slide" { component = "w3.slide" version = "1.0.0" }
  component "Body" #abase { of = "body" grounded = true x = 0mm y = 0mm z = 0mm }
  component "Carriage" #acar { of = "slide" }
  mate "Stroke" #j_stroke {
    from = "abase.top" to = "acar.base" kind = "prismatic" axis = "x" min = 0mm max = 60mm value = 0mm
  }
}';
    ComponentAssembly.registerSubAssembly(reg, "w3.actuator", "1.0.0", actuatorSub, "Actuator").unwrap();

    final parentSrc =
      'assembly "Dual Actuators" #w3_dual {
  length_unit = "mm"
  use "act" { component = "w3.actuator" version = "1.0.0" }
  component "Actuator A" #a1 {
    of = "act" x = 0mm y = 0mm z = 0mm
    flexible = true
    joint_overrides = { j_stroke = 10mm }
  }
  component "Actuator B" #a2 {
    of = "act" x = 0mm y = 120mm z = 0mm
    flexible = true
    joint_overrides = { j_stroke = 45mm }
  }
}';
    final session = BlueprintAssemblySession();
    defer session.dispose();
    final ev = session.open(parentSrc, reg).unwrap();
    check(!ev.hasErrors(), "Flexible dual-actuator cell opened cleanly");

    final flexJoints = session.flexibleSubAssemblyJoints();
    check(flexJoints.length == 2, "Exposes 2 independent flexible sub-assembly joints");
    check(session.setFlexibleJointPreview("a1", "j_stroke", 22.0).isOk(), "Scrub a1 live");
    final afterScrub = session.evaluated() ?? throw Exception("Missing evaluated assembly");
    function carX(occId:String):Float {
      return switch afterScrub.blueprint(occId)?.body {
        case SubAssembly(children): (children.find(c -> c.id == "acar") ?? throw Exception("Missing acar")).pose.ox;
        default: -1.0;
      };
    }
    near(carX("a1"), 22.0, "a1 scrubbed to 22mm");
    near(carX("a2"), 45.0, "a2 stays independently at 45mm");

    check(session.commitFlexibleJointOverrides("a1").unwrap(), "Commit a1 joint override");
    check(session.source.contains("22"), "Committed override persisted in .assembly.hxon");

    // Verify MuJoCo MJCF articulation emits independent slide joints for both flexible instances
    final simModel = AssemblyArticulationCompiler.compile(session.evaluated() ?? ev, reg).unwrap();
    final prismaticJoints = [for (j in simModel.joints) if (j.kind == Prismatic) j];
    check(prismaticJoints.length == 2, "SimModel emits 2 independent Prismatic joints for flexible sub-assemblies");
    final mjcf = AssemblyMjcf.emit(simModel).unwrap();
    check(mjcf.contains('type="slide"'), "Emitted MJCF contains slide joints");
    check(AssemblyMjcf.validate(simModel, mjcf).isOk(), "Emitted MJCF passes structural validation");
  }

  public static function run():Void {
    failures = [];
    runIsolated("declarativePatternsInSession", declarativePatternsInSession);
    runIsolated("flexibleSubAssembliesAndMjcf", flexibleSubAssembliesAndMjcf);

    if (failures.length > 0) {
      throw 'AssemblyPatternTests failed (${failures.length}): ' + failures.join("; ");
    }
    println("AssemblyPatternTests passed");
  }
}
