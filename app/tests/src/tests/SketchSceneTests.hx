package tests;

import app.Present;
import materia.cad.ui.SceneCadAdapter;
import app.core.ui.PerspectiveCamera;
import app.core.ui.PerspectiveCamera.PerspectivePlanePoint;
import app.core.ui.PerspectiveCamera.PerspectiveScreenPoint;
import app.scene.EditorScene;
import app.scene.EditorScene.EditorSceneObject;
import app.viewport.EditorPerspectiveViewport;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.edit.SketchAnnotation;
import materia.cad.sketch.edit.SketchEditor;
import materia.cad.sketch.edit.SketchSpace;
import materia.cad.ui.SketchViewportInput;
import materia.cad.ui.SketchViewportInput.SketchViewportPoint;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;

/** The sketch tools of `materia.cad.sketch.edit` as the editor scene exposes them: scripted pointer and key events on an active draft. */
class SketchSceneTests {
  static function check(condition:Bool, message:String):Void if (!condition) throw message;

  public static function main():Int {
    try {
      run();
      println("Sketch scene tests passed");
      return 0;
    } catch (error:Exception) {
      println('Sketch scene tests failed: $error');
      return 1;
    }
  }

  static function click(scene:EditorScene, x:Float, y:Float, clicks:Int = 1):Void {
    SceneCadAdapter.of(scene).sketchPointer(0, x, y, 0.05, false, false, clicks);
    SceneCadAdapter.of(scene).sketchPointer(2, x, y, 0.05, false, false, clicks);
  }

  /** A camera transition glides from one state to another and arrives exactly, the yaw taking the short way round. */
  static function transition():Void {
    final camera = PerspectiveCamera();
    camera.setAngle(3.0, 0.5);
    camera.setTarget(1.0, 0.0, 0.0, camera.distance);
    final goal = camera.state();
    goal[3] = -3.0;
    goal[0] = 5.0;
    camera.transitionTo(goal, 1.0, 10.0);
    check(camera.animating(), "a transition is under way");
    check(camera.advance(10.5) && camera.state()[0] > 1.0 && camera.state()[0] < 5.0, "halfway it is between");
    // 3.0 -> -3.0 is a turn of 0.28 rad the short way (through pi), not 6 rad back through zero.
    check(Math.abs(camera.state()[3] - 3.0) > 0.0 && camera.state()[3] > 3.0, "the yaw goes the short way round");
    check(!camera.advance(11.0) && !camera.animating(), "it ends");
    final end = camera.state();
    check(Math.abs(end[0] - 5.0) < 1e-9 && Math.abs(Math.sin(end[3]) - Math.sin(-3.0)) < 1e-9
      && Math.abs(Math.cos(end[3]) - Math.cos(-3.0)) < 1e-9, "it arrives at the goal");
  }

  /** The orthographic camera keeps the framing, projects without foreshortening, and its pick rays are parallel and agree with the projection. */
  static function orthographic():Void {
    final camera = PerspectiveCamera();
    camera.setAngle(-Math.PI / 2, 1.5);
    final perspective:PerspectiveScreenPoint = Present.of(camera.project(1.0, 2.0, 0.0, 800, 600));
    camera.setOrthographic(true);
    final flat:PerspectiveScreenPoint = Present.of(camera.project(1.0, 2.0, 0.0, 800, 600));
    check(Math.abs(perspective.x - flat.x) < 6.0 && Math.abs(perspective.y - flat.y) < 6.0,
      "at the focus plane the framing is the same in both projections");
    final back = camera.viewDirection();
    final nearPt:PerspectiveScreenPoint = Present.of(camera.project(1.0 + back[0], 2.0 + back[1], back[2], 800, 600));
    final farPt:PerspectiveScreenPoint = Present.of(camera.project(1.0 - back[0], 2.0 - back[1], -back[2], 800, 600));
    check(Math.abs(nearPt.x - farPt.x) < 1e-6 && Math.abs(nearPt.y - farPt.y) < 1e-6,
      "moving along the view direction does not change the screen position");
    final ray = camera.screenRay(flat.x, flat.y, 800, 600);
    final other = camera.screenRay(100, 100, 800, 600);
    check(Math.abs(ray.directionX - other.directionX) < 1e-9 && Math.abs(ray.directionZ - other.directionZ) < 1e-9,
      "the rays are parallel");
    final hit:PerspectivePlanePoint = Present.of(camera.intersectPlaneZ(flat.x, flat.y, 800, 600, 0.0));
    check(Math.abs(hit.x - 1.0) < 1e-3 && Math.abs(hit.y - 2.0) < 1e-3, "a pixel picks the point that projects to it");
  }

