import materia.arch.Plan;
import materia.framing.GeneralRoofFraming;
import materia.framing.GeneralRoofFraming.EndCutKind;
import materia.framing.GeneralRoofFraming.RoofFrameMember;
import materia.framing.GeneralRoofFraming.RoofMemberRole;
import materia.framing.MemberPose.Vec3;
import materia.framing.ResolvedFraming;
import materia.framing.geometry.GeneralRoofGeometry;
import materia.framing.geometry.SolidClashReview;
import materia.framing.geometry.SolidClashReview.ServiceVolume;
import materia.framing.geometry.SolidClashReview.SolidClashOptions;
import materia.framing.geometry.SolidClashReview.WorldBounds;
import std.test.Expect;

function assertWorldSolidMatchesPose(member:RoofFrameMember, solid:materia.cad.modeling.Part):Void {
  Expect.equal(solid.solidCount(), 1);
  final vol = solid.volume();
  Expect.that(vol.isFinite() && vol > 0.0);

  final prof = GeneralRoofGeometry.profileOf(member).unwrap();
  final uncutArea = prof.thickness * (prof.web + 2.0 * (prof.flange - prof.thickness)
    + (prof.lip > 0 ? 2.0 * (prof.lip - prof.thickness) : 0.0));
  final uncutVol = uncutArea * member.length;

  // Square members match analytical channel/track volume; bevel/plumb/mitre cuts trim cleanly inside stock volume.
  if (member.startCut.kind == Square && member.endCut.kind == Square) {
    Expect.that(Math.abs(vol - uncutVol) < Math.max(1.0, uncutVol * 1e-4));
  } else {
    Expect.that(vol < uncutVol + 1e-3);
    Expect.that(vol > uncutVol * 0.2);
  }

  // Actual OCCT solid AABB must lie inside the conservative MemberPose AABB and span a substantial fraction of it.
  final expected = GeneralRoofGeometry.worldBounds(member).unwrap();
  final actual = WorldBounds.fromCadBounds(solid.shape.bounds());
  final tol = 0.25;
  Expect.that(actual.minX >= expected.minX - tol && actual.maxX <= expected.maxX + tol);
  Expect.that(actual.minY >= expected.minY - tol && actual.maxY <= expected.maxY + tol);
  Expect.that(actual.minZ >= expected.minZ - tol && actual.maxZ <= expected.maxZ + tol);
  Expect.that(actual.maxExtent() >= expected.maxExtent() * 0.5);
}

function assertAllRoofSolidsValid(rf:GeneralRoofFraming):Int {
  final built = GeneralRoofGeometry.buildAll(rf).unwrap();
  defer GeneralRoofGeometry.closeAll(built);
  Expect.equal(built.length, rf.members.length);
  for (item in built) assertWorldSolidMatchesPose(item.member, item.solid);
  return built.length;
}

