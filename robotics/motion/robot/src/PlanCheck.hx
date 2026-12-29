package materia.motion.robot;

import materia.motion.robot.TrajectoryStream.ArrayStreamSegments;
import materia.motion.robot.TrajectoryStream.StreamSegments;
import materia.motion.trajectory.ExecutionPlan;
import materia.motion.trajectory.PlanDiagnostic;
import materia.motion.trajectory.Trajectory;
import materia.robot.model.Actuator;
import materia.robot.model.ActuatorDrive.ServoDrive;
import materia.robot.model.ActuatorDrive.StepperDrive;
import materia.robot.model.DriveLoads;
import materia.robot.model.DriveLoads.AxisLoad;
import materia.robot.model.RobotModel;
import materia.robot.model.SteadyLoads;
import std.Int64;
import std.collections.ReadonlyArray;
import std.collections.ReadonlyMap;

/**
 * What a plan check assumes about the machine and how much it asks of the drives. The friction
 * and force defaults are assumptions, not datasheet values: a hobby-class CNC's linear rails drag
 * a few newtons, and a cutting force depends on the tool, the material and the feed, so a machine
 * that wants either states it.
 */
class PlanCheckOptions {
  /* Share of a drive's torque-speed curve a motor may use: 1 allows the curve itself. */
  /** Declared signed acceleration (rad/s²) of a geared process spindle during this plan.
      Programs must ramp to steady speed before engaging, or supply the actual envelope. */
  public var processAccelerations:Map<String, Float> = Map();
  public var margin:Float = 1.0;
  /** Explicit nonnegative resisting joint loads (N for sliding, Nm for rotary),
      conservatively present throughout this check, including rapid moves.
      Process-only spindles absent from the plan need a separate power/rating check. */
  public var resistingEfforts:Map<String, Float> = Map();
  /** Gravity and friction on the axes, which planning with `RobotModel.coupledLimits(id, steady)` also honours. */
  public var steady:SteadyLoads = SteadyLoads();
  /** A cutting force allowance in N, added against the motion of an axis on feed moves; 0 means none. */
  public var cuttingForce:Float = 0.0;
  /** Moves programmed at no more than this feed (m/s) count as cutting; 0 means no move does. */
  public var cuttingFeedLimit:Float = 0.0;
  /** Worst deviation of the tool from its commanded path the machine tolerates, in metres. */
  public var tolerance:Float = 1e-4;
  /** Longest gap between samples along a plan, in seconds. */
  public var sampleStep:Float = 0.004;
  /** True to reject a plan the check flags (the compiler throws), false to report it. */
  public var rejects:Bool = false;

  public function new() {}

  public function copy():PlanCheckOptions {
    final result = PlanCheckOptions();
    result.margin = margin;
    for (id => effort in resistingEfforts) result.resistingEfforts.set(id, effort);
    for (id => value in processAccelerations) result.processAccelerations.set(id, value);
    result.steady = steady.copy();
    result.cuttingForce = cuttingForce;
    result.cuttingFeedLimit = cuttingFeedLimit;
    result.tolerance = tolerance;
    result.sampleStep = sampleStep;
    result.rejects = rejects;
    return result;
  }
}

/**
 * Checks polynomial motion against the drives of the machine it is for:
 * the torque each motor would need along the plan against what its drive can give (a stepper's
 * pull-out curve, a servo's peak and rated torque), and how far the axes' drives stretch or lag
 * under the plan's forces. It reads the plan's polynomial segments, so the same check serves a
 * simulation and a device.
 *
 * Rack drives use the same load Jacobian as screws and belts; assembled mesh, reducer and hinge
 * allowances reach the accuracy check through the coupling compliance and backlash.
 * The model's actuators, couplings, masses and inertias supply everything: see `DriveLoads`. Joint
 * `jointIds[i]` is plan joint `i`; axes the plan does not move are not checked.
 */
