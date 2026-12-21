package app;

import app.AssemblyRobot.AssemblyPart;
import app.SimulatedTools.GripObject;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import nativekit.sim.SimObject;
import nativekit.sim.SimPose;
import robotkit.runtime.Simulation;

/** What physically carries a CAD occurrence in the simulation. Poses and pieces are metres in the occurrence frame. */
interface SimulationPartCarrier extends robotkit.runtime.SimulationObjectFixture {
  function freeBody():SimObject;
  function attachFixedToLink(robotIndex:Int, linkIndex:Int):Void;
  function detachFixedFromLink():Void;
  function attached():Bool;
  function pose():{position:Array<Float>, rotation:Array<Float>};
  /** Convex pieces in the occurrence's CAD frame (`AssemblySimulationBridge.collisionPieces`). */
  function pieces():Array<Array<Float>>;
  /** Whether the carried bodies overlap an oriented volume, using SimKit's shape-level test. */
  function overlapsVolume(pose:SimPose, halfExtents:Array<Float>):Bool;
  /** Free bodies the scene owns, as opposed to links a robot carries. */
  function free():Bool;
  function setMass(mass:Float):Void;
  /** Excludes these bodies from one robot link's rigid-body contacts. */
  function excludeContactWith(robotIndex:Int, linkIndex:Int):Void;
}

/** Common ownership operations on the exact native carrier behind a CAD member. */
class NativePartFixture implements robotkit.runtime.SimulationObjectFixture {
  final simulation:Simulation;
  final part:Null<AssemblyPart>;
  final object:Null<SimObject>;
  var fixedFollower:Null<NativeKitSim.nksim_joint>;
  public function new(simulation:Simulation, ?part:AssemblyPart, ?object:SimObject) {
    if ((part == null) == (object == null)) throw "A fixture needs exactly one native carrier";
    this.simulation = simulation; this.part = part; this.object = object;
  }
  public function freeBody():SimObject {
    if (object == null) throw "Articulated fixture has no independent body";
    return object;
  }
  public function attachFixedToLink(robotIndex:Int, linkIndex:Int):Void {
    if (fixedFollower != null) throw "Fixture is already attached";
    fixedFollower = simulation.createObjectFixedFollower(robotIndex, linkIndex, freeBody());
  }
  public function detachFixedFromLink():Void {
    if (fixedFollower == null) throw "Fixture has no link attachment";
    simulation.destroyObjectJoint(fixedFollower); fixedFollower = null;
  }
  public function attached():Bool return fixedFollower != null;
  public function retain(body:SimObject, world:SimPose):Void {
    var parent = part == null ? null : simulation.linkPose(part.robotIndex,part.linkIndex);
    if (object != null) {
      var live = simulation.objectPose(object);
      parent = {position:[live.x,live.y,live.z],rotation:[live.qx,live.qy,live.qz,live.qw]};
    }
    if (parent == null) throw "Fixture lost its native carrier";
    var p = parent.position, q = parent.rotation;
    var relative = AssemblyFrames.compose(AssemblyFrames.inverse({x:p[0],y:p[1],z:p[2],qx:q[0],qy:q[1],qz:q[2],qw:q[3]}),
      {x:world.x,y:world.y,z:world.z,qx:world.qx,qy:world.qy,qz:world.qz,qw:world.qw});
    var pose = new SimPose(relative.x,relative.y,relative.z,relative.qx,relative.qy,relative.qz,relative.qw);
    if (part != null) simulation.holdObjectOnLink(body,part.robotIndex,part.linkIndex,pose);
    else if (object != null) simulation.holdObjectOnObject(body,object,pose);
  }
  public function carries(body:SimObject):Bool return simulation.objectCarrier(body) == threadedBody();
  public function threadedBody():NativeKitSim.nksim_body {
    if (part != null) return simulation.linkBody(part.robotIndex,part.linkIndex);
    if (object != null) return simulation.objectBody(object);
    throw "Fixture lost its native body";
  }
}

/** A link of a simulated robot assembly. */
class ArticulatedPartCarrier extends NativePartFixture implements SimulationPartCarrier {
  final fixedPieces:Array<Array<Float>>;
  public function new(simulation:Simulation, part:AssemblyPart, pieces:Array<Array<Float>>) {
    super(simulation, part); fixedPieces = [for (piece in pieces) piece.copy()];
  }
  public function pose():{position:Array<Float>, rotation:Array<Float>} { var member = part; if (member == null) throw "Articulated occurrence lost its link"; return AssemblyRobot.partPose(simulation, member); }
  public function pieces():Array<Array<Float>> return fixedPieces;
  public function overlapsVolume(pose:SimPose, halfExtents:Array<Float>):Bool return false;
  public function free():Bool return false;
  public function setMass(mass:Float):Void throw "Articulated occurrence has no free mass";
  public function excludeContactWith(robotIndex:Int, linkIndex:Int):Void {}
}

/** One free rigid scene body, framed at its preview centre. */
class RigidObjectCarrier extends NativePartFixture implements SimulationPartCarrier {
  final center:Array<Float>;
  final fixedPieces:Array<Array<Float>>;
  public function new(simulation:Simulation, object:SimObject, center:Array<Float>, pieces:Array<Array<Float>>) {
    super(simulation, null, object); this.center = center.copy();
    fixedPieces = [for (piece in pieces) piece.copy()];
  }
  public function pose():{position:Array<Float>, rotation:Array<Float>} {
    var live = simulation.objectPose(freeBody());
    return AssemblyRobot.compose({position: [live.x, live.y, live.z], rotation: [live.qx, live.qy, live.qz, live.qw]},
      AssemblyFrames.translation(-center[0], -center[1], -center[2]));
  }
  public function pieces():Array<Array<Float>> return fixedPieces;
  public function overlapsVolume(pose:SimPose, halfExtents:Array<Float>):Bool return freeBody().overlapsVolume(pose, halfExtents);
  public function free():Bool return true;
  /** Machining changes its material volume. */
  public function setMass(mass:Float):Void freeBody().setMass(mass);
  public function excludeContactWith(robotIndex:Int, linkIndex:Int):Void simulation.excludeContactPair(robotIndex, linkIndex, freeBody());
}

