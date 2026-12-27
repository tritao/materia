package robotkit.simulation;

import NativeKitSim;
import RobotKitRuntime;
import RobotKitSimKit;
import nativekit.sim.MotionType;
import nativekit.sim.SimFrame;
import nativekit.sim.SimSession;
import robotkit.model.CollisionShape;
import robotkit.runtime.HomingSideControl;
import robotkit.runtime.RobotContact;
import robotkit.runtime.RobotRuntime;
import robotkit.runtime.RobotRuntimeBlueprint;
import robotkit.runtime.VirtualDeviceOptions;
import spatialkit.Pose2;
import spatialkit.Transform3;
import std.Int64;

private struct StepObserverEntry {
  public final id:Int;
  public final observer:SimulationStepObserver;
}

/**
 * The robots taking part in one SimKit session.
 *
 * The session's owner (Simulation.inSession()'s caller) advances it, alongside
 * its props and people, and controls its clock (step, start, stop, reset) and
 * its environment (session objects and actors) directly.
 *
 * The object creates RobotRuntime handles but remains their simulation owner:
 * callers should submit through those handles and advance the session once per
 * tick. It is intentionally separate from SimulatedRobot, which is only a
 * live Robot adapter for RobotWorld.
 */
@:allow(robotkit.simulation.SimulationRobotDescBuilder)
@:allow(robotkit.simulation.SimulationDriveControl)
@:allow(robotkit.simulation.SimulationAttachments)
class Simulation implements std.Disposable {
  final owner:Ownedrk_simulation;
  final robots:Array<RobotRuntime> = [];
  final robotBlueprints:Array<RobotRuntimeBlueprint> = [];
  final stepObservers:Array<StepObserverEntry> = [];
  final switchObservers:Map<Int, SimulatedSwitchSensorAdapter> = new Map();
  final powerUpOffsets:Map<Int, Array<Float>> = new Map();
  final powerUpSideDrives:Map<Int, Array<Int>> = new Map();
  var nextStepObserverId = 1;
  public final fixedTimestepSeconds:Float;
  final session:SimSession;
  var sessionObserverId:Int = 0;
  var sessionResetObserverId:Int = 0;
  final fixedTimestepNs:Int64;
  var sourceTimeNs:Int64 = Int64.ofInt(0);
  var disposed:Bool = false;
  var space:Null<SimulationSpace> = null;

  /** Attaches robots to a stopped session the caller owns, steps, and outlives. */
  public function new(session:SimSession) {
    this.session = session;
    fixedTimestepSeconds = session.fixedTimestep();
    fixedTimestepNs = Math.max(1.0, (fixedTimestepSeconds * 1e9).round()).toInt64();
    var attached = RobotKitSimKit.rk_simulation_create_in_session(session.nativeHandle());
    check(attached.status, "simulation.createInSession");
    owner = attached.out_simulation;
    sessionObserverId = session.addStepObserver(afterStep);
    sessionResetObserverId = session.addResetObserver(() -> {
      for (runtime in robots) SimulationEndpoints.beginEpoch(runtime.endpoint);
    });
  }

  /** Attaches robots and lets their drives configure the owned physics world. */
  public static function inSpace(space:SimulationSpace):Simulation {
    var result = new Simulation(space.session);
    result.space = space;
    return result;
  }

  public static function inSession(session:SimSession):Simulation return new Simulation(session);

  /** Robot poses from a frame captured from the session. */
  public function presentFrame(frame:SimFrame):SimulationPresentationSnapshot {
    ensureLive();
    var result = RobotKitSimKit.rk_simulation_present_frame(owner.borrow(), frame.nativeHandle());
    check(result.status, "simulation.presentFrame");
    try {
      return new SimulationPresentationSnapshot(result.out_presentation);
    } catch (error:Exception) {
      result.out_presentation.close();
      throw error;
    }
  }

