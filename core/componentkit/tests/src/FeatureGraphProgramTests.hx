import componentkit.Blueprint.BlueprintFeature;
import componentkit.FeatureGraphLowerer;
import componentkit.FeatureGraphProgram;
import componentkit.FeatureGraphProgram.FeatureGraphOpCode;
import std.expression.Units;
import std.expression.Value;
import std.test.Expect;

function approx(a:Float, b:Float, tol:Float = 1e-6):Bool
  return Math.abs(a - b) <= tol;

@:test function featureGraphProgramEncodesAllPrimitivesBooleansAndPatterns():Void {
  final prog = FeatureGraphProgram.fromFeatures([
    new BlueprintFeature("base", "box", [
      "x" => Units.lengthMm(100.0),
      "y" => Units.lengthMm(60.0),
      "z" => Units.lengthMm(10.0)
    ]),
    new BlueprintFeature("boss", "cylinder", [
      "radius" => Units.lengthMm(12.0),
      "from" => Units.lengthMm(10.0),
      "to" => Units.lengthMm(25.0)
    ]),
    new BlueprintFeature("merged", "fuse", ["first" => Text("base"), "second" => Text("boss")]),
    new BlueprintFeature("bore", "hole", [
      "target" => Text("merged"),
      "diameter" => Units.lengthMm(8.0),
      "from" => Units.lengthMm(-2.0),
      "to" => Units.lengthMm(28.0)
    ]),
    new BlueprintFeature("ribs", "linear_pattern", [
      "source" => Text("bore"),
      "count_x" => Number(3.0, ""),
      "count_y" => Number(2.0, ""),
      "step" => List([Number(20.0, "length"), Number(0.0, "length"), Number(0.0, "length")]),
      "step2" => List([Number(0.0, "length"), Number(15.0, "length"), Number(0.0, "length")]),
      "centered" => Boolean(true)
    ]),
    new BlueprintFeature("ring", "circular_pattern", [
      "source" => Text("ribs"),
      "count" => Number(4.0, ""),
      "radius" => Units.lengthMm(50.0),
      "orient" => Boolean(false)
    ])
  ], 32, "test-").unwrap();

  Expect.equal(prog.ops.length, 6);
  Expect.equal(prog.ops[0].opcode, FeatureGraphOpCode.BOX);
  Expect.equal(prog.ops[0].tag, "test-base");
  Expect.that(approx(prog.ops[0].ax, -50.0));
  Expect.that(approx(prog.ops[0].ay, -30.0));
  Expect.that(approx(prog.ops[0].az, 0.0));
  Expect.equal(prog.ops[1].opcode, FeatureGraphOpCode.CYLINDER);
  Expect.equal(prog.ops[2].opcode, FeatureGraphOpCode.FUSE);
  Expect.equal(prog.ops[3].opcode, FeatureGraphOpCode.HOLE);
  Expect.equal(prog.ops[4].opcode, FeatureGraphOpCode.LINEAR_PATTERN);
  Expect.that(approx(prog.ops[4].cx, -20.0));
  Expect.that(approx(prog.ops[4].cy, -7.5));
  Expect.equal(prog.ops[5].opcode, FeatureGraphOpCode.CIRCULAR_PATTERN);
  Expect.equal(prog.ops[5].flags, FeatureGraphOpCode.FLAG_CIRCULAR_NO_ORIENT);
}

