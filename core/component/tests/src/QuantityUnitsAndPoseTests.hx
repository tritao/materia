import materia.component.Blueprint.BlueprintPose;
import materia.component.QuantityUnits;
import std.expression.Context;
import std.expression.Evaluator;
import std.expression.Expression;
import std.expression.Value;
import std.test.Expect;

function approx(a:Float, b:Float, tol:Float = 1e-9):Bool return Math.abs(a - b) <= tol;

@:test function quantityUnitsDisplayUnitsAndSiRoundTrips():Void {
  final dimensions:Array<{dim:String, si:String, display:String}> = [
    {dim: "length", si: "m", display: "mm"},
    {dim: "area", si: "m2", display: "mm2"},
    {dim: "volume", si: "m3", display: "mm3"},
    {dim: "angle", si: "rad", display: "deg"},
    {dim: "angular_velocity", si: "rad_s", display: "rpm"},
    {dim: "pressure", si: "Pa", display: "kPa"},
    {dim: "power", si: "W", display: "W"},
    {dim: "torque", si: "Nm", display: "Nm"},
    {dim: "force", si: "N", display: "N"},
    {dim: "mass", si: "kg", display: "kg"},
    {dim: "time", si: "s", display: "s"},
    {dim: "voltage", si: "V", display: "V"},
    {dim: "current", si: "A", display: "A"},
    {dim: "frequency", si: "Hz", display: "Hz"},
    {dim: "linear_velocity", si: "m_s", display: "m_s"},
    {dim: "energy", si: "J", display: "J"},
    {dim: "stiffness", si: "N_m", display: "N_m"},
    {dim: "rotational_stiffness", si: "Nm_rad", display: "Nm_rad"}
  ];

  for (entry in dimensions) {
    Expect.equal(QuantityUnits.displayUnit(entry.dim), entry.display);
    Expect.equal(QuantityUnits.displayUnit(entry.dim, entry.si), entry.display);
    final toDisp = QuantityUnits.siToDisplayFactor(entry.si, entry.display);
    final toSi = QuantityUnits.displayToSiFactor(entry.si, entry.display);
    Expect.that(approx(toDisp * toSi, 1.0, 1e-12));

    final displayLookup = QuantityUnits.unitFactorToDisplay(entry.display);
    Expect.that(displayLookup != null && displayLookup.dimension == entry.dim && displayLookup.factor == 1.0);
  }

  // Fallback and edge cases
  Expect.equal(QuantityUnits.displayUnit("unknown_dim"), "");
  Expect.equal(QuantityUnits.displayUnit("unknown_dim", "candela"), "candela");
  Expect.equal(QuantityUnits.siToDisplayFactor("m", ""), 1.0);
  Expect.equal(QuantityUnits.siToDisplayFactor("m", "m"), 1.0);
  Expect.equal(QuantityUnits.siToDisplayFactor("m", "deg"), 1.0);
  Expect.equal(QuantityUnits.displayToSiFactor("m", "deg"), 1.0);
  Expect.that(QuantityUnits.unitFactorToDisplay("nonexistent_unit") == null);

  // Spot-check key SI <-> display and imperial conversion factors
  Expect.that(approx(QuantityUnits.siToDisplayFactor("m", "mm"), 1000.0));
  Expect.that(approx(QuantityUnits.displayToSiFactor("m", "mm"), 0.001));
  Expect.that(approx(QuantityUnits.siToDisplayFactor("m", "in"), 1.0 / 0.0254, 1e-9));
  Expect.that(approx(QuantityUnits.displayToSiFactor("m", "in"), 0.0254, 1e-12));
  Expect.that(approx(QuantityUnits.siToDisplayFactor("rad", "deg"), 180.0 / Math.PI, 1e-12));
  Expect.that(approx(QuantityUnits.displayToSiFactor("rad", "deg"), Math.PI / 180.0, 1e-12));
  Expect.that(approx(QuantityUnits.siToDisplayFactor("rad_s", "rpm"), 30.0 / Math.PI, 1e-12));
  Expect.that(approx(QuantityUnits.siToDisplayFactor("rad_s", "deg_s"), 180.0 / Math.PI, 1e-12));
  Expect.that(approx(QuantityUnits.siToDisplayFactor("Pa", "kPa"), 1e-3, 1e-12));
  Expect.that(approx(QuantityUnits.siToDisplayFactor("Pa", "bar"), 1e-5, 1e-15));
  Expect.that(approx(QuantityUnits.siToDisplayFactor("Pa", "psi") * 6894.757293168361, 1.0, 1e-12));
  Expect.that(approx(QuantityUnits.siToDisplayFactor("N_m", "N_mm"), 1e-3, 1e-12));
  Expect.that(approx(QuantityUnits.siToDisplayFactor("N_m", "kN_m"), 1e-3, 1e-12));
  Expect.that(approx(QuantityUnits.siToDisplayFactor("m_s", "km_h"), 3.6, 1e-12));
  Expect.that(approx(QuantityUnits.siToDisplayFactor("J", "Wh"), 1.0 / 3600.0, 1e-15));
  Expect.that(approx(QuantityUnits.siToDisplayFactor("J", "kWh"), 1.0 / 3.6e6, 1e-18));
  Expect.that(approx(QuantityUnits.siToDisplayFactor("N", "lbf") * 4.4482216152605, 1.0, 1e-12));
  Expect.that(approx(QuantityUnits.siToDisplayFactor("Nm", "lbf_ft") * 1.3558179483314004, 1.0, 1e-12));
}