  /** Constraints are laid out for display: glyphs for geometric ones, measure lines and a value for dimensions. */
  static function annotations(scene:EditorScene):Void {
    final editor:SketchEditor = Present.of(SceneCadAdapter.of(scene).sketchEditor());
    var circle:Null<String> = null;
    var line:Null<String> = null;
    for (entity in Present.of(SceneCadAdapter.of(scene).sketchDraftSnapshot()).entities()) {
      if (entity.kind == "circle") circle = entity.id;
      if (entity.kind == "line" && line == null) line = entity.id;
    }
    check(circle != null && line != null, "the draft has a circle and a line");
    final before = SceneCadAdapter.of(scene).sketchAnnotations(0.1).length;
    final radiusId = "test-radius";
    final lengthId = "test-horizontal";
    check(editor.apply("test dimensions", sketch -> {
      sketch.addConstraint(SketchConstraint.radius(radiusId, Present.of(circle), 5.0));
      sketch.addConstraint(SketchConstraint.horizontal(lengthId, Present.of(line)));
    }).ok, "constraints can be added");
    final found = SceneCadAdapter.of(scene).sketchAnnotations(0.1);
    check(found.length == before + 2, "each constraint is annotated: " + before + " -> " + found.length);
    var radius:Null<SketchAnnotation> = null;
    var horizontal:Null<SketchAnnotation> = null;
    for (item in found) {
      if (item.constraintId == radiusId) radius = item;
      if (item.constraintId == lengthId) horizontal = item;
    }
    check(radius != null && radius.dimension && radius.label == "5" && radius.lines.length >= 4,
      "a radius shows its value and a leader");
    check(horizontal != null && !horizontal.dimension && horizontal.glyph == "H",
      "a horizontal constraint shows a glyph");
    // Clicking a glyph or label selects its constraint; dragging a dimension's label moves it (a view setting: the sketch is not changed).
    check(SceneCadAdapter.of(scene).sketchSelectConstraint(radiusId)
      && SceneCadAdapter.of(scene).sketchSelectedConstraints().join(",") == radiusId,
      "a constraint can be selected by its label");
    final labelBefore = found.filter(item -> item.constraintId == radiusId)[0];
    final constraintCount = Present.of(SceneCadAdapter.of(scene).sketchDraftSnapshot()).constraints().length;
    SceneCadAdapter.of(scene).sketchSetLabelOffset(radiusId, 3.0, -2.0);
    final after = SceneCadAdapter.of(scene).sketchAnnotations(0.1).filter(item -> item.constraintId == radiusId)[0];
    check(Math.abs(after.x - labelBefore.x - 3.0) < 1e-9 && Math.abs(after.y - labelBefore.y + 2.0) < 1e-9,
      "the label follows its offset");
    check(Present.of(SceneCadAdapter.of(scene).sketchDraftSnapshot()).constraints().length == constraintCount,
      "moving a label does not change the sketch");
    SceneCadAdapter.of(scene).sketchSetLabelOffset(radiusId, 0.0, 0.0);

    // A double click on a label types over its value in place: the first key replaces the text, Enter sets it, Escape drops it.
    check(SceneCadAdapter.of(scene).sketchBeginDimensionEdit(radiusId)
      && SceneCadAdapter.of(scene).sketchEditingDimension() == radiusId
      && SceneCadAdapter.of(scene).sketchDimensionText() == "5", "editing a dimension starts from its value");
    check(SceneCadAdapter.of(scene).sketchKey("1") && SceneCadAdapter.of(scene).sketchKey("2")
      && SceneCadAdapter.of(scene).sketchDimensionText() == "12",
      "typing replaces the value");
    final toolBefore = SceneCadAdapter.of(scene).sketchToolName();
    check(SceneCadAdapter.of(scene).sketchKey("l") && SceneCadAdapter.of(scene).sketchEditingDimension() == radiusId
      && SceneCadAdapter.of(scene).sketchToolName() == toolBefore,
      "tool letters do not fire while typing a number");
    check(SceneCadAdapter.of(scene).sketchKey("Enter") && SceneCadAdapter.of(scene).sketchEditingDimension() == null,
      "Enter sets the value and ends the edit");
    var edited:Null<SketchAnnotation> = null;
    for (item in SceneCadAdapter.of(scene).sketchAnnotations(0.1)) {
      if (item.constraintId == radiusId) edited = item;
    }
    check(edited != null && edited.label == "12", "the radius is now 12");
    check(SceneCadAdapter.of(scene).sketchBeginDimensionEdit(radiusId) && SceneCadAdapter.of(scene).sketchKey("0")
      && SceneCadAdapter.of(scene).sketchKey("Enter")
      && SceneCadAdapter.of(scene).sketchEditingDimension() == radiusId
      && SceneCadAdapter.of(scene).sketchDimensionError() != "",
      "a value that does not fit stays in the field with the reason");
    check(SceneCadAdapter.of(scene).sketchKey("Escape") && SceneCadAdapter.of(scene).sketchEditingDimension() == null,
      "Escape drops the edit");
    check(!SceneCadAdapter.of(scene).sketchBeginDimensionEdit(lengthId), "a geometric constraint has no value to edit");

    // While a line is being drawn, numbers type into its heads-up fields.
    check(SceneCadAdapter.of(scene).sketchSetTool("tool:line"), "the line tool");
    SceneCadAdapter.of(scene).sketchPointer(0, 100, 100, 0.05);
    SceneCadAdapter.of(scene).sketchPointer(2, 100, 100, 0.05);
    SceneCadAdapter.of(scene).sketchPointer(1, 110, 100, 0.05);
    check(SceneCadAdapter.of(scene).sketchHudFields().length > 0, "a line in progress shows heads-up fields");
    check(SceneCadAdapter.of(scene).sketchKey("7")
      && SceneCadAdapter.of(scene).sketchHudFields()[SceneCadAdapter.of(scene).sketchHudFocus()].typed == "7",
      "numbers type into the focused field");
    check(SceneCadAdapter.of(scene).sketchKey("Backspace")
      && SceneCadAdapter.of(scene).sketchHudFields()[SceneCadAdapter.of(scene).sketchHudFocus()].typed == "",
      "Backspace deletes");
    SceneCadAdapter.of(scene).sketchKey("Escape");
    SceneCadAdapter.of(scene).sketchKey("Escape");

    final wide = SceneCadAdapter.of(scene).sketchAnnotations(1.0);
    var nearAnn:Null<SketchAnnotation> = null;
    var farAnn:Null<SketchAnnotation> = null;
    for (item in found) {
      if (item.constraintId == radiusId) nearAnn = item;
    }
    for (item in wide) {
      if (item.constraintId == radiusId) farAnn = item;
    }
    check(nearAnn != null && farAnn != null
      && Math.abs(farAnn.x - farAnn.lines[0]) > Math.abs(nearAnn.x - nearAnn.lines[0]),
      "offsets scale with the pixel size, so a dimension keeps its size on screen");
  }

