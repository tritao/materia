package materia.machine.pressbrake.planning;

import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.CollisionHullFacet;
import materia.machine.component.MachineComponent;
import materia.machine.pressbrake.PressBrakeProfile;
import materia.machine.pressbrake.ToolLayout;
import materia.machine.pressbrake.ToolSegment;
import materia.machine.pressbrake.ToolStation;
import materia.material.sheetmetal.SheetDiagnosis;
import std.collections.ReadonlyArray;

/** Nominal press frame dimensions and load rating. */
typedef PressFrameDimensions = {
  bedLength:Float,
  bedTopHeight:Float,
  openHeight:Float,
  throatY:Float,
  capacityN:Float
}

/** Prismatic travel limits for the press ram, depth stop and backgauge axes. */
typedef PressAxisTravels = {
  ram:PressTravel,
  depth:PressTravel,
  backgaugeX:PressTravel,
  backgaugeR:PressTravel
}

/** Assembly-evaluated press members, stations and backgauge finger geometry. */
typedef PressGeometryMembers = {
  ramEnvelope:PressEnvelope,
  stations:Array<PressStationGeometry>,
  fingers:Array<PressEnvelope>,
  contacts:Array<PressFingerDatum>,
  members:Array<PressMachineMember>
}

/** Assembly-derived press geometry and compiled member kinematics. The assembly remains the owner of physical facts. */
class PressGeometry {
  public final bedLength:Float;
  public final bedTopHeight:Float;
  public final openHeight:Float;
  public final throatY:Float;
  public final capacityN:Float;
  public final ramEnvelope:PressEnvelope;
  public final ramTravel:PressTravel;
  public final backgaugeX:PressTravel;
  public final backgaugeR:PressTravel;
  public final depthTravel:PressTravel;
  final toolStations:Array<PressStationGeometry>;
  final fingerShapes:Array<PressEnvelope>;
  final contactDatums:Array<PressFingerDatum>;
  final otherVolumes:Array<PressMachineMember>;

