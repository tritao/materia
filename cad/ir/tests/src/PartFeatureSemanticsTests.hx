import materia.cad.ir.FeatureGraphProgram;
import materia.cad.ir.PartFeatureSemantics;
import std.test.Expect;

function unwrapOk<T>(res:Result<T, String>):T {
  return switch res {
    case Ok(v): v;
    case Err(e): throw Exception('Expected Ok, got Err($e)');
  };
}

@:test function partFeatureSemanticsBooleanAndOperationModes():Void {
  Expect.that(PartFeatureSemantics.parseBooleanOp("fuse").match(Ok(Fuse)));
  Expect.that(PartFeatureSemantics.parseBooleanOp(" CUT ").match(Ok(Cut)));
  Expect.that(PartFeatureSemantics.parseBooleanOp("common").match(Ok(Common)));
  Expect.that(PartFeatureSemantics.parseBooleanOp("union", false).isErr());
  Expect.that(PartFeatureSemantics.parseBooleanOp("union", true).match(Ok(Fuse)));
  Expect.that(PartFeatureSemantics.parseBooleanOp("add", true).match(Ok(Fuse)));
  Expect.that(PartFeatureSemantics.parseBooleanOp("subtract", true).match(Ok(Cut)));
  Expect.that(PartFeatureSemantics.parseBooleanOp("intersect", true).match(Ok(Common)));
  Expect.that(PartFeatureSemantics.parseBooleanOp("xor", true).isErr());

  Expect.equal(PartFeatureSemantics.booleanOpToken(Fuse), "fuse");
  Expect.equal(PartFeatureSemantics.booleanOpToken(Cut), "cut");
  Expect.equal(PartFeatureSemantics.booleanOpToken(Common), "common");

  Expect.that(PartFeatureSemantics.parseSolidOperationMode("new").match(Ok(NewSolid)));
  Expect.that(PartFeatureSemantics.parseSolidOperationMode("cut").match(Ok(Combine(Cut))));
  Expect.that(PartFeatureSemantics.parseSolidOperationMode("none", false).isErr());
  Expect.that(PartFeatureSemantics.parseSolidOperationMode("none", true).match(Ok(NewSolid)));
  Expect.that(PartFeatureSemantics.parseSolidOperationMode("body", true).match(Ok(NewSolid)));
  Expect.that(PartFeatureSemantics.parseSolidOperationMode("subtract", true).match(Ok(Combine(Cut))));
  Expect.that(PartFeatureSemantics.parseSolidOperationMode("bad", true).isErr());

  Expect.that(PartFeatureSemantics.parseExtrudeOperation("new").match(Ok(ExtrudeNew)));
  Expect.that(PartFeatureSemantics.parseExtrudeOperation(" PAD ").match(Ok(ExtrudePad)));
  Expect.that(PartFeatureSemantics.parseExtrudeOperation("pocket").match(Ok(ExtrudePocket)));
  Expect.that(PartFeatureSemantics.parseExtrudeOperation("sweep").isErr());
}

