import materia.component.MassBudget;
import materia.component.MassBudget.BodyMassProps;
import materia.component.MassBudget.InertiaTensor6;
import materia.component.MassBudget.PlacedBody;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.test.Expect;

function near(a:Float, b:Float, tol:Float = 1e-12):Bool return Math.isFinite(a) && Math.abs(a - b) <= tol;

function nearVec(a:Vec3, b:Vec3, tol:Float = 1e-9):Bool return a.distanceTo(b) <= tol;

function nearTensor(a:InertiaTensor6, b:InertiaTensor6, tol:Float = 1e-12):Bool {
  final x = a.toRowMajor();
  final y = b.toRowMajor();
  for (i in 0...9) {
    if (!near(x[i], y[i], tol)) return false;
  }
  return true;
}

function box(id:String, material:String, massKg:Float, size:Vec3, cog:Vec3):BodyMassProps {
  final volume = size.x * size.y * size.z;
  return BodyMassProps(id, id, material, massKg / (volume * 1e-9), volume, massKg, cog,
    InertiaTensor6.solidBox(massKg, size), AnalyticEstimate);
}

@:test function splitBoxAggregatesToTheWholeBox():Void {
  // Two halves of a 200x60x40 box are the whole box: Steiner's shift must be exact.
  final half = Vec3(100, 60, 40);
  final summary = MassBudget.aggregate([
    PlacedBody(box("left", "steel", 1.5, half, Vec3(50, 30, 20)), Transform3.identity()),
    PlacedBody(box("right", "steel", 1.5, half, Vec3(50, 30, 20)), Transform3.fromTranslation(100, 0, 0))
  ]);
  Expect.that(near(summary.totalMassKg, 3.0));
  Expect.that(near(summary.totalVolumeMm3, 480000.0, 1e-6));
  Expect.that(nearVec(summary.worldCogMm, Vec3(100, 30, 20)));
  Expect.that(nearTensor(summary.worldInertiaKgM2, InertiaTensor6.solidBox(3.0, Vec3(200, 60, 40))));
}

@:test function pointMassDumbbellHasOffDiagonalInertia():Void {
  final point = BodyMassProps("p", "p", "", 0.0, 0.0, 2.0, Vec3.zero(), InertiaTensor6(), ExplicitFacet);
  final summary = MassBudget.aggregate([
    PlacedBody(point, Transform3.fromTranslation(1000, 1000, 0)),
    PlacedBody(point, Transform3.fromTranslation(-1000, -1000, 0))
  ]);
  Expect.that(nearTensor(summary.worldInertiaKgM2, InertiaTensor6(4.0, 4.0, 8.0, -4.0)));
  // The axis through both masses carries none of the inertia.
  Expect.that(nearVec(summary.principalMomentsKgM2, Vec3(0, 8, 8)));
  final h = Math.sqrt(0.5);
  Expect.that(nearVec(summary.principalAxes[0], Vec3(h, h, 0)));
}

@:test function principalAxesReconstructTheTensor():Void {
  final tensor = InertiaTensor6(2.0, 3.0, 4.0, 0.5, -0.3, 0.7);
  final p = tensor.principal();
  Expect.that(p.moments.x <= p.moments.y && p.moments.y <= p.moments.z);
  Expect.that(near(p.moments.x + p.moments.y + p.moments.z, 9.0));
  final m = tensor.toRowMajor();
  final moments = p.moments.toArray();
  for (i in 0...3) {
    final n = p.axes[i];
    final applied = Vec3(m[0] * n.x + m[1] * n.y + m[2] * n.z, m[3] * n.x + m[4] * n.y + m[5] * n.z,
      m[6] * n.x + m[7] * n.y + m[8] * n.z);
    Expect.that(nearVec(applied, n.scale(moments[i]), 1e-10));
  }
  Expect.that(nearVec(p.axes[0].cross(p.axes[1]), p.axes[2], 1e-12));
}

