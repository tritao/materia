package cadkit.parametric.features;

import cadkit.parametric.DocumentChange;
import cadkit.sketch.ConstrainedSketch;

class ConstrainedSketchChange implements DocumentChange {

  public function new(private final feature:ConstrainedSketchFeature, private final before:ConstrainedSketch,
      private final after:ConstrainedSketch) {}

  public function undo():Void {
    feature.restoreSketch(before);
  }

  public function redo():Void {
    feature.restoreSketch(after);
  }
}
