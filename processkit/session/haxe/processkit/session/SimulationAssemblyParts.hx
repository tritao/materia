package processkit.session;

import NativeKitSim;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import nativekit.sim.SimObject;
import processkit.session.AssemblyRobot.AssemblyPart;
import processkit.session.SimulatedTools.GripObject;
import robotkit.simulation.Simulation;
import spatialkit.Transform3;

/** What physically carries a CAD occurrence in the simulation. Poses and pieces are metres in the occurrence frame. */
interface SimulationPartCarrier extends robotkit.simulation.SimulationObjectFixture {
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
class NativePartFixture implements robotkit.simulation.SimulationObjectFixture {
  final simulation:Simulation;
  final part:Null<AssemblyPart>;
  final object:Null<SimObject>;
  var fixedFollower:Null<nksim_joint> = null;
  final rigidRetentions:Map<Int, nativekit.sim.SimFixedJoint> = [];

  public function new(simulation:Simulation, ?part:AssemblyPart, ?object:SimObject) {
    if ((part == null) == (object == null)) throw "A fixture needs exactly one native carrier";
    this.simulation = simulation;
    this.part = part;
    this.object = object;
  }

  public function freeBody():SimObject {
    var body = object;
    if (body == null) throw "Articulated fixture has no independent body";
    return body;
  }

  public function attachFixedToLink(robotIndex:Int, linkIndex:Int):Void {
    var body = object;
    if (part != null || body == null) throw "Fixture is not an independent CAD body";
    if (fixedFollower != null) throw "Fixture is already attached to a robot link";
    fixedFollower = simulation.createObjectFixedFollower(robotIndex, linkIndex, body);
  }

  public function detachFixedFromLink():Void {
    var joint = fixedFollower;
    if (joint == null) throw "Fixture has no fixed robot-link attachment";
    simulation.destroyObjectJoint(joint);
    fixedFollower = null;
  }

  public function attached():Bool return fixedFollower != null;

  public function retain(body:SimObject, world:Transform3):Void {
    var member = part, carrier = object;
    var parent = member != null ? simulation.linkPose(member.robotIndex, member.linkIndex) : null;
    if (carrier != null) {
      var live = simulation.objectPose(carrier);
      parent = {position: [live.x, live.y, live.z], rotation: [live.qx, live.qy, live.qz, live.qw]};
    }
    if (parent == null) throw "Fixture lost its fastening carrier";
    var pose = Transform3.fromArrays(parent.position, parent.rotation).inverse().compose(world);
    if (member != null) simulation.holdObjectOnLink(body, member.robotIndex, member.linkIndex, pose);
    else if (carrier != null) simulation.holdObjectOnObject(body, carrier, pose);
  }

  /** Final clamping must not drive a kinematic child against its free dynamic parent. */
  public function retainRigid(body:SimObject):Void {
    var carrier = object;
    if (carrier != null && carrier.motion == nativekit.sim.MotionType.Dynamic) {
      var key = body.handle.rawValue;
      if (carries(body) && rigidRetentions.exists(key)) return;
      simulation.stopForTopologyChange();
      if (carries(body)) simulation.releaseObject(body);
      rigidRetentions.set(key, simulation.createObjectMeasuredFixedJoint(carrier, body));
    } else retain(body, simulation.objectPose(body));
  }

  public function releaseRigid(body:SimObject):Void {
    if (!carries(body)) throw "Fixture does not retain this body";
    var key = body.handle.rawValue, joint = rigidRetentions.get(key);
    if (joint != null) {
      simulation.stopForTopologyChange();
      joint.dispose();
      rigidRetentions.remove(key);
    } else simulation.releaseObject(body);
  }

  public function carries(body:SimObject):Bool {
    var member = part, carrier = object;
    if (member != null) return simulation.objectCarrier(body) == simulation.linkBody(member.robotIndex,
      member.linkIndex);
    return carrier != null && simulation.objectCarrier(body) == simulation.objectBody(carrier);
  }

