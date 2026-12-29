package materia.cad.parametric.features;

import materia.cad.parametric.DocumentChange;

/** Undoable move of a sketch onto another face, or onto a fixed plane. */
class ConstrainedSketchPlacementChange implements DocumentChange {

  public function new(final feature:ConstrainedSketchFeature, final before:ConstrainedSketchPlacement,
      final after:ConstrainedSketchPlacement) {}

  public function undo():Void
    feature.restorePlacement(before);

  public function redo():Void
    feature.restorePlacement(after);
}
