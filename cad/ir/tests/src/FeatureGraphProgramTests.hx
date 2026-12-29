import materia.cad.ir.FeatureGraphLowerer;
import materia.cad.ir.FeatureGraphProgram;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphOpCode;
import materia.component.Blueprint.BlueprintFeature;
import materia.component.Blueprint.PartBodySource;
import std.expression.Units;
import std.expression.Value;
import std.test.Expect;

function approx(a:Float, b:Float, tol:Float = 1e-6):Bool
  return Math.abs(a - b) <= tol;

@:test function featureGraphProgramEncodesAllPrimitivesBooleansAndPatterns():Void {
  final prog = FeatureGraphProgram.fromFeatures([
    BlueprintFeature("base", "box", [
      "x" => Units.lengthMm(100.0),
      "y" => Units.lengthMm(60.0),
      "z" => Units.lengthMm(10.0)
    ]),
    BlueprintFeature("boss", "cylinder", [
      "radius" => Units.lengthMm(12.0),
      "from" => Units.lengthMm(10.0),
      "to" => Units.lengthMm(25.0)
    ]),
    BlueprintFeature("merged", "fuse", ["first" => Text("base"), "second" => Text("boss")]),
    BlueprintFeature("bore", "hole", [
      "target" => Text("merged"),
      "diameter" => Units.lengthMm(8.0),
      "from" => Units.lengthMm(-2.0),
      "to" => Units.lengthMm(28.0)
    ]),
    BlueprintFeature("ribs", "linear_pattern", [
      "source" => Text("bore"),
      "count_x" => Number(3.0, ""),
      "count_y" => Number(2.0, ""),
      "step" => List([Number(20.0, "length"), Number(0.0, "length"), Number(0.0, "length")]),
      "step2" => List([Number(0.0, "length"), Number(15.0, "length"), Number(0.0, "length")]),
      "centered" => Boolean(true)
    ]),
    BlueprintFeature("ring", "circular_pattern", [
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
    BlueprintFeature("plate", "extrude", [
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
    BlueprintFeature("capsule", "extrude", [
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
    BlueprintFeature("capsule", "extrude", [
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
    // 1 box + 1 atomic counterbore hole op (HOLE_FLAG_COUNTERBORE)
    Expect.equal(progDefault.ops.length, 2);
    Expect.equal(progDefault.ops[1].opcode, FeatureGraphOpCode.HOLE);
    Expect.equal(progDefault.ops[1].flags, FeatureGraphOpCode.HOLE_FLAG_COUNTERBORE);
    Expect.that(approx(progDefault.ops[1].p2, 4.0));
    Expect.that(approx(progDefault.ops[1].p3, 7.0));
    Expect.that(approx(progDefault.ops[1].cx, 4.0));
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
    BlueprintFeature("body", "box", [
      "x" => Units.lengthMm(40.0),
      "y" => Units.lengthMm(20.0),
      "z" => Units.lengthMm(10.0)
    ]),
    BlueprintFeature("huge_tool", "box", [
      "x" => Units.lengthMm(500.0),
      "y" => Units.lengthMm(500.0),
      "z" => Units.lengthMm(500.0),
      "ox" => Units.lengthMm(100.0)
    ]),
    BlueprintFeature("cut_out", "cut", ["first" => Text("body"), "second" => Text("huge_tool")])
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
    BlueprintFeature("half_ring", "revolve", [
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
    BlueprintFeature("shaft", "cylinder", [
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
    BlueprintFeature("lug", "box", [
      "x" => Units.lengthMm(6.0),
      "y" => Units.lengthMm(6.0),
      "z" => Units.lengthMm(8.0)
    ]),
    BlueprintFeature("ring", "circular_pattern", [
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
    BlueprintFeature("reducer", "loft", [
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
    BlueprintFeature("base", "box", [
      "x" => Units.lengthMm(60.0),
      "y" => Units.lengthMm(40.0),
      "z" => Units.lengthMm(10.0)
    ]),
    BlueprintFeature("boss", "cylinder", [
      "radius" => Units.lengthMm(10.0),
      "from" => Units.lengthMm(10.0),
      "to" => Units.lengthMm(25.0)
    ]),
    BlueprintFeature("body", "fuse", ["first" => Text("base"), "second" => Text("boss")]),
    BlueprintFeature("boss_fillet", "fillet", [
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
    BlueprintFeature("pipe", "sweep", [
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
    BlueprintFeature("frame", "sweep", [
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
    BlueprintFeature("base", "box", [
      "x" => Units.lengthMm(60.0),
      "y" => Units.lengthMm(40.0),
      "z" => Units.lengthMm(30.0)
    ]),
    BlueprintFeature("boss", "box", [
      "x" => Units.lengthMm(20.0),
      "y" => Units.lengthMm(20.0),
      "z" => Units.lengthMm(10.0),
      "oz" => Units.lengthMm(30.0)
    ]),
    BlueprintFeature("joined", "fuse", ["first" => Text("base"), "second" => Text("boss")]),
    BlueprintFeature("hollow", "shell", [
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

@:test function featureGraphMirrorDraftedExtrudeAndDraftEncodingBoundsAndLowering():Void {
  // 1. Mirror encoding (`plane: "YZ"`, `keepOriginal: true`, tilted normal) & exact reflected/unioned bounds.
  final mirCopyProg = FeatureGraphProgram.fromFeatures([
    BlueprintFeature("arm", "box", [
      "x" => Units.lengthMm(30.0),
      "y" => Units.lengthMm(12.0),
      "z" => Units.lengthMm(10.0),
      "align" => List([Text("min"), Text("min"), Text("min")])
    ]),
    BlueprintFeature("mir", "mirror", [
      "source" => Text("arm"),
      "plane" => Text("YZ")
    ])
  ]).unwrap();
  Expect.equal(mirCopyProg.ops.length, 2);
  Expect.equal(mirCopyProg.ops[1].opcode, FeatureGraphOpCode.MIRROR);
  Expect.equal(mirCopyProg.ops[1].flags, 0);
  Expect.equal(mirCopyProg.ops[1].target, 0);
  Expect.that(approx(mirCopyProg.ops[1].bx, 1.0));
  final mirCopyB = FeatureGraphProgram.estimateBounds(mirCopyProg);
  Expect.that(mirCopyB != null);
  if (mirCopyB != null) {
    Expect.that(approx(mirCopyB.minX, -30.0, 1e-3));
    Expect.that(approx(mirCopyB.maxX, 0.0, 1e-3));
    Expect.that(approx(mirCopyB.minY, 0.0, 1e-3));
    Expect.that(approx(mirCopyB.maxY, 12.0, 1e-3));
  }

  final mirJoinProg = FeatureGraphProgram.fromFeatures([
    BlueprintFeature("arm", "box", [
      "x" => Units.lengthMm(30.0),
      "y" => Units.lengthMm(12.0),
      "z" => Units.lengthMm(10.0),
      "align" => List([Text("min"), Text("min"), Text("min")])
    ]),
    BlueprintFeature("sym", "mirror", [
      "source" => Text("arm"),
      "plane" => Text("YZ"),
      "keepOriginal" => Boolean(true)
    ])
  ]).unwrap();
  Expect.equal(mirJoinProg.ops[1].flags, FeatureGraphOpCode.FLAG_MIRROR_KEEP_ORIGINAL);
  final mirJoinB = FeatureGraphProgram.estimateBounds(mirJoinProg);
  Expect.that(mirJoinB != null);
  if (mirJoinB != null) {
    Expect.that(approx(mirJoinB.minX, -30.0, 1e-3));
    Expect.that(approx(mirJoinB.maxX, 30.0, 1e-3));
  }

  // 2. Drafted Extrude (`draft` angle quantity 10deg & negative outward flare -5deg) + exact bounds!
  final draftExtProg = FeatureGraphProgram.fromFeatures([
    BlueprintFeature("taper", "extrude", [
      "shape" => Text("rect"),
      "width" => Units.lengthMm(40.0),
      "height" => Units.lengthMm(40.0),
      "amount" => Units.lengthMm(20.0),
      "draft" => Number(10.0 * (Math.PI / 180.0), "angle")
    ])
  ]).unwrap();
  Expect.equal(draftExtProg.ops[0].opcode, FeatureGraphOpCode.EXTRUDE);
  Expect.that(approx(draftExtProg.ops[0].p0, 20.0));
  Expect.that(approx(draftExtProg.ops[0].p1, 10.0, 1e-6));
  final draftExtB = FeatureGraphProgram.estimateBounds(draftExtProg);
  Expect.that(draftExtB != null);
  if (draftExtB != null) {
    Expect.that(approx(draftExtB.minX, -20.0, 1e-3));
    Expect.that(approx(draftExtB.maxX, 20.0, 1e-3));
    Expect.that(approx(draftExtB.maxZ, 20.0, 1e-3));
  }

  final flareExtProg = FeatureGraphProgram.fromFeatures([
    BlueprintFeature("flare", "extrude", [
      "shape" => Text("rect"),
      "width" => Units.lengthMm(40.0),
      "height" => Units.lengthMm(40.0),
      "amount" => Units.lengthMm(20.0),
      "draftDeg" => Number(-10.0, "")
    ])
  ]).unwrap();
  final flareB = FeatureGraphProgram.estimateBounds(flareExtProg);
  final expectedFlareHalf = 20.0 + 20.0 * Math.tan(10.0 * (Math.PI / 180.0));
  Expect.that(flareB != null);
  if (flareB != null) {
    Expect.that(approx(flareB.minX, -expectedFlareHalf, 1e-3));
    Expect.that(approx(flareB.maxX, expectedFlareHalf, 1e-3));
  }

  // 3. Draft op encoding (neutralOrigin, pull, angle quantity, non-consuming feature tag)
  final draftProg = FeatureGraphProgram.fromFeatures([
    BlueprintFeature("base", "box", [
      "x" => Units.lengthMm(60.0),
      "y" => Units.lengthMm(40.0),
      "z" => Units.lengthMm(20.0)
    ]),
    BlueprintFeature("boss", "box", [
      "x" => Units.lengthMm(20.0),
      "y" => Units.lengthMm(20.0),
      "z" => Units.lengthMm(15.0),
      "oz" => Units.lengthMm(20.0)
    ]),
    BlueprintFeature("joined", "fuse", ["first" => Text("base"), "second" => Text("boss")]),
    BlueprintFeature("taper", "draft", [
      "source" => Text("joined"),
      "angle" => Number(5.0 * (Math.PI / 180.0), "angle"),
      "pull" => List([Number(0.0, ""), Number(0.0, ""), Number(1.0, "")]),
      "z" => Units.lengthMm(20.0),
      "feature" => Text("boss")
    ])
  ]).unwrap();
  Expect.equal(draftProg.ops.length, 4);
  Expect.equal(draftProg.ops[3].opcode, FeatureGraphOpCode.DRAFT);
  Expect.equal(draftProg.ops[3].target, 2);
  Expect.equal(draftProg.ops[3].tool, 1);
  Expect.equal(draftProg.ops[3].flags, FeatureGraphOpCode.FACE_SELECT_FEATURE_TAG);
  Expect.that(approx(draftProg.ops[3].az, 20.0));
  Expect.that(approx(draftProg.ops[3].p0, 5.0, 1e-6));

  // 4. .part.hxon lowering for mirror, drafted extrude, all-wall draft, & named-face draft fallback!
  final mirrorHxon =
    '
part "Mirrored Bracket" #mb1 {
  length_unit = "mm"
  block "Half" #h1 { x = 20mm y = 10mm z = 8mm align = ["min", "min", "min"] }
  mirror "Full" #m1 { source = #h1 normal = [1, 0, 0] offset = 0mm mode = "fuse" }
}
';
  final mirHxonProg = FeatureGraphLowerer.lowerHxonPart(mirrorHxon).unwrap();
  Expect.that(mirHxonProg != null);
  if (mirHxonProg != null) {
    Expect.equal(mirHxonProg.ops.length, 2);
    Expect.equal(mirHxonProg.ops[1].opcode, FeatureGraphOpCode.MIRROR);
    Expect.equal(mirHxonProg.ops[1].flags, FeatureGraphOpCode.FLAG_MIRROR_KEEP_ORIGINAL);
  }

  final draftedExtHxon =
    '
part "Tapered Cup" #tc1 {
  length_unit = "mm"
  sketch "Base" #s1 { profile = "rectangle" width = 40mm height = 40mm }
  extrude "Wall" #e1 { source = #s1 amount = 20mm draft = 10deg }
}
';
  final dExtHxonProg = FeatureGraphLowerer.lowerHxonPart(draftedExtHxon).unwrap();
  Expect.that(dExtHxonProg != null);
  if (dExtHxonProg != null) {
    Expect.equal(dExtHxonProg.ops.length, 1);
    Expect.equal(dExtHxonProg.ops[0].opcode, FeatureGraphOpCode.EXTRUDE);
    Expect.that(approx(dExtHxonProg.ops[0].p1, 10.0, 1e-6));
  }

  final allWallDraftHxon =
    '
part "Drafted Block" #db1 {
  length_unit = "mm"
  block "Blank" #b1 { x = 60mm y = 40mm z = 20mm }
  draft "Taper" #d1 { source = #b1 pull = [0, 0, 1] offset = 0mm angle = 5deg }
}
';
  final draftHxonProg = FeatureGraphLowerer.lowerHxonPart(allWallDraftHxon).unwrap();
  Expect.that(draftHxonProg != null);
  if (draftHxonProg != null) {
    Expect.equal(draftHxonProg.ops.length, 2);
    Expect.equal(draftHxonProg.ops[1].opcode, FeatureGraphOpCode.DRAFT);
    Expect.that(approx(draftHxonProg.ops[1].p0, 5.0, 1e-6));
  }

  // Named single-face draft (like examples/drafted-tray.part.hxon) cleanly falls back to DocumentHxon.
  final namedDraftHxon =
    '
part "Single Wall Draft" #swd1 {
  length_unit = "mm"
  block "Blank" #b1 { x = 60mm y = 40mm z = 20mm }
  draft "Taper" #d1 { source = #b1 face_axis = [1, 0, 0] face_name = "hxon-b1:box.+x" pull = [0, 0, 1] offset = 0mm angle = 8deg }
}
';
  Expect.that(FeatureGraphLowerer.tryLowerSource(namedDraftHxon).unwrap() == null);
}

function expectOk<T>(res:Result<T, String>):T {
  return switch res {
    case Ok(v): v;
    case Err(e): throw Exception('Expected Ok, got Err($e)');
  };
}

@:test function featureGraphProgramHelixAndRibEncodingAndLowering():Void {
  // 1. Helix resolution modes: (turns + pitch), (height + turns), (height + pitch), and 3-of-3 consistency
  final springProg = expectOk(FeatureGraphProgram.fromFeatures([
    BlueprintFeature("coil", "helix", [
      "radius" => Units.lengthMm(15.0),
      "turns" => Number(3.0, ""),
      "pitch" => Units.lengthMm(10.0),
      "profile" => Record([
        "shape" => Text("circle"),
        "radius" => Units.lengthMm(2.0),
        "segments" => Number(16.0, "")
      ]),
      "segmentsPerTurn" => Number(24.0, "")
    ])
  ], 32, "test-"));
  Expect.equal(springProg.ops.length, 1);
  Expect.equal(springProg.ops[0].opcode, FeatureGraphOpCode.SWEEP);
  Expect.equal(springProg.ops[0].flags, 0);
  Expect.equal(springProg.ops[0].profileLoopCount, 1);
  Expect.equal(Math.round(springProg.ops[0].p1), 73); // 3 * 24 + 1
  Expect.equal(springProg.pathXyz.length, 73 * 3);
  final sb = FeatureGraphProgram.estimateBounds(springProg);
  Expect.that(sb != null);
  if (sb != null) {
    Expect.that(approx(sb.minX, -17.0, 0.25));
    Expect.that(approx(sb.maxX, 17.0, 0.25));
    Expect.that(approx(sb.minY, -17.0, 0.25));
    Expect.that(approx(sb.maxY, 17.0, 0.25));
    Expect.that(sb.maxZ >= 29.5 && sb.maxZ <= 32.5);
  }

  // Tapered conical left-handed helix with height + turns + startAngle + arbitrary axis + clamped segmentsPerTurn
  final coneProg = expectOk(FeatureGraphProgram.fromFeatures([
    BlueprintFeature("cone", "helix_sweep", [
      "radius" => Units.lengthMm(20.0),
      "endRadius" => Units.lengthMm(8.0),
      "height" => Units.lengthMm(24.0),
      "turns" => Number(2.0, ""),
      "startAngle" => Number(90.0, ""),
      "leftHanded" => Boolean(true),
      "axis" => List([Number(1.0, ""), Number(0.0, ""), Number(0.0, "")]),
      "wireRadius" => Units.lengthMm(1.5),
      "segmentsPerTurn" => Number(4.0, "") // clamped up to 8
    ])
  ], 16, "test-"));
  Expect.equal(coneProg.ops.length, 1);
  Expect.equal(coneProg.ops[0].opcode, FeatureGraphOpCode.SWEEP);
  Expect.equal(Math.round(coneProg.ops[0].p1), 17); // 2 * 8 + 1

  // Helix boolean subtract on cylinder target (emits CYLINDER + SWEEP + CUT)
  final threadProg = expectOk(FeatureGraphProgram.fromFeatures([
    BlueprintFeature("shaft", "cylinder", [
      "radius" => Units.lengthMm(12.0),
      "from" => Units.lengthMm(-2.0),
      "to" => Units.lengthMm(22.0)
    ]),
    BlueprintFeature("thread", "helix", [
      "target" => Text("shaft"),
      "boolean" => Text("subtract"),
      "radius" => Units.lengthMm(12.0),
      "height" => Units.lengthMm(20.0),
      "pitch" => Units.lengthMm(10.0),
      "profile" => Record([
        "shape" => Text("rect"),
        "width" => Units.lengthMm(3.0),
        "height" => Units.lengthMm(3.0)
      ])
    ])
  ], 16, "test-"));
  Expect.equal(threadProg.ops.length, 3);
  Expect.equal(threadProg.ops[1].opcode, FeatureGraphOpCode.SWEEP);
  Expect.equal(threadProg.ops[2].opcode, FeatureGraphOpCode.CUT);
  Expect.equal(threadProg.ops[2].target, 0);
  Expect.equal(threadProg.ops[2].tool, 1);

  // Inconsistent 3-of-3 (turns * pitch != height) & missing params fail cleanly
  Expect.that(FeatureGraphProgram.fromFeatures([
    BlueprintFeature("bad", "helix", [
      "radius" => Units.lengthMm(10.0),
      "turns" => Number(3.0, ""),
      "pitch" => Units.lengthMm(10.0),
      "height" => Units.lengthMm(50.0),
      "wireRadius" => Units.lengthMm(1.0)
    ])
  ]).isErr());
  Expect.that(FeatureGraphProgram.fromFeatures([
    BlueprintFeature("bad2", "helix", [
      "radius" => Units.lengthMm(10.0),
      "turns" => Number(3.0, ""),
      "wireRadius" => Units.lengthMm(1.0)
    ])
  ]).isErr());

  // 2. Structural Rib encoding: closed gusset (midplane + positive + negative) & open web (straight + L-web + draft)
  final gussetProg = expectOk(FeatureGraphProgram.fromFeatures([
    BlueprintFeature("base", "box", [
      "x" => Units.lengthMm(40.0),
      "y" => Units.lengthMm(30.0),
      "z" => Units.lengthMm(5.0),
      "oz" => Units.lengthMm(-5.0)
    ]),
    BlueprintFeature("gusset", "rib", [
      "target" => Text("base"),
      "plane" => Text("XZ"),
      "points" => List([
        List([Number(0.0, "length"), Number(0.0, "length")]),
        List([Number(20.0, "length"), Number(0.0, "length")]),
        List([Number(0.0, "length"), Number(20.0, "length")])
      ]),
      "thickness" => Units.lengthMm(6.0)
    ])
  ], 32, "test-"));
  Expect.equal(gussetProg.ops.length, 2);
  Expect.equal(gussetProg.ops[1].opcode, FeatureGraphOpCode.RIB);
  Expect.equal(gussetProg.ops[1].target, 0);
  Expect.equal(gussetProg.ops[1].flags, FeatureGraphOpCode.RIB_FLAG_NONE);
  Expect.that(approx(gussetProg.ops[1].p0, 6.0));
  Expect.that(approx(gussetProg.ops[1].p1, 0.0));
  final gb = FeatureGraphProgram.estimateBounds(gussetProg);
  Expect.that(gb != null);
  if (gb != null) {
    Expect.that(approx(gb.minZ, -5.0, 1e-4));
    Expect.that(approx(gb.maxZ, 20.0, 1e-4));
  }

  final webProg = expectOk(FeatureGraphProgram.fromFeatures([
    BlueprintFeature("plate", "box", [
      "x" => Units.lengthMm(60.0),
      "y" => Units.lengthMm(50.0),
      "z" => Units.lengthMm(5.0),
      "oz" => Units.lengthMm(-5.0)
    ]),
    BlueprintFeature("web", "rib", [
      "target" => Text("plate"),
      "path" => List([
        List([Number(-20.0, "length"), Number(0.0, "length")]),
        List([Number(10.0, "length"), Number(0.0, "length")]),
        List([Number(10.0, "length"), Number(18.0, "length")])
      ]),
      "thickness" => Units.lengthMm(4.0),
      "depth" => Units.lengthMm(12.0),
      "draft" => Number(3.0 * (Math.PI / 180.0), "angle"),
      "side" => Text("positive")
    ])
  ], 32, "test-"));
  Expect.equal(webProg.ops.length, 2);
  Expect.equal(webProg.ops[1].opcode, FeatureGraphOpCode.RIB);
  Expect.equal(webProg.ops[1].target, 0);
  Expect.equal(webProg.ops[1].flags, FeatureGraphOpCode.RIB_FLAG_OPEN_WEB | FeatureGraphOpCode.RIB_FLAG_SIDE_POSITIVE);
  Expect.that(approx(webProg.ops[1].p0, 4.0));
  Expect.that(approx(webProg.ops[1].p1, 12.0));
  Expect.that(approx(webProg.ops[1].p2, 3.0, 1e-6));
  final wb = FeatureGraphProgram.estimateBounds(webProg);
  Expect.that(wb != null);
  if (wb != null) {
    Expect.that(approx(wb.maxZ, 12.0, 1e-4));
  }

  // 3. `.part.hxon` lowering for helix (wire_radius, referenced sketch profile, datum_axis, subtract) and rib (gusset & open web)
  final helixHxon =
    '
part "Coil Spring" #cs1 {
  length_unit = "mm"
  datumAxis "SpringAxis" #ax1 { origin_x = 0mm origin_y = 0mm origin_z = 5mm direction = [0, 0, 1] }
  helix "Spring" #h1 {
    datum_axis = #ax1
    radius = 15mm
    end_radius = 12mm
    turns = 3
    pitch = 10mm
    wire_radius = 2mm
    segments_per_turn = 24
  }
}
';
  final helixHxonProg = expectOk(FeatureGraphLowerer.lowerHxonPart(helixHxon));
  Expect.that(helixHxonProg != null);
  if (helixHxonProg != null) {
    Expect.equal(helixHxonProg.ops.length, 1);
    Expect.equal(helixHxonProg.ops[0].opcode, FeatureGraphOpCode.SWEEP);
    Expect.equal(Math.round(helixHxonProg.ops[0].p1), 73);
  }

  final ribHxon =
    '
part "Stiffened Plate" #sp1 {
  length_unit = "mm"
  block "Plate" #b1 { x = 80mm y = 60mm z = 6mm align = ["centre", "centre", "max"] }
  constrained "WebPath" #wp1 {
    open_path = true
    plane = "XY"
    point #p0 { x = -30mm y = 0mm }
    point #p1 { x = 10mm y = 0mm }
    point #p2 { x = 10mm y = 20mm }
    line #l0 { start = "p0" end = "p1" }
    line #l1 { start = "p1" end = "p2" }
  }
  rib "Web" #r1 {
    target = #b1
    path = #wp1
    thickness = 4mm
    depth = 14mm
    draft = 2deg
  }
}
';
  final ribHxonProg = expectOk(FeatureGraphLowerer.lowerHxonPart(ribHxon));
  Expect.that(ribHxonProg != null);
  if (ribHxonProg != null) {
    Expect.equal(ribHxonProg.ops.length, 2);
    Expect.equal(ribHxonProg.ops[1].opcode, FeatureGraphOpCode.RIB);
    Expect.equal(ribHxonProg.ops[1].target, 0);
    Expect.equal(ribHxonProg.ops[1].flags, FeatureGraphOpCode.RIB_FLAG_OPEN_WEB);
    Expect.that(approx(ribHxonProg.ops[1].p0, 4.0));
    Expect.that(approx(ribHxonProg.ops[1].p1, 14.0));
    Expect.that(approx(ribHxonProg.ops[1].p2, 2.0, 1e-6));
  }

  final gussetHxon =
    '
part "Gusset Bracket" #gb1 {
  length_unit = "mm"
  block "Base" #b1 { x = 50mm y = 30mm z = 5mm align = ["min", "centre", "max"] }
  profile "Tri" #pr1 {
    plane = "XZ"
    vertex "v0" { u = 0mm v = 0mm }
    vertex "v1" { u = 25mm v = 0mm }
    vertex "v2" { u = 0mm v = 25mm }
  }
  rib "Gusset" #g1 {
    target = #b1
    profile = #pr1
    thickness = 6mm
    side = "midplane"
  }
}
';
  final gussetHxonProg = expectOk(FeatureGraphLowerer.lowerHxonPart(gussetHxon));
  Expect.that(gussetHxonProg != null);
  if (gussetHxonProg != null) {
    Expect.equal(gussetHxonProg.ops.length, 2);
    Expect.equal(gussetHxonProg.ops[1].opcode, FeatureGraphOpCode.RIB);
    Expect.equal(gussetHxonProg.ops[1].target, 0);
    Expect.equal(gussetHxonProg.ops[1].flags, FeatureGraphOpCode.RIB_FLAG_NONE);
  }

  // 4. Schema-aligned `.part.hxon` with helix (`operation = "cut"`, `profile`, inside `body`) and conflicting option rejection
  final bodyThreadHxon =
    '
part "Threaded Pin" #tp1 {
  length_unit = "mm"
  body "Main" #bd1 {
    cylinder "Shaft" #c1 { radius = 12mm from = -3mm to = 23mm }
    sketch "Groove" #sk1 { profile = "rectangle" width = 3mm height = 3mm }
    helix "Thread" #h1 {
      target = #c1
      operation = "cut"
      profile = #sk1
      radius = 12mm
      turns = 2
      pitch = 10mm
      segments_per_turn = 24
    }
  }
}
';
  final bodyThreadProg = expectOk(FeatureGraphLowerer.lowerHxonPart(bodyThreadHxon));
  Expect.that(bodyThreadProg != null);
  if (bodyThreadProg != null) {
    Expect.equal(bodyThreadProg.ops.length, 3);
    Expect.equal(bodyThreadProg.ops[0].opcode, FeatureGraphOpCode.CYLINDER);
    Expect.equal(bodyThreadProg.ops[1].opcode, FeatureGraphOpCode.SWEEP);
    Expect.equal(bodyThreadProg.ops[2].opcode, FeatureGraphOpCode.CUT);
  }

  // Conflicting `profile` + `wire_radius`, or `operation = "new"` + `target`, or `path` + `profile` return Ok(null).
  final conflictHelix =
    '
part "Bad Helix" #bh1 {
  length_unit = "mm"
  sketch "Wire" #sk1 { profile = "rectangle" width = 2mm height = 2mm }
  helix "Bad" #h1 { radius = 10mm turns = 2 pitch = 6mm profile = #sk1 wire_radius = 1mm }
}
';
  Expect.that(expectOk(FeatureGraphLowerer.lowerHxonPart(conflictHelix)) == null);

  final conflictTarget =
    '
part "Bad Helix Target" #bh2 {
  length_unit = "mm"
  cylinder "Shaft" #c1 { radius = 10mm from = 0mm to = 20mm }
  helix "Bad" #h1 { target = #c1 operation = "new" radius = 10mm turns = 2 pitch = 6mm wire_radius = 1mm }
}
';
  Expect.that(expectOk(FeatureGraphLowerer.lowerHxonPart(conflictTarget)) == null);

  final conflictRib =
    '
part "Bad Rib" #br1 {
  length_unit = "mm"
  profile "Tri" #pr1 {
    plane = "XZ"
    vertex "v0" { u = 0mm v = 0mm }
    vertex "v1" { u = 20mm v = 0mm }
    vertex "v2" { u = 0mm v = 20mm }
  }
  constrained "Path" #wp1 {
    open_path = true
    plane = "XY"
    point #p0 { x = 0mm y = 0mm }
    point #p1 { x = 20mm y = 0mm }
    line #l0 { start = "p0" end = "p1" }
  }
  rib "Bad" #r1 { profile = #pr1 path = #wp1 thickness = 4mm depth = 10mm }
}
';
  Expect.that(expectOk(FeatureGraphLowerer.lowerHxonPart(conflictRib)) == null);
}

@:test function partFeatureSemanticsUnifiesShellMirrorDraftAndEdgeSelectors():Void {
  Expect.that(!materia.cad.ir.PartFeatureSemantics.isShellOutward(-3.0, null, false));
  Expect.that(!materia.cad.ir.PartFeatureSemantics.isShellOutward(2.0, null, true));
  Expect.that(materia.cad.ir.PartFeatureSemantics.isShellOutward(2.0, true, true));
  Expect.that(materia.cad.ir.PartFeatureSemantics.isShellOutward(2.0, null, false));
  Expect.near(materia.cad.ir.PartFeatureSemantics.signedShellThickness(2.0, null, true), -2.0, 1e-9);
  Expect.near(materia.cad.ir.PartFeatureSemantics.signedShellThickness(2.0, true, true), 2.0, 1e-9);
  Expect.that(materia.cad.ir.PartFeatureSemantics.resolveShellOpenFaces(["top"]).match(Ok(AxisMax)));
  Expect.that(materia.cad.ir.PartFeatureSemantics.resolveShellOpenFaces(["top", "bottom"]).match(Ok(AxisEnds)));
  Expect.that(materia.cad.ir.PartFeatureSemantics.resolveShellOpenFaces(["ends"]).match(Ok(AxisEnds)));
  Expect.that(materia.cad.ir.PartFeatureSemantics.resolveShellOpenFaces(["bogus"]).isErr());
  Expect.that(materia.cad.ir.PartFeatureSemantics.mirrorKeepOriginal("copy").match(Ok(false)));
  Expect.that(materia.cad.ir.PartFeatureSemantics.mirrorKeepOriginal("both").match(Ok(true)));
  Expect.that(materia.cad.ir.PartFeatureSemantics.mirrorKeepOriginal("fuse").match(Ok(true)));
  Expect.that(materia.cad.ir.PartFeatureSemantics.mirrorKeepOriginal("bad").isErr());
  Expect.that(materia.cad.ir.PartFeatureSemantics.isValidDraftAngleDeg(10.0));
  Expect.that(!materia.cad.ir.PartFeatureSemantics.isValidDraftAngleDeg(85.0));
  Expect.equal(materia.cad.ir.PartFeatureSemantics.edgePositionSelectors("ends").unwrap().join(","), "top,bottom");
  Expect.that(materia.cad.ir.PartFeatureSemantics.isValidEdgeSelectorToken("vertical"));
  Expect.that(!materia.cad.ir.PartFeatureSemantics.isValidEdgeSelectorToken("diagonal"));
}

@:test function wave5CounterboreCountersinkAndThreadLoweringAndEncoding():Void {
  // 1. Countersink & shorthand counterbore .part.hxon lower into single atomic HOLE ops with flags
  final holesHxon =
    '
part "Recessed Plate" #rp1 {
  length_unit = "mm"
  block "Base" #b1 { x = 80mm y = 50mm z = 16mm }
  hole "CBore" #h1 {
    target = #b1
    mode = "through-all"
    x = -20mm
    y = 0mm
    diameter = 6mm
    counterbore_diameter = 12mm
    counterbore_depth = 5mm
  }
  hole "CSink" #h2 {
    target = #h1
    mode = "through-all"
    x = 20mm
    y = 0mm
    diameter = 6mm
    countersink_diameter = 14mm
    countersink_angle = 82deg
  }
}
';
  final holesProg = expectOk(FeatureGraphLowerer.lowerHxonPart(holesHxon));
  Expect.that(holesProg != null);
  if (holesProg != null) {
    Expect.equal(holesProg.ops.length, 3);
    Expect.equal(holesProg.ops[1].opcode, FeatureGraphOpCode.HOLE);
    Expect.equal(holesProg.ops[1].flags, FeatureGraphOpCode.HOLE_FLAG_COUNTERBORE);
    Expect.that(approx(holesProg.ops[1].p2, 3.0));
    Expect.that(approx(holesProg.ops[1].p3, 6.0));
    Expect.that(approx(holesProg.ops[1].cx, 5.0));
    Expect.equal(holesProg.ops[2].opcode, FeatureGraphOpCode.HOLE);
    Expect.equal(holesProg.ops[2].flags, FeatureGraphOpCode.HOLE_FLAG_COUNTERSINK);
    Expect.that(approx(holesProg.ops[2].p2, 3.0));
    Expect.that(approx(holesProg.ops[2].p3, 7.0));
    Expect.that(approx(holesProg.ops[2].cx, 82.0));
  }

  // 2. Physical M8x1.25 external thread lowers to CYLINDER + axis-locked SWEEP + CUT
  final extThreadHxon =
    '
part "M8 Bolt" #m8b1 {
  length_unit = "mm"
  cylinder "Shaft" #s1 { radius = 4mm from = 0mm to = 10mm }
  thread "M8" #t1 {
    target = #s1
    major_diameter = 8mm
    pitch = 1.25mm
    length = 7.5mm
    segments_per_turn = 24
  }
}
';
  final extProg = expectOk(FeatureGraphLowerer.lowerHxonPart(extThreadHxon));
  Expect.that(extProg != null);
  if (extProg != null) {
    Expect.equal(extProg.ops.length, 3);
    Expect.equal(extProg.ops[0].opcode, FeatureGraphOpCode.CYLINDER);
    Expect.equal(extProg.ops[1].opcode, FeatureGraphOpCode.SWEEP);
    Expect.equal(extProg.ops[1].flags, FeatureGraphOpCode.FLAG_SWEEP_LOCK_AXIS);
    Expect.equal(extProg.ops[2].opcode, FeatureGraphOpCode.CUT);
    final b = FeatureGraphProgram.estimateBounds(extProg);
    Expect.that(b != null);
    if (b != null) {
      Expect.that(approx(b.minX, -4.0));
      Expect.that(approx(b.maxX, 4.0));
      Expect.that(approx(b.maxZ, 10.0));
    }
  }

  // 3. Cosmetic thread leaves target cylinder intact with zero helical sweep ops
  final cosThreadHxon =
    '
part "Cosmetic M8" #cm8 {
  length_unit = "mm"
  cylinder "Shaft" #s1 { radius = 4mm from = 0mm to = 10mm }
  thread "M8" #t1 {
    target = #s1
    diameter = 8mm
    pitch = 1.25mm
    length = 10mm
    cosmetic = true
  }
}
';
  final cosProg = expectOk(FeatureGraphLowerer.lowerHxonPart(cosThreadHxon));
  Expect.that(cosProg != null);
  if (cosProg != null) {
    Expect.equal(cosProg.ops.length, 1);
    Expect.equal(cosProg.ops[0].opcode, FeatureGraphOpCode.CYLINDER);
    Expect.equal(cosProg.outputOpIndex, 0);
  }
}

