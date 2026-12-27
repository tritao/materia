import cadkit.ir.PartFeatureSemantics;
import std.test.Expect;

function unwrapOk<T>(res:Result<T, String>):T {
  return switch res {
    case Ok(v): v;
    case Err(e): throw new Exception('Expected Ok, got Err($e)');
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
  final spec = unwrapOk(PartFeatureSemantics.resolveHelixSpec(14.0, null, 8.0, null, 2.5, false, null, 3.6, 45.0,
    null, "left", 4.0, "cut", true));
  Expect.near(spec.dims.height, 20.0, 1e-9);
  Expect.that(spec.section.match(WireSection(1.8)));
  Expect.equal(spec.leftHanded, true);
  Expect.equal(spec.segmentsPerTurn, 8);
  Expect.that(spec.operation.match(Combine(Cut)));
  Expect.that(PartFeatureSemantics.resolveHelixSpec(14.0, null, 8.0, null, 2.5, false, 1.8, null, Math.NaN, false,
    null, 24.0, "new", false).isErr());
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
