package materia.cad.blueprint.commands;

import materia.cad.blueprint.commands.BlueprintCommandService;
import materia.cad.blueprint.commands.BlueprintMotionRender.BlueprintMotionKeyframe;
import materia.cad.blueprint.commands.BlueprintMotionSweep.DriverMate;
import materia.cad.blueprint.commands.BlueprintMotionSweep.LoadRecord;
import materia.cad.blueprint.commands.BlueprintMotionSweep.PoseLoad;
import materia.cad.blueprint.commands.BlueprintMotionSweep.SweepBody;
import materia.cad.blueprint.commands.BlueprintMotionSweep.SweepBox;
import materia.cad.blueprint.commands.BlueprintMotionSweep.SweepJoint;
import materia.cad.blueprint.commands.BlueprintMotionSweep.SweepSettings;
import materia.cad.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.component.Blueprint.BlueprintPose;
import materia.component.ComponentRegistry;
import materia.component.MassBudget;
import materia.image.ShadedMeshRenderer.ShadedMeshRenderBackend;
import materia.project.authoring.ComponentAssembly.AssemblyMate;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;

/** A driver joint with its motion limits in mm or degrees, and the factor to metres or radians. */
private struct CycleJoint {
  public final driver:DriverMate;
  public final sweep:SweepJoint;
  public final maxVelocity:Float;
  public final maxAccel:Float;
  public final ratedLoad:Null<Float>;
  public final peakLoad:Null<Float>;
  public final unit:Float;
}

/** One joint's share of a move: a symmetric trapezoid from `from` over `delta` with ramps of `ramp` seconds. */
private struct Profile {
  public final from:Float;
  public final delta:Float;
  public final duration:Float;
  public final ramp:Float;

  function cruise():Float
    return duration > ramp ? delta / (duration - ramp) : 0.0;

  public function position(t:Float):Float {
    if (delta == 0.0 || t <= 0.0) return from;
    if (t >= duration) return from + delta;
    final v = cruise();
    if (t < ramp) return from + 0.5 * v / ramp * t * t;
    if (t <= duration - ramp) return from + v * (t - 0.5 * ramp);
    final left = duration - t;
    return from + delta - 0.5 * v / ramp * left * left;
  }

  public function velocity(t:Float):Float {
    if (delta == 0.0 || t <= 0.0 || t >= duration) return 0.0;
    if (t < ramp) return cruise() * t / ramp;
    if (t <= duration - ramp) return cruise();
    return cruise() * (duration - t) / ramp;
  }

  public function acceleration(t:Float):Float {
    if (delta == 0.0 || t < 0.0 || t > duration) return 0.0;
    if (t < ramp) return cruise() / ramp;
    if (t <= duration - ramp) return 0.0;
    return -cruise() / ramp;
  }
}

/** A planned move between two waypoints, with one profile per joint. */
private struct Move {
  public final duration:Float;
  public final limiting:Int;
  public final profiles:Array<Profile>;
}

/** What one driver joint feels at one pose, before any motion is applied. */
private struct JointPose {
  public final own:PoseLoad;
  public final driven:Array<PoseLoad>;
}

/** The driver joints and what each of them moves. */
private struct Drive {
  public final joints:Array<CycleJoint>;
  public final loads:Array<LoadRecord>;
}

/** Running duty-cycle sums of one joint. */
private final class Duty {
  public var squared:Float = 0.0;
  public var energy:Float = 0.0;
  public var peak:Float = 0.0;
  public var speedAtPeak:Float = 0.0;
  public var peakPower:Float = 0.0;

  public function new() {}

  public function peakAt(load:Float, speed:Float, power:Float):Void {
    if (Math.abs(load) > peak + 1e-9) {
      peak = Math.abs(load);
      speedAtPeak = Math.abs(speed);
    }
    peakPower = Math.max(peakPower, power);
  }
}

/** A colliding pair, accumulated over the samples. */
private final class TrajectoryRecord {
  public var worstVolume:Float = 0.0;
  public var worstQ:Array<Float> = [];
  public var count:Int = 0;

  public function new(public final a:String, public final b:String, public final firstTime:Float,
      public final segment:Int) {}
}