  public function threadedBody():nksim_body {
    var member = part, carrier = object;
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
  final body:SimObject;
  final center:Array<Float>;
  final hulls:Array<Array<Float>>;

  public function new(simulation:Simulation, body:SimObject, center:Array<Float>, pieces:Array<Array<Float>>) {
    super(simulation, null, body);
    this.body = body;
    this.center = center.copy();
    this.hulls = [for (piece in pieces) piece.copy()];
  }

  public function pose():{position:Array<Float>, rotation:Array<Float>} {
    var live = simulation.objectPose(body);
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
class SimulationAssemblyPart implements robotkit.simulation.SimulationObjectFixture implements StockPoseSource {
  public final id:String;
  /** Preview geometry centre in the occurrence's own frame, in metres. */
  public final center:Array<Float>;
  /** Convex pieces in that same CAD frame, in metres. Contact policy is separate from geometry. */
  public var pieces(get, never):Array<Array<Float>>;
  public var freeObject(get, never):Bool;
  final carrier:SimulationPartCarrier;

  public function new(id:String, center:Array<Float>, carrier:SimulationPartCarrier) {
    this.id = id;
    this.center = center.copy();
    this.carrier = carrier;
  }

  public function freeBody():SimObject return carrier.freeBody();
  public function attachFixedToLink(robotIndex:Int, linkIndex:Int):Void carrier.attachFixedToLink(robotIndex,
    linkIndex);
  public function detachFixedFromLink():Void carrier.detachFixedFromLink();
  public var attachedToRobotLink(get, never):Bool;
  function get_attachedToRobotLink():Bool return carrier.attached();
  public function retain(body:SimObject, world:Transform3):Void carrier.retain(body, world);
  public function retainRigid(body:SimObject):Void carrier.retainRigid(body);
  public function releaseRigid(body:SimObject):Void carrier.releaseRigid(body);
  public function carries(body:SimObject):Bool return carrier.carries(body);
  public function threadedBody():nksim_body return carrier.threadedBody();
  function get_pieces():Array<Array<Float>> return carrier.pieces();
  function get_freeObject():Bool return carrier.free();
  public function pose():{position:Array<Float>, rotation:Array<Float>} return carrier.pose();
  public function overlapsVolume(pose:Transform3,
      halfExtents:Array<Float>):Bool return carrier.overlapsVolume(pose, halfExtents);
  public function setMass(mass:Float):Void carrier.setMass(mass);
  public function excludeContactWith(robotIndex:Int, linkIndex:Int):Void carrier.excludeContactWith(robotIndex,
    linkIndex);
}

/** Resolves stable CAD occurrence ids without confusing robot membership with physical ownership. */
class SimulationAssemblyParts {
  final simulation:Simulation;
  final robots:Array<AssemblyRobot>;
  final objects:Array<GripObject>;
  final carriers:Map<String, SimulationPartCarrier>;
  final project:SessionBuildContext;
  final definitions:Map<String, String> = new Map();
  final components:Map<String, materia.assembly.AssemblyDefinition.AssemblyComponentDefinition> = new Map();
  final cache:Map<String, SimulationAssemblyPart> = new Map();

  public function new(simulation:Simulation,
      robots:Array<AssemblyRobot>,
      objects:Array<GripObject>,
      project:SessionBuildContext,
      ?carriers:Map<String, SimulationPartCarrier>) {
    this.simulation = simulation;
    this.robots = robots.copy();
    this.objects = objects;
    this.carriers = carriers == null ? new Map<String, SimulationPartCarrier>():carriers;
    this.project = project;
    var assembly = project.assemblyDefinition();
    if (assembly == null) throw "Simulated assembly parts require an assembly";
    var flat = AssemblyDefinitionFlattener.flatten(assembly);
    for (occurrence in flat.occurrences) definitions.set("project:" + occurrence.id, occurrence.definition);
    for (component in flat.definitions) components.set(component.id, component);
  }

  /** Resolve a named CAD connector in metres from the current rebuilt component definition. */
  public function connectorFrame(id:String, name:String):materia.assembly.AssemblyRecord.AssemblyFrame {
    var key = definitions.get(id), component = key == null ? null : components.get(key);
    var physical = project.physical();
    if (component == null || physical == null) throw 'No CAD connector definition for "$id/$name"';
    var found = [for (connector in component.connectors) if (connector.name == name) connector.frame];
    if (found.length != 1) throw 'No unique named CAD connector "$id/$name"';
    var frame = found[0], scale = physical.metresPerUnit;
    return {
      x: frame.x * scale,
      y: frame.y * scale,
      z: frame.z * scale,
      qx: frame.qx,
      qy: frame.qy,
      qz: frame.qz,
      qw: frame.qw
    };
  }

  public function get(id:String):SimulationAssemblyPart {
    var cached = cache.get(id);
    if (cached != null) return cached;
    var definition = definitions.get(id);
    var physical = project.physical();
    if (definition == null || physical == null) throw 'No CAD physical data for "$id"';
    var centre = project.assemblyPreviewCenter(definition);
    if (centre == null) throw 'No CAD preview centre for "$id"';
    if (!project.hasSceneObject(id)) throw 'No scene occurrence "$id"';
    var found = [for (body in physical.parts) if (body.id == definition) body];
    var component = components.get(definition);
    if (found.length != 1 || component == null) throw 'No CAD physical part for "$id"';
    var custom = carriers.get(id);
    var pieces:Array<Array<Float>> = [];
    if (custom == null) {
      var source = materia.assembly.AssemblyPhysical.collisionPieces(id, component, found[0]);
      if (source.length == 0) throw 'No CAD collision hull for "$id"';
      pieces = [for (piece in source)[for (value in piece) value * physical.metresPerUnit]];
    }
    var parts = [for (robot in robots) for (part in robot.parts) if (part.id == id) part];
    var bodies = [for (entry in objects) if (entry.id == id) entry.object];
    if (parts.length + bodies.length != 1) throw 'No unique simulation carrier for "$id"';
    var centreMetres = [for (value in centre) value * physical.metresPerUnit];
    var carrier:SimulationPartCarrier = custom != null ? custom : parts.length == 1
      ? new ArticulatedPartCarrier(simulation, parts[0], pieces)
      : new RigidObjectCarrier(simulation, bodies[0], centreMetres, pieces);
    var result = new SimulationAssemblyPart(id, centreMetres, carrier);
    cache.set(id, result);
    return result;
  }
}
