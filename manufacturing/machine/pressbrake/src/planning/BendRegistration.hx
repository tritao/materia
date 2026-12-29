package materia.machine.pressbrake.planning;

import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.OutlineGeometry;
import materia.cad.sheetmetal.Sheet;
import materia.drawing.dxf.Segment;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.spatial.Vec2;
import std.collections.ReadonlyArray;

/** One common nominal X/R setting derived from a placed sheet boundary and real finger datums. */
class BendRegistration {
  final contactPoints:Array<Vector>;
  function new(public final x:Float, public final r:Float, contacts:Array<Vector>) {
    contactPoints = contacts.copy();
  }
  public function contacts():ReadonlyArray<Vector> return contactPoints;

  public static function plan(sheet:Sheet,
      pose:PressSheetPose,
      gauge:GaugeEdge,
      press:PressGeometry):BendRegistration {
    final boundary = sheet.wall(gauge.wall).outline.segment(gauge.edge.loop, gauge.edge.segment);
    final plane = pose.wall(gauge.wall).plane;
    // A formed wall may be vertical even when the active bend's root face is up.
    // Register its rear exposed face, or the lower face when both faces have the same Y.
    final depth = if (plane.normal.y > 1e-8) 0.0 else if (plane.normal.y < -1e-8) sheet.thickness()
      else if (plane.normal.z > 0) sheet.thickness() else 0.0;
    final fingers = press.fingerContacts();
    if (fingers.length < 2) {
      throw SheetDiagnosis("press.gauge-fingers",
        "Registration needs at least two physical finger datums");
    }
    final candidates:Array<Array<Vector>> = [];
    final a = plane.xDirection.x;
    final b = plane.yDirection.x;
    final norm = a * a + b * b;
    if (norm < 1e-16) {
      throw SheetDiagnosis("press.gauge-edge-direction",
        "The selected wall cannot span the lateral finger positions",
        ["wall:" + gauge.wall]);
    }
    for (finger in fingers) {
      final c = finger.x - plane.origin.x + plane.normal.x * depth;
      final center = Vec2(a * c / norm, b * c / norm);
      var reachX = 0.0;
      var reachY = 0.0;
      for (point in boundary.extrema()) {
        reachX = Math.max(reachX, Math.abs(point.x - center.x));
        reachY = Math.max(reachY, Math.abs(point.y - center.y));
      }
      final scale = (reachX + reachY + 1) / Math.sqrt(norm);
      final crossing = Segment.line(Vec2(center.x - b * scale, center.y + a * scale),
        Vec2(center.x + b * scale, center.y - a * scale));
      final intersections = OutlineGeometry.intersections(boundary, crossing);
      if (intersections.length == 0) {
        throw SheetDiagnosis("press.gauge-edge-miss",
          "Selected boundary does not reach finger " + finger.id,
          ["wall:" + gauge.wall, finger.id]);
      }
      final points:Array<Vector> = [];
      final outside:Array<String> = [];
      for (point in intersections) {
        final world = plane.toWorld(Vector(point.x, point.y, -depth));
        final x = world.y - finger.y;
        final r = world.z - finger.z;
        if (x >= press.backgaugeX.lower - 1e-8 && x <= press.backgaugeX.upper + 1e-8
          && r >= press.backgaugeR.lower - 1e-8 && r <= press.backgaugeR.upper + 1e-8) {
          points.push(world);
        }
        else {
          outside.push('X=$x mm, R=$r mm');
        }
      }
      if (points.length == 0) {
        throw SheetDiagnosis("press.gauge-travel",
          "All boundary contacts at finger " + finger.id + " exceed nominal X/R travel: " + outside.join("; ")
          + ' (X ${press.backgaugeX.lower}..${press.backgaugeX.upper}, R ${press.backgaugeR.lower}..${press.backgaugeR.upper} mm)',
          ["wall:" + gauge.wall, finger.id]);
      }
      points.sort(function(left:Vector, right:Vector):Int {
        return if (left.y < right.y) -1 else if (left.y > right.y) 1 else if (left.z < right.z)
          -1 else if (left.z > right.z) 1 else 0;
      });
      candidates.push(points);
    }
    final result = common(candidates, fingers, 0, 0, 0, []);
    if (result == null) {
      throw SheetDiagnosis("press.gauge-incompatible",
        "The selected boundary has no common X/R setting for all fingers",
        ["wall:" + gauge.wall]);
    }
    return result;
  }
  static function common(candidates:Array<Array<Vector>>,
      fingers:ReadonlyArray<PressFingerDatum>,
      index:Int,
      x:Float,
      r:Float,
      selected:Array<Vector>):Null<BendRegistration> {
    if (index == candidates.length) return BendRegistration(x, r, selected);
    for (point in candidates[index]) {
      final nextX = point.y - fingers[index].y;
      final nextR = point.z - fingers[index].z;
      if (index != 0 && (Math.abs(nextX - x) > 1e-8 || Math.abs(nextR - r) > 1e-8)) continue;
      final next = selected.copy();
      next.push(point);
      final result = common(candidates, fingers, index + 1, nextX, nextR, next);
      if (result != null) return result;
    }
    return null;
  }
}