/** Everything accumulated while the trajectory is sampled. Posed shapes are closed within each check. */
private final class CycleRun {
  public final ids:Array<String>;
  public final envelopes = Map<String, SweepBox>();
  public final clashes = Map<String, TrajectoryRecord>();
  public final clashOrder:Array<TrajectoryRecord> = [];
  public final violations:Array<BlueprintLimitViolation> = [];
  public var samples:Int = 0;

  final violated = Map<String, Bool>();
  final sharedVolumes = Map<String, Float>();
  final allowed:Map<String, Float>;

  public function new(public final assembly:EvaluatedAssembly, public final registry:ComponentRegistry,
      public final bodies:Map<String, SweepBody>, public final joints:Array<SweepJoint>,
      public final loads:Array<LoadRecord>, public final settings:SweepSettings, public final checkClashes:Bool) {
    ids = [for (occ in assembly.resolved) occ.id];
    allowed = BlueprintMotionSweep.allowedVolumes(assembly);
  }

  /** Poses the machine at `q`, records envelope, clashes and coupled travel, and returns each joint's loads. */
  public function sample(q:Array<Float>, time:Float, segment:Int, waypoint:Int):Result<Array<JointPose>, String> {
    final posed = try assembly.withJointValues(BlueprintMotionSweep.overrides(joints, q), registry);
    final poses = Map<String, BlueprintPose>();
    for (occ in posed.resolved) {
      if (!occ.pose.isValid()) return Err('Occurrence #${occ.id} has an invalid pose');
      poses.set(occ.id, occ.pose);
    }
    samples++;

    final boxes = Map<String, SweepBox>();
    for (id in ids) {
      final body = bodies.get(id);
      final pose = poses.get(id);
      if (body == null || pose == null) continue;
      final box = body.localBounds.posed(pose);
      boxes.set(id, box);
      final held = envelopes.get(id);
      envelopes.set(id, held == null ? box : held.union(box));
    }

    if (checkClashes) {
      for (found in BlueprintMotionSweep.interference(ids, bodies, poses, boxes, allowed, sharedVolumes)) {
        final key = '${found.a}|${found.b}';
        var record = clashes.get(key);
        if (record == null) {
          record = TrajectoryRecord(found.a, found.b, time, segment);
          clashes.set(key, record);
          clashOrder.push(record);
        }
        record.count++;
        if (found.volume > record.worstVolume) {
          record.worstVolume = found.volume;
          record.worstQ = q;
        }
      }
    }

    // Drivers are checked at their waypoints; only a coupled joint can overshoot between them.
    for (mate in posed.mates) {
      if (!mate.isKinematic()) continue;
      final key = BlueprintMotionSweep.jointKey(mate);
      if (!joints.any(j -> BlueprintMotionSweep.jointKey(j.mate) == key)) checkTravel(key, mate, mate.value, waypoint);
    }

    return Ok([
      for (i in 0...joints.length)
        JointPose(BlueprintMotionSweep.poseLoad(joints[i].mate, loads[i].own, loads[i].ownMassKg, poses, bodies,
        settings), [
          for (r in loads[i].reflections)
            BlueprintMotionSweep.poseLoad(r.mate, r.moved, r.massKg, poses, bodies, settings)
        ])
    ]);
  }

  /** Records `value` once per joint and waypoint when it leaves the mate's declared travel. */
  public function checkTravel(joint:String, mate:AssemblyMate, value:Float, waypoint:Int):Void {
    final min = mate.min;
    final max = mate.max;
    if (!((min != null && value < min - 1e-6) || (max != null && value > max + 1e-6))) return;
    final key = '$waypoint|$joint';
    if (violated.exists(key)) return;
    violated.set(key, true);
    violations.push(BlueprintLimitViolation(joint, waypoint, value.roundTo(6), min, max));
  }
}

/**
 * The timed cycle behind `blueprint.simulate_cycle`: synchronized point-to-point trapezoidal moves through
 * waypoints, sampled over solids compiled once by the caller.
 *
 * Every joint of a move starts and stops together. A joint that does not set the duration ramps with the limiting
 * joint where its own limits allow, which keeps the move a straight line in joint space.
 *
 * A joint's load is the signed force that holds what it moves against gravity, plus friction against its motion
 * and the mass or inertia it accelerates. Coupled joints are reflected by virtual work as in `BlueprintMotionSweep`,
 * with gravity magnitudes added so that balancing joints are not credited. Inertial coupling between independent
 * joints, and centrifugal and Coriolis forces, are not modelled. Clashes are seen only at the sampled times.
 */
