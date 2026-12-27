package machinekit.gantry;

import machinekit.component.MachineComponent;
import machinekit.gantry.GantryParts.GantryExtrusion;
import machinekit.gantry.GantryParts.GantryMotorSupport;
import machinekit.gantry.GantryParts.GantryPlate;
import machinekit.motion.AxisMotor;
import machinekit.motion.NemaStepper;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

typedef GantryBox = {min:Array<Float>, max:Array<Float>};

/** Component envelope bounds and motor/clamp support bracket builders for `Gantry`. */
class GantrySupports {
  public static function mountMotor(gantry:Gantry,
      id:String,
      parent:String,
      face:AssemblyFrame,
      ?clearanceDiameter:Float):MachineComponent {
    var motor = gantry.spec.motorPart(id.endsWith("Z") ? "z" : id.startsWith("motorY") ? "y" : "x"),
      mount = AxisMotor.of(motor);
    var plateSize = Math.max(mount.face + 12, clearanceDiameter == null ? 0 : clearanceDiameter + 10);
    var plate = new GantryPlate(gantry.drawing(id + "Plate"),
      "motor mount",
      plateSize,
      plateSize,
      Gantry.MOTOR_PLATE_THICKNESS,
      motor,
      AssemblyFrames.identity());
    var support = supportMotor(gantry, id + "Support", parent, plate, face, motor, clearanceDiameter);
    gantry.attach(id + "Plate", plate, face, support);
    gantry.attach(id, motor, face, id + "Plate");
    return motor;
  }

  public static function mountBounds(member:MachineComponent, pose:AssemblyFrame):GantryBox {
    var min:Array<Float>, max:Array<Float>;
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
        var part = member.geometry(machinekit.component.ComponentDetail.Envelope);
        defer part.close();
        var box = part.shape.bounds(), lower = box.get_min(), upper = box.get_max();
        min = [lower.get_x(), lower.get_y(), lower.get_z()];
        max = [upper.get_x(), upper.get_y(), upper.get_z()];
    }
    var lo = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    var hi = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    for (x in [min[0], max[0]]) {
      for (y in [min[1], max[1]]) {
        for (z in [min[2], max[2]]) {
          var point = AssemblyFrames.transformPoint(pose, x, y, z), coordinates = [point.x, point.y, point.z];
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
    var spec = gantry.spec;
    var host = mountBounds(gantry.component(parent), gantry.zeroPose(parent)), target = mountBounds(plate, face);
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
      var stripe = Math.min(12, host.max[1] - host.min[1]);
      var toe = Math.min(12, target.max[0] - target.min[0]);
      var lo = Math.max(host.min[2], target.min[2]), hi = Math.min(host.max[2], target.max[2]);
      if (target.min[0] <= host.max[0] || target.min[1] <= host.min[1] + stripe
        || hi <= lo) {
        throw "Z rack motor bracket needs its declared front-corner contact planes";
      }
      var min = [host.max[0], host.min[1], lo], max = [target.max[0], target.min[1], hi];
      var pose = AssemblyFrames.translation((min[0] + max[0]) / 2, (min[1] + max[1]) / 2, lo);
      var sections = [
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
        new GantryMotorSupport(gantry.drawing(id),
        id,
        max[0] - min[0],
        max[1] - min[1],
        hi - lo,
        motor,
        AssemblyFrames.compose(AssemblyFrames.inverse(pose), face),
        sections,
        clearanceDiameter),
        pose,
        parent);
      return id;
    }
    if (spec.frontGuides != null && id == "motorXSupport") {
      // Route the carrier over the fixed rack rather than filling its swept volume.
      var top = target.max[2] + 20, loY = host.max[1], hiY = target.min[1];
      var pose = AssemblyFrames.translation((target.min[0] + target.max[0]) / 2, (loY + hiY) / 2, target.min[2]);
      var width = target.max[0] - target.min[0], depth = hiY - loY, height = top - target.min[2];
      var sections = [
        [-width / 2, -depth / 2, height - 12, width / 2, depth / 2, height],
        [-width / 2, depth / 2 - 12, 0.0, width / 2, depth / 2, height]
      ];
      gantry.attach(id,
        new GantryMotorSupport(gantry.drawing(id),
        id,
        width,
        depth,
        height,
        motor,
        AssemblyFrames.compose(AssemblyFrames.inverse(pose), face),
        sections,
        clearanceDiameter),
        pose,
        parent);
      return id;
    }
    var gaps:Array<Int> = [];
    for (axis in 0...3) {
      if (target.min[axis] > host.max[axis] + 1e-7
        || host.min[axis] > target.max[axis] + 1e-7) {
        gaps.push(axis);
      }
    }
    if (gaps.length == 0) return parent;
    if (gaps.length == 2) {
      return supportMotorCorner(gantry, id, parent, host, target, face, motor, gaps,
        clearanceDiameter);
    }
    if (gaps.length > 2) throw "A gantry motor bracket needs a common supporting plane";
    var gapAxis = gaps[0];
    var min:Array<Float> = [], max:Array<Float> = [];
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
    var pose = AssemblyFrames.translation((min[0] + max[0]) / 2, (min[1] + max[1]) / 2, min[2]);
    gantry.attach(id,
      new GantryMotorSupport(gantry.drawing(id),
      id,
      max[0] - min[0],
      max[1] - min[1],
      max[2] - min[2],
      motor,
      AssemblyFrames.compose(AssemblyFrames.inverse(pose), face),
      null,
      clearanceDiameter),
      pose,
      parent);
    return id;
  }

  static function supportMotorCorner(gantry:Gantry,
      id:String,
      parent:String,
      host:GantryBox,
      target:GantryBox,
      face:AssemblyFrame,
      motor:MachineComponent,
      gaps:Array<Int>,
      ?clearanceDiameter:Float):String {
    var a = gaps[0], b = gaps[1], c = 3 - a - b;
    var signA = target.min[a] > host.max[a] ? 1.0 : -1.0;
    var signB = target.min[b] > host.max[b] ? 1.0 : -1.0;
    var hostA = signA > 0 ? host.max[a] : host.min[a];
    var targetA = signA > 0 ? target.min[a] : target.max[a];
    var hostB = signB > 0 ? host.max[b] : host.min[b];
    var stripeA = Math.min(12, Math.abs(targetA - hostA));
    var stripeB = Math.min(12, host.max[b] - host.min[b]);
    var loC = Math.max(host.min[c], target.min[c]), hiC = Math.min(host.max[c], target.max[c]);
    if (hiC - loC <= 1e-7) throw "Corner motor bracket has no common contact area";
    var firstMin = [0.0, 0, 0], firstMax = [0.0, 0, 0];
    firstMin[a] = Math.min(hostA, targetA);
    firstMax[a] = Math.max(hostA, targetA);
    firstMin[b] = Math.min(hostB, hostB - signB * stripeB);
    firstMax[b] = Math.max(hostB, hostB - signB * stripeB);
    firstMin[c] = loC;
    firstMax[c] = hiC;
    var secondMin = firstMin.copy(), secondMax = firstMax.copy();
    secondMin[a] = Math.min(targetA, targetA - signA * stripeA);
    secondMax[a] = Math.max(targetA, targetA - signA * stripeA);
    secondMin[b] = Math.min(target.min[b], firstMin[b]);
    secondMax[b] = Math.max(target.max[b], firstMax[b]);
    var min = [for (axis in 0...3) Math.min(firstMin[axis], secondMin[axis])];
    var max = [for (axis in 0...3) Math.max(firstMax[axis], secondMax[axis])];
    var pose = AssemblyFrames.translation((min[0] + max[0]) / 2, (min[1] + max[1]) / 2, min[2]);
    var sections:Array<Array<Float>> = [];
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
      new GantryMotorSupport(gantry.drawing(id),
      id,
      max[0] - min[0],
      max[1] - min[1],
      max[2] - min[2],
      motor,
      AssemblyFrames.compose(AssemblyFrames.inverse(pose), face),
      sections,
      clearanceDiameter),
      pose,
      parent);
    return id;
  }

