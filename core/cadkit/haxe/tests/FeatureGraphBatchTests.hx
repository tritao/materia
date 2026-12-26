import CadKit;
import cadkit.Geometry;
import cadkit.Shape;
import cadkit.parametric.BlueprintCompiler;
import cadkit.parametric.DocumentHxon;
import cadkit.parametric.FeatureGraphLowerer;
import cadkit.parametric.PartComponent;
import componentkit.Blueprint;
import componentkit.Blueprint.BlueprintBody;
import componentkit.Blueprint.BlueprintFeature;
import componentkit.Blueprint.BlueprintPort;
import componentkit.Blueprint.BlueprintPose;
import componentkit.Blueprint.TopologyKind;
import std.expression.Units;
import std.expression.Value;
import std.fs.Files;
import std.fs.Path;

/**
 * Track G1 tests: unified FeatureGraph IR, single-call native C++ batch executor,
 * zero intermediate OCCT handle leaks, error handling, and `.part.hxon` lowering.
 */
class FeatureGraphBatchTests {
  static inline final OP_BOX = 1;
  static inline final OP_CYLINDER = 2;
  static inline final OP_HOLE = 3;
  static inline final OP_FUSE = 4;
  static inline final OP_CUT = 5;
  static inline final OP_COMMON = 6;
  static inline final OP_TRANSLATE = 7;
  static inline final OP_TRANSFORM = 8;
  static inline final OP_SPHERE = 9;
  static inline final OP_FILLET_ALL = 10;
  static inline final OP_CHAMFER_ALL = 11;
  static inline final NO_INPUT = -1;

  static function check(condition:Bool, message:String):Void {
    if (!condition) throw new Exception("FeatureGraphBatchTests failed: " + message);
  }

  static function near(actual:Float, expected:Float, message:String, tolerance:Float = 0.05):Void {
    if (Math.abs(actual - expected) > tolerance)
      throw new Exception('FeatureGraphBatchTests failed ($message): expected $expected, got $actual');
  }

  static function makeOp(opcode:Int, target:Int = NO_INPUT, tool:Int = NO_INPUT):CadKit.FeatureOp {
    final op = new CadKit.FeatureOp();
    op.set_opcode(opcode);
    op.set_flags(0);
    op.set_target(target);
    op.set_tool(tool);
    return op;
  }

