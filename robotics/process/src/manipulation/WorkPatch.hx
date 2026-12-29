package materia.process.manipulation;

import materia.process.path.Toolpath;
import materia.process.work.WorkSurface;
import materia.spatial.Pose2;

/** One planned patch: its own sub-`WorkSurface`, raster `Toolpath`, and the base pose it is reachable from. */
class WorkPatch {

  public function new(public final surface:WorkSurface, public final toolpath:Toolpath, public final basePose:Pose2,
      public final reachableFraction:Float) {}
}
