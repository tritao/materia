import materia.arch.Plan;
import materia.arch.ServiceLayout;
import materia.framing.FramingMachining.MachiningOperation;
import materia.framing.MemberPose;
import materia.framing.MemberPose.Vec3;
import materia.framing.ResolvedFraming;
import materia.framing.authoring.FramingPipeline;
import materia.framing.geometry.SolidClashReview;
import materia.framing.geometry.SolidClashReview.ServiceVolume;
import materia.framing.geometry.SolidClashReview.SolidClashOptions;
import materia.mep.MepAuthoring;
import std.test.Expect;
import std.time.Instant;

/** Single vertical C90x41x8x1.5 stud along a wall on the X axis, centred at x=1000, y=0, spanning z=0..2700. */
function makeStudPose(x:Float = 1000, y:Float = 0, height:Float = 2700):MemberPose
  return MemberPose.placement(90, 41, height, false, false, false).translated(Vec3(x, y, height / 2));

@:test function punchedServiceHoleClearsPipeWithoutFalsePositive():Void {
  final pose = makeStudPose(1000, 0, 2700);
  final stud = SolidClashReview.profileTarget({
    pieceId: "10/w1/stud/1",
    storeyId: "10",
    hostId: "w1",
    memberId: "stud/1",
    role: "stud"
  }, {
    web: 90,
    flange: 41,
    lip: 8,
    thickness: 1.5,
    length: 2700
  }, [
    MachiningOperation(ServiceHole, 1400, diameter: 60),
    MachiningOperation(ServiceHole, 900, diameter: 60)
  ], pose);

  // Two Ø40 pipes passing cleanly through the two Ø60 web holes (10 mm radial clearance all around).
  final upperPipe = ServiceVolume.pipe("cold-1", Vec3(700, 0, 1400), Vec3(1300, 0, 1400), 40, {
    segment: 1,
    system: "cold",
    label: "Upper feed",
    level: "10"
  });
  final lowerPipe = ServiceVolume.pipe("hot-1", Vec3(700, 0, 900), Vec3(1300, 0, 900), 40, {
    segment: 1,
    system: "hot",
    label: "Lower feed",
    level: "10"
  });
  // A third pipe far away should be culled in broadphase without building any solid.
  final distantPipe = ServiceVolume.pipe("waste-1", Vec3(700, 0, 3200), Vec3(1300, 0, 3200), 50, {
    segment: 1,
    system: "waste",
    label: "Overhead",
    level: "10"
  });

  final report = SolidClashReview.check([stud], [upperPipe, lowerPipe, distantPipe]).unwrap();
  Expect.equal(report.clashes.length, 0);
  Expect.equal(report.clearedByMachining.length, 2);
  Expect.equal(report.broadphasePairs, 2);
  Expect.equal(report.broadphaseOnly, 0);
  // Both pipes hit the same stud in broadphase, yet the machined stud solid is cached and built once.
  Expect.equal(report.builtMemberSolids, 1);
  Expect.equal(report.builtServiceSolids, 2);

  // Expected unmachined web intersection for a Ø40 pipe through a 1.5 mm web: pi * 20^2 * 1.5 = 1884.9556 mm^3.
  final expectedCleared = Math.PI * 20 * 20 * 1.5;
  for (cleared in report.clearedByMachining) {
    Expect.equal(cleared.pieceId, "10/w1/stud/1");
    Expect.equal(cleared.hostId, "w1");
    Expect.equal(cleared.operations.length, 1);
    Expect.equal(cleared.operations[0], ServiceHole);
    Expect.that(Math.abs(cleared.clearedVolumeMm3 - expectedCleared) < 0.5);
  }

  final csv = report.csv();
  Expect.that(csv.contains("cleared_by_machining,cold-1,1,cold,10/w1/stud/1"));
  Expect.that(csv.contains("WEB_SERVICE_HOLE"));
  Expect.that(report.summary().contains("0 clashes, 2 cleared by machining"));
}