@:test function featureGraphProgramTessellatesBulgeArcsShapesAndWinding():Void {
  final prog = FeatureGraphProgram.fromFeatures([
    new BlueprintFeature("plate", "extrude", [
      "shape" => Text("rounded_rect"),
      "width" => Units.lengthMm(60.0),
      "height" => Units.lengthMm(40.0),
      "radius" => Units.lengthMm(8.0),
      "amount" => Units.lengthMm(10.0),
      "holes" => List([
        Record([
          "shape" => Text("slot"),
          "length" => Units.lengthMm(20.0),
          "width" => Units.lengthMm(6.0)
        ])
      ])
    ]),
    new BlueprintFeature("capsule", "extrude", [
      "points" => List([
        List([Number(-10.0, "length"), Number(-8.0, "length"), Number(0.0, "")]),
        List([Number(10.0, "length"), Number(-8.0, "length"), Number(1.0, "")]),
        List([Number(10.0, "length"), Number(8.0, "length"), Number(0.0, "")]),
        List([Number(-10.0, "length"), Number(8.0, "length"), Number(1.0, "")])
      ]),
      "height" => Units.lengthMm(12.0)
    ])
  ]).unwrap();

  Expect.equal(prog.ops.length, 2);
  Expect.equal(prog.ops[0].opcode, FeatureGraphOpCode.EXTRUDE);
  Expect.equal(prog.ops[0].profileLoopCount, 2);
  Expect.equal(prog.profileLoopCounts.length, 3);

  // Outer loop must be CCW (> 0 area) and hole loop must be CW (< 0 area).
  final n0 = prog.profileLoopCounts[0];
  final n1 = prog.profileLoopCounts[1];
  final outerPts = [for (i in 0...n0) {x: prog.profileXy[i * 2], y: prog.profileXy[i * 2 + 1]}];
  final holePts = [for (i in 0...n1) {x: prog.profileXy[(n0 + i) * 2], y: prog.profileXy[(n0 + i) * 2 + 1]}];
  Expect.that(FeatureGraphProgram.signedArea2D(outerPts) > 0.0);
  Expect.that(FeatureGraphProgram.signedArea2D(holePts) < 0.0);

  // Capsule bulge bounds must hit exact [-18, 18] x [-8, 8] x [0, 12].
  final capsuleOnly = FeatureGraphProgram.fromFeatures([
    new BlueprintFeature("capsule", "extrude", [
      "points" => List([
        List([Number(-10.0, "length"), Number(-8.0, "length"), Number(0.0, "")]),
        List([Number(10.0, "length"), Number(-8.0, "length"), Number(1.0, "")]),
        List([Number(10.0, "length"), Number(8.0, "length"), Number(0.0, "")]),
        List([Number(-10.0, "length"), Number(8.0, "length"), Number(1.0, "")])
      ]),
      "height" => Units.lengthMm(12.0)
    ])
  ]).unwrap();
  final cb = FeatureGraphProgram.estimateBounds(capsuleOnly);
  Expect.that(cb != null);
  if (cb != null) {
    Expect.that(approx(cb.minX, -18.0));
    Expect.that(approx(cb.maxX, 18.0));
    Expect.that(approx(cb.minY, -8.0));
    Expect.that(approx(cb.maxY, 8.0));
    Expect.that(approx(cb.minZ, 0.0));
    Expect.that(approx(cb.maxZ, 12.0));
  }
}

@:test function featureGraphLowererLowersHxonPartsAppliesParamsAndPreservesFallback():Void {
  final partSource =
    '
part "Parametric Plate" #pp1 {
  length_unit = "mm"
  param "width" #pw { export = true value = 100mm }
  param "height" #ph { export = true value = 12mm }
  block "Base" #b1 { x = param.width.value y = 60mm z = param.height.value }
  hole "Bore" #h1 { target = #b1 style = "counterbore" mode = "through-all" x = 0mm y = 0mm diameter = 8mm recess_diameter = 14mm recess_depth = 4mm }
}
';
  final progDefault = FeatureGraphLowerer.lowerHxonPart(partSource).unwrap();
  Expect.that(progDefault != null);
  if (progDefault != null) {
    // 1 box + 2 hole ops (bore + counterbore recess)
    Expect.equal(progDefault.ops.length, 3);
    final b = FeatureGraphProgram.estimateBounds(progDefault);
    Expect.that(b != null);
    if (b != null) {
      Expect.that(approx(b.minX, -50.0));
      Expect.that(approx(b.maxX, 50.0));
      Expect.that(approx(b.maxZ, 12.0));
    }
  }

  // Override params directly without rewriting source.
  final overrides:Map<String, Value> = [
    "width" => Number(160.0, "length"),
    "height" => Number(20.0, "")
  ];
  final progOverridden = FeatureGraphLowerer.lowerHxonPart(partSource, overrides).unwrap();
  Expect.that(progOverridden != null);
  if (progOverridden != null) {
    final b = FeatureGraphProgram.estimateBounds(progOverridden);
    Expect.that(b != null);
    if (b != null) {
      Expect.that(approx(b.minX, -80.0));
      Expect.that(approx(b.maxX, 80.0));
      Expect.that(approx(b.maxZ, 20.0));
    }
  }

  // Constrained sketch with a constraint must return Ok(null) (clean fallback to DocumentHxon).
  final constrainedSource =
    '
