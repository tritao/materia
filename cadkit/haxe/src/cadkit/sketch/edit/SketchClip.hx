package cadkit.sketch.edit;

import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchEntity;
import cadkit.sketch.SketchPoint;

/** Geometry taken from a sketch, as it was solved, to be put down again (copy and paste): points and entities with their ids, and the constraints among them. */
class SketchClip {
  public final points:Array<SketchPoint>;
  public final entities:Array<SketchEntity>;
  public final constraints:Array<SketchConstraint>;

  public function new(points:Array<SketchPoint>, entities:Array<SketchEntity>, constraints:Array<SketchConstraint>) {
    this.points = points;
    this.entities = entities;
    this.constraints = constraints;
  }
}
