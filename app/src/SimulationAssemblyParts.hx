package app;

import app.AssemblyRobot.AssemblyPart;
import app.SimulatedTools.GripObject;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import NativeKitSim;
import nativekit.sim.SimObject;
import nativekit.sim.SimPose;
import robotkit.runtime.Simulation;

/** A CAD occurrence's live frame and collision pieces, whether carried by a robot or a scene object. */
class SimulationAssemblyPart implements robotkit.runtime.SimulationObjectFixture {
  public final id:String;
  /** Preview geometry centre in the occurrence's own frame, in metres. */
  public final center:Array<Float>;
  /** Convex pieces in that same CAD frame, in metres (`AssemblySimulationBridge.collisionPieces`). Contact policy is separate from geometry. */
  public final pieces:Array<Array<Float>>;
  final simulation:Simulation;
  final part:Null<AssemblyPart>;
  final object:Null<SimObject>;
  var fixedFollower:Null<nksim_joint>;
  final rigidRetentions:Map<Int,nativekit.sim.SimFixedJoint> = [];

  public function new(id:String, simulation:Simulation, center:Array<Float>, pieces:Array<Array<Float>>,
      part:Null<AssemblyPart>, object:Null<SimObject>) {
    if ((part == null) == (object == null)) throw "A simulated assembly part needs exactly one carrier";
    this.id = id;
    this.simulation = simulation;
    this.center = center.copy();
    this.pieces = [for (piece in pieces) piece.copy()];
    this.part = part;
    this.object = object;
  }

  public function pose():{position:Array<Float>, rotation:Array<Float>} {
    if (part != null) return AssemblyRobot.partPose(simulation, part);
    var body = object;
    if (body == null) throw 'Assembly occurrence "$id" lost its free-object carrier';
    var live = simulation.objectPose(body);
    return AssemblyRobot.compose({position: [live.x, live.y, live.z], rotation: [live.qx, live.qy, live.qz, live.qw]},
      AssemblyFrames.translation(-center[0], -center[1], -center[2]));
  }

  /** Whether this exact free body overlaps an oriented volume, using SimKit's shape-level test. */
  public function overlapsVolume(pose:SimPose, halfExtents:Array<Float>):Bool {
    var body = object;
    return body != null && body.overlapsVolume(pose, halfExtents);
  }

  /** Changes the live free body's inertial mass after machining changes its material volume. */
  public function setMass(mass:Float):Void {
    var body = object;
    if (body == null) throw 'Assembly occurrence "$id" is carried by the robot and has no free mass';
    body.setMass(mass);
  }

  public var freeObject(get, never):Bool;
  function get_freeObject():Bool return object != null;
  public var dynamicObject(get, never):Bool;
  function get_dynamicObject():Bool return object != null && object.motion == nativekit.sim.MotionType.Dynamic;

  /** A physical body observation; all load magnitudes share the capture clock and origin. */
  public function contactLoad():robotkit.skill.ContactGuardedSkill.ContactLoadObservation {
    var frame = simulation.captureFrame();
    try {
      var body = nativeBody();
      var total = frame.contactWrenchOn(body), largest = 0.0, available = total != null;
      var pairs:Array<{body:NativeKitSim.nksim_body, load:Float}> = [];
      for (i in 0...frame.contactCount()) {
        var contact = frame.contactAt(i);
        if (!contact.active || (contact.bodyA != body && contact.bodyB != body)) continue;
        var wrench = contact.wrenchOnB;
        if (wrench == null) available = false;
        else {
          var other = contact.bodyA == body ? contact.bodyB : contact.bodyA;
          var load = Math.sqrt(wrench.forceX*wrench.forceX + wrench.forceY*wrench.forceY + wrench.forceZ*wrench.forceZ);
          var pair = [for (entry in pairs) if (entry.body == other) entry];
          if (pair.length == 0) pairs.push({body: other, load: load}); else pair[0].load += load;
        }
      }
      for (pair in pairs) largest = Math.max(largest, pair.load);
      var observation:robotkit.skill.ContactGuardedSkill.ContactLoadObservation = {timeSeconds: frame.simulationTime(), available: available,
        largestPairLoadN: largest, netForceN: total == null ? 0.0 : Math.sqrt(total.forceX*total.forceX + total.forceY*total.forceY + total.forceZ*total.forceZ),
        torqueNm: total == null ? 0.0 : Math.sqrt(total.torqueX*total.torqueX + total.torqueY*total.torqueY + total.torqueZ*total.torqueZ)};
      frame.dispose(); return observation;
    } catch (error:Dynamic) {frame.dispose(); throw error;}
  }

