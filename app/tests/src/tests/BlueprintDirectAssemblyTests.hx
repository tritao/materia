package tests;

import materia.cad.authoring.CadPartFormatProvider;
import app.core.ui.PerspectiveCamera;
import app.scene.EditorScene;
import materia.component.Blueprint;
import materia.component.Blueprint.BlueprintFeature;
import materia.component.Blueprint.BlueprintPort;
import materia.component.Blueprint.BlueprintPose;
import materia.component.ComponentDescriptor;
import materia.component.ComponentRegistry;
import materia.sim.blueprint.ui.BlueprintAssemblySession;
import materia.sim.blueprint.ui.BlueprintContextBar;
import materia.sim.blueprint.ui.BlueprintViewportHandles;
import std.expression.Value;

/**
 * Live constrained drag wired through the editor's `BlueprintViewportHandles`: begin, move, commit, cancel and couplings,
 * with no OCCT handle leaks. The session side of direct assembly is covered by `materia-sim-blueprint-tests`.
 */
class BlueprintDirectAssemblyTests {
  static var failures:Array<String> = [];

  static function check(cond:Bool, label:String):Void {
    if (!cond) {
      failures.push(label);
      println('  FAIL: $label');
    }
  }

  static function near(actual:Float, expected:Float, label:String, tol:Float = 1e-3):Void {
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
    runIsolated("liveConstrainedDragInViewportHandles", liveConstrainedDragInViewportHandles);

    if (failures.length > 0) {
      throw 'BlueprintDirectAssemblyTests failed (${failures.length}): ' + failures.join("; ");
    }
    println("BlueprintDirectAssemblyTests passed");
  }

  static function makeBoxComponent(id:String, label:String, sx:Float, sy:Float, sz:Float):ComponentDescriptor {
    return ComponentDescriptor({
      id: id,
      label: label,
      version: "1.0.0",
      sourceKind: Code
    }, [], [], (_inputs, _host) -> {
      final box = BlueprintFeature("body", "box", [
        "x" => Value.Number(sx, "length"),
        "y" => Value.Number(sy, "length"),
        "z" => Value.Number(sz, "length"),
        "centerX" => Value.Boolean(true),
        "centerY" => Value.Boolean(true),
        "centerZ" => Value.Boolean(false)
      ]);
      final ports = [
        BlueprintPort.datum("bottom", "cadkit.frame", BlueprintPose.fromEulerDeg(0.0, 0.0, 0.0, 0.0, 180.0, 0.0)),
        BlueprintPort.datum("top", "cadkit.frame", BlueprintPose.fromEulerDeg(0.0, 0.0, sz, 0.0, 0.0, 0.0)),
        BlueprintPort.datum("side_x", "cadkit.frame", BlueprintPose.fromEulerDeg(sx * 0.5, 0.0, sz * 0.5, 0.0, 90.0,
          0.0)),
        BlueprintPort.datum("side_y", "cadkit.frame", BlueprintPose.fromEulerDeg(0.0, sy * 0.5, sz * 0.5, 0.0, 90.0,
          90.0))
      ];
      Ok(Blueprint(id, "1.0.0", Blueprint.featuresBody([box]), ports, [], []));
    });
  }