/** Physical sheet stock: its wall and bend bodies change on springback, so every query resolves them afresh. */
class SheetStockCarrier extends NativePartFixture implements SimulationPartCarrier {
  final stock:SimulatedSheetStock;
  public function new(simulation:Simulation, stock:SimulatedSheetStock) { super(simulation, null, stock.sheet.root); this.stock = stock; }
  public function pose():{position:Array<Float>, rotation:Array<Float>} return stock.occurrencePose();
  public function pieces():Array<Array<Float>> return stock.collisionPieces();
  public function overlapsVolume(pose:SimPose, halfExtents:Array<Float>):Bool {
    for (part in stock.sheet.physicalParts()) if (part.object.overlapsVolume(pose, halfExtents)) return true;
    return false;
  }
  public function free():Bool return true;
  public function setMass(mass:Float):Void throw "Authored sheet mass comes from its developed graph and material";
  public function excludeContactWith(robotIndex:Int, linkIndex:Int):Void {}
}

/** A CAD occurrence's live frame and collision pieces through whatever carries it. */
class SimulationAssemblyPart implements robotkit.runtime.SimulationObjectFixture {
  public final id:String;
  /** Preview geometry centre in the occurrence's own frame, in metres. */
  public final center:Array<Float>;
  /** Convex pieces in that same CAD frame, in metres. Contact policy is separate from geometry. */
  public var pieces(get, never):Array<Array<Float>>;
  public var freeObject(get, never):Bool;
  final carrier:SimulationPartCarrier;

  public function new(id:String, center:Array<Float>, carrier:SimulationPartCarrier) {
    this.id = id; this.center = center.copy(); this.carrier = carrier;
  }
  public function freeBody():SimObject return carrier.freeBody();
  public function attachFixedToLink(robotIndex:Int, linkIndex:Int):Void carrier.attachFixedToLink(robotIndex,linkIndex);
  public function detachFixedFromLink():Void carrier.detachFixedFromLink();
  public var attachedToRobotLink(get, never):Bool;
  function get_attachedToRobotLink():Bool return carrier.attached();
  public function retain(body:SimObject, world:SimPose):Void carrier.retain(body,world);
  public function carries(body:SimObject):Bool return carrier.carries(body);
  public function threadedBody():NativeKitSim.nksim_body return carrier.threadedBody();
  function get_pieces():Array<Array<Float>> return carrier.pieces();
  function get_freeObject():Bool return carrier.free();
  public function pose():{position:Array<Float>, rotation:Array<Float>} return carrier.pose();
  public function overlapsVolume(pose:SimPose, halfExtents:Array<Float>):Bool return carrier.overlapsVolume(pose, halfExtents);
  public function setMass(mass:Float):Void carrier.setMass(mass);
  public function excludeContactWith(robotIndex:Int, linkIndex:Int):Void carrier.excludeContactWith(robotIndex, linkIndex);
}

/** Resolves stable CAD occurrence ids without confusing robot membership with physical ownership. */
class SimulationAssemblyParts {
  final simulation:Simulation;
  final robots:Array<AssemblyRobot>;
  final objects:Array<GripObject>;
  final stocks:Array<SimulatedSheetStock>;
  final project:ProjectDocumentSession;
  final definitions:Map<String, String> = new Map();
  final components:Map<String, materia.assembly.AssemblyDefinition.AssemblyComponentDefinition> = new Map();
  final cache:Map<String, SimulationAssemblyPart> = new Map();

  public function new(simulation:Simulation, robots:Array<AssemblyRobot>, objects:Array<GripObject>, project:ProjectDocumentSession, ?stocks:Array<SimulatedSheetStock>) {
    this.simulation = simulation;
    this.robots = robots.copy();
    this.objects = objects;
    this.project = project;
    this.stocks = stocks == null ? [] : stocks.copy();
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
    var liveStock:Null<SimulatedSheetStock> = null;
    for (stock in stocks) if (stock.id == id) liveStock = stock;
    var pieces:Array<Array<Float>> = [];
    if (liveStock == null) {
      var source = cadbridge.AssemblySimulationBridge.collisionPieces(id, component, found[0]);
      if (source.length == 0) throw 'No CAD collision hull for "$id"';
      pieces = [for (piece in source) [for (value in piece) value * physical.metresPerUnit]];
    }
    var parts = [for (robot in robots) for (part in robot.parts) if (part.id == id) part];
    var bodies = [for (entry in objects) if (entry.id == id) entry.object];
    if (parts.length + bodies.length != 1) throw 'No unique simulation carrier for "$id"';
    var centreMetres = [for (value in centre) value * physical.metresPerUnit];
    var carrier:SimulationPartCarrier = liveStock != null ? new SheetStockCarrier(simulation, liveStock)
      : parts.length == 1 ? new ArticulatedPartCarrier(simulation, parts[0], pieces)
      : new RigidObjectCarrier(simulation, bodies[0], centreMetres, pieces);
    var result = new SimulationAssemblyPart(id, centreMetres, carrier);
    cache.set(id, result);
    return result;
  }
}