  public function nativeBody():NativeKitSim.nksim_body
    return part != null ? simulation.linkBody(part.robotIndex, part.linkIndex) : object.nativeBody();

  public function poseFromFrame(frame:nativekit.sim.SimFrame):{position:Array<Float>, rotation:Array<Float>} {
    if (part != null) {
      var state = frame.bodyState(nativeBody()), pose = state.pose;
      return AssemblyRobot.compose({position: [pose.x, pose.y, pose.z], rotation: [pose.qx, pose.qy, pose.qz, pose.qw]}, part.offset);
    }
    var pose = frame.objectPose(object);
    return AssemblyRobot.compose({position: [pose.x, pose.y, pose.z], rotation: [pose.qx, pose.qy, pose.qz, pose.qw]},
      AssemblyFrames.translation(-center[0], -center[1], -center[2]));
  }

  /** The independently simulated body of this exact screw occurrence. */
  public function freeBody():SimObject {
    var body = object;
    if (body == null) throw 'Assembly occurrence "$id" has no independent CAD body';
    return body;
  }

  /** Attach this dynamic CAD occurrence to a robot link while the session is between physics ticks. */
  public function attachFixedToLink(robotIndex:Int, linkIndex:Int):Void {
    if (part != null || object == null)
      throw 'Assembly occurrence "$id" is not an independent CAD body';
    if (fixedFollower != null)
      throw 'Assembly occurrence "$id" is already attached to a robot link';
    fixedFollower = simulation.createObjectFixedFollower(robotIndex, linkIndex, object);
  }

  /** Release this CAD body at its measured world pose while the session is between physics ticks. */
  public function detachFixedFromLink():Void {
    var joint = fixedFollower;
    if (joint == null) throw 'Assembly occurrence "$id" has no fixed robot-link attachment';
    simulation.destroyObjectJoint(joint);
    fixedFollower = null;
  }

  public var attachedToRobotLink(get, never):Bool;
  function get_attachedToRobotLink():Bool return fixedFollower != null;

  /** Fasten at the actual seated pose, preserving the member's live carrier and all offsets. */
  public function retain(body:SimObject, world:SimPose):Void {
    var member = part, carrier = object;
    var parent = member != null ? simulation.linkPose(member.robotIndex,member.linkIndex) : null;
    if (carrier != null) {
      var live = simulation.objectPose(carrier);
      parent = {position:[live.x,live.y,live.z],rotation:[live.qx,live.qy,live.qz,live.qw]};
    }
    if (parent == null) throw 'Assembly occurrence "$id" lost its fastening carrier';
    var p = parent.position, q = parent.rotation;
    var relative = AssemblyFrames.compose(AssemblyFrames.inverse({x:p[0],y:p[1],z:p[2],qx:q[0],qy:q[1],qz:q[2],qw:q[3]}),
      {x:world.x,y:world.y,z:world.z,qx:world.qx,qy:world.qy,qz:world.qz,qw:world.qw});
    var pose = new SimPose(relative.x,relative.y,relative.z,relative.qx,relative.qy,relative.qz,relative.qw);
    if (member != null) simulation.holdObjectOnLink(body,member.robotIndex,member.linkIndex,pose);
    else if (carrier != null) simulation.holdObjectOnObject(body,carrier,pose);
  }

  /** Final clamping must not drive a kinematic child against its free dynamic parent. */
  public function retainRigid(body:SimObject):Void {
    var carrier = object;
    if (carrier != null && carrier.motion == nativekit.sim.MotionType.Dynamic) {
      var key = body.handle.rawValue();
      if (carries(body) && rigidRetentions.exists(key)) return;
      simulation.stopForTopologyChange();
      // A physical-thread seat may still be held by the process. Convert it only at accepted release.
      if (carries(body)) simulation.releaseObject(body);
      rigidRetentions.set(key,simulation.createObjectMeasuredFixedJoint(carrier,body));
    } else retain(body,simulation.objectPose(body));
  }

  public function releaseRigid(body:SimObject):Void {
    if (!carries(body)) throw 'Assembly occurrence "$id" does not retain this body';
    var key = body.handle.rawValue(), joint = rigidRetentions.get(key);
    if (joint != null) {
      simulation.stopForTopologyChange();
      joint.dispose();
      rigidRetentions.remove(key);
    } else simulation.releaseObject(body);
  }