@:test function wave6SplitThroughAllAndBoltCircleLoweringAndEncoding():Void {
  // 1. Split by datumPlane + BoundsEstimator clipping (positive, negative, and oblique 45-deg)
  final splitHxon =
    '
part "Split Block" #sb1 {
  length_unit = "mm"
  datumPlane "CutPlane" #dp1 { base = "XY" offset = 8mm }
  block "Base" #b1 { x = 40mm y = 30mm z = 20mm }
  split "TopHalf" #s1 {
    plane = #dp1
    keep = "positive"
  }
}
';
  final splitProg = expectOk(FeatureGraphLowerer.lowerHxonPart(splitHxon));
  Expect.that(splitProg != null);
  if (splitProg != null) {
    Expect.equal(splitProg.ops.length, 2);
    Expect.equal(splitProg.ops[1].opcode, FeatureGraphOpCode.SPLIT);
    Expect.equal(splitProg.ops[1].flags, FeatureGraphOpCode.SPLIT_FLAG_KEEP_POSITIVE);
    Expect.that(approx(splitProg.ops[1].az, 8.0));
    final b = FeatureGraphProgram.estimateBounds(splitProg);
    Expect.that(b != null);
    if (b != null) {
      Expect.that(approx(b.minX, -20.0));
      Expect.that(approx(b.maxX, 20.0));
      Expect.that(approx(b.minZ, 8.0));
      Expect.that(approx(b.maxZ, 20.0));
    }
  }

  // 2. Extrude cut with through_all = true pierces parameterized thickness automatically
  final extCutHxon =
    '