final class BlueprintCycleSimulator {
  static inline final DEFAULT_LINEAR_VELOCITY = 500.0;
  static inline final DEFAULT_LINEAR_ACCEL = 2000.0;
  static inline final DEFAULT_ANGULAR_VELOCITY = 180.0;
  static inline final DEFAULT_ANGULAR_ACCEL = 720.0;
  static inline final DEFAULT_FRICTION = 0.15;
  static inline final DEFAULT_INTERVAL = 0.05;
  static inline final DEFAULT_MAX_SAMPLES = 200;

  /** Simulates `assembly`, borrowing one compiled solid per occurrence from `compiledByOcc`. */
  public static function run(assembly:EvaluatedAssembly, registry:ComponentRegistry,
      compiledByOcc:Map<String, CompiledBlueprint>, request:BlueprintSimulateCycleRequest,
      ?path:String, ?renderBackend:ShadedMeshRenderBackend):Result<BlueprintSimulateCycleResult, String> {
    final waypoints = request.waypoints;
    if (waypoints.length < 2) return Err("A cycle needs at least two waypoints");
    final friction = request.frictionCoeff ?? DEFAULT_FRICTION;
    if (!Math.isFinite(friction) || friction < 0.0) return Err("frictionCoeff must be finite and not negative");
    final interval = request.sampleIntervalSeconds ?? DEFAULT_INTERVAL;
    if (!Math.isFinite(interval)) return Err("sampleIntervalSeconds must be finite");

    final solved = try BlueprintMotionSweep.solveTopology(assembly, compiledByOcc);
    final warnings:Array<String> = [];
    final joints = try cycleJoints(solved, request.jointLimits ?? []);
    if (joints.length == 0) return Err("The assembly has no kinematic joint to move");
    final targets = try waypointTargets(joints, waypoints);
    for (i in 0...waypoints.length) {
      final dwell = waypoints[i].dwellSeconds ?? 0.0;
      if (!Math.isFinite(dwell) || dwell < 0.0) return Err('Waypoint $i has an invalid dwellSeconds');
      final scale = waypoints[i].speedScale ?? 1.0;
      if (!(scale > 0.0 && scale <= 1.0)) return Err('Waypoint $i has a speedScale outside (0, 1]');
    }
    final moves = [
      for (k in 0...waypoints.length - 1)
        plan(joints, targets[k], targets[k + 1], waypoints[k + 1].speedScale ?? 1.0)
    ];

    var motionTime = 0.0;
    var dwellTime = 0.0;
    for (move in moves) motionTime += move.duration;
    for (waypoint in waypoints) dwellTime += waypoint.dwellSeconds ?? 0.0;
    final total = motionTime + dwellTime;
    if (total <= 0.0) return Err("The cycle takes no time: no joint moves and no waypoint dwells");

    final bodies = try BlueprintMotionSweep.measure(solved, registry, compiledByOcc);
    final sweeps = [for (joint in joints) joint.sweep];
    final loads = try BlueprintMotionSweep.loadRecords(solved, registry, sweeps, bodies, warnings);
    final state = CycleRun(solved, registry, bodies, sweeps, loads,
      {linearAccel: 0.0, angularAccel: 0.0, friction: friction}, request.checkClashes ?? true);
    for (i in 0...waypoints.length) {
      for (j in 0...joints.length) state.checkTravel(joints[j].sweep.key, joints[j].sweep.mate, targets[i][j], i);
    }

    final grids = schedule(moves, interval.clamp(0.01, 0.5),
      (request.maxSamples ?? DEFAULT_MAX_SAMPLES).clamp(2, 4096), warnings);
    final duty = [for (_ in joints) Duty()];
    var time = 0.0;
    var pose = try state.sample(targets[0], 0.0, 0, 0);
    time += dwell(duty, pose, loads, waypoints[0].dwellSeconds ?? 0.0);

    final segments:Array<BlueprintCycleSegment> = [];
    final limitingTime:Array<Float> = [for (_ in joints) 0.0];
    for (k in 0...moves.length) {
      final move = moves[k];
      final grid = grids[k];
      for (s in 1...grid.length) {
        final t0 = grid[s - 1];
        final t1 = grid[s];
        final q = [for (profile in move.profiles) profile.position(t1)];
        final next = try state.sample(q, time + t1, k, k + 1);
        integrate(duty, Drive(joints, loads), move, pose, next, t0, t1);
        pose = next;
      }
      time += move.duration;
      final pause = waypoints[k + 1].dwellSeconds ?? 0.0;
      time += dwell(duty, pose, loads, pause);
      final moving = move.duration > 0.0;
      if (moving) limitingTime[move.limiting] += move.duration;
      segments.push(BlueprintCycleSegment(k, waypoints[k].label, waypoints[k + 1].label, move.duration.roundTo(6),
        pause.roundTo(6), moving ? joints[move.limiting].sweep.key : null));
    }

    if (!returnsHome(targets)) {
      warnings.push("The cycle does not end where it starts; the return move is not counted");
    }

    var bottleneck = -1;
    for (j in 0...joints.length) {
      if (limitingTime[j] > 0.0 && (bottleneck < 0 || limitingTime[j] > limitingTime[bottleneck] + 1e-9)) {
        bottleneck = j;
      }
    }

    var envelope:Null<SweepBox> = null;
    for (id in state.ids) {
      final box = state.envelopes.get(id);
      if (box != null) envelope = envelope == null ? box : envelope.union(box);
    }

    final clashes = [
      for (record in state.clashOrder)
        BlueprintTrajectoryClash(record.a, record.b, record.firstTime.roundTo(6), record.segment,
        BlueprintMotionSweep.coordinates(sweeps, record.worstQ), record.worstVolume.roundTo(3), record.count)
    ];

    var overloaded = false;
    final metrics:Array<BlueprintActuatorCycleMetrics> = [];
    for (j in 0...joints.length) {
      final joint = joints[j];
      final sums = duty[j];
      final rms = Math.sqrt(sums.squared / total);
      final thermal = joint.ratedLoad != null && rms > joint.ratedLoad;
      final stall = joint.peakLoad != null && sums.peak > joint.peakLoad;
      if (thermal || stall) overloaded = true;
      final prismatic = joint.sweep.prismatic;
      metrics.push(BlueprintActuatorCycleMetrics(joint.sweep.key, joint.sweep.mate.kind, loads[j].massKg.roundTo(6),
        rms.roundTo(6), sums.peak.roundTo(6), sums.speedAtPeak.roundTo(6), sums.peakPower.roundTo(6),
        (sums.energy / total).roundTo(6), prismatic ? "N" : "N*m", prismatic ? "mm/s" : "deg/s", joint.ratedLoad,
        joint.peakLoad, thermal, stall));
    }

    var writtenRenderPath:Null<String> = null;
    final renderOut = request.renderOutputPath;
    if (renderOut != null) {
      final frameCount = (request.renderFrames ?? 4).clamp(2, 8);
      final keyframes = try sampleCycleKeyframes(state, {
        sweeps: sweeps,
        moves: moves,
        targets: targets,
        waypoints: waypoints,
        total: total,
        frameCount: frameCount,
        checkClashes: request.checkClashes ?? true
      });
      _ = try BlueprintMotionRender.renderFilmstripPng(solved, id -> compiledByOcc.get(id), keyframes, renderOut, {
        width: request.renderWidth,
        height: request.renderHeight,
        perspective: request.perspective,
        backend: request.backend
      }, renderBackend);
      writtenRenderPath = renderOut;
    }

    return Ok(BlueprintSimulateCycleResult("component_assembly", path,
      clashes.length == 0 && state.violations.length == 0 && !overloaded, solved.name, total.roundTo(6),
      motionTime.roundTo(6), dwellTime.roundTo(6), (3600.0 / total).roundTo(6),
      bottleneck < 0 ? null : joints[bottleneck].sweep.key,
      bottleneck < 0 ? 0.0 : (100.0 * limitingTime[bottleneck] / motionTime).roundTo(3), state.samples, segments,
      envelope?.toBounds(), clashes, state.violations, metrics, warnings, writtenRenderPath));
  }