  static function kinds(scene:EditorScene):String {
    final snapshot = SceneCadAdapter.of(scene).sketchDraftSnapshot();
    if (snapshot == null) return "";
    return [for (entity in snapshot.entities()) entity.kind].join(",");
  }

  static function near(actual:Float, expected:Float, message:String, tolerance:Float = 1e-6):Void
    check(Math.abs(actual - expected) <= tolerance, message + " (expected " + expected + ", got " + actual + ")");

  /** The sketch's place in the scene: millimetres to metres through the part's own placement. */
  static function space(scene:EditorScene):Void {
    final found = SceneCadAdapter.of(scene).sketchSpace();
    check(found != null, "an active sketch has a space");
    final space:SketchSpace = Present.of(found);
    final part:EditorSceneObject = Present.of(scene.object(scene.selectedId));
    final origin = space.toWorld(0, 0);
    near(origin.x, part.x, "the sketch origin is the part's position (x)");
    near(origin.y, part.y, "the sketch origin is the part's position (y)");
    near(origin.z, part.z, "the sketch origin is the part's position (z)");
    final along = space.toWorld(1000, 0);
    near(along.subtract(origin).length(), 1.0, "1000 mm of sketch is one metre in the scene");
    // The viewport's round trip: a screen point to the sketch and back to the same screen point.
    final camera = PerspectiveCamera();
    final picked = SketchViewportInput.toSketch(space, camera, 400, 300, 800, 600);
    check(picked != null && picked.pixel > 0, "the view ray meets the sketch plane, with a pixel size");
    final at:SketchViewportPoint = Present.of(picked);
    final world = space.toWorld(at.x, at.y);
    final projected = camera.project(world.x, world.y, world.z, 800, 600);
    check(projected != null, "the sketch point projects");
    final back:PerspectiveScreenPoint = Present.of(projected);
    near(back.x, 400, "the sketch point lands where it was picked (x)", 1e-3);
    near(back.y, 300, "the sketch point lands where it was picked (y)", 1e-3);
    final neighbour = SketchViewportInput.toSketch(space, camera, 401, 300, 800, 600);
    check(neighbour != null, "a neighbouring pixel meets the plane too");
    final one:SketchViewportPoint = Present.of(neighbour);
    final across = Math.sqrt((one.x - at.x) * (one.x - at.x) + (one.y - at.y) * (one.y - at.y));
    check(at.pixel >= across - 1e-9 && across > 0,
      "pixel size covers the distance one pixel does along the plane: " + across + " vs " + at.pixel);
    // Looking at the plane: straight along its normal, so a pixel is the same size across as it is down.
    final normal = space.worldNormal();
    camera.setTarget(origin.x, origin.y, origin.z, camera.distance);
    camera.lookAlong(-normal.x, -normal.y, -normal.z);
    final direction = camera.viewDirection();
    check(direction[0] * normal.x + direction[1] * normal.y + direction[2] * normal.z > 0.999999,
      "the camera faces the plane");
    final middle = SketchViewportInput.toSketch(space, camera, 400, 300, 800, 600);
    final right = SketchViewportInput.toSketch(space, camera, 410, 300, 800, 600);
    final down = SketchViewportInput.toSketch(space, camera, 400, 310, 800, 600);
    check(middle != null && right != null && down != null, "the plane is in view");
    final m:SketchViewportPoint = Present.of(middle);
    final r:SketchViewportPoint = Present.of(right);
    final d:SketchViewportPoint = Present.of(down);
    final faceOn = Math.sqrt((r.x - m.x) * (r.x - m.x) + (r.y - m.y) * (r.y - m.y));
    final below = Math.sqrt((d.x - m.x) * (d.x - m.x) + (d.y - m.y) * (d.y - m.y));
    near(faceOn, below, "face on, a pixel is as big across as down", 1e-3 * faceOn);
    near(m.x, 0, "the view stays centred on the sketch origin (x)", 1e-3);
    near(m.y, 0, "the view stays centred on the sketch origin (y)", 1e-3);
    // Key names for the sketch scope.
    check(SketchViewportInput.keyName(UiKey.L, UiModifier.empty()) == "l"
      && SketchViewportInput.keyName(UiKey.L, UiModifier.Shift) == "L", "letters");
    check(SketchViewportInput.keyName(UiKey.Escape, UiModifier.empty()) == "Escape"
      && SketchViewportInput.keyName(UiKey.Enter, UiModifier.empty()) == "Enter", "named keys");
    check(SketchViewportInput.keyName(UiKey.Z, UiModifier.Control) == "ctrl+z"
      && SketchViewportInput.keyName(UiKey.Z, UiModifier.Control | UiModifier.Shift) == "ctrl+shift+z", "with Control");
    check(SketchViewportInput.keyName(UiKey.F5, UiModifier.empty()) == null, "keys the sketch does not use");
  }

