package materia.motion.robot;

import materia.motion.robot.HomingDriver.HomingObservation;
import materia.motion.robot.HomingDriver.HomingSwitchObservation;
import materia.motion.robot.HomingGroupDriver.HomingGroupTarget;
import std.Int64;

private enum PairedHomingPhase {
  Idle;
  Seek;
  StopAfterSeek;
  Backoff;
  Approach;
  StopAfterCapture;
  Calibrate;
  Return;
  Complete;
  Fault;
}

/**
 * Independent coordinates sharing an installed tool (for example a tensioned
 * wire). Long seeks and release moves preserve their relative displacement.
 * Every individual approach starts only after the entire owner has stopped.
 * This is not coupled-shaft squaring: each contact establishes its own datum.
 */
class PairedHomingCycle implements HomingProcedure {
  final groups:Array<Array<HomingAxis>>;
  var index:Int = 0;
  var phase:PairedHomingPhase = Idle;
  var elapsed:Float = 0;
  var origins:Array<Float> = [];
  var targets:Array<Float> = [];
  var releases:Array<Null<Float>> = [];
  var captures:Array<Null<Float>> = [];
  var capabilities:Array<Bool> = [];
  var baselines:Array<Null<Int>> = [];
  var clocks:Map<Int, String> = Map();
  var timestamps:Map<Int, Int64> = Map();
  var sequences:Map<String, Int64> = Map();
  var edgeCounts:Map<String, Int> = Map();
  var moved:Bool = false;
  public private(set) var fault:Null<String> = null;

  public function new(final driver:HomingGroupDriver, groups:Array<Array<HomingAxis>>) {
    if (driver == null || groups == null || groups.length == 0)
      throw "Paired homing requires a driver and ordered pairs";
    this.groups = [];
    final ids = Map<String, Bool>();
    final joints = Map<Int, Bool>();
    final contacts = Map<String, Bool>();
    final coordinates = Map<String, Bool>();
    final completed = Map<String, Bool>();
    for (group in groups) {
      if (group == null || group.length != 2) throw "Paired homing requires exactly two members per group";
      for (axis in group) {
        if (axis == null || ids.exists(axis.id) || joints.exists(axis.joint) || axis.switches.length != 1)
          throw "Paired homing requires distinct independent axes with one home contact each";
        ids.set(axis.id, true);
        joints.set(axis.joint, true);
        final contact = axis.switches[0];
        if (contacts.exists(contact.id) || coordinates.exists(contact.joint))
          throw "Paired homing requires distinct contacts and physical coordinates";
        contacts.set(contact.id, true);
        coordinates.set(contact.joint, true);
        for (dependency in axis.switches[0].homeAfter) {
          if (!completed.exists(dependency)) throw "Paired homing prerequisites must belong to earlier groups";
        }
      }
      if (group[0].timestep != group[1].timestep || group[0].switches[0].side != group[1].switches[0].side)
        throw "Paired homing requires a common owner timestep and home direction";
      for (axis in group) completed.set(axis.switches[0].joint, true);
      this.groups.push(group.copy());
    }
  }

  public function status():String return '$phase';
  public function axisId():Null<String> return index < groups.length ? [for (a in groups[index]) a.id].join("+") : null;
  public function isComplete():Bool return phase == Complete;
  public function isActive():Bool return phase != Idle && phase != Complete && phase != Fault;

  public function start():Void {
    if (phase != Idle) throw "Paired homing has already started";
    try beginGroup() catch (error:Exception) fail(error);
  }

  public function cancel():Void {
    if (!isActive()) return;
    fault = "Paired homing cancelled";
    phase = Fault;
    stop();
  }

  function fail(error:Exception):Void {
    fault = '$error';
    phase = Fault;
    try stop() catch (_:Exception) {}
    throw error;
  }

  function stop():Void driver.stopGroup([for (a in groups[index]) a.joint], acceleration());
  function acceleration():Float return Math.min(groups[index][0].acceleration, groups[index][1].acceleration);
  function speed(kind:Int):Float {
    var result = Math.POSITIVE_INFINITY;
    for (i in 0...2) {
      final axis = groups[index][i];
      result = Math.min(result,
        if (kind == 0) axis.seekSpeed else if (kind == 1) axis.backoffSpeed else if (capabilities[i])
        axis.capturedApproachSpeed else axis.latchSpeed);
    }
    return result;
  }

  function signal(axis:HomingAxis, o:HomingObservation):HomingSwitchObservation {
    for (s in o.switches) {
      if (s.id == axis.switches[0].id) return s;
    }
    throw "Paired homing is missing its home signal";
  }