@:test function quantityUnitsPopulateContextEvaluatesExpressions():Void {
  final ctx = QuantityUnits.populateContext(Context());
  final bindings:Map<String, Expression> = [
    "len" => Binary("+", Decimal("1.5", "in"), Decimal("10", "mm")),
    "pwr" => Binary("+", Decimal("0.5", "kW"), Decimal("250", "W")),
    "pres" => Binary("+", Decimal("1", "bar"), Decimal("50", "kPa")),
    "psiPres" => Decimal("10", "psi"),
    "ang" => Binary("+", Decimal("0.5", "rev"), Decimal("90", "deg")),
    "vel" => Decimal("36", "km_h"),
    "stiff" => Binary("+", Decimal("2", "N_mm"), Decimal("500", "N_m")),
    "rotStiff" => Decimal("12.5", "Nm_rad"),
    "force" => Decimal("10", "lbf"),
    "torque" => Decimal("2", "lbf_ft")
  ];
  final evaluator = Evaluator(ctx, bindings);

  function expectQuantity(key:String, expectedAmount:Float, expectedDim:String, tol:Float = 1e-9):Void {
    switch evaluator.resolve(key).unwrap() {
      case Number(n, dim):
        Expect.equal(dim, expectedDim);
        Expect.that(approx(n, expectedAmount, tol));
      default:
        Expect.that(false);
    }
  }

  expectQuantity("len", 48.1, "length");
  expectQuantity("pwr", 750.0, "power");
  expectQuantity("pres", 150.0, "pressure");
  expectQuantity("psiPres", 68.94757293168361, "pressure");
  expectQuantity("ang", 270.0, "angle");
  expectQuantity("vel", 10.0, "linear_velocity");
  expectQuantity("stiff", 2500.0, "stiffness");
  expectQuantity("rotStiff", 12.5, "rotational_stiffness");
  expectQuantity("force", 44.482216152605, "force");
  expectQuantity("torque", 2.7116358966628008, "torque");
}