  /** Hover highlight, the snapping grid and the grid spacing the viewport draws. */
  static function hoverAndGrid(scene:EditorScene):Void {
    final first = Present.of(SceneCadAdapter.of(scene).sketchDraftSnapshot()).entities()[0];
    check(first.kind == "line", "the first thing drawn is the line along the x axis");
    SceneCadAdapter.of(scene).sketchPointer(1, 5, 0.01, 0.05);
    final hovered = [for (curve in SceneCadAdapter.of(scene).sketchOverlay(0.01)) if (curve.hovered) curve.entityId];
    check(hovered.length == 1 && hovered[0] == first.id, "the line under the pointer is highlighted: " + hovered);
    SceneCadAdapter.of(scene).sketchPointer(1, 5, 7, 0.05);
    check([for (curve in SceneCadAdapter.of(scene).sketchOverlay(0.01)) if (curve.hovered) curve].length == 0,
      "and nothing is highlighted away from it");
    final editor:SketchEditor = Present.of(SceneCadAdapter.of(scene).sketchEditor());
    SceneCadAdapter.of(scene).sketchSetGrid(true, 0.1);
    check(editor.gridStep == 100, "a 0.1 m grid is 100 mm in a millimetre sketch: " + editor.gridStep);
    SceneCadAdapter.of(scene).sketchSetGrid(false, 0.1);
    check(editor.gridStep == 0, "grid snapping can be off");
    // Moving the pointer must not rebuild the draft's geometry or the inspector.
    SceneCadAdapter.of(scene).sketchKey("s");
    SceneCadAdapter.of(scene).sketchPointer(1, 5, 7, 0.05);
    var drafts = SceneCadAdapter.of(scene).sketchRevision();
    var selections = scene.selectionRevision;
    var previews = SceneCadAdapter.of(scene).sketchPreviewRevision();
    for (step in 0...20) SceneCadAdapter.of(scene).sketchPointer(1, 5 + step * 0.01, 7, 0.05);
    check(SceneCadAdapter.of(scene).sketchRevision() == drafts && scene.selectionRevision == selections,
      "idle moves leave the draft and the inspector alone");
    SceneCadAdapter.of(scene).sketchKey("l");
    SceneCadAdapter.of(scene).sketchPointer(0, 40, 40, 0.05);
    SceneCadAdapter.of(scene).sketchPointer(2, 40, 40, 0.05);
    drafts = SceneCadAdapter.of(scene).sketchRevision();
    selections = scene.selectionRevision;
    previews = SceneCadAdapter.of(scene).sketchPreviewRevision();
    SceneCadAdapter.of(scene).sketchPointer(1, 45, 40, 0.05);
    SceneCadAdapter.of(scene).sketchPointer(1, 50, 41, 0.05);
    check(SceneCadAdapter.of(scene).sketchPreviewRevision() > previews,
      "a rubber band that moves repaints the viewport");
    check(SceneCadAdapter.of(scene).sketchRevision() == drafts && scene.selectionRevision == selections,
      "and only the viewport");
    SceneCadAdapter.of(scene).sketchKey("Escape");
    SceneCadAdapter.of(scene).sketchKey("s");
    near(EditorPerspectiveViewport.gridSpacing(0.001), 0.1, "grid spacing for a fine pixel");
    near(EditorPerspectiveViewport.gridSpacing(0.05), 5, "grid spacing for a 0.05 pixel");
    near(EditorPerspectiveViewport.gridSpacing(0.2), 20, "grid spacing for a 0.2 pixel");
    near(EditorPerspectiveViewport.gridSpacing(1.0), 100, "grid spacing for a 1.0 pixel");
  }