  /** Adds topology before the first start or step. It joins the session's open topology batch, if there is one. */
  @:borrowed public function addRobot(blueprint:RobotRuntimeBlueprint,
      ?initialPose:Pose2,
      ?virtualDevice:VirtualDeviceOptions,
      ?tool:Array<CollisionShape>,
      ?toolLink:Int,
      ?toolMargin:Float,
      ?toolGap:Float):RobotRuntime {
    return addRobotWithPose(blueprint,
      initialPose == null ? null : SimulationRobotDescBuilder.makePose([initialPose.x, initialPose.y, 0.0],
      [0.0, 0.0, Math.sin(initialPose.yaw * 0.5), Math.cos(initialPose.yaw * 0.5)]),
      virtualDevice,
      null,
      null,
      tool,
      toolLink,
      toolMargin,
      toolGap);
  }

  /** Adds a robot with a resettable 3D pose. Tool padding defaults to a proximity
   * gap; pass toolMargin to make it physical.
   */
  @:borrowed public function addRobotAtPose(blueprint:RobotRuntimeBlueprint,
      position:Array<Float>,
      rotation:Array<Float>,
      ?virtualDevice:VirtualDeviceOptions,
      ?linkCollisionBoxes:Array<Null<Array<Float>>>,
      ?closures:Array<SimulationClosure>,
      ?tool:Array<CollisionShape>,
      ?toolLink:Int,
      ?toolMargin:Float,
      ?toolGap:Float,
      holdAtRest:Bool = false,
      ?linkExcludes:Array<Int>,
      ?restContactGroup:Int64):RobotRuntime {
    if (position == null || position.length != 3 || rotation == null || rotation.length
      != 4) {
      throw "Simulation.addRobotAtPose requires a three-component position and four-component rotation";
    }
    return addRobotWithPose(blueprint,
      SimulationRobotDescBuilder.makePose(position, rotation),
      virtualDevice,
      linkCollisionBoxes,
      closures,
      tool,
      toolLink,
      toolMargin,
      toolGap,
      holdAtRest,
      linkExcludes,
      restContactGroup);
  }

  function addRobotWithPose(blueprint:RobotRuntimeBlueprint,
      initialPose:Null<rk_simulation_pose>,
      ?virtualDevice:VirtualDeviceOptions,
      ?linkCollisionBoxes:Array<Null<Array<Float>>>,
      ?closures:Array<SimulationClosure>,
      ?tool:Array<CollisionShape>,
      ?toolLink:Int,
      ?toolMargin:Float,
      ?toolGap:Float,
      holdAtRest:Bool = false,
      ?linkExcludes:Array<Int>,
      ?restContactGroup:Int64):RobotRuntime {
    ensureLive();
    if (blueprint == null) throw "Simulation requires a robot blueprint";
    if (virtualDevice == null && blueprint.switches.length > 0) SimulatedSwitchSensorAdapter.bindingIndices(blueprint);
    var currentSpace = space;
    if (currentSpace != null) {
      currentSpace.requireDrives(blueprint);
      if (virtualDevice
        != null) {
        for (actuator in virtualDevice.actuators) currentSpace.requireInterval(actuator.holdInterval());
      }
      currentSpace.requireStops(blueprint);
      for (shape in blueprint.linkCollisionShapes) {
        var surface = shape.shape.surface;
        if (surface != null) currentSpace.requireContact(surface);
      }
      for (pair in blueprint.contactPairs) currentSpace.requireContact(pair.surface);
    }
    var interpolatePosition = currentSpace != null && currentSpace.backend == SimulationSpace.MUJOCO
      && virtualDevice == null;
    SimulationRobotDescBuilder.validateCouplingLaws(blueprint);
    // A robot and its coupling laws compile once, together with whatever else the caller has in an open batch.
    var batched = !session.isUpdatingTopology() && SimulationRobotDescBuilder.hasCouplingLaws(blueprint);
    if (batched) session.beginTopologyUpdate();
    var result = try {
      SimulationRobotDescBuilder.acquireScratch();
      var added = try {
        var built = SimulationRobotDescBuilder.build(blueprint,
          initialPose,
          virtualDevice,
          linkCollisionBoxes,
          closures,
          tool,
          toolLink,
          toolMargin,
          toolGap,
          holdAtRest,
          linkExcludes,
          restContactGroup,
          interpolatePosition);
        RobotKitSimKit.rk_simulation_add_robot_with_hulls(owner.borrow(),
          blueprint.nativeValue(),
          built.desc,
          built.extraHulls);
      } catch (error:Exception) {
        SimulationRobotDescBuilder.releaseScratch();
        throw error;
      }
      SimulationRobotDescBuilder.releaseScratch();
      check(added.status, "simulation.addRobot");
      SimulationRobotDescBuilder.applyCouplingLaws(owner, robots.length, blueprint);
      added;
    } catch (error:Exception) {
      if (batched) {
        try session.endTopologyUpdate() catch (_:Exception) {
          // `error` is what is reported.
        }
      }
      throw error;
    }
    if (batched) session.endTopologyUpdate();
    var runtime:Null<RobotRuntime> = null;
    var capture = () -> {
      var bound = runtime;
      return bound == null ? [] : robotContacts(bound);
    };
    var endpoint = virtualDevice == null ? SimulationEndpoints.simulation(result.out_runtime,
      capture) : SimulationEndpoints.virtualDevice(result.out_runtime,
      capture);
    var createdRuntime = RobotRuntime.create(blueprint, endpoint);
    runtime = createdRuntime;
    robots.push(createdRuntime);
    robotBlueprints.push(blueprint);
    // Native simulation samples actual physics coordinates, including applied slip.
    // Virtual-device inputs are supplied by the device protocol rather than host synthesis.
    if (virtualDevice == null && blueprint.switches.length > 0) {
      var observedRuntime:RobotRuntime = createdRuntime;
      var switches = new SimulatedSwitchSensorAdapter(blueprint,
        observedRuntime,
        positions -> observedRuntime.copyPhysicalPositionsInto(positions));
      addStepObserver(switches);
      switchObservers.set(robots.length - 1, switches);
    }
    return createdRuntime;
  }