@:test function partFeatureSemanticsHelixResolutionAndValidation():Void {
  // 2-of-3: turns + pitch
  final tp = unwrapOk(PartFeatureSemantics.resolveHelixDims(12.0, null, 8.0, null, 3.0));
  Expect.near(tp.radius, 12.0, 1e-9);
  Expect.near(tp.endRadius, 12.0, 1e-9);
  Expect.near(tp.turns, 3.0, 1e-9);
  Expect.near(tp.pitch, 8.0, 1e-9);
  Expect.near(tp.height, 24.0, 1e-9);

  // 2-of-3: height + turns (tapered conical endRadius)
  final ht = unwrapOk(PartFeatureSemantics.resolveHelixDims(20.0, 10.0, null, 30.0, 2.5));
  Expect.near(ht.endRadius, 10.0, 1e-9);
  Expect.near(ht.pitch, 12.0, 1e-9);

  // 2-of-3: height + pitch
  final hp = unwrapOk(PartFeatureSemantics.resolveHelixDims(15.0, null, 5.0, 25.0, null));
  Expect.near(hp.turns, 5.0, 1e-9);

  // 3-of-3 consistent (exact and within 1e-4 relative tolerance)
  Expect.that(PartFeatureSemantics.resolveHelixDims(10.0, 10.0, 5.0, 20.0, 4.0).isOk());
  Expect.that(PartFeatureSemantics.resolveHelixDims(10.0, 10.0, 5.0, 20.0005, 4.0).isOk());

  // 3-of-3 inconsistent & missing/invalid bounds
  Expect.that(PartFeatureSemantics.resolveHelixDims(10.0, 10.0, 5.0, 25.0, 4.0).isErr());
  Expect.that(PartFeatureSemantics.resolveHelixDims(10.0, null, 5.0, null, null).isErr());
  Expect.that(PartFeatureSemantics.resolveHelixDims(null, null, 5.0, 20.0, 4.0).isErr());
  Expect.that(PartFeatureSemantics.resolveHelixDims(0.0, null, 5.0, 20.0, 4.0).isErr());
  Expect.that(PartFeatureSemantics.resolveHelixDims(10.0, -2.0, 5.0, 20.0, 4.0).isErr());
  Expect.that(PartFeatureSemantics.resolveHelixDims(10.0, null, -5.0, null, 4.0).isErr());
  Expect.that(PartFeatureSemantics.resolveHelixDims(Math.NaN, null, 5.0, null, 4.0).isErr());

  // Cross-section mutual exclusion and wire_diameter -> radius halving
  Expect.that(PartFeatureSemantics.resolveHelixCrossSection(true, null, null).match(Ok(ProfileSection)));
  Expect.that(PartFeatureSemantics.resolveHelixCrossSection(false, 2.5, null).match(Ok(WireSection(2.5))));
  Expect.that(PartFeatureSemantics.resolveHelixCrossSection(false, null, 6.0).match(Ok(WireSection(3.0))));
  Expect.that(PartFeatureSemantics.resolveHelixCrossSection(true, 1.0, null).isErr());
  Expect.that(PartFeatureSemantics.resolveHelixCrossSection(true, null, 2.0).isErr());
  Expect.that(PartFeatureSemantics.resolveHelixCrossSection(false, 1.0, 2.0).isErr());
  Expect.that(PartFeatureSemantics.resolveHelixCrossSection(false, null, null).isErr());
  Expect.that(PartFeatureSemantics.resolveHelixCrossSection(false, 0.0, null).isErr());
  Expect.that(PartFeatureSemantics.resolveHelixCrossSection(false, null, -1.0).isErr());

  // segments_per_turn clamping [8, 128], default 24
  Expect.equal(unwrapOk(PartFeatureSemantics.resolveHelixSegmentsPerTurn(null)), 24);
  Expect.equal(unwrapOk(PartFeatureSemantics.resolveHelixSegmentsPerTurn(4.0)), 8);
  Expect.equal(unwrapOk(PartFeatureSemantics.resolveHelixSegmentsPerTurn(200.0)), 128);
  Expect.equal(unwrapOk(PartFeatureSemantics.resolveHelixSegmentsPerTurn(31.6)), 32);
  Expect.that(PartFeatureSemantics.resolveHelixSegmentsPerTurn(0.0).isErr());
  Expect.that(PartFeatureSemantics.resolveHelixSegmentsPerTurn(-10.0).isErr());
  Expect.that(PartFeatureSemantics.resolveHelixSegmentsPerTurn(Math.NaN).isErr());

  // Handedness resolution
  Expect.equal(unwrapOk(PartFeatureSemantics.resolveHelixLeftHanded(null, null)), false);
  Expect.equal(unwrapOk(PartFeatureSemantics.resolveHelixLeftHanded(true, "right")), true);
  Expect.equal(unwrapOk(PartFeatureSemantics.resolveHelixLeftHanded(false, "left")), false);
  Expect.equal(unwrapOk(PartFeatureSemantics.resolveHelixLeftHanded(null, "left-handed")), true);
  Expect.equal(unwrapOk(PartFeatureSemantics.resolveHelixLeftHanded(null, "LH")), true);
  Expect.equal(unwrapOk(PartFeatureSemantics.resolveHelixLeftHanded(null, "right_handed")), false);
  Expect.that(PartFeatureSemantics.resolveHelixLeftHanded(null, "ambidextrous").isErr());

  // Operation + target mutual exclusion
  Expect.that(PartFeatureSemantics.resolveHelixOperation("new", false).match(Ok(NewSolid)));
  Expect.that(PartFeatureSemantics.resolveHelixOperation("new", true).isErr());
  Expect.that(PartFeatureSemantics.resolveHelixOperation("cut", true).match(Ok(Combine(Cut))));
  Expect.that(PartFeatureSemantics.resolveHelixOperation("cut", false).isErr());
  Expect.that(PartFeatureSemantics.resolveHelixOperation("unknown", false).isErr());

  // Composite resolveHelixSpec
  final spec = unwrapOk(PartFeatureSemantics.resolveHelixSpec({
    radius: 14.0,
    pitch: 8.0,
    turns: 2.5,
    hasProfile: false,
    wireDiameter: 3.6,
    startAngleDeg: 45.0,
    handedness: "left",
    segmentsPerTurn: 4.0,
    operation: "cut",
    hasTarget: true
  }));
  Expect.near(spec.dims.height, 20.0, 1e-9);
  Expect.that(spec.section.match(WireSection(1.8)));
  Expect.equal(spec.leftHanded, true);
  Expect.equal(spec.segmentsPerTurn, 8);
  Expect.that(spec.operation.match(Combine(Cut)));
  Expect.that(PartFeatureSemantics.resolveHelixSpec({
    radius: 14.0,
    pitch: 8.0,
    turns: 2.5,
    hasProfile: false,
    wireRadius: 1.8,
    startAngleDeg: Math.NaN,
    explicitLeftHanded: false,
    segmentsPerTurn: 24.0,
    operation: "new",
    hasTarget: false
  }).isErr());
}

