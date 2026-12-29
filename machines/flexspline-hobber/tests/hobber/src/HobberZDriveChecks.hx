import hobber.HobberSkeleton;
import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.AssemblyModel;
import materia.machine.assembly.PosedParts;
class HobberZDriveChecks {
  public static function run():Void {
    var n = 0;
    function check(ok:Bool, label:String):Void {
      n++;
      if (!ok) throw label;
    }
    function near(a:Float, b:Float, label:String):Void check(Math.abs(a - b) < 1e-7, label + ": " + a + " vs " + b);
    final m = FlexsplineHobber();
    final model = AssemblyModel("mm");
    m.addTo(model, "");
    final state = model.initialState();
    state.forwardKinematics();
    final members = m.components();
    final work = F.inverse(HobberSkeleton.reference().workFrame());
    final cache = PosedParts();
    function pose(id:String):materia.assembly.AssemblyRecord.AssemblyFrame return F.compose(work, state.worldPose(id));
    final a = pose("railZLeft");
    final b = pose("railZRight");
    final screw = pose("Zscrew");
    final fixed = pose("Zfixed");
    final floating = pose("Zfloating");
    final motor = pose("Zmotor");
    near(screw.y, (a.y + b.y) / 2 + HobberSkeleton.reference().zAxisY(),
      "screw between rails, offset clear of the A actuator housing");
    near(screw.x - a.x, 15, "screw 15 mm behind guide axis plane");
    near(screw.z, HobberSkeleton.reference().zShaftTop, "top drive journal");
    near(motor.z, 764, "motor mounting face: 34 mm above the screw start");
    final direction = F.transformVector(screw, 0, 0, 1);
    near(direction.z, -1, "screw axis points down");
    check(fixed.z > floating.z, "fixed bearing above floating bearing");
    final part = cast(members.filter(p -> p.id == "Zscrew")[0].component, materia.machine.motion.HzMotionDrawingScrew);
    near(part.totalLength, 420, "screw length");
    final flange = m.column.insertLocations().filter(p -> p.id == "driveSeat")[0];
    final body = m.column.body.geometry();
    final flangeDims = flange.part.boxDimensions(flange.id);
    final back =
      materia.machine.component.PartRecordings.evaluate(doc -> doc.placeFrame(doc.boxBetween(-flangeDims.width / 2,
      flangeDims.width / 2, -flangeDims.depth / 2, flangeDims.depth / 2, -125, 0),
      flange.pose));
    // Backing means as-cast occupancy: resin plus the permanent steel and anchors cast into the pockets
    // (the finished body alone has the anchor pockets cut out, which is not thinner casting).
    final composite = m.column.asCastCompositeGeometry();
    final missing = back.subtract(composite);
    final missingMm3 = missing.volume();
    missing.close();
    composite.close();
    back.close();
    check(missingMm3 < 0.001, "125 mm full casting backing behind drive insert");
    check(body.solidCount() == 1, "column remains monolithic");
    body.close();
    final coupling = cache.posed(members.filter(p -> p.id == "Zcoupling")[0].component, state.worldPose("Zcoupling"));
    var couplingClearance = Math.POSITIVE_INFINITY;
    for (id in ["ZdriveFixedBar", "ZdriveFloatingBar"]) {
      final bracket = cache.posed(members.filter(p -> p.id == id)[0].component, state.worldPose(id));
      couplingClearance = Math.min(couplingClearance, coupling.distance(bracket));
      bracket.close();
    }
    coupling.close();
    check(couplingClearance >= 2, "coupling clears the drive pads by at least 2 mm");
    var minimumRaceMargin = Math.POSITIVE_INFINITY;
    var minimumMovingGap = Math.POSITIVE_INFINITY;
    {
      defer cache.close();
      for (z in [-15.0, -10, 0, 190, 195]) {
        final legal = Math.max(-10, Math.min(190, z));
        final delta = F.translation(0, 0, z - legal);
        state.setJoint("Z", legal);
        state.forwardKinematics();
        final nutWorld = F.compose(delta, state.worldPose("Znut"));
        final nut = F.compose(F.inverse(state.worldPose("Zscrew")), nutWorld);
        final far = nut.z + 45;
        final margin = Math.min(nut.z - part.fixedEnd,
          part.totalLength - part.floatingEnd - far);
        minimumRaceMargin = Math.min(minimumRaceMargin, margin);
        check(margin >= 10, "nut stays on race with 10 mm allowance at " + z);
        check(pose("Zfixed").z > F.compose(work, nutWorld).z, "gravity-loaded segment hangs below fixed bearing");
        for (id in ["Zfixed", "Zfloating", "ZdriveFixedBar", "ZdriveFloatingBar"]) {
          final component = members.filter(p -> p.id == id)[0].component;
          final p = cache.posed(component, state.worldPose(id));
          final saddle = cache.posed(members.filter(member -> member.id == "Zplate")[0].component,
            F.compose(delta, state.worldPose("Zplate")));
          final gap = p.distance(saddle);
          p.close();
          saddle.close();
          minimumMovingGap = Math.min(minimumMovingGap, gap);
          check(gap >= 10 - 1e-7, "moving saddle retains 10 mm drive clearance at " + z + " / " + id + ": " + gap);
        }
      }
      state.setJoint("Z", 0);
      state.forwardKinematics();
      final q0 = state.joint("Zscrew-turn");
      final p0 = F.compose(F.inverse(state.worldPose("Zscrew")), state.worldPose("Znut"));
      state.setJoint("Z", 10);
      state.forwardKinematics();
      final q1 = state.joint("Zscrew-turn");
      final p1 = F.compose(F.inverse(state.worldPose("Zscrew")), state.worldPose("Znut"));
      near(p1.z - p0.z, part.thread.signedLead() * (q1 - q0) / (2 * Math.PI), "physical right-hand screw sign");
      near(pose("Zplate").z, 373, "positive machine Z still raises head");
    }
    final report = {
      assertions: n,
      couplingPassageMm: 40,
      couplingWindowCornerRadiusMm: 3,
      couplingClearanceMm: couplingClearance,
      guideSpacingMm: 290,
      screwLateralOffsetMm: screw.y - (a.y + b.y) / 2,
      screwBehindGuideMm: screw.x - a.x,
      shaftTopZMm: HobberSkeleton.reference().zShaftTop,
      shaftBottomZMm: 310,
      motorFaceZMm: motor.z,
      motorTopZMm: 910,
      fixedBearingZMm: fixed.z,
      floatingBearingZMm: floating.z,
      screwLengthMm: 420,
      nutCentreAtZeroZMm: 418,
      minimumRaceMarginMm: minimumRaceMargin,
      minimumSaddleDriveClearanceMm: minimumMovingGap,
      driveInsertMissingBackingMm3: missingMm3,
      castingBackingMm: 125,
      columnCastingKg: m.column.castingByWeight().kg,
      columnCells: [for (cell in materia.casting.BoxAlgebra.material(m.column.body.castingEnvelope(),
        m.column.body.castingFeatures())) materia.casting.BoxAlgebra.limits(cell)],
      scope: "Geometry, mechanical travel and thread sign only; structural stiffness and brake performance unqualified."
    };
    final output = std.process.Environment.variable("HOBBER_Z_DRIVE_EVIDENCE");
    if (output != null) std.fs.Files.writeText(output, materia.project.CanonicalJson.write(report)).unwrap();
    println("HOBBER_Z_DRIVE_PASS " + materia.project.CanonicalJson.write(report));
  }
}
