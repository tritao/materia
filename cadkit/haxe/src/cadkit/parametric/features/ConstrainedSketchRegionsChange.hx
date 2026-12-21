package cadkit.parametric.features;

import cadkit.parametric.DocumentChange;

/** Undoable change of which regions of a constrained sketch a feature takes (null: the default, see `ConstrainedSketchFeature.selectedRegions`). */
class ConstrainedSketchRegionsChange implements DocumentChange {
  final feature:ConstrainedSketchFeature;
  final before:Null<Array<String>>;
  final after:Null<Array<String>>;

  public function new(feature:ConstrainedSketchFeature, before:Null<Array<String>>, after:Null<Array<String>>) {
    this.feature = feature;
    this.before = before == null ? null : before.copy();
    this.after = after == null ? null : after.copy();
  }

  public function undo():Void
    feature.restoreRegionSelection(before);

  public function redo():Void
    feature.restoreRegionSelection(after);
}
