package machinekit.pressbrake.planning;

import cadkit.modeling.AssemblyModel;
import cadkit.modeling.AssemblyState;
import cadkit.modeling.Location;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import machinekit.assembly.MachineAssembly;
import machinekit.component.CollisionHullFacet;
import machinekit.component.MachineComponent;
import machinekit.pressbrake.PressBrakeProfile;
import machinekit.pressbrake.ToolLayout;
import machinekit.pressbrake.ToolSegment;
import machinekit.pressbrake.ToolStation;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materialkit.sheetmetal.SheetDiagnosis;
import std.collections.ReadonlyArray;

/** Assembly-derived press geometry and compiled member kinematics. The assembly remains the owner of physical facts. */
class PressGeometry {
  public final bedLength:Float;
  public final bedTopHeight:Float;
  public final openHeight:Float;
  public final throatY:Float;
  public final capacityN:Float;
  public final profile:PressBrakeProfile;
  public final installedTools:ToolLayout;
  public final ramEnvelope:PressEnvelope;
  public final ramTravel:PressTravel;
  public final depthTravel:PressTravel;
  public final backgaugeX:PressTravel;
  public final backgaugeR:PressTravel;
  final toolStations:Array<PressStationGeometry>;
  final fingerShapes:Array<PressEnvelope>;
  final contactDatums:Array<PressFingerDatum>;
  final otherVolumes:Array<PressMachineMember>;

  public function new(bedLength:Float,
      bedTopHeight:Float,
      openHeight:Float,
      throatY:Float,
      capacityN:Float,
      profile:PressBrakeProfile,
      installedTools:ToolLayout,
      ramEnvelope:PressEnvelope,
      ramTravel:PressTravel,
      backgaugeX:PressTravel,
      backgaugeR:PressTravel,
      stations:Array<PressStationGeometry>,
      fingers:Array<PressEnvelope>,
      contacts:Array<PressFingerDatum>,
      members:Array<PressMachineMember>,
      depthTravel:PressTravel) {
    if (profile == null || !(bedLength > 0 && openHeight > 0 && capacityN > 0) || !Math.isFinite(bedLength
      + bedTopHeight + openHeight + throatY + capacityN)) {
      throw "Invalid press geometry dimensions or capacity";
    }
    this.bedLength = bedLength;
    this.bedTopHeight = bedTopHeight;
    this.openHeight = openHeight;
    this.throatY = throatY;
    this.capacityN = capacityN;
    this.profile = profile;
    this.ramEnvelope = ramEnvelope;
    this.ramTravel = ramTravel;
    this.backgaugeX = backgaugeX;
    this.backgaugeR = backgaugeR;
    this.installedTools = installedTools;
    this.depthTravel = depthTravel;
    if (installedTools == null || installedTools.bedLength != bedLength || installedTools.stations().length
      != stations.length) {
      throw "Installed tooling disagrees with evaluated press stations";
    }
    toolStations = stations.copy();
    fingerShapes = fingers.copy();
    contactDatums = contacts.copy();
    otherVolumes = members.copy();
    for (installed in installedTools.stations()) {
      station(installed.id);
    }
    for (i in 0...toolStations.length) {
      for (j in 0...i) {
        if (toolStations[i].id
          == toolStations[j].id) {
          throw 'Duplicate press station "${toolStations[i].id}"';
        }
      }
    }
  }

  public function stations():ReadonlyArray<PressStationGeometry> return toolStations;
  public function fingers():ReadonlyArray<PressEnvelope> return fingerShapes;
  public function fingerContacts():ReadonlyArray<PressFingerDatum> return contactDatums;
  public function machineMembers():ReadonlyArray<PressMachineMember> return otherVolumes;

  public function installedStation(id:String):ToolStation {
    for (station in installedTools.stations()) {
      if (station.id == id) return station;
    }
    throw new SheetDiagnosis("press.station-not-installed",
      "No installed tool station has the requested identity",
      [id]);
  }

  public function station(id:String):PressStationGeometry {
    for (station in toolStations) {
      if (station.id == id) return station;
    }
    throw 'Press geometry has no installed station "$id"';
  }

