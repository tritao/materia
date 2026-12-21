import spatialkit.LengthUnit;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;

class SpatialKitTests {
  static var assertions = 0;

  static function check(cond:Bool, message:String):Void {
    assertions++;
    if (!cond) throw message;
  }

  static function near(actual:Float, expected:Float, message:String, eps:Float = 1e-9):Void {
    assertions++;
    if (Math.abs(actual - expected) > eps) throw '$message: expected $expected, got $actual';
  }

  static function rejects(action:Void->Void, message:String):Void {
    var threw = false;
    try action() catch (_:Dynamic) threw = true;
    check(threw, message);
  }

  public static function main():Void {
    testVec3();
    testQuat();
    testQuatMatrices();
    testTransform3();
    testLengthUnit();
    Sys.println('SpatialKit tests passed ($assertions assertions)');
  }

  static function testVec3():Void {
    var a = new Vec3(1.0, 2.0, 3.0);
    var b = new Vec3(4.0, -5.0, 6.0);
    check(a == new Vec3(1.0, 2.0, 3.0), "Vec3 fieldwise equality");
    check(a != b, "Vec3 inequality");
    check(Vec3.zero() == new Vec3(), "Vec3 zero default");

    var sum = a.add(b);
    near(sum.x, 5.0, "add.x");
    near(sum.y, -3.0, "add.y");
    near(sum.z, 9.0, "add.z");

    var diff = a.sub(b);
    near(diff.x, -3.0, "sub.x");
    near(diff.y, 7.0, "sub.y");
    near(diff.z, -3.0, "sub.z");

    near(a.dot(b), 12.0, "dot");
    var c = Vec3.unitX().cross(Vec3.unitY());
    check(c == Vec3.unitZ(), "unitX x unitY == unitZ");

    near(new Vec3(3.0, 4.0, 0.0).length(), 5.0, "length");
    near(new Vec3(3.0, 4.0, 0.0).norm(), 5.0, "norm");
    near(new Vec3(1.0, 2.0, 3.0).distanceTo(new Vec3(4.0, 6.0, 3.0)), 5.0, "distanceTo");

    var n = new Vec3(0.0, 3.0, 4.0).normalized();
    near(n.y, 0.6, "normalized.y");
    near(n.z, 0.8, "normalized.z");
    rejects(() -> Vec3.zero().normalized(), "zero vector normalization throws");

    var mid = a.lerp(b, 0.5);
    near(mid.x, 2.5, "lerp.x");
    near(mid.y, -1.5, "lerp.y");
    near(mid.z, 4.5, "lerp.z");

    var arr = a.toArray();
    check(Vec3.fromArray(arr) == a, "Vec3 array round-trip");
    rejects(() -> Vec3.fromArray([1.0, 2.0]), "fromArray length check");
    rejects(() -> Vec3.checked(new Vec3(Math.NaN, 0.0, 0.0)), "checked rejects NaN");
  }

  static function testQuat():Void {
    var id = Quat.identity();
    check(id == new Quat(), "Quat identity default");

    var qz = Quat.fromAxisAngle(Vec3.unitZ(), Math.PI * 0.5);
    var rotated = qz.rotate(Vec3.unitX());
    near(rotated.x, 0.0, "rotZ(90).x");
    near(rotated.y, 1.0, "rotZ(90).y");
    near(rotated.z, 0.0, "rotZ(90).z");
    near(qz.toYaw(), Math.PI * 0.5, "toYaw");

    var prod = qz.multiply(qz.conjugate());
    near(prod.x, 0.0, "q * conj.x");
    near(prod.y, 0.0, "q * conj.y");
    near(prod.z, 0.0, "q * conj.z");
    near(prod.w, 1.0, "q * conj.w");

    var half = id.slerp(qz, 0.5);
    near(half.angularDistance(id), Math.PI * 0.25, "slerp half angle", 1e-6);
    near(half.angularDistance(qz), Math.PI * 0.25, "slerp half angle to end", 1e-6);

    var rpy = Quat.fromRollPitchYaw(0.2, -0.3, 0.7);
    var back = rpy.toRollPitchYaw();
    near(back.roll, 0.2, "rpy roll", 1e-7);
    near(back.pitch, -0.3, "rpy pitch", 1e-7);
    near(back.yaw, 0.7, "rpy yaw", 1e-7);

    // Near-zero angular distance stays accurate despite unit-norm floating-point roundoff.
    var rounded = new Quat(0.1, 0.2, 0.3, Math.sqrt(0.86) * (1.0 - 1e-15));
    near(rounded.angularDistance(rounded), 0.0, "angularDistance self roundoff", 1e-12);
    near(rpy.multiply(rpy.conjugate()).angularDistance(id), 0.0, "angularDistance product roundoff", 1e-12);

    var checked = Quat.checked(new Quat(0.0, 0.0, 0.0, 1.00001));
    near(checked.w, 1.0, "checked normalizes");
    rejects(() -> Quat.checked(new Quat(0.0, 0.0, 0.0, 2.0)), "checked rejects non-unit");
    rejects(() -> new Quat(0.0, 0.0, 0.0, 0.0).normalized(), "normalized rejects zero");
  }

