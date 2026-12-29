package materia.motion.robot;

import materia.motion.robot.HomingDriver.HomingObservation;
import std.Int64;

private enum HomingPhase {
  Idle;
  AwaitScope;
  Seek;
  StopAfterSeek;
  Backoff;
  Approach;
  AwaitSideHolds;
  StopAfterLatch;
  AwaitRelease;
  AwaitCalibration;
  AwaitScopeEnd;
  Return;
  Complete;
  Fault;
}

/** Sensor-driven homing with controlled stops between every change of direction. */
class HomingCycle implements HomingProcedure {
  final axes:Array<HomingAxis>;
  final sides:Null<materia.robot.runtime.HomingSideControl>;
  var index:Int = 0;
  var phase:HomingPhase = Idle;
  var origin:Float = 0.0;
  var elapsed:Float = 0.0;
  var releasePosition:Null<Float> = null;
  var switchPosition:Null<Float> = null;
  var backoffTarget:Float = 0.0;
  var phaseMoved:Bool = false;
  var captureCapabilities:Array<Bool> = [];
  var approachSpeed:Float = 0.0;
  var captures:Array<Null<Float>> = [];
  var approachEdges:Array<Null<Int>> = [];
  var sequences:Map<String, Int64> = Map();
  var lastTimestamp:Null<Int64> = null;
  var observationClock:Null<String> = null;
  public private(set) var fault:Null<String> = null;

  public function new(final driver:HomingDriver, axes:Array<HomingAxis>,
      ?sides:materia.robot.runtime.HomingSideControl) {
    if (driver == null || axes == null || axes.length == 0) throw "Homing requires a driver and physical axes";
    this.axes = HomingSequence.order(axes);
    this.sides = sides;
    final ids = Map<String, Bool>();
    final joints = Map<Int, Bool>();
    for (axis in this.axes) {
      if (axis == null
        || ids.exists(axis.id) || joints.exists(axis.joint)) {
        throw "Homing requires distinct non-null axes and joints";
      }
      ids.set(axis.id, true);
      joints.set(axis.joint, true);
      if (axis.switches.length > 1) {
        if (sides == null) throw "Multi-side homing requires independent motor holds";
        final drives = Map<String, Bool>();
        for (contact in axis.switches) {
          if (contact.driveJoint == null
            || drives.exists(contact.driveJoint)) {
            throw "Multi-side homing requires distinct motor bindings";
          }
          drives.set(contact.driveJoint, true);
        }
      }
    }
  }

  public function status():String return '$phase';
  public function axisId():Null<String> return index < axes.length ? axes[index].id : null;
  public function isComplete():Bool return phase == Complete;
  public function isActive():Bool return phase != Idle && phase != Complete && phase != Fault;

  public function start():Void {
    if (phase != Idle) throw "Homing cycle has already started";
    try beginAxis() catch (error:Exception) {
      final detail = failAndStop(axes[index], error);
      throw detail != '$error' ? Exception(detail, error) : error;
    }
  }

  function beginAxis():Void {
    final axis = axes[index];
    final observation = driver.observe(axis.joint);
    lastTimestamp = null;
    observationClock = null;
    validateFresh(axis, observation);
    if (Math.abs(observation.velocity) > axis.latchSpeed * 0.01) throw "Homing must start with the axis at rest";
    captures = [for (_ in axis.switches) null];
    releasePosition = null;
    switchPosition = null;
    captureCapabilities = [for (contact in axis.switches) signalFor(contact.id, observation).capturesEdges];
    var captured = true;
    for (i in 0...captureCapabilities.length) {
      if (!captureCapabilities[i]) captured = false;
      if (!captureCapabilities[i]
        && axis.switches[i].repeatability == 0) {
        throw "Zero-repeatability homing requires captured switch edges";
      }
    }
    approachSpeed = captured ? axis.capturedApproachSpeed : axis.latchSpeed;
    if (axis.switches.length > 1) requireSides().beginSquaring([for (contact in axis.switches) contact.id]);
    if (!controlsReady()) enter(AwaitScope, observation);
    else startSeeking(axis, observation);
  }