part "Constrained" #c1 {
  length_unit = "mm"
  constrained "Sketch" #s1 {
    point #p0 { x = 0mm y = 0mm }
    point #p1 { x = 40mm y = 0mm }
    point #p2 { x = 40mm y = 20mm }
    point #p3 { x = 0mm y = 20mm }
    line #l0 { start = "p0" end = "p1" }
    line #l1 { start = "p1" end = "p2" }
    line #l2 { start = "p2" end = "p3" }
    line #l3 { start = "p3" end = "p0" }
    fixed #f0 { point = "p0" }
  }
  extrude "Solid" #e1 { source = #s1 amount = 10mm }
}
';
  Expect.that(FeatureGraphLowerer.tryLowerSource(constrainedSource).unwrap() == null);

  // Explicit edge-ID fillet must return Ok(null) (clean fallback to DocumentHxon).
  final explicitEdgeFilletSource =
    '
part "Explicit Edge Filleted" #f1 {
  length_unit = "mm"
  block "Base" #b1 { x = 40mm y = 40mm z = 10mm }
  fillet "Picked Edge" #fl1 { source = #b1 radius = 2mm edge_name = "box.+x|box.+z" }
}
';
  Expect.that(FeatureGraphLowerer.tryLowerSource(explicitEdgeFilletSource).unwrap() == null);

  // Selective edge fillet (top/vertical/all) lowers cleanly to FILLET with exact bitflags!
  final selectiveFilletSource =
    '
part "Selective Filleted" #f2 {
  length_unit = "mm"
  block "Base" #b1 { x = 40mm y = 40mm z = 10mm }
  fillet "Vertical Edges" #fl1 { source = #b1 radius = 2mm edges = "vertical" }
  chamfer "Top Rim" #ch1 { source = #fl1 distance = 1mm edges = "top" }
}
';
  final selProg = FeatureGraphLowerer.lowerHxonPart(selectiveFilletSource).unwrap();
  Expect.that(selProg != null);
  if (selProg != null) {
    Expect.equal(selProg.ops.length, 3);
    Expect.equal(selProg.ops[1].opcode, FeatureGraphOpCode.FILLET);
    Expect.equal(selProg.ops[1].flags, FeatureGraphOpCode.EDGE_SELECT_VERTICAL);
    Expect.equal(selProg.ops[2].opcode, FeatureGraphOpCode.CHAMFER);
    Expect.equal(selProg.ops[2].flags, FeatureGraphOpCode.EDGE_SELECT_TOP);
  }
}

