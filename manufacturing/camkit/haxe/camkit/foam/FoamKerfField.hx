package camkit.foam;

import spatialkit.Vec3;
import toolpathkit.foam.HotWireMaterial;
import toolpathkit.foam.WireKerf;
import toolpathkit.geometry.PathGeometry;
import toolpathkit.path.RuledGeometry;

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
  public final material:HotWireMaterial;
  public final powerPerLength:Float;
  public final wireDiameter:Float;

  public function new(material:HotWireMaterial, powerPerLength:Float, wireDiameter:Float) {
    if (!Math.isFinite(powerPerLength) || powerPerLength <= 0 || !Math.isFinite(wireDiameter) || wireDiameter <= 0
      || material.maxKerf < wireDiameter) {
      throw "Foam kerf needs a material, positive effective cutting power per length and a covered wire diameter";
    }
    this.material = material;
    this.powerPerLength = powerPerLength;
    this.wireDiameter = wireDiameter;
  }

  /** Winding is the signed area of the matching closed profiles. An outward
      station-plane normal keeps full kerf distinct from offset radius. */
  public function at(geometry:PathGeometry, distance:Float, speed:Float, winding:Float):FoamKerfSample {
    if (!Math.isFinite(winding) || winding == 0) throw "Foam kerf needs a nonzero finite profile winding";
    var points = RuledGeometry.pointsAt(geometry, distance);
    var rates = RuledGeometry.ratesAt(geometry, distance);
    if (!Math.isFinite(speed) || speed < 0) throw "Wire path speed must be finite and nonnegative";
    var dz = points.b.z - points.a.z;
    if (dz == 0) throw "Foam kerf needs distinct station planes";
    var motion = new WireKerf([points.a.x, points.a.y, points.a.z, points.b.x, points.b.y, points.b.z], [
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
    var left = motion.at(0, material, powerPerLength, wireDiameter);
    var right = motion.at(1, material, powerPerLength, wireDiameter);
    var a = left.kerf;
    var b = right.kerf;
    var sign = winding > 0 ? 1.0 : -1.0;
    function center(point:Vec3, rate:Vec3, kerf:Float):Vec3 {
      var length = Math.sqrt(rate.x * rate.x + rate.y * rate.y);
      if (!(length > 0)) throw "A stationary foam face needs a corner or pivot compensation rule";
      return new Vec3(point.x + sign * kerf * rate.y / (2 * length), point.y - sign * kerf * rate.x / (2 * length),
        point.z);
    }
    return new FoamKerfSample(kerfA: a,
      kerfB: b,
      normalSpeedA: left.normalSpeed,
      normalSpeedB: right.normalSpeed,
      tilt: left.tilt,
      centerA: center(points.a, rates.a, a),
      centerB: center(points.b, rates.b, b));
  }
}