@:test function quantityUnitsParseDisplayValueAndCleanScaled():Void {
  // Valid inputs
  Expect.that(approx(QuantityUnits.parseDisplayValue("1.5in", "length").unwrap(), 38.1));
  Expect.that(approx(QuantityUnits.parseDisplayValue("0.5kW", "power").unwrap(), 500.0));
  Expect.that(approx(QuantityUnits.parseDisplayValue("14", "length").unwrap(), 14.0));
  Expect.that(approx(QuantityUnits.parseDisplayValue("14", "").unwrap(), 14.0));
  Expect.that(approx(QuantityUnits.parseDisplayValue("  -45 deg ", "angle").unwrap(), -45.0));
  Expect.that(approx(QuantityUnits.parseDisplayValue("1e-2m", "length").unwrap(), 10.0));
  Expect.that(approx(QuantityUnits.parseDisplayValue(".5cm", "length").unwrap(), 5.0));
  Expect.that(approx(QuantityUnits.parseDisplayValue("2.5bar", "pressure").unwrap(), 250.0));
  Expect.that(approx(QuantityUnits.parseDisplayValue("10psi", "pressure").unwrap(), 68.94757293168361));
  Expect.that(approx(QuantityUnits.parseDisplayValue("10lbf", "force").unwrap(), 44.482216152605));
  Expect.that(approx(QuantityUnits.parseDisplayValue("1lbf_ft", "torque").unwrap(), 1.3558179483314004));
  Expect.that(approx(QuantityUnits.parseDisplayValue("1.5N_mm", "stiffness").unwrap(), 1500.0));
  Expect.that(approx(QuantityUnits.parseDisplayValue("60deg_s", "angular_velocity").unwrap(), 10.0));
  Expect.that(approx(QuantityUnits.parseDisplayValue("36km_h", "linear_velocity").unwrap(), 10.0));
  Expect.equal(QuantityUnits.parseDisplayValue("-0mm", "length").unwrap(), 0.0);

  // Dimension mismatches and invalid inputs
  Expect.that(QuantityUnits.parseDisplayValue("400W", "length").isErr());
  Expect.that(QuantityUnits.parseDisplayValue("10mm", "angle").isErr());
  Expect.that(QuantityUnits.parseDisplayValue("10mm", "").isErr());
  Expect.that(QuantityUnits.parseDisplayValue("12unknown", "length").isErr());
  Expect.that(QuantityUnits.parseDisplayValue("14mm extra", "length").isErr());
  Expect.that(QuantityUnits.parseDisplayValue("", "length").isErr());
  Expect.that(QuantityUnits.parseDisplayValue("   ", "length").isErr());
  Expect.that(QuantityUnits.parseDisplayValue("abc", "length").isErr());
  Expect.that(QuantityUnits.parseDisplayValue("NaN", "length").isErr());

  // cleanScaled removes tiny conversion noise without clobbering genuine precision
  Expect.equal(QuantityUnits.cleanScaled(3.0 * 25.4), 76.2);
  Expect.equal(QuantityUnits.cleanScaled(-0.0), 0.0);
  Expect.equal(QuantityUnits.cleanScaled(Math.PI), Math.PI);
  Expect.that(!Math.isFinite(QuantityUnits.cleanScaled(Math.NaN)));
}

