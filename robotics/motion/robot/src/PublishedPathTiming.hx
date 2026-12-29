package materia.motion.robot;

import materia.motion.planner.JointPathSamples;
import materia.motion.planner.PathTimingClockReserve;
import materia.motion.planner.PathTimingLimits;
import materia.motion.planner.PathTimingStream;
import materia.motion.planner.StreamingPathTimingBackend;
import materia.motion.planner.TimedPath;
import materia.motion.trajectory.ValidationLimits;

/** Transient planning reserve for the published executor clock. Motor-space
 * augmentation happens before this adapter, so every physical row participates.
 * Source geometry and the normal backend/certification/lowering stay unchanged.
 */
class PublishedPathTiming implements StreamingPathTimingBackend {
  public function new(final backend:StreamingPathTimingBackend,
      final physical:ValidationLimits,
      final settings:PublishedPathClockSettings) {
    if (backend == null || physical == null || settings == null
      || !backend.boundsJerk()) {
      throw "Publication timing needs a jerk-limited backend and explicit physical claims";
    }
  }
  public function boundsJerk():Bool return true;
  public function loweringJointTolerances(count:Int):Array<Float> return [for (value in backend.loweringJointTolerances(count))
    RetimingErrorBudget.nativeAllowance(value)];
  public function time(path:JointPathSamples, limits:PathTimingLimits):TimedPath return prepareStream(path,
    limits,
    path.s.length - 1).drain();
  public function prepareStream(path:JointPathSamples,
      limits:PathTimingLimits,
      maxPendingWindows:Int,
      ?loweringTolerances:Array<Float>):PathTimingStream return backend.prepareStream(path,
    reserved(path, limits),
    maxPendingWindows,
    materia.motion.planner.PathLoweringBudget.select(loweringJointTolerances(path.jointCount), loweringTolerances));

  function reserved(path:JointPathSamples, limits:PathTimingLimits):PathTimingLimits {
    if (path == null || limits == null || limits.maxJerk.length != path.jointCount
      || path.jointCount < physical.jointCount) {
      throw "Publication timing needs every joint and augmented motor row";
    }
    if (limits.clockReserve != null) throw "Publication reserve must be applied once after motor augmentation";
    final rate = settings.planningDerivativeBounds();
    final reserve = PathTimingClockReserve(physical, limits, rate.first, rate.second, settings.derivativeMargin);
    return PathTimingLimits(limits.maxVelocity,
      limits.maxAcceleration,
      limits.speedCaps,
      {
        startPathSpeed: limits.startPathSpeed,
        endPathSpeed: limits.endPathSpeed,
        requireFeasiblePath: limits.requireFeasiblePath,
        maxJerk: limits.maxJerk,
        jerkProvenance: limits.jerkProvenance,
        positionBounds: limits.positionBounds,
        clockAdmission: limits.clockAdmission,
        clockReserve: reserve
      });
  }
}