  static function sampleCycleKeyframes(state:CycleRun, spec:{final sweeps:Array<SweepJoint>;
  final moves:Array<Move>;
  final targets:Array<Array<Float>>;
  final waypoints:Array<BlueprintCycleWaypoint>;
  final total:Float;
  final frameCount:Int;
  final checkClashes:Bool;
  }):Result<Array<BlueprintMotionKeyframe>, String> {
    final assembly = state.assembly;
    final registry = state.registry;
    final bodies = state.bodies;
    final ids = state.ids;
    final allowed = BlueprintMotionSweep.allowedVolumes(assembly);
    final sharedVolumes = Map<String, Float>();
    final keyframes:Array<BlueprintMotionKeyframe> = [];
    for (k in 0...spec.frameCount) {
      final sampleTime = spec.frameCount <= 1 ? 0.0 : spec.total * (k / (spec.frameCount - 1));
      final q = jointValuesAtTime(spec.moves, spec.targets, spec.waypoints, sampleTime);
      final posed = try assembly.withJointValues(BlueprintMotionSweep.overrides(spec.sweeps, q), registry);
      final poses = Map<String, BlueprintPose>();
      final boxes = Map<String, SweepBox>();
      for (occ in posed.resolved) {
        if (!occ.pose.isValid()) return Err('Occurrence #${occ.id} has an invalid pose');
        poses.set(occ.id, occ.pose);
        final body = bodies.get(occ.id);
        if (body != null) boxes.set(occ.id, body.localBounds.posed(occ.pose));
      }
      final clashingIds:Array<String> = [];
      if (spec.checkClashes) {
        final seen = Map<String, Bool>();
        for (found in BlueprintMotionSweep.interference(ids, bodies, poses, boxes, allowed, sharedVolumes)) {
          if (!seen.exists(found.a)) {
            seen.set(found.a, true);
            clashingIds.push(found.a);
          }
          if (!seen.exists(found.b)) {
            seen.set(found.b, true);
            clashingIds.push(found.b);
          }
        }
      }
      keyframes.push({
        label: 't=${std.text.Numbers.fixed(sampleTime, 2)}s',
        poses: poses,
        clashingIds: clashingIds.length > 0 ? clashingIds : null
      });
    }
    return Ok(keyframes);
  }

