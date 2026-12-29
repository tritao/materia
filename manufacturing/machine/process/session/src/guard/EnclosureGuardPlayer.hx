package materia.machine.process.guard;

import RobotKitRuntime;
import materia.motion.trajectory.Trajectory;
import materia.process.guard.EnclosureGuard;
import materia.process.guard.EnclosureGuard.DoorCommand;
import materia.process.guard.EnclosureGuard.GuardFault;
import materia.process.guard.EnclosureGuard.GuardInput;
import materia.process.guard.EnclosureGuard.GuardOutput;
import materia.process.session.AssemblyRobot;
import materia.process.session.SessionBuildContext;
import materia.process.session.SessionCapabilities.SessionRunState;
import materia.process.session.SessionMember;
import materia.project.SceneArtifact.SceneArtifactEnclosureGuard;
import materia.robot.core.RobotSnapshot;
import materia.robot.simulation.Simulation;
import nativekit.sim.SimSession;
import std.thread.Guarded;

private class EnclosureGuardViewState {
  public var playbackRunning = false;
  public var view:EnclosureGuardStatus;

  public function new(initial:EnclosureGuardStatus) {
    this.view = initial;
  }
}

/** Live simulation PLC: measured door switches/velocities, separate lock actuator, and independent door-actuator ownership. */
class EnclosureGuardPlayer implements SessionMember implements SessionRunState {
  public final config:SceneArtifactEnclosureGuard;
  final robot:AssemblyRobot;
  final session:SimSession;
  final simulation:Simulation;
  final robotIndex:Int;
  final doorSpeed:Float;
  final doorAcceleration:Float;
  final cutting:Null<GuardedProcess>;
  final doorIndex:Int;
  final offset:Float;
  final spindleIndices:Array<Int>;
  final axisIndices:Array<Int>;
  var logic:EnclosureGuard;
  var input = GuardInput();
  var output:Null<GuardOutput>;
  var doorTrajectory:Null<Trajectory>;
  var trajectoryTime = 0.0;
  var commanded = 0.0;
  var commandedVelocity = 0.0;
  var driveInitialized = false;
  var feedbackSampled = false;
  var initialized = false;
  var pendingTarget:Null<Float>;
  var doorCommand:DoorCommand = Hold;
  var locked = false;
  var lockCommand = true;
  var lockElapsed = 0.0;
  var boundaryClear = true;
  var faultReset = false;
  var axesStillSeconds = 0.0;
  var spindleStillSeconds = 0.0;
  final viewState:Guarded<EnclosureGuardViewState>;