  function observe():Array<HomingObservation> {
    final result:Array<HomingObservation> = [];
    for (axis in groups[index]) {
      final o = driver.observe(axis.joint);
      if (o == null) throw "Paired homing has no position observation";
      final s = signal(axis, o);
      final clock = clocks.get(axis.joint);
      final previous = timestamps.get(axis.joint);
      final sequence = sequences.get(s.id);
      final count = edgeCounts.get(s.id);
      if ((clock != null && o.clockId != clock)
        || (previous != null && Int64.compare(o.timestampNs, previous) <= 0)
        || s.clockId != o.clockId || Int64.compare(s.timestampNs, o.timestampNs) > 0
        || Int64.toFloat(Int64.sub(o.timestampNs, s.timestampNs)) > axis.timestep * 1e9 * (1 + 1e-9)
        || (sequence != null && Int64.compare(s.sequence, sequence) <= 0)) {
        throw "Paired homing requires fresh compatible position and switch observations";
      }
      final observedCount = s.closingEdges;
      if (count != null && (observedCount == null || observedCount < count))
        throw "Paired homing edge counter reset";
      clocks.set(axis.joint, o.clockId);
      timestamps.set(axis.joint, o.timestampNs);
      sequences.set(s.id, s.sequence);
      if (observedCount != null) edgeCounts.set(s.id, observedCount);
      result.push(o);
    }
    return result;
  }

  function atRest(observations:Array<HomingObservation>):Bool {
    for (i in 0...2) {
      if (!observations[i].calibrationReady
        || Math.abs(observations[i].velocity) > groups[index][i].latchSpeed * 0.01) {
        return false;
      }
    }
    return true;
  }

  function beginGroup():Void {
    final o = observe();
    if (!atRest(o)) throw "Paired homing must start with the owner at rest";
    captures = [null, null];
    releases = [null, null];
    capabilities = [for (i in 0...2) signal(groups[index][i], o[i]).capturesEdges];
    for (i in 0...2) {
      if (!capabilities[i] && groups[index][i].switches[0].repeatability == 0)
        throw "Zero-repeatability paired homing requires captured edges";
    }
    var pressed = false;
    for (i in 0...2) {
      if (signal(groups[index][i], o[i]).active) pressed = true;
    }
    if (pressed) backoff(o) else seek(o, false);
  }

  function enter(next:PairedHomingPhase, o:Array<HomingObservation>):Void {
    phase = next;
    elapsed = 0;
    moved = false;
    origins = [for (v in o) v.position];
  }

  // Equal SI displacement with common limits gives both axes the same law.
  function equalMove(o:Array<HomingObservation>, direction:Int, distance:Float, velocity:Float):Void {
    for (i in 0...2) {
      final axis = groups[index][i];
      final room = direction < 0 ? o[i].setpointPosition - axis.lowerTravel : axis.upperTravel - o[i].setpointPosition;
      distance = Math.min(distance, room);
    }
    if (!(distance > 0)) throw "Paired homing exhausted physical travel";
    targets = [for (v in o) v.setpointPosition + direction * distance];
    driver.moveGroup([for (i in 0...2) HomingGroupTarget(joint: groups[index][i].joint, position: targets[i])],
      velocity,
      acceleration());
  }

  function seek(o:Array<HomingObservation>, slow:Bool):Void {
    enter(slow ? Approach : Seek, o);
    if (slow) baselines = [for (i in 0...2) signal(groups[index][i], o[i]).closingEdges];
    final side = groups[index][0].switches[0].side;
    equalMove(o, side, Math.POSITIVE_INFINITY, speed(slow ? 2 : 0));
  }

  function backoff(o:Array<HomingObservation>):Void {
    enter(Backoff, o);
    var distance = 0.0;
    for (i in 0...2) {
      final axis = groups[index][i];
      final s = signal(axis, o[i]);
      final side = axis.switches[0].side;
      if (s.active) releases[i] = null;
      else if (releases[i] == null) releases[i] = o[i].position;
      final release = releases[i];
      distance = Math.max(distance, release == null ? axis.releaseSearchDistance : side
        * (o[i].setpointPosition - release) + axis.releaseDistance + axis.positionTolerance);
    }
    equalMove(o, -groups[index][0].switches[0].side, distance, speed(1));
  }

