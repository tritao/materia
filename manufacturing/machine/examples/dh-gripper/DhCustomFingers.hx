import materia.cad.Shape;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;

/** Prototype offset fingers in the supplier frame, with jaws at their closed stop.
 * Dimensions in mm. Mount centres follow the pinned supplier fasteners, not a guessed mirror. */
class DhCustomFingers {
  public static final MIN_GAP = materia.machine.robotics.OffsetFingerSpec.MIN_GAP;
  public static final MAX_GAP = materia.machine.robotics.OffsetFingerSpec.MAX_GAP;
  public static final GRIP_GAP = materia.machine.robotics.OffsetFingerSpec.GRIP_GAP;
  public static final CENTRE_X = materia.machine.robotics.OffsetFingerSpec.CENTRE_X;
  public static final CENTRE_Z = materia.machine.robotics.OffsetFingerSpec.CENTRE_Z;
  static final MOUNT_Y = materia.machine.robotics.OffsetFingerSpec.MOUNT_Y;

  public static function contact(left:Bool):Part return materia.machine.robotics.OffsetFingerGeometry.contact(left);
  public static function make(left:Bool,
      variant:String = "cnc-aluminium"):Part return materia.machine.robotics.OffsetGripperFinger(left,
    variant).geometry();
  public static function blank():Part {
    return materia.machine.robotics.OffsetFingerGeometry.blank();
  }
  /** Audit another orientation of the same stock without changing the finger interface. */
  public static function checkBlankOrientation(stock:Shape, expectedPatch:Float):Void {
    for (left in [true, false]) {
      final part = make(left);
      for (gap in [60.0, 65.0, 70.0, 76.0]) {
        final finger = part.shape.translate(Vector((left ? -1 : 1) * (gap - MIN_GAP) / 2, 0, 0).native());
        if (volumeOverlap(finger, stock) > 0.001) throw "Reoriented stock penetrates finger";
        if (Math.abs(finger.distance(stock) - (gap - 60) / 2) > 0.001) throw "Reoriented stock clearance changed";
        if (gap == 60) {
          final area = bearingArea(finger,
            stock,
            Vector(CENTRE_X + (left ? -30 : 30), 0, 0),
            Vector.X(),
            left ? -1 : 1);
          if (Math.abs(area - expectedPatch) > 0.1) throw 'Reoriented stock contact $area != $expectedPatch mm2';
          println('Reoriented stock contact: $area mm2; no penetration');
        }
        finger.close();
      }
      part.close();
    }
  }
  static function volumeOverlap(a:Shape, b:Shape):Float {
    final overlap = a.common(b);
    final value = overlap.subshapeCount(CadKit.ShapeKind.Solid) == 0 ? 0 : overlap.volume();
    overlap.close();
    return value;
  }
  // Solid/solid booleans can omit tangential faces. Compare interior sections
  // projected onto the same plane, after independently checking zero separation.
  static function bearingArea(a:Shape, b:Shape, origin:Vector, axis:Vector, insideA:Float):Float {
    final delta = axis.scale(insideA * 0.001);
    final sa = a.section(origin.add(delta).native(), axis.native());
    final sb = b.section(origin.subtract(delta).native(), axis.native());
    final aligned = sb.translate(delta.scale(2).native());
    final patch = sa.common(aligned);
    final area = patch.subshapeCount(CadKit.ShapeKind.Face) > 0 ? patch.area() : 0;
    sa.close();
    sb.close();
    aligned.close();
    patch.close();
    return area;
  }
  /** Verify supplier carriage contact, fastener clearance and stock approach. */
  public static function check(left:Shape,
      right:Shape,
      carriages:Array<Shape>,
      fasteners:Array<Shape>,
      variant:String = "cnc-aluminium"):Void {
    final sleeves:Array<Part> = [];
    for (side in [true, false]) {
      for (part in materia.machine.robotics.OffsetGripperFinger(side,
        variant).compressionSleeves()) {
        sleeves.push(part);
      }
    }
    for (i in 0...2) {
      final finger = i == 0 ? left : right;
      if (finger.distance(carriages[i]) > 0.001) throw "Custom finger is disconnected from its supplier carriage";
      if (volumeOverlap(finger, carriages[i]) > 0.001) throw "Custom finger penetrates supplier carriage";
      final mountArea = bearingArea(finger, carriages[i], Vector(0, MOUNT_Y, 0), Vector.Y(), 1);
      println('Finger $i carriage bearing area $mountArea mm2');
      if (mountArea < 50) throw "Finger mounting contact is only an edge or too small";
      for (j in 0...2) {
        final screw = fasteners[i * 2 + j];
        if (volumeOverlap(finger, screw) > 0.001) throw "Custom finger obstructs retained supplier screw";
        final seat = if (variant == "sls-pa12") sleeves[i * 2 + (if (i == 0) 1 - j else j)].shape else finger;
        if (seat.distance(screw) > 0.001) throw "Supplier screw head does not seat on counterbore floor";
        if (variant == "sls-pa12") {
          if (volumeOverlap(seat, finger) > 0.001 || volumeOverlap(seat,
            carriages[i]) > 0.001) {
            throw "Compression sleeve penetrates polymer or carriage";
          }
          if (seat.distance(finger) > 0.001
            || seat.distance(carriages[i]) > 0.001) {
            throw "Compression sleeve load path is disconnected";
          }
        }
        final area = bearingArea(seat, screw, Vector(0, MOUNT_Y + 4.5, 0), Vector.Y(), -1);
        println('Finger $i screw $j bearing contact area $area mm2');
        if (area < 20) throw "Insufficient screw-head bearing contact";
        final bounds = screw.bounds();
        final lo = bounds.get_min();
        final hi = bounds.get_max();
        final x = (lo.get_x() + hi.get_x()) / 2;
        final z = (lo.get_z() + hi.get_z()) / 2;
        // 6 mm diameter driver envelope, from the head front to open tool space.
        final access = materia.machine.component.PartRecordings.evaluate(b -> b.cylinderAlong(Vector(x, 0, z),
          Vector.Y(),
          3, hi.get_y() + 0.1, 60));
        if (volumeOverlap(finger, access.shape) > 0.001) {
          access.close();
          throw "Driver cannot reach screw";
        }
        for (travel in [0.0, 12.5, 17.0, 25.0]) {
          final opposite = (i == 0 ? right : left).translate(Vector((i == 0 ? 2 : -2) * travel, 0, 0).native());
          final overlap = volumeOverlap(opposite, access.shape);
          opposite.close();
          if (overlap > 0.001) {
            access.close();
            throw "Opposite finger blocks driver access";
          }
        }
        access.close();
      }
    }
    for (sleeve in sleeves) sleeve.close();
    final stock = blank();
    {
      defer stock.close();
      for (gap in [60.0, 65.0, 70.0, 76.0]) {
        final travel = (gap - MIN_GAP) / 2;
        final l = left.translate(Vector(-travel, 0, 0).native());
        final r = right.translate(Vector(travel, 0, 0).native());
        defer {
          l.close();
          r.close();
        }
        for (finger in [l, r]) {
          if (volumeOverlap(finger, stock.shape) > 0.001) throw 'Finger intrudes into blank at $gap mm gap';
          if (gap == 60) {
            final leftSide = finger == l;
            final area = bearingArea(finger,
              stock.shape,
              Vector(CENTRE_X + (leftSide ? -30 : 30), 0, 0),
              Vector.X(),
              leftSide ? -1 : 1);
            println('Blank contact patch $area mm2 (zero penetration)');
            if (Math.abs(area - 400) > 0.1) throw "Wrong blank contact patch";
          }
          if (Math.abs(finger.distance(stock.shape) - (gap - 60) / 2)
            > 0.001) {
            throw 'Wrong blank clearance at $gap mm gap';
          }
        }
      }
      final mass = stock.shape.volume() * 2700e-9;
      final requiredPerJaw = 3 * mass * (9.81 + 10) / (2 * 0.1);
      // Planning assumptions, not a manufacturer's finger-force rating.
      final commanded = 80.0;
      final lever = 40 - MOUNT_Y;
      if (commanded * lever / 1000 > 7 || commanded * 13.2 / 1000 > 7
        || requiredPerJaw > commanded) {
        throw "Finger load assumptions exceed the preliminary design budget";
      }
      println('Custom fingers: 26–76 mm gap; 60 mm grip at 17 mm/jaw; blank $mass kg; required $requiredPerJaw N/jaw (mu=0.1, a=10 m/s2, factor=3)');
      println('Planning only: 80 N/jaw gives ${commanded*lever/1000} Nm at the mount; manufacturer finger-force derating remains unverified');
      println("Custom finger checks passed: mount contact, screw bearing seats, driver access, and blank grip/approach at four gaps");
    }
  }
}
