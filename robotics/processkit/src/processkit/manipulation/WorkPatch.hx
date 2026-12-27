package processkit.manipulation;

import processkit.path.Toolpath;
import processkit.work.WorkSurface;
import spatialkit.Pose2;

/** One planned patch: its own sub-`WorkSurface`, raster `Toolpath`, and the base pose it is reachable from. */
class WorkPatch {

  public function new(public final surface:WorkSurface, public final toolpath:Toolpath, public final basePose:Pose2,
      public final reachableFraction:Float) {}
}