  /** Contacts for a runtime attached to this simulation. */
  public function ownsRobot(runtime:RobotRuntime):Bool {
    ensureLive();
    return runtime != null && robots.contains(runtime);
  }

  /** MuJoCo provides solved contact wrenches; the deterministic backend does not model them. */
  public function supportsContactWrenches():Bool return space != null && space.backend == SimulationSpace.MUJOCO;

  public function robotContacts(runtime:RobotRuntime):Array<RobotContact> {
    ensureLive();
    if (runtime == null || !robots.contains(runtime)) throw "Runtime does not belong to this simulation";
    return SimulationAttachments.robotContacts(owner, runtime);
  }

  /** Logical source time for explicitly stepped sensors. It stays monotonic
   * across physics resets so published frames remain ordered. */
  public function sourceTimestampNs():Int64 return sourceTimeNs;

  public function addStepObserver(observer:SimulationStepObserver):Int {
    ensureLive();
    if (observer == null) throw "Simulation step observer is required";
    var id = nextStepObserverId++;
    stepObservers.push(new StepObserverEntry(id:, observer:));
    return id;
  }

  public function removeStepObserver(id:Int):Void {
    for (index in 0...stepObservers.length) {
      if (stepObservers[index].id == id) {
        stepObservers.splice(index, 1);
        return;
      }
    }
  }

  function afterStep():Void {
    sourceTimeNs = Int64.add(sourceTimeNs, fixedTimestepNs);
    for (entry in stepObservers.copy()) {
      var registered = false;
      for (current in stepObservers) {
        if (current.id == entry.id) registered = true;
      }
      if (registered) entry.observer.afterSimulationStep(sourceTimeNs);
    }
  }

  /** A virtual link is ready only after its device observation and clock qualification. */
  public function virtualDeviceReady(robotIndex:Int):Bool {
    ensureLive();
    var call = RobotKitSimKit.rk_simulation_virtual_device_ready(owner.borrow(), robotIndex);
    check(call.status, "simulation.virtualDeviceReady");
    return call.out_ready != 0;
  }