  /** What the viewport draws: every curve as a polyline, with its state. */
  static function overlay(scene:EditorScene):Void {
    final curves = SceneCadAdapter.of(scene).sketchOverlay(0.01);
    check(curves.length == Present.of(SceneCadAdapter.of(scene).sketchDraftSnapshot()).entities().length,
      "a polyline for every entity");
    final circles = [for (curve in curves) if (curve.points.length > 40) curve];
    check(circles.length >= 1, "curved entities are tessellated finely");
    check(SceneCadAdapter.of(scene).sketchOverlay(0.01) == curves, "the overlay is cached until the draft changes");
    SceneCadAdapter.of(scene).sketchKey("s");
    check(SceneCadAdapter.of(scene).sketchToolName() == "select", "S picks the select tool");
    final first = Present.of(SceneCadAdapter.of(scene).sketchDraftSnapshot()).entities()[0];
    final editor:SketchEditor = Present.of(SceneCadAdapter.of(scene).sketchEditor());
    editor.selection.selectEntity(first.id);
    SceneCadAdapter.of(scene).sketchPointer(1, 0, 0, 0.05);
    check(SceneCadAdapter.of(scene).sketchOverlay(0.01) != curves, "a change rebuilds it");
  }

  /** The controller works without a scene, CAD session or source document. */
  static function independentDraft():Void {
    var refreshes = 0;
    final controller = materia.cad.ui.SketchEditController(() -> {
      refreshes++;
    });
    defer controller.close();
    final source = materia.cad.sketch.ConstrainedSketch(materia.cad.modeling.Plane.XY(), "cm");
    final draft = materia.cad.ui.SketchDraft(source);
    var placement = SketchSpace(source.plane, source.units);
    controller.open(draft, () -> placement);
    check(controller.editor() == draft.editor && controller.space() == placement, "attached draft and space");
    placement = SketchSpace(source.plane, source.units, materia.cad.modeling.Vector(2, 0, 0));
    check(controller.space() == placement, "placement tracks its owner");
    controller.setGrid(true, 0.01);
    check(draft.editor.gridStep == 1, "grid uses supplied sketch units");
    check(controller.setTool("tool:circle"), "choose shared circle tool");
    for (x in [0.0, 5.0]) {
      controller.pointer(0, x, 0, 0.01);
      controller.pointer(2, x, 0, 0.01);
    }
    check(controller.canApply() && controller.overlay(0.01).length == 1 && refreshes > 0, "solved circle overlay");
    check(source.entities().length == 0 && controller.undo() && controller.overlay(0.01).length == 0,
      "undo stays inside the draft");
    check(controller.redo() && controller.canApply(), "redo restores a closed profile");
    controller.pointer(1, 5, 0, 0.01);
    controller.setLabelOffset("width", 2, 3);
    controller.close();
    check(!draft.active && controller.editor() == null && controller.space() == null && !controller.undo(),
      "closing releases the draft");
    final next = materia.cad.ui.SketchDraft(source, true);
    controller.open(next, () -> placement);
    check(controller.overlay(0.01).length == 0 && controller.labelOffset("width")[0] == 0
      && controller.hoverId == null && !controller.redo(), "fresh draft has no previous tool state");
    check(!controller.setTool("tool:nonexistent") && !controller.key("z") && !controller.key("ctrl+v"),
      "unsupported tools stay unavailable through shortcuts");
    check(controller.setTool("tool:spline") && controller.toolName() == "spline",
      "spline tool is unlocked on placed HXON sketches");
    function click(x:Float, y:Float):Void {
      controller.pointer(0, x, y, 0.01);
      controller.pointer(2, x, y, 0.01);
    }
    check(controller.setTool("tool:guide"), "guide on placed sketch");
    click(-4, -0.8);
    click(-3, 0);
    check(controller.setTool("tool:circle"), "circle on placed sketch");
    click(-3, 0);
    click(-2.6, 0);
    check(controller.setTool("tool:move"), "move on placed sketch");
    controller.pointer(0, -3.5, -0.4, 0.01, true);
    controller.pointer(1, -3.2, 0, 0.01);
    controller.pointer(2, -3.2, 0, 0.01);
    check(controller.beginDimensionEdit("radius0") && controller.key("0") && controller.key(".")
      && controller.key("3") && controller.key("Enter"), "dimension on placed sketch");
    final pose = controller.solution() ?? throw "missing placed solution";
    final at = controller.space() ?? throw "missing placement";
    final center = at.toWorld(pose.x("p1"), pose.y("p1"));
    near(center.x, 1.973, "translated center in metres");
    near(center.y, 0.004, "translated ordinate in metres");
    near(pose.radius("circle0"), 0.3, "radius in centimetres");
  }