  /** Derive geometry at joint zero, regardless of the editor's current pose. */
  public static function of(source:PressGeometrySource):PressGeometry {
    if (source == null) throw "Press geometry needs an assembly source";
    var assembly = source.pressAssembly(), datums = source.pressGeometryDatums();
    if (assembly == null || datums == null || datums.tools == null || datums.tools.length == 0 || datums.fingers == null
      || datums.fingers.length == 0) {
      throw "Press geometry needs installed tooling and finger datums";
    }
    var model = new AssemblyModel("mm");
    assembly.addTo(model, "");
    var state = new AssemblyState(model.definition("press-geometry"));
    state.setJoint(datums.ramJoint, 0);
    state.setJoint(datums.gaugeXJoint, 0);
    if (datums.gaugeRJoint != null) state.setJoint(datums.gaugeRJoint, 0);
    state.forwardKinematics();
    var left = state.worldConnector(datums.bed, "left"), right = state.worldConnector(datums.bed, "right");
    if (Math.abs(left.y - right.y) > 1e-6
      || Math.abs(left.z - right.z) > 1e-6) {
      throw "Press bed endpoints are not aligned with the press X axis";
    }
    var ramMount = state.worldConnector(datums.ram, "tool-mount");
    var throat = state.worldConnector(datums.throat, "throat");
    var stations:Array<PressStationGeometry> = [];
    for (tool in datums.tools) {
      var punch = state.worldConnector(tool.punch, "contact"), die = state.worldConnector(tool.die, "contact");
      if (Math.abs(punch.y - die.y) > 1e-6) throw 'Station "${tool.station}" punch and die contact lines disagree';
      stations.push(new PressStationGeometry(tool.station, die.z, punch.y, punch.z));
    }
    var fingers:Array<PressEnvelope> = [];
    var contacts:Array<PressFingerDatum> = [];
    for (id in datums.fingers) {
      fingers.push(envelope(assembly, state, id));
      var point = state.worldConnector(id, "contact");
      contacts.push(new PressFingerDatum(id, point.x, point.y, point.z));
    }
    // One FK snapshot owns every moving member, including coupled rods, nuts and screws.
    var last:Array<Float> = [];
    var locations:Map<String, {frame:AssemblyFrame, location:Location}> = [];
    function memberPose(id:String, ram:Float, x:Float, r:Float, depth:Float):Location {
      if (last.length == 0 || last[0] != ram || last[1] != x || last[2] != r || last[3] != depth) {
        state.setJoint(datums.ramJoint, ram);
        state.setJoint(datums.gaugeXJoint, x);
        if (datums.gaugeRJoint != null) state.setJoint(datums.gaugeRJoint, r);
        state.setJoint(datums.depthJoint, depth);
        state.forwardKinematics();
        last = [ram, x, r, depth];
      }
      var frame = state.worldPose(id), cached = locations.get(id);
      if (cached != null) {
        var before = cached.frame;
        if (frame.x == before.x && frame.y == before.y && frame.z == before.z && frame.qx == before.qx
          && frame.qy == before.qy && frame.qz == before.qz && frame.qw == before.qw) {
          return cached.location;
        }
      }
      var result = location(frame);
      locations.set(id, {frame: frame, location: result});
      return result;
    }
    var toolMembers:Map<String, Bool> = [];
    for (tool in datums.tools) {
      var matches = [for (item in source.pressToolLayout().stations()) if (item.id == tool.station) item];
      if (matches.length == 0 || tool.punches.length != matches[0].punches.placements(0).length
        || tool.dies.length != matches[0].dies.placements(0).length) {
        throw "Tool datums must account for every installed segment";
      }
      for (id in tool.punches.concat(tool.dies)) {
        if (toolMembers.exists(id)) throw 'Duplicate installed tool member "$id"';
        var found = false;
        for (entry in assembly.components()) {
          if (entry.id == id && (entry.component is ToolSegment)) found = true;
        }
        if (!found) throw 'Missing installed tool member "$id"';
        toolMembers.set(id, true);
      }
    }
    var members:Array<PressMachineMember> = [];
    for (entry in assembly.components()) {
      // ToolSegment's complete rows are checked analytically, with their grooves and horns.
      if (toolMembers.exists(entry.id)) continue;
      if (!entry.component.hasGeometry()) continue;
      var id = entry.id, pieces = memberPieces(id, entry.component);
      members.push(new PressMachineMember(id, pieces, (ram, x, r, depth) -> memberPose(id, ram, x, r, depth)));
    }
    return new PressGeometry(Math.abs(right.x - left.x),
      left.z,
      ramMount.z - left.z,
      throat.y,
      source.pressCapacityN(),
      source.pressProfile(),
      source.pressToolLayout(),
      envelope(assembly, state, datums.ram),
      travel(state, datums.ramJoint),
      travel(state, datums.gaugeXJoint),
      datums.gaugeRJoint == null ? new PressTravel(0, 0) : travel(state, datums.gaugeRJoint),
      stations,
      fingers,
      contacts,
      members,
      travel(state, datums.depthJoint));
  }