@:test function featureGraphEstimateBoundsHandlesCutRevolveTiltedCylinderAndPatterns():Void {
  // 1. Cut excludes subtracted tool bounds!
  final cutProg = FeatureGraphProgram.fromFeatures([
    new BlueprintFeature("body", "box", [
      "x" => Units.lengthMm(40.0),
      "y" => Units.lengthMm(20.0),
      "z" => Units.lengthMm(10.0)
    ]),
    new BlueprintFeature("huge_tool", "box", [
      "x" => Units.lengthMm(500.0),
      "y" => Units.lengthMm(500.0),
      "z" => Units.lengthMm(500.0),
      "ox" => Units.lengthMm(100.0)
    ]),
    new BlueprintFeature("cut_out", "cut", ["first" => Text("body"), "second" => Text("huge_tool")])
  ]).unwrap();
  final cutB = FeatureGraphProgram.estimateBounds(cutProg);
  Expect.that(cutB != null);
  if (cutB != null) {
    Expect.that(approx(cutB.minX, -20.0));
    Expect.that(approx(cutB.maxX, 20.0));
    Expect.that(approx(cutB.minY, -10.0));
    Expect.that(approx(cutB.maxY, 10.0));
    Expect.that(approx(cutB.minZ, 0.0));
    Expect.that(approx(cutB.maxZ, 10.0));
  }

  // 2. Partial 180-deg revolve around Z axis: outer radius 25, inner 15, height [0, 12] -> X in [-25, 25], Y in [0, 25].
  final revProg = FeatureGraphProgram.fromFeatures([
    new BlueprintFeature("half_ring", "revolve", [
      "points" => List([
        List([Number(15.0, "length"), Number(0.0, "length")]),
        List([Number(25.0, "length"), Number(0.0, "length")]),
        List([Number(25.0, "length"), Number(12.0, "length")]),
        List([Number(15.0, "length"), Number(12.0, "length")])
      ]),
      "angle" => Number(180.0, ""),
      "axis" => List([Number(0.0, ""), Number(0.0, ""), Number(1.0, "")]),
      "xAxis" => List([Number(1.0, ""), Number(0.0, ""), Number(0.0, "")])
    ])
  ]).unwrap();
  final revB = FeatureGraphProgram.estimateBounds(revProg);
  Expect.that(revB != null);
  if (revB != null) {
    Expect.that(approx(revB.minX, -25.0, 1e-4));
    Expect.that(approx(revB.maxX, 25.0, 1e-4));
    Expect.that(approx(revB.minY, 0.0, 1e-4));
    Expect.that(approx(revB.maxY, 25.0, 1e-4));
    Expect.that(approx(revB.minZ, 0.0, 1e-4));
    Expect.that(approx(revB.maxZ, 12.0, 1e-4));
  }

  // 3. Cylinder along X axis with radius 10 from 0 to 50 -> X in [0, 50], Y/Z in [-10, 10].
  final cylProg = FeatureGraphProgram.fromFeatures([
    new BlueprintFeature("shaft", "cylinder", [
      "radius" => Units.lengthMm(10.0),
      "from" => Units.lengthMm(0.0),
      "to" => Units.lengthMm(50.0),
      "axis" => List([Number(1.0, ""), Number(0.0, ""), Number(0.0, "")])
    ])
  ]).unwrap();
  final cylB = FeatureGraphProgram.estimateBounds(cylProg);
  Expect.that(cylB != null);
  if (cylB != null) {
    Expect.that(approx(cylB.minX, 0.0));
    Expect.that(approx(cylB.maxX, 50.0));
    Expect.that(approx(cylB.minY, -10.0));
    Expect.that(approx(cylB.maxY, 10.0));
    Expect.that(approx(cylB.minZ, -10.0));
    Expect.that(approx(cylB.maxZ, 10.0));
  }

  // 4. Circular pattern (4 copies of a 6x6x8 box at radius 30 around Z, orient=false) -> [-33, 33] x [-33, 33] x [0, 8].
  final patProg = FeatureGraphProgram.fromFeatures([
    new BlueprintFeature("lug", "box", [
      "x" => Units.lengthMm(6.0),
      "y" => Units.lengthMm(6.0),
      "z" => Units.lengthMm(8.0)
    ]),
    new BlueprintFeature("ring", "circular_pattern", [
      "source" => Text("lug"),
      "count" => Number(4.0, ""),
      "radius" => Units.lengthMm(30.0),
      "orient" => Boolean(false)
    ])
  ]).unwrap();
  final patB = FeatureGraphProgram.estimateBounds(patProg);
  Expect.that(patB != null);
  if (patB != null) {
    Expect.that(approx(patB.minX, -33.0, 1e-4));
    Expect.that(approx(patB.maxX, 33.0, 1e-4));
    Expect.that(approx(patB.minY, -33.0, 1e-4));
    Expect.that(approx(patB.maxY, 33.0, 1e-4));
    Expect.that(approx(patB.minZ, 0.0, 1e-4));
    Expect.that(approx(patB.maxZ, 8.0, 1e-4));
  }
}

