package app;

import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SolvedSketch;
import cadkit.sketch.edit.SketchAnnotation;
import cadkit.sketch.edit.SketchAnnotations;
import cadkit.sketch.edit.SketchEditor;
import cadkit.sketch.edit.SketchSpace;

/** A dimension-only view. The editor handles text input, while HXD owns the actual edit. */
class PartDimensions {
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

  public function annotations(pixel:Float):Array<SketchAnnotation>
    return SketchAnnotations.compute(sketch, solved, pixel).filter(a -> a.dimension);

  public function begin(part:HxdPartProject, constraint:String):Bool {
    if (revision != part.revision || part.current.inspectorRow(constraint, "length")?.isEditableLiteral != true)
      return false;
    error = "";
    return editor.beginDimensionEdit(constraint);
  }

  public function key(part:HxdPartProject, name:String):Bool {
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
