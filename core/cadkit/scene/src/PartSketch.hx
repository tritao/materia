package cadkit.scene;

import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SolvedSketch;
import cadkit.sketch.edit.SketchAnnotation;
import cadkit.sketch.edit.SketchAnnotations;
import cadkit.sketch.edit.SketchSpace;

/** Accepted projection used for picking and annotations outside an edit session. */
class PartSketch {
  public final space:SketchSpace;
  final solved:Null<SolvedSketch>;
  public final onOutput:Bool;
  var cachedDeflection:Float = -1;
  var profile:Array<Array<Float>> = [];

  public static function fromFeature(id:String, feature:ConstrainedSketchFeature, units:String,
      revision:Int):PartSketch {
    final sketch = feature.sketch().withPlane(feature.workplane());
    final output = feature.document?.outputFeatureOrNull();
    final onOutput = output != null && feature.support == output;
    return PartSketch(id, sketch, units, revision, onOutput,
      feature.solvedSketch() ?? throw Exception("Unsolved sketch"), feature.openPath);
  }

  public function new(public final id:String, public final sketch:ConstrainedSketch, units:String,
      public final revision:Int, onOutput:Bool,
      ?solved:SolvedSketch, public final openPath:Bool = false) {
    this.solved = solved;
    this.onOutput = onOutput && !openPath;
    space = SketchSpace(cadkit.parametric.HxonSketch.worldPlaneMm(sketch.plane, units), units);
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
