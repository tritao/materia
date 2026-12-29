import materia.spatial.Degrees;
import materia.spatial.LengthUnit;
import materia.spatial.Metres;
import materia.spatial.Millimetres;
import materia.spatial.Pose2;
import materia.spatial.Quat;
import materia.spatial.Radians;
import materia.spatial.SpatialInference3D;
import materia.spatial.SpatialInference3D.InferenceKind;
import materia.spatial.SpatialInference3D.InferenceLock;
import materia.spatial.SpatialInference3D.SnapFeature;
import materia.spatial.Transform3;
import materia.spatial.Vec2;
import materia.spatial.Vec3;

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

  static function rejects(action:() -> Void, message:String):Void {
    var threw = false;
    try action() catch (_:Exception) threw = true;
    check(threw, message);
  }

  public static function main():Void {
    testVec2();
    testPose2();
    testVec3();
    testQuat();
    testQuatMatrices();
    testTransform3();
    testLengthUnit();
    testScalarUnits();
    testInferencePointSnaps();
    testInferenceAxisLocks();
    testInferenceReferenceLocks();
    testInferencePlaneLocks();
    testInferenceSurfaces();
    testDragFlushHeight();
    println('SpatialKit tests passed ($assertions assertions)');
  }

  static function testVec2():Void {
    final a = Vec2(1.0, 2.0);
    final b = Vec2(4.0, -5.0);
    check(a == Vec2(1.0, 2.0), "Vec2 fieldwise equality");
    check(a != b, "Vec2 inequality");
    check(Vec2.zero() == Vec2(), "Vec2 zero default");

    final sum = a.add(b);
    near(sum.x, 5.0, "Vec2 add.x");
    near(sum.y, -3.0, "Vec2 add.y");

    final diff = a.sub(b);
    near(diff.x, -3.0, "Vec2 sub.x");
    near(diff.y, 7.0, "Vec2 sub.y");

    final scaled = a.scale(3.0);
    near(scaled.x, 3.0, "Vec2 scale.x");
    near(scaled.y, 6.0, "Vec2 scale.y");
    check(a.negate() == Vec2(-1.0, -2.0), "Vec2 negate");

    near(a.dot(b), -6.0, "Vec2 dot");
    near(Vec2.unitX().cross(Vec2.unitY()), 1.0, "Vec2 unitX x unitY");
    near(Vec2.unitY().cross(Vec2.unitX()), -1.0, "Vec2 unitY x unitX");

    near(Vec2(3.0, 4.0).normSquared(), 25.0, "Vec2 normSquared");
    near(Vec2(3.0, 4.0).lengthSquared(), 25.0, "Vec2 lengthSquared");
    near(Vec2(3.0, 4.0).norm(), 5.0, "Vec2 norm");
    near(Vec2(3.0, 4.0).length(), 5.0, "Vec2 length");
    near(Vec2(1.0, 2.0).distanceTo(Vec2(4.0, 6.0)), 5.0, "Vec2 distanceTo");

    final n = Vec2(3.0, 4.0).normalized();
    near(n.x, 0.6, "Vec2 normalized.x");
    near(n.y, 0.8, "Vec2 normalized.y");
    rejects(() -> Vec2.zero().normalized(), "Vec2 zero normalization throws");

    check(Vec2.unitX().perp() == Vec2.unitY(), "Vec2 perp(unitX) == unitY");
    final rot = Vec2.unitX().rotated(Math.PI * 0.5);
    near(rot.x, 0.0, "Vec2 rotated(90).x");
    near(rot.y, 1.0, "Vec2 rotated(90).y");

    final mid = a.lerp(b, 0.5);
    near(mid.x, 2.5, "Vec2 lerp.x");
    near(mid.y, -1.5, "Vec2 lerp.y");

    final arr = a.toArray();
    check(Vec2.fromArray(arr) == a, "Vec2 array round-trip");
    rejects(() -> Vec2.fromArray([1.0]), "Vec2 fromArray length check");
    check(a.isFinite(), "Vec2 isFinite true");
    check(!Vec2(Math.NaN, 0.0).isFinite(), "Vec2 isFinite false");
    rejects(() -> Vec2.checked(Vec2(Math.NaN, 0.0)), "Vec2 checked rejects NaN");
  }

  static function testPose2():Void {
    final id = Pose2.identity();
    check(id == Pose2(), "Pose2 identity default");
    near(Pose2(0.0, 0.0, Math.PI * 3.0).yaw, -Math.PI, "Pose2 wraps 3*pi to -pi");
    near(Pose2.wrapAngle(Math.PI * 2.5), Math.PI * 0.5, "Pose2 wrapAngle 2.5*pi");
    near(Pose2.wrapAngle(-Math.PI * 2.5), -Math.PI * 0.5, "Pose2 wrapAngle -2.5*pi");
    rejects(() -> Pose2(Math.NaN, 0.0, 0.0), "Pose2 rejects NaN x");
    rejects(() -> Pose2(0.0, Math.POSITIVE_INFINITY, 0.0), "Pose2 rejects Inf y");
    rejects(() -> Pose2(0.0, 0.0, Math.NaN), "Pose2 rejects NaN yaw");

    final a = Pose2(1.0, 2.0, Math.PI * 0.5);
    final b = Pose2(1.0, -0.5, 0.3);
    check(Pose2.from(a.translation(), a.yaw) == a, "Pose2 from(translation, yaw)");

    final composed = a.compose(Pose2(1.0, 0.0, 0.0));
    near(composed.x, 1.0, "Pose2 compose.x");
    near(composed.y, 3.0, "Pose2 compose.y");
    near(composed.yaw, Math.PI * 0.5, "Pose2 compose.yaw");

    final roundTrip = composed.relativeTo(a);
    near(roundTrip.x, 1.0, "Pose2 relativeTo.x");
    near(roundTrip.y, 0.0, "Pose2 relativeTo.y");
    near(roundTrip.yaw, 0.0, "Pose2 relativeTo.yaw");

    final inv = a.compose(a.inverse());
    near(inv.x, 0.0, "Pose2 a*a^-1.x");
    near(inv.y, 0.0, "Pose2 a*a^-1.y");
    near(inv.yaw, 0.0, "Pose2 a*a^-1.yaw");

    final relViaInv = a.inverse().compose(b);
    final relDirect = b.relativeTo(a);
    near(relViaInv.x, relDirect.x, "Pose2 inverse*b == b.relativeTo(a) x");
    near(relViaInv.y, relDirect.y, "Pose2 inverse*b == b.relativeTo(a) y");
    near(relViaInv.yaw, relDirect.yaw, "Pose2 inverse*b == b.relativeTo(a) yaw");

    final tp = a.transformPoint(Vec2(2.0, 0.0));
    near(tp.x, 1.0, "Pose2 transformPoint.x");
    near(tp.y, 4.0, "Pose2 transformPoint.y");
    final tv = a.transformVec(Vec2(2.0, 0.0));
    near(tv.x, 0.0, "Pose2 transformVec.x");
    near(tv.y, 2.0, "Pose2 transformVec.y");
    near(Pose2(1.0, 2.0, 0.5).distanceTo(Pose2(4.0, 6.0, -1.0)), 5.0, "Pose2 distanceTo");

    final t3 = a.toTransform3(0.6);
    near(t3.x, a.x, "Pose2 toTransform3.x");
    near(t3.y, a.y, "Pose2 toTransform3.y");
    near(t3.z, 0.6, "Pose2 toTransform3.z");
    near(t3.toYaw(), a.yaw, "Pose2 toTransform3.yaw");
    final back = Pose2.fromTransform3(t3);
    near(back.x, a.x, "Pose2 fromTransform3.x");
    near(back.y, a.y, "Pose2 fromTransform3.y");
    near(back.yaw, a.yaw, "Pose2 fromTransform3.yaw");

    final straight = Pose2().integrateDisplacement(2.0, 0.0);
    near(straight.x, 2.0, "Pose2 straight.x");
    near(straight.y, 0.0, "Pose2 straight.y");
    final arc = Pose2().integrateDisplacement(Math.PI * 0.5, Math.PI * 0.5);
    near(arc.x, 1.0, "Pose2 arc.x");
    near(arc.y, 1.0, "Pose2 arc.y");
    near(arc.yaw, Math.PI * 0.5, "Pose2 arc.yaw");
    final strafe = Pose2(0.0, 0.0, Math.PI * 0.5).integrateDisplacement(0.0, 0.0, 1.0);
    near(strafe.x, -1.0, "Pose2 strafe.x");
    near(strafe.y, 0.0, "Pose2 strafe.y");
    rejects(() -> id.integrateDisplacement(Math.NaN, 0.0), "Pose2 integrateDisplacement rejects NaN");
  }

  static function testVec3():Void {
    final a = Vec3(1.0, 2.0, 3.0);
    final b = Vec3(4.0, -5.0, 6.0);
    check(a == Vec3(1.0, 2.0, 3.0), "Vec3 fieldwise equality");
    check(a != b, "Vec3 inequality");
    check(Vec3.zero() == Vec3(), "Vec3 zero default");

    final sum = a.add(b);
    near(sum.x, 5.0, "add.x");
    near(sum.y, -3.0, "add.y");
    near(sum.z, 9.0, "add.z");

    final diff = a.sub(b);
    near(diff.x, -3.0, "sub.x");
    near(diff.y, 7.0, "sub.y");
    near(diff.z, -3.0, "sub.z");

    near(a.dot(b), 12.0, "dot");
    final c = Vec3.unitX().cross(Vec3.unitY());
    check(c == Vec3.unitZ(), "unitX x unitY == unitZ");

    near(Vec3(3.0, 4.0, 0.0).length(), 5.0, "length");
    near(Vec3(3.0, 4.0, 0.0).norm(), 5.0, "norm");
    near(Vec3(1.0, 2.0, 3.0).distanceTo(Vec3(4.0, 6.0, 3.0)), 5.0, "distanceTo");

    final n = Vec3(0.0, 3.0, 4.0).normalized();
    near(n.y, 0.6, "normalized.y");
    near(n.z, 0.8, "normalized.z");
    rejects(() -> Vec3.zero().normalized(), "zero vector normalization throws");

    final mid = a.lerp(b, 0.5);
    near(mid.x, 2.5, "lerp.x");
    near(mid.y, -1.5, "lerp.y");
    near(mid.z, 4.5, "lerp.z");

    final arr = a.toArray();
    check(Vec3.fromArray(arr) == a, "Vec3 array round-trip");
    rejects(() -> Vec3.fromArray([1.0, 2.0]), "fromArray length check");
    rejects(() -> Vec3.checked(Vec3(Math.NaN, 0.0, 0.0)), "checked rejects NaN");
  }

  static function testQuat():Void {
    final id = Quat.identity();
    check(id == Quat(), "Quat identity default");

    final qz = Quat.fromAxisAngle(Vec3.unitZ(), Math.PI * 0.5);
    final rotated = qz.rotate(Vec3.unitX());
    near(rotated.x, 0.0, "rotZ(90).x");
    near(rotated.y, 1.0, "rotZ(90).y");
    near(rotated.z, 0.0, "rotZ(90).z");
    near(qz.toYaw(), Math.PI * 0.5, "toYaw");

    final prod = qz.multiply(qz.conjugate());
    near(prod.x, 0.0, "q * conj.x");
    near(prod.y, 0.0, "q * conj.y");
    near(prod.z, 0.0, "q * conj.z");
    near(prod.w, 1.0, "q * conj.w");

    final half = id.slerp(qz, 0.5);
    near(half.angularDistance(id), Math.PI * 0.25, "slerp half angle", 1e-6);
    near(half.angularDistance(qz), Math.PI * 0.25, "slerp half angle to end", 1e-6);

    final rpy = Quat.fromRollPitchYaw(0.2, -0.3, 0.7);
    final back = rpy.toRollPitchYaw();
    near(back.roll, 0.2, "rpy roll", 1e-7);
    near(back.pitch, -0.3, "rpy pitch", 1e-7);
    near(back.yaw, 0.7, "rpy yaw", 1e-7);

    // Near-zero angular distance stays accurate despite unit-norm floating-point roundoff.
    final rounded = Quat(0.1, 0.2, 0.3, Math.sqrt(0.86) * (1.0 - 1e-15));
    near(rounded.angularDistance(rounded), 0.0, "angularDistance self roundoff", 1e-12);
    near(rpy.multiply(rpy.conjugate()).angularDistance(id), 0.0, "angularDistance product roundoff", 1e-12);

    final checked = Quat.checked(Quat(0.0, 0.0, 0.0, 1.00001));
    near(checked.w, 1.0, "checked normalizes");
    rejects(() -> Quat.checked(Quat(0.0, 0.0, 0.0, 2.0)), "checked rejects non-unit");
    rejects(() -> Quat(0.0, 0.0, 0.0, 0.0).normalized(), "normalized rejects zero");
  }

  static function testQuatMatrices():Void {
    // Cover all four Shepperd branches: trace > 0, r00 max (180 about X), r11 max (180 about Y), r22 max (180 about Z)
    final samples = [
      Quat.identity(),
      Quat.fromAxisAngle(Vec3(1.0, 2.0, -3.0), 0.7),
      Quat.fromAxisAngle(Vec3.unitX(), Math.PI),
      Quat.fromAxisAngle(Vec3.unitY(), Math.PI),
      Quat.fromAxisAngle(Vec3.unitZ(), Math.PI),
      Quat.fromAxisAngle(Vec3(0.2, 0.9, -0.3), 2.5)
    ];
    for (q in samples) {
      final rm = q.toRowMajorMatrix();
      final cm = q.toColumnMajorMatrix();
      for (r in 0...3) {
        for (c in 0...3) {
          near(rm[r * 3 + c], cm[c * 3 + r], 'row vs col transpose ($r,$c)');
        }
      }
      final fromRm = Quat.fromRowMajorMatrix(rm);
      final fromCm = Quat.fromColumnMajorMatrix(cm);
      near(q.angularDistance(fromRm), 0.0, "row-major round-trip", 1e-6);
      near(q.angularDistance(fromCm), 0.0, "col-major round-trip", 1e-6);

      // Verify matrix action matches quaternion rotation on a test vector.
      final v = Vec3(0.4, -1.2, 0.7);
      final qv = q.rotate(v);
      near(rm[0] * v.x + rm[1] * v.y + rm[2] * v.z, qv.x, "rm*v.x", 1e-9);
      near(rm[3] * v.x + rm[4] * v.y + rm[5] * v.z, qv.y, "rm*v.y", 1e-9);
      near(rm[6] * v.x + rm[7] * v.y + rm[8] * v.z, qv.z, "rm*v.z", 1e-9);
      near(cm[0] * v.x + cm[3] * v.y + cm[6] * v.z, qv.x, "cm*v.x", 1e-9);
      near(cm[1] * v.x + cm[4] * v.y + cm[7] * v.z, qv.y, "cm*v.y", 1e-9);
      near(cm[2] * v.x + cm[5] * v.y + cm[8] * v.z, qv.z, "cm*v.z", 1e-9);
    }
  }

  static function testTransform3():Void {
    final a = Transform3.fromTranslation(0.3, -1.2, 2.0).compose(Transform3.axisAngle(0.0, 0.6, 0.8, 0.9));
    final b = Transform3.fromTranslation(-0.5, 0.25, 1.0).compose(Transform3.axisAngle(1.0, 0.0, 0.0, -1.3));
    final id = a.compose(a.inverse());
    near(id.x, 0.0, "a*a^-1.x");
    near(id.y, 0.0, "a*a^-1.y");
    near(id.z, 0.0, "a*a^-1.z");
    near(Math.abs(id.qw), 1.0, "a*a^-1.qw");

    final p1 = a.compose(b).transformPoint(0.1, 0.2, 0.3);
    final p2 = a.transformPointVec(b.transformPointVec(Vec3(0.1, 0.2, 0.3)));
    near(p1.x, p2.x, "compose transformPoint.x");
    near(p1.y, p2.y, "compose transformPoint.y");
    near(p1.z, p2.z, "compose transformPoint.z");

    final v1 = a.transformVector(1.0, 2.0, -0.5);
    final v2 = a.transformVectorVec(Vec3(1.0, 2.0, -0.5));
    check(v1 == v2, "transformVector == transformVectorVec");

    final planar = Transform3.fromPlanar(1.5, -2.0, 0.75, 0.25);
    near(planar.x, 1.5, "planar.x");
    near(planar.y, -2.0, "planar.y");
    near(planar.z, 0.25, "planar.z");
    near(planar.toYaw(), 0.75, "planar.toYaw");

    final scaled = a.scaled(0.001);
    near(scaled.x, a.x * 0.001, "scaled.x");
    near(scaled.y, a.y * 0.001, "scaled.y");
    near(scaled.z, a.z * 0.001, "scaled.z");
    check(scaled.rotation() == a.rotation(), "scaled preserves rotation");

    final fromParts = Transform3.from(a.translation(), a.rotation());
    check(fromParts == a, "from(translation, rotation) round-trip");
    final fromArr = Transform3.fromArrays(a.positionArray(), a.rotationArray());
    check(fromArr == a, "fromArrays round-trip");

    final buf:Array<Float> = [];
    a.writeTo(buf);
    check(buf.length == 7, "writeTo pushes 7 floats");
    check(Transform3.readFlat(buf, 0) == a, "readFlat matches writeTo");
    final flat = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
    b.writeFlat(flat, 2);
    check(Transform3.readFlat(flat, 2) == b, "readFlat matches writeFlat at offset");

    final m = a.toColumnMajorArray();
    check(m.length == 16, "4x4 column-major length");
    final pt = Vec3(0.7, -0.4, 1.1);
    final tp = a.transformPointVec(pt);
    near(m[0] * pt.x + m[4] * pt.y + m[8] * pt.z + m[12], tp.x, "4x4*p.x");
    near(m[1] * pt.x + m[5] * pt.y + m[9] * pt.z + m[13], tp.y, "4x4*p.y");
    near(m[2] * pt.x + m[6] * pt.y + m[10] * pt.z + m[14], tp.z, "4x4*p.z");
    near(m[15], 1.0, "4x4 m[15]");

    final checked = Transform3.checked(Transform3(1.0, 2.0, 3.0, 0.0, 0.0, 0.0, 1.00001));
    near(checked.qw, 1.0, "Transform3.checked normalizes");
    rejects(() -> Transform3.checked(Transform3(Math.NaN, 0, 0, 0, 0, 0, 1)), "checked rejects NaN");
    rejects(() -> Transform3.checked(Transform3(0, 0, 0, 0, 0, 0, 2)), "checked rejects non-unit");

    testTransform3Extended();
  }

  static function testTransform3Extended():Void {
    // Quat.canonical and Quat.fromCheckedRowMajorMatrix
    final negQ = Quat(-0.0, -0.0, -Math.sin(0.3), -Math.cos(0.3));
    final canon = negQ.canonical();
    check(canon.w >= 0.0, "canonical w >= 0");
    near(canon.angularDistance(negQ), 0.0, "canonical preserves rotation");
    rejects(() -> Quat.fromCheckedRowMajorMatrix([1, 0, 0, 0, -1, 0, 0, 0, 1]), "rejects reflection det=-1");
    rejects(() -> Quat.fromCheckedRowMajorMatrix([2, 0, 0, 0, 1, 0, 0, 0, 1]), "rejects scaled matrix");
    rejects(() -> Quat.fromCheckedRowMajorMatrix([Math.NaN, 0, 0, 0, 1, 0, 0, 0, 1]), "rejects NaN matrix");

    // Euler Z-Y-X degree conversions & gimbal lock
    final idEuler = Transform3.identity().toEulerDeg();
    check(idEuler.yaw == 0.0 && idEuler.pitch == 0.0 && idEuler.roll == 0.0, "identity toEulerDeg");
    final eulerCases:Array<{yaw:Float, pitch:Float, roll:Float}> = [
      {yaw: 0.0, pitch: 0.0, roll: 0.0},
      {yaw: 90.0, pitch: 0.0, roll: 0.0},
      {yaw: -90.0, pitch: 0.0, roll: 0.0},
      {yaw: 180.0, pitch: 0.0, roll: 0.0},
      {yaw: 0.0, pitch: 45.0, roll: 0.0},
      {yaw: 0.0, pitch: -45.0, roll: 0.0},
      {yaw: 0.0, pitch: 0.0, roll: 90.0},
      {yaw: 35.0, pitch: -20.0, roll: 50.0},
      {yaw: -120.0, pitch: 65.0, roll: -15.0},
      {yaw: -175.0, pitch: 89.0, roll: -179.0}
    ];
    for (c in eulerCases) {
      final t = Transform3.fromEulerDeg(12.5, -34.0, 56.75, c.yaw, c.pitch, c.roll);
      final e = t.toEulerDeg();
      near(e.yaw, c.yaw, "euler yaw", 1e-6);
      near(e.pitch, c.pitch, "euler pitch", 1e-6);
      near(e.roll, c.roll, "euler roll", 1e-6);
      final rt = Transform3.fromEulerDeg(t.x, t.y, t.z, e.yaw, e.pitch, e.roll);
      check(t.closeTo(rt, 1e-9, 1e-9), "euler round-trip");
    }
    for (c in [
      {yaw: 35.0, pitch: 90.0, roll: -25.0},
      {yaw: -130.0, pitch: 90.0, roll: 80.0},
      {yaw: 35.0, pitch: -90.0, roll: 25.0},
      {yaw: 130.0, pitch: -90.0, roll: -80.0}
    ]) {
      final t = Transform3.fromEulerDeg(-10.0, 20.0, 30.0, c.yaw, c.pitch, c.roll);
      final e = t.toEulerDeg();
      near(e.pitch, c.pitch, "gimbal pitch", 1e-6);
      near(e.roll, 0.0, "gimbal roll zero");
      final rt = Transform3.fromEulerDeg(t.x, t.y, t.z, e.yaw, e.pitch, e.roll);
      check(t.closeTo(rt, 1e-9, 1e-9), "gimbal round-trip");
    }

    // fromAxisAngleDeg & rotationAroundAxisDeg
    final pivot = Vec3(25.0, -40.0, 15.0);
    final rot73 = Transform3.rotationAroundAxisDeg(pivot, Vec3(2.0, -4.0, 4.0), 73.0);
    check(rot73.isValid(), "rot73 valid");
    final fixedPivot = rot73.transformPointVec(pivot);
    near(fixedPivot.x, pivot.x, "pivot.x");
    near(fixedPivot.y, pivot.y, "pivot.y");
    near(fixedPivot.z, pivot.z, "pivot.z");
    final rot90 = Transform3.rotationAroundAxisDeg(Vec3(10.0, 0.0, 0.0), Vec3.unitZ(), 90.0);
    final pt90 = rot90.transformPoint(20.0, 0.0, 5.0);
    near(pt90.x, 10.0, "rot90 pt.x");
    near(pt90.y, 10.0, "rot90 pt.y");
    near(pt90.z, 5.0, "rot90 pt.z");
    check(Transform3.rotationAroundAxisDeg(pivot, Vec3.zero(), 45.0).closeTo(Transform3.identity()),
      "zero axis -> identity");
    check(Transform3.fromAxisAngleDeg(Vec3.unitZ(), 0.0).closeTo(Transform3.identity()), "zero angle -> identity");
    final aaDeg = Transform3.fromAxisAngleDeg(Vec3.unitZ(), 90.0);
    near(aaDeg.basisX().y, 1.0, "fromAxisAngleDeg 90 basisX.y");

    // fromBasis, basisX/Y/Z, fromRowMajorMatrix/toRowMajorMatrix, fromFlat12/toFlat12
    final sample = Transform3.fromEulerDeg(10.0, -20.0, 30.0, 40.0, -15.0, 70.0);
    final rebuiltBasis = Transform3.fromBasis(sample.translation(), sample.basisX(), sample.basisY(), sample.basisZ());
    check(sample.closeTo(rebuiltBasis, 1e-9, 1e-9), "fromBasis round-trip");
    final rm = sample.toRowMajorMatrix();
    final rebuiltRm = Transform3.fromRowMajorMatrix(sample.x, sample.y, sample.z, rm);
    check(sample.closeTo(rebuiltRm, 1e-9, 1e-9), "fromRowMajorMatrix round-trip");
    final flat12 = sample.toFlat12();
    check(flat12.length == 12, "toFlat12 length");
    check(sample.closeTo(Transform3.fromFlat12(flat12), 1e-9, 1e-9), "fromFlat12 round-trip");
    final padded12 = [0.0, 0.0].concat(flat12);
    check(sample.closeTo(Transform3.fromFlat12(padded12, 2), 1e-9, 1e-9), "fromFlat12 with offset");
    rejects(() -> Transform3.fromFlat12([1.0, 2.0]), "fromFlat12 rejects short array");

    // fromAxisY and fromAxisZ
    final alongZ = Transform3.fromAxisY(Vec3(1.0, 2.0, 3.0), Vec3(0.0, 0.0, 2.0));
    near(alongZ.basisY().x, 0.0, "fromAxisY +Z.x");
    near(alongZ.basisY().y, 0.0, "fromAxisY +Z.y");
    near(alongZ.basisY().z, 1.0, "fromAxisY +Z.z");
    final alongNegY = Transform3.fromAxisY(Vec3.zero(), Vec3(0.0, -1.0, 0.0));
    near(alongNegY.basisY().y, -1.0, "fromAxisY -Y");
    rejects(() -> Transform3.fromAxisY(Vec3.zero(), Vec3.zero()), "fromAxisY rejects zero dir");
    for (dir in [Vec3(0.0, 0.0, 1.0), Vec3(0.0, 0.0, -1.0), Vec3(1.0, 2.0, 3.0)]) {
      final fz = Transform3.fromAxisZ(Vec3(4.0, 5.0, 6.0), dir);
      final n = dir.normalized();
      near(fz.basisZ().x, n.x, "fromAxisZ.x");
      near(fz.basisZ().y, n.y, "fromAxisZ.y");
      near(fz.basisZ().z, n.z, "fromAxisZ.z");
      near(fz.basisX().cross(fz.basisY()).dot(fz.basisZ()), 1.0, "fromAxisZ right-handed");
    }

    // translated, withTranslation, positionError, rotationErrorRad, closeTo, isValid
    final shifted = sample.translated(3.0, 4.0, 0.0);
    near(sample.positionError(shifted), 5.0, "positionError 3-4-5");
    near(sample.rotationErrorRad(shifted), 0.0, "rotationErrorRad shifted", 1e-9);
    final moved = sample.withTranslation(0.0, 0.0, 0.0);
    near(moved.x, 0.0, "withTranslation.x");
    near(sample.rotationErrorRad(moved), 0.0, "withTranslation preserves rotation", 1e-9);
    final turned60 = sample.compose(Transform3.fromAxisAngleDeg(Vec3(1.0, 2.0, -2.0), 60.0));
    near(sample.rotationErrorRad(turned60), Math.PI / 3.0, "rotationErrorRad 60 deg", 1e-9);
    check(sample.closeTo(shifted, 5.0, 1e-6), "closeTo within tol");
    check(!sample.closeTo(shifted, 4.0, 1e-6), "closeTo outside posTol");
    check(!sample.closeTo(turned60, 1e-6, 0.5), "closeTo outside rotTol");
    check(sample.isValid(), "isValid true");
    check(!Transform3(Math.NaN, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0).isValid(), "isValid NaN false");
    check(!Transform3(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 2.0).isValid(), "isValid non-unit false");

    // composeFlat, rotateFlat, rotateInverseFlat (including aliasing)
    final b = Transform3.fromEulerDeg(-5.0, 7.0, 2.0, -60.0, 25.0, -35.0);
    final flatBuf = [for (_ in 0...21) 0.0];
    sample.writeFlat(flatBuf, 0);
    b.writeFlat(flatBuf, 7);
    Transform3.composeFlat(flatBuf, 0, flatBuf, 7, flatBuf, 14);
    final expectedComp = sample.compose(b);
    check(Transform3.readFlat(flatBuf, 14).closeTo(expectedComp, 1e-12, 1e-12), "composeFlat matches compose");
    // Aliasing out == a
    Transform3.composeFlat(flatBuf, 0, flatBuf, 7, flatBuf, 0);
    check(Transform3.readFlat(flatBuf, 0).closeTo(expectedComp, 1e-12, 1e-12), "composeFlat aliasing out==a");

    sample.writeFlat(flatBuf, 0);
    final vOut = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
    Transform3.rotateFlat(flatBuf, 0, 1.5, -2.0, 3.5, vOut, 0);
    final expectedV = sample.transformVector(1.5, -2.0, 3.5);
    near(vOut[0], expectedV.x, "rotateFlat.x");
    near(vOut[1], expectedV.y, "rotateFlat.y");
    near(vOut[2], expectedV.z, "rotateFlat.z");
    Transform3.rotateInverseFlat(flatBuf, 0, vOut[0], vOut[1], vOut[2], vOut, 3);
    near(vOut[3], 1.5, "rotateInverseFlat round-trip.x");
    near(vOut[4], -2.0, "rotateInverseFlat round-trip.y");
    near(vOut[5], 3.5, "rotateInverseFlat round-trip.z");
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

  static function testScalarUnits():Void {
    // Metres <-> Millimetres conversions and arithmetic
    final m1 = Metres.of(1.25);
    final m2 = Metres.of(0.75);
    near(m1.value, 1.25, "Metres.value");
    near(Metres.zero().value, 0.0, "Metres.zero");
    near(m1.toMillimetres().value, 1250.0, "Metres.toMillimetres");
    near(m1.toMillimetres().toMetres().value, 1.25, "Metres round-trip");
    near((m1 + m2).value, 2.0, "Metres add");
    near((m1 - m2).value, 0.5, "Metres sub");
    near((-m1).value, -1.25, "Metres negate");
    near((-m1).abs().value, 1.25, "Metres abs");
    near((m1 * 2.0).value, 2.5, "Metres * Float");
    near((2.0 * m1).value, 2.5, "Float * Metres");
    near((m1 / 2.5).value, 0.5, "Metres / Float");
    near(m1 / m2, 1.25 / 0.75, "Metres / Metres ratio");
    check(m2 < m1, "Metres <");
    check(m2 <= m1 && m1 <= Metres.of(1.25), "Metres <=");
    check(m1 > m2, "Metres >");
    check(m1 >= m2 && m1 >= Metres.of(1.25), "Metres >=");
    check(m1 == Metres.of(1.25), "Metres ==");
    check(m1 != m2, "Metres !=");
    check(m1.isFinite(), "Metres.isFinite true");
    check(!Metres.of(Math.NaN).isFinite(), "Metres.isFinite false");
    near(Metres.checked(3.5).value, 3.5, "Metres.checked finite");
    rejects(() -> Metres.checked(Math.NaN), "Metres.checked rejects NaN");
    rejects(() -> Metres.checked(Math.POSITIVE_INFINITY), "Metres.checked rejects Inf");

    final mm1 = Millimetres.of(250.0);
    final mm2 = Millimetres.of(50.0);
    near(mm1.value, 250.0, "Millimetres.value");
    near(Millimetres.zero().value, 0.0, "Millimetres.zero");
    near(mm1.toMetres().value, 0.25, "Millimetres.toMetres");
    near(mm1.toMetres().toMillimetres().value, 250.0, "Millimetres round-trip");
    near((mm1 + mm2).value, 300.0, "Millimetres add");
    near((mm1 - mm2).value, 200.0, "Millimetres sub");
    near((-mm1).value, -250.0, "Millimetres negate");
    near((-mm1).abs().value, 250.0, "Millimetres abs");
    near((mm1 * 0.5).value, 125.0, "Millimetres * Float");
    near((0.5 * mm1).value, 125.0, "Float * Millimetres");
    near((mm1 / 5.0).value, 50.0, "Millimetres / Float");
    near(mm1 / mm2, 5.0, "Millimetres / Millimetres ratio");
    check(mm2 < mm1 && mm2 <= mm1 && mm1 > mm2 && mm1 >= mm2, "Millimetres ordering");
    check(mm1 == Millimetres.of(250.0) && mm1 != mm2, "Millimetres equality");
    check(mm1.isFinite() && !Millimetres.of(Math.NEGATIVE_INFINITY).isFinite(), "Millimetres.isFinite");
    near(Millimetres.checked(10.0).value, 10.0, "Millimetres.checked finite");
    rejects(() -> Millimetres.checked(Math.NaN), "Millimetres.checked rejects NaN");

    // Radians <-> Degrees conversions and arithmetic
    final deg1 = Degrees.of(90.0);
    final deg2 = Degrees.of(45.0);
    near(deg1.value, 90.0, "Degrees.value");
    near(Degrees.zero().value, 0.0, "Degrees.zero");
    near(deg1.toRadians().value, Math.PI * 0.5, "Degrees.toRadians");
    near(deg1.toRadians().toDegrees().value, 90.0, "Degrees round-trip");
    near((deg1 + deg2).value, 135.0, "Degrees add");
    near((deg1 - deg2).value, 45.0, "Degrees sub");
    near((-deg1).value, -90.0, "Degrees negate");
    near((-deg1).abs().value, 90.0, "Degrees abs");
    near((deg1 * 2.0).value, 180.0, "Degrees * Float");
    near((2.0 * deg1).value, 180.0, "Float * Degrees");
    near((deg1 / 3.0).value, 30.0, "Degrees / Float");
    near(deg1 / deg2, 2.0, "Degrees / Degrees ratio");
    check(deg2 < deg1 && deg2 <= deg1 && deg1 > deg2 && deg1 >= deg2, "Degrees ordering");
    check(deg1 == Degrees.of(90.0) && deg1 != deg2, "Degrees equality");
    check(deg1.isFinite() && !Degrees.of(Math.NaN).isFinite(), "Degrees.isFinite");
    near(Degrees.checked(180.0).value, 180.0, "Degrees.checked finite");
    rejects(() -> Degrees.checked(Math.POSITIVE_INFINITY), "Degrees.checked rejects Inf");

    final rad1 = Radians.of(Math.PI);
    final rad2 = Radians.of(Math.PI * 0.5);
    near(rad1.value, Math.PI, "Radians.value");
    near(Radians.zero().value, 0.0, "Radians.zero");
    near(rad1.toDegrees().value, 180.0, "Radians.toDegrees");
    near(rad1.toDegrees().toRadians().value, Math.PI, "Radians round-trip");
    near((rad1 + rad2).value, Math.PI * 1.5, "Radians add");
    near((rad1 - rad2).value, Math.PI * 0.5, "Radians sub");
    near((-rad1).value, -Math.PI, "Radians negate");
    near((-rad1).abs().value, Math.PI, "Radians abs");
    near((rad2 * 2.0).value, Math.PI, "Radians * Float");
    near((2.0 * rad2).value, Math.PI, "Float * Radians");
    near((rad1 / 2.0).value, Math.PI * 0.5, "Radians / Float");
    near(rad1 / rad2, 2.0, "Radians / Radians ratio");
    check(rad2 < rad1 && rad2 <= rad1 && rad1 > rad2 && rad1 >= rad2, "Radians ordering");
    check(rad1 == Radians.of(Math.PI) && rad1 != rad2, "Radians equality");
    check(rad1.isFinite() && !Radians.of(Math.NaN).isFinite(), "Radians.isFinite");
    near(Radians.checked(0.5).value, 0.5, "Radians.checked finite");
    rejects(() -> Radians.checked(Math.NaN), "Radians.checked rejects NaN");
  }

  static function nearVec(actual:Null<Vec3>, expected:Vec3, message:String, eps:Float = 1e-9):Void {
    assertions++;
    if (actual == null) throw '$message: expected $expected, got null';
    if (actual.distanceTo(expected) > eps) throw '$message: expected $expected, got $actual';
  }

  static final down = Vec3(0.0, 0.0, -1.0);

  static function testInferencePointSnaps():Void {
    final features:Array<SnapFeature> = [
      Vertex(Vec3(1.0, 1.0, 0.0)),
      EdgeMidpoint(Vec3(3.0, 1.0, 0.0), Vec3(2.0, 1.0, 0.0), Vec3(4.0, 1.0, 0.0)),
      ArcCenter(Vec3(6.0, 1.0, 2.0), Vec3.unitZ(), 1.5),
      EdgeSegment(Vec3(2.0, 1.0, 0.0), Vec3(4.0, 1.0, 0.0))
    ];
    final vertex = SpatialInference3D.resolvePoint(Vec3(1.02, 1.0, 10.0), Vec3(0.0, 0.0, -2.0), null, None, features,
      0.05);
    check(vertex.kind == InferenceKind.Vertex, "vertex within tolerance snaps exactly");
    nearVec(vertex.point, Vec3(1.0, 1.0, 0.0), "vertex point");
    check(vertex.label == "Endpoint" && vertex.colorHex == SpatialInference3D.COLOR_CYAN, "vertex cue");

    final mid = SpatialInference3D.resolvePoint(Vec3(3.03, 1.0, 10.0), down, Vec3(1.0, 1.0, 0.0), None, features,
      0.05);
    check(mid.kind == Midpoint && mid.label == "Midpoint", "midpoint beats axis and on-edge inference");
    nearVec(mid.point, Vec3(3.0, 1.0, 0.0), "midpoint point");

    final center = SpatialInference3D.resolvePoint(Vec3(6.0, 1.04, 10.0), down, null, None, features, 0.05);
    check(center.kind == ArcCenter && center.colorHex == SpatialInference3D.COLOR_CYAN, "arc center snap");
    nearVec(center.point, Vec3(6.0, 1.0, 2.0), "arc center point");

    final tie:Array<SnapFeature> = [
      EdgeMidpoint(Vec3(0.0, 0.0, 0.0), Vec3(-1.0, 0.0, 0.0), Vec3(1.0, 0.0, 0.0)),
      Vertex(Vec3(0.0, 0.0, 0.0))
    ];
    check(SpatialInference3D.resolvePoint(Vec3(0.0, 0.0, 5.0), down, null, None, tie, 0.1).kind == InferenceKind.Vertex,
      "coincident vertex outranks midpoint");

    final outside = SpatialInference3D.resolvePoint(Vec3(1.2, 1.0, 10.0), down, null, None, features, 0.05);
    check(outside.kind == Free, "features beyond tolerance are ignored");
    nearVec(outside.point, Vec3(1.2, 1.0, 0.0), "free point without anchor lands on the ground plane");
  }

  static function testInferenceAxisLocks():Void {
    final anchor = Vec3(0.0, 0.0, 0.0);
    final red = SpatialInference3D.resolvePoint(Vec3(5.0, 0.02, 10.0), down, anchor, None, [], 0.05);
    check(red.kind == AxisX && red.label == "On Red Axis" && red.colorHex == 0xE04F5F, "red axis inference");
    nearVec(red.point, Vec3(5.0, 0.0, 0.0), "red axis point");
    nearVec(red.guideStart, anchor, "axis guide starts at anchor");
    nearVec(red.guideEnd, red.point, "axis guide ends at point");

    final green = SpatialInference3D.resolvePoint(Vec3(-0.03, -4.0, 10.0), down, anchor, None, [], 0.05);
    check(green.kind == AxisY && green.colorHex == 0x3FB950, "green axis inference");
    nearVec(green.point, Vec3(0.0, -4.0, 0.0), "green axis point");

    final blue = SpatialInference3D.resolvePoint(Vec3(-10.0, 0.01, 3.0), Vec3.unitX(), anchor, None, [], 0.05);
    check(blue.kind == AxisZ && blue.label == "On Blue Axis" && blue.colorHex == 0x388BFD, "blue axis inference");
    nearVec(blue.point, Vec3(0.0, 0.0, 3.0), "blue axis point");

    final from = Vec3(1.0, 2.0, 3.0);
    final ray = Vec3(11.0, 2.0, 7.0);
    final left = Vec3(-1.0, 0.0, 0.0);
    final locked = SpatialInference3D.resolvePoint(ray, left, from, WorldAxis(2), [], 0.05);
    check(locked.kind == AxisZ, "world-axis lock keeps the blue axis");
    nearVec(locked.point, Vec3(1.0, 2.0, 7.0), "locked point is closest approach on the axis");

    final otherBody:Array<SnapFeature> = [Vertex(Vec3(-20.0, 2.0, 9.5))];
    final flush = SpatialInference3D.resolvePoint(Vec3(11.0, 2.0, 9.5), left, from, WorldAxis(2), otherBody, 0.05);
    check(flush.kind == FlushHeight && flush.label == "Flush" && flush.colorHex == 0xF59E0B,
      "locked axis snaps flush to another body's vertex");
    nearVec(flush.point, Vec3(1.0, 2.0, 9.5), "flush point stays on the locked axis");
    nearVec(flush.guideEnd, Vec3(-20.0, 2.0, 9.5), "flush guide ends at the hovered vertex");

    final local = SpatialInference3D.resolvePoint(Vec3(3.0, 0.0, 10.0), down, null,
      LocalAxis(Vec3(0.0, 0.0, 0.0), Vec3(2.0, 2.0, 0.0), "blue"), [], 0.05);
    check(local.kind == LocalAxis && local.colorHex == SpatialInference3D.COLOR_BLUE_Z, "local axis lock uses its tag");
    nearVec(local.point, Vec3(1.5, 1.5, 0.0), "local axis closest point");
    check(SpatialInference3D.colorForTag("#112233") == 0x112233, "hex color tag");
    check(SpatialInference3D.colorForTag("bogus") == SpatialInference3D.COLOR_MAGENTA, "unknown tag falls back");
    rejects(() -> SpatialInference3D.worldAxis(3), "world axis index is validated");
  }

  static function testInferenceReferenceLocks():Void {
    final diagonal:Array<SnapFeature> = [EdgeSegment(Vec3(0.0, 0.0, 0.0), Vec3(1.0, 1.0, 0.0))];
    final anchor = Vec3(5.0, 0.0, 0.0);
    final parallel = SpatialInference3D.resolvePoint(Vec3(7.0, 2.01, 10.0), down, anchor, None, diagonal, 0.05);
    check(parallel.kind == Parallel && parallel.label == "Parallel" && parallel.colorHex == 0xD946EF,
      "magenta parallel inference to a reference edge");
    nearVec(parallel.point, Vec3(7.005, 2.005, 0.0), "parallel point", 1e-6);
    nearVec(parallel.guideStart, Vec3(0.5, 0.5, 0.0), "parallel guide starts at the reference edge");

    final perpendicular = SpatialInference3D.resolvePoint(Vec3(4.0, 1.01, 10.0), down, anchor, None, diagonal, 0.05);
    check(perpendicular.kind == Perpendicular && perpendicular.colorHex == 0xD946EF, "magenta perpendicular inference");
    nearVec(perpendicular.guideStart, Vec3(2.5, 2.5, 0.0), "perpendicular guide starts at the foot");

    final lockedParallel = SpatialInference3D.resolvePoint(Vec3(3.0, 3.5, 10.0), down, Vec3.zero(),
      ParallelTo(Vec3(1.0, 1.0, 0.0)), [], 0.05);
    check(lockedParallel.kind == Parallel, "parallel lock holds beyond tolerance");
    nearVec(lockedParallel.point, Vec3(3.25, 3.25, 0.0), "parallel lock point");

    final lockedPerp = SpatialInference3D.resolvePoint(Vec3(3.0, 4.0, 10.0), down, Vec3(0.0, 0.0, 2.0),
      PerpendicularTo(Vec3.unitZ()), [], 0.05);
    check(lockedPerp.kind == Perpendicular, "perpendicular lock is a plane through the anchor");
    nearVec(lockedPerp.point, Vec3(3.0, 4.0, 2.0), "perpendicular lock point");
  }

  static function testInferencePlaneLocks():Void {
    final plane = OnPlane(Vec3(0.0, 0.0, 5.0), Vec3(0.0, 0.0, 3.0));
    final oblique = Vec3(1.0, 0.0, -1.0);
    final onPlane = SpatialInference3D.resolvePoint(Vec3(0.0, 4.0, 10.0), oblique, null, plane, [], 0.05);
    check(onPlane.kind == OnFace && onPlane.label == "On Plane", "shift plane lock");
    nearVec(onPlane.point, Vec3(5.0, 4.0, 5.0), "shift plane lock point");

    final below:Array<SnapFeature> = [Vertex(Vec3(1.0, 1.0, 0.0))];
    final projected = SpatialInference3D.resolvePoint(Vec3(1.0, 1.0, 10.0), down, null, plane, below, 0.05);
    check(projected.kind == FlushHeight, "off-plane vertex projects flush onto the locked plane");
    nearVec(projected.point, Vec3(1.0, 1.0, 5.0), "projected plane point");
    nearVec(projected.guideEnd, Vec3(1.0, 1.0, 0.0), "projection guide ends at the vertex");

    final inPlaneAxis = SpatialInference3D.resolvePoint(Vec3(6.0, 1.02, 10.0), down, Vec3(0.0, 1.0, 5.0), plane, [],
      0.05);
    check(inPlaneAxis.kind == AxisX, "plane lock still infers in-plane world axes");
    nearVec(inPlaneAxis.point, Vec3(6.0, 1.0, 5.0), "in-plane axis point");
  }

  static function testInferenceSurfaces():Void {
    final scene:Array<SnapFeature> = [
      FacePlane(Vec3(0.0, 0.0, 2.0), Vec3.unitZ(), "Lower"),
      FacePlane(Vec3(0.0, 0.0, 7.5), Vec3.unitZ(), "Top"),
      EdgeSegment(Vec3(-5.0, 3.0, 7.5), Vec3(5.0, 3.0, 7.5))
    ];
    final face = SpatialInference3D.resolvePoint(Vec3(1.0, 1.0, 20.0), down, null, None, scene, 0.05);
    check(face.kind == OnFace && face.label == "On Top", "nearest hovered face plane wins");
    nearVec(face.point, Vec3(1.0, 1.0, 7.5), "on-face point");

    final edge = SpatialInference3D.resolvePoint(Vec3(1.0, 3.03, 20.0), down, null, None, scene, 0.05);
    check(edge.kind == OnEdge && edge.label == "On Edge", "on-edge beats on-face");
    nearVec(edge.point, Vec3(1.0, 3.0, 7.5), "on-edge point");

    final clamped = SpatialInference3D.resolvePoint(Vec3(5.03, 3.0, 20.0), down, null, None, scene, 0.05);
    check(clamped.kind == OnEdge, "on-edge near the segment end");
    nearVec(clamped.point, Vec3(5.0, 3.0, 7.5), "on-edge point is clamped to the segment");
  }

  static function testDragFlushHeight():Void {
    final origin = Vec3(0.0, 0.0, 1.0);
    final axis = Vec3(0.0, 0.0, 2.0);
    final otherBody:Array<SnapFeature> = [Vertex(Vec3(10.0, 5.0, 4.25))];
    final vertex = SpatialInference3D.projectDragAlongAxis(origin, axis, Vec3(10.0, 5.0, 30.0), down, otherBody, 0.05);
    check(vertex.kind == FlushHeight && vertex.label == "Flush", "cross-body vertex gives flush height");
    near(vertex.value, 3.25, "flush t = dot(hit - origin, axis)");
    nearVec(vertex.point, Vec3(0.0, 0.0, 4.25), "flush point on drag axis");
    nearVec(vertex.guideStart, Vec3(0.0, 0.0, 4.25), "flush guide starts on the axis");
    nearVec(vertex.guideEnd, Vec3(10.0, 5.0, 4.25), "flush guide ends at the hovered vertex");

    final mid:Array<SnapFeature> = [EdgeMidpoint(Vec3(-3.0, 2.0, -0.5), Vec3(-4.0, 2.0, -0.5), Vec3(-2.0, 2.0, -0.5))];
    near(SpatialInference3D.projectDragAlongAxis(origin, axis, Vec3(-3.0, 2.02, 30.0), down, mid, 0.05).value, -1.5,
      "flush to an edge midpoint below the origin");

    final arc:Array<SnapFeature> = [ArcCenter(Vec3(4.0, 0.0, 2.0), Vec3.unitZ(), 1.0)];
    near(SpatialInference3D.projectDragAlongAxis(origin, axis, Vec3(4.0, 0.0, 30.0), down, arc, 0.05).value, 1.0,
      "flush to an arc center");

    final top:Array<SnapFeature> = [FacePlane(Vec3(3.0, 3.0, 7.5), Vec3.unitZ(), "Top")];
    final face = SpatialInference3D.projectDragAlongAxis(origin, axis, Vec3(3.0, 3.0, 20.0), down, top, 0.05);
    check(face.kind == FlushHeight, "hovered face gives flush height");
    near(face.value, 6.5, "flush to face height");

    final slanted = SpatialInference3D.projectDragAlongAxis(Vec3.zero(), Vec3(1.0, 0.0, 1.0), Vec3(2.0, 0.0, 30.0),
      down, [Vertex(Vec3(2.0, 0.0, 0.0))], 0.05);
    near(slanted.value, Math.sqrt(2.0), "flush uses the unit axis");

    final free = SpatialInference3D.projectDragAlongAxis(origin, axis, Vec3(5.0, 0.0, 2.7), Vec3(-1.0, 0.0, 0.0), [],
      0.05);
    check(free.kind == Free && free.guideStart == null, "free drag");
    near(free.value, 1.7, "free drag is closest approach", 1e-9);
    near(SpatialInference3D.projectDragAlongAxis(origin, axis, Vec3(5.0, 0.0, 2.7), Vec3(-1.0, 0.0, 0.0), [], 0.05,
      0.5).value, 1.5, "grid-stepped drag");
    near(SpatialInference3D.projectDragAlongAxis(origin, axis, Vec3(5.0, 0.0, 2.7), down, [], 0.05).value, 0.0,
      "ray parallel to the drag axis keeps t = 0");
  }
}
