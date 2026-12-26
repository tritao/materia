import framingkit.ConnectionAudit;
import framingkit.GeneralRoofFraming;
import framingkit.GeneralRoofFraming.EndCutKind;
import framingkit.GeneralRoofFraming.GeneralRoofOptions;
import framingkit.GeneralRoofFraming.RoofConnectionKind;
import framingkit.GeneralRoofFraming.RoofFrameMember;
import framingkit.GeneralRoofFraming.RoofMemberRole;
import framingkit.ManufacturingAudit;
import framingkit.MemberPose;
import framingkit.MemberPose.Vec3;
import framingkit.PieceIdentity;
import framingkit.ResolvedFraming;
import projectkit.authoring.DocumentVariant;
import std.test.Expect;
import framingkit.authoring.FramingPipeline;

function near(a:Float, b:Float, tol:Float = 1e-6):Void Expect.that(Math.abs(a - b) < tol);

function nearVec(a:Vec3, b:Vec3, tol:Float = 1e-6):Void {
  near(a.x, b.x, tol);
  near(a.y, b.y, tol);
  near(a.z, b.z, tol);
}

function assertPoseValid(m:RoofFrameMember):Void {
  final pose:MemberPose = m.pose;
  near(pose.xDirection.length(), 1.0, 1e-9);
  near(pose.yDirection.length(), 1.0, 1e-9);
  near(pose.normal.length(), 1.0, 1e-9);
  near(pose.xDirection.dot(pose.yDirection), 0.0, 1e-9);
  near(pose.xDirection.dot(pose.normal), 0.0, 1e-9);
  near(pose.yDirection.dot(pose.normal), 0.0, 1e-9);
  nearVec(pose.xDirection.cross(pose.yDirection), pose.normal, 1e-9);
  nearVec(pose.toWorld(Vec3.ZERO), m.start, 1e-6);
  nearVec(pose.toWorld(new Vec3(0, m.length, 0)), m.end, 1e-6);
  final probe = new Vec3(14.5, m.length * 0.37, -8.25);
  nearVec(pose.toLocal(pose.toWorld(probe)), probe, 1e-6);
}

function assertSingleOwnerEdgesAndUniqueIds(rf:GeneralRoofFraming):Void {
  // Every shared edge in RoofTopology owns at most one (in fact exactly one) joint member on its ownerFace.
  for (edge in rf.topology.sharedEdges()) {
    final matching = rf.members.filter(m -> m.edgeIndex == edge.index);
    Expect.equal(matching.length, 1);
    Expect.equal(matching[0].faceIndex, edge.ownerFace);
    final viaHelper = rf.jointMemberForEdge(edge.index);
    Expect.that(viaHelper != null);
    Expect.equal(viaHelper?.id ?? "", matching[0].id);
  }
  // Every perimeter edge owns at most one rim track.
  for (edge in rf.topology.perimeterEdges()) {
    final matching = rf.members.filter(m -> m.edgeIndex == edge.index);
    Expect.equal(matching.length, 1);
    Expect.equal(matching[0].faceIndex, edge.ownerFace);
  }
  // Globally unique deterministic physical piece IDs.
  final ids = rf.pieceIds();
  Expect.equal(ids.length, rf.members.length);
  final seen:Map<String, Bool> = [];
  for (id in ids) {
    Expect.that(!seen.exists(id));
    seen.set(id, true);
    Expect.that(!PieceIdentity.segment(id).contains("/"));
  }
  // Re-resolving reproduces exact same IDs and lengths.
  final repeat = GeneralRoofFraming.resolve(rf.roof, rf.options);
  Expect.equal(repeat.members.length, rf.members.length);
  for (i in 0...rf.members.length) {
    Expect.equal(repeat.members[i].id, rf.members[i].id);
    near(repeat.members[i].length, rf.members[i].length, 1e-9);
  }
  // Orthonormal right-handed world MemberPose on every member.
  for (m in rf.members) assertPoseValid(m);
}

