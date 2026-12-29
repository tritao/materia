package materia.machine.gantry;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.component.MachineComponent;
import materia.machine.gantry.GantryParts.GantryExtrusion;
import materia.machine.gantry.GantryParts.GantryMotorSupport;
import materia.machine.gantry.GantryParts.GantryPlate;
import materia.machine.motion.AxisMotor;
import materia.machine.motion.NemaStepper;

typedef GantryBox = {min:Array<Float>, max:Array<Float>};

/** Belt clamp point, local frame axes and belt width (mm) for clamp support brackets. */
typedef GantryClampTarget = {
  point:Array<Float>,
  direction:Array<Float>,
  transverse:Array<Float>,
  normal:Array<Float>,
  beltWidth:Float
}

/** Target point, footprint radii, height and base Z (mm) for a drive support bracket. */
typedef GantrySupportTarget = {
  point:Array<Float>,
  radiusX:Float,
  radiusY:Float,
  height:Float,
  z:Float
}

private typedef CornerContact = {
  final host:GantryBox;
  final target:GantryBox;
  final gaps:Array<Int>;
}

private typedef MotorMountTarget = {
  final face:AssemblyFrame;
  final motor:MachineComponent;
  final clearanceDiameter:Null<Float>;
}

/** Component envelope bounds and motor/clamp support bracket builders for `Gantry`. */
class GantrySupports {
  public static function mountMotor(gantry:Gantry,
      id:String,
      parent:String,
      face:AssemblyFrame,
      ?clearanceDiameter:Float):MachineComponent {
    final motor = gantry.spec.motorPart(if (id.endsWith("Z")) "z" else if (id.startsWith("motorY")) "y" else "x");
    final mount = AxisMotor.of(motor);
    final plateSize = Math.max(mount.face + 12, clearanceDiameter == null ? 0 : clearanceDiameter + 10);
    final plate = GantryPlate(gantry.drawing(id + "Plate"),
      "motor mount",
      plateSize,
      plateSize,
      Gantry.MOTOR_PLATE_THICKNESS,
      motor,
      AssemblyFrames.identity());
    final support = supportMotor(gantry, id + "Support", parent, plate, face, motor, clearanceDiameter);
    gantry.attach(id + "Plate", plate, face, support);
    gantry.attach(id, motor, face, id + "Plate");
    return motor;
  }

  public static function mountBounds(member:MachineComponent, pose:AssemblyFrame):GantryBox {
    var min:Array<Float>;
    var max:Array<Float>;
    switch member {
      case extrusion is GantryExtrusion:
        min = [-extrusion.profile.size / 2, -extrusion.profile.height / 2, 0.0];
        max = [extrusion.profile.size / 2, extrusion.profile.height / 2, extrusion.length];
      case plate is GantryPlate:
        min = [-plate.width / 2, -plate.depth / 2, 0.0];
        max = [plate.width / 2, plate.depth / 2, plate.height];
      case motor is NemaStepper:
        min = [-motor.variant.bodyFace / 2, -motor.variant.bodyFace / 2, -motor.bodyLength];
        max = [motor.variant.bodyFace / 2, motor.variant.bodyFace / 2, motor.variant.shaftLength];
      case _:
        final part = member.geometry(materia.machine.component.ComponentDetail.Envelope);
        defer part.close();
        final box = part.shape.bounds();
        final lower = box.get_min();
        final upper = box.get_max();
        min = [lower.get_x(), lower.get_y(), lower.get_z()];
        max = [upper.get_x(), upper.get_y(), upper.get_z()];
    }
    final lo = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final hi = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    for (x in [min[0], max[0]]) {
      for (y in [min[1], max[1]]) {
        for (z in [min[2], max[2]]) {
          final point = AssemblyFrames.transformPoint(pose, x, y, z);
          final coordinates = [point.x, point.y, point.z];
          for (axis in 0...3) {
            lo[axis] = Math.min(lo[axis], coordinates[axis]);
            hi[axis] = Math.max(hi[axis], coordinates[axis]);
          }
        }
      }
    }
    return {min: lo, max: hi};
  }