@:test function offCenterPipeClipsStudWebWithAccurateVolumeAndPenetration():Void {
  final pose = makeStudPose(1000, 0, 2700);
  final stud = SolidClashReview.profileTarget({
    pieceId: "10/w1/stud/1",
    storeyId: "10",
    hostId: "w1",
    memberId: "stud/1",
    role: "stud"
  }, {
    web: 90,
    flange: 41,
    lip: 8,
    thickness: 1.5,
    length: 2700
  }, [
    MachiningOperation(ServiceHole, 1400, diameter: 60)
  ], pose);

  // Hole spans z in [1370, 1430] (R=30). Pipe radius is 20, centred at z=1420 -> spans [1400, 1440],
  // clipping the solid web above the hole rim by exactly 10.0 mm.
  final pipe = ServiceVolume.pipe("cold-hit", Vec3(700, 0, 1420), Vec3(1300, 0, 1420), 40, {
    segment: 2,
    system: "cold",
    label: "Misaligned feed",
    level: "10"
  });

  final report = SolidClashReview.check([stud], [pipe]).unwrap();
  Expect.equal(report.clashes.length, 1);
  Expect.equal(report.clearedByMachining.length, 0);
  Expect.equal(report.broadphasePairs, 1);
  Expect.equal(report.builtMemberSolids, 1);

  final hit = report.clashes[0];
  Expect.equal(hit.serviceId, "cold-hit");
  Expect.equal(hit.serviceSegment, 2);
  Expect.equal(hit.serviceSystem, "cold");
  Expect.equal(hit.pieceId, "10/w1/stud/1");
  Expect.equal(hit.hostId, "w1");
  Expect.equal(hit.memberId, "stud/1");
  Expect.equal(hit.memberRole, "stud");

  // Exact analytical overlap area between circle (r=20, c=1420) and exterior of hole (R=30, c=1400):
  // Circle intersection distance d = 20. Lens area A_lens -> overlap area = pi*r^2 - A_lens.
  // The two circle cusps lie at z = 1400 + (d^2 + R^2 - r^2) / (2*d) = 1422.5, so the crescent
  // spans z in [1422.5, 1440.0] (height 17.5 mm, radial rim clip 10.0 mm above the hole apex 1430.0).
  final r = 20.0;
  final bigR = 30.0;
  final d = 20.0;
  final cuspZ = 1400.0 + (d * d + bigR * bigR - r * r) / (2 * d);
  final lens = r * r * Math.acos((d * d + r * r - bigR * bigR) / (2 * d * r))
    + bigR * bigR * Math.acos((d * d + bigR * bigR - r * r) / (2 * d * bigR))
    - 0.5 * Math.sqrt((-d + r + bigR) * (d + r - bigR) * (d - r + bigR) * (d + r + bigR));
  final expectedVolume = (Math.PI * r * r - lens) * 1.5;
  Expect.that(hit.volumeMm3 > 0);
  Expect.that(Math.abs(hit.volumeMm3 - expectedVolume) < 1.0);
  Expect.that(Math.abs(hit.penetrationMm - (1440.0 - cuspZ)) < 0.05);
  Expect.that(Math.abs(hit.bounds.sizeX() - 1.5) < 0.01);
  Expect.that(Math.abs(hit.bounds.maxZ - 1440.0) < 0.01);
  Expect.that(Math.abs(hit.bounds.minZ - cuspZ) < 0.05);

  // Also verify exact 10.0 mm penetration depth when clipping the straight outer face of the stud (y = 45).
  final edgePipe = ServiceVolume.pipe("cold-edge", Vec3(700, 55, 2000), Vec3(1300, 55, 2000), 40, {
    segment: 3,
    system: "cold",
    level: "10"
  });
  final edgeReport = SolidClashReview.check([stud], [edgePipe]).unwrap();
  Expect.equal(edgeReport.clashes.length, 1);
  Expect.that(Math.abs(edgeReport.clashes[0].penetrationMm - 10.0) < 0.05);

  final clashesCsv = report.clashesCsv();
  Expect.that(clashesCsv.contains("cold-hit,2,cold,10/w1/stud/1"));
  Expect.that(hit.detail().contains("cold-hit#2 vs 10/w1/stud/1"));
}