  static function liveConstrainedDragInViewportHandles():Void {
    final reg = ComponentRegistry(CadPartFormatProvider());
    reg.register(makeBoxComponent("test.rail", "Rail", 300.0, 60.0, 20.0)).unwrap();
    reg.register(makeBoxComponent("test.car", "Carriage", 50.0, 50.0, 30.0)).unwrap();

    final asmSource = 'assembly "Constrained Drag Test" #cd0 {\n'
      + '  length_unit = "mm"\n'
      + '  use "rail" { component = "test.rail" version = "1.0.0" }\n'
      + '  use "car" { component = "test.car" version = "1.0.0" }\n'
      + '  component "Rail" #rail { of = "rail" x = 0mm y = 0mm z = 0mm grounded = true }\n'
      + '  component "Left Carriage" #car_l { of = "car" }\n'
      + '  component "Right Carriage" #car_r { of = "car" }\n'
      + '  mate "Left Slide" #j_left {\n'
      + '    from = "rail.top"\n'
      + '    to = "car_l.bottom"\n'
      + '    kind = "prismatic"\n'
      + '    axis = "x"\n'
      + '    align = "face_to_face"\n'
      + '    min = -100mm\n'
      + '    max = 100mm\n'
      + '    value = 0mm\n'
      + '  }\n'
      + '  mate "Right Slide" #j_right {\n'
      + '    from = "rail.top"\n'
      + '    to = "car_r.bottom"\n'
      + '    kind = "prismatic"\n'
      + '    axis = "x"\n'
      + '    align = "face_to_face"\n'
      + '    offset = [0mm, 60mm, 0mm]\n'
      + '    min = -100mm\n'
      + '    max = 100mm\n'
      + '    value = 0mm\n'
      + '  }\n'
      + '  couple "Mirror Sync" #cp_sync {\n'
      + '    driven = "j_right"\n'
      + '    driver = "j_left"\n'
      + '    ratio = -1.0\n'
      + '  }\n'
      + '}\n';

    final session = BlueprintAssemblySession();
    final scene = EditorScene();
    var handles:Null<BlueprintViewportHandles> = null;
    defer {
      handles?.dispose();
      session.dispose();
      scene.dispose();
    }
    session.open(asmSource, reg).unwrap();
    handles = BlueprintViewportHandles(session, scene, () -> true);
    final h = handles;

    final camera = PerspectiveCamera();
    camera.setTarget(0.0, 0.0, 0.035, 1.0);
    camera.setAngle(-Math.PI * 0.5, 0.25);
    final vpW = 1000.0;
    final vpH = 800.0;

    // Project center of #car_l (0, 0, 0.035m) and a +0.060m X target on screen.
    final pStart = camera.project(0.0, 0.0, 0.035, vpW, vpH) ?? throw "car_l failed to project";
    final pMoved = camera.project(0.060, 0.0, 0.035, vpW, vpH) ?? throw "target failed to project";
    final dx = pMoved.x - pStart.x;
    final dy = pMoved.y - pStart.y;

    final baselineCompile = session.compileCount;
    final baselineShapes = CadKit.resourceCountsGetChecked().get_shapeCount();
    final initialX = session.occurrence("car_l")?.pose?.ox ?? 0.0;

    // 1. Start constrained drag via BlueprintViewportHandles -> move live -> cancel (Escape)!
    check(h.beginConstrainedDragOn("car_l", camera, vpW, vpH, pStart.x, pStart.y),
      "BlueprintViewportHandles started live constrained drag on #car_l");
    check(h.isDraggingConstrained() && h.activeConstrainedDragOccurrence() == "car_l",
      "isDraggingConstrained() active for #car_l");
    check(session.constrainedDragActive, "session.constrainedDragActive is true");
    check(BlueprintContextBar.describe(session)?.constrainedDragActive == true,
      "BlueprintContextBar reports constrainedDragActive");

    h.move(dx * 0.5, dy * 0.5);
    h.move(dx, dy);

    final draggedX = session.occurrence("car_l")?.pose?.ox ?? 0.0;
    check(draggedX > initialX + 20.0,
      'Constrained drag moved #car_l along +X rail ($initialX -> $draggedX mm)');
    final liveRightX = session.occurrence("car_r")?.pose?.ox ?? 0.0;
    near(liveRightX, -draggedX,
      "Live constrained drag propagated block couple to #car_r in real time", 0.5);
    check(session.compileCount == baselineCompile,
      "Zero OCCT recompilations during 60fps constrained drag");
    check(CadKit.resourceCountsGetChecked().get_shapeCount() == baselineShapes,
      "Zero new OCCT shapes allocated during constrained drag");
    check(!session.isDirty && session.undoCount == 0,
      "Live constrained drag does not dirty file before commit");

    // Cancel via Escape (cancelDraft) -> restores exact pre-drag poses on both driver and coupled body!
    check(h.cancelDraft(), "cancelDraft() cancelled active constrained drag");
    check(!h.isDraggingConstrained() && !session.constrainedDragActive,
      "cancelDraft cleared constrained drag state");
    near(session.occurrence("car_l")?.pose?.ox ?? 0.0, initialX,
      "Cancel restored exact pre-drag pose on #car_l", 1e-4);
    near(session.occurrence("car_r")?.pose?.ox ?? 0.0, 0.0,
      "Cancel restored exact pre-drag pose on coupled #car_r", 1e-4);

    // 2. Drag again and COMMIT on release -> atomic undoable AST edit + couple propagation!
    check(h.beginConstrainedDragOn("car_l", camera, vpW, vpH, pStart.x, pStart.y),
      "Restarted constrained drag on #car_l");
    h.move(dx, dy);
    h.finish(true);
    check(!h.isDraggingConstrained() && !session.constrainedDragActive, "finish(true) ended constrained drag");
    check(session.isDirty && session.undoCount == 1,
      "Committed constrained drag recorded as ONE undoable AST edit");
    final committedX = session.occurrence("car_l")?.pose?.ox ?? 0.0;
    check(committedX > initialX + 20.0, 'Committed #car_l X persisted ($committedX mm)');
    final committedRightX = session.occurrence("car_r")?.pose?.ox ?? 0.0;
    near(committedRightX, -committedX,
      "Coupled #car_r mirrored #car_l via block couple (ratio = -1.0)", 0.5);

    // Undo restores exact pre-drag state; redo re-applies committed drag!
    check(session.undo().unwrap(), "undo constrained drag");
    near(session.occurrence("car_l")?.pose?.ox ?? 0.0, initialX, "undo restored #car_l X=0mm", 1e-3);
    near(session.occurrence("car_r")?.pose?.ox ?? 0.0, 0.0, "undo restored coupled #car_r X=0mm", 1e-3);
    check(session.redo().unwrap(), "redo constrained drag");
    near(session.occurrence("car_l")?.pose?.ox ?? 0.0, committedX, "redo restored #car_l X", 1e-3);
  }

}