function assertCleanRoofConnectivity(frame:ResolvedFraming, rf:GeneralRoofFraming):ConnectionAudit {
  final audit = new ConnectionAudit(frame);
  Expect.equal(audit.errors, 0);
  Expect.equal(audit.findings.filter(f -> f.code == "DISCONNECTED_GROUP").length, 0);
  Expect.equal(audit.findings.filter(f -> f.code == "ISOLATED_MEMBER").length, 0);
  Expect.equal(audit.verifiedPins, rf.connections.length);
  for (m in rf.members) {
    final key = rf.id + "/" + m.id;
    Expect.that(audit.hasMember(key));
    final axis = audit.memberAxis(key);
    Expect.equal(axis.length, 2);
    nearVec(Vec3.fromVertex(axis[0]), m.start, 1e-6);
    nearVec(Vec3.fromVertex(axis[1]), m.end, 1e-6);
  }
  final mfg = ManufacturingAudit.resolve(frame);
  Expect.equal(mfg.pieceIds().length, mfg.totalMembers());
  Expect.that(mfg.members >= rf.members.length);
  near(rf.totalKg(), mfg.kg, 1e-6);
  return audit;
}

@:test function rectangularHipRoofFramesRidgeHipsAndClippedJackRafters():Void {
  final plan =
    FramingPipeline.load('Building "Rect Hip" #1 {
    level "Ground" #10 {
      elevation = 0mm height = 3000mm
      space "Room" #a1 { use = "living" x = 0mm y = 0mm width = 8000mm depth = 5000mm }
    }
    roof "Hip" #r1 { level = "10" form = "hip" ridge = "x" pitch = 30 thickness = 250mm overhang = 400mm }
  }')
    .unwrap();
  final frame = new ResolvedFraming(plan.building);
  Expect.equal(frame.cassettes.length, 0);
  Expect.equal(frame.generalRoofs.length, 1);
  final rf = frame.generalRoofs[0];
  Expect.equal(rf.topology.faces.length, 4);
  Expect.equal(rf.membersByRole(RidgeBeam).length, 1);
  Expect.equal(rf.membersByRole(HipRafter).length, 4);
  Expect.equal(rf.membersByRole(ValleyRafter).length, 0);
  Expect.equal(rf.membersByRole(EaveTrack).length, 4);
  final commons = rf.membersByRole(CommonRafter);
  final jacks = rf.membersByRole(JackRafter);
  Expect.that(commons.length >= 6);
  Expect.that(jacks.length >= 16);

  // Common rafters run full slope width; clipped jack rafters never exceed full slope, include short wing jacks,
  // and carry compound bevel end cuts where meeting hips.
  final fullSlope = rf.topology.face(1).width;
  for (c in commons) near(c.length, fullSlope, 1e-3);
  var strictlyShorterJacks = 0;
  for (j in jacks) {
    Expect.that(j.length <= fullSlope + 1e-3);
    if (j.length < fullSlope - 1.0) strictlyShorterJacks++;
    Expect.that(j.endCut.kind == CompoundBevel || j.startCut.kind == CompoundBevel);
    Expect.that(j.endCut.bevelDeg > 10 && j.endCut.bevelDeg < 80);
  }
  Expect.that(strictlyShorterJacks >= 14);

  // Required connection kinds are registered.
  Expect.that(rf.connections.exists(c -> c.kind == HipToRidge));
  Expect.that(rf.connections.exists(c -> c.kind == FaceToHip));
  Expect.that(rf.connections.exists(c -> c.kind == JackToHip));
  Expect.that(rf.connections.exists(c -> c.kind == RafterToRidge));
  Expect.that(rf.connections.exists(c -> c.kind == RafterToEave));

  assertSingleOwnerEdgesAndUniqueIds(rf);
  assertCleanRoofConnectivity(frame, rf);
  Expect.that(rf.report().contains("hip-rafter"));

  // Removing a connection must be caught by ConnectionAudit.
  final removed = rf.connections.pop();
  Expect.that(removed != null);
  final broken = new ConnectionAudit(frame);
  Expect.equal(broken.errors, 1);
  Expect.that(broken.findings.exists(f -> f.code == "MISSING_FASTENER"));
}

