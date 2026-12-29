package materia.cad.ui;

import app.core.editor.viewport.ActiveViewportTool;
import app.core.editor.viewport.ActiveViewportTool.ViewportToolHandle;
import app.core.ui.SceneSurface;
import materia.cad.ui.HxonPartProject.CadPartSceneSurface;

/** Quick drawing on a part's faces, as `ActiveViewportTool` sees it. */
private class FaceSketchHandle implements ViewportToolHandle {
  public function new(final scene:CadPartSceneSurface) {}

  @:borrowed function controller():Null<ModelessFaceSketchController>
    return scene.extensions.get(ModelessFaceSketchController.KEY);

  public function id():String return CadViewportTools.FACE_SKETCH;

  /** A chosen quick tool counts even while the part cannot be drawn on: it would take the pointer back afterwards. */
  public function isActive():Bool {
    final drawing = controller();
    return drawing != null && (drawing.tool != null || drawing.engaged);
  }

  public function deactivate(_commit:Bool):Void controller()?.end();

  public function statusSummary():Null<String> {
    final drawing = controller();
    if (drawing == null) return null;
    if (drawing.message != "") return drawing.message;
    if (drawing.tool == null) return "Drag a region to pull it, or click it to type a depth";
    return drawing.drawing ? null : "Click a flat face to draw on it. Hold Shift to keep its plane";
  }
}

/** The tape measure, as `ActiveViewportTool` sees it. Its guides outlast it. */
private class TapeHandle implements ViewportToolHandle {
  public function new(final scene:CadPartSceneSurface) {}

  public function id():String return CadViewportTools.TAPE;

  public function isActive():Bool return PartTapeMeasureTool.existing(scene)?.active == true;

  public function deactivate(_commit:Bool):Void PartTapeMeasureTool.existing(scene)?.end();

  public function statusSummary():Null<String> {
    final tape = PartTapeMeasureTool.existing(scene);
    if (tape == null) return null;
    if (tape.message != "") return tape.message;
    final reading = tape.readout();
    return reading != "" ? reading : "Click two points to measure, or drag off an edge or face for a guide";
  }
}

/** The protractor, as `ActiveViewportTool` sees it. Its guides outlast it. */
private class ProtractorHandle implements ViewportToolHandle {
  public function new(final scene:CadPartSceneSurface) {}

  public function id():String return CadViewportTools.PROTRACTOR;

  public function isActive():Bool return PartProtractorTool.existing(scene)?.active == true;

  public function deactivate(_commit:Bool):Void PartProtractorTool.existing(scene)?.end();

  public function statusSummary():Null<String> {
    final tool = PartProtractorTool.existing(scene);
    if (tool == null) return null;
    if (tool.message != "") return tool.message;
    final reading = tool.readout();
    if (reading != "") return reading;
    return tool.pivot == null ? "Click to place the pivot. Arrows lock its axis, Shift holds its plane"
      : "Click to set the 0° arm";
  }
}

/** The paint bucket, as `ActiveViewportTool` sees it. */
private class PaintHandle implements ViewportToolHandle {
  public function new(final scene:CadPartSceneSurface) {}

  public function id():String return CadViewportTools.PAINT;

  public function isActive():Bool return PartMaterialDropper.existing(scene)?.active == true;

  public function deactivate(_commit:Bool):Void PartMaterialDropper.existing(scene)?.end();

  public function statusSummary():Null<String> {
    final bucket = PartMaterialDropper.existing(scene);
    if (bucket == null) return null;
    return bucket.message != "" ? bucket.message
      : 'Click to apply ${bucket.labelOf(bucket.activeId)}. Alt-click picks up a material';
  }
}

/** Brings the tools that work on a part's faces under the scene's `ActiveViewportTool`. */
class CadViewportTools {
  public static inline final FACE_SKETCH:String = "materia.cad.face-sketch";
  public static inline final TAPE:String = "materia.cad.tape-measure";
  public static inline final PROTRACTOR:String = "materia.cad.protractor";
  public static inline final PAINT:String = "materia.cad.paint-bucket";
  public static inline final SECTION:String = "materia.cad.section-plane";

  /** Give the pointer to quick drawing. The caller then starts it. */
  public static function claimFaceSketch(scene:CadPartSceneSurface):Void
    ActiveViewportTool.of(scene).activate(FaceSketchHandle(scene));

  public static function claimTape(scene:CadPartSceneSurface):Void
    ActiveViewportTool.of(scene).activate(TapeHandle(scene));

  public static function claimProtractor(scene:CadPartSceneSurface):Void
    ActiveViewportTool.of(scene).activate(ProtractorHandle(scene));

  public static function claimPaint(scene:CadPartSceneSurface):Void
    ActiveViewportTool.of(scene).activate(PaintHandle(scene));

  /** The section gizmo is its own handle, and works on any scene. */
  public static function claimSection(scene:SceneSurface, tool:SectionPlaneTool):Void
    ActiveViewportTool.of(scene).activate(tool);
}
