package materia.cad.parametric.features;

import materia.cad.parametric.DocumentChange;
import materia.cad.sketch.ConstrainedSketch;

/** Undoable change to a sketch's authored geometry together with the model geometry linked into it (externals). */
class ConstrainedSketchExternalChange implements DocumentChange {

  public function new(final feature:ConstrainedSketchFeature, final beforeSketch:ConstrainedSketch,
      final afterSketch:ConstrainedSketch,
      final beforeExternals:Array<ExternalGeometry>, final afterExternals:Array<ExternalGeometry>) {}

  public function undo():Void {
    feature.restoreSketch(beforeSketch);
    feature.restoreExternals(beforeExternals);
  }

  public function redo():Void {
    feature.restoreSketch(afterSketch);
    feature.restoreExternals(afterExternals);
  }
}
