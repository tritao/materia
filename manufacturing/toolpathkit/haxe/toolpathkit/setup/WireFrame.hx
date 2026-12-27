package toolpathkit.setup;

import spatialkit.Vec3;
import toolpathkit.geometry.PathGeometry;
import toolpathkit.path.RuledGeometry;
import toolpathkit.path.RuledGeometry.StationPoints;

/**
  Orthonormal wire coordinates in the part frame, in metres. Local XY
  describes section profiles; local Z follows direction, from A to B.
  Setup.workOrigin translates these part coordinates into machine space.
 **/
class WireFrame {
  public final origin:Vec3;
  public final u:Vec3;
  public final v:Vec3;
  public final direction:Vec3;
  public final stationA:Float;
  public final stationB:Float;

  public function new(origin:Vec3, u:Vec3, v:Vec3, stationA:Float, stationB:Float) {
    for (point in [origin, u, v]) {
      if (!Math.isFinite(point.x) || !Math.isFinite(point.y) || !Math.isFinite(point.z))
        throw "Wire frame needs finite origin and axes";
    }
    if (Math.abs(dot(u, u) - 1) > 1e-10 || Math.abs(dot(v, v) - 1) > 1e-10 || Math.abs(dot(u, v)) > 1e-10)
      throw "Wire frame axes must be orthonormal";
    if (!Math.isFinite(stationA) || !Math.isFinite(stationB) || stationA >= stationB)
      throw "Wire stations must be finite and ordered A < B";
    this.origin = origin;
    this.u = u;
    this.v = v;
    direction = new Vec3(u.y * v.z - u.z * v.y, u.z * v.x - u.x * v.z, u.x * v.y - u.y * v.x);
    this.stationA = stationA;
    this.stationB = stationB;
  }

  public function vector(local:Vec3):Vec3 return new Vec3(u.x * local.x + v.x * local.y + direction.x * local.z,
    u.y * local.x + v.y * local.y + direction.y * local.z,
    u.z * local.x + v.z * local.y + direction.z * local.z);

  public function point(local:Vec3):Vec3 {
    var p = vector(local);
    return new Vec3(origin.x + p.x, origin.y + p.y, origin.z + p.z);
  }

  public function local(part:Vec3):Vec3 {
    var p = new Vec3(part.x - origin.x, part.y - origin.y, part.z - origin.z);
    return new Vec3(dot(p, u), dot(p, v), dot(p, direction));
  }

  public function pointsAt(geometry:PathGeometry, distance:Float):StationPoints {
    var pair = RuledGeometry.pointsAt(geometry, distance);
    return {a: point(pair.a), b: point(pair.b)};
  }

  static function dot(a:Vec3, b:Vec3):Float return a.x * b.x + a.y * b.y + a.z * b.z;
}
