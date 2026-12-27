package cadkit.parametric.features;

import cadkit.parametric.DocumentChange;
import cadkit.sketch.ConstrainedSketch;

/** Undoable change to a sketch's authored geometry together with the model geometry linked into it (externals). */
class ConstrainedSketchExternalChange implements DocumentChange {
  final feature:ConstrainedSketchFeature;
  final beforeSketch:ConstrainedSketch;
  final afterSketch:ConstrainedSketch;
  final beforeExternals:Array<ExternalGeometry>;
  final afterExternals:Array<ExternalGeometry>;

  public function new(feature:ConstrainedSketchFeature, beforeSketch:ConstrainedSketch, afterSketch:ConstrainedSketch,
      beforeExternals:Array<ExternalGeometry>, afterExternals:Array<ExternalGeometry>) {
    this.feature = feature;
    this.beforeSketch = beforeSketch;
    this.afterSketch = afterSketch;
    this.beforeExternals = beforeExternals;
    this.afterExternals = afterExternals;
  }

  public function undo():Void {
    feature.restoreSketch(beforeSketch);
    feature.restoreExternals(beforeExternals);
  }

  public function redo():Void {
    feature.restoreSketch(afterSketch);
    feature.restoreExternals(afterExternals);
  }
}