@:test function partFeatureSemanticsRibResolutionAndValidation():Void {
  Expect.that(PartFeatureSemantics.parseRibSide(null).match(Ok(Midplane)));
  Expect.that(PartFeatureSemantics.parseRibSide("").match(Ok(Midplane)));
  Expect.that(PartFeatureSemantics.parseRibSide("centre").match(Ok(Midplane)));
  Expect.that(PartFeatureSemantics.parseRibSide("center").match(Ok(Midplane)));
  Expect.that(PartFeatureSemantics.parseRibSide("left").match(Ok(Positive)));
  Expect.that(PartFeatureSemantics.parseRibSide("positive").match(Ok(Positive)));
  Expect.that(PartFeatureSemantics.parseRibSide("right").match(Ok(Negative)));
  Expect.that(PartFeatureSemantics.parseRibSide("negative").match(Ok(Negative)));
  Expect.that(PartFeatureSemantics.parseRibSide("sideways").isErr());

  Expect.equal(PartFeatureSemantics.ribSideToken(PartFeatureSemantics.flipRibSide(Midplane)), "midplane");
  Expect.equal(PartFeatureSemantics.ribSideToken(PartFeatureSemantics.flipRibSide(Positive)), "negative");
  Expect.equal(PartFeatureSemantics.ribSideToken(PartFeatureSemantics.flipRibSide(Negative)), "positive");

  Expect.that(PartFeatureSemantics.validateRibSectionRefs(true, false, false).isOk());
  Expect.that(PartFeatureSemantics.validateRibSectionRefs(false, true, false).isOk());
  Expect.that(PartFeatureSemantics.validateRibSectionRefs(false, false, true).isOk());
  Expect.that(PartFeatureSemantics.validateRibSectionRefs(true, true, false).isErr());
  Expect.that(PartFeatureSemantics.validateRibSectionRefs(false, false, false).isErr());

  // Closed gusset: reversed flips Positive <-> Negative; midplane stays midplane
  final closedPos = unwrapOk(PartFeatureSemantics.resolveRibSpec(false, 6.0, null, 2.0, "left", false));
  Expect.equal(closedPos.openWeb, false);
  Expect.equal(PartFeatureSemantics.ribSideToken(closedPos.side), "positive");
  Expect.near(closedPos.signedDepth, 0.0, 1e-9);

  final closedRev = unwrapOk(PartFeatureSemantics.resolveRibSpec(false, 6.0, null, 0.0, "left", true));
  Expect.equal(PartFeatureSemantics.ribSideToken(closedRev.side), "negative");

  // Open web: positive depth required by default; reversed negates signedDepth
  final webRev = unwrapOk(PartFeatureSemantics.resolveRibSpec(true, 4.0, 12.0, 3.0, "right", true));
  Expect.equal(webRev.openWeb, true);
  Expect.near(webRev.signedDepth, -12.0, 1e-9);
  Expect.equal(PartFeatureSemantics.ribSideToken(webRev.side), "negative");

  Expect.that(PartFeatureSemantics.resolveRibSpec(true, 4.0, null, 0.0, "midplane", false).isErr());
  Expect.that(PartFeatureSemantics.resolveRibSpec(true, 4.0, 0.0, 0.0, "midplane", false).isErr());
  Expect.that(PartFeatureSemantics.resolveRibSpec(true, 4.0, -10.0, 0.0, "midplane", false, false).isErr());
  final signedWeb = unwrapOk(PartFeatureSemantics.resolveRibSpec(true, 4.0, -10.0, 0.0, "midplane", false, true));
  Expect.near(signedWeb.signedDepth, -10.0, 1e-9);

  // Invalid thickness / draft / side
  Expect.that(PartFeatureSemantics.resolveRibSpec(false, 0.0, null, 0.0, "midplane", false).isErr());
  Expect.that(PartFeatureSemantics.resolveRibSpec(false, null, null, 0.0, "midplane", false).isErr());
  Expect.that(PartFeatureSemantics.resolveRibSpec(false, 4.0, null, 85.0, "midplane", false).isErr());
  Expect.that(PartFeatureSemantics.resolveRibSpec(false, 4.0, null, 0.0, "bogus", false).isErr());
}

