package processkit.manipulation;

import collisionkit.CollisionDescription;
import collisionkit.CollisionWorld;
import processkit.manipulation.ReachabilityChecker.ReachabilityResult;
import processkit.work.Polygon2;
import processkit.work.Provenance;
import processkit.work.RasterToolpathGenerator;
import processkit.work.SourceKind;
import processkit.work.WorkSurface;
import robotkit.collision.CollisionClearance;
import robotkit.manipulation.Manipulator;
import robotkit.model.CollisionShape;
import robotkit.spatial.SpatialOps;
import spatialkit.Pose2;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec2;
import spatialkit.Vec3;

/**
 * Splits a `WorkSurface` into axis-aligned column patches (no wider than
 * `maxPatchWidth`, mirroring `RasterToolpathGenerator`'s axis-aligned
 * scope), builds a raster `Toolpath` per patch, and searches a grid of
 * candidate base placements — in front of the wall, in a fixed standoff
 * band, facing the wall, at least `clearance` from the authored obstacles — to
 * find one from which the whole patch toolpath is reachable
 * (`ReachabilityChecker`). Base motion between the returned patches is the
 * existing planar `Navigator`/`GoTo`, driven by each patch's `basePose`;
 * this planner does no joint base+arm optimization.
 */
class WorkPatchPlanner {
  public static function plan(design:WorkSurface,
      map_T_surface:Transform3,
      manipulator:Manipulator,
      maxPatchWidth:Float,
      toolWidth:Float,
      overlap:Float,
      standoff:Float,
      feedRate:Float,
      leadInOut:Float,
      standoffDistanceMin:Float,
      standoffDistanceMax:Float,
      seed:Array<Float>,
      standoffSteps:Int = 3,
      lateralSteps:Int = 5,
      clearance:Float = 0.4,
      ?obstacles:CollisionDescription,
      positionTolerance:Float = 1e-4,
      orientationTolerance:Float = 1e-3,
      ?toolCollision:Array<CollisionShape>,
      ?toolObstacles:CollisionDescription,
      toolClearance:Float = 0.0,
      ?toolJointStep:Float,
      maxToolStep:Float = 0.005,
      ?makeWorld:() -> CollisionWorld,
      checkApproach:Bool = false):WorkPatchPlanResult {
    if (design == null) throw "Work patch planning requires a design work surface";
    if (map_T_surface == null) throw "Work patch planning requires a map_T_surface transform";
    if (manipulator == null) throw "Work patch planning requires a manipulator";
    if (!Math.isFinite(maxPatchWidth)
      || maxPatchWidth <= 0.0) {
      throw "Work patch planning max patch width must be positive and finite";
    }
    if (!Math.isFinite(standoffDistanceMin) || !Math.isFinite(standoffDistanceMax) || standoffDistanceMin
      > standoffDistanceMax) {
      throw "Work patch planning requires standoffDistanceMin <= standoffDistanceMax";
    }
    var obstacleList = obstacles ?? new CollisionDescription();
    var toolObstacleList = toolObstacles ?? new CollisionDescription();
    if (toolObstacleList.objects.length > 0
      && toolCollision == null) {
      throw "Tool obstacles require a tool collision shape";
    }
    if ((obstacleList.objects.length > 0
      || toolObstacleList.objects.length > 0) && makeWorld == null) {
      throw "Work obstacles require a collision backend";
    }

    var bounds = design.boundary.bounds();
    var width = bounds.maxX - bounds.minX;
    var columns = Math.ceil(width / maxPatchWidth);
    if (columns < 1) columns = 1;
    var columnWidth = width / columns;
    var patchCenterY = (bounds.minY + bounds.maxY) * 0.5;

    var patches:Array<WorkPatch> = [];
    var fullyPlanned = true;

    for (col in 0...columns) {
      var colMinX = bounds.minX + col * columnWidth;
      var colMaxX = colMinX + columnWidth;
      var patchBoundary = new Polygon2([
        new Vec2(colMinX, bounds.minY),
        new Vec2(colMaxX, bounds.minY),
        new Vec2(colMaxX, bounds.maxY),
        new Vec2(colMinX, bounds.maxY)
      ]);
      var patchExclusions:Array<Polygon2> = [];
      for (exclusion in design.exclusions) {
        var exclusionBounds = exclusion.bounds();
        var clippedMinX = Math.max(exclusionBounds.minX, colMinX);
        var clippedMaxX = Math.min(exclusionBounds.maxX, colMaxX);
        if (clippedMaxX - clippedMinX <= 1e-9) continue;
        patchExclusions.push(new Polygon2([
          new Vec2(clippedMinX, exclusionBounds.minY),
          new Vec2(clippedMaxX, exclusionBounds.minY),
          new Vec2(clippedMaxX, exclusionBounds.maxY),
          new Vec2(clippedMinX, exclusionBounds.maxY)
        ]));
      }

      var patchSurface = new WorkSurface('${design.id}:patch$col',
        design.frameId,
        design.frame_T_surface,
        patchBoundary,
        patchExclusions,
        design.tolerance,
        design.materialTag,
        new Provenance(design.provenance.designElementId, SourceKind.Work),
        '${design.surfaceFrameId}:patch$col');
      var patchToolpath = RasterToolpathGenerator.generate(patchSurface,
        toolWidth,
        overlap,
        standoff,
        feedRate,
        leadInOut);

      var midX = (colMinX + colMaxX) * 0.5;
      var patchWidthHalf = (colMaxX - colMinX) * 0.5;

      var best:Null<ReachabilityResult> = null;
      var bestPose:Null<Pose2> = null;
      for (standoffStep in 0...standoffSteps) {
        var d = standoffSteps == 1 ? standoffDistanceMin
          : standoffDistanceMin + (standoffDistanceMax - standoffDistanceMin) * (standoffStep / (standoffSteps - 1));
        for (lateralStep in 0...lateralSteps) {
          var lateral = lateralSteps
            == 1 ? 0.0 : -patchWidthHalf + (2.0 * patchWidthHalf) * (lateralStep / (lateralSteps - 1));
          var candidateLocal = new Vec3(midX + lateral, patchCenterY, d);
          var candidatePosMap = map_T_surface.transformPointVec(candidateLocal);
          var wallPointMap = map_T_surface.transformPointVec(new Vec3(midX + lateral, patchCenterY, 0.0));

          if (obstacleList.objects.length > 0) {
            var createWorld = makeWorld;
            if (createWorld == null) throw "Work obstacles require a collision backend";
            if (!CollisionClearance.placementClear(obstacleList, candidatePosMap, clearance, createWorld)) continue;
          }

          var yaw = Math.atan2(wallPointMap.y - candidatePosMap.y, wallPointMap.x - candidatePosMap.x);
          var candidateTransform = Transform3.from(candidatePosMap, Quat.fromAxisAngle(new Vec3(0.0, 0.0, 1.0), yaw));
          var candidatePose = SpatialOps.toPose2(candidateTransform);
          var base_T_work = candidateTransform.inverse().compose(map_T_surface);
          var collisionChecker:Null<CollisionClearance> = null;
          if (toolCollision != null && toolObstacleList.objects.length > 0) {
            var scene = new CollisionDescription();
            for (link in manipulator.robot.links) {
              scene.append(CollisionClearance.shapes(link.id,
                link.collisionShapes));
            }
            var flange = manipulator.model.frameTransform(manipulator.model.frameIndex(manipulator.flangeFrame));
            var prepared:Array<CollisionShape> = [];
            for (i in 0...toolCollision.length) {
              var shape = toolCollision[i], p = shape.position, q = shape.rotation;
              var at = flange.compose(new Transform3(p[0], p[1], p[2], q[0], q[1], q[2], q[3]));
              var posed = new CollisionShape(shape.geometry, [at.x, at.y, at.z], [at.qx, at.qy, at.qz, at.qw]) {
                name = shape.name == "" ? 'tool$i' : shape.name,
                inflation = shape.inflation
              };
              prepared.push(posed);
            }
            scene.append(CollisionClearance.shapes(manipulator.flangeLink, prepared, true));
            var posedObstacles = toolObstacleList.copy();
            for (body in posedObstacles.bodies) body.pose = candidateTransform.inverse().compose(body.pose);
            scene.append(posedObstacles);
            for (first in 0...scene.groupCount()) {
              for (second in first...scene.groupCount()) {
                scene.setGroupMargins(first,
                  second,
                  toolClearance,
                  toolClearance);
              }
            }
            var createWorld = makeWorld;
            if (createWorld == null) throw "Work obstacles require a collision backend";
            collisionChecker = new CollisionClearance(manipulator, scene, seed, createWorld);
          }
          var result:ReachabilityChecker.ReachabilityResult;
          {
            defer {
              collisionChecker?.world?.dispose();
            }
            result = ReachabilityChecker.check(manipulator,
              patchToolpath,
              base_T_work,
              seed,
              positionTolerance,
              orientationTolerance,
              100,
              0.02,
              collisionChecker,
              toolJointStep,
              maxToolStep,
              checkApproach);
          }

          if (best == null || result.reachableFraction > best.reachableFraction) {
            best = result;
            bestPose = candidatePose;
          }
          if (result.fullyReachable()) break;
        }
        if (best != null && best.fullyReachable()) break;
      }

      if (best == null
        || bestPose
        == null) {
        throw 'Work patch planner found no viable base candidate for patch $col (all candidates blocked by obstacles)';
      }
      if (!best.fullyReachable()) fullyPlanned = false;
      patches.push(new WorkPatch(patchSurface, patchToolpath, bestPose, best.reachableFraction));
    }

    return new WorkPatchPlanResult(patches, fullyPlanned);
  }
}