  /** Deliver device stop before the simulation clock is frozen. */
  public function stopVirtualDevice(robotIndex:Int):Void {
    ensureLive();
    check(RobotKitSimKit.rk_simulation_stop_virtual_device(owner.borrow(), robotIndex), "simulation.stopVirtualDevice");
  }

  /** Supplies a board-defined numeric input; the explicit peripheral kind owns the input index. */
  public function setVirtualDeviceInput(robotIndex:Int, kind:Int, input:Int, value:Float):Void {
    ensureLive();
    check(RobotKitSimKit.rk_simulation_set_virtual_device_input(owner.borrow(), robotIndex, kind, input, value),
      "simulation.setVirtualDeviceInput");
  }

  /** Latest device sample; sequence zero means no observation has arrived yet. */
  public function virtualDeviceSensor(robotIndex:Int, slot:Int):rk_simulation_device_sensor {
    ensureLive();
    var value = new rk_simulation_device_sensor();
    check(RobotKitSimKit.rk_simulation_get_virtual_device_sensor(owner.borrow(), robotIndex, slot, value).status,
      "simulation.virtualDeviceSensor");
    return value;
  }

  /** Actual physics joint sample, with its own completed-snapshot clock. */
  public function jointSample(robotIndex:Int, joint:Int):rk_simulation_joint_sample {
    ensureLive();
    var value = new rk_simulation_joint_sample();
    check(RobotKitSimKit.rk_simulation_get_joint_sample(owner.borrow(), robotIndex, joint, value).status,
      "simulation.jointSample");
    return value;
  }

  /** GPIO/analog output already executed by the virtual board. */
  public function virtualDeviceChannel(robotIndex:Int, channel:Int):Float {
    ensureLive();
    var call = RobotKitSimKit.rk_simulation_get_virtual_device_channel(owner.borrow(), robotIndex, channel);
    check(call.status, "simulation.virtualDeviceChannel");
    return call.out_value;
  }

  /** Injects a virtual RKD6 link loss or reconnects the link. */
  public function cutVirtualDeviceLink(robotIndex:Int, cut:Bool):Void {
    ensureLive();
    if (robotIndex < 0 || robotIndex >= robots.length) throw "Simulation virtual-device robot index is out of range";
    check(RobotKitSimKit.rk_simulation_cut_virtual_device_link(owner.borrow(), robotIndex, cut ? 1 : 0),
      "simulation.cutVirtualDeviceLink");
  }

  /** Restores one robot's initial body pose and runtime state. The session must be stopped. */
  public function resetRobot(robotIndex:Int):Void {
    ensureLive();
    check(RobotKitSimKit.rk_simulation_reset_robot(owner.borrow(), robotIndex), "simulation.resetRobot");
    SimulationEndpoints.beginEpoch(robots[robotIndex].endpoint);
    var offsets = powerUpOffsets.get(robotIndex);
    if (offsets != null) {
      var drives = powerUpSideDrives.get(robotIndex);
      if (drives == null) setPowerUpOffsets(robotIndex, offsets);
      else setPowerUpSides(robotIndex, offsets, drives);
    }
    robots[robotIndex].afterNativeReset();
    var switches = switchObservers.get(robotIndex);
    switches?.reset();
  }

  /** Configure a stopped cold/reset robot's physical power-up pose and unknown counter origin. */
  public function setPowerUpOffsets(robotIndex:Int, offsets:Array<Float>):Void {
    ensureLive();
    if (offsets == null) throw "Power-up offsets require a full joint vector";
    compileOpenBatch();
    check(RobotKitSimKit.rk_simulation_set_power_up_offsets(owner.borrow(), robotIndex, offsets),
      "simulation.setPowerUpOffsets");
    powerUpOffsets.set(robotIndex, offsets.copy());
    powerUpSideDrives.remove(robotIndex);
  }