  static function jointValuesAtTime(moves:Array<Move>, targets:Array<Array<Float>>,
      waypoints:Array<BlueprintCycleWaypoint>, targetTime:Float):Array<Float> {
    var elapsed = waypoints[0].dwellSeconds ?? 0.0;
    if (targetTime <= elapsed) return targets[0].copy();
    for (k in 0...moves.length) {
      final move = moves[k];
      if (targetTime <= elapsed + move.duration) {
        final local = targetTime - elapsed;
        return [for (profile in move.profiles) profile.position(local)];
      }
      elapsed += move.duration;
      elapsed += waypoints[k + 1].dwellSeconds ?? 0.0;
      if (targetTime <= elapsed) return targets[k + 1].copy();
    }
    return targets[targets.length - 1].copy();
  }

  static function returnsHome(targets:Array<Array<Float>>):Bool {
    final first = targets[0];
    final last = targets[targets.length - 1];
    for (j in 0...first.length) {
      if (Math.abs(first[j] - last[j]) > 1e-9) return false;
    }
    return true;
  }

  static function cycleJoints(assembly:EvaluatedAssembly,
      limits:Array<BlueprintJointMotionLimit>):Result<Array<CycleJoint>, String> {
    final used = Map<String, Bool>();
    final out:Array<CycleJoint> = [];
    for (driver in BlueprintMotionSweep.driverMates(assembly)) {
      final mate = driver.mate;
      final prismatic = mate.kind.trim().toLowerCase() == "prismatic";
      final matching = [for (limit in limits) if (driver.names.contains(limit.joint)) limit];
      if (matching.length > 1) return Err('jointLimits names joint "${driver.key}" twice');
      final limit = matching.length == 1 ? matching[0] : null;
      if (limit != null) used.set(limit.joint, true);
      final usualVelocity = prismatic ? DEFAULT_LINEAR_VELOCITY : DEFAULT_ANGULAR_VELOCITY;
      final usualAccel = prismatic ? DEFAULT_LINEAR_ACCEL : DEFAULT_ANGULAR_ACCEL;
      final velocity = limit?.maxVelocity ?? usualVelocity;
      final accel = limit?.maxAccel ?? usualAccel;
      if (!Math.isFinite(velocity) || velocity <= 0.0 || !Math.isFinite(accel) || accel <= 0.0) {
        return Err('Joint "${driver.key}" needs a positive maxVelocity and maxAccel');
      }
      out.push(CycleJoint(driver,
        SweepJoint(driver.key, mate, prismatic, mate.min ?? mate.home, mate.max ?? mate.home), velocity, accel,
        limit?.ratedLoad, limit?.peakLoad, prismatic ? MassBudget.M_PER_MM : Math.PI / 180.0));
    }
    for (limit in limits) {
      if (!used.exists(limit.joint)) return Err('jointLimits names no driver joint "${limit.joint}"');
    }
    return Ok(out);
  }

