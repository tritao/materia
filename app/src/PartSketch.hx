package app;

import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SolvedSketch;
import cadkit.sketch.edit.SketchAnnotation;
import cadkit.sketch.edit.SketchAnnotations;
import cadkit.sketch.edit.SketchSpace;

/** Accepted projection used for picking and annotations outside an edit session. */
class PartSketch {
  public final id:String;
  public final space:SketchSpace;
  public final sketch:ConstrainedSketch;
  public final revision:Int;
  final solved:SolvedSketch;

  public function new(id:String, feature:ConstrainedSketchFeature, units:String, revision:Int) {
    this.id = id;
    this.revision = revision;
    sketch = feature.sketch();
    solved = feature.solvedSketch() ?? throw new Exception("Unsolved sketch");
    final plane = sketch.plane;
    final mm = spatialkit.LengthUnit.millimetresPerUnit(units);
    space = new SketchSpace(new cadkit.modeling.Plane(plane.origin.scale(mm), plane.xDirection, plane.normal), units);
  }

  public function annotations(pixel:Float):Array<SketchAnnotation>
    return SketchAnnotations.compute(sketch, solved, pixel).filter(a -> a.dimension);
}