@:test function partFeatureSemanticsShellMirrorDraftFinishAlignPlaneAndPattern():Void {
  // Shell thickness & face tokens
  final shIn = unwrapOk(PartFeatureSemantics.resolveShellThickness(-3.0, true, false));
  Expect.near(shIn.thickness, 3.0, 1e-9);
  Expect.near(shIn.signedThickness, -3.0, 1e-9);
  Expect.equal(shIn.outward, false);

  final shOut = unwrapOk(PartFeatureSemantics.resolveShellThickness(2.5, true, true));
  Expect.near(shOut.signedThickness, 2.5, 1e-9);
  Expect.equal(shOut.outward, true);

  Expect.that(PartFeatureSemantics.resolveShellThickness(0.0, null, false).isErr());
  Expect.that(PartFeatureSemantics.resolveShellThickness(null, null, false).isErr());
  Expect.that(PartFeatureSemantics.parseShellFaceToken("+z").match(Ok(AxisMax)));
  Expect.that(PartFeatureSemantics.parseShellFaceToken("-y").match(Ok(YMin)));
  Expect.that(PartFeatureSemantics.parseShellFaceToken("", false).isErr());
  Expect.that(PartFeatureSemantics.parseShellFaceToken("", true).match(Ok(Closed)));
  Expect.that(PartFeatureSemantics.resolveShellOpenFaces(["+z", "-z"]).match(Ok(AxisEnds)));
  Expect.that(PartFeatureSemantics.resolveShellOpenFaces(["top", "left"]).isErr());

  // Mirror modes & keepOriginal override
  Expect.that(PartFeatureSemantics.parseMirrorMode("mirror").match(Ok(MirrorCopy)));
  Expect.equal(PartFeatureSemantics.mirrorModeToken(MirrorCopy), "copy");
  Expect.that(PartFeatureSemantics.parseMirrorMode("join").match(Ok(MirrorFuse)));
  Expect.equal(unwrapOk(PartFeatureSemantics.resolveMirrorKeepOriginal("mirror", null)), false);
  Expect.equal(unwrapOk(PartFeatureSemantics.resolveMirrorKeepOriginal("copy", true)), true);
  Expect.equal(unwrapOk(PartFeatureSemantics.resolveMirrorKeepOriginal(null, null)), false);
  Expect.that(PartFeatureSemantics.resolveMirrorKeepOriginal("invalid", null).isErr());

  // Draft bounds (degrees and radians)
  Expect.that(PartFeatureSemantics.validateDraftAngleDeg(0.0, false).isOk());
  Expect.that(PartFeatureSemantics.validateDraftAngleDeg(0.0, true).isErr());
  Expect.that(PartFeatureSemantics.validateDraftAngleDeg(-84.9, true).isOk());
  Expect.that(PartFeatureSemantics.validateDraftAngleDeg(85.0, false).isErr());
  Expect.that(PartFeatureSemantics.validateDraftAngleRad(5.0 * Math.PI / 180.0, true).isOk());
  Expect.that(PartFeatureSemantics.validateDraftAngleRad(85.0 * Math.PI / 180.0, true).isErr());
  Expect.that(PartFeatureSemantics.validateDraftAngleRad(0.0, true).isErr());

  // Fillet & chamfer amounts + edge selectors
  Expect.near(unwrapOk(PartFeatureSemantics.validateFinishAmount("fillet", 2.5)), 2.5, 1e-9);
  Expect.that(PartFeatureSemantics.validateFinishAmount("fillet", 0.0).isErr());
  Expect.that(PartFeatureSemantics.validateFinishAmount("chamfer", -1.0).isErr());
  Expect.that(PartFeatureSemantics.validateFinishAmount("chamfer", null).isErr());
  Expect.that(PartFeatureSemantics.parseEdgePosition("max").match(Ok(PosMax)));
  Expect.that(PartFeatureSemantics.parseEdgePosition("middle").isErr());
  Expect.that(PartFeatureSemantics.parseEdgeSelectorToken("top-bottom").match(Ok(SelectEnds)));
  Expect.equal(PartFeatureSemantics.edgeSelectorToken(SelectEnds), "ends");
  Expect.that(PartFeatureSemantics.parseEdgeSelectorToken("", false).isErr());
  Expect.that(PartFeatureSemantics.parseEdgeSelectorToken("", true).match(Ok(SelectAll)));
  final normSel = unwrapOk(PartFeatureSemantics.normalizeEdgeSelectorTokens(["TOP", "vertical", "top_bottom"]));
  Expect.equal(normSel.length, 3);
  Expect.that(PartFeatureSemantics.normalizeEdgeSelectorTokens(["top", "bogus"]).isErr());

  // Block align
  Expect.near(unwrapOk(PartFeatureSemantics.resolveAxisAlignStart(40.0, "min")), 0.0, 1e-9);
  Expect.near(unwrapOk(PartFeatureSemantics.resolveAxisAlignStart(40.0, "center")), -20.0, 1e-9);
  Expect.near(unwrapOk(PartFeatureSemantics.resolveAxisAlignStart(40.0, "CENTRE")), -20.0, 1e-9);
  Expect.near(unwrapOk(PartFeatureSemantics.resolveAxisAlignStart(40.0, "max")), -40.0, 1e-9);
  Expect.that(PartFeatureSemantics.parseAxisAlign("middle").isErr());

  // Plane presets (all 6 right-handed orthonormal bases)
  for (name in ["XY", "XZ", "YZ", "YX", "ZX", "ZY"]) {
    final b = unwrapOk(PartFeatureSemantics.resolvePlaneBasis(name));
    Expect.near(b.xx * b.xx + b.xy * b.xy + b.xz * b.xz, 1.0, 1e-9);
    Expect.near(b.yx * b.yx + b.yy * b.yy + b.yz * b.yz, 1.0, 1e-9);
    Expect.near(b.nx * b.nx + b.ny * b.ny + b.nz * b.nz, 1.0, 1e-9);
    Expect.near(b.xx * b.yx + b.xy * b.yy + b.xz * b.yz, 0.0, 1e-9);
    // Right-handed: x × y == n
    Expect.near(b.xy * b.yz - b.xz * b.yy, b.nx, 1e-9);
    Expect.near(b.xz * b.yx - b.xx * b.yz, b.ny, 1e-9);
    Expect.near(b.xx * b.yy - b.xy * b.yx, b.nz, 1e-9);
  }
  Expect.that(PartFeatureSemantics.resolvePlaneBasis("ZW").isErr());

  // Pattern validation
  Expect.equal(unwrapOk(PartFeatureSemantics.validatePatternCount(4.0, 2)), 4);
  Expect.that(PartFeatureSemantics.validatePatternCount(1.0, 2).isErr());
  Expect.that(PartFeatureSemantics.validatePatternCount(2.5, 2).isErr());
  Expect.that(PartFeatureSemantics.validatePatternCount(257.0, 2).isErr());
  Expect.that(PartFeatureSemantics.validatePatternCount(null, 2).isErr());
  Expect.near(unwrapOk(PartFeatureSemantics.validateCircularPatternSpanDeg(360.0 + 1e-7)), 360.0, 1e-9);
  Expect.near(unwrapOk(PartFeatureSemantics.validateCircularPatternSpanDeg(-180.0)), -180.0, 1e-9);
  Expect.that(PartFeatureSemantics.validateCircularPatternSpanDeg(0.0).isErr());
  Expect.that(PartFeatureSemantics.validateCircularPatternSpanDeg(365.0).isErr());
  Expect.that(PartFeatureSemantics.validateCircularPatternSpanRad(Math.PI).isOk());
  Expect.that(PartFeatureSemantics.validateCircularPatternRadius(0.0).isOk());
  Expect.that(PartFeatureSemantics.validateCircularPatternRadius(-1.0).isErr());
  final rX = PartFeatureSemantics.defaultPatternRadial(1.0, 0.0, 0.0);
  Expect.near(rX.y, 1.0, 1e-9);
  final rZ = PartFeatureSemantics.defaultPatternRadial(0.0, 0.0, 1.0);
  Expect.near(rZ.x, 1.0, 1e-9);
}