  /** The same conflict is repairable in either owner. A source-backed draft protects its original distance. */
  static function repairDraft(profilesOnly:Bool):Void {
    final sketch = materia.cad.sketch.ConstrainedSketch();
    sketch.addPoint(materia.cad.sketch.SketchPoint("a", 0, 0));
    sketch.addPoint(materia.cad.sketch.SketchPoint("b", 5, 0));
    sketch.addEntity(materia.cad.sketch.SketchEntity.line("edge", "a", "b"));
    sketch.addConstraint(SketchConstraint.fixed("origin", "a"));
    sketch.addConstraint(SketchConstraint.distance("five", "a", "b", 5));
    final draft = materia.cad.ui.SketchDraft(sketch, profilesOnly);
    final controller = materia.cad.ui.SketchEditController(() -> {});
    defer controller.close();
    controller.open(draft, () -> SketchSpace(sketch.plane));
    final editor = draft.editor;
    check(editor.diagnostic()?.degreesOfFreedom == 1, "one free rotation");
    editor.selection.selectEntity("edge");
    check(controller.command("constrain", "horizontal") && editor.diagnostic()?.degreesOfFreedom == 0,
      "horizontal locks rotation");
    check(controller.annotations(0.1).find(a -> a.glyph == "H") != null, "horizontal constraint glyph");
    editor.edit("Conflict", s -> {
      s.addConstraint(SketchConstraint.distance("six", "a", "b", 6));
    });
    check(controller.command("select-culprits") && editor.selection.hasConstraint("five")
      && editor.selection.hasConstraint("six"), "show conflicting dimensions");
    check(controller.command("resolve") && editor.diagnostic()?.status == "fully-constrained", "resolve conflict");
    if (profilesOnly) check(editor.peek().constraints().find(c -> c.id == "five") != null, "keep authored dimension");
    check(controller.undo() && editor.diagnostic()?.status == "conflicting" && controller.redo(), "repair history");
  }

