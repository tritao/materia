import CadKit;
import materia.cad.ir.FeatureGraphLowerer;
import materia.cad.ir.FeatureGraphLowerer.LoweredFeatureGraph;
import materia.cad.ir.HxonSheetLowerer;
import materia.cad.ir.PartFeatureSemantics;
import materia.cad.parametric.BlueprintCompiler;
import materia.cad.sheetmetal.SheetDrawing;
import materia.cad.sheetmetal.SheetHxon;
import materia.drawing.dxf.Dxf;
import materia.drawing.dxf.DxfReader;

/**
 * Wave 8 FeatureGraph parity & sheet-metal verification suite:
 *  1. `mirror` (`merge = true/false`, canonical `plane = "YZ"` + `offset`, `datum_plane`)
 *  2. `rib` (closed triangular gusset & open-path drafted web fused to host body)
 *  3. Geometric swept `thread` (`cosmetic = false`, M10x1.5 external/internal, multi-start & lead-in chamfer)
 *  4. Sheet-metal Wave 2 (`sheetHem`, `sheetJog`, `sheetCorner`, K-factor + `bend_deduction` bend table,
 *     and flat-pattern R12 DXF export on `OUTLINE`/`BEND_UP`/`BEND_DOWN`/`CUTOUTS` with 0 `DxfReader` warnings).
 */
class FeatureGraphWave8Smoke {
  static var assertions:Int = 0;

  static function check(cond:Bool, label:String):Void {
    assertions++;
    if (!cond) throw Exception('FeatureGraphWave8Smoke failed: $label');
  }

  static function near(actual:Float, expected:Float, label:String, tol:Float = 1e-4):Void {
    assertions++;
    if (!Math.isFinite(actual) || Math.abs(actual - expected) > tol) {
      throw Exception('FeatureGraphWave8Smoke failed: $label (expected $expected, got $actual, tol $tol)');
    }
  }