  function collect(o:Array<HomingObservation>, dt:Float):Void {
    for (i in 0...2) {
      final axis = groups[index][i];
      final s = signal(axis, o[i]);
      if (captures[i] != null) continue;
      final baselineVal = baselines[i];
      final baseline = baselineVal ?? -1;
      final countVal = s.closingEdges;
      final count = countVal ?? -1;
      final fresh = s.capturesEdges && baseline >= 0 && count > baseline;
      if (!s.active && !fresh) continue;
      final edgePos = s.edgePosition;
      if (s.capturesEdges && (!fresh || edgePos == null))
        throw "Paired homing capture predates the slow approach or omitted its crossing position";
      if (!s.capturesEdges && (axis.switches[0].repeatability == 0 || dt > axis.timestep * (1 + 1e-9)))
        throw "Paired homing sampling exceeds its repeatability budget";
      captures[i] = s.capturesEdges ? edgePos : o[i].position;
    }
  }

  public function update(dt:Float):Bool {
    if (!Math.isFinite(dt) || dt <= 0) throw "Paired homing update needs a positive finite interval";
    if (!isActive()) return false;
    try {
      final o = observe();
      elapsed += dt;
      for (i in 0...2) {
        final axis = groups[index][i];
        if (signal(axis, o[i]).capturesEdges != capabilities[i]) throw "Paired homing capture capability changed";
        if (elapsed > axis.maximumTravel / axis.latchSpeed + 10 * axis.seekSpeed / axis.acceleration
          || Math.abs(o[i].position - origins[i]) > axis.maximumTravel) {
          throw "Paired homing exceeded its bounded search";
        }
        if (!o[i].calibrationReady || Math.abs(o[i].velocity) > axis.latchSpeed * 0.01
          || Math.abs(o[i].setpointPosition - origins[i]) > axis.positionTolerance) {
          moved = true;
        }
      }
      final rest = atRest(o);
      switch phase {
        case Seek:
          var pressed = false;
          for (i in 0...2) {
            if (signal(groups[index][i], o[i]).active) pressed = true;
          }
          if (pressed) {
            enter(StopAfterSeek, o);
            stop();
          } else if (moved && rest) throw "Paired home seek reached its boundary without a switch";
        case StopAfterSeek:
          if (rest) backoff(o);
        case Backoff:
          var clear = true;
          for (i in 0...2) {
            final axis = groups[index][i];
            if (signal(axis, o[i]).active) releases[i] = null;
            else if (releases[i] == null) releases[i] = o[i].position;
            final release = releases[i];
            if (release == null || axis.switches[0].side * (release - o[i].position)
              < axis.releaseDistance - axis.positionTolerance) {
              clear = false;
            }
          }
          if (moved && rest) {
            for (i in 0...2) {
              if (Math.abs(o[i].setpointPosition - targets[i]) > groups[index][i].positionTolerance)
                throw "Paired backoff stopped before its held target";
            }
            if (clear) seek(o, true) else backoff(o);
          }
        case Approach:
          final before = (captures[0] == null ? 0 : 1) + (captures[1] == null ? 0 : 1);
          collect(o, dt);
          final after = (captures[0] == null ? 0 : 1) + (captures[1] == null ? 0 : 1);
          if (after > before) {
            enter(StopAfterCapture, o);
            stop();
          } else if (moved && rest) throw "Paired slow approach reached its boundary without a capture";
        case StopAfterCapture:
          collect(o, dt);
          if (rest) {
            final c0 = captures[0];
            final c1 = captures[1];
            if (c0 != null && c1 != null) {
              enter(Calibrate, o);
              driver.latch(groups[index][0].switches[0].id, c0, null);
              driver.latch(groups[index][1].switches[0].id, c1, null);
            } else {
              final remaining = c0 == null ? 0 : 1;
              final axis = groups[index][remaining];
              enter(Approach, o);
              // Keep the already captured member stationary; retain the original
              // fresh-edge baselines for the member that has not crossed yet.
              driver.moveGroup([
                HomingGroupTarget(joint: axis.joint,
                  position: axis.switches[0].side < 0 ? axis.lowerTravel : axis.upperTravel)
              ], speed(2), acceleration());
            }
          }
        case Calibrate:
          if (rest) {
            enter(Return, o);
            targets = [for (a in groups[index]) a.home];
            driver.moveGroup([for (a in groups[index]) HomingGroupTarget(joint: a.joint, position: a.home)],
              speed(0), acceleration());
          }
        case Return:
          if (rest && (moved || elapsed > groups[index][0].timestep * 3)) {
            for (i in 0...2) {
              if (Math.abs(o[i].setpointPosition - targets[i]) > groups[index][i].positionTolerance)
                throw "Paired home return stopped before its held target";
            }
            index++;
            if (index == groups.length) phase = Complete else beginGroup();
          }
        case _:
      }
      return isActive();
    } catch (error:Exception) {
      fail(error);
      return false;
    }
  }
}
