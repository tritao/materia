package tests;

import app.Main.ReferenceEditorApp;
import app.core.ui.PerspectiveCamera;
import app.ui.EditorScene;
import componentkit.Blueprint;
import componentkit.Blueprint.BlueprintFacet;
import componentkit.Blueprint.BlueprintFeature;
import componentkit.Blueprint.BlueprintPort;
import componentkit.Blueprint.BlueprintPose;
import componentkit.ComponentDescriptor;
import componentkit.ComponentRegistry;
import projectkit.authoring.ComponentAssembly;
import simkit.assembly.AssemblyArticulationCompiler;
import simkit.assembly.AssemblyMjcf;
import simkit.blueprint.ui.BlueprintAssemblySession;
import simkit.blueprint.ui.BlueprintContextBar;
import simkit.blueprint.ui.BlueprintDragInterference.DragInterferenceKind;
import simkit.blueprint.ui.BlueprintMateTool.MateKindOption;
import simkit.blueprint.ui.BlueprintViewportHandles;
import std.expression.Value;
import std.fs.Files;

/**
 * Track W3 verification suite (#3 + #6):
 * - Declarative `block "pattern"` (linear, 2D grid, circular, mirror, skip, BOM roll-up, undo/redo)
 * - Flexible sub-assemblies (two independent instances, live joint scrubbing, commit, MuJoCo MJCF)
 * - Live interference / clearance feedback during 60fps constrained drag in `BlueprintViewportHandles`
 * - `assembly.mate-{planar,coaxial,parallel,perpendicular}` launching `BlueprintMateTool`
 * - Zero OCCT handle leaks across all tests
 */
class AssemblyWave2Tests {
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

  public static function run():Void {
    failures = [];
    runIsolated("declarativePatternsInSession", declarativePatternsInSession);
    runIsolated("flexibleSubAssembliesAndMjcf", flexibleSubAssembliesAndMjcf);
    runIsolated("liveDragInterferenceFeedback", liveDragInterferenceFeedback);
    runIsolated("mateCommandsLaunchBlueprintMateTool", mateCommandsLaunchBlueprintMateTool);

    if (failures.length > 0) {
      throw 'AssemblyWave2Tests failed (${failures.length}): ' + failures.join("; ");
    }
    println("AssemblyWave2Tests passed");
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
    final reg = ComponentRegistry();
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
    final reg = ComponentRegistry();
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

  static function liveDragInterferenceFeedback():Void {
    final reg = ComponentRegistry();
    reg.register(makeBox("w3.rail", "Wall", 40.0, 40.0, 40.0)).unwrap();
    reg.register(makeBox("w3.slider", "Slider", 40.0, 40.0, 40.0)).unwrap();

    final src =
      'assembly "Drag Interference" #w3_drag {
  length_unit = "mm"
  use "rail" { component = "w3.rail" version = "1.0.0" }
  use "slider" { component = "w3.slider" version = "1.0.0" }
  component "Wall" #wall { of = "rail" grounded = true x = 100mm y = 0mm z = 0mm }
  component "Slider" #slider { of = "slider" grounded = false x = 0mm y = 0mm z = 0mm }
}';
    final session = BlueprintAssemblySession();
    defer session.dispose();
    session.open(src, reg).unwrap();
    session.dragClearanceThresholdMm = 5.0;

    final scene = EditorScene([]);
    defer scene.dispose();
    final handles = BlueprintViewportHandles(session, scene, () -> true);
    defer handles.dispose();

    // Drag slider into clearance zone (gap = 2mm < 5mm threshold)
    check(session.beginConstrainedDrag("slider", 0.0, 0.0, 20.0).isOk(), "Begin constrained drag");
    check(session.updateConstrainedDrag(58.0, 0.0, 20.0).isOk(), "Move slider into clearance zone");
    check(session.dragInterferencePairs.length == 1, "Detects 1 clearance pair at 2mm gap");
    check(session.dragInterferencePairs[0].kind == DragInterferenceKind.Clearance, "Flags Clearance kind");
    check(session.integrityOverlay.dragClearanceCount == 1, "Overlay tracks clearance count");
    final clrHud = handles.jointClashHudStatus();
    check(clrHud != null && clrHud.clashing && clrHud.text.contains("Clearance"), "HUD shows clearance warning");

    // Drag slider into collision with wall (overlap = 20mm)
    check(session.updateConstrainedDrag(80.0, 0.0, 20.0).isOk(), "Move slider into collision");
    check(session.dragInterferencePairs.length == 1, "Detects 1 collision pair");
    check(session.dragInterferencePairs[0].kind == DragInterferenceKind.Collision, "Flags Collision kind");
    check(session.integrityOverlay.dragCollisionCount == 1, "Overlay tracks collision count");
    final colHud = handles.jointClashHudStatus();
    check(colHud != null && colHud.clashing && colHud.text.contains("Collision"), "HUD shows collision badge");
    final bar = BlueprintContextBar.describe(session);
    check(bar != null && bar.dragCollisionCount == 1, "Context bar reports dragCollisionCount=1");

    // Cancel clears live drag highlights cleanly
    session.cancelConstrainedDrag();
    check(session.dragInterferencePairs.length == 0, "Cancel clears dragInterferencePairs");
    check(session.integrityOverlay.dragCollisionCount == 0 && session.integrityOverlay.dragClearanceCount == 0,
      "Cancel clears overlay drag interference counters");
    _ = PerspectiveCamera();
  }

  static function mateCommandsLaunchBlueprintMateTool():Void {
    final directory = "build/assembly-wave2-tests";
    Files.createDirectory(directory).unwrap();
    final editor = ReferenceEditorApp(TestPaths.hostFonts(), directory + "/workspace.json");
    defer editor.dispose();

    final reg = ComponentRegistry();
    reg.register(makeBox("w3.b", "Block", 40.0, 40.0, 20.0)).unwrap();
    final src =
      'assembly "Mate Commands" #w3_mates {
  length_unit = "mm"
  use "b" { component = "w3.b" version = "1.0.0" }
  component "A" #a { of = "b" grounded = true x = 0mm y = 0mm z = 0mm }
  component "B" #b { of = "b" x = 60mm y = 0mm z = 0mm }
}';
    final bp = BlueprintAssemblySession();
    defer bp.dispose();
    bp.open(src, reg).unwrap();
    editor.session.extensions.set(BlueprintAssemblySession.DOC_KEY, bp);

    final cases = [
      {id: "assembly.mate-planar", expected: MateKindOption.Planar},
      {id: "assembly.mate-coaxial", expected: MateKindOption.Coaxial},
      {id: "assembly.mate-parallel", expected: MateKindOption.Parallel},
      {id: "assembly.mate-perpendicular", expected: MateKindOption.Perpendicular}
    ];
    for (c in cases) {
      bp.mateTool.cancel();
      check(editor.commands.execute(c.id), 'Executed ${c.id}');
      check(bp.mateTool.active && bp.mateTool.selectedKind == c.expected,
        '${c.id} activates BlueprintMateTool with ${c.expected}');
    }
    bp.mateTool.cancel();
    editor.session.extensions.remove(BlueprintAssemblySession.DOC_KEY);
  }
}
