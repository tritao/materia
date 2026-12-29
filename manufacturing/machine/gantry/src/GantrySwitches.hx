package materia.machine.gantry;

import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.AxisBuilder;
import materia.machine.assembly.AxisBuilder.AxisSpec;
import materia.machine.component.MachineComponent;
import materia.machine.gantry.GantryParts.GantryBoredBracket;
import materia.machine.gantry.GantryParts.GantryPlate;
import materia.machine.gantry.GantryParts.GantrySwitchTrigger;
import materia.machine.gantry.GantrySupports.GantryBox;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** Fixed/moving members, outboard side and travel axis for an axis's home and limit switches. */
typedef GantrySwitchPlacement = {
  suffix:String,
  fixed:String,
  moving:String,
  outboardAxis:Int,
  sign:Int,
  direction:Array<Float>
}

private typedef SwitchAxisContext = {
  final fixed:String;
  final moving:String;
  final trigger:String;
  final suffix:String;
}

private typedef SwitchSensorPlacement = {
  final origin:Array<Float>;
  final pose:AssemblyFrame;
  final diameter:Float;
}

/** Home/limit switch triggers, bored switch brackets, and carried envelope bounds for `Gantry`. */
class GantrySwitches {
  public static function buildSwitches(gantry:Gantry,
      axis:AxisSpec,
      placement:GantrySwitchPlacement):Void {
    final suffix = placement.suffix;
    final fixed = placement.fixed;
    final moving = placement.moving;
    final outboardAxis = placement.outboardAxis;
    final sign = placement.sign;
    final direction = placement.direction;
    final spec = gantry.spec;
    final drive = if (suffix == "X") spec.driveX else if (suffix == "Z") spec.driveZ else spec.driveY;
    final driveJoint = switch drive {
      case Screw(_):
        "screw" + suffix + "-turn";
      case Belt(_, _, _):
        "pulley" + suffix + "-turn";
      case Rack(_, _, _) | HelicalRack(_, _, _, _):
        "pinion" + suffix + "-turn";
    };
    final bounds = GantrySupports.mountBounds(gantry.component(moving), gantry.zeroPose(moving));
    final point = [for (i in 0...3)(bounds.min[i] + bounds.max[i]) / 2];
    point[outboardAxis] = (sign < 0 ? bounds.min[outboardAxis] : bounds.max[outboardAxis]) + sign * 18;
    final dimensions = [10.0, 10.0, 6.0];
    var customTrigger:Null<MachineComponent> = null;
    dimensions[outboardAxis] = 40;
    for (i in 0...3) {
      if (Math.abs(direction[i]) > 0.5) dimensions[i] = bounds.max[i] - bounds.min[i] + 6;
    }
    if (suffix == "X" && spec.frontGuides == null && switch spec.motorZ {
      case Stepper(_):
        false;
      case _:
        true;
    }) {
      // Keep the sensor's descending leg ahead of a wide Z motor.
      final motor = GantrySupports.mountBounds(gantry.component("motorZ"), gantry.zeroPose("motorZ"));
      if (motor.min[1] < bounds.min[1]) {
        point[1] = Math.min(point[1], motor.min[1] - 18);
        dimensions[1] = 2 * (bounds.min[1] - point[1] + 3);
      }
    }
    if (spec.frontGuides != null && suffix == "X") {
      point[1] = bounds.max[1] + 10;
      dimensions[1] = 26;
      point[2] = bounds.max[2] - 3;
      dimensions[2] = 6;
    }
    if (spec.frontGuides != null && suffix == "Z") {
      // Keep the positive-limit bracket above neighbouring tool forks.
      point[2] = bounds.min[2] + 66;
      dimensions[2] = 6;
    }
    if (suffix.startsWith("Y")) {
      point[outboardAxis] = (sign < 0 ? bounds.min[outboardAxis] : bounds.max[outboardAxis]) + sign * 7;
      dimensions[outboardAxis] = 20;
      point[2] = bounds.min[2] + 2;
      if (bounds.max[0] - bounds.min[0]
        > 70) {
        point[outboardAxis] = (sign < 0 ? bounds.max[outboardAxis] : bounds.min[outboardAxis]) - sign * 7;
      }
      if (spec.catalogueRackMount || gantry.rackMounts.exists(fixed)) {
        // Rack supports stay outboard; the sensor and offset flag use
        // the opposite face, with a short integral attachment tab.
        point[outboardAxis] = (sign < 0 ? bounds.max[outboardAxis] : bounds.min[outboardAxis]) - sign * 27;
        customTrigger = GantrySwitchTrigger(gantry.drawing("switchTrigger" + suffix),
          {width: dimensions[0], depth: dimensions[1], height: dimensions[2]},
          {width: 20, depth: 6, x: sign * 17, y: 0});
      }
    }
    // Z workpieces rise in front of the column. Keep the fixed switches
    // alongside it; the outboard trigger stays clear of the rear beam.
    if (suffix == "Z" && spec.frontGuides == null) {
      // A 26 mm tab carries the sideways sensor field and overlaps the carriage
      // by 3 mm without reaching the Y rails or frame at the X travel corners.
      point[outboardAxis] = (sign < 0 ? bounds.min[outboardAxis] : bounds.max[outboardAxis]) + sign * 10;
      dimensions[outboardAxis] = 26;
      final column = GantrySupports.mountBounds(gantry.component(fixed), gantry.zeroPose(fixed));
      final rearBeam = GantrySupports.mountBounds(gantry.component("beam"), gantry.zeroPose("beam"));
      final rearFoot = GantrySupports.mountBounds(gantry.component("beamFootLeft"), gantry.zeroPose("beamFootLeft"));
      final rearLimit = Math.min(rearBeam.min[1], rearFoot.min[1]);
      // End the tab below the foot and its Y sensor mounts at the zero corner.
      point[2] = bounds.min[2] + 6;
      dimensions[2] = 6;
      // The trigger touches the carriage's rear by 3 mm and stops
      // 3 mm short of the beam and its feet, throughout the Z stroke.
      point[1] = Math.min(column.max[1] - 10, (rearLimit + bounds.max[1] - 6) / 2);
      dimensions[1] = 2 * (point[1] - bounds.max[1] + 3);
      if (column.min[0] < bounds.min[0] - 3) {
        point[0] = column.min[0] - 13;
        dimensions[0] = 20;
        final bridgeWidth = bounds.min[0] + 3 - (point[0] - dimensions[0] / 2);
        final bridgeDepth = column.min[1] - bounds.max[1];
        customTrigger = GantrySwitchTrigger(gantry.drawing("switchTrigger" + suffix),
          {width: dimensions[0], depth: dimensions[1], height: dimensions[2]},
          {
            width: bridgeWidth,
            depth: bridgeDepth,
            x: (bridgeWidth - dimensions[0]) / 2,
            y: (bounds.max[1] - 3 + column.min[1] - 3) / 2 - point[1]
          });
      }
    }

    final target:MachineComponent = customTrigger ?? GantryPlate(gantry.drawing("switchTrigger" + suffix),
      "switch trigger",
      dimensions[0],
      dimensions[1],
      dimensions[2]);
    target.setMaterial("steel");
    final trigger = "switchTrigger" + suffix;
    gantry.attach(trigger, target, AssemblyFrames.translation(point[0], point[1], point[2] - dimensions[2] / 2),
      moving);
    var half = 0.0;
    for (i in 0...3) half += Math.abs(direction[i]) * dimensions[i] / 2;
    final room = gantry.axisOvertravel(axis.id);
    if (room <= 1) throw "Gantry switches need more than 1 mm of guide overtravel";
    for (kind in ["home", "negativeLimit", "positiveLimit"]) {
      final side = kind == "positiveLimit" ? 1 : -1;
      final travel = (side < 0 ? axis.lower : axis.upper) + side * room * (kind == "home" ? 0.25 : 0.75);
      final id = "switch" + suffix + kind;
      final sensor = materia.machine.motion.ProximitySwitch();
      // Sense perpendicular to travel so the trigger can pass the tube safely.
      var normal = suffix == "X" || suffix == "Z" ? [0.0, 1, 0] : [0.0, 0, 1];
      // Give home its own side-facing approach. The two independent
      // sensors remain at their specified Y trip positions; their bored
      // holders no longer occupy the same 10 mm interval.
      if ((spec.catalogueRackMount || gantry.rackMounts.exists(fixed)) && suffix.startsWith("Y")
        && (kind == "home" || !spec.catalogueRackMount)) {
        normal = [
          suffix == "YLeft" ? -1.0 : 1.0,
          0,
          0
        ];
      }
      final face = [for (i in 0...3) point[i] + direction[i] * (travel + side * half) - normal[i] * dimensions[i] / 2];
      final contact = [for (i in 0...3) face[i] - direction[i] * travel];
      gantry.addMemberConnector(trigger,
        kind + suffix,
        AssemblyFrames.translation(contact[0] - point[0],
        contact[1] - point[1],
        contact[2] - point[2] + dimensions[2] / 2));
      final origin = [for (i in 0...3) face[i] - normal[i] * (sensor.spec.length + sensor.spec.sensingDistance)];
      final pose = AxisBuilder.orient(origin[0], origin[1], origin[2], direction, normal);
      final mount = id + "Mount";
      mountSwitch(gantry, mount, {fixed: fixed, moving: moving, trigger: trigger, suffix: suffix},
        {origin: origin, pose: pose, diameter: sensor.spec.diameter});
      gantry.attach(id, sensor, pose, mount);
      gantry.addTripSwitch(id,
        axis.id,
        id,
        {instanceId: trigger, connectorName: kind + suffix},
        side,
        {
          role: kind == "home" ? "home" : "limit",
          seed: suffix == "YRight" ? 2 : 1,
          driveJoint: driveJoint
        });
    }
  }

