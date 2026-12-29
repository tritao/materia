package materia.process.work;

import materia.process.path.Toolpath;
import materia.process.path.ToolpathPoint;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec2;
import materia.spatial.Vec3;

/** Entry/exit cut geometry, dump target, bucket pitches, and feed parameters for `DigCyclePlanner.planCycle`. */
typedef DigCycleSpec = {
  frameId:String,
  entry:Vec2,
  exit:Vec2,
  groundZ:Float,
  depth:Float,
  clearanceZ:Float,
  dump:Vec2,
  dumpZ:Float,
  bucketHalfWidth:Float,
  digPitch:Float,
  curlPitch:Float,
  dumpPitch:Float,
  feedRate:Float,
  ?swingSteps:Int
}

/**
 * Plans one excavator dig cycle (entry -> cut -> curl -> lift -> swing ->
 * dump) as a `Toolpath`, for a 4-DOF chain shaped like `slew (Z) -> boom (Y)
 * -> stick (Y) -> bucket (Y)`: because every non-slew joint turns about a
 * parallel axis, the chain's *only* reachable tip orientations are
 * `Rz(slew) * Ry(totalPitch)` (see `poseAt`, and ARCHITECTURE.md's
 * "Simulated excavator (M12)" section for the derivation from
 * the joint-frame composition order in `materia.kinematics.KinematicSnapshot`). Every waypoint this
 * planner emits sets its orientation from `poseAt`, so it always lies
 * exactly on that manifold; the generic numerical IK
 * (`Manipulator.solveIkForTcp`) then converges to near-zero
 * position *and* orientation error with no weighting or closed-form solver
 * of its own, since a target already on the manifold leaves the "extra" two
 * 6-DOF error components at zero by construction.
 */
class DigCyclePlanner {
  /** `Rz(atan2(y, x)) * Ry(pitch)`: the one tip orientation this chain shape can reach at `(x, y)`. */
  public static function poseAt(x:Float, y:Float, z:Float, pitch:Float):Transform3 {
    final slew = Math.atan2(y, x);
    final rotation = Quat.fromAxisAngle(Vec3(0.0, 0.0, 1.0),
      slew).multiply(Quat.fromAxisAngle(Vec3(0.0, 1.0, 0.0),
      pitch));
    return Transform3.from(Vec3(x, y, z), rotation);
  }

