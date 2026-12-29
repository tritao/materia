package materia.cad.sketch.edit;

import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;

/** Geometry taken from a sketch, as it was solved, to be put down again (copy and paste): points and entities with their ids, and the constraints among them. */
class SketchClip {

  public function new(public final points:Array<SketchPoint>, public final entities:Array<SketchEntity>,
      public final constraints:Array<SketchConstraint>) {}
}
