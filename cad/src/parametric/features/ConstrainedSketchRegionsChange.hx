package materia.cad.parametric.features;

import materia.cad.parametric.DocumentChange;

/** Undoable change of which regions of a constrained sketch a feature takes (null: the default, see `ConstrainedSketchFeature.selectedRegions`). */
class ConstrainedSketchRegionsChange implements DocumentChange {
  final before:Null<Array<String>>;
  final after:Null<Array<String>>;

  public function new(final feature:ConstrainedSketchFeature, before:Null<Array<String>>, after:Null<Array<String>>) {
    this.before = before?.copy();
    this.after = after?.copy();
  }

  public function undo():Void
    feature.restoreRegionSelection(before);

  public function redo():Void
    feature.restoreRegionSelection(after);
}
