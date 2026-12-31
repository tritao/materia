package materia.process.session;

import NativeKitSim;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.process.session.AssemblyRobot.AssemblyPart;
import materia.process.session.SimulatedTools.GripObject;
import materia.robot.simulation.Simulation;
import materia.sim.SimObject;
import materia.sim.runtime.SessionBuildContext;
import materia.spatial.Transform3;

/** What physically carries a CAD occurrence in the simulation. Poses and pieces are metres in the occurrence frame. */
interface SimulationPartCarrier extends materia.robot.simulation.SimulationObjectFixture {
  function freeBody():SimObject;
  function attachFixedToLink(robotIndex:Int, linkIndex:Int):Void;
  function detachFixedFromLink():Void;
  function attached():Bool;
  function pose():{position:Array<Float>, rotation:Array<Float>};
  /** Convex pieces in the occurrence's CAD frame (`AssemblyPhysical.collisionPieces`). */
  function pieces():Array<Array<Float>>;
  /** Whether the carried bodies overlap an oriented volume, using SimKit's shape-level test. */
  function overlapsVolume(pose:Transform3, halfExtents:Array<Float>):Bool;
  /** Free bodies the scene owns, as opposed to links a robot carries. */
  function free():Bool;
  function setMass(mass:Float):Void;
  /** Excludes these bodies from one robot link's rigid-body contacts. */
  function excludeContactWith(robotIndex:Int, linkIndex:Int):Void;
}

/** Common ownership operations on the exact native carrier behind a CAD member. */
class NativePartFixture implements materia.robot.simulation.SimulationObjectFixture {
  final part:Null<AssemblyPart>;
  final object:Null<SimObject>;
  var fixedFollower:Null<nksim_joint> = null;
  final rigidRetentions:Map<Int, materia.sim.SimFixedJoint> = [];

  public function new(final simulation:Simulation, ?part:AssemblyPart, ?object:SimObject) {
    if ((part == null) == (object == null)) throw "A fixture needs exactly one native carrier";
    this.part = part;
    this.object = object;
  }

  public function freeBody():SimObject {
    final body = object;
    if (body == null) throw "Articulated fixture has no independent body";
    return body;
  }

  public function attachFixedToLink(robotIndex:Int, linkIndex:Int):Void {
    final body = object;
    if (part != null || body == null) throw "Fixture is not an independent CAD body";
    if (fixedFollower != null) throw "Fixture is already attached to a robot link";
    fixedFollower = simulation.createObjectFixedFollower(robotIndex, linkIndex, body);
  }

  public function detachFixedFromLink():Void {
    final joint = fixedFollower;
    if (joint == null) throw "Fixture has no fixed robot-link attachment";
    simulation.destroyObjectJoint(joint);
    fixedFollower = null;
  }

  public function attached():Bool return fixedFollower != null;

  public function retain(body:SimObject, world:Transform3):Void {
    final member = part;
    final carrier = object;
    var parent = member != null ? simulation.linkPose(member.robotIndex, member.linkIndex) : null;
    if (carrier != null) {
      final live = simulation.objectPose(carrier);
      parent = {position: [live.x, live.y, live.z], rotation: [live.qx, live.qy, live.qz, live.qw]};
    }
    if (parent == null) throw "Fixture lost its fastening carrier";
    final pose = Transform3.fromArrays(parent.position, parent.rotation).inverse().compose(world);
    if (member != null) simulation.holdObjectOnLink(body, member.robotIndex, member.linkIndex, pose);
    else if (carrier != null) simulation.holdObjectOnObject(body, carrier, pose);
  }

  /** Final clamping must not drive a kinematic child against its free dynamic parent. */
  public function retainRigid(body:SimObject):Void {
    final carrier = object;
    if (carrier != null && carrier.motion == materia.sim.MotionType.Dynamic) {
      final key = body.handle.rawValue;
      if (carries(body) && rigidRetentions.exists(key)) return;
      simulation.stopForTopologyChange();
      if (carries(body)) simulation.releaseObject(body);
      rigidRetentions.set(key, simulation.createObjectMeasuredFixedJoint(carrier, body));
    } else {
      retain(body, simulation.objectPose(body));
    }
  }

