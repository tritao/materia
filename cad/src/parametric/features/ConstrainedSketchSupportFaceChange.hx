package materia.cad.parametric.features;

import materia.cad.parametric.DocumentChange;
import materia.cad.parametric.ReferenceState;
import materia.cad.parametric.TopologyFingerprint;

/** Undoable identity change for an attached sketch's selected support face. */
class ConstrainedSketchSupportFaceChange implements DocumentChange {

  public function new(final feature:ConstrainedSketchFeature,
      final beforeFingerprint:TopologyFingerprint,
      final beforeState:ReferenceState,
      final afterFingerprint:TopologyFingerprint) {}

  public function undo():Void feature.restoreSupportFaceReference(beforeFingerprint, beforeState);

  public function redo():Void feature.restoreSupportFaceReference(afterFingerprint, ReferenceState.Resolved);
}