@:test function holeRecessSemanticsCoversCounterboreCountersinkAndErrors():Void {
  // Plain hole
  Expect.that(PartFeatureSemantics.resolveHoleRecess(4.0, 20.0, {style: "plain"}).match(Ok(HolePlain)));

  // Counterbore via legacy style + recess_*
  switch unwrapOk(PartFeatureSemantics.resolveHoleRecess(4.0, 20.0, {
    style: "counterbore",
    recessDiameter: 14.0,
    recessDepth: 5.0
  })) {
    case HoleCounterbore(r, d):
      Expect.near(r, 7.0, 1e-9);
      Expect.near(d, 5.0, 1e-9);
    default:
      Expect.that(false);
  }

  // Counterbore via shorthand counterbore_radius + counterbore_depth (style defaults to plain)
  switch unwrapOk(PartFeatureSemantics.resolveHoleRecess(3.0, 20.0, {
    style: "plain",
    cboreRadius: 6.0,
    cboreDepth: 4.5
  })) {
    case HoleCounterbore(r, d):
      Expect.near(r, 6.0, 1e-9);
      Expect.near(d, 4.5, 1e-9);
    default:
      Expect.that(false);
  }

  // Countersink via shorthand countersink_diameter + default 90 deg angle
  switch unwrapOk(PartFeatureSemantics.resolveHoleRecess(3.0, 20.0, {
    style: "plain",
    csinkDiameter: 14.0
  })) {
    case HoleCountersink(r, ang, sd):
      Expect.near(r, 7.0, 1e-9);
      Expect.near(ang, 90.0, 1e-9);
      Expect.near(sd, 4.0, 1e-9);
    default:
      Expect.that(false);
  }

  // Countersink 82 deg
  switch unwrapOk(PartFeatureSemantics.resolveHoleRecess(3.0, 20.0, {
    style: "countersink",
    recessDiameter: 14.0,
    includedAngleDeg: 82.0
  })) {
    case HoleCountersink(r, ang, sd):
      Expect.near(r, 7.0, 1e-9);
      Expect.near(ang, 82.0, 1e-9);
      Expect.near(sd, 4.0 / Math.tan(41.0 * Math.PI / 180.0), 1e-9);
    default:
      Expect.that(false);
  }

  // Reject mutual exclusion, bad radius/depth/angle
  Expect.that(PartFeatureSemantics.resolveHoleRecess(4.0, 20.0, {
    style: "plain",
    cboreRadius: 7.0,
    cboreDepth: 4.0,
    csinkRadius: 7.0,
    csinkAngleDeg: 90.0
  }).isErr());
  Expect.that(PartFeatureSemantics.resolveHoleRecess(4.0, 20.0, {
    style: "counterbore",
    recessDiameter: 14.0,
    recessDepth: 4.0,
    csinkRadius: 7.0
  }).isErr());
  Expect.that(PartFeatureSemantics.resolveHoleRecess(4.0, 20.0, {
    style: "counterbore",
    recessDiameter: 8.0,
    recessDepth: 4.0
  }).isErr());
  Expect.that(PartFeatureSemantics.resolveHoleRecess(4.0, 20.0, {
    style: "counterbore",
    recessDiameter: 14.0,
    recessDepth: 20.0
  }).isErr());
  Expect.that(PartFeatureSemantics.resolveHoleRecess(4.0, 20.0, {
    style: "countersink",
    recessDiameter: 14.0,
    includedAngleDeg: 180.0
  }).isErr());
  Expect.that(PartFeatureSemantics.resolveHoleRecess(4.0, 20.0, {
    style: "countersink",
    recessDiameter: 14.0,
    includedAngleDeg: 0.0
  }).isErr());
  Expect.that(PartFeatureSemantics.resolveHoleRecess(4.0, 5.0, {
    style: "countersink",
    recessDiameter: 20.0,
    includedAngleDeg: 90.0
  }).isErr());
}