@:test function squarePyramidHipRoofConnectsFourHipsAtApex():Void {
  final plan =
    FramingPipeline.load('Building "Pyramid" #1 {
    level "Ground" #10 {
      elevation = 0mm height = 3000mm
      space "Square" #a1 { use = "living" x = 0mm y = 0mm width = 6000mm depth = 6000mm }
    }
    roof "Pyramid" #r1 { level = "10" form = "hip" ridge = "x" pitch = 35 thickness = 200mm overhang = 300mm }
  }')
    .unwrap();
  final frame = new ResolvedFraming(plan.building);
  Expect.equal(frame.generalRoofs.length, 1);
  final rf = frame.generalRoofs[0];
  Expect.equal(rf.membersByRole(RidgeBeam).length, 0);
  Expect.equal(rf.membersByRole(HipRafter).length, 4);
  Expect.equal(rf.membersByRole(EaveTrack).length, 4);
  Expect.that(rf.membersByRole(JackRafter).length >= 20);
  Expect.that(rf.connections.exists(c -> c.kind == HipToHip));
  Expect.that(rf.connections.exists(c -> c.kind == JackToHip));

  assertSingleOwnerEdgesAndUniqueIds(rf);
  assertCleanRoofConnectivity(frame, rf);
}

@:test function lShapedValleyRoofFramesRidgesHipsValleyAndClippedValleyJacks():Void {
  final plan =
    FramingPipeline.load('Building "L House" #1 {
    level "Ground" #10 {
      elevation = 0mm height = 3000mm
      space "Main" #a1 { use = "living" x = 0mm y = 0mm width = 8000mm depth = 5000mm }
      space "Wing" #a2 { use = "work" x = 0mm y = 5000mm width = 4000mm depth = 4000mm }
    }
    roof "L Hip" #r1 { level = "10" form = "hip" ridge = "x" pitch = 30 thickness = 250mm overhang = 300mm }
  }')
    .unwrap();
  final frame = new ResolvedFraming(plan.building);
  Expect.equal(frame.generalRoofs.length, 1);
  final rf = frame.generalRoofs[0];
  Expect.that(rf.membersByRole(RidgeBeam).length >= 2);
  Expect.that(rf.membersByRole(HipRafter).length >= 4);
  Expect.that(rf.membersByRole(ValleyRafter).length >= 1);
  Expect.that(rf.membersByRole(EaveTrack).length >= 6);

  // Valley jack rafters connect directly to the single-owner valley rafter with compound bevel end cuts.
  final valleyConns = rf.connections.filter(c -> c.kind == JackToValley);
  Expect.that(valleyConns.length >= 2);
  for (vc in valleyConns) {
    final jack = rf.members.find(m -> m.id == vc.firstMember) ?? throw new Exception("Missing valley jack");
    Expect.equal(jack.role, JackRafter);
    Expect.that(jack.startCut.kind == CompoundBevel || jack.endCut.kind == CompoundBevel);
  }
  Expect.that(rf.connections.exists(c -> c.kind == FaceToValley));
  Expect.that(rf.connections.exists(c -> c.kind == ValleyToRidge || c.kind == ValleyToHip));

  assertSingleOwnerEdgesAndUniqueIds(rf);
  assertCleanRoofConnectivity(frame, rf);
}

