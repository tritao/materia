package hobber;

import hobber.HobberDrives.HobberDriveAxis;
import materia.assembly.AssemblyFrames as F;
import materia.machine.component.BoltedFace;
import materia.machine.standard.SocketHeadCapScrew;

/** Short ground bars clamp to the cast inserts before fitting their supports.
 * Flush recessed heads lie below the support foot: deliberately covered for
 * normal service, accessible after support removal for rare bar replacement.
 * The same joint declaration supplies the insert's source drilling. */
class HobberPadBolts {
  public static function thread(_d:HobberDriveAxis, support:String):String return support == "fixed" ? "M4" : "M3";
  public static function face(d:HobberDriveAxis, support:String):BoltedFace {
    final b = HobberDrives.barBounds(d, support);
    final n = d.axis.normal;
    final a = d.axis.direction;
    var ni = 0;
    for (i in 0...3) {
      if (Math.abs(n[i]) > 0.5) ni = i;
    }
    final centre = [for (i in 0...3)(b[i] + b[i + 3]) / 2];
    centre[ni] = n[ni] > 0 ? b[ni] : b[ni + 3];
    final frame = BoltedFace.frameOf({x: centre[0], y: centre[1], z: centre[2]}, {x: n[0], y: n[1], z: n[2]}, {
      x: a[0],
      y: a[1],
      z: a[2]
    });
    final points:Array<materia.machine.component.BoltedFace.BoltHole>= [];
    if (support == "fixed") {
      final rows:Array<Float>= [];
      for (h in HobberDrives.seatRouteHoles(d, support)) {
        if (h.kind == "tapped") {
          final p = F.transformPoint(F.inverse(frame), h.position[0], h.position[1], h.position[2]);
          if (!rows.contains(p.x)) rows.push(p.x);
        }
      }
      rows.sort((x, y) -> std.Comparison.compare(x, y));
      var gap = 0.0;
      var middle = 0.0;
      for (i in 1...rows.length) {
        if (rows[i] - rows[i - 1] > gap) {
          gap = rows[i] - rows[i - 1];
          middle = (rows[i] + rows[i - 1]) / 2;
        }
      }
      for (x in [middle - 6, middle + 6]) {
        for (y in [-12.0, 12.0]) points.push({x: x, y: y});
      }
    } else {
      for (y in [-5.0, 5.0]) points.push({x: 0.0, y: y});
    }
    final spec = SocketHeadCapScrew.catalog().get(thread(d, support));
    final recess = spec.headHeight + 0.5;
    return BoltedFace.clamped("insert", frame, points, spec.clearanceMedium, HobberDrives.barThickness(d) - recess, {
      size: spec.size,
      recess: {diameter: spec.headDiameter + 2, depth: recess},
      drawn: false
    });
  }
  public static function points(d:HobberDriveAxis, support:String):Array<{x:Float, y:Float, z:Float}> {
    final f = face(d, support);
    final holes = f.holes;
    if (holes == null) return [];
    return [for (p in holes) F.transformPoint(f.frame, p.x, p.y, 0)];
  }
}
