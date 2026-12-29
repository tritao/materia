package materia.cam;

import materia.cad.Shape;
import materia.cad.modeling.Vector;
import materia.jobs.MachiningJobExtension.MachiningJobFixture;
import materia.jobs.MachiningJobExtension.MachiningJobSetup;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.setup.Fixture;
import std.Result;

/** The stock and work zero in work coordinates (metres), plus the part when the job names one. */
internal struct CamJobFrame {
  /** Work zero in job coordinates, millimetres. */
  public final originX:Float;
  public final originY:Float;
  public final originZ:Float;
  public final centreX:Float;
  public final centreY:Float;
  public final sizeX:Float;
  public final sizeY:Float;
  public final top:Float;
  public final bottom:Float;
  public final safeZ:Float;
}

/** A turn of the part about a job axis through the origin. */
internal struct CamRotation {
  public final axis:Vector;
  public final radians:Float;
}

/** An axis-aligned box in job millimetres. */
internal struct CamBounds {
  public final min:Vector;
  public final max:Vector;
}

/** The part body being cut; `shape` is borrowed from the open document. */
internal struct CamJobPart {
  public final shape:Shape;
  public final unit:String;
  public final mmPerUnit:Float;
}
/** Turns a job's part, stock and fixtures into a setup's frame, and keeps turning moves clear of its fixtures. */
internal class CamSetupFrame {
  static inline final MM:Float = 0.001;
  static inline final EPSILON:Float = 1e-9;

  /** The part's turns into the setup's frame: its orientation, then its rotary index. */
  public static function rotationsOf(setup:MachiningJobSetup):Array<CamRotation> {
    final x = Vector(1, 0, 0);
    final y = Vector(0, 1, 0);
    final z = Vector(0, 0, 1);
    final rotations:Array<CamRotation> = switch setup.orientation {
      case "bottom": [CamRotation(x, Math.PI)];
      case "front": [CamRotation(x, -Math.PI / 2)];
      case "back": [CamRotation(x, Math.PI / 2)];
      case "left": [CamRotation(y, Math.PI / 2)];
      case "right": [CamRotation(y, -Math.PI / 2)];
      default: [];
    };
    final angle = setup.indexAngleDeg;
    if (angle != null && angle != 0) {
      final axis = switch setup.indexAxis {
        case "B": y;
        case "C": z;
        default: x;
      };
      rotations.push(CamRotation(axis, CamJob.deg(angle).value));
    }
    return rotations;
  }

  public static function turned(point:Vector, rotations:Array<CamRotation>):Vector {
    var result = point;
    for (rotation in rotations) {
      final axis = rotation.axis;
      final cos = Math.cos(rotation.radians);
      final sin = Math.sin(rotation.radians);
      final next = result.scale(cos).add(axis.cross(result).scale(sin)).add(axis.scale(axis.dot(result) * (1 - cos)));
      result = Vector(next.x.roundTo(9), next.y.roundTo(9), next.z.roundTo(9));
    }
    return result;
  }

  public static function turnedBounds(min:Vector, max:Vector, rotations:Array<CamRotation>):CamBounds {
    final corners = [for (i in 0...8) turned(Vector((i & 1) == 0 ? min.x : max.x, (i & 2) == 0 ? min.y : max.y,
      (i & 4) == 0 ? min.z : max.z), rotations)];
    var low = corners[0];
    var high = corners[0];
    for (corner in corners) {
      low = Vector(Math.min(low.x, corner.x), Math.min(low.y, corner.y), Math.min(low.z, corner.z));
      high = Vector(Math.max(high.x, corner.x), Math.max(high.y, corner.y), Math.max(high.z, corner.z));
    }
    return CamBounds(low, high);
  }

  public static function fixtureIn(fixture:MachiningJobFixture, rotations:Array<CamRotation>, origin:Vector):Fixture {
    final box = turnedBounds(Vector(fixture.minX, fixture.minY, fixture.minZ),
      Vector(fixture.maxX, fixture.maxY, fixture.maxZ), rotations);
    return Fixture(fixture.name, (box.min.x - origin.x) * MM, (box.max.x - origin.x) * MM,
      (box.min.y - origin.y) * MM, (box.max.y - origin.y) * MM, (box.min.z - origin.z) * MM,
      (box.max.z - origin.z) * MM);
  }

  /** A clamp turns with the spindle, so no move may enter the cylinder it sweeps. */
  public static function checkChuck(ops:Array<ToolpathOp>, fixtures:Array<Fixture>):Result<Void, String> {
    for (fixture in fixtures) {
      // Fixtures are in work coordinates, whose Z axis is the spindle's.
      var reach = 0.0;
      for (x in [fixture.minX, fixture.maxX]) {
        for (y in [fixture.minY, fixture.maxY])
          reach = Math.max(reach, Math.sqrt(x * x + y * y));
      }
      for (op in ops) {
        if (op is Move(_, Line(from, to), _, _, _)) {
          final low = Math.max(fixture.minZ, Math.min(from.z, to.z));
          final high = Math.min(fixture.maxZ, Math.max(from.z, to.z));
          if (high < low) continue;
          var radius = Math.min(from.x, to.x);
          if (Math.abs(to.z - from.z) > 1e-12) {
            radius = Math.min(from.x + (to.x - from.x) * (low - from.z) / (to.z - from.z),
              from.x + (to.x - from.x) * (high - from.z) / (to.z - from.z));
          }
          if (radius < reach - EPSILON) return Err('tool intersects fixture "${fixture.name}"');
        }
      }
    }
    return Ok();
  }

  /** A copy of `shape` turned by every rotation in order, which the caller closes. `rotations` is not empty. */
  public static function turnedShape(shape:Shape, rotations:Array<CamRotation>):Shape {
    var rotated:Null<Shape> = null;
    var complete = false;
    defer {
      if (!complete) rotated?.close();
    }
    for (rotation in rotations) {
      final operation = (rotated ?? shape).rotateOperation(rotation.axis.native(), rotation.radians);
      defer operation.close();
      final next = operation.resultShape();
      rotated?.close();
      rotated = next;
    }
    final result = rotated ?? throw "a setup turn needs at least one rotation";
    complete = true;
    return result;
  }
}