  /** The joint coordinates of every waypoint, omitted ones held from the previous waypoint or home. */
  static function waypointTargets(joints:Array<CycleJoint>,
      waypoints:Array<BlueprintCycleWaypoint>):Result<Array<Array<Float>>, String> {
    final out:Array<Array<Float>> = [];
    var held = [for (joint in joints) joint.sweep.mate.home];
    for (i in 0...waypoints.length) {
      final q = held.copy();
      final set = Map<Int, Bool>();
      for (coordinate in waypoints[i].joints) {
        var index = -1;
        for (j in 0...joints.length) {
          if (joints[j].driver.names.contains(coordinate.joint)) index = j;
        }
        if (index < 0) return Err('Waypoint $i names no driver joint "${coordinate.joint}"');
        if (set.exists(index)) return Err('Waypoint $i sets joint "${coordinate.joint}" twice');
        if (!Math.isFinite(coordinate.value)) return Err('Waypoint $i has a value that is not finite');
        set.set(index, true);
        q[index] = coordinate.value;
      }
      out.push(q);
      held = q;
    }
    return Ok(out);
  }

  /** The fastest synchronized move from `from` to `to` with every limit scaled by `scale`. */
  static function plan(joints:Array<CycleJoint>, from:Array<Float>, to:Array<Float>, scale:Float):Move {
    var duration = 0.0;
    var preferred = 0.0;
    var limiting = 0;
    for (j in 0...joints.length) {
      final distance = Math.abs(to[j] - from[j]);
      if (distance <= 1e-9) continue;
      final v = joints[j].maxVelocity * scale;
      final a = joints[j].maxAccel * scale;
      final trapezoid = distance >= v * v / a;
      final ramp = trapezoid ? v / a : Math.sqrt(distance / a);
      final time = trapezoid ? distance / v + ramp : 2.0 * ramp;
      if (time > duration + 1e-12) {
        duration = time;
        preferred = ramp;
        limiting = j;
      }
    }
    final profiles:Array<Profile> = [];
    for (j in 0...joints.length) {
      final delta = to[j] - from[j];
      final distance = Math.abs(delta);
      if (distance <= 1e-9) {
        profiles.push(Profile(from[j], 0.0, duration, 0.0));
        continue;
      }
      // The ramp must be long enough for the acceleration limit and short enough for the velocity limit.
      final a = joints[j].maxAccel * scale;
      final shortest = 0.5 * (duration - Math.sqrt(Math.max(0.0, duration * duration - 4.0 * distance / a)));
      final longest = Math.min(0.5 * duration, duration - distance / (joints[j].maxVelocity * scale));
      profiles.push(Profile(from[j], delta, duration, Math.max(shortest, Math.min(preferred, longest))));
    }
    return Move(duration, limiting, profiles);
  }

  /**
   * The sample times within each move: both ends, every ramp transition of every joint, and even steps of at most
   * `interval` between them. The interval is widened until no more than `limit` poses are sampled.
   */
  static function schedule(moves:Array<Move>, interval:Float, limit:Int, warnings:Array<String>):Array<Array<Float>> {
    final breaks:Array<Array<Float>> = [];
    var mandatory = 1;
    for (move in moves) {
      final times = [0.0];
      if (move.duration > 0.0) {
        final found = [move.duration];
        for (profile in move.profiles) {
          if (profile.delta == 0.0) continue;
          found.push(profile.ramp);
          found.push(move.duration - profile.ramp);
        }
        found.sort((a, b) -> std.Comparison.compare(a, b));
        for (t in found) {
          if (t > times[times.length - 1] + 1e-9) times.push(t);
        }
      }
      mandatory += times.length - 1;
      breaks.push(times);
    }

    function steps(times:Array<Float>, k:Int, step:Float):Int
      return Math.ceil((times[k] - times[k - 1]) / step - 1e-9).max(1);

    var step = interval;
    var count = 0;
    while (true) {
      count = 1;
      for (times in breaks) {
        for (k in 1...times.length) count += steps(times, k, step);
      }
      if (count <= limit || count <= mandatory) break;
      step *= Math.max(1.1, count / limit);
    }
    if (step > interval) warnings.push('maxSamples=$limit widened the sample interval to ${step.roundTo(4)} s');
    if (count > limit) warnings.push('maxSamples=$limit is below the $count waypoint and ramp poses, all sampled');

    return [for (times in breaks) {
      final grid = [times[0]];
      for (k in 1...times.length) {
        final n = steps(times, k, step);
        for (i in 1...n) grid.push(times[k - 1] + (times[k] - times[k - 1]) * i / n);
        grid.push(times[k]);
      }
      grid;
    }];
  }

