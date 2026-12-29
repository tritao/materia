package materia.collision;

import materia.spatial.Transform3;

/** A body of a `CollisionDescription`: its name, pair-class group (CL-D4), whether it is fixed in the cell, and its pose. */
class DescribedBody {

  public function new(public final name:String, public final group:Int, public final fixed:Bool,
      public var pose:Transform3) {}
}