  public function releaseRigid(body:SimObject):Void {
    if (!carries(body)) throw "Fixture does not retain this body";
    final key = body.handle.rawValue;
    final joint = rigidRetentions.get(key);
    if (joint != null) {
      simulation.stopForTopologyChange();
      joint.dispose();
      rigidRetentions.remove(key);
    } else {
      simulation.releaseObject(body);
    }
  }

  public function carries(body:SimObject):Bool {
    final member = part;
    final carrier = object;
    if (member != null) {
      return simulation.objectCarrier(body) == simulation.linkBody(member.robotIndex,
        member.linkIndex);
    }
    return carrier != null && simulation.objectCarrier(body) == simulation.objectBody(carrier);
  }

  public function threadedBody():nksim_body {
    final member = part;
    final carrier = object;
    if (member != null) return simulation.linkBody(member.robotIndex, member.linkIndex);
    if (carrier != null) return simulation.objectBody(carrier);
    throw "Fixture has no native body to thread into";
  }
}

class ArticulatedPartCarrier extends NativePartFixture implements SimulationPartCarrier {
  final member:AssemblyPart;
  final hulls:Array<Array<Float>>;

  public function new(simulation:Simulation, part:AssemblyPart, pieces:Array<Array<Float>>) {
    super(simulation, part, null);
    this.member = part;
    this.hulls = [for (piece in pieces) piece.copy()];
  }

  public function pose():{position:Array<Float>, rotation:Array<Float>} return AssemblyRobot.partPose(simulation,
    member);
  public function pieces():Array<Array<Float>> return [for (piece in hulls) piece.copy()];
  public function overlapsVolume(pose:Transform3, halfExtents:Array<Float>):Bool return false;
  public function free():Bool return false;
  public function setMass(mass:Float):Void throw 'Articulated part "${member.id}" has no free mass';
  public function excludeContactWith(robotIndex:Int, linkIndex:Int):Void {}
}

class RigidObjectCarrier extends NativePartFixture implements SimulationPartCarrier {
  final center:Array<Float>;
  final hulls:Array<Array<Float>>;

  public function new(simulation:Simulation, final body:SimObject, center:Array<Float>, pieces:Array<Array<Float>>) {
    super(simulation, null, body);
    this.center = center.copy();
    this.hulls = [for (piece in pieces) piece.copy()];
  }

  public function pose():{position:Array<Float>, rotation:Array<Float>} {
    final live = simulation.objectPose(body);
    return AssemblyRobot.compose({position: [live.x, live.y, live.z], rotation: [live.qx, live.qy, live.qz, live.qw]},
      AssemblyFrames.translation(-center[0], -center[1], -center[2]));
  }

  public function pieces():Array<Array<Float>> return [for (piece in hulls) piece.copy()];
  public function overlapsVolume(pose:Transform3, halfExtents:Array<Float>):Bool return body.overlapsVolume(pose,
    halfExtents);
  public function free():Bool return true;
  public function setMass(mass:Float):Void body.setMass(mass);
  public function excludeContactWith(robotIndex:Int, linkIndex:Int):Void simulation.excludeContactPair(robotIndex,
    linkIndex,
    body);
}

/** A CAD occurrence's live frame and collision pieces, delegated to its actual physical carrier. */
class SimulationAssemblyPart implements materia.robot.simulation.SimulationObjectFixture implements StockPoseSource {
  /** Preview geometry centre in the occurrence's own frame, in metres. */
  public final center:Array<Float>;
  /** Convex pieces in that same CAD frame, in metres. Contact policy is separate from geometry. */
  public var pieces:Array<Array<Float>> {
    get return carrier.pieces();
  }
  public var freeObject:Bool {
    get return carrier.free();
  }

  public function new(public final id:String, center:Array<Float>, final carrier:SimulationPartCarrier) {
    this.center = center.copy();
  }