@:test function circularRoofPenetrationFramesDoubledTrimmersHeadersAndEnforcesClearance():Void {
  final source =
    'Building "Vent House" #1 {
    level "Ground" #10 {
      elevation = 0mm height = 3000mm
      space "Hall" #a1 { use = "living" x = 0mm y = 0mm width = 8000mm depth = 6000mm }
    }
    roof "Gable" #r1 {
      level = "10" form = "gable" ridge = "x" pitch = 30 thickness = 250mm overhang = 300mm
      penetration "Flue" #p1 { kind = "vent" profile = "circular" x = 4000mm y = 1600mm width = 250mm depth = 250mm height = 600mm thickness = 20mm }
    }
  }';
  final plan = FramingPipeline.load(source).unwrap();
  final frame = new ResolvedFraming(plan.building);
  Expect.equal(frame.generalRoofs.length, 1);
  final rf = frame.generalRoofs[0];
  Expect.equal(rf.penetrations.length, 1);
  final pf = rf.penetrations[0];
  Expect.that(pf.round);
  near(pf.diameter, 250.0);
  near(pf.clearance, 25.0);
  Expect.equal(pf.trimmers.length, 4);
  Expect.equal(pf.headers.length, 2);
  // Square framed opening clears diameter + 2 * clearance horizontally and slope-projected vertically.
  Expect.that(pf.clearMaxU - pf.clearMinU >= 250.0 + 50.0 - 1e-6);
  Expect.that(pf.clearMaxV - pf.clearMinV > pf.clearMaxU - pf.clearMinU);

  // No rafter may cross inside the framed circular penetration clear opening.
  final hostFace = rf.topology.face(pf.faceIndex);
  for (m in rf.membersOnFace(pf.faceIndex)) {
    if (m.role != CommonRafter && m.role != JackRafter) continue;
    final ls = hostFace.toLocal(m.start), le = hostFace.toLocal(m.end);
    final insideU = ls.x > pf.clearMinU + 1.0 && ls.x < pf.clearMaxU - 1.0;
    if (insideU) {
      final minV = Math.min(ls.y, le.y), maxV = Math.max(ls.y, le.y);
      Expect.that(maxV <= pf.clearMinV + 1e-3 || minV >= pf.clearMaxV - 1e-3);
    }
  }
  Expect.that(rf.connections.exists(c -> c.kind == HeaderToTrimmer));
  Expect.equal(rf.membersForOpening("p1").length, 6);
  Expect.that(rf.connectionsForMember(pf.headers[0]).length >= 4);

  assertSingleOwnerEdgesAndUniqueIds(rf);
  assertCleanRoofConnectivity(frame, rf);

  // Displacing a connection bore station must be caught by ConnectionAudit as HOLE_MISMATCH.
  final firstHeader = rf.members.find(m -> m.id == pf.headers[0]) ?? throw new Exception("Missing header");
  final originalOp = firstHeader.operations[0];
  firstHeader.operations[0] = originalOp.with(station: originalOp.station + 2.0);
  final displaced = new ConnectionAudit(frame);
  Expect.that(displaced.errors > 0);
  Expect.that(displaced.findings.exists(f -> f.code == "HOLE_MISMATCH"));
  firstHeader.operations[0] = originalOp;
  Expect.equal(new ConnectionAudit(frame).errors, 0);

  // Circular penetration on a hip roof trapezoidal face also frames and connects cleanly.
  final hipVent =
    FramingPipeline.load('Building "Hip Vent" #1 {
    level "Ground" #10 {
      elevation = 0mm height = 3000mm
      space "Room" #a1 { use = "living" x = 0mm y = 0mm width = 8000mm depth = 6000mm }
    }
    roof "Hip" #r1 {
      level = "10" form = "hip" ridge = "x" pitch = 30 thickness = 250mm overhang = 400mm
      penetration "Pipe" #p2 { kind = "pipe" profile = "circular" x = 4000mm y = 1400mm width = 200mm depth = 200mm height = 500mm thickness = 15mm }
    }
  }')
    .unwrap();
  final hipFrame = new ResolvedFraming(hipVent.building);
  Expect.equal(hipFrame.generalRoofs.length, 1);
  Expect.equal(hipFrame.generalRoofs[0].penetrations.length, 1);
  assertSingleOwnerEdgesAndUniqueIds(hipFrame.generalRoofs[0]);
  assertCleanRoofConnectivity(hipFrame, hipFrame.generalRoofs[0]);

  // Rejected clearance case 1: penetration framing clearance below minimum 10 mm.
  final tooTight = GeneralRoofFraming.resolveResult(plan.building.roofs[0],
    new GeneralRoofOptions(penetrationClearance: 5));
  Expect.that(tooTight.isErr());

  // Rejected clearance case 2: circular penetration placed too close to eave for lower header clearance.
  final nearEave = FramingPipeline.load(source.replace("y = 1600mm", "y = -50mm")).unwrap().building.roofs[0];
  final badMargin = GeneralRoofFraming.resolveResult(nearEave);
  Expect.that(badMargin.isErr());
}

