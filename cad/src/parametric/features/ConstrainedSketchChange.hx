package materia.cad.parametric.features;

import materia.cad.parametric.DocumentChange;
import materia.cad.sketch.ConstrainedSketch;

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