@:test function rectangularHipAndLShapedValleyRoofsBuildValidSolidsMatchingPoseBounds():Void {
  final hipPlan =
    Plan.load('Building "Rect Hip" #1 {
    level "Ground" #10 {
      elevation = 0mm height = 3000mm
      space "Room" #a1 { use = "living" x = 0mm y = 0mm width = 8000mm depth = 5000mm }
    }
    roof "Hip" #r1 { level = "10" form = "hip" ridge = "x" pitch = 30 thickness = 250mm overhang = 400mm }
  }')
    .unwrap();
  final hipFrame = ResolvedFraming(hipPlan.building);
  Expect.equal(hipFrame.generalRoofs.length, 1);
  final hipRf = hipFrame.generalRoofs[0];
  Expect.equal(hipRf.membersByRole(RidgeBeam).length, 1);
  Expect.equal(hipRf.membersByRole(HipRafter).length, 4);
  Expect.equal(hipRf.membersByRole(EaveTrack).length, 4);
  Expect.that(hipRf.membersByRole(CommonRafter).length >= 6);
  Expect.that(hipRf.membersByRole(JackRafter).length >= 16);

  final hipBuilt = assertAllRoofSolidsValid(hipRf);
  Expect.equal(hipBuilt, hipRf.members.length);

  // Verify U-track vs lipped C-channel distinction and compound bevel volume trimming on hip/jack rafters.
  final ridge = hipRf.membersByRole(RidgeBeam)[0];
  final eave = hipRf.membersByRole(EaveTrack)[0];
  final hip = hipRf.membersByRole(HipRafter)[0];
  Expect.equal(GeneralRoofGeometry.isTrackRole(ridge.role), false);
  Expect.equal(GeneralRoofGeometry.isTrackRole(eave.role), true);
  Expect.equal(GeneralRoofGeometry.profileOf(eave).unwrap().lip, 0.0);
  Expect.that(GeneralRoofGeometry.profileOf(ridge).unwrap().lip > 0.0);
  Expect.equal(hip.startCut.kind, CompoundBevel);
  final hipLocal = GeneralRoofGeometry.localSolid(hip).unwrap();
  defer hipLocal.close();
  final hipUncutVol = hip.preset.properties().area * hip.length;
  Expect.that(hipLocal.volume() > 0.0 && hipLocal.volume() < hipUncutVol - 10.0);

  // L-shaped hip/valley roof with ridges, hips, valley rafter, eave tracks and clipped valley jacks.
  final valleyPlan =
    Plan.load('Building "L House" #1 {
    level "Ground" #10 {
      elevation = 0mm height = 3000mm
      space "Main" #a1 { use = "living" x = 0mm y = 0mm width = 8000mm depth = 5000mm }
      space "Wing" #a2 { use = "work" x = 0mm y = 5000mm width = 4000mm depth = 4000mm }
    }
    roof "L Hip" #r1 { level = "10" form = "hip" ridge = "x" pitch = 30 thickness = 250mm overhang = 300mm }
  }')
    .unwrap();
  final valleyFrame = ResolvedFraming(valleyPlan.building);
  Expect.equal(valleyFrame.generalRoofs.length, 1);
  final valleyRf = valleyFrame.generalRoofs[0];
  Expect.that(valleyRf.membersByRole(RidgeBeam).length >= 2);
  Expect.that(valleyRf.membersByRole(HipRafter).length >= 4);
  Expect.that(valleyRf.membersByRole(ValleyRafter).length >= 1);
  final valleyBuilt = assertAllRoofSolidsValid(valleyRf);
  Expect.equal(valleyBuilt, valleyRf.members.length);
}