@:test function shedDormerFramesCheekFrontRoofMainOpeningAndMirroredOrientations():Void {
  final northSource =
    'Building "Dormer House" #1 {
    level "Ground" #10 {
      elevation = 0mm height = 3000mm
      space "Hall" #a1 { use = "living" x = 0mm y = 0mm width = 10000mm depth = 8000mm }
    }
    roof "Gable" #r1 {
      level = "10" form = "gable" ridge = "x" pitch = 45 thickness = 250mm overhang = 300mm
      dormer "North dormer" #d1 { x = 5000mm y = 6200mm width = 1600mm depth = 1800mm height = 1100mm form = "shed" pitch = 15 }
    }
  }';
  // Mirror across ridge onto south slope (y = 1800mm instead of y = 6200mm).
  final southSource = northSource.replace("y = 6200mm", "y = 1800mm").replace("North dormer", "South dormer");
  // Rotate ridge by 90 degrees (ridge = "y", dormer on east slope).
  final eastSource =
    'Building "Dormer East" #1 {
    level "Ground" #10 {
      elevation = 0mm height = 3000mm
      space "Hall" #a1 { use = "living" x = 0mm y = 0mm width = 8000mm depth = 10000mm }
    }
    roof "Gable" #r1 {
      level = "10" form = "gable" ridge = "y" pitch = 45 thickness = 250mm overhang = 300mm
      dormer "East dormer" #d1 { x = 6200mm y = 5000mm width = 1600mm depth = 1800mm height = 1100mm form = "shed" pitch = 15 }
    }
  }';

  final results:Array<GeneralRoofFraming> = [];
  for (src in [northSource, southSource, eastSource]) {
    final plan = FramingPipeline.load(src).unwrap();
    final frame = new ResolvedFraming(plan.building);
    Expect.equal(frame.generalRoofs.length, 1);
    final rf = frame.generalRoofs[0];
    Expect.equal(rf.dormers.length, 1);
    final df = rf.dormers[0];
    Expect.equal(df.trimmers.length, 4);
    Expect.equal(df.headers.length, 2);
    Expect.that(df.cheekMembers.length >= 6);
    Expect.that(df.frontMembers.length >= 8);
    Expect.that(df.roofMembers.length >= 6);

    // Specific required dormer sub-assemblies are present.
    Expect.equal(rf.membersByRole(DormerCheekTrack).length, 4);
    Expect.that(rf.membersByRole(DormerCheekStud).length >= 4);
    Expect.equal(rf.membersByRole(DormerFrontTrack).length, 2);
    Expect.equal(rf.membersByRole(DormerFrontJamb).length, 2);
    Expect.equal(rf.membersByRole(DormerFrontHeader).length, 1);
    Expect.equal(rf.membersByRole(DormerFrontSill).length, 1);
    Expect.equal(rf.membersByRole(DormerRoofTrack).length, 2);
    Expect.that(rf.membersByRole(DormerRafter).length >= 5);

    // Every dormer rafter ascends toward the host roof junction.
    for (dr in rf.membersByRole(DormerRafter)) Expect.that(dr.end.z > dr.start.z);

    // Main-roof and dormer connections verified.
    Expect.that(rf.connections.exists(c -> c.kind == HeaderToTrimmer));
    Expect.that(rf.connections.exists(c -> c.kind == JackToHeader));
    Expect.that(rf.connections.exists(c -> c.kind == DormerToMainRoof));
    Expect.that(rf.connections.exists(c -> c.kind == DormerWallJoint));
    Expect.that(rf.connections.exists(c -> c.kind == DormerRoofJoint));

    assertSingleOwnerEdgesAndUniqueIds(rf);
    assertCleanRoofConnectivity(frame, rf);
    results.push(rf);
  }

  // Mirrored south slope and 90-degree rotated east slope match north slope quantities identically.
  final north = results[0], south = results[1], east = results[2];
  Expect.equal(south.members.length, north.members.length);
  Expect.equal(south.connections.length, north.connections.length);
  near(south.totalKg(), north.totalKg(), 1e-6);
  Expect.equal(east.members.length, north.members.length);
  Expect.equal(east.connections.length, north.connections.length);
  near(east.totalKg(), north.totalKg(), 1e-6);
  Expect.that(south.dormers[0].faceIndex != north.dormers[0].faceIndex);

  // Unsupported gable dormer returns clean Err rather than crashing.
  final gableDormer = FramingPipeline.load(northSource.replace('form = "shed"',
    'form = "gable"')).unwrap().building.roofs[0];
  Expect.that(GeneralRoofFraming.resolveResult(gableDormer).isErr());
}