  public function update(dt:Float):Bool {
    if (!Math.isFinite(dt) || dt <= 0) throw "Homing update requires a finite positive interval";
    if (!isActive()) return false;
    final axis = axes[index];
    try {
      final observation = driver.observe(axis.joint);
      // Stop/hold/counter acknowledgements can precede their confirming state.
      // Progress the controls, but do not consume cached captures during that barrier.
      elapsed += dt;
      final controlsConfirmed = controlsReady();
      final timeout = axis.maximumTravel / axis.latchSpeed + 10 * axis.seekSpeed / axis.acceleration;
      if (elapsed > timeout || Math.abs(observation.position - origin)
        > axis.maximumTravel) {
        throw 'Homing axis "${axis.id}" did not reach its switch within physical travel';
      }
      if (!controlsConfirmed && !observationAdvanced(axis, observation)) return true;
      validateFresh(axis, observation);
      for (i in 0...axis.switches.length) {
        if (signalFor(axis.switches[i].id, observation).capturesEdges
          != captureCapabilities[i]) {
          throw "Homing switch capture capability changed during the cycle";
        }
      }
      final stopped = Math.abs(observation.velocity) <= axis.latchSpeed * 0.01;
      if (!stopped || !observation.calibrationReady
        || Math.abs(observation.position - origin) > axis.positionTolerance) {
        phaseMoved = true;
      }
      switch phase {
        case AwaitScope:
          if (controlsReady()) startSeeking(axis, observation);
        case AwaitSideHolds:
          if (controlsReady()) enter(StopAfterLatch, observation);
        case AwaitRelease:
          if (controlsReady()) latchAndCalibrate(axis);
        case AwaitCalibration:
          if (controlsReady()) finishCalibration(axis);
        case AwaitScopeEnd:
          if (controlsReady()) enter(Return, driver.observe(axis.joint));
        case Seek:
          if (anyActive(axis, observation)) {
            switchPosition = observation.position;
            enter(StopAfterSeek, observation);
          } else if (phaseMoved && stopped
            && observation.calibrationReady) {
            throw "Homing search reached its travel boundary without a switch";
          }
        case StopAfterSeek:
          if (stopped && observation.calibrationReady && controlsReady()) enter(Backoff, observation);
        case Backoff:
          if (anyActive(axis, observation)) releasePosition = null;
          else if (releasePosition == null) releasePosition = observation.position;
          if (phaseMoved && stopped && observation.calibrationReady && controlsReady()) {
            if (Math.abs(observation.setpointPosition - backoffTarget) > axis.positionTolerance)
              throw 'Homing backoff stopped before its planned clearance (axis ${axis.id}, measured ${observation.position}, held ${observation.setpointPosition}, target $backoffTarget, tolerance ${axis.positionTolerance})';
            if (releasePosition != null && axis.switches[0].side * (releasePosition - observation.position)
              >= axis.releaseDistance - axis.positionTolerance) {
              captures = [for (_ in axis.switches) null];
              enter(Approach, observation);
            } else {
              final side = axis.switches[0].side;
              final target = releasePosition == null ? observation.position - side * axis.releaseSearchDistance
                : releasePosition - side * (axis.releaseDistance + axis.positionTolerance);
              planBackoff(axis, observation, target);
            }
          }
        case Approach:
          // Progress the first side's asynchronous hold while the second side
          // is still approaching its switch.
          controlsReady();
          var all = true;
          for (i in 0...axis.switches.length) {
            final signal = signalFor(axis.switches[i].id, observation);
            final baselineValue = approachEdges[i];
            final countValue = signal.closingEdges;
            final baseline:Int = baselineValue ?? -1;
            final count:Int = countValue ?? -1;
            if (count >= 0 && baseline >= 0 && count < baseline) throw "Homing edge counter reset during approach";
            final freshEdge = signal.capturesEdges && baseline >= 0 && count > baseline;
            if ((signal.active || freshEdge) && captures[i] == null) {
              if (signal.capturesEdges
                && signal.edgePosition == null) {
                throw "Captured-edge homing source omitted its crossing position";
              }
              if (signal.edgePosition != null
                && (baseline < 0 || count <= baseline)) {
                throw "Homing closing-edge capture predates the slow approach";
              }
              if (signal.edgePosition == null && axis.switches[i].repeatability
                == 0) {
                throw "Zero-repeatability homing requires captured switch edges";
              }
              if (signal.edgePosition == null
                && dt > axis.timestep * (1 + 1e-9)) {
                throw "Homing sampling interval exceeds its repeatability budget";
              }
              captures[i] = signal.edgePosition ?? observation.position;
              if (axis.switches.length > 1) requireSides().hold(axis.switches[i].id);
            }
            if (captures[i] == null) all = false;
          }
          if (all) enter(controlsReady() ? StopAfterLatch : AwaitSideHolds, observation);
          else if (phaseMoved && stopped && observation.calibrationReady
            && controlsReady()) {
            throw "Homing approach reached its travel boundary without all switches";
          }
        case StopAfterLatch:
          if (stopped && observation.calibrationReady && controlsReady()) {
            sides?.releaseAll();
            if (!controlsReady()) enter(AwaitRelease, observation);
            else latchAndCalibrate(axis);
          }
        case Return:
          if (stopped
            && observation.calibrationReady
            && Math.abs(observation.setpointPosition - axis.home) <= axis.positionTolerance) {
            index++;
            if (index == axes.length) phase = Complete;
            else beginAxis();
          } else if (phaseMoved && stopped && observation.calibrationReady)
            throw 'Homing axis "${axis.id}" return stopped at held coordinate ${observation.setpointPosition}, expected ${axis.home}';
        case _:
      }
      return isActive();
    } catch (error:Exception) {
      final detail = failAndStop(axis, error);
      throw detail != '$error' ? Exception(detail, error) : error;
    }
  }