class PlanCheck {
  /** Process-only spindle rating check. Call for every cutting operation before admitting its plan.
      Ratings must be available mechanical power/torque at the commanded rpm, not input kVA. */
  public static function spindle(operation:String,
      powerW:Float, torqueNm:Float, availableW:Float, availableNm:Float):Void {
    for (v in [powerW, torqueNm,
      availableW, availableNm]) {
      if (!Math.isFinite(v) || v < 0) throw operation + ": invalid spindle rating/load";
    }
    if (powerW > availableW || torqueNm
      > availableNm) {
      throw operation + ": spindle power/torque exceeded (" + powerW + " W, " + torqueNm + " Nm)";
    }
  }

  public final options:PlanCheckOptions;
  internal var gears:GearCheckState;
  final loads:Array<AxisLoad> = [];
  final planJoint:Array<Int> = [];
  final modelJoint:Array<Int> = [];
  final slotActuators:Array<Actuator> = [];
  /** The first axis each actuator serves, which names it in diagnostics. */
  final slotAxes:Array<String> = [];
  /** Per axis, the actuator slot of each of its motors. */
  final motorSlots:Array<Array<Int>> = [];
  final jointIds:Array<String>;
  /** The way each axis last moved, to see a reversal between plans. */
  internal final lastDirection:Array<Float>;

  public function new(final model:RobotModel, jointIds:Array<String>, ?options:PlanCheckOptions) {
    if (model == null || jointIds == null) throw "A plan check needs a model and its joint ids";
    gears = GearCheckState(model);
    this.jointIds = jointIds.copy();
    this.options = options?.copy() ?? PlanCheckOptions();
    for (id => effort in this.options.resistingEfforts) {
      if (!jointIds.contains(id)
        || !Math.isFinite(effort) || effort < 0) {
        throw 'Invalid resisting effort for planned joint $id';
      }
    }
    for (load in DriveLoads.of(model, this.options.steady, jointIds)) {
      final index = jointIds.indexOf(load.axis);
      if (index < 0) continue;
      loads.push(load);
      planJoint.push(index);
      modelJoint.push([for (joint in model.joints) joint.id].indexOf(load.axis));
    }
    lastDirection = [for (_ in loads) 0.0];
    // One slot per actuator, in order of first use: a motor that serves several axes has one.
    for (load in loads) {
      final slots:Array<Int> = [];
      for (motor in load.motors) {
        var slot = slotActuators.indexOf(motor.actuator);
        if (slot < 0) {
          slot = slotActuators.length;
          slotActuators.push(motor.actuator);
          slotAxes.push(load.axis);
        }
        slots.push(slot);
      }
      motorSlots.push(slots);
    }
  }

  static final EMPTY_GEAR_CONTRIBUTIONS:{
    final velocity:ReadonlyMap<Int, Float>,
    final acceleration:ReadonlyMap<Int, Float>
  } = {
    velocity: Map<Int, Float>(),
    acceleration: Map<Int, Float>()
  };

  function resolveMasterMotion(segments:StreamSegments,
      segment:Int,
      degree:Int,
      tau:Float,
      joint:Int,
      masterCache:Map<Int, {velocity:Float, acceleration:Float}>):{
        velocity:Float,
        acceleration:Float
      } {
    final cached = masterCache.get(joint);
    if (cached != null) return cached;
    var v = 0.0, a = 0.0;
    final process = gears.processVelocity(joint);
    if (process != null) {
      final id = model.joints[joint].id, alpha = options.processAccelerations.get(id);
      if (alpha == null
        || !Math.isFinite(alpha)) {
        throw 'Electronic gear master $id needs a declared process acceleration';
      }
      v = process;
      a = alpha;
    } else {
      final master = jointIds.indexOf(model.joints[joint].id);
      if (master < 0) throw 'Electronic gear master ${model.joints[joint].id} is absent from the plan';
      for (power in 1...degree + 1) {
        final coefficient = segments.coefficient(segment, master, power);
        v += power * coefficient * Math.pow(tau, power - 1);
        if (power >= 2) a += power * (power - 1) * coefficient * Math.pow(tau, power - 2);
      }
    }
    final terms = gears.active.get(joint);
    if (terms != null) {
      for (term in terms) {
        final motion = resolveMasterMotion(segments, segment, degree, tau, term.master, masterCache);
        v += term.ratio * motion.velocity;
        a += term.ratio * motion.acceleration;
      }
    }
    final result = {velocity: v, acceleration: a};
    masterCache.set(joint, result);
    return result;
  }