  /** Cold placement including explicit motor-side racking; retain it across robot reset. */
  public function setPowerUpSides(robotIndex:Int, offsets:Array<Float>, drives:Array<Int>):Void {
    ensureLive();
    if (offsets == null || drives == null
      || drives.length == 0) {
      throw "Side startup placement requires offsets and explicit motor followers";
    }
    compileOpenBatch();
    check(RobotKitSimKit.rk_simulation_set_power_up_sides(owner.borrow(), robotIndex, offsets, drives),
      "simulation.setPowerUpSides");
    powerUpOffsets.set(robotIndex, offsets.copy());
    powerUpSideDrives.set(robotIndex, drives.copy());
  }

  /** Joint state can only be set on compiled joints: compiles what the session's open batch holds, and keeps batching. */
  function compileOpenBatch():Void {
    if (!session.isUpdatingTopology()) return;
    session.endTopologyUpdate();
    session.beginTopologyUpdate();
  }

  public function setJointSlip(robotIndex:Int, joint:Int, offset:Float):Void {
    ensureLive();
    check(RobotKitSimKit.rk_simulation_set_joint_slip(owner.borrow(), robotIndex, joint, offset),
      "simulation.setJointSlip");
  }

  /** Sets upstream cylinder pressure over its rating. */
  public function setCylinderPressureRatio(robotIndex:Int, drive:Int, ratio:Float):Void {
    ensureLive();
    if (!Math.isFinite(ratio) || ratio < 0) throw "Cylinder pressure ratio must be finite and not negative";
    check(RobotKitSimKit.rk_simulation_set_cylinder_pressure_ratio(owner.borrow(), robotIndex, drive, ratio),
      "simulation.setCylinderPressureRatio");
  }

  /** Hold one motor-side shaft at a physical SI position while its leader continues. */
  public function setSquaringHold(robotIndex:Int, joint:Int, active:Bool, position:Float):Void {
    ensureLive();
    if (!Math.isFinite(position)) throw "Squaring hold requires a finite physical shaft position";
    check(RobotKitSimKit.rk_simulation_set_squaring_hold(owner.borrow(), robotIndex, joint, active ? 1 : 0, position),
      "simulation.setSquaringHold");
  }

  /** Create a side controller tied to the runtime owned at this robot index. */
  public function homingSides(robotIndex:Int):HomingSideControl {
    ensureLive();
    if (robotIndex < 0 || robotIndex >= robots.length) throw "Unknown homing robot index";
    return new SimulatedHomingSides(this, robotIndex, robots[robotIndex], robotBlueprints[robotIndex]);
  }

  public function teleportRobot(robotIndex:Int, position:Array<Float>, ?rotation:Array<Float>):Void {
    ensureLive();
    if (position == null || position.length != 3) throw "Simulation.teleportRobot requires a three-component position";
    check(RobotKitSimKit.rk_simulation_teleport_robot(owner.borrow(),
      robotIndex,
      SimulationRobotDescBuilder.makePose(position, rotation)),
      "simulation.teleportRobot");
  }

  public function driveRobotBase(robotIndex:Int, position:Array<Float>, ?rotation:Array<Float>):Void {
    ensureLive();
    if (position == null || position.length != 3) throw "Simulation.driveRobotBase requires a three-component position";
    check(RobotKitSimKit.rk_simulation_drive_robot_base(owner.borrow(),
      robotIndex,
      SimulationRobotDescBuilder.makePose(position, rotation)),
      "simulation.driveRobotBase");
  }

  public function placeRobotBase(robotIndex:Int, position:Array<Float>, ?rotation:Array<Float>):Void {
    ensureLive();
    if (position == null || position.length != 3) throw "Simulation.placeRobotBase requires a three-component position";
    check(RobotKitSimKit.rk_simulation_place_robot_base(owner.borrow(),
      robotIndex,
      SimulationRobotDescBuilder.makePose(position, rotation)),
      "simulation.placeRobotBase");
  }

  public function setDifferentialDrive(robotIndex:Int, leftWheelJoint:Int, rightWheelJoint:Int, wheelRadius:Float,
      trackWidth:Float, leftDirection:Int = 1, rightDirection:Int = 1):Void {
    ensureLive();
    SimulationDriveControl.setDifferentialDrive(owner, robotIndex, leftWheelJoint, rightWheelJoint, wheelRadius,
      trackWidth, leftDirection, rightDirection);
  }