@:test function notchClearanceVsFlangeAndLipHits():Void {
  // Horizontal track along world X=0..1200, web on z=0..1.5 (y in [-45, 45]), flanges up to z=41, lips on z=39.5..41.
  // MemberPose.placement(web=90, flange=41, length=1200, horizontal=true, flipped=false, verticalWall=false):
  // xDirection = -Y (maps local x 0..90 to world y +45..-45), yDirection = +X (maps local y 0..1200 to world x 0..1200),
  // normal = +Z (maps local z 0..41 to world z 0..41).
  final pose = MemberPose.placement(90, 41, 1200, true, false, false).translated(Vec3(600, 0, 20.5));
  final track = SolidClashReview.profileTarget({
    pieceId: "10/w1/track/1",
    storeyId: "10",
    hostId: "w1",
    memberId: "track/1",
    role: "bottom-track"
  }, {
    web: 90,
    flange: 41,
    lip: 8,
    thickness: 1.5,
    length: 1200
  }, [
    MachiningOperation(WebNotch, 400, length: 80),
    MachiningOperation(LipNotch, 800, length: 80, step: 3)
  ], pose);

  // 1. Vertical 40x40 rectangular duct passing cleanly through the 80 mm WebNotch at x=440.
  final webNotchDuct = ServiceVolume.duct("duct-web-clear", Vec3(440, 0, -50), Vec3(440, 0, 100), {
    width: 40,
    height: 40,
    up: Vec3.Y
  }, {
    segment: 1,
    system: "extract"
  });
  // 2. Same duct shifted to x=200 where the web is unnotched -> solid clash (40 * 40 * 1.5 = 2400 mm^3).
  final unnotchedWebDuct = ServiceVolume.duct("duct-web-hit", Vec3(200, 0, -50), Vec3(200, 0, 100), {
    width: 40,
    height: 40,
    up: Vec3.Y
  }, {
    segment: 1,
    system: "extract"
  });
  // 3. Horizontal conduit running across the lip plane (z=40.25) at x=840, right through the LipNotch (y=40..44 & -44..-40),
  //    stopping clear of the vertical flanges (y in [-41, 41], wait: outer flanges are at y=+-45..+-43.5, lips at +-43.5..+-37).
  final lipNotchBox = ServiceVolume.box("conduit-lip-clear", Vec3(820, 38, 39), Vec3(40, 5, 10), segment: 0,
    system: "electrical");
  // 4. Same box shifted to x=620 where the lip is unnotched -> clips the lip (5 mm * 40 mm * 1.5 mm = 300 mm^3).
  final unnotchedLipBox = ServiceVolume.box("conduit-lip-hit", Vec3(620, 38, 39), Vec3(40, 5, 10), segment: 0,
    system: "electrical");
  // 5. Pipe grazing the unnotched side flange (y in [43.5, 45.0]) at x=1000, z=20.
  final flangeHitPipe = ServiceVolume.pipe("pipe-flange-hit", Vec3(1000, 40, 20), Vec3(1000, 80, 20), 16, {
    segment: 1,
    system: "cold"
  });
  // 6. Small pipe running along the open C-channel interior away from web/flanges/lips/notches -> broadphaseOnly.
  final openCavityPipe = ServiceVolume.pipe("pipe-open-cavity", Vec3(100, 0, 20), Vec3(300, 0, 20), 12, {
    segment: 1,
    system: "telecom"
  });
  // 7. Oriented box rotated around Z grazing the unnotched flange vs clearing it.
  final rotPose = MemberPose(Vec3(1080, 48, 20), Vec3(1, 1, 0), Vec3.Z);
  final rotatedBoxHit = ServiceVolume.orientedBox("box-rot-hit", rotPose, Vec3(12, 12, 12), segment: 0,
    system: "electrical");

  final report = SolidClashReview.check([track], [
    webNotchDuct,
    unnotchedWebDuct,
    lipNotchBox,
    unnotchedLipBox,
    flangeHitPipe,
    openCavityPipe,
    rotatedBoxHit
  ]).unwrap();

  Expect.equal(report.broadphasePairs, 7);
  Expect.equal(report.builtMemberSolids, 1);
  Expect.equal(report.clashes.length, 4);
  Expect.equal(report.clearedByMachining.length, 2);
  Expect.equal(report.broadphaseOnly, 1);

  final rotHit = report.clashes.find(c -> c.serviceId == "box-rot-hit");
  Expect.that(rotHit != null);
  if (rotHit != null) Expect.that(rotHit.volumeMm3 > 0);

  final webClear = report.clearedByMachining.find(c -> c.serviceId == "duct-web-clear");
  Expect.that(webClear != null);
  if (webClear != null) {
    Expect.that(webClear.operations.contains(WebNotch));
    Expect.that(Math.abs(webClear.clearedVolumeMm3 - 2400.0) < 0.5);
  }

  final lipClear = report.clearedByMachining.find(c -> c.serviceId == "conduit-lip-clear");
  Expect.that(lipClear != null);
  if (lipClear != null) {
    Expect.that(lipClear.operations.contains(LipNotch));
    Expect.that(Math.abs(lipClear.clearedVolumeMm3 - 300.0) < 0.5);
  }

  final webHit = report.clashes.find(c -> c.serviceId == "duct-web-hit");
  Expect.that(webHit != null);
  if (webHit != null) Expect.that(Math.abs(webHit.volumeMm3 - 2400.0) < 0.5);

  final lipHit = report.clashes.find(c -> c.serviceId == "conduit-lip-hit");
  Expect.that(lipHit != null);
  if (lipHit != null) Expect.that(Math.abs(lipHit.volumeMm3 - 300.0) < 0.5);

  final flangeHit = report.clashes.find(c -> c.serviceId == "pipe-flange-hit");
  Expect.that(flangeHit != null);
  if (flangeHit != null) {
    final expectedFlangeVol = Math.PI * 8 * 8 * 1.5;
    Expect.that(Math.abs(flangeHit.volumeMm3 - expectedFlangeVol) < 0.5);
    Expect.that(Math.abs(flangeHit.penetrationMm - 5.0) < 0.05);
  }
}