@:test function threadSemanticsCoversIsoMetricExternalInternalCosmeticAndErrors():Void {
  // Standard ISO M8x1.25 external thread (derived minor diameter)
  final m8 = unwrapOk(PartFeatureSemantics.resolveThreadSpec({
    majorDiameter: 8.0,
    pitch: 1.25,
    length: 10.0,
    internal: false,
    cosmetic: false,
    startAngleDeg: 0.0
  }));
  Expect.near(m8.majorDiameter, 8.0, 1e-9);
  Expect.near(m8.minorDiameter, 8.0 - PartFeatureSemantics.ISO_METRIC_MINOR_DIAMETER_FACTOR * 1.25, 1e-6);
  Expect.near(m8.turns, 8.0, 1e-9);
  Expect.that(!m8.internal && !m8.leftHanded && !m8.cosmetic);
  Expect.equal(m8.segmentsPerTurn, 24);
  final extGroove = PartFeatureSemantics.buildThreadGrooveProfile(m8);
  Expect.near(extGroove.spineRadius, 4.0, 1e-9);
  Expect.equal(extGroove.profile.length, 6);

  // Internal left-handed M8x1.25 thread
  final m8Int = unwrapOk(PartFeatureSemantics.resolveThreadSpec({
    diameter: 8.0,
    pitch: 1.25,
    length: 10.0,
    internal: true,
    explicitLeftHanded: true,
    cosmetic: false,
    startAngleDeg: 30.0,
    segmentsPerTurn: 16.0
  }));
  Expect.that(m8Int.internal && m8Int.leftHanded && !m8Int.cosmetic);
  Expect.equal(m8Int.segmentsPerTurn, 16);
  final intGroove = PartFeatureSemantics.buildThreadGrooveProfile(m8Int);
  Expect.near(intGroove.spineRadius, m8Int.minorDiameter * 0.5, 1e-9);
  Expect.equal(intGroove.profile.length, 6);

  // Cosmetic thread ignores sweep path limit cleanly
  final cos = unwrapOk(PartFeatureSemantics.resolveThreadSpec({
    nominalDiameter: 10.0,
    pitch: 1.5,
    length: 300.0,
    internal: false,
    explicitLeftHanded: false,
    cosmetic: true,
    startAngleDeg: 0.0,
    segmentsPerTurn: 24.0
  }));
  Expect.that(cos.cosmetic);

  // Reject missing diameter, conflicting diameters, bad pitch/length/minor, overly deep groove
  Expect.that(PartFeatureSemantics.resolveThreadSpec({
    pitch: 1.25,
    length: 10.0,
    internal: false,
    cosmetic: false,
    startAngleDeg: 0.0
  }).isErr());
  Expect.that(PartFeatureSemantics.resolveThreadSpec({
    majorDiameter: 8.0,
    diameter: 10.0,
    pitch: 1.25,
    length: 10.0,
    internal: false,
    cosmetic: false,
    startAngleDeg: 0.0
  }).isErr());
  Expect.that(PartFeatureSemantics.resolveThreadSpec({
    majorDiameter: 8.0,
    minorDiameter: 8.5,
    pitch: 1.25,
    length: 10.0,
    internal: false,
    cosmetic: false,
    startAngleDeg: 0.0
  }).isErr());
  Expect.that(PartFeatureSemantics.resolveThreadSpec({
    majorDiameter: 8.0,
    minorDiameter: 2.0,
    pitch: 1.25,
    length: 10.0,
    internal: false,
    cosmetic: false,
    startAngleDeg: 0.0
  }).isErr());
  Expect.that(PartFeatureSemantics.resolveThreadSpec({
    majorDiameter: 8.0,
    pitch: 0.0,
    length: 10.0,
    internal: false,
    cosmetic: false,
    startAngleDeg: 0.0
  }).isErr());
  Expect.that(PartFeatureSemantics.resolveThreadSpec({
    majorDiameter: 8.0,
    pitch: 1.25,
    length: 0.0,
    internal: false,
    cosmetic: false,
    startAngleDeg: 0.0
  }).isErr());
}