  public function clearDifferentialDrive(robotIndex:Int):Void {
    ensureLive();
    check(RobotKitSimKit.rk_simulation_clear_differential_drive(owner.borrow(), robotIndex),
      "simulation.clearDifferentialDrive");
  }

  public function differentialDriveState(robotIndex:Int):SimulationDifferentialDriveState {
    ensureLive();
    return SimulationDriveControl.differentialDriveState(owner, robotIndex);
  }

  public function setOmniDrive(robotIndex:Int, wheelJoints:Array<Int>, wheelAngles:Array<Float>, wheelRadius:Float,
      baseRadius:Float):Void {
    ensureLive();
    SimulationDriveControl.setOmniDrive(owner, robotIndex, wheelJoints, wheelAngles, wheelRadius, baseRadius);
  }

  public function clearOmniDrive(robotIndex:Int):Void {
    ensureLive();
    check(RobotKitSimKit.rk_simulation_clear_omni_drive(owner.borrow(), robotIndex), "simulation.clearOmniDrive");
  }

  public function omniDriveState(robotIndex:Int):SimulationOmniDriveState {
    ensureLive();
    return SimulationDriveControl.omniDriveState(owner, robotIndex);
  }

  public function setJointPositions(robotIndex:Int, positions:Array<Float>):Void {
    ensureLive();
    check(RobotKitSimKit.rk_simulation_set_joint_positions(owner.borrow(), robotIndex, positions),
      "simulation.setJointPositions");
  }

  public function springProcessJoint(robotIndex:Int, joint:Int, restPosition:Float, stiffness:Float,
      damping:Float):Void {
    ensureLive();
    check(RobotKitSimKit.rk_simulation_spring_process_joint(owner.borrow(), robotIndex, joint, restPosition, stiffness,
      damping), "simulation.springProcessJoint");
  }

  public function setServoFeedforward(robotIndex:Int, joint:Int, effort:Float):Void {
    ensureLive();
    check(RobotKitSimKit.rk_simulation_set_servo_feedforward(owner.borrow(), robotIndex, joint, effort),
      "simulation.setServoFeedforward");
  }

  public function driveProcessJoint(robotIndex:Int, joint:Int, position:Float, velocity:Float,
      maxEffort:Float = 0):Void {
    ensureLive();
    check(RobotKitSimKit.rk_simulation_drive_process_joint(owner.borrow(), robotIndex, joint, position, velocity,
      maxEffort), "simulation.driveProcessJoint");
  }

  public function applyRobotForce(robotIndex:Int, force:Array<Float>, ?torque:Array<Float>):Void {
    ensureLive();
    SimulationDriveControl.applyRobotForce(owner, robotIndex, force, torque);
  }

  public function robotPose(robotIndex:Int):{position:Array<Float>, rotation:Array<Float>} {
    ensureLive();
    return SimulationDriveControl.robotPose(owner, robotIndex);
  }

  public function robotBaseVelocity(robotIndex:Int):{linear:Array<Float>, angular:Array<Float>} {
    ensureLive();
    return SimulationDriveControl.robotBaseVelocity(owner, robotIndex);
  }

  public function linkBody(robotIndex:Int, linkIndex:Int):nksim_body {
    ensureLive();
    var result = RobotKitSimKit.rk_simulation_get_link_body(owner.borrow(), robotIndex, linkIndex);
    check(result.status, "simulation.linkBody");
    return result.out_body;
  }

  public function stopForTopologyChange():Void {
    ensureLive();
    session.stop();
  }

  public function createObjectScrewJoint(robotIndex:Int, spindleJointIndex:Int, member:nksim_body,
      screw:nativekit.sim.SimObject, axisPoint:Array<Float>, axis:Array<Float>, lead:Float, lowerLimit:Float,
      upperLimit:Float, socketRatio:Float, threadStiffness:Float, threadDampingRatio:Float,
      advanceArmature:Float):nksim_joint {
    ensureLive();
    return SimulationAttachments.createObjectScrewJoint(owner, session, robotIndex, spindleJointIndex, member, screw,
      axisPoint, axis, lead, lowerLimit, upperLimit, socketRatio, threadStiffness, threadDampingRatio, advanceArmature);
  }