part "Through Cut Plate" #tcp1 {
  length_unit = "mm"
  param "thick" #p_t { value = 24mm export = true }
  block "Base" #b1 { x = 60mm y = 40mm z = param.thick.value }
  sketch "Slot" #sk1 { profile = "slot" width = 20mm height = 8mm plane = "XY" }
  extrude "CutSlot" #e1 {
    source = #sk1
    target = #b1
    mode = "cut"
    through_all = true
  }
}
';
  final extCutProg = expectOk(FeatureGraphLowerer.lowerHxonPart(extCutHxon));
  Expect.that(extCutProg != null);
  if (extCutProg != null) {
    Expect.equal(extCutProg.ops.length, 3);
    Expect.equal(extCutProg.ops[1].opcode, FeatureGraphOpCode.EXTRUDE);
    Expect.that(extCutProg.ops[1].az < 0.0 && extCutProg.ops[1].az + extCutProg.ops[1].p0 > 24.0);
    Expect.equal(extCutProg.ops[2].opcode, FeatureGraphOpCode.CUT);
  }

  // 3. Flange fixture: cylinder + center bore + 6x counterbored through_all bolt-circle + split trim
  final flangeHxon =
    '
part "Split Bolt Flange" #sbf1 {
  length_unit = "mm"
  cylinder "Disc" #c1 { radius = 40mm from = 0mm to = 12mm }
  hole "CenterBore" #h0 {
    target = #c1
    diameter = 20mm
    through_all = true
  }
  hole "BoltCircle" #h1 {
    target = #h0
    diameter = 6mm
    counterbore_diameter = 11mm
    counterbore_depth = 4mm
    through_all = true
    bolt_circle_diameter = 56mm
    count = 6
    start_angle = 0deg
    span_angle = 360deg
  }
  split "HalfTrim" #s1 {
    origin = [0, 0, 0]
    normal = [0, 1, 0]
    keep = "positive"
  }
}
';
  final flangeProg = expectOk(FeatureGraphLowerer.lowerHxonPart(flangeHxon));
  Expect.that(flangeProg != null);
  if (flangeProg != null) {
    // 1 cylinder + 1 center hole + 6 bolt-circle counterbored holes + 1 split = 9 ops
    Expect.equal(flangeProg.ops.length, 9);
    Expect.equal(flangeProg.ops[0].opcode, FeatureGraphOpCode.CYLINDER);
    Expect.equal(flangeProg.ops[1].opcode, FeatureGraphOpCode.HOLE);
    for (k in 2...8) {
      Expect.equal(flangeProg.ops[k].opcode, FeatureGraphOpCode.HOLE);
      Expect.equal(flangeProg.ops[k].flags, FeatureGraphOpCode.HOLE_FLAG_COUNTERBORE);
      final rDist = Math.sqrt(flangeProg.ops[k].ax * flangeProg.ops[k].ax
        + flangeProg.ops[k].ay * flangeProg.ops[k].ay);
      Expect.that(approx(rDist, 28.0));
    }
    Expect.equal(flangeProg.ops[8].opcode, FeatureGraphOpCode.SPLIT);
    final fb = FeatureGraphProgram.estimateBounds(flangeProg);
    Expect.that(fb != null);
    if (fb != null) {
      Expect.that(approx(fb.minY, 0.0));
      Expect.that(approx(fb.maxY, 40.0));
      Expect.that(approx(fb.minZ, 0.0));
      Expect.that(approx(fb.maxZ, 12.0));
    }
  }
}

