package materia.process.manipulation;

import materia.collision.CollisionDescription;
import materia.collision.CollisionWorld;
import materia.process.manipulation.ReachabilityChecker.ReachabilityResult;
import materia.process.work.Polygon2;
import materia.process.work.Provenance;
import materia.process.work.RasterToolpathGenerator;
import materia.process.work.SourceKind;
import materia.process.work.WorkSurface;
import materia.robot.collision.CollisionClearance;
import materia.robot.manipulation.Manipulator;
import materia.robot.model.CollisionShape;
import materia.robot.spatial.SpatialOps;
import materia.spatial.Pose2;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec2;
import materia.spatial.Vec3;

/** Required patch-splitting, raster, and standoff-band specification for `WorkPatchPlanner.plan`. */
typedef WorkPatchPlanSpec = {
  maxPatchWidth:Float,
  toolWidth:Float,
  overlap:Float,
  standoff:Float,
  feedRate:Float,
  leadInOut:Float,
  standoffDistanceMin:Float,
  standoffDistanceMax:Float
}

/** Optional base search grid, obstacle clearance, IK tolerance, and tool collision settings for `WorkPatchPlanner.plan`. */
typedef WorkPatchPlanOptions = {
  ?standoffSteps:Int,
  ?lateralSteps:Int,
  ?clearance:Float,
  ?obstacles:CollisionDescription,
  ?positionTolerance:Float,
  ?orientationTolerance:Float,
  ?toolCollision:Array<CollisionShape>,
  ?toolObstacles:CollisionDescription,
  ?toolClearance:Float,
  ?toolJointStep:Float,
  ?maxToolStep:Float,
  ?makeWorld:() -> CollisionWorld,
  ?checkApproach:Bool
}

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
      seed:Array<Float>,
      spec:WorkPatchPlanSpec,
      ?options:WorkPatchPlanOptions):WorkPatchPlanResult {
    final maxPatchWidth = spec.maxPatchWidth;
    final toolWidth = spec.toolWidth;
    final overlap = spec.overlap;
    final standoff = spec.standoff;
    final feedRate = spec.feedRate;
    final leadInOut = spec.leadInOut;
    final standoffDistanceMin = spec.standoffDistanceMin;
    final standoffDistanceMax = spec.standoffDistanceMax;
    final standoffSteps = options?.standoffSteps ?? 3;
    final lateralSteps = options?.lateralSteps ?? 5;
    final clearance = options?.clearance ?? 0.4;
    final obstacles = options?.obstacles;
    final positionTolerance = options?.positionTolerance ?? 1e-4;
    final orientationTolerance = options?.orientationTolerance ?? 1e-3;
    final toolCollision = options?.toolCollision;
    final toolObstacles = options?.toolObstacles;
    final toolClearance = options?.toolClearance ?? 0.0;
    final toolJointStep = options?.toolJointStep;
    final maxToolStep = options?.maxToolStep ?? 0.005;
    final makeWorld = options?.makeWorld;
    final checkApproach = options?.checkApproach ?? false;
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
    final obstacleList = obstacles ?? CollisionDescription();
    final toolObstacleList = toolObstacles ?? CollisionDescription();
    if (toolObstacleList.objects.length > 0
      && toolCollision == null) {
      throw "Tool obstacles require a tool collision shape";
    }
    if ((obstacleList.objects.length > 0
      || toolObstacleList.objects.length > 0) && makeWorld == null) {
      throw "Work obstacles require a collision backend";
    }

    final bounds = design.boundary.bounds();
    final width = bounds.maxX - bounds.minX;
    var columns = Math.ceil(width / maxPatchWidth);
    if (columns < 1) columns = 1;
    final columnWidth = width / columns;
    final patchCenterY = (bounds.minY + bounds.maxY) * 0.5;

    final patches:Array<WorkPatch> = [];
    var fullyPlanned = true;

    for (col in 0...columns) {
      final colMinX = bounds.minX + col * columnWidth;
      final colMaxX = colMinX + columnWidth;
      final patchBoundary = Polygon2([
        Vec2(colMinX, bounds.minY),
        Vec2(colMaxX, bounds.minY),
        Vec2(colMaxX, bounds.maxY),
        Vec2(colMinX, bounds.maxY)
      ]);
      final patchExclusions:Array<Polygon2> = [];
      for (exclusion in design.exclusions) {
        final exclusionBounds = exclusion.bounds();
        final clippedMinX = Math.max(exclusionBounds.minX, colMinX);
        final clippedMaxX = Math.min(exclusionBounds.maxX, colMaxX);
        if (clippedMaxX - clippedMinX <= 1e-9) continue;
        patchExclusions.push(Polygon2([
          Vec2(clippedMinX, exclusionBounds.minY),
          Vec2(clippedMaxX, exclusionBounds.minY),
          Vec2(clippedMaxX, exclusionBounds.maxY),
          Vec2(clippedMinX, exclusionBounds.maxY)
        ]));
      }

      final patchSurface = WorkSurface('${design.id}:patch$col',
        design.frameId,
        design.frame_T_surface,
        patchBoundary,
        patchExclusions,
        {
          tolerance: design.tolerance,
          materialTag: design.materialTag,
          provenance: Provenance(design.provenance.designElementId, SourceKind.Work),
          surfaceFrameId: '${design.surfaceFrameId}:patch$col'
        });
      final patchToolpath = RasterToolpathGenerator.generate(patchSurface,
        toolWidth,
        overlap,
        standoff,
        feedRate,
        leadInOut);

      final midX = (colMinX + colMaxX) * 0.5;
      final patchWidthHalf = (colMaxX - colMinX) * 0.5;

      var best:Null<ReachabilityResult> = null;
      var bestPose:Null<Pose2> = null;
      for (standoffStep in 0...standoffSteps) {
        final d = standoffSteps == 1 ? standoffDistanceMin
          : standoffDistanceMin + (standoffDistanceMax - standoffDistanceMin) * (standoffStep / (standoffSteps - 1));
        for (lateralStep in 0...lateralSteps) {
          final lateral = lateralSteps
            == 1 ? 0.0 : -patchWidthHalf + (2.0 * patchWidthHalf) * (lateralStep / (lateralSteps - 1));
          final candidateLocal = Vec3(midX + lateral, patchCenterY, d);
          final candidatePosMap = map_T_surface.transformPointVec(candidateLocal);
          final wallPointMap = map_T_surface.transformPointVec(Vec3(midX + lateral, patchCenterY, 0.0));

          if (obstacleList.objects.length > 0) {
            final createWorld = makeWorld;
            if (createWorld == null) throw "Work obstacles require a collision backend";
            if (!CollisionClearance.placementClear(obstacleList, candidatePosMap, clearance, createWorld)) continue;
          }

          final yaw = Math.atan2(wallPointMap.y - candidatePosMap.y, wallPointMap.x - candidatePosMap.x);
          final candidateTransform = Transform3.from(candidatePosMap, Quat.fromAxisAngle(Vec3(0.0, 0.0, 1.0), yaw));
          final candidatePose = SpatialOps.toPose2(candidateTransform);
          final base_T_work = candidateTransform.inverse().compose(map_T_surface);
          var collisionChecker:Null<CollisionClearance> = null;
          if (toolCollision != null && toolObstacleList.objects.length > 0) {
            final scene = CollisionDescription();
            for (link in manipulator.robot.links) {
              scene.append(CollisionClearance.shapes(link.id,
                link.collisionShapes));
            }
            final flange = manipulator.model.frameTransform(manipulator.model.frameIndex(manipulator.flangeFrame));
            final prepared:Array<CollisionShape> = [];
            for (i in 0...toolCollision.length) {
              final shape = toolCollision[i];
              final p = shape.position;
              final q = shape.rotation;
              final at = flange.compose(Transform3(p[0], p[1], p[2], q[0], q[1], q[2], q[3]));
              final posed = CollisionShape(shape.geometry, [at.x, at.y, at.z], [at.qx, at.qy, at.qz, at.qw]) {
                name = shape.name == "" ? 'tool$i' : shape.name,
                inflation = shape.inflation
              };
              prepared.push(posed);
            }
            scene.append(CollisionClearance.shapes(manipulator.flangeLink, prepared, true));
            final posedObstacles = toolObstacleList.copy();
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
            final createWorld = makeWorld;
            if (createWorld == null) throw "Work obstacles require a collision backend";
            collisionChecker = CollisionClearance(manipulator, scene, seed, createWorld);
          }
          var result:ReachabilityChecker.ReachabilityResult;
          {
            defer {
              collisionChecker?.world?.dispose();
            }
            result = ReachabilityChecker.check(manipulator, patchToolpath, base_T_work, seed, {
              positionTolerance: positionTolerance,
              orientationTolerance: orientationTolerance,
              maxIterations: 100,
              damping: 0.02,
              toolClearance: collisionChecker,
              toolJointStep: toolJointStep,
              maxToolStep: maxToolStep,
              checkApproach: checkApproach
            });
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
      patches.push(WorkPatch(patchSurface, patchToolpath, bestPose, best.reachableFraction));
    }

    return WorkPatchPlanResult(patches, fullyPlanned);
  }
}