  public function createObjectFixedFollower(robotIndex:Int, parentLinkIndex:Int,
      follower:nativekit.sim.SimObject):nksim_joint {
    ensureLive();
    if (follower == null
      || follower.motion != MotionType.Dynamic) {
      throw "Fixed object follower needs a dynamic session object";
    }
    var result = RobotKitSimKit.rk_simulation_create_object_fixed_follower(owner.borrow(), robotIndex,
      parentLinkIndex, session.objectBody(follower));
    check(result.status, "simulation.createObjectFixedFollower");
    return result.out_joint;
  }

  public function createObjectMeasuredFixedJoint(parent:nativekit.sim.SimObject,
      child:nativekit.sim.SimObject):nativekit.sim.SimFixedJoint {
    ensureLive();
    if (parent == null || child == null
      || child.motion != MotionType.Dynamic) {
      throw "Measured object fastening needs a parent and dynamic child";
    }
    return session.createMeasuredFixedJoint(parent, child);
  }

  public function destroyObjectJoint(joint:nksim_joint):Void {
    ensureLive();
    check(RobotKitSimKit.rk_simulation_destroy_object_joint(owner.borrow(), joint), "simulation.destroyObjectJoint");
  }

  public function createRobotFixedFollower(parentRobotIndex:Int, parentLinkIndex:Int, childRobotIndex:Int,
      childRootLinkIndex:Int):nksim_joint {
    ensureLive();
    var result = RobotKitSimKit.rk_simulation_create_robot_fixed_follower(owner.borrow(), parentRobotIndex,
      parentLinkIndex, childRobotIndex, childRootLinkIndex);
    check(result.status, "simulation.createRobotFixedFollower");
    return result.out_joint;
  }

  public function createRobotBodyFixedFollower(parent:nativekit.sim.SimObject, childRobotIndex:Int,
      childRootLinkIndex:Int):nksim_joint {
    ensureLive();
    if (parent == null) throw "Robot body follower needs a session object as its parent";
    var result = RobotKitSimKit.rk_simulation_create_robot_body_fixed_follower(owner.borrow(),
      session.objectBody(parent), childRobotIndex, childRootLinkIndex);
    check(result.status, "simulation.createRobotBodyFixedFollower");
    return result.out_joint;
  }

  public function destroyRobotJoint(joint:nksim_joint):Void {
    ensureLive();
    check(RobotKitSimKit.rk_simulation_destroy_robot_joint(owner.borrow(), joint), "simulation.destroyRobotJoint");
  }

  public function observeRobotMount(childRobotIndex:Int):RobotMountObservation {
    ensureLive();
    return SimulationAttachments.observeRobotMount(owner, childRobotIndex);
  }

  public function objectCarrier(object:nativekit.sim.SimObject):nksim_body {
    ensureLive();
    return session.objectCarrier(object);
  }

  public function objectPose(object:nativekit.sim.SimObject):Transform3 {
    ensureLive();
    var frame = session.capture();
    defer frame.dispose();
    return frame.objectPose(object);
  }

  public function holdObjectOnLink(object:nativekit.sim.SimObject, robotIndex:Int, linkIndex:Int,
      relative:Transform3):Void {
    ensureLive();
    SimulationAttachments.holdObjectOnLink(owner, session, linkBody(robotIndex, linkIndex), object, robotIndex,
      linkIndex, relative);
  }

  public function releaseObject(object:nativekit.sim.SimObject):Void {
    ensureLive();
    session.releaseObject(object);
    unbindObjectFromLink(object);
  }

  public function unbindObjectFromLink(object:nativekit.sim.SimObject):Void {
    ensureLive();
    if (object == null) throw "A carried-object binding needs an object";
    check(RobotKitSimKit.rk_simulation_unbind_object(owner.borrow(), object.handle), "simulation.unbindObjectFromLink");
  }