  function gearContributions(segments:StreamSegments, segment:Int, tau:Float):{
    final velocity:ReadonlyMap<Int, Float>,
    final acceleration:ReadonlyMap<Int, Float>
  } {
    var hasActive = false;
    for (_ in gears.active.keys()) {
      hasActive = true;
      break;
    }
    if (!hasActive) return EMPTY_GEAR_CONTRIBUTIONS;
    final degree = segments.degree(segment);
    final gearV:Map<Int, Float> = Map(), gearA:Map<Int, Float> = Map();
    final masterCache:Map<Int, {velocity:Float, acceleration:Float}> = Map();
    for (follower => terms in gears.active) {
      var v = 0.0, a = 0.0;
      for (term in terms) {
        final motion = resolveMasterMotion(segments, segment, degree, tau, term.master, masterCache);
        v += term.ratio * motion.velocity;
        a += term.ratio * motion.acceleration;
      }
      if (!jointIds.contains(model.joints[follower].id))
        throw 'Electronic gear follower ${model.joints[follower].id} is absent from the additive plan';
      gearV.set(follower, v);
      gearA.set(follower, a);
    }
    return {velocity: gearV, acceleration: gearA};
  }

  internal function observePlanAnchor(plan:ExecutionPlan, clock:Int64):Void {
    observeAnchor(CheckedPlanSegments(plan), clock);
  }

  /** Observe just the direction at the actual anchor, after replaying its process events. */
  function observeAnchor(segments:StreamSegments, clock:Int64):Void {
    var lo = 0;
    var hi = segments.count();
    while (lo + 1 < hi) {
      final mid = lo + ((hi - lo) / 2).toInt();
      if (Int64.compare(segments.startNs(mid), clock) <= 0) lo = mid;
      else hi = mid;
    }
    final tau = Int64.toFloat(clock - segments.startNs(lo)) * 1e-9;
    final gear = gearContributions(segments, lo, tau);
    final degree = segments.degree(lo);
    for (axis in 0...loads.length) {
      var velocity = 0.0;
      for (power in 1...degree + 1) {
        velocity += power * segments.coefficient(lo, planJoint[axis], power) * Math.pow(tau,
          power - 1);
      }
      final extra = gear.velocity.get(modelJoint[axis]);
      if (extra != null) velocity += extra;
      if (velocity > 1e-9) lastDirection[axis] = 1.0;
      else if (velocity < -1e-9) lastDirection[axis] = -1.0;
    }
  }

  function resistingEffort(id:String):Float {
    final effort = options.resistingEfforts.get(id);
    return effort ?? 0;
  }

  /** A check for another planning thread: the same machine, with no memory of earlier plans. */
  public function fork():PlanCheck return PlanCheck(model, jointIds, options);

  /** A private candidate may change this copy without advancing its source checker. */
  public function checkpoint():PlanCheck {
    final result = fork();
    result.gears = gears.copy();
    for (axis in 0...lastDirection.length) result.lastDirection[axis] = lastDirection[axis];
    return result;
  }

  public function checkCaptured(plan:ExecutionPlan, opIndex:Int, feed:Float):{
    result:PlanCheckResult,
    history:PlanCheckHistory
  } {
    final history = PlanCheckHistory(checkpoint(), plan);
    final result = checkSegments(CheckedPlanSegments(plan),
      opIndex,
      feed,
      plan.events,
      (time, axis, direction) -> history.record(time, axis, direction));
    return {result: result, history: history};
  }

  /** Whether any axis of the plan has a motor to check. */
  public function checks():Bool return loads.length > 0;

  /** The checked axes' loads, for reports. */
  public function axisLoads():ReadonlyArray<AxisLoad> return loads;

  /** Checks `plan`, made from op `opIndex` at programmed speed `feed` (m/s, 0 when not a path move). */
  public function check(plan:ExecutionPlan, opIndex:Int, feed:Float):PlanCheckResult {
    return checkSegments(CheckedPlanSegments(plan), opIndex, feed, plan.events);
  }