  static function checkNoHandleLeaks(before:CadKit.ResourceCounts, label:String):Void {
    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == before.get_shapeCount(),
      '$label shape handle leak: before=${before.get_shapeCount()}, after=${after.get_shapeCount()}');
    check(after.get_meshCount() == before.get_meshCount(),
      '$label mesh handle leak: before=${before.get_meshCount()}, after=${after.get_meshCount()}');
    check(after.get_operationCount() == before.get_operationCount(),
      '$label operation handle leak: before=${before.get_operationCount()}, after=${after.get_operationCount()}');
  }

  /** Direct native batch execution of Box, Cylinder, Hole, Fuse, Cut, Common, Translate, Transform, Sphere, Finish. */
  static function testDirectNativeBatchExecution():Void {
    final before = CadKit.resourceCountsGetChecked();

    // 1. Box + Cylinder + Fuse + Hole + Cut + Translate in ONE native batch call.
    final ops:Array<CadKit.FeatureOp> = [];

    final box = makeOp(OP_BOX);
    box.set_a(Geometry.vec3(-25.0, -15.0, 0.0));
    box.set_b(Geometry.vec3(50.0, 30.0, 10.0));
    ops.push(box);

    final cyl = makeOp(OP_CYLINDER);
    cyl.set_a(Geometry.vec3(0.0, 0.0, 0.0));
    cyl.set_b(Geometry.vec3(0.0, 0.0, 1.0));
    cyl.set_p0(10.0);
    cyl.set_p1(20.0);
    cyl.set_p2(8.0);
    ops.push(cyl);

    ops.push(makeOp(OP_FUSE, 0, 1));

    final hole = makeOp(OP_HOLE, 2);
    hole.set_a(Geometry.vec3(0.0, 0.0, 0.0));
    hole.set_b(Geometry.vec3(0.0, 0.0, 1.0));
    hole.set_p0(-10.0);
    hole.set_p1(30.0);
    hole.set_p2(4.0);
    ops.push(hole);

    final cutTool = makeOp(OP_BOX);
    cutTool.set_a(Geometry.vec3(15.0, -5.0, 0.0));
    cutTool.set_b(Geometry.vec3(10.0, 10.0, 10.0));
    ops.push(cutTool);

    ops.push(makeOp(OP_CUT, 3, 4));

    final move = makeOp(OP_TRANSLATE, 5);
    move.set_a(Geometry.vec3(100.0, -50.0, 12.0));
    ops.push(move);

    {
      final shape = Shape.fromOwnedHandle(CadKit.featureGraphExecuteChecked(ops,
        "bp-box\nbp-cyl\nbp-fuse\nbp-hole\nbp-tool\nbp-cut\nbp-move", -1, 0));
      defer shape.close();

      // Exactly 1 new handle in the table: all 6 intermediate shapes stayed RAII-owned inside C++!
      final during = CadKit.resourceCountsGetChecked();
      check(during.get_shapeCount() == before.get_shapeCount() + 1,
        'expected exactly 1 live shape handle during batch, got ${during.get_shapeCount() - before.get_shapeCount()}');
      check(during.get_operationCount() == before.get_operationCount(), "zero operation handles allocated");

      final expectedVol = 50.0 * 30.0 * 10.0 + Math.PI * 64.0 * 10.0 - Math.PI * 16.0 * 20.0 - 10.0 * 10.0 * 10.0;
      near(shape.volume(), expectedVol, "batch Box+Cyl+Fuse+Hole+Cut+Translate volume", 0.1);
      final b = shape.bounds();
      near(b.get_min().get_x(), 75.0, "translated min X", 1e-4);
      near(b.get_max().get_x(), 125.0, "translated max X", 1e-4);
      near(b.get_min().get_y(), -65.0, "translated min Y", 1e-4);
      near(b.get_max().get_y(), -35.0, "translated max Y", 1e-4);
      near(b.get_min().get_z(), 12.0, "translated min Z", 1e-4);
      near(b.get_max().get_z(), 32.0, "translated max Z", 1e-4);
    }

    // 2. Common + Transform + ChamferAll + FilletAll + Sphere
    final commonOps:Array<CadKit.FeatureOp> = [];
    final a = makeOp(OP_BOX);
    a.set_a(Geometry.vec3(0.0, 0.0, 0.0));
    a.set_b(Geometry.vec3(20.0, 20.0, 20.0));
    commonOps.push(a);
    final bBox = makeOp(OP_BOX);
    bBox.set_a(Geometry.vec3(10.0, 5.0, 0.0));
    bBox.set_b(Geometry.vec3(20.0, 20.0, 20.0));
    commonOps.push(bBox);
    commonOps.push(makeOp(OP_COMMON, 0, 1));
    {
      final shape = Shape.fromOwnedHandle(CadKit.featureGraphExecuteChecked(commonOps, "", -1, 1));
      defer shape.close();
      near(shape.volume(), 10.0 * 15.0 * 20.0, "Common intersection volume", 0.05);
      final bb = shape.bounds();
      near(bb.get_min().get_x(), 10.0, "common min X", 1e-4);
      near(bb.get_max().get_x(), 20.0, "common max X", 1e-4);
      near(bb.get_min().get_y(), 5.0, "common min Y", 1e-4);
      near(bb.get_max().get_y(), 20.0, "common max Y", 1e-4);
    }

    final finishOps:Array<CadKit.FeatureOp> = [];
    final baseBox = makeOp(OP_BOX);
    baseBox.set_a(Geometry.vec3(0.0, 0.0, 0.0));
    baseBox.set_b(Geometry.vec3(20.0, 20.0, 20.0));
    finishOps.push(baseBox);
    final xform = makeOp(OP_TRANSFORM, 0);
    xform.set_a(Geometry.vec3(50.0, 0.0, 0.0));
    xform.set_b(Geometry.vec3(0.0, 1.0, 0.0));
    xform.set_c(Geometry.vec3(0.0, 0.0, 1.0));
    finishOps.push(xform);
    final chamfer = makeOp(OP_CHAMFER_ALL, 1);
    chamfer.set_p0(1.0);
    finishOps.push(chamfer);
    {
      final shape = Shape.fromOwnedHandle(CadKit.featureGraphExecuteChecked(finishOps, "", -1, 0));
      defer shape.close();
      check(shape.volume() > 7500.0 && shape.volume() < 8000.0, "Transform + ChamferAll volume in range");
      final bb = shape.bounds();
      near(bb.get_min().get_x(), 30.0, "rotated box min X", 1e-3);
      near(bb.get_max().get_x(), 50.0, "rotated box max X", 1e-3);
    }

    final sphOps:Array<CadKit.FeatureOp> = [];
    final sph = makeOp(OP_SPHERE);
    sph.set_a(Geometry.vec3(5.0, 6.0, 7.0));
    sph.set_p0(10.0);
    sphOps.push(sph);
    {
      final shape = Shape.fromOwnedHandle(CadKit.featureGraphExecuteChecked(sphOps, "", -1, 0));
      defer shape.close();
      near(shape.volume(), (4.0 / 3.0) * Math.PI * 1000.0, "Sphere volume", 0.2);
    }

    // 3. Batch execution with exported intermediate feature + precomputed bounds.
    final batchOps:Array<CadKit.FeatureOp> = [];
    final flange = makeOp(OP_BOX);
    flange.set_a(Geometry.vec3(-30.0, -30.0, -6.0));
    flange.set_b(Geometry.vec3(60.0, 60.0, 6.0));
    batchOps.push(flange);
    final housing = makeOp(OP_BOX);
    housing.set_a(Geometry.vec3(-30.0, -30.0, -86.0));
    housing.set_b(Geometry.vec3(60.0, 60.0, 80.0));
    batchOps.push(housing);
    {
      final batch = CadKit.featureGraphExecuteBatchChecked(batchOps, "bp-flange\nbp-housing", -1, 0, [0]);
      defer batch.close();
      check(CadKit.featureBatchExportCountChecked(batch.borrow()) == 1, "export count = 1");
      final batchBounds = CadKit.featureBatchBoundsChecked(batch.borrow());
      near(batchBounds.get_min().get_z(), -86.0, "batch bounds min Z", 1e-4);
      near(batchBounds.get_max().get_z(), 0.0, "batch bounds max Z", 1e-4);

      final compound = Shape.fromOwnedHandle(CadKit.featureBatchResultShapeChecked(batch.borrow()));
      defer compound.close();
      final expFlange = Shape.fromOwnedHandle(CadKit.featureBatchExportShapeAtChecked(batch.borrow(), 0));
      defer expFlange.close();

      near(compound.volume(), 60.0 * 60.0 * 86.0, "compound volume", 0.1);
      near(expFlange.volume(), 60.0 * 60.0 * 6.0, "exported flange volume", 0.1);
    }

    checkNoHandleLeaks(before, "testDirectNativeBatchExecution");
  }

  /** Invalid op, out-of-range index, degenerate geometry, and empty solid cut all fail cleanly with 0 leaks. */
  static function testErrorPathsZeroLeaks():Void {
    final before = CadKit.resourceCountsGetChecked();

    // Invalid opcode
    final badOpcode = [makeOp(999)];
    final r1 = CadKit.featureGraphExecute(badOpcode, "", -1, 0);
    check(r1.status != CadKit.Result.Ok, "invalid opcode must fail");

    // Out-of-range target/tool index
    final badIdx = [makeOp(OP_CUT, 0, 42)];
    final r2 = CadKit.featureGraphExecute(badIdx, "", -1, 0);
    check(r2.status != CadKit.Result.Ok, "out-of-range index must fail");

    // Degenerate zero-height box
    final badBox = makeOp(OP_BOX);
    badBox.set_a(Geometry.vec3(0.0, 0.0, 0.0));
    badBox.set_b(Geometry.vec3(10.0, 0.0, 10.0));
    final r3 = CadKit.featureGraphExecute([badBox], "", -1, 0);
    check(r3.status != CadKit.Result.Ok, "degenerate box must fail");

    // Empty solid cut (big box completely removes small box)
    final small = makeOp(OP_BOX);
    small.set_a(Geometry.vec3(0.0, 0.0, 0.0));
    small.set_b(Geometry.vec3(10.0, 10.0, 10.0));
    final big = makeOp(OP_BOX);
    big.set_a(Geometry.vec3(-5.0, -5.0, -5.0));
    big.set_b(Geometry.vec3(20.0, 20.0, 20.0));
    final r4 = CadKit.featureGraphExecute([small, big, makeOp(OP_CUT, 0, 1)], "", -1, 0);
    check(r4.status != CadKit.Result.Ok, "empty solid cut must fail");

    // BlueprintCompiler error paths
    final unsupportedBp = new Blueprint("test/unsupported", "1.0.0", FeatureGraph([
      new BlueprintFeature("bad", "torus_unknown", new Map())
    ]), [], [], []);
    check(BlueprintCompiler.compile(unsupportedBp).isErr(), "unsupported feature kind fails cleanly");

    final badBoxBp = new Blueprint("test/bad-box", "1.0.0", FeatureGraph([
      new BlueprintFeature("b", "box", [
        "x" => Units.lengthMm(-5.0),
        "y" => Units.lengthMm(10.0),
        "z" => Units.lengthMm(10.0)
      ])
    ]), [], [], []);
    check(BlueprintCompiler.compile(badBoxBp).isErr(), "negative box dimension fails cleanly");

    checkNoHandleLeaks(before, "testErrorPathsZeroLeaks");
  }

  /** Lower real `.part.hxon` plate (block + 4 mounting holes + blind hole + ports) and verify exact match vs DocumentHxon. */
  static function testHxonPartLoweringEquivalence():Void {
    final before = CadKit.resourceCountsGetChecked();

    final plateSource = '
part "Drilled Adapter Plate" #plt1 {
  length_unit = "mm"
  param "width" #p1 { export = true value = 120mm min = 60 max = 300 }
  param "depth" #p2 { export = true value = 80mm min = 40 max = 200 }
  param "thickness" #p3 { export = true value = 12mm min = 6 max = 30 }
  param "bolt_dia" #p4 { export = true value = 6mm min = 3 max = 12 }

  block "Plate" #b1 {
    x = param.width.value
    y = param.depth.value
    z = param.thickness.value
  }

  hole "Center Bore" #h0 {
    target = #b1
    style = "plain"
    mode = "through-all"
    x = 0mm
    y = 0mm
    diameter = 20mm
  }

  hole "Mount FL" #h1 {
    target = #h0
    style = "plain"
    mode = "through-all"
    x = -40mm
    y = -25mm
    diameter = param.bolt_dia.value
  }

  hole "Mount FR" #h2 {
    target = #h1
    style = "plain"
    mode = "through-all"
    x = 40mm
    y = -25mm
    diameter = param.bolt_dia.value
  }

  hole "Mount RL" #h3 {
    target = #h2
    style = "plain"
    mode = "through-all"
    x = -40mm
    y = 25mm
    diameter = param.bolt_dia.value
  }

  hole "Mount RR" #h4 {
    target = #h3
    style = "plain"
    mode = "through-all"
    x = 40mm
    y = 25mm
    diameter = param.bolt_dia.value
  }

  hole "Blind Dowel" #h5 {
    target = #h4
    style = "plain"
    mode = "blind"
    x = 0mm
    y = 25mm
    diameter = 5mm
    depth = 6mm
  }

  port "base" #pt1 {
    kind = "cadkit.frame"
    anchor = "datum"
    x = 0mm
    y = 0mm
    z = 0mm
  }

  port "top_face" #pt2 {
    kind = "cadkit.frame"
    anchor = "face"
    feature = #h5
    selector = "top"
  }

  port "bore_axis" #pt3 {
    kind = "cadkit.axis"
    anchor = "axis"
    feature = #h5
    selector = "cylinder:max_radius"
  }
}
';

    // 1. Confirm FeatureGraphLowerer lowers this plate directly into FeatureGraph IR!
    final lowered = FeatureGraphLowerer.tryLowerSource(plateSource).unwrap();
    check(lowered != null, "drilled plate .part.hxon must lower to FeatureGraph IR");
    if (lowered != null) {
      check(lowered.features.length == 7, 'expected 7 lowered features, got ${lowered.features.length}');
      check(lowered.outputFeatureId == "h5", 'expected outputFeatureId h5, got ${lowered.outputFeatureId}');
    }

    // 2. Compile via BlueprintCompiler (uses unified native batch executor!) and compare against DocumentHxon.
    {
      final desc = PartComponent.describe("test/drilled-plate", plateSource).unwrap();
      final bp = desc.build(new Map()).unwrap();
      final compiledBatch = BlueprintCompiler.compile(bp).unwrap();
      defer compiledBatch.close();

      // Verify batch path did not allocate a cadkit.parametric.Document!
      check(compiledBatch.document == null, "lowered HxonPart executes via native batch path (document == null)");

      // 3. Compile via legacy DocumentHxon path and compare volume, bounds, and topology ports!
      final legacyDoc = DocumentHxon.parse(plateSource).unwrap();
      defer legacyDoc.close();
      final legacyShape = legacyDoc.result();

      final expectedVol = 120.0 * 80.0 * 12.0 - Math.PI * 100.0 * 12.0 - 4.0 * Math.PI * 9.0 * 12.0
        - Math.PI * 6.25 * 6.0;
      near(compiledBatch.part.volume(), expectedVol, "lowered plate analytical volume", 0.2);
      near(compiledBatch.part.volume(), legacyShape.volume(), "lowered plate matches legacy DocumentHxon volume", 1e-2);

      final batchB = compiledBatch.part.shape.bounds();
      final legacyB = legacyShape.bounds();
      near(batchB.get_min().get_x(), legacyB.get_min().get_x(), "bounds min X", 1e-4);
      near(batchB.get_max().get_x(), legacyB.get_max().get_x(), "bounds max X", 1e-4);
      near(batchB.get_min().get_y(), legacyB.get_min().get_y(), "bounds min Y", 1e-4);
      near(batchB.get_max().get_y(), legacyB.get_max().get_y(), "bounds max Y", 1e-4);
      near(batchB.get_min().get_z(), legacyB.get_min().get_z(), "bounds min Z", 1e-4);
      near(batchB.get_max().get_z(), legacyB.get_max().get_z(), "bounds max Z", 1e-4);

      // Compare datum and topology ports!
      final basePort = compiledBatch.port("base");
      final topPort = compiledBatch.port("top_face");
      final borePort = compiledBatch.port("bore_axis");
      check(basePort != null && topPort != null && borePort != null, "all 3 plate ports resolved");
      if (topPort != null) {
        near(topPort.frame.z, 12.0, "lowered plate top_face Z = 12mm", 1e-3);
        near(topPort.pose.zz, 1.0, "lowered plate top_face normal +Z", 1e-4);
      }
      if (borePort != null) {
        near(borePort.frame.x, 0.0, "lowered plate bore_axis X = 0", 1e-3);
        near(borePort.frame.y, 0.0, "lowered plate bore_axis Y = 0", 1e-3);
        near(borePort.frame.z, 6.0, "lowered plate bore_axis Z = 6mm", 1e-3);
      }
    }

    // 4. Verify `.part.hxon` with block + cylinder + boolean lowers cleanly and matches DocumentHxon.
    {
      final boolPart =
        '
part "Boss Plate" #bp1 {
  block "Base" #b1 { x = 60mm y = 40mm z = 10mm }
  cylinder "Boss" #c1 { radius = 10mm from = 10mm to = 25mm origin_x = 10mm }
  boolean "Merged" #u1 { operation = "fuse" first = #b1 second = #c1 }
  port "top" #pt1 { anchor = "face" feature = #u1 selector = "max:+z" }
}
';
      final loweredBool = FeatureGraphLowerer.tryLowerSource(boolPart).unwrap();
      check(loweredBool != null && loweredBool.features.length == 3, "block+cylinder+boolean lowers cleanly");
      final boolBp = PartComponent.describe("test/boss-plate", boolPart).unwrap().build(new Map()).unwrap();
      final compiledBool = BlueprintCompiler.compile(boolBp).unwrap();
      defer compiledBool.close();
      final legacyBool = DocumentHxon.parse(boolPart).unwrap();
      defer legacyBool.close();
      near(compiledBool.part.volume(), legacyBool.result().volume(), "lowered boolean matches DocumentHxon", 1e-2);
      final boolTop = compiledBool.port("top");
      check(boolTop != null, "lowered boolean top port resolved");
      if (boolTop != null) near(boolTop.frame.z, 25.0, "lowered boolean top Z = 25mm", 1e-3);
    }

    // 5. Verify advanced `.part.hxon` (sketch + extrude + fillet) falls back cleanly to DocumentHxon.
    {
      final advancedPart = Embed.text("../../examples/lug.part.hxon");
      final loweredAdv = FeatureGraphLowerer.tryLowerSource(advancedPart).unwrap();
      check(loweredAdv == null, "constrained-sketch lug returns null from FeatureGraphLowerer (clean fallback)");
      final advBp = PartComponent.describe("test/lug-fallback", advancedPart).unwrap().build(new Map()).unwrap();
      final compiledAdv = BlueprintCompiler.compile(advBp).unwrap();
      defer compiledAdv.close();
      check(compiledAdv.document != null, "fallback HxonPart uses DocumentHxon");
      near(compiledAdv.part.volume(), (60.0 * 40.0 + Math.PI * (200.0 - 64.0)) * 12.0,
        "fallback lug exact volume", 0.5);
    }

    checkNoHandleLeaks(before, "testHxonPartLoweringEquivalence");
  }

  /** Multi-feature servo-like compound blueprint with intermediate TopologyAnchor + 0 leaks. */
  static function testMultiFeatureBlueprintWithIntermediateAnchor():Void {
    final before = CadKit.resourceCountsGetChecked();

    final servoLikeBp = new Blueprint("test/servo-like", "1.0.0", FeatureGraph([
      new BlueprintFeature("flange", "box", [
        "x" => Units.lengthMm(60.0),
        "y" => Units.lengthMm(60.0),
        "z" => Units.lengthMm(6.6),
        "zMin" => Units.lengthMm(-6.6)
      ]),
      new BlueprintFeature("body", "box", [
        "x" => Units.lengthMm(60.0),
        "y" => Units.lengthMm(60.0),
        "z" => Units.lengthMm(88.0),
        "zMin" => Units.lengthMm(-94.6)
      ]),
      new BlueprintFeature("shaft", "cylinder", [
        "diameter" => Units.lengthMm(14.0),
        "length" => Units.lengthMm(30.0),
        "zMin" => Units.lengthMm(0.0)
      ])
    ]), [
      BlueprintPort.topology("flange", "machinekit.flange", "flange", TopologyKind.Face, "front"),
      BlueprintPort.datum("shaft", "machinekit.shaft", BlueprintPose.translate(0.0, 0.0, 30.0))
    ], [], []);

    {
      final compiled = BlueprintCompiler.compile(servoLikeBp).unwrap();
      defer compiled.close();
      check(compiled.document == null, "FeatureGraph uses native batch path (document == null)");
      final expectedVol = 60.0 * 60.0 * (6.6 + 88.0) + Math.PI * 49.0 * 30.0;
      near(compiled.part.volume(), expectedVol, "servo-like compound volume", 0.5);
      final flangePort = compiled.port("flange");
      check(flangePort != null && flangePort.pose.isValid(), "intermediate flange TopologyAnchor resolved");
      if (flangePort != null) {
        near(flangePort.frame.y, -30.0, "flange front face Y = -30mm", 1e-3);
        near(flangePort.frame.z, -3.3, "flange front face Z midpoint = -3.3mm", 1e-3);
      }
    }

    checkNoHandleLeaks(before, "testMultiFeatureBlueprintWithIntermediateAnchor");
  }

  /** Verify all 19 ADR-006 machine `.part.hxon` files lower to native C++ batch and match DocumentHxon. */
  static function testAllMachinePartsBatchParity():Void {
    final before = CadKit.resourceCountsGetChecked();
    final machineParts = [
      "machines/bench-mill/parts/mineral-cast-base.part.hxon",
      "machines/cabinet-assembly/parts/din-backpanel.part.hxon",
      "machines/cnc-router/parts/nema-mount-plate.part.hxon",
      "machines/gantry-picker/parts/vacuum-ejector.part.hxon",
      "machines/gantry-welder/parts/gas-supply.part.hxon",
      "machines/gantry-welder/parts/mig-power-source.part.hxon",
      "machines/machine-tending/parts/cnc-column-base.part.hxon",
      "machines/machine-tending/parts/tending-drawer-tray.part.hxon",
      "machines/mobile-base/parts/sensor-deck.part.hxon",
      "machines/overhead-arm/parts/overhead-mount-plate.part.hxon",
      "machines/picking-station/parts/picking-tote.part.hxon",
      "machines/press-brake/parts/backgauge-finger.part.hxon",
      "machines/printer/parts/print-bed.part.hxon",
      "machines/robot-arm/parts/robot-pedestal.part.hxon",
      "machines/robot-screwdriver/parts/screw-feeder-bowl.part.hxon",
      "machines/robot-welder/parts/mig-torch-eoat.part.hxon",
      "machines/robot-welder/parts/welder-pedestal.part.hxon",
      "machines/sheet-router/parts/spindle-carriage-plate.part.hxon",
      "machines/track-arm/parts/track-riser-plate.part.hxon"
    ];

    var root = ".";
    for (cand in [".", "..", "../..", "../../..", "../../../.."]) {
      if (Files.metadata(Path.of(cand).join(machineParts[0]).toString()).isOk()) {
        root = cand;
        break;
      }
    }

    for (rel in machineParts) {
      final full = Path.of(root).join(rel).toString();
      final source = Files.readText(full).unwrap();
      final lowered = FeatureGraphLowerer.tryLowerSource(source).unwrap();
      check(lowered != null, 'Expected $rel to lower into native C++ FeatureGraph batch');

      final bp = PartComponent.describe("audit/" + rel, source).unwrap().build(new Map()).unwrap();
      final compiled = BlueprintCompiler.compile(bp).unwrap();
      defer compiled.close();
      check(compiled.document == null, 'Expected $rel to use native batch path (document == null)');

      final legacy = DocumentHxon.parse(source).unwrap();
      defer legacy.close();
      final legacyVol = legacy.result().volume();
      final batchVol = compiled.part.volume();
      near(batchVol, legacyVol, '$rel batch vs DocumentHxon volume', Math.max(1e-2, legacyVol * 1e-6));

      final lb = legacy.result().bounds();
      final bb = compiled.part.shape.bounds();
      near(bb.get_min().get_x(), lb.get_min().get_x(), '$rel min.x', 1e-3);
      near(bb.get_min().get_y(), lb.get_min().get_y(), '$rel min.y', 1e-3);
      near(bb.get_min().get_z(), lb.get_min().get_z(), '$rel min.z', 1e-3);
      near(bb.get_max().get_x(), lb.get_max().get_x(), '$rel max.x', 1e-3);
      near(bb.get_max().get_y(), lb.get_max().get_y(), '$rel max.y', 1e-3);
      near(bb.get_max().get_z(), lb.get_max().get_z(), '$rel max.z', 1e-3);
    }

    checkNoHandleLeaks(before, "testAllMachinePartsBatchParity");
    println('FeatureGraph batch parity: all ${machineParts.length}/${machineParts.length} machines/*.part.hxon lowered with exact volume & bounds!');
  }

  /** Verify Manifold fast-preview backend via BlueprintCompiler.compileFastPreviewMesh(...) and direct C ABI. */
  static function testManifoldFastPreviewParity():Void {
    final before = CadKit.resourceCountsGetChecked();

    // 1. Direct C ABI: fillet/chamfer skip vs strict mode, plus zero OCCT shape allocations.
    {
      final ops:Array<CadKit.FeatureOp> = [];
      final base = makeOp(OP_BOX);
      base.set_a(Geometry.vec3(-10.0, -15.0, 0.0));
      base.set_b(Geometry.vec3(20.0, 30.0, 10.0));
      ops.push(base);

      final fillet = makeOp(OP_FILLET_ALL, 0);
      fillet.set_p0(1.0);
      ops.push(fillet);

      final chamfer = makeOp(OP_CHAMFER_ALL, 1);
      chamfer.set_p0(0.5);
      ops.push(chamfer);

      final res = CadKit.featureGraphExecuteManifoldMeshChecked(ops, -1, 0, 0);
      defer res.out_mesh.close();
      final during = CadKit.resourceCountsGetChecked();
      check(during.get_shapeCount() == before.get_shapeCount(),
        "Manifold fast-preview must allocate 0 OCCT shape handles");
      check(during.get_meshCount() == before.get_meshCount() + 1,
        "Manifold fast-preview allocates exactly 1 mesh handle");
      check(res.out_summary.get_watertight() != 0, "Manifold mesh must be watertight");
      check(res.out_summary.get_skippedBrepOps() == 2, "Manifold fast-preview skips 2 B-Rep ops");
      near(res.out_summary.get_volume(), 20.0 * 30.0 * 10.0, "skipped-finish box exact volume", 1e-3);

      // Strict mode must reject B-Rep ops with ErrorUnsupported.
      final strict = CadKit.featureGraphExecuteManifoldMesh(ops, -1, 2, 0);
      check(strict.status == CadKit.Result.ErrorUnsupported,
        "strict Manifold mode must return ErrorUnsupported on FilletAll/ChamferAll");
    }

    // 2. BlueprintCompiler.compileFastPreviewMesh on multi-feature servo-like FeatureGraph.
    {
      final servoBp = new Blueprint("test/servo-fast-preview", "1.0.0", FeatureGraph([
        new BlueprintFeature("flange", "box", [
          "x" => Units.lengthMm(60.0),
          "y" => Units.lengthMm(60.0),
          "z" => Units.lengthMm(6.6),
          "zMin" => Units.lengthMm(-6.6)
        ]),
        new BlueprintFeature("body", "box", [
          "x" => Units.lengthMm(60.0),
          "y" => Units.lengthMm(60.0),
          "z" => Units.lengthMm(88.0),
          "zMin" => Units.lengthMm(-94.6)
        ]),
        new BlueprintFeature("shaft", "cylinder", [
          "diameter" => Units.lengthMm(14.0),
          "length" => Units.lengthMm(30.0),
          "zMin" => Units.lengthMm(0.0)
        ])
      ]), [], [], []);

      final preview = BlueprintCompiler.compileFastPreviewMesh(servoBp).unwrap();
      checkNoHandleLeaks(before, "compileFastPreviewMesh servo leaves 0 live native handles");
      check(preview.watertight, "servo preview mesh is watertight");
      check(preview.triangleCount > 0, "servo preview has triangles");
      check(preview.skippedBrepOps == 0, "servo preview skipped 0 B-Rep ops");
      check(preview.mesh.vertexCount > 0 && preview.mesh.indexCount == preview.triangleCount * 3,
        "servo mesh buffer counts match summary");
      check(preview.mesh.vertices.length == preview.mesh.vertexCount * 24
        && preview.mesh.normals.length == preview.mesh.vertexCount * 24
        && preview.mesh.indices.length == preview.mesh.indexCount * 4,
        "servo mesh byte stream lengths match ABI layout");

      final occt = BlueprintCompiler.compile(servoBp).unwrap();
      defer occt.close();
      final occtVol = occt.part.volume();
      final occtB = occt.part.shape.bounds();
      near(preview.volume, occtVol, "servo preview vs OCCT volume (< 1%)", occtVol * 0.01);
      near(preview.bounds.get_min().get_x(), occtB.get_min().get_x(), "servo min X", 0.1);
      near(preview.bounds.get_max().get_x(), occtB.get_max().get_x(), "servo max X", 0.1);
      near(preview.bounds.get_min().get_y(), occtB.get_min().get_y(), "servo min Y", 0.1);
      near(preview.bounds.get_max().get_y(), occtB.get_max().get_y(), "servo max Y", 0.1);
      near(preview.bounds.get_min().get_z(), occtB.get_min().get_z(), "servo min Z", 0.1);
      near(preview.bounds.get_max().get_z(), occtB.get_max().get_z(), "servo max Z", 0.1);
    }

    // 3. BlueprintCompiler.compileFastPreviewMesh on FeatureGraph with fillet (skip vs strict).
    {
      final filletedBp = new Blueprint("test/filleted-block", "1.0.0", FeatureGraph([
        new BlueprintFeature("body", "box", [
          "x" => Units.lengthMm(40.0),
          "y" => Units.lengthMm(20.0),
          "z" => Units.lengthMm(10.0)
        ]),
        new BlueprintFeature("edge_fillet", "fillet", [
          "source" => Text("body"),
          "radius" => Units.lengthMm(1.5)
        ])
      ]), [], [], []);

      final preview = BlueprintCompiler.compileFastPreviewMesh(filletedBp, 48).unwrap();
      check(preview.watertight && preview.skippedBrepOps == 1, "fillet skipped in fast-preview mode");
      near(preview.volume, 40.0 * 20.0 * 10.0, "fillet-skipped box volume", 1e-3);
      check(BlueprintCompiler.compileFastPreviewMesh(filletedBp, 48, true).isErr(),
        "strict fast-preview rejects fillet");
    }

    // 4. Lowered `.part.hxon` drilled plate + non-lowerable lug fallback error.
    {
      final plateSource =
        '
part "Fast Preview Plate" #fpp1 {
  length_unit = "mm"
  block "Plate" #b1 { x = 100mm y = 60mm z = 10mm }
  hole "Center" #h0 { target = #b1 style = "plain" mode = "through-all" x = 0mm y = 0mm diameter = 16mm }
  hole "M1" #h1 { target = #h0 style = "plain" mode = "through-all" x = -35mm y = -18mm diameter = 6mm }
  hole "M2" #h2 { target = #h1 style = "plain" mode = "through-all" x = 35mm y = -18mm diameter = 6mm }
  hole "M3" #h3 { target = #h2 style = "plain" mode = "through-all" x = -35mm y = 18mm diameter = 6mm }
  hole "M4" #h4 { target = #h3 style = "plain" mode = "through-all" x = 35mm y = 18mm diameter = 6mm }
}
';
      final bp = PartComponent.describe("test/fast-preview-plate", plateSource).unwrap().build(new Map()).unwrap();
      final preview = BlueprintCompiler.compileFastPreviewMesh(bp, 48).unwrap();
      checkNoHandleLeaks(before, "drilled plate fast-preview leaves 0 live native handles");
      check(preview.watertight && preview.triangleCount > 0, "drilled plate preview is watertight");

      final occt = BlueprintCompiler.compile(bp).unwrap();
      defer occt.close();
      final occtVol = occt.part.volume();
      final occtB = occt.part.shape.bounds();
      near(preview.volume, occtVol, "drilled plate preview vs OCCT volume (< 1%)", occtVol * 0.01);
      near(preview.bounds.get_min().get_x(), occtB.get_min().get_x(), "plate min X", 1e-3);
      near(preview.bounds.get_max().get_x(), occtB.get_max().get_x(), "plate max X", 1e-3);
      near(preview.bounds.get_min().get_y(), occtB.get_min().get_y(), "plate min Y", 1e-3);
      near(preview.bounds.get_max().get_y(), occtB.get_max().get_y(), "plate max Y", 1e-3);
      near(preview.bounds.get_min().get_z(), occtB.get_min().get_z(), "plate min Z", 1e-3);
      near(preview.bounds.get_max().get_z(), occtB.get_max().get_z(), "plate max Z", 1e-3);

      // Non-lowerable constrained-sketch `.part.hxon` returns Err cleanly.
      final advancedPart = Embed.text("../../examples/lug.part.hxon");
      final advBp = PartComponent.describe("test/lug-preview", advancedPart).unwrap().build(new Map()).unwrap();
      check(BlueprintCompiler.compileFastPreviewMesh(advBp).isErr(),
        "non-lowerable HxonPart returns Err on fast-preview path");
    }

    // 5. All 19 real machine `.part.hxon` files: head-to-head OCCT vs Manifold parity!
    final machineParts = [
      "machines/bench-mill/parts/mineral-cast-base.part.hxon",
      "machines/cabinet-assembly/parts/din-backpanel.part.hxon",
      "machines/cnc-router/parts/nema-mount-plate.part.hxon",
      "machines/gantry-picker/parts/vacuum-ejector.part.hxon",
      "machines/gantry-welder/parts/gas-supply.part.hxon",
      "machines/gantry-welder/parts/mig-power-source.part.hxon",
      "machines/machine-tending/parts/cnc-column-base.part.hxon",
      "machines/machine-tending/parts/tending-drawer-tray.part.hxon",
      "machines/mobile-base/parts/sensor-deck.part.hxon",
      "machines/overhead-arm/parts/overhead-mount-plate.part.hxon",
      "machines/picking-station/parts/picking-tote.part.hxon",
      "machines/press-brake/parts/backgauge-finger.part.hxon",
      "machines/printer/parts/print-bed.part.hxon",
      "machines/robot-arm/parts/robot-pedestal.part.hxon",
      "machines/robot-screwdriver/parts/screw-feeder-bowl.part.hxon",
      "machines/robot-welder/parts/mig-torch-eoat.part.hxon",
      "machines/robot-welder/parts/welder-pedestal.part.hxon",
      "machines/sheet-router/parts/spindle-carriage-plate.part.hxon",
      "machines/track-arm/parts/track-riser-plate.part.hxon"
    ];

    var root = ".";
    for (cand in [".", "..", "../..", "../../..", "../../../.."]) {
      if (Files.metadata(Path.of(cand).join(machineParts[0]).toString()).isOk()) {
        root = cand;
        break;
      }
    }

    for (rel in machineParts) {
      final full = Path.of(root).join(rel).toString();
      final source = Files.readText(full).unwrap();
      final bp = PartComponent.describe("manifold-audit/" + rel, source).unwrap().build(new Map()).unwrap();

      final preview = BlueprintCompiler.compileFastPreviewMesh(bp, 48).unwrap();
      check(preview.watertight && preview.triangleCount > 0, '$rel Manifold preview must be watertight');

      final occt = BlueprintCompiler.compile(bp).unwrap();
      defer occt.close();
      final occtVol = occt.part.volume();
      final occtB = occt.part.shape.bounds();
      near(preview.volume, occtVol, '$rel Manifold vs OCCT volume (< 1%)', Math.max(1e-2, occtVol * 0.01));
      near(preview.bounds.get_min().get_x(), occtB.get_min().get_x(), '$rel min X', 0.5);
      near(preview.bounds.get_max().get_x(), occtB.get_max().get_x(), '$rel max X', 0.5);
      near(preview.bounds.get_min().get_y(), occtB.get_min().get_y(), '$rel min Y', 0.5);
      near(preview.bounds.get_max().get_y(), occtB.get_max().get_y(), '$rel max Y', 0.5);
      near(preview.bounds.get_min().get_z(), occtB.get_min().get_z(), '$rel min Z', 0.5);
      near(preview.bounds.get_max().get_z(), occtB.get_max().get_z(), '$rel max Z', 0.5);
    }

    checkNoHandleLeaks(before, "testManifoldFastPreviewParity");
    println('Manifold fast-preview parity: all ${machineParts.length}/${machineParts.length} machines/*.part.hxon matched OCCT bounds (<0.5mm) & volume (<1%)!');
  }

  public static function run():Void {
    testDirectNativeBatchExecution();
    testErrorPathsZeroLeaks();
    testHxonPartLoweringEquivalence();
    testMultiFeatureBlueprintWithIntermediateAnchor();
    testAllMachinePartsBatchParity();
    testManifoldFastPreviewParity();
  }
}