  static function assertNoLeaks(before:CadKit.ResourceCounts, label:String):Void {
    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == before.get_shapeCount(),
      '$label leaked shapes (${before.get_shapeCount()} -> ${after.get_shapeCount()})');
    check(after.get_meshCount() == before.get_meshCount(),
      '$label leaked meshes (${before.get_meshCount()} -> ${after.get_meshCount()})');
    check(after.get_operationCount() == before.get_operationCount(),
      '$label leaked operations (${before.get_operationCount()} -> ${after.get_operationCount()})');
  }

  static function lowerPart(source:String, label:String):LoweredFeatureGraph {
    final lowered = switch FeatureGraphLowerer.tryLowerSource(source) {
      case Ok(v): v;
      case Err(e): throw Exception('$label lower failed: $e');
    };
    if (lowered == null) throw Exception('$label returned null lowered graph');
    return lowered;
  }

  static function compareOcctManifold(source:String, label:String, maxRelPct:Float,
      circularSegs:Int = 48):{
        occtVol:Float,
        manifoldVol:Float,
        relPct:Float
      } {
    final before = CadKit.resourceCountsGetChecked();
    final doc = switch SheetHxon.parse(source) {
      case Ok(d): d;
      case Err(e): throw Exception('$label OCCT parse failed: $e');
    };
    final occtShape = doc.result();
    final occtVol = occtShape.volume();
    final occtValid = CadKit.shapeValidChecked(occtShape.borrowHandle()) != 0;
    doc.close();
    check(occtValid, '$label OCCT B-Rep must be valid');
    check(occtVol > 1.0, '$label OCCT volume must be positive (got $occtVol)');

    final lowered = lowerPart(source, label);
    final preview = switch BlueprintCompiler.compileLoweredFastPreviewMesh(label, lowered, circularSegs, false) {
      case Ok(p): p;
      case Err(e): throw Exception('$label Manifold failed: $e');
    };
    final manifoldVol = preview.volume;
    final watertight = preview.watertight;
    check(watertight, '$label Manifold mesh must be watertight');
    check(manifoldVol > 1.0, '$label Manifold volume must be positive (got $manifoldVol)');

    assertNoLeaks(before, label);
    final relPct = Math.abs(occtVol - manifoldVol) / occtVol * 100.0;
    check(relPct <= maxRelPct,
      '$label OCCT/Manifold volume parity ${relPct}% > ${maxRelPct}% (occt=$occtVol, manifold=$manifoldVol)');
    return {occtVol: occtVol, manifoldVol: manifoldVol, relPct: relPct};
  }

  static function testMirrorParity():Void {
    final mergedSrc =
      'part "MirrorMerged" #p1 {
  length_unit = "mm"
  block "Half" #b1 { x = 20mm y = 10mm z = 15mm align = ["min", "centre", "min"] }
  mirror "Sym" #m1 { source = "b1" plane = "YZ" offset = 0mm merge = true }
}';
    final m1 = compareOcctManifold(mergedSrc, "mirror-merged-yz", 0.5);
    near(m1.occtVol, 6000.0, "mirror merged volume", 0.5);

    final copySrc =
      'part "MirrorCopy" #p1 {
  length_unit = "mm"
  block "Half" #b1 { x = 12mm y = 10mm z = 10mm align = ["min", "centre", "min"] }
  mirror "Copy" #m1 { source = "b1" plane = "YZ" offset = 15mm merge = false }
}';
    final m2 = compareOcctManifold(copySrc, "mirror-copy-offset", 0.5);
    near(m2.occtVol, 1200.0, "mirror copy offset volume", 0.5);

    final datumSrc =
      'part "MirrorDatum" #p1 {
  length_unit = "mm"
  datumPlane "Mid" #dp1 { mode = "offset" base = "XY" offset = 12mm }
  block "Post" #b1 { x = 10mm y = 10mm z = 12mm align = ["centre", "centre", "min"] }
  mirror "Both" #m1 { source = "b1" datum_plane = "dp1" mode = "both" }
}';
    final m3 = compareOcctManifold(datumSrc, "mirror-datum-plane", 0.5);
    near(m3.occtVol, 2400.0, "mirror datum plane volume", 0.5);
    println('  [Wave8] mirror parity: merged=${m1.relPct}%, copy=${m2.relPct}%, datum=${m3.relPct}%');
  }

  static function testRibParity():Void {
    final gussetSrc =
      'part "RibGusset" #p1 {
  length_unit = "mm"
  output = "r1"
  block "Base" #b1 { x = 40mm y = 20mm z = 6mm align = ["min", "centre", "min"] }
  block "Wall" #b2 { x = 6mm y = 20mm z = 30mm align = ["min", "centre", "min"] }
  boolean "L" #u1 { operation = "fuse" first = "b1" second = "b2" }
  profile "Tri" #pr1 {
    plane = "XZ"
    vertex "v0" { u = 6mm v = 6mm }
    vertex "v1" { u = 30mm v = 6mm }
    vertex "v2" { u = 6mm v = 26mm }
  }
  rib "Gusset" #r1 { target = "u1" profile = "pr1" thickness = 4mm side = "both" }
}';
    final r1 = compareOcctManifold(gussetSrc, "rib-gusset", 1.0);
    // Base 4800 + Wall (6*20*24=2880) + Triangle (0.5*24*20*4=960) = 8640 mm^3
    near(r1.occtVol, 8640.0, "rib gusset exact volume", 1.0);

    final webSrc =
      'part "RibWeb" #p1 {
  length_unit = "mm"
  output = "r1"
  block "Plate" #b1 { x = 60mm y = 40mm z = 5mm align = ["centre", "centre", "min"] }
  constrained "WebPath" #cp1 {
    plane = "XY"
    z = 5mm
    open_path = true
    point #a { x = -22mm y = 0mm }
    point #b { x = 22mm y = 0mm }
    line #seg { start = "a" end = "b" }
  }
  rib "Stiffener" #r1 { target = "b1" path = "cp1" thickness = 4mm depth = 12mm draft = 2deg side = "midplane" }
}';
    final r2 = compareOcctManifold(webSrc, "rib-open-web", 1.0);
    println('  [Wave8] rib parity: gusset=${r1.relPct}%, web=${r2.relPct}%');
  }

  static function testGeometricThreadParity():Void {
    final extSrc =
      'part "M10Ext" #p1 {
  length_unit = "mm"
  cylinder "Shank" #c1 { radius = 5mm from = 0mm to = 10mm }
  thread "M10" #t1 {
    target = "c1"
    major_diameter = 10mm
    pitch = 1.5mm
    length = 8mm
    origin_z = 1mm
    side = "external"
    cosmetic = false
    segments_per_turn = 16
  }
}';
    final tExt = compareOcctManifold(extSrc, "thread-m10-ext", 1.5, 32);

    final intSrc =
      'part "M10Int" #p1 {
  length_unit = "mm"
  block "Nut" #b1 { x = 18mm y = 18mm z = 10mm align = ["centre", "centre", "min"] }
  cylinder "Bore" #c1 { radius = 4.188mm from = -1mm to = 11mm }
  boolean "Drilled" #d1 { operation = "cut" first = "b1" second = "c1" }
  thread "M10" #t1 {
    target = "d1"
    major_diameter = 10mm
    pitch = 1.5mm
    length = 8mm
    origin_z = 1mm
    side = "internal"
    cosmetic = false
    segments_per_turn = 16
  }
}';
    final tInt = compareOcctManifold(intSrc, "thread-m10-int", 1.5, 32);

    final multiSrc =
      'part "M10DoubleStart" #p1 {
  length_unit = "mm"
  cylinder "Shank" #c1 { radius = 5mm from = 0mm to = 10mm }
  thread "M10x2" #t1 {
    target = "c1"
    major_diameter = 10mm
    pitch = 1.5mm
    starts = 2
    lead_in_chamfer = 0.5mm
    length = 8mm
    origin_z = 1mm
    side = "external"
    cosmetic = false
    segments_per_turn = 16
  }
}';
    final tMulti = compareOcctManifold(multiSrc, "thread-m10-multistart", 1.5, 32);
    check(tMulti.occtVol < tExt.occtVol,
      "double-start chamfered M10 removes more volume than single-start M10");
    println('  [Wave8] thread parity: ext=${tExt.relPct}%, int=${tInt.relPct}%, 2-start+chamfer=${tMulti.relPct}%');
  }

  static function testSheetMetalWave2():Void {
    final before = CadKit.resourceCountsGetChecked();
    final sheetSrc =
      'part "Wave8Sheet" #p1 {
  length_unit = "mm"
  sketch "Base" #s1 {
    plane = "XY"
    profile = "rectangle"
    width = 100mm
    height = 60mm
    cutout "Hole" #cu1 { profile = "circle" diameter = 10mm }
  }
  sheetBase "Blank" #sb1 {
    source = "s1"
    material = "mild-steel"
    thickness = 2mm
    k_factor = 0.40
    bend_radius = 2mm
  }
  sheetJog "Step" #sj1 {
    source = "sb1"
    wall = 1
    edge_id = "sketch:right"
    offset = 12mm
    height = 20mm
    angle = 90deg
    radius = 2mm
  }
  sheetHem "Lip" #sh1 {
    source = "sj1"
    wall = 3
    edge_id = "flange:tip"
    style = "open"
    length = 10mm
    gap = 2mm
  }
}';
    final doc = switch SheetHxon.parse(sheetSrc) {
      case Ok(d): d;
      case Err(e): throw Exception('sheetSrc parse failed: $e');
    };
    final pattern = SheetHxon.flatPattern(doc);
    check(pattern != null, "Wave8 sheet flat pattern produced");
    if (pattern != null) {
      check(pattern.bends().length == 3, "expected 3 bends (2 jog + 1 hem), got " + pattern.bends().length);
      final drawing = SheetDrawing.of(pattern, true);
      final dxfText = Dxf.write(drawing);
      final parsed = DxfReader.read(dxfText);
      check(parsed.warnings.length == 0,
        'DxfReader warnings expected 0, got ${parsed.warnings.join("; ")}');
      final layers:Map<String, Bool> = Map();
      for (c in parsed.curves) layers.set(c.layer, true);
      check(layers.exists("OUTLINE"), "DXF must contain OUTLINE layer");
      check(layers.exists("CUTOUTS"), "DXF must contain CUTOUTS layer");
      check(layers.exists("BEND_UP") || layers.exists("BEND_DOWN"), "DXF must contain bend line layers");
    }
    doc.close();
    assertNoLeaks(before, "sheet-wave2-dxf");

    // Verify pure-data FeatureGraphLowerer + bend table / bend_deduction / K-factor + corner relief!
    final jogMath = switch PartFeatureSemantics.computeSheetJogGeometry(12.0, Math.PI * 0.5, 2.0, 2.0, 0.40) {
      case Ok(j): j;
      case Err(e): throw Exception('jog math failed: $e');
    };
    // For T=2, R=2, 90 deg: bendRise = 2*(2+1)*1 = 6 -> riserLeg = 6mm; BA = (pi/2)*(2+0.8) = 4.39823mm
    near(jogMath.riserLeg, 6.0, "jog riser leg exact", 1e-6);
    near(jogMath.singleBendAllowance, Math.PI * 0.5 * 2.8, "jog BA exact", 1e-6);

    final dedMetrics = switch PartFeatureSemantics.resolveSheetBendAllowance(2.0, 2.0, Math.PI * 0.5, 0.40, 3.5) {
      case Ok(m): m;
      case Err(e): throw Exception('bend_deduction override failed: $e');
    };
    // OSSB = (2+2)*tan(45) = 4.0; BA = 2*4.0 - 3.5 = 4.5
    near(dedMetrics.outsideSetback, 4.0, "OSSB exact", 1e-6);
    near(dedMetrics.allowance, 4.5, "bend_deduction -> BA exact", 1e-6);
    near(dedMetrics.deduction, 3.5, "bend_deduction preserved", 1e-6);

    final tableRows = HxonSheetLowerer.computeBendTable({
      placement: materia.cad.ir.FeatureGraphLowerer.LoweredPlane3D.fromOriginXNormal({x: 0.0, y: 0.0, z: 0.0},
        {x: 1.0, y: 0.0, z: 0.0}, {x: 0.0, y: 0.0, z: 1.0}),
      materialId: "mild-steel",
      thickness: 2.0,
      explicitKFactor: 0.40,
      baseBendRadius: 2.0,
      explicitBendDeduction: 3.5,
      walls: [],
      bends: [{
        id: 1,
        wallA: 1,
        edgeAId: "sketch:e0",
        edgeAStart: {x: 0.0, y: 0.0},
        edgeAEnd: {x: 60.0, y: 0.0},
        wallB: 2,
        edgeBId: "flange:join",
        edgeBStart: {x: 0.0, y: 60.0},
        edgeBEnd: {x: 0.0, y: 0.0},
        angleRad: Math.PI * 0.5,
        innerRadius: 2.0,
        kFactor: 0.40,
        bendDeduction: 3.5
      }],
      cuts: [],
      nextWallId: 3,
      nextBendId: 2
    });
    check(tableRows.length == 1, "bend table returns 1 row");
    check(tableRows[0].deductionOverridden, "bend table marks deduction override");
    near(tableRows[0].bendAllowance, 4.5, "bend table BA matches override", 1e-6);

    final cornerSrc =
      'part "LoweredSheetCorner" #p1 {
  length_unit = "mm"
  sketch "Base" #s1 {
    plane = "XY"
    profile = "rectangle"
    width = 60mm
    height = 40mm
  }
  sheetBase "Blank" #sb1 {
    source = "s1"
    material = "mild-steel"
    thickness = 2mm
    k_factor = 0.40
    bend_radius = 2mm
    bend_deduction = 3.5mm
  }
  sheetFlange "F1" #fl1 {
    source = "sb1"
    wall = 1
    edge_id = "sketch:bottom"
    length = 20mm
    angle = 90deg
    radius = 2mm
  }
  sheetFlange "F2" #fl2 {
    source = "fl1"
    wall = 1
    edge_id = "sketch:right"
    length = 20mm
    angle = 90deg
    radius = 2mm
  }
  sheetCorner "Relief" #cr1 {
    source = "fl2"
    first_wall = 2
    first_edge = "flange:end"
    second_wall = 3
    second_edge = "flange:start"
    join = "gap"
    gap = 1mm
    relief = "circular"
    relief_size = 4mm
  }
}';
    final loweredCorner = lowerPart(cornerSrc, "sheet-corner-relief-lower");
    final cornerPreview = switch BlueprintCompiler.compileLoweredFastPreviewMesh("sheet-corner-relief",
      loweredCorner, 48, false) {
        case Ok(p): p;
        case Err(e): throw Exception('sheet-corner-relief Manifold failed: $e');
      };
    check(cornerPreview.watertight, "sheet-corner-relief Manifold mesh must be watertight");
    check(cornerPreview.volume > 1000.0, "sheet-corner-relief Manifold volume positive");
    assertNoLeaks(before, "sheet-corner-relief");

    // Also verify exact OCCT vs Manifold parity on the Z-stepped sheetJog + bend_deduction part!
    final jogParitySrc =
      'part "Wave8JogParity" #p1 {
  length_unit = "mm"
  sketch "Base" #s1 {
    plane = "XY"
    profile = "rectangle"
    width = 80mm
    height = 50mm
  }
  sheetBase "Blank" #sb1 {
    source = "s1"
    material = "mild-steel"
    thickness = 2mm
    k_factor = 0.40
    bend_radius = 2mm
    bend_deduction = 3.5mm
  }
  sheetJog "Step" #sj1 {
    source = "sb1"
    wall = 1
    edge_id = "sketch:right"
    offset = 12mm
    height = 20mm
    angle = 90deg
    radius = 2mm
  }
}';
    final jogParity = compareOcctManifold(jogParitySrc, "sheet-jog-parity", 1.5, 48);
    println('  [Wave8] sheet-metal Wave 2: DXF 0 warnings + jog math + BD override + jog parity=${jogParity.relPct}%');
  }

  public static function run():Void {
    assertions = 0;
    testMirrorParity();
    testRibParity();
    testGeometricThreadParity();
    testSheetMetalWave2();
    println('FeatureGraphWave8Smoke passed ($assertions assertions)');
  }
}