  static function point(pose:AssemblyFrame, x:Float, y:Float, z:Float):Vector {
    var value = AssemblyFrames.transformPoint(pose, x, y, z);
    return new Vector(value.x, value.y, value.z);
  }

  static function location(pose:AssemblyFrame):Location {
    return new Location(new Plane(new Vector(pose.x, pose.y, pose.z),
      point(pose, 1, 0, 0).subtract(point(pose, 0, 0, 0)),
      point(pose, 0, 0, 1).subtract(point(pose, 0, 0, 0))));
  }

  static function memberPieces(id:String, component:MachineComponent):ReadonlyArray<ConvexPrism> {
    var authored = CollisionHullFacet.of(component), pieces:Array<ConvexPrism> = [];
    if (authored != null) {
      for (hull in authored.hulls) {
        var piece = boxHull(id + ":" + pieces.length, hull, AssemblyFrames.identity());
        if (piece == null) {
          pieces = [];
          break;
        }
        pieces.push(piece);
      }
    }
    if (pieces.length > 0) return pieces;
    var part = component.geometry();
    defer part.close();
    var bounds = PressEnvelope.of(part, AssemblyFrames.identity());
    return PressCollisionGeometry.box(MachineMember(id), id, bounds, new Vector()).pieces();
  }

  /** Preserve authored box pieces without filling the clear space between a carriage's uprights. */
  static function boxHull(id:String, hull:Array<Float>, pose:AssemblyFrame):Null<ConvexPrism> {
    if (hull.length != 24) return null;
    var low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    var high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    for (i in 0...8) {
      for (axis in 0...3) {
        low[axis] = Math.min(low[axis], hull[i * 3 + axis]);
        high[axis] = Math.max(high[axis], hull[i * 3 + axis]);
      }
    }
    for (axis in 0...3) {
      if (high[axis] <= low[axis]) return null;
    }
    var corners = 0;
    for (i in 0...8) {
      var corner = 0;
      for (axis in 0...3) {
        var value = hull[i * 3 + axis];
        if (value == high[axis]) corner |= 1 << axis;
        else if (value != low[axis]) return null;
      }
      corners |= 1 << corner;
    }
    if (corners != 255) return null;
    var along = AssemblyFrames.transformVector(pose, 0, 0, high[2] - low[2]);
    return new ConvexPrism(id, [
      point(pose, low[0], low[1], low[2]),
      point(pose, high[0], low[1], low[2]),
      point(pose, high[0], high[1], low[2]),
      point(pose, low[0], high[1], low[2])
    ], new Vector(along.x, along.y, along.z));
  }

  static function travel(state:AssemblyState, id:String):PressTravel {
    for (joint in state.definition.joints) {
      if (joint.id == id) {
        if (joint.type != AssemblyJointType.Prismatic || joint.limits.lower == null
          || joint.limits.upper == null) {
          throw 'Press joint "$id" needs finite prismatic travel limits';
        }
        return new PressTravel(joint.limits.lower, joint.limits.upper);
      }
    }
    throw 'Press geometry has no joint "$id"';
  }

  static function envelope(assembly:MachineAssembly, state:AssemblyState, id:String):PressEnvelope {
    for (entry in assembly.components()) {
      if (entry.id == id) {
        var part = entry.component.geometry();
        defer part.close();
        var result = PressEnvelope.of(part, state.worldPose(id));
        return result;
      }
    }
    throw 'Press geometry has no member "$id"';
  }
}
