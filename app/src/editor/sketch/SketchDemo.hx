package app.editor.sketch;

import app.ui.EditorScene;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchEntity;
import cadkit.sketch.SketchPoint;

/** A small constrained sketch for headless captures (`--sketch-demo`): a rectangle, a circle, an ellipse and a dimension. */
class SketchDemo {
  static function click(scene:EditorScene, x:Float, y:Float):Void {
    scene.sketchPointer(0, x, y, 0.05);
    scene.sketchPointer(2, x, y, 0.05);
  }

  /** Starts a sketch on the active `.part.hxon` part (or falls back to a legacy scene CAD part) and draws demo geometry. */
  public static function start(scene:EditorScene, mode:String = ""):Bool {
    final part = scene.part;
    if (part != null) {
      if (!part.beginProfile("XY")) return false;
    } else if (!scene.createCadPart() || !scene.createSketch()) {
      return false;
    }
    scene.sketchSetTool("tool:rectangle");
    click(scene, -40, -20);
    click(scene, 40, 20);
    scene.sketchSetTool("tool:circle");
    click(scene, 0, 0);
    click(scene, 10, 0);
    scene.sketchSetTool("tool:ellipse");
    click(scene, 70, 0);
    click(scene, 85, 0);
    click(scene, 77, 6);
    scene.sketchKey("Escape");
    final editor = scene.sketchEditor();
    final snapshot = scene.sketchDraftSnapshot();
    if (editor == null || snapshot == null) return true;
    var circle:Null<String> = null;
    var line:Null<SketchEntity> = null;
    for (entity in snapshot.entities()) {
      if (entity.kind == "circle") circle = entity.id;
      if (entity.kind == "line" && line == null) line = entity;
    }
    final circleId = circle;
    final lineEntity = line;
    editor.apply("demo dimensions", sketch -> {
      sketch.addPoint(SketchPoint("demo-a", -60, 35));
      sketch.addPoint(SketchPoint("demo-b", 60, 35));
      sketch.addEntity(SketchEntity.line("demo-axis", "demo-a", "demo-b", true));
      final currentCircle = circleId;
      if (currentCircle != null) sketch.addConstraint(SketchConstraint.radius("demo-radius", currentCircle, 10.0));
      final currentLine = lineEntity;
      if (currentLine != null) {
        final second = currentLine.second;
        if (second != null)
          sketch.addConstraint(SketchConstraint.horizontalDistance("demo-width", currentLine.first, second, 80.0));
      }
    });
    // "edit": typing over the width dimension; "hud": a line in progress with its heads-up fields.
    if (mode == "edit") {
      scene.sketchBeginDimensionEdit("demo-width");
      scene.sketchKey("9");
      scene.sketchKey("2");
    } else if (mode == "hud") {
      scene.sketchSetTool("tool:line");
      click(scene, 0, 40);
      scene.sketchPointer(1, 30, 52, 0.05);
      scene.sketchKey("4");
    }
    return true;
  }
}