@:test function blueprintPoseComposeInvertAndEuler():Void {
  final id = BlueprintPose.identity();
  final p = BlueprintPose.fromEulerDeg(120.0, -45.0, 30.0, 35.0, -20.0, 50.0);
  final q = BlueprintPose.fromEulerDeg(-15.0, 80.0, 200.0, -70.0, 15.0, -25.0);
  final r = BlueprintPose.fromEulerDeg(5.0, 10.0, -60.0, 110.0, 40.0, -85.0);

  Expect.that(p.isValid());
  Expect.that(q.isValid());
  Expect.that(r.isValid());

  // Identity laws
  Expect.that(p.compose(id).closeTo(p, 1e-12, 1e-12));
  Expect.that(id.compose(p).closeTo(p, 1e-12, 1e-12));

  // Inverse laws: p * p^-1 == I, p^-1 * p == I, (p^-1)^-1 == p, (p * q)^-1 == q^-1 * p^-1
  final pInv = p.invert();
  Expect.that(pInv.isValid());
  Expect.that(p.compose(pInv).closeTo(id, 1e-9, 1e-9));
  Expect.that(pInv.compose(p).closeTo(id, 1e-9, 1e-9));
  Expect.that(pInv.invert().closeTo(p, 1e-9, 1e-9));
  Expect.that(p.compose(q).invert().closeTo(q.invert().compose(p.invert()), 1e-9, 1e-9));

  // Associativity: (p * q) * r == p * (q * r)
  Expect.that(p.compose(q).compose(r).closeTo(p.compose(q.compose(r)), 1e-9, 1e-9));

  // Euler basis axis checks: yaw (+Z), pitch (+Y), roll (+X)
  final yaw90 = BlueprintPose.fromEulerDeg(10.0, 20.0, 30.0, 90.0, 0.0, 0.0);
  final vx = yaw90.transformVector(1.0, 0.0, 0.0);
  Expect.that(approx(vx.x, 0.0) && approx(vx.y, 1.0) && approx(vx.z, 0.0));
  final vy = yaw90.transformVector(0.0, 1.0, 0.0);
  Expect.that(approx(vy.x, -1.0) && approx(vy.y, 0.0) && approx(vy.z, 0.0));

  final pitch90 = BlueprintPose.fromEulerDeg(0.0, 0.0, 0.0, 0.0, 90.0, 0.0);
  final px = pitch90.transformVector(1.0, 0.0, 0.0);
  Expect.that(approx(px.x, 0.0) && approx(px.y, 0.0) && approx(px.z, -1.0));

  final roll90 = BlueprintPose.fromEulerDeg(0.0, 0.0, 0.0, 0.0, 0.0, 90.0);
  final ry = roll90.transformVector(0.0, 1.0, 0.0);
  Expect.that(approx(ry.x, 0.0) && approx(ry.y, 0.0) && approx(ry.z, 1.0));

  // Intrinsic Z-Y-X decomposition: fromEulerDeg(x,y,z,yaw,pitch,roll) == T * Rz(yaw) * Ry(pitch) * Rx(roll)
  final composedEuler = BlueprintPose.translate(120.0, -45.0, 30.0)
    .compose(BlueprintPose.rotationAroundAxisDeg(0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 35.0))
    .compose(BlueprintPose.rotationAroundAxisDeg(0.0, 0.0, 0.0, 0.0, 1.0, 0.0, -20.0))
    .compose(BlueprintPose.rotationAroundAxisDeg(0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 50.0));
  Expect.that(p.closeTo(composedEuler, 1e-9, 1e-9));
}

@:test function blueprintPoseRotationAroundAxisAndTransforms():Void {
  // Pivot invariance for arbitrary pivot and non-unit oblique axis
  final px = 25.0;
  final py = -40.0;
  final pz = 15.0;
  final rot73 = BlueprintPose.rotationAroundAxisDeg(px, py, pz, 2.0, -4.0, 4.0, 73.0);
  Expect.that(rot73.isValid());
  final fixedPivot = rot73.transformPoint(px, py, pz);
  Expect.that(approx(fixedPivot.x, px) && approx(fixedPivot.y, py) && approx(fixedPivot.z, pz));

  // 90 deg, 180 deg, 360 deg around Z through (10, 0, 0)
  final r90 = BlueprintPose.rotationAroundAxisDeg(10.0, 0.0, 0.0, 0.0, 0.0, 1.0, 90.0);
  final r180 = BlueprintPose.rotationAroundAxisDeg(10.0, 0.0, 0.0, 0.0, 0.0, 1.0, 180.0);
  final r360 = BlueprintPose.rotationAroundAxisDeg(10.0, 0.0, 0.0, 0.0, 0.0, 1.0, 360.0);

  final pt90 = r90.transformPoint(20.0, 0.0, 5.0);
  Expect.that(approx(pt90.x, 10.0) && approx(pt90.y, 10.0) && approx(pt90.z, 5.0));

  final pt180 = r180.transformPoint(20.0, 0.0, 5.0);
  Expect.that(approx(pt180.x, 0.0) && approx(pt180.y, 0.0) && approx(pt180.z, 5.0));

  Expect.that(r360.closeTo(BlueprintPose.identity(), 1e-9, 1e-9));
  Expect.that(r90.compose(r90).closeTo(r180, 1e-9, 1e-9));
  Expect.that(r180.compose(r180).closeTo(BlueprintPose.identity(), 1e-9, 1e-9));

  // Degenerate zero-axis and zero-angle return identity
  Expect.that(BlueprintPose.rotationAroundAxisDeg(10.0, 20.0, 30.0, 0.0, 0.0, 0.0, 45.0)
    .closeTo(BlueprintPose.identity(), 1e-12, 1e-12));
  Expect.that(BlueprintPose.rotationAroundAxisDeg(10.0, 20.0, 30.0, 0.0, 0.0, 1.0, 0.0)
    .closeTo(BlueprintPose.identity(), 1e-12, 1e-12));

  // transformPoint vs transformVector consistency with compose and invert
  final a = BlueprintPose.fromEulerDeg(50.0, -25.0, 10.0, 40.0, 20.0, -30.0);
  final b = BlueprintPose.fromEulerDeg(-10.0, 30.0, 45.0, -15.0, 60.0, 25.0);
  final composedPt = a.compose(b).transformPoint(7.0, -3.0, 11.0);
  final stepB = b.transformPoint(7.0, -3.0, 11.0);
  final stepAB = a.transformPoint(stepB.x, stepB.y, stepB.z);
  Expect.that(approx(composedPt.x, stepAB.x) && approx(composedPt.y, stepAB.y) && approx(composedPt.z, stepAB.z));

  final roundTripPt = a.invert().transformPoint(stepAB.x, stepAB.y, stepAB.z);
  Expect.that(approx(roundTripPt.x, stepB.x) && approx(roundTripPt.y, stepB.y) && approx(roundTripPt.z, stepB.z));

  // transformVector ignores translation
  final translated = BlueprintPose.translate(1000.0, -2000.0, 3000.0);
  final vec = translated.transformVector(3.0, 4.0, 5.0);
  Expect.that(approx(vec.x, 3.0) && approx(vec.y, 4.0) && approx(vec.z, 5.0));
  final pt = translated.transformPoint(3.0, 4.0, 5.0);
  Expect.that(approx(pt.x, 1003.0) && approx(pt.y, -1996.0) && approx(pt.z, 3005.0));
}