@:test function authoredMachiningWallClearsStudAndTrackServiceRuns():Void {
  final plan = Plan.load(Embed.text("../../../examples/authored-machining.hxon")).unwrap();
  final frame = ResolvedFraming(plan.building);
  Expect.equal(frame.walls.length, 1);

  // authored-machining.hxon has:
  // - studServiceRun #e21: from=3450mm to=5100mm elevation=1400mm (punches Ø120 web service holes in studs!)
  // - trackServiceRun #e22: along=4300mm from=2105mm to=2120mm (punches Ø120 web service hole in window header!)
  final services = [
    ServiceVolume.pipe("horiz-run", Vec3(3450, 0, 1400), Vec3(5100, 0, 1400), 40, {segment: 1, system: "cold"}),
    ServiceVolume.pipe("header-riser", Vec3(4300, 0, 2000), Vec3(4300, 0, 2250), 40, {segment: 1, system: "waste"})
  ];

  final report = SolidClashReview.checkWall(frame.walls[0], services).unwrap();
  Expect.equal(report.clashes.length, 0);
  // The horizontal pipe crosses the window jamb/king studs (with punched holes), and the riser crosses the punched header.
  Expect.that(report.clearedByMachining.length >= 2);
  Expect.that(report.clearedByMachining.exists(c -> c.serviceId == "horiz-run" && c.operations.contains(ServiceHole)));
  Expect.that(report.clearedByMachining.exists(c -> c.serviceId == "header-riser"
    && c.operations.contains(ServiceHole)));

  // Top-track has authored end chamfers (#e23) at both ends (x=0 and x=6000); a small vertical pipe through the
  // chamfered start corner clears the track via Chamfer machining, whereas the same pipe moved inward hits the web.
  final chamferClear = ServiceVolume.pipe("chamfer-clear", Vec3(5, 0, 2900), Vec3(5, 0, 3050), 6, {
    segment: 1,
    system: "telecom"
  });
  final chamferReport = SolidClashReview.checkWall(frame.walls[0], [chamferClear]).unwrap();
  Expect.that(chamferReport.clearedByMachining.exists(c -> c.memberId == "top-track"
    && c.operations.contains(Chamfer)));

  // Now shift the horizontal pipe up to z=1600 where there is NO service hole -> real solid clashes with the same studs.
  final misaligned = [
    ServiceVolume.pipe("horiz-bad", Vec3(3450, 0, 1600), Vec3(5100, 0, 1600), 40, {segment: 1, system: "cold"})
  ];
  final badReport = SolidClashReview.checkFrame(frame, misaligned).unwrap();
  Expect.that(badReport.clashes.length >= 2);
  for (clash in badReport.clashes) {
    Expect.that(clash.volumeMm3 > 1000);
    Expect.that(clash.penetrationMm > 1.0);
  }
}

