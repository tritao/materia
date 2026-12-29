package materia.cam.foam;

import materia.spatial.Vec3;
import materia.toolpath.foam.HotWireMaterial;
import materia.toolpath.foam.WireKerf;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.RuledGeometry;

struct FoamKerfSample {
  public final kerfA:Float;
  public final kerfB:Float;
  public final normalSpeedA:Float;
  public final normalSpeedB:Float;
  public final tilt:Float;
  public final centerA:Vec3;
  public final centerB:Vec3;
}

/** Local station-face compensation targets from the shared material law.
    Power is effective cutting watts per metre of wire, supplied by a model
    or calibration, not total heater watts divided by stock thickness.
    Samples use the supplied common path speed; authored feed is only a
    nominal forecast until actual compiled timing is supplied. Corners need
    joins and continuous profile validation before these targets can emit. */
class FoamKerfField {

  public function new(public final material:HotWireMaterial, public final powerPerLength:Float,
      public final wireDiameter:Float) {
    if (!Math.isFinite(powerPerLength) || powerPerLength <= 0 || !Math.isFinite(wireDiameter) || wireDiameter <= 0
      || material.maxKerf < wireDiameter) {
      throw "Foam kerf needs a material, positive effective cutting power per length and a covered wire diameter";
    }
  }

  /** Winding is the signed area of the matching closed profiles. An outward
      station-plane normal keeps full kerf distinct from offset radius. */
  public function at(geometry:PathGeometry, distance:Float, speed:Float, winding:Float):FoamKerfSample {
    if (!Math.isFinite(winding) || winding == 0) throw "Foam kerf needs a nonzero finite profile winding";
    final points = RuledGeometry.pointsAt(geometry, distance);
    final rates = RuledGeometry.ratesAt(geometry, distance);
    if (!Math.isFinite(speed) || speed < 0) throw "Wire path speed must be finite and nonnegative";
    final dz = points.b.z - points.a.z;
    if (dz == 0) throw "Foam kerf needs distinct station planes";
    final motion = WireKerf([points.a.x, points.a.y, points.a.z, points.b.x, points.b.y, points.b.z], [
      rates.a.x * speed,
      rates.a.y * speed,
      rates.a.z * speed,
      rates.b.x * speed,
      rates.b.y * speed,
      rates.b.z * speed
    ], [
      0,
      0,
      1
    ]);
    final left = motion.at(0, material, powerPerLength, wireDiameter);
    final right = motion.at(1, material, powerPerLength, wireDiameter);
    final a = left.kerf;
    final b = right.kerf;
    final sign = winding > 0 ? 1.0 : -1.0;
    function center(point:Vec3, rate:Vec3, kerf:Float):Vec3 {
      final length = Math.sqrt(rate.x * rate.x + rate.y * rate.y);
      if (!(length > 0)) throw "A stationary foam face needs a corner or pivot compensation rule";
      return Vec3(point.x + sign * kerf * rate.y / (2 * length), point.y - sign * kerf * rate.x / (2 * length),
        point.z);
    }
    return FoamKerfSample(kerfA: a,
      kerfB: b,
      normalSpeedA: left.normalSpeed,
      normalSpeedB: right.normalSpeed,
      tilt: left.tilt,
      centerA: center(points.a, rates.a, a),
      centerB: center(points.b, rates.b, b));
  }
}