@:test function wave7SketchPrimitivesAndSheetMetalLowering():Void {
  // 1. Plate with inner hex polygon (across_flats), rotated slot, and ellipse cutouts in one sketch
  final multiSketchHxon =
    '
part "Multi Primitive Plate" #mpp1 {
  length_unit = "mm"
  sketch "Plate" #s1 {
    profile = "rectangle"
    width = 120mm
    height = 60mm
    plane = "XY"
    cutout "HexPocket" #c1 { profile = "polygon" sides = 6 across_flats = 16mm x = 0mm y = 0mm }
    cutout "AdjustSlot" #c2 { profile = "slot" length = 24mm width = 8mm x = -38mm y = 0mm angle = 90deg }
    cutout "OvalHole" #c3 { profile = "ellipse" rx = 12mm ry = 7mm x = 38mm y = 0mm angle = 15deg }
  }
  extrude "PlateBody" #e1 { source = #s1 amount = 8mm }
}
';
  final multiProg = expectOk(FeatureGraphLowerer.lowerHxonPart(multiSketchHxon));
  Expect.that(multiProg != null);
  if (multiProg != null) {
    Expect.equal(multiProg.ops.length, 1);
    Expect.equal(multiProg.ops[0].opcode, FeatureGraphOpCode.EXTRUDE);
    // 1 outer loop + 3 cutout hole loops = 4 loops
    Expect.equal(multiProg.ops[0].profileLoopCount, 4);
    Expect.equal(multiProg.profileLoopCounts[0], 4);
    Expect.equal(multiProg.profileLoopCounts[1], 6);
    Expect.that(multiProg.profileLoopCounts[2] >= 16);
    Expect.that(multiProg.profileLoopCounts[3] >= 64);
    final b = FeatureGraphProgram.estimateBounds(multiProg);
    Expect.that(b != null);
    if (b != null) {
      Expect.that(approx(b.minX, -60.0));
      Expect.that(approx(b.maxX, 60.0));
      Expect.that(approx(b.minY, -30.0));
      Expect.that(approx(b.maxY, 30.0));
      Expect.that(approx(b.minZ, 0.0));
      Expect.that(approx(b.maxZ, 8.0));
    }
  }

  // 2. Endpoint-defined slot + polygon + ellipse standalone sketches
  final endpointSlotHxon =
    '