  /**
   * `entry`/`exit` are the cutting edge's XY (chain-base frame) at the start
   * and end of the cut; `groundZ` the terrain elevation there before this
   * cycle; `depth` how far below `groundZ` to cut. The bucket lifts clear at
   * `clearanceZ`, swings through `swingSteps` intermediate waypoints (each
   * built from `poseAt`, so the swing stays on the reachable manifold) to
   * `dump` at `dumpZ`, then opens to `dumpPitch`. Returns both the
   * `Toolpath` and the full swept-segment parameters
   * (`BucketSweep.apply(heightMap, sweepFrom, sweepTo, sweepHalfWidth,
   * sweepEdgeHeight)`) a caller applies once the cycle's execution succeeds.
   * The engaged cutting edge is inset by half the bucket width at each
   * longitudinal trench wall, while the material sweep remains clipped to the
   * authored region. This keeps the tool out of the wall and accounts for the
   * whole bucket footprint in the terrain update.
   */
  public static function planCycle(spec:DigCycleSpec):DigCyclePlan {
    final frameId = spec.frameId;
    final entry = spec.entry;
    final exit = spec.exit;
    final groundZ = spec.groundZ;
    final depth = spec.depth;
    final clearanceZ = spec.clearanceZ;
    final dump = spec.dump;
    final dumpZ = spec.dumpZ;
    final bucketHalfWidth = spec.bucketHalfWidth;
    final digPitch = spec.digPitch;
    final curlPitch = spec.curlPitch;
    final dumpPitch = spec.dumpPitch;
    final feedRate = spec.feedRate;
    final swingSteps = spec.swingSteps ?? 8;
    if (frameId == null || frameId == "") throw "Dig cycle planning requires a non-empty frame id";
    if (entry == null || exit == null || dump == null) throw "Dig cycle planning requires entry, exit, and dump points";
    if (!Math.isFinite(groundZ)) throw "Dig cycle ground elevation must be finite";
    if (!Math.isFinite(depth) || depth <= 0.0) throw "Dig cycle depth must be positive and finite";
    if (!Math.isFinite(clearanceZ) || clearanceZ <= groundZ) throw "Dig cycle clearance height must be above ground";
    if (!Math.isFinite(dumpZ)) throw "Dig cycle dump elevation must be finite";
    if (!Math.isFinite(bucketHalfWidth)
      || bucketHalfWidth <= 0.0) {
      throw "Dig cycle bucket half-width must be positive and finite";
    }
    if (!Math.isFinite(feedRate) || feedRate <= 0.0) throw "Dig cycle feed rate must be positive and finite";
    if (swingSteps < 1) throw "Dig cycle swing requires at least one step";

    final cutDepthZ = groundZ - depth;
    var sweepFrom = entry;
    var sweepTo = exit;
    final dx = exit.x - entry.x;
    final dy = exit.y - entry.y;
    final length = Math.sqrt(dx * dx + dy * dy);
    if (length > 2.0 * bucketHalfWidth + 1e-9) {
      final offsetX = dx / length * bucketHalfWidth;
      final offsetY = dy / length * bucketHalfWidth;
      sweepFrom = Vec2(entry.x + offsetX, entry.y + offsetY);
      sweepTo = Vec2(exit.x - offsetX, exit.y - offsetY);
    }
    final points:Array<ToolpathPoint> = [];
    // 1. Entry: cutting edge just above the ground at the entry point.
    points.push(ToolpathPoint(poseAt(sweepFrom.x, sweepFrom.y, groundZ + 0.05, digPitch), feedRate, false));
    // 2. Cut: advance along the trench line down to the target depth, engaged with the ground.
    points.push(ToolpathPoint(poseAt(sweepTo.x, sweepTo.y, cutDepthZ, digPitch), feedRate, true));
    // 3. Curl: still engaged, rotate the bucket closed to retain the cut material.
    points.push(ToolpathPoint(poseAt(sweepTo.x, sweepTo.y, cutDepthZ, curlPitch), feedRate, true));
    // 4. Lift: raise clear of the trench, bucket still closed.
    points.push(ToolpathPoint(poseAt(sweepTo.x, sweepTo.y, clearanceZ, curlPitch), feedRate, false));
    // 5. Swing: sweep toward the dump point at clearance height, dense enough to stay on the manifold.
    for (step in 1...(swingSteps + 1)) {
      final t = step / swingSteps;
      final x = sweepTo.x + (dump.x - sweepTo.x) * t;
      final y = sweepTo.y + (dump.y - sweepTo.y) * t;
      points.push(ToolpathPoint(poseAt(x, y, clearanceZ, curlPitch), feedRate, false));
    }
    // 6. Descend to the dump elevation, still curled (holding the material).
    points.push(ToolpathPoint(poseAt(dump.x, dump.y, dumpZ, curlPitch), feedRate, false));
    // 7. Dump: open the bucket in place (position held, only pitch changes) --
    // kept as its own point (rather than combined with the descent above) so
    // every waypoint changes at most one of "position" or "pitch" at a time,
    // keeping each step's own 3R (boom/stick/bucket) sub-problem well away
    // from the reachable-workspace boundary a combined jump could cross.
    points.push(ToolpathPoint(poseAt(dump.x, dump.y, dumpZ, dumpPitch), feedRate, false));

    final toolpath = Toolpath(frameId, points);
    return DigCyclePlan(toolpath, entry, exit, bucketHalfWidth, cutDepthZ, sweepFrom, sweepTo);
  }
}