@:test function blueprintPosePositionAndRotationErrors():Void {
  final a = BlueprintPose.fromEulerDeg(10.0, 20.0, 30.0, 25.0, -15.0, 40.0);
  final shifted = BlueprintPose.fromEulerDeg(13.0, 24.0, 30.0, 25.0, -15.0, 40.0);

  // Position error is exact Euclidean distance (3-4-5 triangle -> 5.0 mm); rotation error is 0
  Expect.that(approx(a.positionError(shifted), 5.0, 1e-12));
  Expect.that(approx(shifted.positionError(a), 5.0, 1e-12));
  Expect.that(approx(a.rotationErrorRad(shifted), 0.0, 1e-7));

  // Geodesic SO(3) rotation angle error matches exact rotation angle about an arbitrary axis
  final delta60 = BlueprintPose.rotationAroundAxisDeg(0.0, 0.0, 0.0, 1.0, 2.0, -2.0, 60.0);
  final b60 = a.compose(delta60);
  Expect.that(approx(a.positionError(b60), 0.0, 1e-12));
  Expect.that(approx(a.rotationErrorRad(b60), Math.PI / 3.0, 1e-9));
  Expect.that(approx(b60.rotationErrorRad(a), Math.PI / 3.0, 1e-9));

  final delta180 = BlueprintPose.rotationAroundAxisDeg(0.0, 0.0, 0.0, 1.0, -1.0, 2.0, 180.0);
  final b180 = a.compose(delta180);
  Expect.that(approx(a.rotationErrorRad(b180), Math.PI, 1e-6));

  // closeTo respects tolerances
  Expect.that(a.closeTo(shifted, 5.0, 1e-6));
  Expect.that(!a.closeTo(shifted, 3.5, 1e-6));
  Expect.that(!a.closeTo(b60, 1e-3, 1e-3));
}