  function failAndStop(axis:HomingAxis, error:Exception):String {
    final message = '$error';
    final stopFailures:Array<String> = [];
    phase = Fault;
    try driver.stop(axis.joint, axis.acceleration) catch (stopError:Exception) {
      stopFailures.push('stop failed: ${stopError}');
    }
    try releaseSides() catch (releaseError:Exception) {
      stopFailures.push('releaseSides failed: ${releaseError}');
    }
    final detail = stopFailures.length == 0 ? message : '$message (${stopFailures.join("; ")})';
    fault = detail;
    return detail;
  }

  public function cancel():Void {
    if (!isActive()) return;
    phase = Fault;
    final failures:Array<String> = [];
    try driver.stop(axes[index].joint, axes[index].acceleration) catch (error:Exception) {
      failures.push('stop failed: ${error}');
    }
    try releaseSides() catch (error:Exception) {
      failures.push('releaseSides failed: ${error}');
    }
    final detail = failures.length == 0 ? "Homing cancelled" : 'Homing cancelled (${failures.join("; ")})';
    fault = detail;
    if (failures.length > 0) throw detail;
  }

  function requireSides():materia.robot.runtime.HomingSideControl {
    final control = sides;
    if (control == null) throw "Multi-switch homing requires side control";
    return control;
  }

  function controlsReady():Bool {
    return (sides as? materia.robot.runtime.HomingControlReadiness)?.controlsReady() ?? true;
  }

  function startSeeking(axis:HomingAxis, observation:HomingObservation):Void {
    enter(anyActive(axis, observation) ? Backoff : Seek, observation);
  }

  function latchAndCalibrate(axis:HomingAxis):Void {
    for (i in 0...axis.switches.length) {
      final capture = captures[i];
      if (capture == null) throw "Homing has no captured latch position";
      final leaderCapture:Null<Float> = axis.switches.length > 1 ? requireSides().leaderCapture(axis.switches[i].id,
        capture) : null;
      driver.latch(axis.switches[i].id, capture, leaderCapture);
    }
    if (axis.switches.length > 1) requireSides().calibrate([for (contact in axis.switches) contact.id]);
    if (!controlsReady()) enter(AwaitCalibration, driver.observe(axis.joint));
    else finishCalibration(axis);
  }

  function finishCalibration(axis:HomingAxis):Void {
    if (axis.switches.length > 1) requireSides().endSquaring();
    final observation = driver.observe(axis.joint);
    if (!controlsReady()) enter(AwaitScopeEnd, observation);
    else enter(Return, observation);
  }

  function releaseSides():Void {
    if (sides == null) return;
    final cancellation = sides as? materia.robot.runtime.HomingCancellation;
    if (cancellation != null) {
      cancellation.cancelSquaring();
    } else {
      sides.endSquaring();
    }
  }