  public static function supportMotor(gantry:Gantry,
      id:String,
      parent:String,
      plate:GantryPlate,
      face:AssemblyFrame,
      motor:MachineComponent,
      ?clearanceDiameter:Float):String {
    final spec = gantry.spec;
    final host = mountBounds(gantry.component(parent), gantry.zeroPose(parent));
    final target = mountBounds(plate, face);
    if (id == "motorZSupport" && spec.frontGuides == null && !spec.catalogueRackMount && (switch spec.driveZ {
      case Rack(_, _, _) | HelicalRack(_, _, _, _):
        true;
      case _:
        false;
    })) {
      // The fixed Z-rack back bracket occupies the rear corner between the
      // column and this plate. Carry the motor from the carriage's front edge
      // instead, then return to the plate's near face. Both arms stay ahead of
      // the motor body and below the rack's backing bar throughout Z travel.
      final stripe = Math.min(12, host.max[1] - host.min[1]);
      final toe = Math.min(12, target.max[0] - target.min[0]);
      final lo = Math.max(host.min[2], target.min[2]);
      final hi = Math.min(host.max[2], target.max[2]);
      if (target.min[0] <= host.max[0] || target.min[1] <= host.min[1] + stripe
        || hi <= lo) {
        throw "Z rack motor bracket needs its declared front-corner contact planes";
      }
      final min = [host.max[0], host.min[1], lo];
      final max = [target.max[0], target.min[1], hi];
      final pose = AssemblyFrames.translation((min[0] + max[0]) / 2, (min[1] + max[1]) / 2, lo);
      final sections = [
        [
          host.max[0] - pose.x,
          host.min[1] - pose.y,
          0.0,
          target.max[0] - pose.x,
          host.min[1] + stripe - pose.y,
          hi - lo
        ],
        [
          target.max[0] - toe - pose.x,
          host.min[1] - pose.y,
          0.0,
          target.max[0] - pose.x,
          target.min[1] - pose.y,
          hi - lo
        ]
      ];
      gantry.attach(id,
        GantryMotorSupport(gantry.drawing(id),
        id,
        {width: max[0] - min[0], depth: max[1] - min[1], height: hi - lo},
        motor,
        AssemblyFrames.compose(AssemblyFrames.inverse(pose), face),
        {sections: sections, clearanceDiameter: clearanceDiameter}),
        pose,
        parent);
      return id;
    }
    if (spec.frontGuides != null && id == "motorXSupport") {
      // Route the carrier over the fixed rack rather than filling its swept volume.
      final top = target.max[2] + 20;
      final loY = host.max[1];
      final hiY = target.min[1];
      final pose = AssemblyFrames.translation((target.min[0] + target.max[0]) / 2, (loY + hiY) / 2, target.min[2]);
      final width = target.max[0] - target.min[0];
      final depth = hiY - loY;
      final height = top - target.min[2];
      final sections = [
        [-width / 2, -depth / 2, height - 12, width / 2, depth / 2, height],
        [-width / 2, depth / 2 - 12, 0.0, width / 2, depth / 2, height]
      ];
      gantry.attach(id,
        GantryMotorSupport(gantry.drawing(id),
        id,
        {width: width, depth: depth, height: height},
        motor,
        AssemblyFrames.compose(AssemblyFrames.inverse(pose), face),
        {sections: sections, clearanceDiameter: clearanceDiameter}),
        pose,
        parent);
      return id;
    }
    final gaps:Array<Int> = [];
    for (axis in 0...3) {
      if (target.min[axis] > host.max[axis] + 1e-7
        || host.min[axis] > target.max[axis] + 1e-7) {
        gaps.push(axis);
      }
    }
    if (gaps.length == 0) return parent;
    if (gaps.length == 2) {
      return supportMotorCorner(gantry, id, parent, {host: host, target: target, gaps: gaps},
        {face: face, motor: motor, clearanceDiameter: clearanceDiameter});
    }
    if (gaps.length > 2) throw "A gantry motor bracket needs a common supporting plane";
    final gapAxis = gaps[0];
    final min:Array<Float> = [];
    final max:Array<Float> = [];
    for (axis in 0...3) {
      if (axis == gapAxis) {
        min.push(Math.min(host.max[axis], target.max[axis]));
        max.push(Math.max(host.min[axis], target.min[axis]));
      } else {
        min.push(Math.max(host.min[axis], target.min[axis]));
        max.push(Math.min(host.max[axis], target.max[axis]));
      }
      if (max[axis] - min[axis] <= 1e-7) throw "Gantry motor bracket has no supporting contact area";
    }
    // A thicker beam foot must not lift the bridge into the fixed Y rack.
    if (spec.frontGuides != null && id == "motorYRightSupport") max[2] = Math.min(max[2], host.min[2] + 16);
    final pose = AssemblyFrames.translation((min[0] + max[0]) / 2, (min[1] + max[1]) / 2, min[2]);
    gantry.attach(id,
      GantryMotorSupport(gantry.drawing(id),
      id,
      {width: max[0] - min[0], depth: max[1] - min[1], height: max[2] - min[2]},
      motor,
      AssemblyFrames.compose(AssemblyFrames.inverse(pose), face),
      {clearanceDiameter: clearanceDiameter}),
      pose,
      parent);
    return id;
  }