  static function testQuatMatrices():Void {
    // Cover all four Shepperd branches: trace > 0, r00 max (180 about X), r11 max (180 about Y), r22 max (180 about Z)
    var samples = [
      Quat.identity(),
      Quat.fromAxisAngle(new Vec3(1.0, 2.0, -3.0), 0.7),
      Quat.fromAxisAngle(Vec3.unitX(), Math.PI),
      Quat.fromAxisAngle(Vec3.unitY(), Math.PI),
      Quat.fromAxisAngle(Vec3.unitZ(), Math.PI),
      Quat.fromAxisAngle(new Vec3(0.2, 0.9, -0.3), 2.5)
    ];
    for (q in samples) {
      var rm = q.toRowMajorMatrix();
      var cm = q.toColumnMajorMatrix();
      for (r in 0...3) {
        for (c in 0...3) {
          near(rm[r * 3 + c], cm[c * 3 + r], 'row vs col transpose ($r,$c)');
        }
      }
      var fromRm = Quat.fromRowMajorMatrix(rm);
      var fromCm = Quat.fromColumnMajorMatrix(cm);
      near(q.angularDistance(fromRm), 0.0, "row-major round-trip", 1e-6);
      near(q.angularDistance(fromCm), 0.0, "col-major round-trip", 1e-6);

      // Verify matrix action matches quaternion rotation on a test vector.
      var v = new Vec3(0.4, -1.2, 0.7);
      var qv = q.rotate(v);
      near(rm[0] * v.x + rm[1] * v.y + rm[2] * v.z, qv.x, "rm*v.x", 1e-9);
      near(rm[3] * v.x + rm[4] * v.y + rm[5] * v.z, qv.y, "rm*v.y", 1e-9);
      near(rm[6] * v.x + rm[7] * v.y + rm[8] * v.z, qv.z, "rm*v.z", 1e-9);
      near(cm[0] * v.x + cm[3] * v.y + cm[6] * v.z, qv.x, "cm*v.x", 1e-9);
      near(cm[1] * v.x + cm[4] * v.y + cm[7] * v.z, qv.y, "cm*v.y", 1e-9);
      near(cm[2] * v.x + cm[5] * v.y + cm[8] * v.z, qv.z, "cm*v.z", 1e-9);
    }
  }