  /** Direct moves and live servo chunks use the same drive and accuracy checks as programs. */
  public function checkTrajectory(trajectory:Trajectory,
      opIndex:Int = -1,
      feed:Float = 0.0):PlanCheckResult return checkSegments(ArrayStreamSegments(trajectory.segments()),
    opIndex,
    feed);

  public function checkSegments(segments:StreamSegments,
      opIndex:Int = -1,
      feed:Float = 0.0,
      ?events:ReadonlyArray<materia.motion.event.TimedEvent>,
      ?recordDirection:(Float, Int, Float) -> Void):PlanCheckResult {
    if (segments.jointCount() != jointIds.length) throw "Plan check joint count mismatch";
    final ordered = events?.copy() ?? [];
    // Stable order is essential for atomic begin/term/engage groups at one timestamp.
    for (i in 1...ordered.length) {
      if (Int64.compare(ordered[i - 1].timeNs,
        ordered[i].timeNs) > 0) {
        throw "Plan check needs ordered process events";
      }
    }
    var eventIndex = 0;
    final gearSpeedWorst:Map<String, PlanDiagnostic> = Map();
    final count = segments.count();
    final stride = ExecutionPlan.COEFFICIENT_STRIDE;
    final cutting = options.cuttingFeedLimit > 0.0 && feed > 0.0 && feed <= options.cuttingFeedLimit;
    // Per motor (an actuator, however many axes it serves): worst ratio and where, samples over, and
    // the sum of squares for a servo's RMS.
    final motorCount = slotActuators.length;
    final worstRatio = [for (_ in 0...motorCount) 0.0];
    final worstTorque = [for (_ in 0...motorCount) 0.0];
    final worstAvailable = [for (_ in 0...motorCount) 0.0];
    final worstTime = [for (_ in 0...motorCount) 0.0];
    final over = [for (_ in 0...motorCount) 0];
    final squares = [for (_ in 0...motorCount) 0.0];
    final torques = [for (_ in 0...motorCount) 0.0];
    final speeds = [for (_ in 0...motorCount) 0.0];
    final drags = [for (_ in 0...motorCount) 0.0];
    final slotOver = [for (_ in 0...motorCount) false];
    final worstDeviation = [for (_ in loads) 0.0];
    final worstDeviationTime = [for (_ in loads) 0.0];
    final firstDirection = [for (_ in loads) 0.0];
    final lastSeen = [for (_ in loads) 0.0];
    final reversed = [for (_ in loads) false];
    // Lost motion per axis: while every motor of an axis is over its curve and all of them are steppers, the
    // rotors have lost sync and the axis does not advance, so it falls behind by what the plan commands.
    final lostTimes:Array<Array<Float>> = [for (_ in loads) []];
    final lostValues:Array<Array<Float>> = [for (_ in loads) []];
    final lostCumulative = [for (_ in loads) 0.0];
    final wasLosing = [for (_ in loads) false];
    var duration = 0.0;
    final c = [for (_ in 0...loads.length) [for (_ in 0...stride) 0.0]];
    final velocities = [for (_ in loads) 0.0];
    final accelerations = [for (_ in loads) 0.0];
    for (segment in 0...count) {
      final length = Int64.toFloat(segments.durationNs(segment)) * 1e-9;
      final begin = Int64.toFloat(segments.startNs(segment)) * 1e-9;
      final degree = segments.degree(segment);
      final steps = Math.max(1.0, Math.ceil(length / options.sampleStep)).toInt();
      final step = length / steps;
      duration += length;
      for (axis in 0...loads.length) {
        for (power in 0...degree + 1) c[axis][power] = segments.coefficient(segment, planJoint[axis], power);
      }
      final times = [for (i in 0...steps + 1) step * i];
      // Check both sides of every gear/process event, including short intervals between grid samples.
      for (event in ordered) {
        final time = Int64.toFloat(event.timeNs) * 1e-9 - begin;
        if (time >= 0 && time <= length) {
          times.push(time);
          if (time > 0) times.push(Math.max(0, time - 1e-10));
        }
      }
      std.Comparison.sort(times);
      final samples:Array<Float> = [];
      for (time in times) {
        if (samples.length == 0 || time > samples[samples.length - 1]) samples.push(time);
      }
      for (sample in 0...samples.length) {
        final tau = samples[sample];
        final weight = ((sample
          > 0 ? tau - samples[sample - 1] : 0) + (sample + 1 < samples.length ? samples[sample + 1] - tau : 0)) * 0.5;
        while (eventIndex < ordered.length && Int64.toFloat(ordered[eventIndex].timeNs) * 1e-9 <= begin + tau + 1e-15) {
          final event = ordered[eventIndex++];
          gears.observe(event.channel, event.value);
        }
        // Physical velocity/acceleration include the measured-master contribution. The polynomial
        // remains the additive part; this does not turn a programmable relation into a model coupling.
        final gear = gearContributions(segments, segment, tau);
        final gearV = gear.velocity;
        final gearA = gear.acceleration;
        for (slot in 0...motorCount) {
          torques[slot] = 0.0;
          speeds[slot] = 0.0;
          drags[slot] = 0.0;
        }
        for (axis in 0...loads.length) {
          final load = loads[axis];
          final coefficient = c[axis];
          final resisting = load.friction + resistingEffort(load.axis) + ((cutting
            && load.sliding) ? options.cuttingForce : 0.0);
          var velocity = 0.0;
          var acceleration = 0.0;
          for (power in 1...degree + 1) {
            velocity += power * coefficient[power] * Math.pow(tau, power - 1);
            if (power >= 2) acceleration += power * (power - 1) * coefficient[power] * Math.pow(tau, power - 2);
          }
          final joint = modelJoint[axis];
          final extraV = gearV.get(joint);
          final extraA = gearA.get(joint);
          if (extraV != null && extraA != null) {
            velocity += extraV;
            acceleration += extraA;
            final limit = model.coupledLimits(load.axis, options.steady).requireVelocity();
            if (Math.abs(velocity) > limit * (1 + 1e-6)) {
              final previous = gearSpeedWorst.get(load.axis);
              if (previous == null || Math.abs(velocity) > previous.value) {
                gearSpeedWorst.set(load.axis,
                  PlanDiagnostic(PlanDiagnosticKind.GearSpeed,
                  opIndex,
                  load.axis,
                  load.axis,
                  {timeSeconds: begin + tau, value: Math.abs(velocity), limit: limit, samples: 1}));
              }
            }
          }
          velocities[axis] = velocity;
          accelerations[axis] = acceleration;
          final direction = if (velocity > 1e-9) 1.0 else if (velocity < -1e-9) -1.0 else 0.0;
          if (direction != 0.0) {
            if (firstDirection[axis] == 0.0) firstDirection[axis] = direction;
            if (lastSeen[axis] != 0.0 && lastSeen[axis] != direction) reversed[axis] = true;
            if (recordDirection != null && lastSeen[axis] != direction) recordDirection(begin + tau, axis, direction);
            lastSeen[axis] = direction;
          }
          // A motor on several axes (CoreXY) takes the sum of what each axis asks of it.
          for (index in 0...load.motors.length) {
            final motor = load.motors[index];
            final slot = motorSlots[axis][index];
            torques[slot] += load.motorTorqueWithoutDrag(motor, velocity, acceleration, resisting);
            speeds[slot] += motor.ratio * velocity;
            if (Math.abs(motor.ratio * velocity) > 1e-12) drags[slot] += motor.drag;
          }
        }
        for (slot in 0...motorCount) {
          final actuator = slotActuators[slot];
          final speed = speeds[slot];
          final torque = torques[slot]
            + (if (speed > 1e-12) drags[slot] else if (speed < -1e-12) -drags[slot] else 0.0);
          final available = options.margin * actuator.torqueCurve().torqueAt(speed);
          final ratio = if (Math.abs(torque) > 1e-12)(if (available > 0.0) Math.abs(torque) / available else 1e9)
            else 0.0;
          squares[slot] += torque * torque * weight;
          slotOver[slot] = ratio > 1.0 + 1e-6;
          if (ratio > worstRatio[slot]) {
            worstRatio[slot] = ratio;
            worstTorque[slot] = Math.abs(torque);
            worstAvailable[slot] = available;
            worstTime[slot] = begin + tau;
          }
          if (slotOver[slot]) over[slot]++;
        }
        final forces = [for (axis in 0...loads.length) loads[axis].force(velocities[axis],
          accelerations[axis],
          loads[axis].friction + resistingEffort(loads[axis].axis) + ((cutting
          && loads[axis].sliding) ? options.cuttingForce : 0.0))];
        final elastic = loads.length > 0 && loads[0].elastic != null ? loads[0].elastic.deflections(forces) : [];
        for (axis in 0...loads.length) {
          final load = loads[axis];
          final velocity = velocities[axis];
          var losing = load.motors.length > 0;
          for (index in 0...load.motors.length) {
            final slot = motorSlots[axis][index];
            if (!slotOver[slot] || !((slotActuators[slot].drive) is StepperDrive)) losing = false;
          }
          if (losing) {
            if (!wasLosing[axis]) {
              lostTimes[axis].push(begin + tau);
              lostValues[axis].push(lostCumulative[axis]);
            }
            lostCumulative[axis] += velocity * weight;
            lostTimes[axis].push(begin + tau);
            lostValues[axis].push(lostCumulative[axis]);
          } else if (wasLosing[axis]) {
            lostTimes[axis].push(begin + tau);
            lostValues[axis].push(lostCumulative[axis]);
          }
          wasLosing[axis] = losing;
          if (load.stiffness > 0.0) {
            final deviation = Math.abs(elastic[axis]);
            if (deviation > worstDeviation[axis]) {
              worstDeviation[axis] = deviation;
              worstDeviationTime[axis] = begin + tau;
            }
          }
        }
      }
    }
    final diagnostics:Array<PlanDiagnostic> = [];
    final slips:Array<PlanSlip> = [];
    var overallRatio = 0.0;
    var overallMotor = "";
    var overallDeviation = 0.0;
    var overallAxis = "";
    for (slot in 0...motorCount) {
      final actuator = slotActuators[slot];
      final ratio = Math.min(worstRatio[slot], 1e9);
      if (ratio > overallRatio) {
        overallRatio = ratio;
        overallMotor = actuator.id;
      }
      if (over[slot] > 0) {
        final servo = (actuator.drive is ServoDrive);
        diagnostics.push(PlanDiagnostic(servo
          ? PlanDiagnosticKind.ServoPeakTorque : PlanDiagnosticKind.StepperStall,
          opIndex,
          actuator.id,
          slotAxes[slot],
          {
            timeSeconds: worstTime[slot],
            value: worstTorque[slot],
            limit: worstAvailable[slot],
            samples: over[slot]
          }));
      }
      final drive = actuator.drive as? ServoDrive;
      if (drive != null && duration > 0.0) {
        final rms = Math.sqrt(squares[slot] / duration);
        final rated = options.margin * drive.ratedTorque;
        if (rms > rated * (1.0 + 1e-6)) {
          diagnostics.push(PlanDiagnostic(PlanDiagnosticKind.ServoRatedTorque,
            opIndex,
            actuator.id,
            slotAxes[slot],
            {timeSeconds: 0.0, value: rms, limit: rated, samples: 1}));
        }
      }
    }
    for (axis in 0...loads.length) {
      final load = loads[axis];
      if (lostTimes[axis].length > 0 && lostCumulative[axis] != 0.0) {
        final first = load.motors[0];
        final rawDrive = first.actuator.drive;
        if (rawDrive == null) throw "Missing actuator drive";
        final drive = rawDrive as? StepperDrive ?? throw Exception("Expected StepperDrive");
        final steps = Math.abs(lostCumulative[axis] * first.ratio) / (2.0 * Math.PI / drive.fullStepsPerRevolution);
        slips.push(PlanSlip(load.axis,
          [for (motor in load.motors) motor.actuator.id],
          lostTimes[axis],
          lostValues[axis],
          steps));
      }
      if (load.stiffness > 0.0) {
        // A reversal at the start of this plan, against how the axis last moved, or inside it, loses the nut's backlash.
        final startsReversed = lastDirection[axis] != 0.0
          && firstDirection[axis] != 0.0 && lastDirection[axis] != firstDirection[axis];
        final deviation = worstDeviation[axis] + ((reversed[axis] || startsReversed) ? load.backlash : 0.0);
        if (deviation > overallDeviation) {
          overallDeviation = deviation;
          overallAxis = load.axis;
        }
        if (deviation > options.tolerance) {
          diagnostics.push(PlanDiagnostic(PlanDiagnosticKind.Accuracy,
            opIndex,
            load.axis,
            load.axis,
            {timeSeconds: worstDeviationTime[axis], value: deviation, limit: options.tolerance, samples: 1}));
        }
      } else if (load.backlash > 0.0) {
        final startsReversed = lastDirection[axis] != 0.0
          && firstDirection[axis] != 0.0 && lastDirection[axis] != firstDirection[axis];
        final deviation = (reversed[axis] || startsReversed) ? load.backlash : 0.0;
        if (deviation > overallDeviation) {
          overallDeviation = deviation;
          overallAxis = load.axis;
        }
        if (deviation > options.tolerance) {
          diagnostics.push(PlanDiagnostic(PlanDiagnosticKind.Accuracy,
            opIndex,
            load.axis,
            load.axis,
            {timeSeconds: 0.0, value: deviation, limit: options.tolerance, samples: 1}));
        }
      }
      if (lastSeen[axis] != 0.0) lastDirection[axis] = lastSeen[axis];
    }
    for (diagnostic in gearSpeedWorst) diagnostics.push(diagnostic);
    for (diagnostic in diagnostics) {
      final labels:Array<String> = [];
      for (load in loads) {
        if (diagnostic.kind == PlanDiagnosticKind.Accuracy) {
          if (load.axis == diagnostic.axis) {
            for (label in materia.robot.model.EngineeringAssumptions.labels(load.assumptions,
              PlanDiagnostic.quantities(diagnostic.kind))) {
              if (!labels.contains(label)) labels.push(label);
            }
          }
        } else {
          for (motor in load.motors) {
            if (motor.actuator.id
              == diagnostic.subject) {
              for (label in materia.robot.model.EngineeringAssumptions.labels(motor.assumptions,
                PlanDiagnostic.quantities(diagnostic.kind))) {
                if (!labels.contains(label)) labels.push(label);
              }
            }
          }
        }
      }
      std.Comparison.sort(labels);
      diagnostic.assumed = labels;
    }
    final result = PlanCheckResult(diagnostics, overallRatio, overallMotor, overallDeviation, overallAxis, slips);
    for (load in loads) {
      final limiter = model.coupledLimits(load.axis, options.steady).velocityLimiter;
      if (limiter != "") result.speedLimits.push('${load.axis} limited by $limiter');
    }
    return result;
  }
}

/** Read the native program arrays without copying their coefficients. */
private class CheckedPlanSegments implements StreamSegments {
  final starts:runtime.memory.NativeSpan<Int64>;
  final durations:runtime.memory.NativeSpan<Int64>;
  final degrees:runtime.memory.NativeSpan<Int>;
  final coefficients:runtime.memory.NativeSpan<Float>;

  public function new(final plan:ExecutionPlan) {
    starts = plan.segmentStarts();
    durations = plan.segmentDurations();
    degrees = plan.segmentDegrees();
    coefficients = plan.segmentCoefficients();
  }

  public function count():Int return starts.length();
  public function jointCount():Int return plan.jointCount;
  public function startNs(index:Int):Int64 return starts.get(index);
  public function durationNs(index:Int):Int64 return durations.get(index);
  public function degree(index:Int):Int return degrees.get(index);
  public function coefficient(index:Int, joint:Int, power:Int):Float return coefficients.get((index
    * plan.jointCount + joint) * ExecutionPlan.COEFFICIENT_STRIDE + power);
}