  /**
   * Adds the interval `t0`..`t1` of `move`, which no ramp transition divides, by the trapezoid rule. Acceleration
   * and direction are those of the interval, so that the jumps at transitions fall between intervals.
   */
  static function integrate(duty:Array<Duty>, drive:Drive, move:Move, start:Array<JointPose>,
      end:Array<JointPose>, t0:Float, t1:Float):Void {
    final joints = drive.joints;
    final loads = drive.loads;
    final middle = 0.5 * (t0 + t1);
    final directions = [for (j in 0...joints.length) move.profiles[j].velocity(middle) * joints[j].unit];
    final accels = [for (j in 0...joints.length) move.profiles[j].acceleration(middle) * joints[j].unit];
    for (j in 0...joints.length) {
      final speed0 = move.profiles[j].velocity(t0);
      final speed1 = move.profiles[j].velocity(t1);
      final load0 = actuatorLoad(j, joints, loads, start[j], directions, accels);
      final load1 = actuatorLoad(j, joints, loads, end[j], directions, accels);
      final power0 = Math.abs(load0 * speed0 * joints[j].unit);
      final power1 = Math.abs(load1 * speed1 * joints[j].unit);
      final half = 0.5 * (t1 - t0);
      duty[j].squared += half * (load0 * load0 + load1 * load1);
      duty[j].energy += half * (power0 + power1);
      duty[j].peakAt(load0, speed0, power0);
      duty[j].peakAt(load1, speed1, power1);
    }
  }

  /** Adds `seconds` at rest, holding against gravity, and returns them. */
  static function dwell(duty:Array<Duty>, pose:Array<JointPose>, loads:Array<LoadRecord>, seconds:Float):Float {
    if (seconds <= 0.0) return 0.0;
    for (j in 0...duty.length) {
      final load = holding(loads[j], pose[j]);
      duty[j].squared += load * load * seconds;
      duty[j].peakAt(load, 0.0, 0.0);
    }
    return seconds;
  }

  /** The signed gravity load of one driver, magnitudes of its own and its coupled joints added. */
  static function holding(load:LoadRecord, pose:JointPose):Float {
    var net = pose.own.hold;
    var size = Math.abs(pose.own.hold);
    for (r in 0...load.reflections.length) {
      final reflected = load.reflections[r].gain * pose.driven[r].hold;
      net += reflected;
      size += Math.abs(reflected);
    }
    return net < 0.0 ? -size : size;
  }

  /**
   * The force or torque of joint `j`. `velocities` and `accels` are those of every driver in SI units, from which a
   * coupled joint's own motion follows.
   */
  static function actuatorLoad(j:Int, joints:Array<CycleJoint>, loads:Array<LoadRecord>, pose:JointPose,
      velocities:Array<Float>, accels:Array<Float>):Float {
    var out = holding(loads[j], pose) + pose.own.friction * sign(velocities[j]) + pose.own.inertia * accels[j];
    for (r in 0...loads[j].reflections.length) {
      final reflection = loads[j].reflections[r];
      final key = BlueprintMotionSweep.jointKey(reflection.mate);
      var velocity = 0.0;
      var accel = 0.0;
      for (i in 0...joints.length) {
        for (other in loads[i].reflections) {
          if (BlueprintMotionSweep.jointKey(other.mate) != key) continue;
          velocity += other.gain * velocities[i];
          accel += other.gain * accels[i];
        }
      }
      final driven = pose.driven[r];
      out += reflection.gain * (driven.friction * sign(velocity) + driven.inertia * accel);
    }
    return out;
  }

  static function sign(value:Float):Float {
    if (value == 0.0) return 0.0;
    return value > 0.0 ? 1.0 : -1.0;
  }
}
