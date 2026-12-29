package materia.robot.autonomy.safety;

import materia.robot.autonomy.mobile.MobileBase;
import materia.robot.core.StopMode;
import materia.robot.material.ForkState;
import materia.robot.material.Forks;
import materia.robot.material.LoadState;
import materia.robot.mobile.Footprint;
import materia.robot.mobile.FootprintPoint;
import materia.robot.mobile.MotionLimits;
import materia.robot.safety.LoadSafetyConfiguration;
import materia.robot.safety.Safety;
import materia.robot.safety.SafetyPhase;
import materia.robot.safety.SafetyRestriction;
import materia.robot.safety.SafetyState;
import materia.robot.safety.StoppingEnvelope;

/** Applies load- and fork-height-dependent soft limits to one mobile forklift. */
class LoadSafetyPolicy implements Safety {
  public final configuration:LoadSafetyConfiguration;
  var currentState:Null<SafetyState> = null;

  public function new(public final base:MobileBase, public final forks:Forks, ?configuration:LoadSafetyConfiguration) {
    if (base == null || forks == null || base.robot.id()
      != forks.robot.id()) {
      throw "Load safety requires a MobileBase and Forks view over the same robot";
    }
    this.configuration = configuration ?? LoadSafetyConfiguration();
    refresh();
  }

  /** Reads the latest fork and load state, updates MobileBase caps, and returns a snapshot. */
  public function refresh():SafetyState {
    final forkState:ForkState = forks.state();
    final load:LoadState = forks.loadState;
    final limits = forks.config.loadLimits;
    final liftHeight = forkState.lift.position;
    final massRatio = load.payload == null ? 0.0 : clamp01(load.payload.massKg / limits.maxMassKg);
    final liftRatio = raisedLiftRatio(liftHeight, limits.maxLiftHeightMeters, configuration.raisedForkThresholdMeters);
    var speedScale = load.observed ? 1.0 : configuration.unknownLoadSpeedScale;
    var accelerationScale = load.observed ? 1.0 : configuration.unknownLoadAccelerationScale;
    speedScale *= 1.0 - configuration.payloadSpeedReduction * massRatio;
    speedScale *= 1.0 - configuration.raisedForkSpeedReduction * liftRatio;
    accelerationScale *= 1.0 - configuration.payloadAccelerationReduction * massRatio;
    accelerationScale *= 1.0 - configuration.raisedForkAccelerationReduction * liftRatio;

    final violation = limits.violation(load.payload, liftHeight);
    final speedViolation = load.payload != null && load.payload.massKg > limits.maxMassKg;
    final momentViolation = load.payload != null
      && load.payload.massKg * load.payload.centerOfMassForwardMeters > limits.maxLoadMomentKgMeters;
    final heightViolation = liftHeight > limits.maxLiftHeightMeters;
    if (violation != null) {
      speedScale = Math.min(speedScale, 0.1);
      accelerationScale = Math.min(accelerationScale, 0.1);
    }

    final nominal:MotionLimits = base.nominalMotionLimits;
    final effective = MotionLimits(nominal.maxLinearSpeed * speedScale,
      nominal.maxAngularSpeed * speedScale,
      nominal.maxLinearAcceleration * accelerationScale,
      nominal.maxAngularAcceleration * accelerationScale);
    final movingSpeed = Math.abs(base.currentCommand().linear);
    base.applySafetyLimits(effective);
    final wasStopped = base.safetyStopRequired;
    base.applySafetyStop(violation != null);
    if (violation != null && !wasStopped) base.stop(StopMode.Normal);

    final restrictions:Array<SafetyRestriction> = [];
    if (!load.observed) restrictions.push(LoadStateUnknown);
    if (speedViolation || momentViolation) restrictions.push(PayloadLimited(limits.maxMassKg));
    if (heightViolation || liftHeight
      > configuration.raisedForkThresholdMeters) {
      restrictions.push(ForkHeightLimited(limits.maxLiftHeightMeters));
    }
    if (speedScale < 0.999) restrictions.push(SpeedLimited(violation == null ? effective.maxLinearSpeed : 0.0));
    if (violation != null) restrictions.push(StopRequired(violation));

    final phase = if (violation != null) ProtectiveStop else if (restrictions.length == 0) Normal else Restricted;
    final stopping = StoppingEnvelope(movingSpeed,
      configuration.reactionTimeSeconds, effective.maxLinearAcceleration);
    currentState = SafetyState(phase,
      violation == null ? effective.maxLinearSpeed : 0.0,
      stopping,
      restrictions,
      {
        sourceTimestampNs: forkState.sourceTimestampNs,
        receivedTimestampNs: forkState.receivedTimestampNs,
        sourceClockId: forkState.sourceClockId,
        receivedClockId: forkState.receivedClockId
      },
      effective,
      loadFootprint(base.footprint, load, configuration.unknownPayloadMarginMeters));
    return currentState;
  }

  /** Returns the last policy result; call refresh at the application's control frequency. */
  public function state():SafetyState {
    final current = currentState;
    if (current == null) return refresh();
    return current;
  }

  static function raisedLiftRatio(height:Float, maximum:Float, threshold:Float):Float {
    if (height <= threshold) return 0.0;
    if (maximum <= threshold) return 1.0;
    return clamp01((height - threshold) / (maximum - threshold));
  }

  static function clamp01(value:Float):Float return Math.max(0.0, Math.min(1.0, value));

  static function loadFootprint(baseFootprint:Null<Footprint>, load:LoadState, unknownMargin:Float):Null<Footprint> {
    if (load.payload == null && load.observed) return baseFootprint;
    if (baseFootprint == null && load.payload == null) return null;
    var minX = 1.0e300;
    var maxX = -1.0e300;
    var minY = 1.0e300;
    var maxY = -1.0e300;
    if (baseFootprint != null) {
      for (point in baseFootprint.vertices()) {
        minX = Math.min(minX, point.x);
        maxX = Math.max(maxX, point.x);
        minY = Math.min(minY, point.y);
        maxY = Math.max(maxY, point.y);
      }
    }
    if (!load.observed) {
      minX -= unknownMargin;
      maxX += unknownMargin;
      minY -= unknownMargin;
      maxY += unknownMargin;
    }
    if (load.payload != null) {
      final payload = load.payload;
      minX = Math.min(minX, payload.centerOfMassForwardMeters - payload.lengthMeters * 0.5);
      maxX = Math.max(maxX, payload.centerOfMassForwardMeters + payload.lengthMeters * 0.5);
      minY = Math.min(minY, payload.centerOfMassLateralMeters - payload.widthMeters * 0.5);
      maxY = Math.max(maxY, payload.centerOfMassLateralMeters + payload.widthMeters * 0.5);
    }
    return Footprint([
      FootprintPoint(minX, minY),
      FootprintPoint(maxX, minY),
      FootprintPoint(maxX, maxY),
      FootprintPoint(minX, maxY)
    ]);
  }
}