  static function placedCadDraft():Void {
    final scene = EditorScene([]);
    defer scene.dispose();
    check(SceneCadAdapter.of(scene).createCadPart(), "create placed part");
    final id = scene.selectedId;
    scene.setPositionXY(id, 2, 1);
    check(SceneCadAdapter.of(scene).createSketch() && SceneCadAdapter.of(scene).sketchSetTool("tool:guide"),
      "start placed guide");
    click(scene, -40, -8);
    click(scene, -30, 0);
    check(SceneCadAdapter.of(scene).sketchSetTool("tool:circle"), "attach placed circle");
    click(scene, -30, 0);
    click(scene, -26, 0);
    final editor = SceneCadAdapter.of(scene).sketchEditor() ?? throw "missing placed editor";
    check(editor.apply("Radius", sketch -> {
      sketch.addConstraint(SketchConstraint.radius("pin", "circle0", 4));
    }).ok, "drive CAD circle radius");
    check(SceneCadAdapter.of(scene).sketchSetTool("tool:move"), "move placed guide");
    SceneCadAdapter.of(scene).sketchPointer(0, -35, -4, 0.05, true);
    SceneCadAdapter.of(scene).sketchPointer(1, -32, 0, 0.05);
    SceneCadAdapter.of(scene).sketchPointer(2, -32, 0, 0.05);
    check(SceneCadAdapter.of(scene).sketchBeginDimensionEdit("pin") && SceneCadAdapter.of(scene).sketchKey("3")
      && SceneCadAdapter.of(scene).sketchKey("Enter"),
      "edit CAD dimension");
    final at = SceneCadAdapter.of(scene).sketchSpace() ?? throw "missing CAD placement";
    final pose = SceneCadAdapter.of(scene).sketchDraftSolution() ?? throw "missing CAD pose";
    final center = at.toWorld(pose.x("p1"), pose.y("p1"));
    near(center.x, 1.973, "CAD world x");
    near(center.y, 1.004, "CAD world y");
    check(SceneCadAdapter.of(scene).applySelectedSketchEdit(), "apply placed draft");
    final loaded = EditorScene(app.persistence.SceneCodec.decode(app.persistence.SceneCodec.encode(scene, null, null,
      BuiltinSceneValidators.all()),
      BuiltinSceneValidators.all()));
    defer loaded.dispose();
    final feature =
      cast(SceneCadAdapter.of(loaded).cadSession(id).document.featureAt(0),
      materia.cad.parametric.features.ConstrainedSketchFeature);
    final saved = feature.solvedSketch() ?? throw "missing CAD solution";
    near(saved.x("p1"), -27, "reopened CAD local x");
    near(saved.y("p1"), 4, "reopened CAD local y");
    near(saved.radius("circle0"), 3, "reopened CAD radius");
  }

