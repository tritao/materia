package tests;

import materia.cad.authoring.CadPartFormatProvider;
import app.EditorApp;
import app.core.ui.PerspectiveCamera;
import app.scene.EditorScene;
import materia.component.Blueprint;
import materia.component.Blueprint.BlueprintFacet;
import materia.component.Blueprint.BlueprintFeature;
import materia.component.Blueprint.BlueprintPort;
import materia.component.Blueprint.BlueprintPose;
import materia.component.ComponentDescriptor;
import materia.component.ComponentRegistry;
import materia.sim.blueprint.ui.BlueprintAssemblySession;
import materia.sim.blueprint.ui.BlueprintContextBar;
import materia.sim.blueprint.ui.BlueprintDragInterference.DragInterferenceKind;
import materia.sim.blueprint.ui.BlueprintMateTool.MateKindOption;
import materia.sim.blueprint.ui.BlueprintViewportHandles;
import std.expression.Value;
import std.fs.Files;

/**
 * Assembly editing through the desktop editor:
 * - Live interference / clearance feedback during constrained drag in `BlueprintViewportHandles`
 * - `assembly.mate-{planar,coaxial,parallel,perpendicular}` launching `BlueprintMateTool`
 * - Zero OCCT handle leaks across all tests
 * Declarative patterns and flexible sub-assemblies are covered by `materia-sim-blueprint-tests`.
 */
class AssemblyWave2Tests {
  static var failures:Array<String> = [];

  static function check(cond:Bool, label:String):Void {
    if (!cond) {
      failures.push(label);
      println('  FAIL: $label');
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

  static function liveDragInterferenceFeedback():Void {
    final reg = ComponentRegistry(CadPartFormatProvider());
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
    final editor = EditorApp(TestPaths.hostFonts(), directory + "/workspace.json");
    defer editor.dispose();

    final reg = ComponentRegistry(CadPartFormatProvider());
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