@:test function realHouseHousingT2ExactSolidClashReview():Void {
  final plan = FramingPipeline.loadFile("../../examples/housing-t2.hxon",
    extensions: MepAuthoring.extensions()).unwrap();
  final frame = ResolvedFraming(plan.building);
  final segments = ServiceLayout.resolve(plan).unwrap();

  final services:Array<ServiceVolume> = [
    for (s in segments) ServiceVolume.pipe(s.id, Vec3(s.a.x, s.a.y, s.a.z), Vec3(s.b.x, s.b.y, s.b.z),
      s.diameter * 1.0, {segment: s.index, system: s.system, label: s.label, level: s.a.level})
  ];
  for (box in SolidClashReview.serviceBoxVolumes(plan.building)) services.push(box);

  final start = Instant.now();
  final report = SolidClashReview.checkFrame(frame, services).unwrap();
  final elapsedMs = start.elapsed() * 1000;

  Expect.that(report.memberCount > 100);
  Expect.that(report.serviceCount > 30);
  // Canonical T2 house has zero solid clashes between services/boxes and framing steel.
  Expect.equal(report.clashes.length, 0);
  // Broadphase eliminates almost all pairs so only a tiny fraction of solids need to be built.
  Expect.that(report.builtMemberSolids < report.memberCount / 4);
  // Should complete quickly (well under 5 seconds even on debug host).
  Expect.that(elapsedMs < 5000);

  // Inject one intentional service pipe directly through an existing wall stud and verify detection.
  final wallRun = frame.walls[0];
  final studEntry = wallRun.schedule.find(e -> e.member.role == "stud")
    ?? throw Exception("Expected at least one stud in housing-t2");
  final studCenter = MemberPose.wallPoint(wallRun.wall, wallRun.storey, studEntry.member.centerX(),
    studEntry.member.component.offset, studEntry.member.centerZ());
  final probeDelta = wallRun.wall.vertical ? Vec3(0, 120, 0) : Vec3(120, 0, 0);
  final intruder = ServiceVolume.pipe("probe-clash", studCenter.subtract(probeDelta), studCenter.add(probeDelta), 32, {
    segment: 1,
    system: "cold",
    level: wallRun.storey.id
  });

  final probeReport = SolidClashReview.checkFrame(frame, [intruder]).unwrap();
  Expect.that(probeReport.clashes.length >= 1);
  Expect.that(probeReport.clashes.exists(c -> c.pieceId == studEntry.member.pieceId(wallRun.storey.id, wallRun.wall.id)
    && c.volumeMm3 > 0));
}

@:test function validatesBadInputsWithResultErr():Void {
  final pose = makeStudPose();
  final stud = SolidClashReview.profileTarget({
    pieceId: "10/w1/stud/1",
    storeyId: "10",
    hostId: "w1",
    memberId: "stud/1",
    role: "stud"
  }, {
    web: 90,
    flange: 41,
    lip: 8,
    thickness: 1.5,
    length: 2700
  }, [], pose);

  final zeroPipe = ServiceVolume.pipe("p0", Vec3(0, 0, 0), Vec3(0, 0, 0), 25);
  Expect.that(SolidClashReview.check([stud], [zeroPipe]).isErr());

  final negDiam = ServiceVolume.pipe("p1", Vec3(0, 0, 0), Vec3(100, 0, 0), -10);
  Expect.that(SolidClashReview.check([stud], [negDiam]).isErr());

  final badBox = ServiceVolume.box("b0", Vec3(0, 0, 0), Vec3(100, 0, 50));
  Expect.that(SolidClashReview.check([stud], [badBox]).isErr());

  final parallelUpDuct = ServiceVolume.duct("d0", Vec3(0, 0, 0), Vec3(0, 0, 500), {
    width: 40,
    height: 40,
    up: Vec3.Z
  });
  Expect.that(SolidClashReview.check([stud], [parallelUpDuct]).isErr());

  final badTolerance = SolidClashOptions(volumeTolerance: -1.0);
  Expect.that(SolidClashReview.check([stud], [], badTolerance).isErr());
}