part "Diagonal Slot Boss" #dsb1 {
  length_unit = "mm"
  sketch "DiagSlot" #s1 { profile = "slot" x1 = -15mm y1 = -10mm x2 = 15mm y2 = 10mm width = 8mm plane = "XY" }
  extrude "Boss" #e1 { source = #s1 amount = 6mm }
}
';
  final diagProg = expectOk(FeatureGraphLowerer.lowerHxonPart(endpointSlotHxon));
  Expect.that(diagProg != null);
  if (diagProg != null) {
    Expect.equal(diagProg.ops.length, 1);
    Expect.equal(diagProg.ops[0].opcode, FeatureGraphOpCode.EXTRUDE);
    Expect.that(diagProg.profileLoopCounts[0] >= 16);
  }

  // 3. Sheet-metal U-bracket (`sheetBase` + 2x 90deg `sheetFlange` + `sheetCut` slot) lowers to real 3D ops!
  final sheetUBracketHxon =
    '
part "Sheet U-Bracket" #ub1 {
  length_unit = "mm"
  output = "sc1"
  sketch "BaseRect" #sb { profile = "rectangle" width = 100mm height = 60mm plane = "XY" }
  sheetBase "BaseWall" #sh1 { source = #sb material = "steel.mild" thickness = 2mm k_factor = 0.4 }
  sheetFlange "LeftFlange" #fl1 { source = #sh1 wall = 1 edge_id = "left" length = 30mm angle = 90deg radius = 2mm }
  sheetFlange "RightFlange" #fl2 { source = #fl1 wall = 1 edge_id = "right" length = 30mm angle = 90deg radius = 2mm }
  sketch "CenterSlot" #ss { profile = "slot" length = 26mm width = 8mm plane = "XY" }
  sheetCut "SlotCut" #sc1 { source = #fl2 profile = #ss wall = 1 }
}
';
  final sheetProg = expectOk(FeatureGraphLowerer.lowerHxonPart(sheetUBracketHxon));
  Expect.that(sheetProg != null);
  if (sheetProg != null) {
    // 1 base extrude + 2 * (1 bend revolve + 1 flange extrude + 2 fuses) + 1 cut extrude + 1 cut = 11 ops
    Expect.equal(sheetProg.ops.length, 11);
    var revolveCount = 0;
    var extrudeCount = 0;
    var fuseCount = 0;
    var cutCount = 0;
    for (op in sheetProg.ops) {
      if (op.opcode == FeatureGraphOpCode.REVOLVE) revolveCount++;
      else if (op.opcode == FeatureGraphOpCode.EXTRUDE) extrudeCount++;
      else if (op.opcode == FeatureGraphOpCode.FUSE) fuseCount++;
      else if (op.opcode == FeatureGraphOpCode.CUT) cutCount++;
    }
    Expect.equal(revolveCount, 2);
    Expect.equal(extrudeCount, 4);
    Expect.equal(fuseCount, 4);
    Expect.equal(cutCount, 1);
    final sb = FeatureGraphProgram.estimateBounds(sheetProg);
    Expect.that(sb != null);
    if (sb != null) {
      // Base [-50..50] + 2*(R=2 + T=2) = [-54..54], Y in [-30..30], Z in [-2..32]
      Expect.that(approx(sb.minX, -54.0, 0.2));
      Expect.that(approx(sb.maxX, 54.0, 0.2));
      Expect.that(approx(sb.minY, -30.0, 0.2));
      Expect.that(approx(sb.maxY, 30.0, 0.2));
      Expect.that(approx(sb.minZ, -2.0, 0.2));
      Expect.that(approx(sb.maxZ, 32.0, 0.2));
    }
  }
}

