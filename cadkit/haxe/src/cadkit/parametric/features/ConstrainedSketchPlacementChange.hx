package cadkit.parametric.features;

import cadkit.parametric.DocumentChange;

/** Undoable move of a sketch onto another face, or onto a fixed plane. */
class ConstrainedSketchPlacementChange implements DocumentChange {
  final feature:ConstrainedSketchFeature;
  final before:ConstrainedSketchPlacement;
  final after:ConstrainedSketchPlacement;

  public function new(feature:ConstrainedSketchFeature, before:ConstrainedSketchPlacement,
      after:ConstrainedSketchPlacement) {
    this.feature = feature;
    this.before = before;
    this.after = after;
  }

  public function undo():Void
    feature.restorePlacement(before);

  public function redo():Void
    feature.restorePlacement(after);
}
