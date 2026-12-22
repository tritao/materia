package app;

import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SolvedSketch;
import cadkit.sketch.edit.SketchAnnotation;
import cadkit.sketch.edit.SketchAnnotations;
import cadkit.sketch.edit.SketchEditor;
import cadkit.sketch.edit.SketchSpace;

/** Transient input for a solved HXD sketch. Only complete closed profiles enter project history. */
class PartSketch implements std.Observable {
  public final id:String;
  public final space:SketchSpace;
  public final editor:SketchEditor;
  public var error(default, null):String = "";
  final revision:Int;
  final sketch:ConstrainedSketch;
  final solved:SolvedSketch;

  public function new(id:String, feature:ConstrainedSketchFeature, units:String, revision:Int) {
    this.id = id;
    this.revision = revision;
    sketch = feature.sketch();
    solved = feature.solvedSketch() ?? throw new Exception("Unsolved sketch");
    final plane = sketch.plane;
    final mm = spatialkit.LengthUnit.millimetresPerUnit(units);
    space = new SketchSpace(new cadkit.modeling.Plane(plane.origin.scale(mm), plane.xDirection, plane.normal), units);
    editor = new SketchEditor(sketch);
  }

  public var tool(default, null):String = "select";
  public var started(default, null):Bool = false;

  public function choose(name:String):Void {
    editor.endDimensionEdit();
    switch name {
      case "circle": editor.setTool(new cadkit.sketch.edit.CircleTool());
      case "rectangle": editor.setTool(new cadkit.sketch.edit.RectangleTool());
      default: editor.setTool(new cadkit.sketch.edit.SelectTool());
    }
    // A reference to an existing curve needs additional HXD constraints.
    editor.snapping = false;
    tool = editor.tool().name();
    started = false;
    error = "";
  }

  public function point(part:HxdPartProject, x:Float, y:Float, pixel:Float, move:Bool):Void {
    if (part.activeSketch != this || tool == "select") return;
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(pixel) || pixel <= 0) return;
    final event = new cadkit.sketch.edit.SketchPointerEvent(x, y, pixel);
    try {
      if (move) {
        editor.pointerMove(event);
        return;
      }
      editor.pointerDown(event);
      editor.pointerUp(event);
      if (!started) {
        started = true;
        return;
      }
      if (!editor.canUndo()) throw new Exception("Choose two distinct points for a complete profile");
      switch part.insertProfile(this, sketch, editor.sketch()) {
        case Ok(_): return;
        case Err(reason): throw new Exception(reason);
      }
    } catch (failure:Exception) {
      if (editor.canUndo()) editor.undo();
      choose("select");
      error = failure.message;
    }
  }

  @:unobservable var curves:Null<Array<Array<Float>>>;

  /** The source plane can be behind the solid. Show its solved boundary while placing new profiles. */
  public function outline():Array<Array<Float>> {
    if (curves == null) {
      final geometry = cadkit.sketch.SketchGeometry.build(sketch, solved);
      defer geometry.close();
      curves = geometry.polylines(0.02 / space.millimetresPerUnit);
    }
    return curves;
  }

  public function close():Void editor.close();

  public function annotations(pixel:Float):Array<SketchAnnotation>
    return SketchAnnotations.compute(sketch, solved, pixel).filter(a -> a.dimension);

  public function begin(part:HxdPartProject, constraint:String):Bool {
    if (tool != "select" || part.activeSketch != this || revision != part.revision || part.current.inspectorRow(constraint, "length")?.isEditableLiteral != true)
      return false;
    error = "";
    return editor.beginDimensionEdit(constraint);
  }

  public function key(part:HxdPartProject, name:String):Bool {
    if (part.activeSketch != this) return false;
    if (name == "Escape" && tool != "select") {
      choose("select");
      return true;
    }
    final constraint = editor.editingDimension;
    if (constraint == null) return false;
    error = "";
    if (name != "Enter") return editor.keyDown(name);
    switch part.editDimension(id, constraint, editor.dimensionText, revision) {
      case Ok(_): editor.endDimensionEdit();
      case Err(reason): error = reason;
    }
    return true;
  }
}