  public function new(config:SceneArtifactEnclosureGuard,
      robot:AssemblyRobot,
      session:SimSession,
      project:SessionBuildContext,
      simulation:Simulation,
      ?cutting:GuardedProcess) {
    this.config = config;
    this.robot = robot;
    this.session = session;
    this.cutting = cutting;
    this.simulation = simulation;
    if (robot.parts.length == 0) throw "Enclosure actuator has no simulation placement";
    robotIndex = robot.parts[0].robotIndex;
    for (value in [
      config.stroke,
      config.setupSpeedLimit,
      config.timeoutSeconds,
      config.lockTravelSeconds,
      config.linearStandstillTolerance,
      config.rotaryStandstillTolerance,
      config.standstillConfirmationSeconds
    ]) {
      if (!Math.isFinite(value)
        || value <= 0) {
        throw "Enclosure guard needs finite positive travel, timing and feedback policy";
      }
    }
    if (config.standstillConfirmationSeconds
      >= config.timeoutSeconds) {
      throw "Standstill confirmation must fit inside the guard timeout";
    }
    doorIndex = joint(robot, config.doorJoint);
    if (robot.model.joints[doorIndex].type
      != materia.robot.model.JointType.Prismatic) {
      throw "Guard door must be a sliding joint";
    }
    if (config.spindleJoints.length == 0
      || config.axisJoints.length == 0) {
      throw "Enclosure guard needs spindle and axis observations";
    }
    spindleIndices = [for (id in config.spindleJoints) joint(robot, id)];
    axisIndices = [for (id in config.axisJoints) joint(robot, id)];
    if (spindleIndices.contains(doorIndex)
      || axisIndices.contains(doorIndex)) {
      throw "Door cannot be its own hazardous-motion observation";
    }
    final seen = Map<Int, Bool>();
    for (index in spindleIndices.concat(axisIndices)) {
      if (seen.exists(index)) throw "Guard observations must name distinct joints";
      seen.set(index, true);
    }
    for (id in [config.closedSensor, config.openSensor]) {
      final sensors = [for (s in robot.blueprint.sensors) if (s.id == id
        && s.kind == "joint_switch" && s.joint == doorIndex) s];
      if (sensors.length != 1) throw 'Enclosure guard needs measured door switch "$id"';
    }
    final definition = project.assemblyDefinition();
    final placement = project.placement();
    if (definition == null || placement == null) throw "Enclosure guard needs assembly placement";
    offset = placement.joint(config.doorJoint) * project.assemblyUnitMetres();
    final limits = robot.model.joints[doorIndex].limits;
    if (-offset < limits.lower - 1e-8
      || config.stroke - offset > limits.upper + 1e-8) {
      throw "Guard door stroke exceeds mechanical travel";
    }
    doorSpeed = limits.requireVelocity();
    doorAcceleration = limits.requireAcceleration();
    if (!robot.blueprint.processModelJoints.contains(doorIndex)) throw "Enclosure actuator must own its process joint";
    logic = EnclosureGuard(config.setupSpeedLimit, config.timeoutSeconds);
    cutting?.setGuardPermission(false);
    viewState =
      Guarded(EnclosureGuardViewState(EnclosureGuardStatus(makeObservation("Waiting for door feedback",
      offset, 0), false)));
  }
  static function joint(robot:AssemblyRobot, id:String):Int {
    for (j in 0...robot.model.joints.length) {
      if (robot.model.joints[j].id == id) return j;
    }
    throw 'Enclosure guard joint "$id" is missing';
  }
  function switchValue(snapshot:RobotSnapshot, id:String):Null<Bool> {
    for (n in 0...snapshot.sensors.length) {
      final s = snapshot.sensors.get(n);
      if (s.sensorId == id) {
        return (s.values.length == 1
          && Math.isFinite(s.values.get(0))) ? s.values.get(0) >= 0.5 : null;
      }
    }
    return null;
  }
  function stationary(snapshot:RobotSnapshot, indices:Array<Int>):Bool {
    for (j in indices) {
      final tolerance = robot.model.joints[j].type
        == materia.robot.model.JointType.Prismatic
        ? config.linearStandstillTolerance : config.rotaryStandstillTolerance;
      final velocity = snapshot.velocities.get(j);
      if (!Math.isFinite(velocity) || Math.abs(velocity) > tolerance) return false;
    }
    return true;
  }
  public function requestOpen():Void {
    input.openRequest = true;
    input.closeRequest = false;
    input.cutRequest = false;
  }
  public function requestClose():Void {
    input.closeRequest = true;
    input.openRequest = false;
    input.cutRequest = false;
  }
  public function requestCut():Void {
    input.openRequest = false;
    input.closeRequest = false;
    if (cutting != null && cutting.canStartGuardedCut()) input.cutRequest = true;
  }
  public function resetGuard():Void {
    input.openRequest = false;
    input.closeRequest = false;
    input.cutRequest = false;
    faultReset = true;
  }
  public function setBoundaryClear(clear:Bool):Void boundaryClear = clear;