@:test function principalMomentsSurviveRigidMotion():Void {
  final entries = [
    PlacedBody(box("a", "steel", 2.0, Vec3(120, 40, 30), Vec3(10, 0, 5)), Transform3.identity()),
    PlacedBody(box("b", "pla", 0.7, Vec3(50, 80, 20), Vec3(0, 40, 0)),
      Transform3.fromEulerDeg(200, -30, 60, 25, 40, -10))
  ];
  final motion = Transform3.fromEulerDeg(500, -250, 90, 33, -48, 71);
  final still = MassBudget.aggregate(entries);
  final moved = MassBudget.aggregate([for (e in entries) PlacedBody(e.body, motion.compose(e.pose))]);
  Expect.that(nearVec(moved.principalMomentsKgM2, still.principalMomentsKgM2, 1e-12));
  Expect.that(nearVec(moved.worldCogMm, motion.transformPointVec(still.worldCogMm), 1e-9));
  Expect.that(nearTensor(moved.worldInertiaKgM2, still.worldInertiaKgM2.rotated(motion.rotation())));
  for (i in 0...3) {
    final turned = motion.rotation().rotate(still.principalAxes[i]);
    Expect.that(near(Math.abs(turned.dot(moved.principalAxes[i])), 1.0, 1e-9));
  }
}

@:test function quarterTurnSwapsBoxMoments():Void {
  final tensor = InertiaTensor6.solidBox(1.0, Vec3(100, 20, 10));
  final turned = tensor.rotated(Quat.axisAngle(0, 0, 1, Math.PI / 2));
  Expect.that(near(turned.ixx, tensor.iyy) && near(turned.iyy, tensor.ixx) && near(turned.izz, tensor.izz));
}

@:test function materialBreakdownIsHeaviestFirst():Void {
  final size = Vec3(10, 10, 10);
  final at = Transform3.identity();
  final summary = MassBudget.aggregate([
    PlacedBody(box("a", "pla", 1.0, size, Vec3.zero()), at),
    PlacedBody(box("b", "steel", 2.0, size, Vec3.zero()), at),
    PlacedBody(box("c", "steel", 3.0, size, Vec3.zero()), at)
  ], id -> id.toUpperCase());
  Expect.equal(summary.byMaterial.length, 2);
  Expect.equal(summary.byMaterial[0].materialName, "STEEL");
  Expect.equal(summary.byMaterial[0].occurrenceCount, 2);
  Expect.that(near(summary.byMaterial[0].totalMassKg, 5.0));
  Expect.equal(summary.byMaterial[1].materialId, "pla");
}

@:test function solidConvertsKernelUnits():Void {
  // A 100 mm cube of water: 1 kg, with m·a²/6 about each axis.
  final volume = 1e6;
  final unit = volume * 10000.0 / 6.0;
  final body = BodyMassProps.solid(volume, Vec3(50, 50, 50), InertiaTensor6(unit, unit, unit));
  Expect.that(near(body.massKg, 1.0) && near(body.localInertiaKgM2.ixx, 0.01 / 6.0, 1e-15));
}

@:test function positiveDefiniteOnlyTouchesInvalidTensors():Void {
  final valid = InertiaTensor6(2.0, 3.0, 4.0, 0.5, -0.3, 0.7);
  Expect.that(nearTensor(valid.positiveDefinite(1e-9), valid, 0.0));
  final rod = InertiaTensor6(0.0, 1.0, 1.0).positiveDefinite(1e-6).principal();
  Expect.that(rod.moments.x >= 1e-6 && rod.moments.x + rod.moments.y >= rod.moments.z);
  final impossible = InertiaTensor6(1.0, 1.0, 5.0).positiveDefinite(1e-6).principal();
  Expect.that(near(impossible.moments.z, 5.0) && impossible.moments.x + impossible.moments.y >= 5.0);
}

@:test function emptyBudgetIsZero():Void {
  final summary = MassBudget.aggregate([]);
  Expect.that(summary.totalMassKg == 0.0 && summary.worldCogMm.length() == 0.0 && summary.byMaterial.length == 0);
  Expect.equal(summary.principalAxes.length, 3);
}
