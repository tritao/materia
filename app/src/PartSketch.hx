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
  final solved:Null<SolvedSketch>;
  public final onOutput:Bool;
  public final openPath:Bool;
  var cachedDeflection:Float = -1;
  var profile:Array<Array<Float>> = [];

  public static function fromFeature(id:String, feature:ConstrainedSketchFeature, units:String,
      revision:Int):PartSketch {
    final sketch = feature.sketch().withPlane(feature.workplane());
    final output = feature.document?.outputFeatureOrNull();
    final onOutput = output != null && feature.support == output;
    return new PartSketch(id, sketch, units, revision, onOutput,
      feature.solvedSketch() ?? throw new Exception("Unsolved sketch"), feature.openPath);
  }

  public function new(id:String, sketch:ConstrainedSketch, units:String, revision:Int, onOutput:Bool,
      ?solved:SolvedSketch, openPath:Bool = false) {
    this.id = id;
    this.revision = revision;
    this.sketch = sketch;
    this.solved = solved;
    this.onOutput = onOutput && !openPath;
    this.openPath = openPath;
    final plane = sketch.plane;
    final mm = spatialkit.LengthUnit.millimetresPerUnit(units);
    space = new SketchSpace(new cadkit.modeling.Plane(plane.origin.scale(mm), plane.xDirection, plane.normal), units);
  }

  /** A standalone face profile has no solid edges to show it after Apply. */
  public function profileLines(deflection:Float):Array<Array<Float>> {
    if ((!onOutput && !openPath) || solved == null || cachedDeflection == deflection) return profile;
    final geometry = cadkit.sketch.SketchGeometry.build(sketch, solved);
    defer geometry.close();
    final lines = geometry.polylines(deflection);
    final entities = sketch.viewEntities();
    profile = [for (i in 0...entities.length) if (!entities[i].construction) lines[i]];
    cachedDeflection = deflection;
    return profile;
  }

  public function annotations(pixel:Float):Array<SketchAnnotation>
    return solved == null ? [] : SketchAnnotations.compute(sketch, solved, pixel).filter(a -> a.dimension);
}