@:test function blueprintPoseToEulerDegRoundTripAndGimbalLock():Void {
  // Identity and pure translation produce exact zero angles
  final idEuler = BlueprintPose.identity().toEulerDeg();
  Expect.equal(idEuler.yaw, 0.0);
  Expect.equal(idEuler.pitch, 0.0);
  Expect.equal(idEuler.roll, 0.0);

  final trEuler = BlueprintPose.translate(125.0, -40.0, 88.5).toEulerDeg();
  Expect.equal(trEuler.yaw, 0.0);
  Expect.equal(trEuler.pitch, 0.0);
  Expect.equal(trEuler.roll, 0.0);

  // Single-axis and general 3D angles (positive, negative, large yaw/roll) recover exact angles & pose
  final exactCases:Array<{yaw:Float, pitch:Float, roll:Float}> = [
    {yaw: 0.0, pitch: 0.0, roll: 0.0},
    {yaw: 90.0, pitch: 0.0, roll: 0.0},
    {yaw: -90.0, pitch: 0.0, roll: 0.0},
    {yaw: 180.0, pitch: 0.0, roll: 0.0},
    {yaw: 0.0, pitch: 45.0, roll: 0.0},
    {yaw: 0.0, pitch: -45.0, roll: 0.0},
    {yaw: 0.0, pitch: 0.0, roll: 90.0},
    {yaw: 0.0, pitch: 0.0, roll: -135.0},
    {yaw: 35.0, pitch: -20.0, roll: 50.0},
    {yaw: -120.0, pitch: 65.0, roll: -15.0},
    {yaw: 145.5, pitch: -82.25, roll: 170.0},
    {yaw: -175.0, pitch: 89.0, roll: -179.0}
  ];

  for (c in exactCases) {
    final pose = BlueprintPose.fromEulerDeg(12.5, -34.0, 56.75, c.yaw, c.pitch, c.roll);
    final extracted = pose.toEulerDeg();
    Expect.that(approx(extracted.yaw, c.yaw, 1e-6));
    Expect.that(approx(extracted.pitch, c.pitch, 1e-6));
    Expect.that(approx(extracted.roll, c.roll, 1e-6));
    final roundTrip = BlueprintPose.fromEulerDeg(pose.ox, pose.oy, pose.oz, extracted.yaw, extracted.pitch,
      extracted.roll);
    Expect.that(pose.closeTo(roundTrip, 1e-9, 1e-9));
  }

  // Gimbal lock at pitch == +90 deg and pitch == -90 deg (various yaw/roll combinations)
  final gimbalCases:Array<{yaw:Float, pitch:Float, roll:Float}> = [
    {yaw: 0.0, pitch: 90.0, roll: 0.0},
    {yaw: 45.0, pitch: 90.0, roll: 0.0},
    {yaw: 0.0, pitch: 90.0, roll: 60.0},
    {yaw: 35.0, pitch: 90.0, roll: -25.0},
    {yaw: -130.0, pitch: 90.0, roll: 80.0},
    {yaw: 0.0, pitch: -90.0, roll: 0.0},
    {yaw: -45.0, pitch: -90.0, roll: 0.0},
    {yaw: 0.0, pitch: -90.0, roll: -60.0},
    {yaw: 35.0, pitch: -90.0, roll: 25.0},
    {yaw: 130.0, pitch: -90.0, roll: -80.0}
  ];

  for (c in gimbalCases) {
    final pose = BlueprintPose.fromEulerDeg(-10.0, 20.0, 30.0, c.yaw, c.pitch, c.roll);
    final extracted = pose.toEulerDeg();
    Expect.that(approx(extracted.pitch, c.pitch, 1e-6));
    Expect.equal(extracted.roll, 0.0);
    final roundTrip = BlueprintPose.fromEulerDeg(pose.ox, pose.oy, pose.oz, extracted.yaw, extracted.pitch,
      extracted.roll);
    Expect.that(pose.closeTo(roundTrip, 1e-9, 1e-9));
  }

  // Arbitrary composed poses round-trip identically in SO(3)
  final composed = BlueprintPose.fromEulerDeg(10.0, -20.0, 30.0, 110.0, 40.0, -85.0)
    .compose(BlueprintPose.rotationAroundAxisDeg(0.0, 0.0, 0.0, 1.0, 2.0, -2.0, 73.0));
  final compEuler = composed.toEulerDeg();
  final compRoundTrip = BlueprintPose.fromEulerDeg(composed.ox, composed.oy, composed.oz, compEuler.yaw,
    compEuler.pitch, compEuler.roll);
  Expect.that(composed.closeTo(compRoundTrip, 1e-9, 1e-9));
}