  static function run():Void {
    independentDraft();
    placedCadDraft();
    repairDraft(false);
    repairDraft(true);
    final scene = EditorScene([]);
    defer scene.dispose();
    check(!SceneCadAdapter.of(scene).sketchSetTool("tool:line") && SceneCadAdapter.of(scene).sketchEditor() == null
      && SceneCadAdapter.of(scene).sketchToolName() == null,
      "no tools outside sketch edit");
    check(SceneCadAdapter.of(scene).createCadPart() && SceneCadAdapter.of(scene).createSketch(), "start a sketch");
    check(SceneCadAdapter.of(scene).sketchToolName() == "select",
      "the select tool is active first: " + SceneCadAdapter.of(scene).sketchToolName());
    final revision = SceneCadAdapter.of(scene).sketchRevision();

    // A line: pick the tool by its key, click twice, finish with Escape.
    check(SceneCadAdapter.of(scene).sketchKey("l") && SceneCadAdapter.of(scene).sketchToolName() == "line",
      "L picks the line tool");
    click(scene, 0, 0);
    click(scene, 10, 0);
    check(SceneCadAdapter.of(scene).sketchKey("Escape"), "Escape ends the chain");
    check(kinds(scene) == "line", "a line was drawn: " + kinds(scene));
    check(SceneCadAdapter.of(scene).sketchRevision() > revision,
      "drawing bumps the draft revision, so the viewport repaints");
    check(SceneCadAdapter.of(scene).sketchPreview() != null, "tools have a preview");

    // A circle and a rectangle.
    check(SceneCadAdapter.of(scene).sketchSetTool("tool:circle")
      && SceneCadAdapter.of(scene).sketchToolName() == "circle",
      "the circle tool by action");
    click(scene, 20, 20);
    click(scene, 25, 20);
    check(kinds(scene) == "line,circle", "a circle was added: " + kinds(scene));
    check(SceneCadAdapter.of(scene).sketchKey("r") && SceneCadAdapter.of(scene).sketchToolName() == "rectangle",
      "R picks the rectangle tool");
    click(scene, 30, 0);
    click(scene, 40, 8);
    check(kinds(scene).split("line").length == 6, "a rectangle adds four lines: " + kinds(scene));

    // The new curve kinds draw too.
    check(SceneCadAdapter.of(scene).sketchKey("n") && SceneCadAdapter.of(scene).sketchToolName() == "ellipse",
      "N picks the ellipse tool");
    click(scene, -20, 0);
    click(scene, -14, 0);
    click(scene, -17, 2);
    check(kinds(scene).contains("ellipse"), "an ellipse was drawn: " + kinds(scene));
    check(SceneCadAdapter.of(scene).sketchKey("u") && SceneCadAdapter.of(scene).sketchToolName() == "spline",
      "U picks the spline tool");
    click(scene, -20, 10);
    click(scene, -16, 14);
    click(scene, -12, 14);
    click(scene, -8, 10);
    check(SceneCadAdapter.of(scene).sketchKey("Enter"), "Enter finishes the spline");
    check(kinds(scene).contains("spline"), "a spline was drawn: " + kinds(scene));

    // History is the draft's own: undo walks the drawing back, redo returns it.
    final count = Present.of(SceneCadAdapter.of(scene).sketchDraftSnapshot()).entities().length;
    check(SceneCadAdapter.of(scene).sketchUndo()
      && Present.of(SceneCadAdapter.of(scene).sketchDraftSnapshot()).entities().length < count,
      "undo removes the spline");
    check(SceneCadAdapter.of(scene).sketchRedo()
      && Present.of(SceneCadAdapter.of(scene).sketchDraftSnapshot()).entities().length == count,
      "redo brings it back");
    check(SceneCadAdapter.of(scene).sketchKey("ctrl+z")
      && Present.of(SceneCadAdapter.of(scene).sketchDraftSnapshot()).entities().length < count,
      "ctrl+z through the keymap");

    // The draft is still one document edit: apply needs a closed profile.
    check(SceneCadAdapter.of(scene).sketchDraftSolution() != null, "the draft solves");
    annotations(scene);
    orthographic();
    transition();
    space(scene);
    overlay(scene);
    hoverAndGrid(scene);
  }
}
