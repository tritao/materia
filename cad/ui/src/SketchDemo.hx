package materia.cad.ui;

import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;
import materia.cad.ui.HxonPartProject.CadPartSceneSurface;

/** A small constrained sketch for headless captures (`--sketch-demo`): a rectangle, a circle, an ellipse and a dimension. */
class SketchDemo {
  static function click(controller:SketchEditController, x:Float, y:Float):Void {
    controller.pointer(0, x, y, 0.05);
    controller.pointer(2, x, y, 0.05);
  }

  /** Starts a sketch on the active `.part.hxon` part (or falls back to a legacy scene CAD part) and draws demo geometry. */
  public static function start(scene:CadPartSceneSurface, mode:String = ""):Bool {
    final part = scene.activePart();
    if (part != null) {
      if (!part.beginProfile("XY")) return false;
    } else if (!scene.createCadPart() || !scene.createSketch()) {
      return false;
    }
    final controller = scene.sketchControllerRef();
    controller.setTool("tool:rectangle");
    click(controller, -40, -20);
    click(controller, 40, 20);
    controller.setTool("tool:circle");
    click(controller, 0, 0);
    click(controller, 10, 0);
    controller.setTool("tool:ellipse");
    click(controller, 70, 0);
    click(controller, 85, 0);
    click(controller, 77, 6);
    controller.key("Escape");
    final editor = controller.editor();
    final snapshot = controller.snapshot();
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
      if (part != null) part.beginDimension("demo-width");
      else controller.beginDimensionEdit("demo-width");
      controller.key("9");
      controller.key("2");
    } else if (mode == "hud") {
      controller.setTool("tool:line");
      click(controller, 0, 40);
      controller.pointer(1, 30, 52, 0.05);
      controller.key("4");
    }
    return true;
  }
}