@:test function featureGraphLowererResolvesDatumPlaneAndDatumAxis():Void {
  final source =
    '
part "Datum Reference Lowering" #drl1 {
  length_unit = "mm"
  output = #u1
  datumPlane "Base Offset" #dp0 {
    mode = "offset"
    base = "XY"
    offset = 6mm
  }
  datumPlane "Chained Offset" #dp1 {
    mode = "offset"
    from = #dp0
    offset = 4mm
  }
  datumAxis "Spindle Axis" #da1 {
    origin_x = 15mm
    origin_y = 0mm
    origin_z = 0mm
    direction = [0, 0, 1]
  }
  sketch "Top Pad" #s1 {
    datum_plane = #dp1
    profile = "rectangle"
    width = 40mm
    height = 20mm
  }
  extrude "Pad" #e1 { source = #s1 amount = 8mm }
  cylinder "Boss" #c1 {
    datum_axis = #da1
    radius = 6mm
    from = 0mm
    to = 22mm
  }
  boolean "Merged" #u1 { operation = "fuse" first = #e1 second = #c1 }
}
';
  final prog = FeatureGraphLowerer.lowerHxonPart(source).unwrap();
  Expect.that(prog != null);
  if (prog != null) {
    Expect.equal(prog.ops.length, 3);
    final b = FeatureGraphProgram.estimateBounds(prog);
    Expect.that(b != null);
    if (b != null) {
      Expect.that(approx(b.minX, -20.0, 1e-4));
      Expect.that(approx(b.maxX, 21.0, 1e-4));
      Expect.that(approx(b.minY, -10.0, 1e-4));
      Expect.that(approx(b.maxY, 10.0, 1e-4));
      Expect.that(approx(b.minZ, 0.0, 1e-4));
      Expect.that(approx(b.maxZ, 22.0, 1e-4));
    }
  }

  // Face-supported datumPlane falls back cleanly to DocumentHxon (`Ok(null)`).
  final faceSupportSource =
    '
part "Face Datum Fallback" #fdf1 {
  length_unit = "mm"
  block "Base" #b1 { x = 40mm y = 40mm z = 10mm }
  datumPlane "Top Face" #dp_face {
    mode = "offset"
    support = #b1
    face_axis = [0, 0, 1]
    offset = 5mm
  }
  sketch "Pad" #s1 { datum_plane = #dp_face profile = "rectangle" width = 20mm height = 20mm }
  extrude "Ext" #e1 { source = #s1 amount = 5mm }
}
';
  Expect.that(FeatureGraphLowerer.tryLowerSource(faceSupportSource).unwrap() == null);
}