@:test function wave6SplitThroughAllAndBoltCircleSemantics():Void {
  // 1. Split plane & keep-side resolution
  Expect.that(PartFeatureSemantics.parseSplitKeepSide("positive").match(Ok(KeepPositive)));
  Expect.that(PartFeatureSemantics.parseSplitKeepSide("NEGATIVE").match(Ok(KeepNegative)));
  Expect.that(PartFeatureSemantics.parseSplitKeepSide("both").isErr());
  final sp1 = unwrapOk(PartFeatureSemantics.resolveSplitPlane({
    hasExplicitOrigin: true,
    rawOx: 1.0,
    rawOy: 2.0,
    rawOz: 5.0,
    hasExplicitNormal: true,
    rawNx: 0.0,
    rawNy: 0.0,
    rawNz: 2.0,
    offset: 3.0,
    rawKeep: "negative"
  }));
  Expect.near(sp1.ox, 1.0, 1e-9);
  Expect.near(sp1.oy, 2.0, 1e-9);
  Expect.near(sp1.oz, 8.0, 1e-9);
  Expect.near(sp1.nz, 1.0, 1e-9);
  Expect.that(sp1.keepNegative);

  final spDatum = unwrapOk(PartFeatureSemantics.resolveSplitPlane({
    datum: {ox: 0.0, oy: 0.0, oz: 10.0, nx: 0.0, ny: 1.0, nz: 0.0},
    offset: 5.0,
    rawKeep: "positive"
  }));
  Expect.near(spDatum.oy, 5.0, 1e-9);
  Expect.near(spDatum.oz, 10.0, 1e-9);
  Expect.that(!spDatum.keepNegative);
  // Reject datum plane + explicit origin/normal, zero normal, invalid keep
  Expect.that(PartFeatureSemantics.resolveSplitPlane({
    datum: {ox: 0.0, oy: 0.0, oz: 0.0, nx: 0.0, ny: 0.0, nz: 1.0},
    hasExplicitOrigin: true,
    rawOx: 1.0,
    offset: 0.0,
    rawKeep: "positive"
  }).isErr());
  Expect.that(PartFeatureSemantics.resolveSplitPlane({
    hasExplicitNormal: true,
    rawNx: 0.0,
    rawNy: 0.0,
    rawNz: 0.0,
    offset: 0.0,
    rawKeep: "positive"
  }).isErr());

  // 2. Extrude operation / extent & through_all span
  Expect.that(PartFeatureSemantics.resolveExtrudeOperation("new", false, "cut").match(Ok(ExtrudeCut)));
  Expect.that(PartFeatureSemantics.resolveExtrudeOperation("pad", true, "cut").isErr());
  Expect.that(PartFeatureSemantics.resolveExtrudeExtent(null, null, true).match(Ok(ThroughAllExtent)));
  Expect.that(PartFeatureSemantics.resolveExtrudeExtent(null, null, false).isErr());
  Expect.that(PartFeatureSemantics.resolveExtrudeExtent(10.0, 12.0, false).isErr());
  switch unwrapOk(PartFeatureSemantics.resolveExtrudeExtent(null, 15.0, false)) {
    case FixedExtent(d): Expect.near(d, 15.0, 1e-9);
    default: Expect.that(false);
  }
  final boxBounds = {minX: -20.0, minY: -20.0, minZ: 0.0, maxX: 20.0, maxY: 20.0, maxZ: 18.0};
  final span1 = unwrapOk(PartFeatureSemantics.computeThroughAllSpan(boxBounds,
    {ox: 0.0, oy: 0.0, oz: 0.0, dx: 0.0, dy: 0.0, dz: 1.0}, false));
  Expect.that(span1.startOffset < 0.0 && span1.endOffset > 18.0);
  final spanSym = unwrapOk(PartFeatureSemantics.computeThroughAllSpan(boxBounds,
    {ox: 0.0, oy: 0.0, oz: 9.0, dx: 0.0, dy: 0.0, dz: 1.0}, true));
  Expect.that(spanSym.startOffset < -9.0 && spanSym.endOffset > 9.0);
  // Direction pointing away from solid misses cleanly
  Expect.that(PartFeatureSemantics.computeThroughAllSpan(boxBounds,
    {ox: 0.0, oy: 0.0, oz: 25.0, dx: 0.0, dy: 0.0, dz: 1.0}, false).isErr());

  // 3. Hole through_all resolution
  final hThrough = unwrapOk(PartFeatureSemantics.resolveHoleThroughAll("through-all", false, true, true, false, null));
  Expect.that(hThrough.throughAll);
  final hBlind = unwrapOk(PartFeatureSemantics.resolveHoleThroughAll("through-all", false, false, true, true, 8.0));
  Expect.that(!hBlind.throughAll);
  Expect.near(hBlind.depth, 8.0, 1e-9);
  Expect.that(PartFeatureSemantics.resolveHoleThroughAll("blind", true, true, true, true, 8.0).isErr());
  Expect.that(PartFeatureSemantics.resolveHoleThroughAll("through-all", true, false, true, true, 8.0).isErr());
  Expect.that(PartFeatureSemantics.resolveHoleThroughAll("through-all", false, false, true, false, null).isErr());

  // 4. Bolt-circle pattern resolution & center placement
  Expect.that(unwrapOk(PartFeatureSemantics.resolveBoltCircle(null, null, null, 0.0, 360.0)) == null);
  final bc6 = unwrapOk(PartFeatureSemantics.resolveBoltCircle(60.0, null, 6.0, 0.0, 360.0));
  Expect.that(bc6 != null);
  if (bc6 != null) {
    Expect.near(bc6.radius, 30.0, 1e-9);
    Expect.equal(bc6.count, 6);
    final pts = PartFeatureSemantics.boltCircleHoleCenters(5.0, -2.0, bc6);
    Expect.equal(pts.length, 6);
    Expect.near(pts[0].x, 35.0, 1e-9);
    Expect.near(pts[0].y, -2.0, 1e-9);
    Expect.near(pts[3].x, -25.0, 1e-9);
    Expect.near(pts[3].y, -2.0, 1e-9);
  }
  final bcPartial = unwrapOk(PartFeatureSemantics.resolveBoltCircle(null, 20.0, 3.0, 0.0, 180.0));
  Expect.that(bcPartial != null);
  if (bcPartial != null) {
    final pts = PartFeatureSemantics.boltCircleHoleCenters(0.0, 0.0, bcPartial);
    Expect.equal(pts.length, 3);
    Expect.near(pts[0].x, 20.0, 1e-9);
    Expect.near(pts[1].y, 20.0, 1e-9);
    Expect.near(pts[2].x, -20.0, 1e-9);
  }
  // Reject conflicting dia+rad, missing count, count=0, non-positive span
  Expect.that(PartFeatureSemantics.resolveBoltCircle(40.0, 20.0, 4.0, 0.0, 360.0).isErr());
  Expect.that(PartFeatureSemantics.resolveBoltCircle(40.0, null, null, 0.0, 360.0).isErr());
  Expect.that(PartFeatureSemantics.resolveBoltCircle(null, null, 4.0, 0.0, 360.0).isErr());
  Expect.that(PartFeatureSemantics.resolveBoltCircle(40.0, null, 0.0, 0.0, 360.0).isErr());
  Expect.that(PartFeatureSemantics.resolveBoltCircle(40.0, null, 4.0, 0.0, 0.0).isErr());
}