  static function mountSwitch(gantry:Gantry,
      id:String,
      axis:SwitchAxisContext,
      sensor:SwitchSensorPlacement):Void {
    final fixed = axis.fixed;
    final moving = axis.moving;
    final trigger = axis.trigger;
    final suffix = axis.suffix;
    final origin = sensor.origin;
    final sensorPose = sensor.pose;
    final diameter = sensor.diameter;
    final spec = gantry.spec;
    final host = GantrySupports.mountBounds(gantry.component(fixed), gantry.zeroPose(fixed));
    final target = GantrySupports.mountBounds(gantry.component(trigger), gantry.zeroPose(trigger));
    final half = 6.0;
    final clearance = 3.0;
    var path:Array<Array<Float>>;
    if (suffix == "X") {
      final carried = movingBounds(gantry, moving);
      var rear = carried.max[1];
      var top = carried.max[2];
      // Also clear the fixed X drive where a field bracket passes its motor.
      for (member in ["motorX", spec.catalogueRackMount ? "pinionXPreload" : "motorXPlate"]) {
        final envelope = GantrySupports.mountBounds(gantry.component(member), gantry.zeroPose(member));
        rear = Math.max(rear, envelope.max[1]);
        top = Math.max(top, envelope.max[2]);
      }
      final rearPost = rear + half + clearance;
      final overhead = top + half + clearance;
      final baseZ = host.min[2] + half;
      path = [
        [origin[0], host.max[1] - half, baseZ],
        [origin[0], rearPost, baseZ],
        [origin[0], rearPost, overhead],
        [origin[0], origin[1], overhead],
        origin
      ];
    } else if (suffix == "Z") {
      final overhead = target.max[2] + gantry.axisOvertravel("z") + half + clearance;
      final anchorZ = Math.max(host.min[2] + half, Math.min(host.max[2] - half, overhead));
      path = [
        [host.min[0] + half, host.min[1] + half, anchorZ],
        [host.min[0] + half, host.min[1] + half, overhead],
        [origin[0], host.min[1] + half, overhead],
        [origin[0], origin[1], overhead],
        origin
      ];
    } else if ((spec.catalogueRackMount || gantry.rackMounts.exists(fixed)) && suffix.startsWith("Y")) {
      final inboard = suffix == "YLeft" ? 1.0 : -1.0;
      final anchorX = (inboard > 0 ? host.max[0] : host.min[0]) + inboard * half;
      final baseZ = host.max[2] - 2 * half;
      if (id.endsWith("homeMount")) {
        // Move inboard before returning along Y, away from the
        // neighbouring negative-limit holder and its root.
        // Short example axes have about 30 mm between home and the negative
        // limit; return towards positive Y so their holders cannot coincide.
        // Retain the approved catalogue router's separate return station.
        final anchorY = origin[1] + (spec.catalogueRackMount ? -30 : 30);
        path = [[anchorX, anchorY, baseZ], [origin[0], anchorY, baseZ], [origin[0], anchorY, origin[2]], origin];
      } else if (id.endsWith("positiveLimitMount")) {
        // Rise clear of the rear cross-member at a separate anchor
        // station, then cross above it. No low arm through frameBack.
        final anchorY = spec.catalogueRackMount
          ? origin[1] - 140 : GantrySupports.mountBounds(gantry.component("frameBack"),
          gantry.zeroPose("frameBack")).min[1] - half - clearance;
        final postX = anchorX + inboard * clearance;
        final overhead = host.max[2] + spec.railPadHeight + 2 * half + clearance;
        // Leave the frame face below its pad, then rise 3 mm clear of
        // the pad edge. A tangent post is not a tolerance clearance.
        path = !spec.catalogueRackMount ? [
          // A horizontal sensor sits above the frame. Cross below the moving
          // foot/flag, then rise at the sensor's far inboard end; an overhead
          // cross-arm at flag height would obstruct the passing flag.
          [anchorX, anchorY, baseZ], [origin[0], anchorY, baseZ], [origin[0], anchorY, origin[2]], origin
        ] : [
          [anchorX, anchorY, baseZ],
          [postX, anchorY, baseZ],
          [postX, anchorY, overhead],
          [origin[0], anchorY, overhead],
          [origin[0], origin[1], overhead],
          origin
        ];
      } else {
        final anchor = [anchorX, origin[1], baseZ];
        path = [anchor, [origin[0], origin[1], anchor[2]], origin];
      }
    } else {
      final anchor = [for (i in 0...3) Math.max(host.min[i], Math.min(host.max[i], origin[i]))];
      path = [anchor, origin];
    }
    final lo = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final hi = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    final sections:Array<Array<Float>> = [];
    for (index in 1...path.length) {
      final a = path[index - 1];
      final b = path[index];
      final lower = [for (i in 0...3) Math.min(a[i], b[i]) - half];
      final upper = [for (i in 0...3) Math.max(a[i], b[i]) + half];
      for (i in 0...3) {
        lo[i] = Math.min(lo[i], lower[i]);
        hi[i] = Math.max(hi[i], upper[i]);
      }
      sections.push(lower.concat(upper));
    }
    final pose = AssemblyFrames.translation((lo[0] + hi[0]) / 2, (lo[1] + hi[1]) / 2, lo[2]);
    for (section in sections) {
      for (i in 0...3) {
        final offset = i == 2 ? lo[2] : (lo[i] + hi[i]) / 2;
        section[i] -= offset;
        section[i + 3] -= offset;
      }
    }
    gantry.attach(id,
      GantryBoredBracket(gantry.drawing(id),
      id,
      {width: hi[0] - lo[0], depth: hi[1] - lo[1], height: hi[2] - lo[2]},
      {face: AssemblyFrames.compose(AssemblyFrames.inverse(pose), sensorPose), clearanceDiameter: diameter + 0.5},
      sections),
      pose,
      fixed);
  }