@:test function featureGraphLoftAndSelectiveFilletEncodingAndBounds():Void {
  // 1. Multi-section square-to-circle loft encoding, profileLoopZ, JSON wire output, and tight bounds.
  final loftProg = FeatureGraphProgram.fromFeatures([
    new BlueprintFeature("reducer", "loft", [
      "ruled" => Boolean(true),
      "sections" => List([
        Record([
          "shape" => Text("rect"),
          "width" => Units.lengthMm(40.0),
          "height" => Units.lengthMm(30.0),
          "z" => Units.lengthMm(0.0)
        ]),
        Record([
          "shape" => Text("circle"),
          "radius" => Units.lengthMm(12.0),
          "z" => Units.lengthMm(14.0)
        ]),
        Record([
          "shape" => Text("circle"),
          "radius" => Units.lengthMm(8.0),
          "z" => Units.lengthMm(50.0)
        ])
      ])
    ])
  ], 32).unwrap();
  Expect.equal(loftProg.ops.length, 1);
  Expect.equal(loftProg.ops[0].opcode, FeatureGraphOpCode.LOFT);
  Expect.equal(loftProg.ops[0].flags, FeatureGraphOpCode.FLAG_LOFT_RULED);
  Expect.equal(loftProg.ops[0].profileLoopCount, 3);
  Expect.equal(loftProg.profileLoopZ.length, 3);
  Expect.that(approx(loftProg.profileLoopZ[0], 0.0));
  Expect.that(approx(loftProg.profileLoopZ[1], 14.0));
  Expect.that(approx(loftProg.profileLoopZ[2], 50.0));

  final loftB = FeatureGraphProgram.estimateBounds(loftProg);
  Expect.that(loftB != null);
  if (loftB != null) {
    Expect.that(approx(loftB.minX, -20.0));
    Expect.that(approx(loftB.maxX, 20.0));
    Expect.that(approx(loftB.minY, -15.0));
    Expect.that(approx(loftB.maxY, 15.0));
    Expect.that(approx(loftB.minZ, 0.0));
    Expect.that(approx(loftB.maxZ, 50.0));
  }

  // 2. Selective fillet with feature_tag does NOT consume the referenced tag op!
  final bossProg = FeatureGraphProgram.fromFeatures([
    new BlueprintFeature("base", "box", [
      "x" => Units.lengthMm(60.0),
      "y" => Units.lengthMm(40.0),
      "z" => Units.lengthMm(10.0)
    ]),
    new BlueprintFeature("boss", "cylinder", [
      "radius" => Units.lengthMm(10.0),
      "from" => Units.lengthMm(10.0),
      "to" => Units.lengthMm(25.0)
    ]),
    new BlueprintFeature("body", "fuse", ["first" => Text("base"), "second" => Text("boss")]),
    new BlueprintFeature("boss_fillet", "fillet", [
      "source" => Text("body"),
      "radius" => Units.lengthMm(1.5),
      "edges" => List([Text("top")]),
      "feature" => Text("boss")
    ])
  ]).unwrap();
  Expect.equal(bossProg.ops.length, 4);
  Expect.equal(bossProg.ops[3].opcode, FeatureGraphOpCode.FILLET);
  Expect.equal(bossProg.ops[3].target, 2);
  Expect.equal(bossProg.ops[3].tool, 1);
  Expect.equal(bossProg.ops[3].flags,
    FeatureGraphOpCode.EDGE_SELECT_TOP | FeatureGraphOpCode.EDGE_SELECT_FEATURE_TAG);

  // 3. .part.hxon multi-section loft lowers cleanly with non-uniform Z stations!
  final loftHxon =
    '
part "Reducer" #aa11 {
  length_unit = "mm"
  output = "b1"
  sketch "Inlet" #a1 { profile = "circle" width = 25mm }
  sketch "Shoulder" #a2 { profile = "circle" width = 21mm z = 14mm }
  sketch "Outlet" #a3 { profile = "circle" width = 12mm z = 50mm }
  loft "Transition" #b1 { sections = ["a1", "a2", "a3"] ruled = true }
}
';
  final loftHxonProg = FeatureGraphLowerer.lowerHxonPart(loftHxon).unwrap();
  Expect.that(loftHxonProg != null);
  if (loftHxonProg != null) {
    Expect.equal(loftHxonProg.ops.length, 1);
    Expect.equal(loftHxonProg.ops[0].opcode, FeatureGraphOpCode.LOFT);
    Expect.equal(loftHxonProg.profileLoopZ.length, 3);
    Expect.that(approx(loftHxonProg.profileLoopZ[1], 14.0));
    Expect.that(approx(loftHxonProg.profileLoopZ[2], 50.0));
  }
}