@:test function unifiedLowerPartProgramHandlesFeaturesAndHxonIdentically():Void {
  final featuresSource = PartBodySource.Features([
    BlueprintFeature("b1", "box", [
      "x" => Units.lengthMm(40.0),
      "y" => Units.lengthMm(20.0),
      "z" => Units.lengthMm(10.0)
    ])
  ]);
  final hxonSource = PartBodySource.HxonSource("parts/box",
    '
part "Box" #p1 {
  length_unit = "mm"
  block "Base" #b1 { x = 40mm y = 20mm z = 10mm }
}
',
    Map());

  final fLowered = expectOk(FeatureGraphLowerer.lowerPartBody(featuresSource));
  final hLowered = expectOk(FeatureGraphLowerer.lowerPartBody(hxonSource));
  Expect.that(fLowered != null && hLowered != null);

  final fProg = expectOk(FeatureGraphLowerer.lowerPartProgram(featuresSource));
  final hProg = expectOk(FeatureGraphLowerer.lowerPartProgram(hxonSource));
  Expect.that(fProg != null && hProg != null);
  if (fProg != null && hProg != null) {
    Expect.equal(fProg.ops.length, 1);
    Expect.equal(hProg.ops.length, 1);
    Expect.equal(fProg.ops[0].opcode, FeatureGraphOpCode.BOX);
    Expect.equal(hProg.ops[0].opcode, FeatureGraphOpCode.BOX);
    final fb = FeatureGraphProgram.estimateBounds(fProg);
    final hb = FeatureGraphProgram.estimateBounds(hProg);
    Expect.that(fb != null && hb != null);
    if (fb != null && hb != null) {
      Expect.that(approx(fb.maxX - fb.minX, hb.maxX - hb.minX, 1e-6));
      Expect.that(approx(fb.maxY - fb.minY, hb.maxY - hb.minY, 1e-6));
      Expect.that(approx(fb.maxZ - fb.minZ, hb.maxZ - hb.minZ, 1e-6));
    }
  }
}