  static function movingBounds(gantry:Gantry, moving:String):GantryBox {
    final definition = gantry.definition();
    final state = AssemblyState(definition);
    final lo = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final hi = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    final head = gantry.head;
    for (member in gantry.components()) {
      var cursor = member.id;
      var carried = false;
      var movesZ = false;
      for (_ in 0...definition.joints.length + 1) {
        if (cursor == moving) {
          carried = true;
          break;
        }
        var parent:Null<String> = null;
        for (joint in definition.joints) {
          if (joint.child == cursor
            && joint.role == materia.assembly.AssemblyDefinition.AssemblyJointRole.Tree) {
            parent = joint.parent;
            if (joint.id == "z") movesZ = true;
          }
        }
        if (parent == null) break;
        cursor = parent;
      }
      if (!carried || !member.component.hasGeometry()) continue;
      var box:GantryBox;
      if (head != null && member.id.startsWith("head/")) {
        final origin = gantry.headMountZero ?? throw "The gantry head has no mount pose";
        box = {
          min: [origin.x - head.radialEnvelopeMm, origin.y - head.radialEnvelopeMm, origin.z - head.axialEnvelopeMm],
          max: [origin.x + head.radialEnvelopeMm, origin.y + head.radialEnvelopeMm, origin.z]
        };
      } else {
        box = GantrySupports.mountBounds(member.component, state.worldPose(member.id));
      }
      if (movesZ) {
        box.max[2] += gantry.axisOvertravel("z");
        box.min[2] -= gantry.spec.travelZ + gantry.axisOvertravel("z");
      }
      for (i in 0...3) {
        lo[i] = Math.min(lo[i], box.min[i]);
        hi[i] = Math.max(hi[i], box.max[i]);
      }
    }
    return {min: lo, max: hi};
  }
}