@:test function featureGraphSweepAndShellEncodingLoweringAndBounds():Void {
  // 1. Hollow circular pipe Sweep along 90-deg bend: pathXyz/pathPointCounts + tight bounds.
  final pipeProg = FeatureGraphProgram.fromFeatures([
    new BlueprintFeature("pipe", "sweep", [
      "shape" => Text("circle"),
      "radius" => Units.lengthMm(10.0),
      "holes" => List([
        Record(["shape" => Text("circle"), "radius" => Units.lengthMm(7.0)])
      ]),
      "path" => List([
        List([Units.lengthMm(0.0), Units.lengthMm(0.0), Units.lengthMm(0.0)]),
        List([Units.lengthMm(60.0), Units.lengthMm(0.0), Units.lengthMm(0.0)]),
        List([Units.lengthMm(60.0), Units.lengthMm(50.0), Units.lengthMm(0.0)])
      ])
    ])
  ], 48).unwrap();
  Expect.equal(pipeProg.ops.length, 1);
  Expect.equal(pipeProg.ops[0].opcode, FeatureGraphOpCode.SWEEP);
  Expect.equal(pipeProg.ops[0].flags, 0);
  Expect.equal(pipeProg.ops[0].profileLoopOffset, 0);
  Expect.equal(pipeProg.ops[0].profileLoopCount, 2);
  Expect.that(approx(pipeProg.ops[0].p0, 0.0));
  Expect.that(approx(pipeProg.ops[0].p1, 3.0));
  Expect.equal(pipeProg.pathPointCounts.length, 1);
  Expect.equal(pipeProg.pathPointCounts[0], 3);
  Expect.equal(pipeProg.pathXyz.length, 9);

  final pipeB = FeatureGraphProgram.estimateBounds(pipeProg);
  Expect.that(pipeB != null);
  if (pipeB != null) {
    Expect.that(approx(pipeB.minX, 0.0, 0.1));
    Expect.that(approx(pipeB.maxX, 70.0, 0.1));
    Expect.that(approx(pipeB.minY, -10.0, 0.1));
    Expect.that(approx(pipeB.maxY, 50.0, 0.1));
    Expect.that(approx(pipeB.minZ, -10.0, 0.1));
    Expect.that(approx(pipeB.maxZ, 10.0, 0.1));
  }

  // 2. Closed rectangular frame Sweep + bendRadius filleting on interior corners.
  final frameProg = FeatureGraphProgram.fromFeatures([
    new BlueprintFeature("frame", "sweep", [
      "shape" => Text("rect"),
      "width" => Units.lengthMm(8.0),
      "height" => Units.lengthMm(8.0),
      "closed" => Boolean(true),
      "path" => List([
        List([Units.lengthMm(0.0), Units.lengthMm(0.0), Units.lengthMm(0.0)]),
        List([Units.lengthMm(80.0), Units.lengthMm(0.0), Units.lengthMm(0.0)]),
        List([Units.lengthMm(80.0), Units.lengthMm(60.0), Units.lengthMm(0.0)]),
        List([Units.lengthMm(0.0), Units.lengthMm(60.0), Units.lengthMm(0.0)])
      ])
    ])
  ]).unwrap();
  Expect.equal(frameProg.ops[0].opcode, FeatureGraphOpCode.SWEEP);
  Expect.equal(frameProg.ops[0].flags, FeatureGraphOpCode.FLAG_SWEEP_CLOSED);
  final frameB = FeatureGraphProgram.estimateBounds(frameProg);
  Expect.that(frameB != null);
  if (frameB != null) {
    Expect.that(approx(frameB.minX, -4.0, 1e-3));
    Expect.that(approx(frameB.maxX, 84.0, 1e-3));
    Expect.that(approx(frameB.minY, -4.0, 1e-3));
    Expect.that(approx(frameB.maxY, 64.0, 1e-3));
    Expect.that(approx(frameB.minZ, -4.0, 1e-3));
    Expect.that(approx(frameB.maxZ, 4.0, 1e-3));
  }

  // 3. Shell encoding: open faces + feature tag (non-consuming) + outward bounds expansion.
  final shellProg = FeatureGraphProgram.fromFeatures([
    new BlueprintFeature("base", "box", [
      "x" => Units.lengthMm(60.0),
      "y" => Units.lengthMm(40.0),
      "z" => Units.lengthMm(30.0)
    ]),
    new BlueprintFeature("boss", "box", [
      "x" => Units.lengthMm(20.0),
      "y" => Units.lengthMm(20.0),
      "z" => Units.lengthMm(10.0),
      "oz" => Units.lengthMm(30.0)
    ]),
    new BlueprintFeature("joined", "fuse", ["first" => Text("base"), "second" => Text("boss")]),
    new BlueprintFeature("hollow", "shell", [
      "source" => Text("joined"),
      "thickness" => Units.lengthMm(3.0),
      "openFaces" => List([Text("top"), Text("front")]),
      "feature" => Text("boss"),
      "outward" => Boolean(true)
    ])
  ]).unwrap();
  Expect.equal(shellProg.ops.length, 4);
  Expect.equal(shellProg.ops[3].opcode, FeatureGraphOpCode.SHELL);
  Expect.equal(shellProg.ops[3].target, 2);
  Expect.equal(shellProg.ops[3].tool, 1);
  Expect.equal(shellProg.ops[3].flags,
    FeatureGraphOpCode.FACE_SELECT_TOP | FeatureGraphOpCode.FACE_SELECT_FRONT
    | FeatureGraphOpCode.FACE_SELECT_FEATURE_TAG | FeatureGraphOpCode.FLAG_SHELL_OUTWARD);
  Expect.that(approx(shellProg.ops[3].p0, 3.0));
  final shellB = FeatureGraphProgram.estimateBounds(shellProg);
  Expect.that(shellB != null);
  if (shellB != null) {
    Expect.that(approx(shellB.minX, -33.0, 1e-3));
    Expect.that(approx(shellB.maxX, 33.0, 1e-3));
    Expect.that(approx(shellB.minZ, -3.0, 1e-3));
    Expect.that(approx(shellB.maxZ, 43.0, 1e-3));
  }

  // 4. .part.hxon sweep lowering (unconstrained open polyline + arc path) & shell lowering + fallback checks!
  final sweepHxon =
    '
part "Elbow Tube" #et1 {
  length_unit = "mm"
  output = #sw1
  sketch "Section" #sec1 { plane = "YZ" profile = "rectangle" width = 10mm height = 10mm }
  constrained "Path" #pth1 {
    open_path = true
    point #p0 { x = 0mm y = 0mm }
    point #p1 { x = 50mm y = 0mm }
    point #p2 { x = 50mm y = 40mm }
    line #l0 { start = "p0" end = "p1" }
    line #l1 { start = "p1" end = "p2" }
  }
  sweep "Tube" #sw1 { profile = #sec1 path = #pth1 }
}
';
  final sweepHxonProg = FeatureGraphLowerer.lowerHxonPart(sweepHxon).unwrap();
  Expect.that(sweepHxonProg != null);
  if (sweepHxonProg != null) {
    Expect.equal(sweepHxonProg.ops.length, 1);
    Expect.equal(sweepHxonProg.ops[0].opcode, FeatureGraphOpCode.SWEEP);
    Expect.equal(sweepHxonProg.pathPointCounts[0], 3);
  }

  final shellHxon =
    '