@:test function shedDormerAndCircularPenetrationSolidsAndExactSolidClashChecks():Void {
  // 1. Shed dormer roof: every main-roof and dormer cheek/front/roof member generates valid 3D OCCT solid.
  final dormerPlan =
    Plan.load('Building "Dormer House" #1 {
    level "Ground" #10 {
      elevation = 0mm height = 3000mm
      space "Hall" #a1 { use = "living" x = 0mm y = 0mm width = 10000mm depth = 8000mm }
    }
    roof "Gable" #r1 {
      level = "10" form = "gable" ridge = "x" pitch = 45 thickness = 250mm overhang = 300mm
      dormer "North dormer" #d1 { x = 5000mm y = 6200mm width = 1600mm depth = 1800mm height = 1100mm form = "shed" pitch = 15 }
    }
  }')
    .unwrap();
  final dormerFrame = ResolvedFraming(dormerPlan.building);
  Expect.equal(dormerFrame.generalRoofs.length, 1);
  final dormerRf = dormerFrame.generalRoofs[0];
  Expect.equal(dormerRf.dormers.length, 1);
  final dormerBuilt = assertAllRoofSolidsValid(dormerRf);
  Expect.equal(dormerBuilt, dormerRf.members.length);

  // 2. Hip roof with a circular penetration: verify valid solids + SolidClashReview.checkFrame.
  final hipVentPlan =
    Plan.load('Building "Hip Vent" #1 {
    level "Ground" #10 {
      elevation = 0mm height = 3000mm
      space "Room" #a1 { use = "living" x = 0mm y = 0mm width = 8000mm depth = 6000mm }
    }
    roof "Hip" #r1 {
      level = "10" form = "hip" ridge = "x" pitch = 30 thickness = 250mm overhang = 400mm
      penetration "Flue" #p1 { kind = "pipe" profile = "circular" x = 4000mm y = 1400mm width = 200mm depth = 200mm height = 600mm thickness = 15mm }
    }
  }')
    .unwrap();
  final hipVentFrame = ResolvedFraming(hipVentPlan.building);
  Expect.equal(hipVentFrame.generalRoofs.length, 1);
  final ventRf = hipVentFrame.generalRoofs[0];
  Expect.equal(ventRf.penetrations.length, 1);
  assertAllRoofSolidsValid(ventRf);

  // Verify frameTargets wires in all generalRoofs members and respects includeGeneralRoofs option.
  final allTargets = SolidClashReview.frameTargets(hipVentFrame);
  Expect.equal(allTargets.length, ventRf.members.length);
  final withoutRoofs = SolidClashReview.frameTargets(hipVentFrame, SolidClashOptions(includeGeneralRoofs: false));
  Expect.equal(withoutRoofs.length, 0);

  // A vertical Ø200 pipe routed cleanly through the framed circular penetration at (4000, 1400) must have 0 clashes!
  final clearPipe = ServiceVolume.pipe("flue-clear", Vec3(4000, 1400, 2600), Vec3(4000, 1400, 4400), 200, {
    segment: 1,
    system: "vent",
    label: "Framed flue pipe",
    level: "10"
  });
  final clearReport = SolidClashReview.checkFrame(hipVentFrame, [clearPipe]).unwrap();
  Expect.equal(clearReport.clashes.length, 0);
  Expect.equal(clearReport.memberCount, ventRf.members.length);

  // A pipe driven right through a hip rafter midpoint must be caught as an exact OCCT solid clash!
  final hipRafter = ventRf.membersByRole(HipRafter)[0];
  final hipMid = hipRafter.pose.toWorld(Vec3(0, hipRafter.length * 0.5, hipRafter.preset.web * 0.5));
  final hipHitPipe = ServiceVolume.pipe("pipe-hit-hip", Vec3(hipMid.x, hipMid.y, hipMid.z - 400),
    Vec3(hipMid.x, hipMid.y, hipMid.z + 400), 100, {
      segment: 1,
      system: "vent",
      label: "Colliding hip pipe",
      level: "10"
    });

  // And a pipe driven straight through a jack rafter midpoint must also be caught!
  final jackRafter = ventRf.membersByRole(JackRafter)[0];
  final jackMid = jackRafter.pose.toWorld(Vec3(0, jackRafter.length * 0.5, jackRafter.preset.web * 0.5));
  final jackHitPipe = ServiceVolume.pipe("pipe-hit-jack", Vec3(jackMid.x, jackMid.y, jackMid.z - 400),
    Vec3(jackMid.x, jackMid.y, jackMid.z + 400), 100, {
      segment: 1,
      system: "vent",
      label: "Colliding jack pipe",
      level: "10"
    });

  final clashReport = SolidClashReview.checkFrame(hipVentFrame, [clearPipe, hipHitPipe, jackHitPipe]).unwrap();
  Expect.that(clashReport.clashes.length >= 2);
  Expect.equal(clashReport.clashes.exists(c -> c.serviceId == "flue-clear"), false);

  final hipClash = clashReport.clashes.find(c -> c.serviceId == "pipe-hit-hip" && c.memberId == hipRafter.id);
  Expect.that(hipClash != null);
  Expect.that((hipClash?.volumeMm3 ?? 0) > 100.0);
  Expect.equal(hipClash?.memberRole ?? "", (HipRafter:String));
  Expect.equal(hipClash?.pieceId ?? "", hipRafter.pieceId(ventRf.roof.spec.level, ventRf.id));

  final jackClash = clashReport.clashes.find(c -> c.serviceId == "pipe-hit-jack" && c.memberId == jackRafter.id);
  Expect.that(jackClash != null);
  Expect.that((jackClash?.volumeMm3 ?? 0) > 100.0);
  Expect.equal(jackClash?.memberRole ?? "", (JackRafter:String));
  Expect.equal(jackClash?.pieceId ?? "", jackRafter.pieceId(ventRf.roof.spec.level, ventRf.id));
}