  public function freeBody():SimObject return carrier.freeBody();
  public function attachFixedToLink(robotIndex:Int, linkIndex:Int):Void carrier.attachFixedToLink(robotIndex,
    linkIndex);
  public function detachFixedFromLink():Void carrier.detachFixedFromLink();
  public var attachedToRobotLink:Bool {
    get return carrier.attached();
  }
  public function retain(body:SimObject, world:Transform3):Void carrier.retain(body, world);
  public function retainRigid(body:SimObject):Void carrier.retainRigid(body);
  public function releaseRigid(body:SimObject):Void carrier.releaseRigid(body);
  public function carries(body:SimObject):Bool return carrier.carries(body);
  public function threadedBody():nksim_body return carrier.threadedBody();
  public function pose():{position:Array<Float>, rotation:Array<Float>} return carrier.pose();
  public function overlapsVolume(pose:Transform3,
      halfExtents:Array<Float>):Bool return carrier.overlapsVolume(pose, halfExtents);
  public function setMass(mass:Float):Void carrier.setMass(mass);
  public function excludeContactWith(robotIndex:Int, linkIndex:Int):Void carrier.excludeContactWith(robotIndex,
    linkIndex);
}

/** Resolves stable CAD occurrence ids without confusing robot membership with physical ownership. */
class SimulationAssemblyParts {
  final robots:Array<AssemblyRobot>;
  final carriers:Map<String, SimulationPartCarrier>;
  final definitions:Map<String, String> = Map();
  final components:Map<String, materia.assembly.AssemblyDefinition.AssemblyComponentDefinition> = Map();
  final cache:Map<String, SimulationAssemblyPart> = Map();

  public function new(final simulation:Simulation,
      robots:Array<AssemblyRobot>,
      final objects:Array<GripObject>,
      final project:SessionBuildContext,
      ?carriers:Map<String, SimulationPartCarrier>) {
    this.robots = robots.copy();
    this.carriers = carriers ?? Map<String, SimulationPartCarrier>();
    final assembly = project.assemblyDefinition();
    if (assembly == null) throw "Simulated assembly parts require an assembly";
    final flat = AssemblyDefinitionFlattener.flattenView(assembly);
    for (occurrence in flat.occurrences) definitions.set("project:" + occurrence.id, occurrence.definition);
    for (component in flat.definitions) components.set(component.id, component);
  }

  /** Resolve a named CAD connector in metres from the current rebuilt component definition. */
  public function connectorFrame(id:String, name:String):AssemblyFrame {
    final key = definitions.get(id);
    final component = key == null ? null : components.get(key);
    final physical = project.physical();
    if (component == null || physical == null) throw 'No CAD connector definition for "$id/$name"';
    final found = [for (connector in component.connectors) if (connector.name == name) connector.frame];
    if (found.length != 1) throw 'No unique named CAD connector "$id/$name"';
    final frame = found[0];
    final scale = physical.metresPerUnit;
    return AssemblyFrame(frame.x * scale, frame.y * scale, frame.z * scale, frame.qx, frame.qy, frame.qz, frame.qw);
  }

  public function get(id:String):SimulationAssemblyPart {
    final cached = cache.get(id);
    if (cached != null) return cached;
    final definition = definitions.get(id);
    final physical = project.physical();
    if (definition == null || physical == null) throw 'No CAD physical data for "$id"';
    final centre = project.assemblyPreviewCenter(definition);
    if (centre == null) throw 'No CAD preview centre for "$id"';
    if (!project.hasSceneObject(id)) throw 'No scene occurrence "$id"';
    final found = [for (body in physical.parts) if (body.id == definition) body];
    final component = components.get(definition);
    if (found.length != 1 || component == null) throw 'No CAD physical part for "$id"';
    final custom = carriers.get(id);
    var pieces:Array<Array<Float>> = [];
    if (custom == null) {
      final source = materia.assembly.AssemblyPhysical.collisionPieces(id, component, found[0]);
      if (source.length == 0) throw 'No CAD collision hull for "$id"';
      pieces = [for (piece in source) [for (value in piece) value * physical.metresPerUnit]];
    }
    final parts = [for (robot in robots) for (part in robot.parts) if (part.id == id) part];
    final bodies = [for (entry in objects) if (entry.id == id) entry.object];
    if (parts.length + bodies.length != 1) throw 'No unique simulation carrier for "$id"';
    final centreMetres = [for (value in centre) value * physical.metresPerUnit];
    final carrier:SimulationPartCarrier = custom ?? (if (parts.length == 1) ArticulatedPartCarrier(simulation, parts[0],
      pieces) else RigidObjectCarrier(simulation, bodies[0], centreMetres, pieces));
    final result = SimulationAssemblyPart(id, centreMetres, carrier);
    cache.set(id, result);
    return result;
  }
}
