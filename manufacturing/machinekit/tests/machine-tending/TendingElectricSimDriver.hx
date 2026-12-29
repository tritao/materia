import RobotKitRuntime;
import TendingElectricEdgeExecutor.TendingElectricEdgeDriver;
import TendingElectricEdgeExecutor.TendingElectricEdgeFeedback;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.robot.runtime.RobotContactOtherKind;
import materia.robot.runtime.RobotRuntime;
import materia.robot.simulation.SimulatedElectricGripper;
import materia.robot.simulation.SimulationHarness;
import runtime.memory.NativeArena;
import runtime.memory.NativeSpan;
import runtime.memory.RawPtr;
import std.Int64;

/** The state in which a gripper was seen to lose its part. */
typedef TendingRetentionFault = {
  var side:String;
  var object:Null<String>;
  var time:Float;
  var openingM:Float;
  var pose:materia.spatial.Transform3;
  var contacts:Array<{
    link:Int,
    jaw:Bool,
    active:Bool,
    wrenchValid:Bool,
    forceN:Float,
    distanceMm:Float
  }>;
}

/** Actual SimKit joint observations and contacts. The owning runner advances the shared world once per tick. */
class TendingElectricSimDriver implements TendingElectricEdgeDriver implements std.Disposable {
  final contactNames:Map<Int, String>;
  var from:Array<Float> = [];
  var target:Array<Float> = [];
  var elapsed = 0.0;
  var duration = 0.0;
  var admitted = false;
  public var minimumMotionSeconds = 0.0;
  var previous:Array<Float> = [];
  var travel = 0.0;
  final planMemory = NativeArena(4096);
  final payloads:Map<String, {
    object:nativekit.sim.SimObject,
    grip:SimulatedElectricGripper,
    mass:materia.robot.tool.MassProperties
  }> = [];
  public private(set) var retentionFault:Null<TendingRetentionFault> = null;
  public function carrying(side:String):Bool return payloads.exists(side);
  public function carriedObjects():Array<nativekit.sim.SimObject> return [for (payload in payloads) payload.object];
  public function carriedGrasps():Array<{side:String, object:nativekit.sim.SimObject}> {
    final result:Array<{side:String, object:nativekit.sim.SimObject}> = [];
    for (side => value in payloads) {
      final payload:{
        object:nativekit.sim.SimObject,
        grip:SimulatedElectricGripper,
        mass:materia.robot.tool.MassProperties
      } = value;
      result.push({side: side, object: payload.object});
    }
    return result;
  }
  public function carryingObject(object:nativekit.sim.SimObject):Bool {
    for (payload in payloads) {
      if (payload.object.handle.rawValue == object.handle.rawValue) return true;
    }
    return false;
  }
  public function expectPayload(side:String,
      object:nativekit.sim.SimObject,
      grip:SimulatedElectricGripper,
      mass:materia.robot.tool.MassProperties):Void {
    if (mass == null || mass.massKg <= 0) throw "Carried stock needs its resolved CAD mass properties";
    payloads.set(side, {object: object, grip: grip, mass: mass});
    admitted = true; // Confirmed grasp observations establish a live physics frame, including seeded contact tests.
  }
  public function releasedPayload(side:String):Void payloads.remove(side);
  public function checkRetention(?releasing:String):Void {
    final contacts = harness.simulation.robotContacts(runtime);
    for (side => value in payloads) {
      if (side != releasing) {
        final payload:{
          object:nativekit.sim.SimObject,
          grip:SimulatedElectricGripper,
          mass:materia.robot.tool.MassProperties
        } = value;
        if (!payload.grip.grippedObjects(contacts).contains(payload.object.handle.rawValue)) {
          retentionFault = {
            side: side,
            object: contactNames.get(payload.object.handle.rawValue),
            time: harness.simulation.simulationTime(),
            openingM: payload.grip.opening(),
            pose: harness.simulation.objectPose(payload.object),
            contacts: [for (contact in contacts) if (contact.otherKind == RobotContactOtherKind.Object
              && contact.otherObject == payload.object.handle.rawValue) {
                link: contact.linkIndex, jaw: payload.grip.jawContact(contact.linkIndex), active: contact.active,
                wrenchValid: contact.wrenchValid, forceN: contact.force.norm(), distanceMm: contact.distance * 1000
              }]
          };
          stopAndHold();
          throw "Lost bilateral grasp on gripper " + side + ": " + contactNames.get(payload.object.handle.rawValue);
        }
      }
    }
  }
  var settledSamples = 0;
  var sequence = 100;
  public var activeStock:Null<nativekit.sim.SimObject> = null;
  public var bodyNames:Map<Int, String> = [];
  var observeTargetSupport = false;
  public function configure(edge:{kind:String, separating:Bool}):Void {
    // A released stock's support contact remains after the robot withdraws.
    // Separation supervision observes the robot and its carried payloads.
    observeTargetSupport = edge.kind == "guardedJointEdge" && !edge.separating;
  }
  public private(set) var stopped = false;
  public function new(final harness:SimulationHarness,
      final runtime:RobotRuntime,
      final scene:TendingElectricSimScene,
      names:Map<Int, String>,
      final grips:Array<SimulatedElectricGripper>) {
    contactNames = names;
  }
  public function joints():Array<Float> return [for (j in scene.armJoints) harness.simulation.jointSample(0,
    j).get_position()];
  function tip():Array<Float> {
    final p = harness.simulation.linkPose(0, scene.flangeLink);
    final f = materia.assembly.AssemblyFrames.compose(AssemblyFrame(p.position[0], p.position[1], p.position[2],
      p.rotation[0], p.rotation[1], p.rotation[2], p.rotation[3]),
      scene.flangeOffset);
    return [f.x, f.y, f.z];
  }
  public function start(target:Array<Float>):Void {
    if (stopped) throw "Stopped simulation driver";
    admitted = true;
    settledSamples = 0;
    this.target = target.copy();
    from = joints();
    elapsed = 0;
    duration = 0.02;
    travel = 0;
    previous = tip();
    // One C2 quintic scalar advances every arm axis along this exact validated joint edge.
    for (j in 0...6) {
      final drive = scene.blueprint.joints[scene.armJoints[j]];
      final delta = Math.abs(target[j] - from[j]);
      final rate = Math.min(0.5, drive.requireRate());
      final acceleration = drive.maxAcceleration == null ? 0.5 : Math.min(0.5, drive.maxAcceleration);
      if (!(rate > 0) || !(acceleration > 0)) throw "Electric trajectory needs positive model limits";
      duration = Math.max(duration, Math.max(1.875 * delta / rate, Math.sqrt(5.773503 * delta / acceleration)));
    }
    duration = Math.max(Math.max(0.1, minimumMotionSeconds), duration);
    final nanos = Int64.add(Int64.fromFloat(duration * 1e9), Int64.ofInt(1));
    duration = Int64.toFloat(nanos) * 1e-9;
    final measured = [for (j in 0...scene.blueprint.jointCount) harness.simulation.jointSample(0, j).get_position()];
    // Arm-only source coordinates: process jaws retain independent ownership and their physical coupling.
    final starts:RawPtr<Int64> = planMemory.alloc(1);
    final durations:RawPtr<Int64> = planMemory.alloc(1);
    final degrees:RawPtr<Int> = planMemory.alloc(1);
    final coefficients:RawPtr<Float> = planMemory.alloc(36);
    starts.store(Int64.ofInt(0));
    durations.store(nanos);
    degrees.store(5);
    for (j in 0...6) {
      final delta = target[j] - from[j];
      final row = [
        from[j],
        0,
        0,
        10 * delta / Math.pow(duration, 3),
        -15 * delta / Math.pow(duration, 4),
        6 * delta / Math.pow(duration, 5)
      ];
      for (power in 0...6) coefficients.offset(j * 6 + power).store(row[power]);
    }
    final couplings = [for (c in scene.blueprint.couplings) materia.robot.core.CoupledJoint(c.follower,
      c.leader,
      c.ratio,
      c.offset)];
    final arrays = materia.robot.execution.SegmentArrays(NativeSpan<Int64>(starts, 1),
      NativeSpan<Int64>(durations, 1),
      NativeSpan<Int>(degrees, 1),
      NativeSpan<Float>(coefficients, 36),
      scene.armJoints,
      measured,
      couplings);
    // Metadata for independently controlled process axes must obey the ideal mechanical coupling.
    // This projects only the uncommanded reference metadata, never the measured physics state.
    final planStart = [for (j in 0...measured.length) arrays.coefficient(0, j, 0)];
    final zeros = [for (_ in measured) 0.0];
    runtime.submitPlan(materia.robot.execution.ExecutionPlanSubmission.ofArrays(Int64.ofInt(sequence),
      Int64.ofInt(scene.blueprint.revision), Int64.ofInt(scene.blueprint.calibrationRevision),
      RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE, {
        position: planStart,
        velocity: zeros,
        acceleration: zeros
      }, arrays, {
        positionTolerances: [for (_ in measured) 0.00001],
        velocityTolerances: [for (_ in measured) 0.0001],
        accelerationTolerances: [for (_ in measured) 0.01],
        endsAtRest: true,
        events: [],
        jerkUnchecked: true
      }),
      sequence++);
  }
  public function dispose():Void planMemory.dispose();
  public function advance(dt:Float):Void {
    if (stopped || !admitted) return;
    elapsed += dt;
    final measured = [for (j in 0...scene.blueprint.jointCount) harness.simulation.jointSample(0, j).get_position()];
    final loads:Array<{link:Int, point:Array<Float>, mass:Float}> = [];
    for (payload in payloads) {
      final p = harness.simulation.objectPose(payload.object);
      final c = payload.mass.centerOfMass;
      final point = materia.assembly.AssemblyFrames.transformPoint(AssemblyFrame(p.x, p.y, p.z, p.qx, p.qy, p.qz,
        p.qw),
        c.x,
        c.y,
        c.z);
      loads.push({link: scene.flangeLink, point: [point.x, point.y, point.z], mass: payload.mass.massKg});
    }
    final gravity = scene.gravity.torques(measured, loads);
    for (index in scene.armJoints) harness.simulation.setServoFeedforward(0, index, gravity[index]);
  }
  public function feedback():TendingElectricEdgeFeedback {
    checkRetention();
    final q = joints();
    var arrived = target.length == 6 && elapsed >= duration;
    if (target.length == 6) {
      for (j in 0...6) {
        if (Math.abs(q[j] - target[j]) > 0.000005
          || Math.abs(harness.simulation.jointSample(0,
          scene.armJoints[j]).get_velocity()) > 0.00005) {
          arrived = false;
        }
      }
    }
    if (arrived) settledSamples++;
    else settledSamples = 0;
    arrived = settledSamples >= 5;
    final at = tip();
    var squared = 0.0;
    if (previous.length != 3) previous = at.copy();
    for (a in 0...3) squared += (at[a] - previous[a]) * (at[a] - previous[a]);
    travel += Math.sqrt(squared) * 1000;
    previous = at;
    final raw = harness.simulation.robotContacts(runtime);
    final held:Array<Int> = [];
    for (grip in grips) {
      for (id in grip.grippedObjects(raw)) {
        if (!held.contains(id)) held.push(id);
      }
    }
    final contacts:Array<String> = [];
    var penetration = 0.0;
    var force = 0.0;
    for (contact in raw) {
      if (contact.active) {
        var intendedGrip = false;
        if (contact.otherKind == RobotContactOtherKind.Object) {
          for (grip in grips) {
            if (grip.jawContact(contact.linkIndex)
              && grip.grippedObjects(raw).contains(contact.otherObject)) {
              intendedGrip = true;
            }
          }
        }
        if (intendedGrip) continue;
        var id = contact.otherKind == RobotContactOtherKind.Object
          ? contactNames.get(contact.otherObject) : 'robot-link-${contact.otherRobot}-${contact.otherLink}';
        if (id == null) id = "unidentified physics contact";
        if (!contacts.contains(id)) contacts.push(id);
        penetration = Math.max(penetration, -contact.distance * 1000);
        if (contact.wrenchValid) force = Math.max(force, contact.force.norm());
      }
    }
    // A free stock/fixture contact is outside robotContacts; use the immutable session snapshot.
    final monitored:Array<nativekit.sim.SimObject> = [];
    if (activeStock != null) monitored.push(activeStock);
    for (payload in payloads) {
      if (!monitored.contains(payload.object)) monitored.push(payload.object);
    }
    final worldContacts = harness.space.session.contacts();
    for (object in monitored) {
      final body = harness.simulation.objectBody(object).rawValue;
      if (observeTargetSupport || held.contains(object.handle.rawValue)) {
        for (contact in worldContacts) {
          if (contact.active && (contact.bodyA == body || contact.bodyB == body)) {
            final other = contact.bodyA == body ? contact.bodyB : contact.bodyA;
            final name = bodyNames.get(other);
            // Jaw/workpiece contacts establish the grasp; only named environment bodies constrain this phase.
            if (name == null) continue;
            if (!contacts.contains(name)) contacts.push(name);
            penetration = Math.max(penetration, -contact.distance * 1000);
            if (contact.wrenchValid) {
              var norm = 0.0;
              for (component in contact.force) norm += component * component;
              force = Math.max(force, Math.sqrt(norm));
            }
          }
        }
      }
    }
    return {
      joints: q,
      arrived: arrived,
      contacts: contacts,
      travelMm: travel,
      penetrationMm: penetration,
      forceN: force,
      speedMmPerSecond: Math.sqrt(squared) * 1000 / 0.01
    };
  }
  public function stopAndHold():Void {
    if (stopped) return;
    stopped = true;
    runtime.submitStop(sequence++, false);
    for (grip in grips) grip.stopAndHold();
  }
  /** Controlled contact stop discards the unused search tail; production remains admitted. */
  public function holdAtContact():Void {
    if (stopped) throw "Cannot resume a latched driver";
    runtime.submitAbort(sequence++);
    target = [];
  }
}