  static function supportMotorCorner(gantry:Gantry,
      id:String,
      parent:String,
      contact:CornerContact,
      mount:MotorMountTarget):String {
    final host = contact.host;
    final target = contact.target;
    final gaps = contact.gaps;
    final a = gaps[0];
    final b = gaps[1];
    final c = 3 - a - b;
    final signA = target.min[a] > host.max[a] ? 1.0 : -1.0;
    final signB = target.min[b] > host.max[b] ? 1.0 : -1.0;
    final hostA = signA > 0 ? host.max[a] : host.min[a];
    final targetA = signA > 0 ? target.min[a] : target.max[a];
    final hostB = signB > 0 ? host.max[b] : host.min[b];
    final stripeA = Math.min(12, Math.abs(targetA - hostA));
    final stripeB = Math.min(12, host.max[b] - host.min[b]);
    final loC = Math.max(host.min[c], target.min[c]);
    final hiC = Math.min(host.max[c], target.max[c]);
    if (hiC - loC <= 1e-7) throw "Corner motor bracket has no common contact area";
    final firstMin = [0.0, 0, 0];
    final firstMax = [0.0, 0, 0];
    firstMin[a] = Math.min(hostA, targetA);
    firstMax[a] = Math.max(hostA, targetA);
    firstMin[b] = Math.min(hostB, hostB - signB * stripeB);
    firstMax[b] = Math.max(hostB, hostB - signB * stripeB);
    firstMin[c] = loC;
    firstMax[c] = hiC;
    final secondMin = firstMin.copy();
    final secondMax = firstMax.copy();
    secondMin[a] = Math.min(targetA, targetA - signA * stripeA);
    secondMax[a] = Math.max(targetA, targetA - signA * stripeA);
    secondMin[b] = Math.min(target.min[b], firstMin[b]);
    secondMax[b] = Math.max(target.max[b], firstMax[b]);
    final min = [for (axis in 0...3) Math.min(firstMin[axis], secondMin[axis])];
    final max = [for (axis in 0...3) Math.max(firstMax[axis], secondMax[axis])];
    final pose = AssemblyFrames.translation((min[0] + max[0]) / 2, (min[1] + max[1]) / 2, min[2]);
    final sections:Array<Array<Float>> = [];
    for (pair in [{lo: firstMin, hi: firstMax}, {lo: secondMin, hi: secondMax}]) {
      sections.push([
        pair.lo[0] - pose.x,
        pair.lo[1] - pose.y,
        pair.lo[2] - pose.z,
        pair.hi[0] - pose.x,
        pair.hi[1] - pose.y,
        pair.hi[2] - pose.z
      ]);
    }
    gantry.attach(id,
      GantryMotorSupport(gantry.drawing(id),
      id,
      {width: max[0] - min[0], depth: max[1] - min[1], height: max[2] - min[2]},
      mount.motor,
      AssemblyFrames.compose(AssemblyFrames.inverse(pose), mount.face),
      {sections: sections, clearanceDiameter: mount.clearanceDiameter}),
      pose,
      parent);
    return id;
  }

  public static function supportClamp(gantry:Gantry,
      id:String,
      parent:String,
      clamp:GantryClampTarget):String {
    final point = clamp.point;
    final direction = clamp.direction;
    final transverse = clamp.transverse;
    final normal = clamp.normal;
    final halfNormal = (clamp.beltWidth + 4) / 2;
    final radiusX = Math.abs(direction[0]) * 10 + Math.abs(transverse[0]) * 6 + Math.abs(normal[0]) * halfNormal;
    final radiusY = Math.abs(direction[1]) * 10 + Math.abs(transverse[1]) * 6 + Math.abs(normal[1]) * halfNormal;
    final pose = gantry.zeroPose(parent);
    final height = direction[2] == 0 ? 4.0 : 20.0;
    final z = direction[2] == 0 ? pose.z : point[2] - height / 2;
    return supportBox(gantry, id, parent, {
      point: point,
      radiusX: radiusX,
      radiusY: radiusY,
      height: height,
      z: z
    });
  }

  public static function supportBox(gantry:Gantry,
      id:String,
      parent:String,
      target:GantrySupportTarget):String {
    final point = target.point;
    final radiusX = target.radiusX;
    final radiusY = target.radiusY;
    final height = target.height;
    final z = target.z;
    final carrier = gantry.component(parent) as? GantryPlate
      ?? throw Exception('Expected GantryPlate for "$parent"');
    final pose = gantry.zeroPose(parent);
    final dx = point[0] - pose.x;
    final dy = point[1] - pose.y;
    final gapX = Math.abs(dx) - carrier.width / 2 - radiusX;
    final gapY = Math.abs(dy) - carrier.depth / 2 - radiusY;
    if (gapX <= 0 && gapY <= 0) return parent;
    var width:Float;
    var depth:Float;
    var x:Float;
    var y:Float;
    if (gapX > gapY) {
      final sign = dx < 0 ? -1.0 : 1.0;
      final host = pose.x + sign * carrier.width / 2;
      final jaw = point[0] - sign * radiusX;
      width = Math.abs(jaw - host);
      depth = Math.max(12, Math.abs(dy) + 8);
      x = (host + jaw) / 2;
      y = (point[1] + pose.y) / 2;
    } else {
      final sign = dy < 0 ? -1.0 : 1.0;
      final host = pose.y + sign * carrier.depth / 2;
      final jaw = point[1] - sign * radiusY;
      width = 20;
      depth = Math.abs(jaw - host);
      x = point[0];
      y = (host + jaw) / 2;
    }
    gantry.attach(id,
      GantryPlate(gantry.drawing(id), "drive support bracket", width, depth, height),
      AssemblyFrames.translation(x, y, z),
      parent);
    return id;
  }
}