  static function testTransform3():Void {
    var a = Transform3.fromTranslation(0.3, -1.2, 2.0).compose(Transform3.axisAngle(0.0, 0.6, 0.8, 0.9));
    var b = Transform3.fromTranslation(-0.5, 0.25, 1.0).compose(Transform3.axisAngle(1.0, 0.0, 0.0, -1.3));
    var id = a.compose(a.inverse());
    near(id.x, 0.0, "a*a^-1.x");
    near(id.y, 0.0, "a*a^-1.y");
    near(id.z, 0.0, "a*a^-1.z");
    near(Math.abs(id.qw), 1.0, "a*a^-1.qw");

    var p1 = a.compose(b).transformPoint(0.1, 0.2, 0.3);
    var p2 = a.transformPointVec(b.transformPointVec(new Vec3(0.1, 0.2, 0.3)));
    near(p1.x, p2.x, "compose transformPoint.x");
    near(p1.y, p2.y, "compose transformPoint.y");
    near(p1.z, p2.z, "compose transformPoint.z");

    var v1 = a.transformVector(1.0, 2.0, -0.5);
    var v2 = a.transformVectorVec(new Vec3(1.0, 2.0, -0.5));
    check(v1 == v2, "transformVector == transformVectorVec");

    var planar = Transform3.fromPlanar(1.5, -2.0, 0.75, 0.25);
    near(planar.x, 1.5, "planar.x");
    near(planar.y, -2.0, "planar.y");
    near(planar.z, 0.25, "planar.z");
    near(planar.toYaw(), 0.75, "planar.toYaw");

    var scaled = a.scaled(0.001);
    near(scaled.x, a.x * 0.001, "scaled.x");
    near(scaled.y, a.y * 0.001, "scaled.y");
    near(scaled.z, a.z * 0.001, "scaled.z");
    check(scaled.rotation() == a.rotation(), "scaled preserves rotation");

    var fromParts = Transform3.from(a.translation(), a.rotation());
    check(fromParts == a, "from(translation, rotation) round-trip");
    var fromArr = Transform3.fromArrays(a.positionArray(), a.rotationArray());
    check(fromArr == a, "fromArrays round-trip");

    var buf:Array<Float> = [];
    a.writeTo(buf);
    check(buf.length == 7, "writeTo pushes 7 floats");
    check(Transform3.readFlat(buf, 0) == a, "readFlat matches writeTo");
    var flat = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
    b.writeFlat(flat, 2);
    check(Transform3.readFlat(flat, 2) == b, "readFlat matches writeFlat at offset");

    var m = a.toColumnMajorArray();
    check(m.length == 16, "4x4 column-major length");
    var pt = new Vec3(0.7, -0.4, 1.1);
    var tp = a.transformPointVec(pt);
    near(m[0] * pt.x + m[4] * pt.y + m[8] * pt.z + m[12], tp.x, "4x4*p.x");
    near(m[1] * pt.x + m[5] * pt.y + m[9] * pt.z + m[13], tp.y, "4x4*p.y");
    near(m[2] * pt.x + m[6] * pt.y + m[10] * pt.z + m[14], tp.z, "4x4*p.z");
    near(m[15], 1.0, "4x4 m[15]");

    var checked = Transform3.checked(new Transform3(1.0, 2.0, 3.0, 0.0, 0.0, 0.0, 1.00001));
    near(checked.qw, 1.0, "Transform3.checked normalizes");
    rejects(() -> Transform3.checked(new Transform3(Math.NaN, 0, 0, 0, 0, 0, 1)), "checked rejects NaN");
    rejects(() -> Transform3.checked(new Transform3(0, 0, 0, 0, 0, 0, 2)), "checked rejects non-unit");
  }

  static function testLengthUnit():Void {
    near(LengthUnit.METRES_PER_MM, 0.001, "METRES_PER_MM");
    near(LengthUnit.MM_PER_METRE, 1000.0, "MM_PER_METRE");
    near(LengthUnit.mmToMetres(250.0), 0.25, "mmToMetres");
    near(LengthUnit.metresToMm(0.25), 250.0, "metresToMm");

    near(LengthUnit.metresPerUnit("mm"), 0.001, "mm");
    near(LengthUnit.metresPerUnit("cm"), 0.01, "cm");
    near(LengthUnit.metresPerUnit("m"), 1.0, "m");
    near(LengthUnit.metresPerUnit("in"), 0.0254, "in");
    near(LengthUnit.metresPerUnit("ft"), 0.3048, "ft");
    rejects(() -> LengthUnit.metresPerUnit("feet"), "metresPerUnit rejects feet");

    near(LengthUnit.millimetresPerUnit("mm"), 1.0, "mm->mm");
    near(LengthUnit.millimetresPerUnit("cm"), 10.0, "cm->mm");
    near(LengthUnit.millimetresPerUnit("m"), 1000.0, "m->mm");
    near(LengthUnit.millimetresPerUnit("in"), 25.4, "in->mm");
    near(LengthUnit.millimetresPerUnit("ft"), 304.8, "ft->mm");
    rejects(() -> LengthUnit.millimetresPerUnit("feet"), "millimetresPerUnit rejects feet");

    check(LengthUnit.tryMillimetresPerUnit("ft") == 304.8, "tryMillimetresPerUnit ft");
    check(LengthUnit.tryMillimetresPerUnit("feet") == null, "tryMillimetresPerUnit unknown is null");

    check(LengthUnit.fromScale(0.001) == "mm", "fromScale mm");
    check(LengthUnit.fromScale(0.01) == "cm", "fromScale cm");
    check(LengthUnit.fromScale(1.0) == "m", "fromScale m");
    check(LengthUnit.fromScale(0.0254) == "in", "fromScale in");
    check(LengthUnit.fromScale(0.3048) == "ft", "fromScale ft");
    rejects(() -> LengthUnit.fromScale(0.5), "fromScale rejects unknown");
  }
}