  public static function supportClamp(gantry:Gantry,
      id:String,
      parent:String,
      point:Array<Float>,
      direction:Array<Float>,
      transverse:Array<Float>,
      normal:Array<Float>,
      beltWidth:Float):String {
    var halfNormal = (beltWidth + 4) / 2;
    var radiusX = Math.abs(direction[0]) * 10 + Math.abs(transverse[0]) * 6 + Math.abs(normal[0]) * halfNormal;
    var radiusY = Math.abs(direction[1]) * 10 + Math.abs(transverse[1]) * 6 + Math.abs(normal[1]) * halfNormal;
    var pose = gantry.zeroPose(parent);
    var height = direction[2] == 0 ? 4.0 : 20.0;
    var z = direction[2] == 0 ? pose.z : point[2] - height / 2;
    return supportBox(gantry, id, parent, point, radiusX, radiusY, height, z);
  }

  public static function supportBox(gantry:Gantry,
      id:String,
      parent:String,
      point:Array<Float>,
      radiusX:Float,
      radiusY:Float,
      height:Float,
      z:Float):String {
    var carrier = gantry.component(parent) as? GantryPlate
      ?? throw new Exception('Expected GantryPlate for "$parent"');
    var pose = gantry.zeroPose(parent);
    var dx = point[0] - pose.x, dy = point[1] - pose.y;
    var gapX = Math.abs(dx) - carrier.width / 2 - radiusX;
    var gapY = Math.abs(dy) - carrier.depth / 2 - radiusY;
    if (gapX <= 0 && gapY <= 0) return parent;
    var width:Float, depth:Float, x:Float, y:Float;
    if (gapX > gapY) {
      var sign = dx < 0 ? -1.0 : 1.0;
      var host = pose.x + sign * carrier.width / 2, jaw = point[0] - sign * radiusX;
      width = Math.abs(jaw - host);
      depth = Math.max(12, Math.abs(dy) + 8);
      x = (host + jaw) / 2;
      y = (point[1] + pose.y) / 2;
    } else {
      var sign = dy < 0 ? -1.0 : 1.0;
      var host = pose.y + sign * carrier.depth / 2, jaw = point[1] - sign * radiusY;
      width = 20;
      depth = Math.abs(jaw - host);
      x = point[0];
      y = (host + jaw) / 2;
    }
    gantry.attach(id,
      new GantryPlate(gantry.drawing(id), "drive support bracket", width, depth, height),
      AssemblyFrames.translation(x, y, z),
      parent);
    return id;
  }
}