  public function feed():Void {
    final s = robot.robot.snapshot();
    if (session.simulationTime() <= 0) return; // Native switches publish after the first physics tick.
    final closed = switchValue(s, config.closedSensor);
    final open = switchValue(s, config.openSensor);
    feedbackSampled = closed != null
      && open != null && Math.isFinite(s.positions.get(doorIndex)) && Math.isFinite(s.velocities.get(doorIndex));
    input.closed = closed == true;
    input.open = open == true;
    axesStillSeconds = stationary(s, axisIndices) ? Math.min(config.standstillConfirmationSeconds,
      axesStillSeconds + session.fixedTimestep()) : 0;
    spindleStillSeconds = stationary(s, spindleIndices) ? Math.min(config.standstillConfirmationSeconds,
      spindleStillSeconds + session.fixedTimestep()) : 0;
    input.axesStandstill = axesStillSeconds >= config.standstillConfirmationSeconds;
    input.spindleStandstill = spindleStillSeconds >= config.standstillConfirmationSeconds;
    input.axisSpeed = 0;
    for (j in axisIndices) {
      if (robot.model.joints[j].type
        == materia.robot.model.JointType.Prismatic) {
        input.axisSpeed = Math.max(input.axisSpeed,
          Math.abs(s.velocities.get(j)));
      }
    }
    if (closed == null
      || open == null || !Math.isFinite(s.positions.get(doorIndex)) || !Math.isFinite(s.velocities.get(doorIndex))) {
      input.closed = true;
      input.open = true;
    }
    for (j in spindleIndices.concat(axisIndices)) {
      if (!Math.isFinite(s.velocities.get(j))
        || !Math.isFinite(s.positions.get(j))) {
        input.closed = true;
        input.open = true;
      }
    }
    // A requested controlled access stop reports STOPPING through its held state.
    // Emergency-stop/fault states still trip the safety chain immediately.
    input.safetyReady = s.faultCode == 0 && (s.safety == RobotKitRuntimeConstants.RK_SAFETY_READY
      || (cutting != null && cutting.guardedState().interrupted
      && s.safety == RobotKitRuntimeConstants.RK_SAFETY_STOPPING));
    input.boundaryClear = boundaryClear;
    input.cutActive = cutting != null && cutting.guardMotionActive();
    // The lock has its own simulated actuator and delayed feedback. A command is not confirmation.
    final lockMayMove = lockCommand ? input.closed && Math.abs(s.velocities.get(doorIndex))
      <= config.linearStandstillTolerance : input.axesStandstill && input.spindleStandstill;
    if (lockCommand != locked && lockMayMove) {
      lockElapsed += session.fixedTimestep();
      if (lockElapsed >= config.lockTravelSeconds) {
        locked = lockCommand;
        lockElapsed = 0;
      }
    } else {
      lockElapsed = 0;
    }
    input.locked = locked;
    input.reset = faultReset;
    faultReset = false;
    final previousFault = logic.fault;
    final nextOutput = logic.update(input, session.fixedTimestep());
    output = nextOutput;
    lockCommand = nextOutput.lock;
    if (feedbackSampled
      && input.axesStandstill && input.spindleStandstill && nextOutput.fault == None) {
      initialized = true;
    }
    if (nextOutput.fault != None && nextOutput.fault != previousFault
      && (#if wasm (null:Null<String>) #else std.process.Environment.variable("ENCLOSURE_GUARD_TRACE") #end)
      == "1") {
      println("ENCLOSURE_GUARD " + materia.project.CanonicalJson.write({
        phase: '${logic.phase}',
        fault: '${nextOutput.fault}',
        time: session.simulationTime(),
        safety: s.safety,
        faultCode: s.faultCode,
        door: s.positions.get(doorIndex) + offset,
        doorVelocity: s.velocities.get(doorIndex),
        observations: [for (j in spindleIndices.concat(axisIndices)) {
          joint: robot.model.joints[j].id, q: s.positions.get(j), v: s.velocities.get(j)
        }]
      }));
    }
    cutting?.setGuardPermission(nextOutput.allowCut);
    if (!driveInitialized) {
      commanded = s.positions.get(doorIndex);
      driveInitialized = true;
    }
    if (nextOutput.door != doorCommand) {
      doorCommand = nextOutput.door;
      if (doorCommand != Hold) pendingTarget = (doorCommand == OpenDoor ? config.stroke : 0.0) - offset;
    }
    if (nextOutput.fault != None || !input.safetyReady) {
      disposeDoorTrajectory();
      pendingTarget = null;
      commanded = s.positions.get(doorIndex);
      commandedVelocity = 0;
    }
    var trajectory = doorTrajectory;
    // End switches may arrive during deceleration. Finish the bounded profile before
    // starting a newly requested direction; lock engagement also requires measured door standstill.
    final target = pendingTarget;
    if (trajectory == null
      && target != null && Math.abs(s.velocities.get(doorIndex)) <= config.linearStandstillTolerance) {
      pendingTarget = null;
      trajectoryTime = 0;
      trajectory = Trajectory.generateStateToState({
        position: [s.positions.get(doorIndex)],
        velocity: [s.velocities.get(doorIndex)],
        acceleration: [0.0]
      },
        [target],
        {velocity: [doorSpeed * 0.95], acceleration: [doorAcceleration * 0.95], jerk: [doorAcceleration * 20]});
      doorTrajectory = trajectory;
    }
    if (trajectory != null) {
      trajectoryTime = Math.min(trajectory.durationSeconds(), trajectoryTime + session.fixedTimestep());
      final sample = trajectory.evaluate(trajectoryTime);
      commanded = sample.positions[0];
      commandedVelocity = sample.velocities[0];
      if (trajectoryTime >= trajectory.durationSeconds()) disposeDoorTrajectory();
    }
    // Physics feedback and interpolated endpoints can lie a few ulps past a hard stop.
    // Keep the commanded target inside the authored mechanical interval.
    final limits = robot.model.joints[doorIndex].limits;
    commanded = Math.max(limits.lower, Math.min(limits.upper, commanded));
    simulation.driveProcessJoint(robotIndex, doorIndex, commanded, commandedVelocity);
    publishObservation(s);
    cutting?.advanceScenario(this);
  }
  function disposeDoorTrajectory():Void {
    final trajectory = doorTrajectory;
    doorTrajectory = null;
    trajectory?.dispose();
  }

  function makeObservation(message:String,
      position:Float, velocity:Float):EnclosureGuardStatus.EnclosureGuardObservation {
    final currentOutput = output;
    final fault = currentOutput != null && currentOutput.fault != None;
    return {
      phase: '${logic.phase}',
      message: message,
      position: position,
      closed: input.closed,
      open: input.open,
      locked: locked,
      spindleStandstill: input.spindleStandstill,
      axesStandstill: input.axesStandstill,
      canStart: !fault && logic.phase == Secured && cutting != null && cutting.canStartGuardedCut(),
      allowCut: currentOutput != null && currentOutput.allowCut,
      fault: fault,
      interrupted: cutting != null && cutting.guardedState().interrupted,
      feedbackSampled: feedbackSampled,
      initialized: initialized,
      doorMoving: Math.abs(velocity) > config.linearStandstillTolerance
    };
  }
  function publishObservation(snapshot:RobotSnapshot):Void {
    final currentOutput = output;
    final message = if (currentOutput != null && currentOutput.fault != None) {
      switch currentOutput.fault {
        case SafetyChain:
          "Guard stopped: check the E-stop and access boundary.";
        case InvalidFeedback:
          "Guard stopped: door feedback is missing or inconsistent.";
        case GuardLost:
          "Guard stopped: closed or locked confirmation was lost.";
        case StandstillLost:
          "Guard stopped: motion was detected during access.";
        case Timeout:
          "Guard stopped: motion or lock confirmation timed out.";
        case _:
          "Guard stopped: release conflicting requests and reset the guard.";
      }
    } else {
      switch logic.phase {
        case Secured:
          (if (cutting != null && cutting.guardedState().idle) "Idle. Door controls available; no cutting program runs."
            else if (cutting != null && cutting.guardedState().failed)
            "Cut stopped. Reset the simulation before retrying."
            else if (cutting != null && cutting.guardedState().interrupted)
            "Door secured. Reset the simulation before restarting the interrupted cut." else if (cutting != null
            && cutting.guardedState().completed) "Cut completed. Door closed and locked." else if (cutting != null
            && cutting.guardedState().started) "Cut running. Door closed and locked."
            else "Door closed and locked. Ready for Start cut.");
        case Stopping:
          (if (input.locked) "Stopping the machine. Door stays locked until spindle and axes stop."
            else "Waiting for spindle and axis standstill. Door motion and cutting are disabled.");
        case Unlocking:
          "Waiting for unlocked confirmation.";
        case Opening:
          "Opening door. Cutting is disabled.";
        case Open:
          "Door open. Cutting is disabled.";
        case Closing:
          "Closing door. Cutting is disabled.";
        case Locking:
          "Waiting for locked confirmation.";
        case _:
          "Waiting for door feedback.";
      }
    };
    final next = makeObservation(message, snapshot.positions.get(doorIndex) + offset,
      snapshot.velocities.get(doorIndex));
    viewState.withVoid(s -> s.view = EnclosureGuardStatus(next, s.playbackRunning));
  }
  /** The simulation owner already published its image; UI presentation never reads mutable inputs. */
  public function present():Void {}
  /** Called by the transport owner before playback starts or after its worker has stopped. */
  public function setRunning(value:Bool):Void {
    viewState.withVoid(s -> {
      s.playbackRunning = value;
      s.view = s.view.withRunning(value);
    });
  }
  public function status():EnclosureGuardStatus return viewState.with(s -> s.view);
  /** Retiring stops what runs, as before a reset. */
  public function dispose(?releases:Array<() -> Void>):Void beforeReset();

  public function beforeReset():Void {
    disposeDoorTrajectory();
    cutting?.setGuardPermission(false);
  }
  public function reset():Void {
    logic = EnclosureGuard(config.setupSpeedLimit, config.timeoutSeconds);
    input = GuardInput();
    output = null;
    feedbackSampled = false;
    initialized = false;
    disposeDoorTrajectory();
    pendingTarget = null;
    driveInitialized = false;
    commanded = 0;
    commandedVelocity = 0;
    doorCommand = Hold;
    locked = false;
    lockCommand = true;
    lockElapsed = 0;
    boundaryClear = true;
    faultReset = false;
    axesStillSeconds = 0;
    spindleStillSeconds = 0;
    cutting?.setGuardPermission(false);
    publishObservation(robot.robot.snapshot());
  }
}
