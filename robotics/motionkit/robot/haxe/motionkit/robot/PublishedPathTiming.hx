package motionkit.robot;

import motionkit.planner.JointPathSamples;
import motionkit.planner.PathTimingClockReserve;
import motionkit.planner.PathTimingLimits;
import motionkit.planner.PathTimingStream;
import motionkit.planner.StreamingPathTimingBackend;
import motionkit.planner.TimedPath;
import motionkit.trajectory.ValidationLimits;

/** Transient planning reserve for the published executor clock. Motor-space
 * augmentation happens before this adapter, so every physical row participates.
 * Source geometry and the normal backend/certification/lowering stay unchanged.
 */
class PublishedPathTiming implements StreamingPathTimingBackend {
  final backend:StreamingPathTimingBackend;
  final physical:ValidationLimits;
  final settings:PublishedPathClockSettings;
  public function new(backend:StreamingPathTimingBackend,
      physical:ValidationLimits,
      settings:PublishedPathClockSettings) {
    if (backend == null || physical == null || settings == null
      || !backend.boundsJerk()) {
      throw "Publication timing needs a jerk-limited backend and explicit physical claims";
    }
    this.backend = backend;
    this.physical = physical;
    this.settings = settings;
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
    motionkit.planner.PathLoweringBudget.select(loweringJointTolerances(path.jointCount), loweringTolerances));

  function reserved(path:JointPathSamples, limits:PathTimingLimits):PathTimingLimits {
    if (path == null || limits == null || limits.maxJerk.length != path.jointCount
      || path.jointCount < physical.jointCount) {
      throw "Publication timing needs every joint and augmented motor row";
    }
    if (limits.clockReserve != null) throw "Publication reserve must be applied once after motor augmentation";
    var rate = settings.planningDerivativeBounds();
    var reserve = new PathTimingClockReserve(physical, limits, rate.first, rate.second, settings.derivativeMargin);
    return new PathTimingLimits(limits.maxVelocity,
      limits.maxAcceleration,
      limits.speedCaps,
      limits.startPathSpeed,
      limits.endPathSpeed,
      limits.requireFeasiblePath,
      limits.maxJerk,
      limits.jerkProvenance,
      limits.positionBounds,
      limits.clockAdmission,
      reserve);
  }
}