@:test function strictParityOnExistingGableMonoZPurlinAndCasaPatioExamples():Void {
  // Rectangular gable cassette, eave-bearing gable, mono-pitch cassette.
  for (spec in [
    {src: Embed.text("../../examples/cassettes.hxon"), cassettes: 2},
    {src: Embed.text("../../examples/eaves.hxon"), cassettes: 2},
    {src: Embed.text("../../examples/mono-roof.hxon"), cassettes: 1},
    {src: Embed.text("../../examples/roof-light.hxon"), cassettes: 1}
  ]) {
    final plan = FramingPipeline.load(spec.src).unwrap();
    final frame = new ResolvedFraming(plan.building);
    Expect.equal(frame.generalRoofs.length, 0);
    Expect.equal(frame.cassettes.length, spec.cassettes);
    final audit = new ConnectionAudit(frame);
    Expect.equal(audit.errors, 0);
  }

  // Casa Patio M3 (cassette gable roof)
  final m3Source = Embed.text("../../examples/housing-t2-m3.hxon");
  final m3Plan = FramingPipeline.load(m3Source).unwrap();
  final m3Frame = new ResolvedFraming(m3Plan.building);
  Expect.equal(m3Frame.generalRoofs.length, 0);
  Expect.equal(m3Frame.cassettes.length, 2);
  final m3Audit = new ConnectionAudit(m3Frame);
  Expect.equal(m3Audit.errors, 0);
  final m3Mfg = ManufacturingAudit.resolve(m3Frame);
  Expect.equal(m3Mfg.pieceIds().length, m3Mfg.totalMembers());

  // Casa Patio M3 Z-purlin variant
  final zFiles = [
    "housing-t2-m3.hxon" => m3Source,
    "housing-z-roof.hxon" => Embed.text("../../examples/housing-z-roof.hxon"),
    "housing-t2-m3-z-roof.hxon" => Embed.text("../../examples/housing-t2-m3-z-roof.hxon")
  ];
  final zVariant = DocumentVariant.load("housing-t2-m3-z-roof.hxon", path -> {
    final text = zFiles.get(path);
    return text == null ? Err('Missing $path') : Ok(text);
  }).unwrap() ?? throw new Exception("Expected Z-roof variant");
  final zFrame = new ResolvedFraming(FramingPipeline.load(zVariant.source).unwrap().building);
  Expect.equal(zFrame.generalRoofs.length, 0);
  Expect.equal(zFrame.purlins.length, 1);
  Expect.equal(zFrame.purlins[0].parts.length, 28);
  final zMfg = ManufacturingAudit.resolve(zFrame);
  Expect.equal(zMfg.roofMembers, 28);
  Expect.that(Math.abs(zMfg.roofKg - 578.55) < 0.01);

  // Casa Patio T1
  final t1Source = DocumentVariant.compose(Embed.text("../../examples/housing-t1.hxon"), m3Source).unwrap();
  final t1Frame = new ResolvedFraming(FramingPipeline.load(t1Source).unwrap().building);
  Expect.equal(t1Frame.generalRoofs.length, 0);
  Expect.equal(new ConnectionAudit(t1Frame).errors, 0);

  // Explicit GeneralRoofFraming.resolve also handles plain rectangular gable & mono roofs cleanly.
  final plainGable =
    FramingPipeline.load('Building "Plain Gable" #1 {
    level "Ground" #10 {
      elevation = 0mm height = 3000mm
      space "Room" #a1 { use = "living" x = 0mm y = 0mm width = 6000mm depth = 4000mm }
    }
    roof "Gable" #r1 { level = "10" form = "gable" ridge = "x" pitch = 25 thickness = 250mm overhang = 300mm }
  }')
    .unwrap().building.roofs[0];
  Expect.that(!GeneralRoofFraming.shouldAutoResolve(plainGable));
  final explicit = GeneralRoofFraming.resolve(plainGable);
  Expect.equal(explicit.membersByRole(RidgeBeam).length, 1);
  Expect.equal(explicit.membersByRole(EaveTrack).length, 2);
  Expect.equal(explicit.membersByRole(RakeTrack).length, 4);
  Expect.that(explicit.membersByRole(CommonRafter).length >= 10);
  assertSingleOwnerEdgesAndUniqueIds(explicit);
}