  function enter(next:HomingPhase, observation:HomingObservation):Void {
    phase = next;
    origin = observation.position;
    elapsed = 0.0;
    phaseMoved = false;
    final axis = axes[index];
    final side = axis.switches[0].side;
    switch next {
      case Seek:
        driver.velocity(axis.joint, side * axis.seekSpeed, axis.acceleration);
      case Backoff:
        final basis = switchPosition ?? observation.position;
        planBackoff(axis, observation, basis - side * axis.releaseSearchDistance);
      case Approach:
        approachEdges = [for (contact in axis.switches) signalFor(contact.id, observation).closingEdges];
        driver.velocity(axis.joint, side * approachSpeed, axis.acceleration);
      case StopAfterSeek, StopAfterLatch:
        driver.stop(axis.joint, axis.acceleration);
      case Return:
        driver.returnHome(axis.joint, axis.home, axis.seekSpeed, axis.acceleration);
      case _:
    }
  }

  function planBackoff(axis:HomingAxis, observation:HomingObservation, target:Float):Void {
    backoffTarget = Math.max(axis.lowerTravel, Math.min(axis.upperTravel, target));
    if (-axis.switches[0].side * (backoffTarget - observation.position)
      <= axis.positionTolerance * 0.01) {
      throw "Homing switch did not release within physical travel";
    }
    origin = observation.position;
    elapsed = 0.0;
    phaseMoved = false;
    driver.moveTo(axis.joint, backoffTarget, axis.backoffSpeed, axis.acceleration);
  }

  function observationAdvanced(axis:HomingAxis, observation:HomingObservation):Bool {
    if (observationClock != null && observation.clockId != observationClock) return true;
    for (contact in axis.switches) {
      final signal = signalFor(contact.id, observation);
      if (signal.clockId != observation.clockId || Int64.compare(signal.timestampNs,
        observation.timestampNs) > 0) {
        return true;
      }
    }
    if (lastTimestamp != null && Int64.compare(observation.timestampNs, lastTimestamp) <= 0) return false;
    for (contact in axis.switches) {
      final signal = signalFor(contact.id, observation);
      final previous = sequences.get(signal.id);
      if (Int64.toFloat(Int64.sub(observation.timestampNs,
        signal.timestampNs)) > axis.timestep * 1e9 * (1 + 1e-9) || (previous != null && Int64.compare(signal.sequence,
        previous) <= 0)) {
        return false;
      }
    }
    return true;
  }

  function validateFresh(axis:HomingAxis, observation:HomingObservation):Void {
    if (observation == null) throw "Homing has no position observation";
    if (observationClock != null
      && observation.clockId != observationClock) {
      throw "Homing observation source clock changed";
    }
    if (lastTimestamp != null && Int64.compare(observation.timestampNs,
      lastTimestamp) <= 0) {
      throw "Homing position observation did not advance";
    }
    for (contact in axis.switches) {
      final signal = signalFor(contact.id, observation);
      final previous = sequences.get(signal.id);
      if (signal.clockId != observation.clockId || Int64.compare(signal.timestampNs,
        observation.timestampNs) > 0 || Int64.toFloat(Int64.sub(observation.timestampNs,
        signal.timestampNs)) > axis.timestep * 1e9 * (1 + 1e-9) || (previous != null && Int64.compare(signal.sequence,
        previous) <= 0)) {
        throw 'Homing switch "${signal.id}" has a stale or incompatible source observation';
      }
    }
    for (contact in axis.switches) {
      final signal = signalFor(contact.id, observation);
      sequences.set(signal.id, signal.sequence);
    }
    lastTimestamp = observation.timestampNs;
    observationClock = observation.clockId;
  }

  function anyActive(axis:HomingAxis, observation:HomingObservation):Bool {
    var active = false;
    for (contact in axis.switches) {
      if (signalFor(contact.id, observation).active) active = true;
    }
    return active;
  }

  function signalFor(id:String,
      observation:HomingObservation):materia.motion.robot.HomingDriver.HomingSwitchObservation {
    for (signal in observation.switches) {
      if (signal != null && signal.id == id) return signal;
    }
    throw 'Homing switch "$id" has no fresh observation';
  }
}