  public function new(frame:PressFrameDimensions,
      public final profile:PressBrakeProfile,
      public final installedTools:ToolLayout,
      travels:PressAxisTravels,
      geometry:PressGeometryMembers) {
    bedLength = frame.bedLength;
    bedTopHeight = frame.bedTopHeight;
    openHeight = frame.openHeight;
    throatY = frame.throatY;
    capacityN = frame.capacityN;
    ramEnvelope = geometry.ramEnvelope;
    ramTravel = travels.ram;
    backgaugeX = travels.backgaugeX;
    backgaugeR = travels.backgaugeR;
    depthTravel = travels.depth;
    if (profile == null || !(bedLength > 0 && openHeight > 0 && capacityN > 0) || !Math.isFinite(bedLength
      + bedTopHeight + openHeight + throatY + capacityN)) {
      throw "Invalid press geometry dimensions or capacity";
    }
    if (installedTools == null || installedTools.bedLength != bedLength || installedTools.stations().length
      != geometry.stations.length) {
      throw "Installed tooling disagrees with evaluated press stations";
    }
    toolStations = geometry.stations.copy();
    fingerShapes = geometry.fingers.copy();
    contactDatums = geometry.contacts.copy();
    otherVolumes = geometry.members.copy();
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
    throw SheetDiagnosis("press.station-not-installed",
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
    final assembly = source.pressAssembly();
    final datums = source.pressGeometryDatums();
    if (assembly == null || datums == null || datums.tools == null || datums.tools.length == 0 || datums.fingers == null
      || datums.fingers.length == 0) {
      throw "Press geometry needs installed tooling and finger datums";
    }
    final model = AssemblyModel("mm");
    assembly.addTo(model, "");
    final state = AssemblyState(model.definition("press-geometry"));
    state.setJoint(datums.ramJoint, 0);
    state.setJoint(datums.gaugeXJoint, 0);
    if (datums.gaugeRJoint != null) state.setJoint(datums.gaugeRJoint, 0);
    state.forwardKinematics();
    final left = state.worldConnector(datums.bed, "left");
    final right = state.worldConnector(datums.bed, "right");
    if (Math.abs(left.y - right.y) > 1e-6
      || Math.abs(left.z - right.z) > 1e-6) {
      throw "Press bed endpoints are not aligned with the press X axis";
    }
    final ramMount = state.worldConnector(datums.ram, "tool-mount");
    final throat = state.worldConnector(datums.throat, "throat");
    final stations:Array<PressStationGeometry> = [];
    for (tool in datums.tools) {
      final punch = state.worldConnector(tool.punch, "contact");
      final die = state.worldConnector(tool.die, "contact");
      if (Math.abs(punch.y - die.y) > 1e-6) throw 'Station "${tool.station}" punch and die contact lines disagree';
      stations.push(PressStationGeometry(tool.station, die.z, punch.y, punch.z));
    }
    final fingers:Array<PressEnvelope> = [];
    final contacts:Array<PressFingerDatum> = [];
    for (id in datums.fingers) {
      fingers.push(envelope(assembly, state, id));
      final point = state.worldConnector(id, "contact");
      contacts.push(PressFingerDatum(id, point.x, point.y, point.z));
    }
    // One FK snapshot owns every moving member, including coupled rods, nuts and screws.
    var last:Array<Float> = [];
    final locations:Map<String, {frame:AssemblyFrame, location:Location}> = [];
    function memberPose(id:String, ram:Float, x:Float, r:Float, depth:Float):Location {
      if (last.length == 0 || last[0] != ram || last[1] != x || last[2] != r || last[3] != depth) {
        state.setJoint(datums.ramJoint, ram);
        state.setJoint(datums.gaugeXJoint, x);
        if (datums.gaugeRJoint != null) state.setJoint(datums.gaugeRJoint, r);
        state.setJoint(datums.depthJoint, depth);
        state.forwardKinematics();
        last = [ram, x, r, depth];
      }
      final frame = state.worldPose(id);
      final cached = locations.get(id);
      if (cached != null) {
        final before = cached.frame;
        if (frame.x == before.x && frame.y == before.y && frame.z == before.z && frame.qx == before.qx
          && frame.qy == before.qy && frame.qz == before.qz && frame.qw == before.qw) {
          return cached.location;
        }
      }
      final result = location(frame);
      locations.set(id, {frame: frame, location: result});
      return result;
    }
    final toolMembers:Map<String, Bool> = [];
    for (tool in datums.tools) {
      final matches = [for (item in source.pressToolLayout().stations()) if (item.id == tool.station) item];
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
    final members:Array<PressMachineMember> = [];
    for (entry in assembly.components()) {
      // ToolSegment's complete rows are checked analytically, with their grooves and horns.
      if (toolMembers.exists(entry.id)) continue;
      if (!entry.component.hasGeometry()) continue;
      final id = entry.id;
      final pieces = memberPieces(id, entry.component);
      members.push(PressMachineMember(id, pieces, (ram, x, r, depth) -> memberPose(id, ram, x, r, depth)));
    }
    return PressGeometry({
      bedLength: Math.abs(right.x - left.x),
      bedTopHeight: left.z,
      openHeight: ramMount.z - left.z,
      throatY: throat.y,
      capacityN: source.pressCapacityN()
    }, source.pressProfile(), source.pressToolLayout(), {
      ram: travel(state, datums.ramJoint),
      depth: travel(state, datums.depthJoint),
      backgaugeX: travel(state, datums.gaugeXJoint),
      backgaugeR: datums.gaugeRJoint == null ? PressTravel(0, 0) : travel(state, datums.gaugeRJoint)
    }, {
      ramEnvelope: envelope(assembly, state, datums.ram),
      stations: stations,
      fingers: fingers,
      contacts: contacts,
      members: members
    });
  }

  static function point(pose:AssemblyFrame, x:Float, y:Float, z:Float):Vector {
    final value = AssemblyFrames.transformPoint(pose, x, y, z);
    return Vector(value.x, value.y, value.z);
  }

  static function location(pose:AssemblyFrame):Location {
    return Location(Plane(Vector(pose.x, pose.y, pose.z),
      point(pose, 1, 0, 0).subtract(point(pose, 0, 0, 0)),
      point(pose, 0, 0, 1).subtract(point(pose, 0, 0, 0))));
  }

  static function memberPieces(id:String, component:MachineComponent):ReadonlyArray<ConvexPrism> {
    final authored = CollisionHullFacet.of(component);
    var pieces:Array<ConvexPrism> = [];
    if (authored != null) {
      for (hull in authored.hulls) {
        final piece = boxHull(id + ":" + pieces.length, hull, AssemblyFrames.identity());
        if (piece == null) {
          pieces = [];
          break;
        }
        pieces.push(piece);
      }
    }
    if (pieces.length > 0) return pieces;
    final part = component.geometry();
    defer part.close();
    final bounds = PressEnvelope.of(part, AssemblyFrames.identity());
    return PressCollisionGeometry.box(MachineMember(id), id, bounds, Vector()).pieces();
  }

  /** Preserve authored box pieces without filling the clear space between a carriage's uprights. */
  static function boxHull(id:String, hull:Array<Float>, pose:AssemblyFrame):Null<ConvexPrism> {
    if (hull.length != 24) return null;
    final low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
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
        final value = hull[i * 3 + axis];
        if (value == high[axis]) corner |= 1 << axis;
        else if (value != low[axis]) return null;
      }
      corners |= 1 << corner;
    }
    if (corners != 255) return null;
    final along = AssemblyFrames.transformVector(pose, 0, 0, high[2] - low[2]);
    return ConvexPrism(id, [
      point(pose, low[0], low[1], low[2]),
      point(pose, high[0], low[1], low[2]),
      point(pose, high[0], high[1], low[2]),
      point(pose, low[0], high[1], low[2])
    ], Vector(along.x, along.y, along.z));
  }

  static function travel(state:AssemblyState, id:String):PressTravel {
    for (joint in state.definition.joints) {
      if (joint.id == id) {
        if (joint.type != AssemblyJointType.Prismatic || joint.limits.lower == null
          || joint.limits.upper == null) {
          throw 'Press joint "$id" needs finite prismatic travel limits';
        }
        return PressTravel(joint.limits.lower, joint.limits.upper);
      }
    }
    throw 'Press geometry has no joint "$id"';
  }

  static function envelope(assembly:MachineAssembly, state:AssemblyState, id:String):PressEnvelope {
    for (entry in assembly.components()) {
      if (entry.id == id) {
        final part = entry.component.geometry();
        defer part.close();
        final result = PressEnvelope.of(part, state.worldPose(id));
        return result;
      }
    }
    throw 'Press geometry has no member "$id"';
  }
}