  /** Whether this occurrence's exact native carrier retains the fastened body. */
  public function carries(body:SimObject):Bool {
    var member = part, carrier = object;
    if (member != null) return simulation.objectCarrier(body) == simulation.linkBody(member.robotIndex,member.linkIndex);
    return carrier != null && simulation.objectCarrier(body) == simulation.objectBody(carrier);
  }

  public function threadedBody():NativeKitSim.nksim_body {
    var member = part, carrier = object;
    if (member != null) return simulation.linkBody(member.robotIndex, member.linkIndex);
    if (carrier != null) return simulation.objectBody(carrier);
    throw 'Assembly occurrence "$id" has no native body to thread into';
  }

  /** Excludes only this free workpiece from one cutter link's rigid-body contacts. */
  public function excludeContactWith(robotIndex:Int, linkIndex:Int):Void {
    var body = object;
    if (body != null) simulation.excludeContactPair(robotIndex, linkIndex, body);
  }
}

/** Resolves stable CAD occurrence ids without confusing robot membership with physical ownership. */
class SimulationAssemblyParts {
  final simulation:Simulation;
  final robots:Array<AssemblyRobot>;
  final objects:Array<GripObject>;
  final project:ProjectDocumentSession;
  final definitions:Map<String, String> = new Map();
  final components:Map<String, materia.assembly.AssemblyDefinition.AssemblyComponentDefinition> = new Map();
  final cache:Map<String, SimulationAssemblyPart> = new Map();

  public function new(simulation:Simulation, robots:Array<AssemblyRobot>, objects:Array<GripObject>, project:ProjectDocumentSession) {
    this.simulation = simulation;
    this.robots = robots.copy();
    this.objects = objects;
    this.project = project;
    var assembly = project.projectAssemblyDefinition;
    if (assembly == null) throw "Simulated assembly parts require an assembly";
    var flat = AssemblyDefinitionFlattener.flatten(assembly);
    for (occurrence in flat.occurrences) definitions.set("project:" + occurrence.id, occurrence.definition);
    for (component in flat.definitions) components.set(component.id, component);
  }

  /** Resolve a named CAD connector in metres from the current rebuilt component definition. */
  public function connectorFrame(id:String, name:String):materia.assembly.AssemblyRecord.AssemblyFrame {
    var key = definitions.get(id), component = key == null ? null : components.get(key);
    var physical = project.projectPhysical;
    if (component == null || physical == null) throw 'No CAD connector definition for "$id/$name"';
    var found = [for (connector in component.connectors) if (connector.name == name) connector.frame];
    if (found.length != 1) throw 'No unique named CAD connector "$id/$name"';
    var frame = found[0], scale = physical.metresPerUnit;
    return {x:frame.x*scale,y:frame.y*scale,z:frame.z*scale,qx:frame.qx,qy:frame.qy,qz:frame.qz,qw:frame.qw};
  }

  public function get(id:String):SimulationAssemblyPart {
    var cached = cache.get(id);
    if (cached != null) return cached;
    var definition = definitions.get(id);
    var physical = project.projectPhysical;
    if (definition == null || physical == null) throw 'No CAD physical data for "$id"';
    var centre = project.assemblyPreviewCenter(definition);
    if (centre == null) throw 'No CAD preview centre for "$id"';
    var record = project.scene.object(id);
    if (record == null) throw 'No scene occurrence "$id"';
    var found = [for (body in physical.parts) if (body.id == definition) body];
    var component = components.get(definition);
    if (found.length != 1 || component == null) throw 'No CAD physical part for "$id"';
    var source = cadbridge.AssemblySimulationBridge.collisionPieces(id, component, found[0]);
    if (source.length == 0) throw 'No CAD collision hull for "$id"';
    var pieces = [for (piece in source) [for (value in piece) value * physical.metresPerUnit]];
    var parts = [for (robot in robots) for (part in robot.parts) if (part.id == id) part];
    var bodies = [for (entry in objects) if (entry.id == id) entry.object];
    if (parts.length + bodies.length != 1) throw 'No unique simulation carrier for "$id"';
    var result = new SimulationAssemblyPart(id, simulation, [for (value in centre) value * physical.metresPerUnit],
      pieces, parts.length == 1 ? parts[0] : null, bodies.length == 1 ? bodies[0] : null);
    cache.set(id, result);
    return result;
  }
}