@:test function wave7SketchPrimitivesAndSheetKinematicsSemantics():Void {
  // 1. Slot resolution (overall length, center-to-center, endpoints, legacy width+height, rotation, rejection)
  final slotOverall = unwrapOk(PartFeatureSemantics.resolveSlot2D({
    width: 10.0,
    length: 30.0
  }));
  Expect.near(slotOverall.overallLength, 30.0, 1e-9);
  Expect.near(slotOverall.width, 10.0, 1e-9);
  Expect.that(!slotOverall.isCircle);
  final bulgeLoop = PartFeatureSemantics.slotBulgeLoop2D(slotOverall);
  Expect.equal(bulgeLoop.length, 4);
  Expect.near(bulgeLoop[1].bulge, 1.0, 1e-9);
  Expect.near(bulgeLoop[3].bulge, 1.0, 1e-9);

  final slotC2C = unwrapOk(PartFeatureSemantics.resolveSlot2D({
    length: 20.0,
    radius: 5.0,
    centerToCenter: true,
    angleDeg: 90.0
  }));
  Expect.near(slotC2C.overallLength, 30.0, 1e-9);
  Expect.near(slotC2C.width, 10.0, 1e-9);
  Expect.near(slotC2C.angleRad, Math.PI * 0.5, 1e-9);

  final slotPts = unwrapOk(PartFeatureSemantics.resolveSlot2D({
    width: 8.0,
    x1: -10.0,
    y1: 0.0,
    x2: 10.0,
    y2: 20.0
  }));
  Expect.near(slotPts.cx, 0.0, 1e-9);
  Expect.near(slotPts.cy, 10.0, 1e-9);
  Expect.near(slotPts.overallLength, Math.sqrt(800.0) + 8.0, 1e-9);
  Expect.near(slotPts.angleRad, Math.PI * 0.25, 1e-9);

  // Reject impossible overall length < width or partial endpoints
  Expect.that(PartFeatureSemantics.resolveSlot2D({
    width: 12.0,
    length: 10.0
  }).isErr());
  Expect.that(PartFeatureSemantics.resolveSlot2D({
    width: 8.0,
    x1: 0.0,
    y1: 0.0,
    x2: 10.0
  }).isErr());

  // 2. Regular polygon (circumradius default, inscribed circle / apothem, across_flats)
  final hexAF = unwrapOk(PartFeatureSemantics.resolvePolygon2D({sides: 6.0, acrossFlats: 10.0}));
  Expect.equal(hexAF.sides, 6);
  Expect.near(hexAF.apothem, 5.0, 1e-9);
  Expect.near(hexAF.circumradius, 10.0 / (2.0 * Math.cos(Math.PI / 6.0)), 1e-9);
  final hexInscribed = unwrapOk(PartFeatureSemantics.resolvePolygon2D({sides: 6.0, radius: 5.0, inscribed: true}));
  Expect.near(hexInscribed.circumradius, hexAF.circumradius, 1e-9);
  final hexCircum = unwrapOk(PartFeatureSemantics.resolvePolygon2D({sides: 6.0, radius: 10.0}));
  Expect.near(hexCircum.circumradius, 10.0, 1e-9);
  final hexVerts = PartFeatureSemantics.polygonVertices2D(hexCircum);
  Expect.equal(hexVerts.length, 6);
  Expect.near(hexVerts[0].x, 10.0, 1e-9);
  Expect.near(hexVerts[0].y, 0.0, 1e-9);
  Expect.near(PartFeatureSemantics.primitiveAnalyticArea(PrimPolygon(hexAF)),
    (Math.sqrt(3.0) * 0.5) * 100.0, 1e-9);
  // Reject sides < 3, conflicting radius + across_flats, conflicting inscribed/circumscribed
  Expect.that(PartFeatureSemantics.resolvePolygon2D({sides: 2.0, radius: 5.0}).isErr());
  Expect.that(PartFeatureSemantics.resolvePolygon2D({sides: 6.0, radius: 5.0, acrossFlats: 10.0}).isErr());
  Expect.that(PartFeatureSemantics.resolvePolygon2D({
    sides: 6.0,
    radius: 5.0,
    inscribed: true,
    circumscribed: true
  }).isErr());

  // 3. Ellipse resolution & adaptive tessellation accuracy
  final ell = unwrapOk(PartFeatureSemantics.resolveEllipse2D({
    cx: 5.0,
    cy: -3.0,
    rx: 20.0,
    ry: 8.0,
    angleDeg: 30.0
  }));
  Expect.near(ell.rx, 20.0, 1e-9);
  Expect.near(ell.ry, 8.0, 1e-9);
  Expect.near(ell.angleRad, Math.PI / 6.0, 1e-9);
  final ellPts = PartFeatureSemantics.tessellateEllipse2D(ell, 64);
  Expect.that(ellPts.length >= 64);
  final analyticEllArea = Math.PI * 20.0 * 8.0;
  final polyEllArea = FeatureGraphProgram.signedArea2D(ellPts);
  Expect.that(Math.abs(polyEllArea - analyticEllArea) / analyticEllArea < 0.002);
  // Reject conflicting rx + width
  Expect.that(PartFeatureSemantics.resolveEllipse2D({rx: 20.0, ry: 8.0, width: 30.0}).isErr());

  // 4. Sheet-metal bend allowance, deduction, flange leg, and 3D kinematics
  final ba = unwrapOk(PartFeatureSemantics.sheetBendAllowance(2.0, 2.0, Math.PI * 0.5, 0.4));
  Expect.near(ba, (Math.PI * 0.5) * (2.0 + 0.4 * 2.0), 1e-9);
  final ossb = unwrapOk(PartFeatureSemantics.sheetOutsideSetback(2.0, 2.0, Math.PI * 0.5));
  Expect.near(ossb, 4.0, 1e-9);
  final bd = unwrapOk(PartFeatureSemantics.sheetBendDeduction(2.0, 2.0, Math.PI * 0.5, 0.4));
  Expect.near(bd, 2.0 * ossb - ba, 1e-9);
  final legOuter = unwrapOk(PartFeatureSemantics.sheetFlangeLeg(30.0, SheetOuterSharp, 2.0, 2.0, Math.PI * 0.5));
  Expect.near(legOuter, 26.0, 1e-9);
  final kinUp = unwrapOk(PartFeatureSemantics.computeSheetBendKinematics(2.0, 2.0, Math.PI * 0.5, 0.4));
  Expect.near(kinUp.endLocalX, 2.0, 1e-9);
  Expect.near(kinUp.endLocalZ, 2.0, 1e-9);
  Expect.near(kinUp.endXAxisZ, 1.0, 1e-9);
  Expect.near(kinUp.endZAxisX, -1.0, 1e-9);
  final kinDown = unwrapOk(PartFeatureSemantics.computeSheetBendKinematics(2.0, 2.0, -Math.PI * 0.5, 0.4));
  Expect.near(kinDown.endLocalX, 4.0, 1e-9);
  Expect.near(kinDown.endLocalZ, -4.0, 1e-9);
  Expect.near(kinDown.endXAxisZ, -1.0, 1e-9);
}