  public function holdObjectOnObject(object:nativekit.sim.SimObject, carrier:nativekit.sim.SimObject,
      relative:Transform3):Void {
    ensureLive();
    session.holdObjectOnObject(object, carrier, relative);
  }

  public function objectBody(object:nativekit.sim.SimObject):nksim_body {
    ensureLive();
    return session.objectBody(object);
  }

  public function linkPose(robotIndex:Int, linkIndex:Int):{position:Array<Float>, rotation:Array<Float>} {
    ensureLive();
    return SimulationDriveControl.linkPose(owner, robotIndex, linkIndex);
  }

  public function excludeContactPair(robotIndex:Int, linkIndex:Int, object:nativekit.sim.SimObject):Void {
    ensureLive();
    if (object == null) throw "A contact exclusion needs a free object";
    var result = RobotKitSimKit.rk_simulation_get_link_body(owner.borrow(), robotIndex, linkIndex);
    check(result.status, "simulation.getLinkBodyForContactExclusion");
    session.excludeObjectContactPair(result.out_body, object);
  }

  public function capturePresentation():SimulationPresentationSnapshot {
    ensureLive();
    var result = RobotKitSimKit.rk_simulation_capture_presentation(owner.borrow());
    check(result.status, "simulation.capturePresentation");
    try {
      return new SimulationPresentationSnapshot(result.out_presentation);
    } catch (error:Exception) {
      result.out_presentation.close();
      throw error;
    }
  }

  public function stepIndex():Int64 {
    return readClock().get_step_index();
  }

  public function simulationTime():Float {
    return readClock().get_simulation_time();
  }

  public function dispose():Void {
    if (disposed) return;
    session.removeStepObserver(sessionObserverId);
    session.removeResetObserver(sessionResetObserverId);
    stepObservers.truncate(0);
    switchObservers.clear();
    powerUpOffsets.clear();
    powerUpSideDrives.clear();
    for (runtime in robots) runtime.dispose();
    robots.truncate(0);
    robotBlueprints.truncate(0);
    owner.close();
    disposed = true;
  }

  public function rejection():Int {
    ensureLive();
    var value = RobotKitSimKit.rk_simulation_get_rejection(owner.borrow());
    check(value.status, "simulation.rejection");
    return value.out_result;
  }

  function readClock():rk_simulation_clock {
    ensureLive();
    var value = new rk_simulation_clock();
    value.set_struct_size(rk_simulation_clock.byteSize());
    var result = RobotKitSimKit.rk_simulation_get_clock(owner.borrow(), value);
    check(result.status, "simulation.getClock");
    return value;
  }

  function ensureLive():Void {
    if (disposed) throw "RobotKit simulation has been disposed";
  }

  static function check(status:Int, operation:String):Void {
    if (status != RobotKitRuntimeConstants.RK_OK) throw '$operation failed with RobotKit status $status';
  }
}

/** Omni-wheel plant state; see Simulation.omniDriveState. */
struct SimulationOmniDriveState {
  public final enabled:Bool;
  public final x:Float;
  public final y:Float;
  public final yaw:Float;
  public final height:Float;
  public final wheelRates:Array<Float>;
}

/** Differential-drive plant state; see Simulation.differentialDriveState. */
struct SimulationDifferentialDriveState {
  public final enabled:Bool;
  public final x:Float;
  public final y:Float;
  public final yaw:Float;
  public final height:Float;
  public final leftWheelRate:Float;
  public final rightWheelRate:Float;
}

/**
 * Solver choices for a session's world (SimWorldOptions.integrator and
 * frictionCone, as SimulationSpace and SimulationHarness take them), matching
 * SimKit's integrator and friction-cone values.
 */
class SimulationSolver {
  public static inline final DEFAULT = 0;
  public static inline final EULER = 1;
  public static inline final IMPLICIT_FAST = 2;
  public static inline final RK4 = 3;
  public static inline final PYRAMIDAL_CONE = 1;
  public static inline final ELLIPTIC_CONE = 2;
}