part "Open Tray" #ot1 {
  length_unit = "mm"
  block "Blank" #b1 { x = 60mm y = 40mm z = 30mm }
  shell "Tray" #sh1 { source = #b1 face_axis = [0, 0, 1] thickness = -3mm }
}
';
  final shellHxonProg = FeatureGraphLowerer.lowerHxonPart(shellHxon).unwrap();
  Expect.that(shellHxonProg != null);
  if (shellHxonProg != null) {
    Expect.equal(shellHxonProg.ops.length, 2);
    Expect.equal(shellHxonProg.ops[1].opcode, FeatureGraphOpCode.SHELL);
    Expect.equal(shellHxonProg.ops[1].flags, FeatureGraphOpCode.FACE_SELECT_TOP);
    Expect.that(approx(shellHxonProg.ops[1].p0, 3.0));
  }

  // Explicit persistent face_name in .part.hxon shell falls back cleanly to DocumentHxon (`Ok(null)`).
  final namedFaceShellHxon =
    '
part "Named Face Shell" #nfs1 {
  length_unit = "mm"
  block "Blank" #b1 { x = 60mm y = 40mm z = 30mm }
  shell "Tray" #sh1 { source = #b1 face_axis = [0, 0, 1] face_name = "hxon-b1:box.+z" thickness = -3mm }
}
';
  Expect.that(FeatureGraphLowerer.tryLowerSource(namedFaceShellHxon).unwrap() == null);
}
