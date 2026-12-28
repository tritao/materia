import CadKit;
import cadkit.Geometry;
import cadkit.Shape;
import cadkit.ir.FeatureGraphLowerer.LoweredFeatureGraph;
import cadkit.ir.FeatureGraphProgram;
import cadkit.ir.FeatureGraphProgram.FeatureGraphProgramData;
import cadkit.parametric.AssetStore;
import cadkit.parametric.BlueprintCompiler;
import cadkit.parametric.DocumentHxon;
import cadkit.parametric.DocumentHxonSchema;
import cadkit.parametric.FeatureGraph;
import cadkit.parametric.FeatureGraph.ManifoldPreview;
import cadkit.parametric.FeatureGraph.ManifoldPreviewSession;
import cadkit.parametric.FeatureGraphCheckpoints;
import cadkit.parametric.FeatureGraphLowerer;
import cadkit.parametric.PartComponent;
import cadkit.parametric.PreparedManifoldGraph;
import cadkit.sheetmetal.SheetHxon;
import componentkit.Blueprint;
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
  static inline final OP_FILLET = 10;
  static inline final OP_CHAMFER = 11;
  static inline final OP_EXTRUDE = 12;
  static inline final OP_REVOLVE = 13;
  static inline final OP_LINEAR_PATTERN = 14;
  static inline final OP_CIRCULAR_PATTERN = 15;
  static inline final OP_LOFT = 17;
  static inline final NO_INPUT = -1;

  static function check(condition:Bool, message:String):Void {
    if (!condition) throw Exception("FeatureGraphBatchTests failed: " + message);
  }

  static function expectOk<T>(res:std.Result<T, String>, label:String):T {
    return switch res {
      case Ok(v): v;
      case Err(e): throw Exception('FeatureGraphBatchTests failed ($label): $e');
    };
  }

  /** Volume of a box with every edge and corner rounded to `r`. */
  static function roundedBoxVolume(x:Float, y:Float, z:Float, r:Float):Float {
    final a = x - 2.0 * r;
    final b = y - 2.0 * r;
    final c = z - 2.0 * r;
    return a * b * c + 2.0 * r * (a * b + b * c + c * a) + Math.PI * r * r * (a + b + c)
      + 4.0 / 3.0 * Math.PI * r * r * r;
  }

  static function near(actual:Float, expected:Float, message:String, tolerance:Float = 0.05):Void {
    if (Math.abs(actual - expected) > tolerance)
      throw Exception('FeatureGraphBatchTests failed ($message): expected $expected, got $actual');
  }

  static function makeOp(opcode:Int, target:Int = NO_INPUT, tool:Int = NO_INPUT):CadKit.FeatureOp {
    final op = CadKit.FeatureOp();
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
    check(after.get_manifoldCacheCount() == before.get_manifoldCacheCount(),
      '$label manifold cache leak: before=${before.get_manifoldCacheCount()}, after=${after.get_manifoldCacheCount()}');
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

    // 2. Common + Transform + Chamfer + Fillet + Sphere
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
    final chamfer = makeOp(OP_CHAMFER, 1);
    chamfer.set_p0(1.0);
    finishOps.push(chamfer);
    {
      final shape = Shape.fromOwnedHandle(CadKit.featureGraphExecuteChecked(finishOps, "", -1, 0));
      defer shape.close();
      check(shape.volume() > 7500.0 && shape.volume() < 8000.0, "Transform + Chamfer volume in range");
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
    final unsupportedBp = Blueprint("test/unsupported", "1.0.0", Blueprint.featuresBody([
      BlueprintFeature("bad", "torus_unknown", Map())
    ]), [], [], []);
    check(BlueprintCompiler.compile(unsupportedBp).isErr(), "unsupported feature kind fails cleanly");

    final badBoxBp = Blueprint("test/bad-box", "1.0.0", Blueprint.featuresBody([
      BlueprintFeature("b", "box", [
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
      final bp = desc.build(Map()).unwrap();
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
      final boolBp = PartComponent.describe("test/boss-plate", boolPart).unwrap().build(Map()).unwrap();
      final compiledBool = BlueprintCompiler.compile(boolBp).unwrap();
      defer compiledBool.close();
      final legacyBool = DocumentHxon.parse(boolPart).unwrap();
      defer legacyBool.close();
      near(compiledBool.part.volume(), legacyBool.result().volume(), "lowered boolean matches DocumentHxon", 1e-2);
      final boolTop = compiledBool.port("top");
      check(boolTop != null, "lowered boolean top port resolved");
      if (boolTop != null) near(boolTop.frame.z, 25.0, "lowered boolean top Z = 25mm", 1e-3);
    }

    // 5. A constrained sketch lowers only once solved; `BlueprintCompiler` solves it on the FeatureGraph.
    {
      final advancedPart = Embed.text("../../examples/lug.part.hxon");
      final loweredAdv = FeatureGraphLowerer.tryLowerSource(advancedPart).unwrap();
      check(loweredAdv == null, "constrained-sketch lug needs its sketch solved to lower");
      final advBp = PartComponent.describe("test/lug", advancedPart).unwrap().build(Map()).unwrap();
      final compiledAdv = BlueprintCompiler.compile(advBp).unwrap();
      defer compiledAdv.close();
      check(compiledAdv.document == null, "constrained-sketch lug compiles through the FeatureGraph");
      near(compiledAdv.part.volume(), (60.0 * 40.0 + Math.PI * (200.0 - 64.0)) * 12.0,
        "lug exact volume", 1e-3);

      // 5b. With pre-solved constrained sketch profile supplied (live-drag fast preview path),
      //     the same lug.part.hxon lowers cleanly and compiles through Manifold with <1.5% volume parity!
      final lugDoc = DocumentHxon.parse(advancedPart).unwrap();
      defer lugDoc.close();
      final lugSketch = lugDoc.featureByBlockId("a1") as? cadkit.parametric.features.ConstrainedSketchFeature
        ?? throw "Missing lug constrained sketch a1";
      final solvedProf = FeatureGraphLowerer.profileFromSolvedSketch(lugSketch, null, 48);
      check(solvedProf != null, "profileFromSolvedSketch samples constrained lug with arc and bore hole");
      if (solvedProf != null) {
        final solvedMap = ["a1" => solvedProf];
        final loweredLug = FeatureGraphLowerer.tryLowerSource(advancedPart.replace("amount = 12mm", "amount = 20mm"),
          solvedMap, "b1").unwrap();
        check(loweredLug != null, "lug.part.hxon lowers with pre-solved profile for Manifold fast preview");
        if (loweredLug != null) {
          final fp = BlueprintCompiler.compileLoweredFastPreviewMesh("lug-preview", loweredLug, 48, false).unwrap();
          check(fp.watertight && fp.triangleCount > 20, "Manifold lug fast preview is watertight");
          near(fp.bounds.get_max().get_z(), 20.0, "Manifold lug preview height tracks dragged 20mm", 0.2);
          final expectedVol = (60.0 * 40.0 + Math.PI * (200.0 - 64.0)) * 20.0;
          check(Math.abs(fp.volume - expectedVol) / expectedVol < 0.015,
            'Manifold lug volume parity within 1.5%: got ${fp.volume}, expected $expectedVol');
        }
      }
    }

    checkNoHandleLeaks(before, "testHxonPartLoweringEquivalence");
  }

  /** Multi-feature servo-like compound blueprint with intermediate TopologyAnchor + 0 leaks. */
  static function testMultiFeatureBlueprintWithIntermediateAnchor():Void {
    final before = CadKit.resourceCountsGetChecked();

    final servoLikeBp = Blueprint("test/servo-like", "1.0.0", Blueprint.featuresBody([
      BlueprintFeature("flange", "box", [
        "x" => Units.lengthMm(60.0),
        "y" => Units.lengthMm(60.0),
        "z" => Units.lengthMm(6.6),
        "zMin" => Units.lengthMm(-6.6)
      ]),
      BlueprintFeature("body", "box", [
        "x" => Units.lengthMm(60.0),
        "y" => Units.lengthMm(60.0),
        "z" => Units.lengthMm(88.0),
        "zMin" => Units.lengthMm(-94.6)
      ]),
      BlueprintFeature("shaft", "cylinder", [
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

      final bp = PartComponent.describe("audit/" + rel, source).unwrap().build(Map()).unwrap();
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

    // 1. Direct C ABI: a chamfer left without sharp edges by the fillet before it, skipped vs strict mode, plus zero OCCT shape allocations.
    {
      final ops:Array<CadKit.FeatureOp> = [];
      final base = makeOp(OP_BOX);
      base.set_a(Geometry.vec3(-10.0, -15.0, 0.0));
      base.set_b(Geometry.vec3(20.0, 30.0, 10.0));
      ops.push(base);

      final fillet = makeOp(OP_FILLET, 0);
      fillet.set_p0(1.0);
      ops.push(fillet);

      final chamfer = makeOp(OP_CHAMFER, 1);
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
      check(res.out_summary.get_skippedBrepOps() == 1, "Manifold fast-preview skips only the chamfer");
      near(res.out_summary.get_volume(), roundedBoxVolume(20.0, 30.0, 10.0, 1.0), "all-edges fillet volume", 3.0);

      // Strict mode must reject B-Rep ops with ErrorUnsupported.
      final strict = CadKit.featureGraphExecuteManifoldMesh(ops, -1, 2, 0);
      check(strict.status == CadKit.Result.ErrorUnsupported,
        "strict Manifold mode must return ErrorUnsupported on Fillet/Chamfer");
    }

    // 2. BlueprintCompiler.compileFastPreviewMesh on multi-feature servo-like FeatureGraph.
    {
      final servoBp = Blueprint("test/servo-fast-preview", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("flange", "box", [
          "x" => Units.lengthMm(60.0),
          "y" => Units.lengthMm(60.0),
          "z" => Units.lengthMm(6.6),
          "zMin" => Units.lengthMm(-6.6)
        ]),
        BlueprintFeature("body", "box", [
          "x" => Units.lengthMm(60.0),
          "y" => Units.lengthMm(60.0),
          "z" => Units.lengthMm(88.0),
          "zMin" => Units.lengthMm(-94.6)
        ]),
        BlueprintFeature("shaft", "cylinder", [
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
      final filletedBp = Blueprint("test/filleted-block", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("body", "box", [
          "x" => Units.lengthMm(40.0),
          "y" => Units.lengthMm(20.0),
          "z" => Units.lengthMm(10.0)
        ]),
        BlueprintFeature("edge_fillet", "fillet", [
          "source" => Text("body"),
          "radius" => Units.lengthMm(1.5)
        ])
      ]), [], [], []);

      final preview = BlueprintCompiler.compileFastPreviewMesh(filletedBp, 48).unwrap();
      check(preview.watertight && preview.skippedBrepOps == 0, "fillet runs in fast-preview mode");
      near(preview.volume, roundedBoxVolume(40.0, 20.0, 10.0, 1.5), "filleted box volume", 4.0);
      check(BlueprintCompiler.compileFastPreviewMesh(filletedBp, 48, true).isOk(),
        "strict fast-preview accepts fillet");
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
      final bp = PartComponent.describe("test/fast-preview-plate", plateSource).unwrap().build(Map()).unwrap();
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

      // Constrained-sketch `.part.hxon` (`lug.part.hxon`) now lowers cleanly via solved-sketch fast preview.
      final advancedPart = Embed.text("../../examples/lug.part.hxon");
      final advBp = PartComponent.describe("test/lug-preview", advancedPart).unwrap().build(Map()).unwrap();
      final lugPreview = BlueprintCompiler.compileFastPreviewMesh(advBp, 48).unwrap();
      check(lugPreview.watertight && lugPreview.triangleCount > 0,
        "constrained-sketch lug.part.hxon lowers to watertight fast-preview mesh");

      // Genuinely non-lowerable named-face shell `.part.hxon` returns Err cleanly on fast-preview path.
      final namedFacePart = 'part "NamedFace" #nf0 {\n'
        + '  length_unit = "mm"\n'
        + '  block "Base" #b1 { x = 40mm y = 30mm z = 20mm }\n'
        + '  shell "Hollow" #s1 { source = #b1 thickness = 2mm face_name = "top_face" }\n'
        + '}\n';
      final nonLowerableBp = PartComponent.describe("test/non-lowerable",
        namedFacePart).unwrap().build(Map()).unwrap();
      check(BlueprintCompiler.compileFastPreviewMesh(nonLowerableBp).isErr(),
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
      final bp = PartComponent.describe("manifold-audit/" + rel, source).unwrap().build(Map()).unwrap();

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

  static function pt2(x:Float, y:Float):Value {
    return List([Number(x, "length"), Number(y, "length")]);
  }

  /**
   * Track I3 tests: first-class 2D-profile `extrude` (with inner cutout holes) and `revolve`
   * (360° full & partial revolutions) across BlueprintCompiler (OCCT + Manifold fast-preview)
   * and `.part.hxon` lowering via FeatureGraphLowerer with exact DocumentHxon parity.
   */
  static function testExtrudeAndRevolveOcctManifoldParity():Void {
    final before = CadKit.resourceCountsGetChecked();

    // 1. Procedural FeatureGraph "extrude": L-bracket with inner rectangular cutout hole + bolt hole.
    {
      final lBracketBp = Blueprint("test/extrude-l-bracket", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("gusset", "extrude", [
          "points" => List([
            pt2(0.0, 0.0),
            pt2(70.0, 0.0),
            pt2(70.0, 25.0),
            pt2(30.0, 25.0),
            pt2(30.0, 60.0),
            pt2(0.0, 60.0)
          ]),
          "holes" => List([
            List([pt2(6.0, 6.0), pt2(24.0, 6.0), pt2(24.0, 20.0), pt2(6.0, 20.0)]),
            List([pt2(8.0, 32.0), pt2(22.0, 32.0), pt2(22.0, 50.0), pt2(8.0, 50.0)])
          ]),
          "height" => Units.lengthMm(12.0),
          "x" => Units.lengthMm(-10.0),
          "y" => Units.lengthMm(5.0),
          "z" => Units.lengthMm(2.0)
        ]),
        BlueprintFeature("bolt", "hole", [
          "target" => Text("gusset"),
          "diameter" => Units.lengthMm(8.0),
          "x" => Units.lengthMm(45.0),
          "y" => Units.lengthMm(17.5),
          "z" => Units.lengthMm(0.0),
          "from" => Units.lengthMm(-5.0),
          "to" => Units.lengthMm(25.0)
        ])
      ]), [
        BlueprintPort.topology("top_face", "cadkit.frame", "bolt", TopologyKind.Face, "top")
      ], [], []);

      final preview = BlueprintCompiler.compileFastPreviewMesh(lBracketBp, 64).unwrap();
      checkNoHandleLeaks(before, "extrude L-bracket fast-preview leaves 0 handles");
      check(preview.watertight && preview.triangleCount > 0, "extrude L-bracket preview is watertight");

      final occt = BlueprintCompiler.compile(lBracketBp).unwrap();
      defer occt.close();
      check(occt.document == null, "extrude L-bracket compiles via native batch");

      // Analytical volume: ((70*60 - 40*35) - (18*14) - (14*18)) * 12 - pi*16*12
      final expectedVol = (2800.0 - 252.0 - 252.0) * 12.0 - Math.PI * 16.0 * 12.0;
      near(occt.part.volume(), expectedVol, "extrude L-bracket OCCT analytical volume", 0.1);
      near(preview.volume, occt.part.volume(), "extrude L-bracket Manifold vs OCCT volume (< 1%)",
        occt.part.volume() * 0.01);

      final occtB = occt.part.shape.bounds();
      near(preview.bounds.get_min().get_x(), occtB.get_min().get_x(), "extrude min X", 1e-3);
      near(preview.bounds.get_max().get_x(), occtB.get_max().get_x(), "extrude max X", 1e-3);
      near(preview.bounds.get_min().get_y(), occtB.get_min().get_y(), "extrude min Y", 1e-3);
      near(preview.bounds.get_max().get_y(), occtB.get_max().get_y(), "extrude max Y", 1e-3);
      near(preview.bounds.get_min().get_z(), occtB.get_min().get_z(), "extrude min Z", 1e-3);
      near(preview.bounds.get_max().get_z(), occtB.get_max().get_z(), "extrude max Z", 1e-3);

      final topPort = occt.port("top_face");
      check(topPort != null, "extrude L-bracket top_face TopologyAnchor resolved");
      if (topPort != null) near(topPort.frame.z, 14.0, "extrude L-bracket top_face Z = 14mm", 1e-3);
    }

    // 2. Procedural FeatureGraph "revolve": stepped motor pulley (360° full + 180° partial + bore cut).
    {
      final pulleyPts = List([
        pt2(5.0, 0.0),
        pt2(22.0, 0.0),
        pt2(22.0, 3.0),
        pt2(16.0, 3.0),
        pt2(16.0, 15.0),
        pt2(22.0, 15.0),
        pt2(22.0, 18.0),
        pt2(5.0, 18.0)
      ]);
      for (angle in [360.0, 180.0, 270.0]) {
        final pulleyBp = Blueprint('test/revolve-pulley-$angle', "1.0.0", Blueprint.featuresBody([
          BlueprintFeature("pulley", "revolve", [
            "points" => pulleyPts,
            "angle" => Number(angle, ""),
            "axis" => List([Number(0.0, ""), Number(0.0, ""), Number(1.0, "")])
          ])
        ]), [], [], []);

        final preview = BlueprintCompiler.compileFastPreviewMesh(pulleyBp, 64).unwrap();
        checkNoHandleLeaks(before, 'revolve pulley $angle fast-preview leaves 0 handles');
        check(preview.watertight && preview.triangleCount > 0, 'revolve pulley $angle preview is watertight');

        final occt = BlueprintCompiler.compile(pulleyBp).unwrap();
        defer occt.close();
        final fullVol = Math.PI * ((22.0 * 22.0 - 5.0 * 5.0) * 6.0 + (16.0 * 16.0 - 5.0 * 5.0) * 12.0);
        final expectedVol = fullVol * (angle / 360.0);
        near(occt.part.volume(), expectedVol, 'revolve pulley $angle OCCT analytical volume', 0.2);
        near(preview.volume, occt.part.volume(), 'revolve pulley $angle Manifold vs OCCT volume (< 1%)',
          occt.part.volume() * 0.01);

        final occtB = occt.part.shape.bounds();
        near(preview.bounds.get_min().get_x(), occtB.get_min().get_x(), 'pulley $angle min X', 0.2);
        near(preview.bounds.get_max().get_x(), occtB.get_max().get_x(), 'pulley $angle max X', 0.2);
        near(preview.bounds.get_min().get_y(), occtB.get_min().get_y(), 'pulley $angle min Y', 0.2);
        near(preview.bounds.get_max().get_y(), occtB.get_max().get_y(), 'pulley $angle max Y', 0.2);
        near(preview.bounds.get_min().get_z(), occtB.get_min().get_z(), 'pulley $angle min Z', 1e-3);
        near(preview.bounds.get_max().get_z(), occtB.get_max().get_z(), 'pulley $angle max Z', 1e-3);
      }
    }

    // 3. Lower `.part.hxon` documents with `profile` + `extrude`, unconstrained cutout sketch + `extrude`,
    //    `profile` + `revolve` (360° & 180°), and `sketch(rectangle)` + `revolve` (90°): verify exact
    //    parity across FeatureGraphLowerer + BlueprintCompiler (OCCT & Manifold) vs DocumentHxon!
    {
      // 3a. Profile polygon + extrude (gusset bracket on XZ plane)
      final hxonExtrudeSource =
        '
part "Polygon Gusset" #pg1 {
  length_unit = "mm"
  profile "Gusset Outline" #p1 {
    plane = "XZ"
    vertex "V0" #v0 { u = 0mm v = 0mm }
    vertex "V1" #v1 { u = 60mm v = 0mm }
    vertex "V2" #v2 { u = 60mm v = 18mm }
    vertex "V3" #v3 { u = 20mm v = 50mm }
    vertex "V4" #v4 { u = 0mm v = 50mm }
  }
  extrude "Gusset Solid" #e1 {
    source = #p1
    amount = 10mm
    direction = [0, -1, 0]
    symmetric = true
  }
}
';
      final loweredExt = FeatureGraphLowerer.tryLowerSource(hxonExtrudeSource).unwrap();
      check(loweredExt != null && loweredExt.features.length == 1 && loweredExt.features[0].kind == "extrude",
        "polygon profile + extrude .part.hxon lowers directly to FeatureGraph extrude");
      final extBp = PartComponent.describe("test/hxon-poly-extrude",
        hxonExtrudeSource).unwrap().build(Map()).unwrap();
      final occtExt = BlueprintCompiler.compile(extBp).unwrap();
      defer occtExt.close();
      check(occtExt.document == null, "lowered polygon extrude executes via native batch");
      final previewExt = BlueprintCompiler.compileFastPreviewMesh(extBp, 48).unwrap();
      final legacyExt = DocumentHxon.parse(hxonExtrudeSource).unwrap();
      defer legacyExt.close();

      near(occtExt.part.volume(), legacyExt.result().volume(), "hxon profile extrude OCCT vs DocumentHxon volume",
        1e-3);
      near(previewExt.volume, legacyExt.result().volume(), "hxon profile extrude Manifold vs DocumentHxon volume",
        1e-3);
      final legB = legacyExt.result().bounds();
      final ocB = occtExt.part.shape.bounds();
      near(ocB.get_min().get_x(), legB.get_min().get_x(), "hxon extrude min X", 1e-4);
      near(ocB.get_max().get_x(), legB.get_max().get_x(), "hxon extrude max X", 1e-4);
      near(ocB.get_min().get_y(), legB.get_min().get_y(), "hxon extrude min Y", 1e-4);
      near(ocB.get_max().get_y(), legB.get_max().get_y(), "hxon extrude max Y", 1e-4);
      near(ocB.get_min().get_z(), legB.get_min().get_z(), "hxon extrude min Z", 1e-4);
      near(ocB.get_max().get_z(), legB.get_max().get_z(), "hxon extrude max Z", 1e-4);
      near(previewExt.bounds.get_min().get_y(), legB.get_min().get_y(), "hxon extrude Manifold min Y", 1e-4);
      near(previewExt.bounds.get_max().get_y(), legB.get_max().get_y(), "hxon extrude Manifold max Y", 1e-4);
    }

    {
      // 3b. Unconstrained polygon sketch WITH inner cutout loop + extrude in `.part.hxon`
      final hxonCutoutSource =
        '
part "Window Plate" #wp1 {
  length_unit = "mm"
  constrained "Plate With Cutout" #s1 {
    point #p0 { x = 0mm y = 0mm }
    point #p1 { x = 80mm y = 0mm }
    point #p2 { x = 80mm y = 50mm }
    point #p3 { x = 0mm y = 50mm }
    line #l0 { start = "p0" end = "p1" }
    line #l1 { start = "p1" end = "p2" }
    line #l2 { start = "p2" end = "p3" }
    line #l3 { start = "p3" end = "p0" }
    point #h0 { x = 15mm y = 10mm }
    point #h1 { x = 65mm y = 10mm }
    point #h2 { x = 65mm y = 40mm }
    point #h3 { x = 15mm y = 40mm }
    line #hl0 { start = "h0" end = "h1" }
    line #hl1 { start = "h1" end = "h2" }
    line #hl2 { start = "h2" end = "h3" }
    line #hl3 { start = "h3" end = "h0" }
  }
  extrude "Frame" #e1 { source = #s1 amount = 8mm }
}
';
      final loweredCut = FeatureGraphLowerer.tryLowerSource(hxonCutoutSource).unwrap();
      check(loweredCut != null && loweredCut.features.length == 1 && loweredCut.features[0].kind == "extrude",
        "unconstrained polygon sketch with inner cutout lowers directly to FeatureGraph extrude");
      final cutBp = PartComponent.describe("test/hxon-cutout-extrude",
        hxonCutoutSource).unwrap().build(Map()).unwrap();
      final occtCut = BlueprintCompiler.compile(cutBp).unwrap();
      defer occtCut.close();
      check(occtCut.document == null, "lowered cutout extrude executes via native batch");
      final previewCut = BlueprintCompiler.compileFastPreviewMesh(cutBp, 48).unwrap();
      final legacyCut = DocumentHxon.parse(hxonCutoutSource).unwrap();
      defer legacyCut.close();
      final expectedVol = (80.0 * 50.0 - 50.0 * 30.0) * 8.0;
      near(occtCut.part.volume(), expectedVol, "hxon cutout extrude exact volume", 1e-3);
      near(occtCut.part.volume(), legacyCut.result().volume(), "hxon cutout extrude vs DocumentHxon", 1e-3);
      near(previewCut.volume, expectedVol, "hxon cutout extrude Manifold exact volume", 1e-3);
    }

    {
      // 3c. Profile + revolve (360° turned stepped bushing + boolean keyway cut) AND 180° partial revolve!
      final hxonRevolveSource =
        '
part "Turned Bushing" #tb1 {
  length_unit = "mm"
  output = #b303
  profile "Bushing Section" #b201 {
    plane = "XZ"
    vertex "Inner Bottom" #b211 { u = 10mm v = 0mm }
    vertex "Outer Bottom" #b212 { u = 22mm v = 0mm }
    vertex "Flange Step" #b213 { u = 22mm v = 5mm }
    vertex "Barrel Step" #b214 { u = 16mm v = 5mm }
    vertex "Barrel Top" #b215 { u = 16mm v = 20mm }
    vertex "Inner Top" #b216 { u = 10mm v = 20mm }
  }
  revolve "Bushing Body" #b301 {
    source = #b201
    angle = 360deg
    axis = [0, 0, 1]
  }
  block "Keyway Slot" #b302 {
    x = 4mm
    y = 14mm
    z = 20mm
    align = ["centre", "min", "min"]
  }
  boolean "Slotted Bushing" #b303 {
    operation = "cut"
    first = #b301
    second = #b302
  }
}
';
      final loweredRev = FeatureGraphLowerer.tryLowerSource(hxonRevolveSource).unwrap();
      check(loweredRev != null && loweredRev.features.length == 3 && loweredRev.features[0].kind == "revolve",
        "profile + revolve + boolean .part.hxon lowers directly to FeatureGraph revolve");
      final revBp = PartComponent.describe("test/hxon-revolve", hxonRevolveSource).unwrap().build(Map()).unwrap();
      final occtRev = BlueprintCompiler.compile(revBp).unwrap();
      defer occtRev.close();
      check(occtRev.document == null, "lowered revolve executes via native batch");
      final previewRev = BlueprintCompiler.compileFastPreviewMesh(revBp, 64).unwrap();
      final legacyRev = DocumentHxon.parse(hxonRevolveSource).unwrap();
      defer legacyRev.close();

      near(occtRev.part.volume(), legacyRev.result().volume(), "hxon revolve OCCT vs DocumentHxon volume", 1e-2);
      near(previewRev.volume, legacyRev.result().volume(), "hxon revolve Manifold vs DocumentHxon volume (< 1%)",
        legacyRev.result().volume() * 0.01);

      // Partial 180° rectangle sketch revolve -> verify exact half-ring bounds & meridian alignment!
      final partialRevSource =
        '
part "Half Ring" #hr1 {
  length_unit = "mm"
  sketch "Section" #s1 {
    profile = "rectangle"
    plane = "XZ"
    width = 10mm
    height = 12mm
    x = 20mm
    z = 6mm
  }
  revolve "Half Turn" #r1 {
    source = #s1
    angle = 180deg
    axis = [0, 0, 1]
  }
}
';
      final loweredHalf = FeatureGraphLowerer.tryLowerSource(partialRevSource).unwrap();
      check(loweredHalf != null && loweredHalf.features.length == 1 && loweredHalf.features[0].kind == "revolve",
        "rectangle sketch + 180deg revolve lowers directly to FeatureGraph revolve");
      final halfBp = PartComponent.describe("test/hxon-half-ring", partialRevSource).unwrap().build(Map()).unwrap();
      final occtHalf = BlueprintCompiler.compile(halfBp).unwrap();
      defer occtHalf.close();
      check(occtHalf.document == null, "lowered 180deg revolve executes via native batch");
      final previewHalf = BlueprintCompiler.compileFastPreviewMesh(halfBp, 64).unwrap();
      final legacyHalf = DocumentHxon.parse(partialRevSource).unwrap();
      defer legacyHalf.close();

      near(occtHalf.part.volume(), legacyHalf.result().volume(), "180deg revolve OCCT vs DocumentHxon volume", 1e-2);
      near(previewHalf.volume, legacyHalf.result().volume(), "180deg revolve Manifold vs DocumentHxon volume (< 1%)",
        legacyHalf.result().volume() * 0.01);
      final legHalfB = legacyHalf.result().bounds();
      final ocHalfB = occtHalf.part.shape.bounds();
      near(ocHalfB.get_min().get_x(), legHalfB.get_min().get_x(), "180deg min X", 1e-3);
      near(ocHalfB.get_max().get_x(), legHalfB.get_max().get_x(), "180deg max X", 1e-3);
      near(ocHalfB.get_min().get_y(), legHalfB.get_min().get_y(), "180deg min Y", 1e-3);
      near(ocHalfB.get_max().get_y(), legHalfB.get_max().get_y(), "180deg max Y", 1e-3);
      near(previewHalf.bounds.get_min().get_y(), legHalfB.get_min().get_y(), "180deg Manifold min Y", 0.2);
      near(previewHalf.bounds.get_max().get_y(), legHalfB.get_max().get_y(), "180deg Manifold max Y", 0.2);
    }

    // 4. Error paths for invalid extrude / revolve features -> clean Err + 0 leaks!
    {
      final badRevBp = Blueprint("test/bad-revolve-neg-r", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("bad", "revolve", [
          "points" => List([pt2(-2.0, 0.0), pt2(10.0, 0.0), pt2(10.0, 10.0), pt2(-2.0, 10.0)]),
          "angle" => Number(360.0, "")
        ])
      ]), [], [], []);
      check(BlueprintCompiler.compile(badRevBp).isErr(), "negative-r revolve fails cleanly on OCCT");
      check(BlueprintCompiler.compileFastPreviewMesh(badRevBp).isErr(), "negative-r revolve fails cleanly on Manifold");

      final badExtBp = Blueprint("test/bad-extrude-zero-h", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("bad", "extrude", [
          "points" => List([pt2(0.0, 0.0), pt2(10.0, 0.0), pt2(10.0, 10.0)]),
          "height" => Units.lengthMm(0.0)
        ])
      ]), [], [], []);
      check(BlueprintCompiler.compile(badExtBp).isErr(), "zero-height extrude fails cleanly on OCCT");
      check(BlueprintCompiler.compileFastPreviewMesh(badExtBp).isErr(),
        "zero-height extrude fails cleanly on Manifold");
    }

    checkNoHandleLeaks(before, "testExtrudeAndRevolveOcctManifoldParity");
    println("Extrude & Revolve parity (OCCT + Manifold + .part.hxon lowerer): PASS!");
  }

  /**
   * Track J3 tests: rich 2D profile descriptors (rounded_rect, slot, circle, bulge-arc polygons,
   * and mixed inner cutouts) + LinearPattern & CircularPattern across BlueprintCompiler (OCCT &
   * Manifold) and FeatureGraphLowerer (.part.hxon parity vs DocumentHxon).
   */
  static function testProfileShapesAndPatternsParity():Void {
    final before = CadKit.resourceCountsGetChecked();

    // 1. Procedural `rounded_rect` plate with circular & slot inner cutouts (OCCT vs Manifold exact parity!).
    {
      final plateBp = Blueprint("test/rounded-rect-slotted-plate", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("plate", "extrude", [
          "shape" => Text("rounded_rect"),
          "width" => Units.lengthMm(120.0),
          "height" => Units.lengthMm(80.0),
          "radius" => Units.lengthMm(10.0),
          "depth" => Units.lengthMm(12.0),
          "holes" => List([
            Record([
              "shape" => Text("circle"),
              "diameter" => Units.lengthMm(20.0),
              "x" => Units.lengthMm(-28.0),
              "y" => Units.lengthMm(0.0)
            ]),
            Record([
              "shape" => Text("slot"),
              "length" => Units.lengthMm(36.0),
              "width" => Units.lengthMm(12.0),
              "x" => Units.lengthMm(24.0),
              "y" => Units.lengthMm(0.0)
            ])
          ])
        ])
      ]), [
        BlueprintPort.topology("top", "cadkit.frame", "plate", TopologyKind.Face, "top")
      ], [], []);

      final preview = BlueprintCompiler.compileFastPreviewMesh(plateBp).unwrap();
      checkNoHandleLeaks(before, "rounded_rect fast-preview leaves 0 handles");
      check(preview.watertight && preview.triangleCount > 0, "rounded_rect preview is watertight");

      final occt = BlueprintCompiler.compile(plateBp).unwrap();
      defer occt.close();
      check(occt.document == null, "rounded_rect compiles via native batch");

      // Analytical area: (120*80 - (4 - pi)*10^2) - pi*10^2 - (24*12 + pi*6^2)
      final exactOuter = 120.0 * 80.0 - (4.0 - Math.PI) * 100.0;
      final exactHole1 = Math.PI * 100.0;
      final exactHole2 = 24.0 * 12.0 + Math.PI * 36.0;
      final expectedVol = (exactOuter - exactHole1 - exactHole2) * 12.0;
      near(occt.part.volume(), expectedVol, "rounded_rect + cutouts analytical volume (< 0.5%)", expectedVol * 0.005);
      // Both OCCT and Manifold receive the exact same tessellated polygon loops -> volume parity < 0.01%!
      near(preview.volume, occt.part.volume(), "rounded_rect Manifold vs OCCT exact parity", occt.part.volume() * 1e-4);

      final ocB = occt.part.shape.bounds();
      near(ocB.get_min().get_x(), -60.0, "rounded_rect min X", 1e-4);
      near(ocB.get_max().get_x(), 60.0, "rounded_rect max X", 1e-4);
      near(ocB.get_min().get_y(), -40.0, "rounded_rect min Y", 1e-4);
      near(ocB.get_max().get_y(), 40.0, "rounded_rect max Y", 1e-4);
      near(ocB.get_min().get_z(), 0.0, "rounded_rect min Z", 1e-4);
      near(ocB.get_max().get_z(), 12.0, "rounded_rect max Z", 1e-4);
      near(preview.bounds.get_min().get_x(), -60.0, "rounded_rect Manifold min X", 1e-4);
      near(preview.bounds.get_max().get_x(), 60.0, "rounded_rect Manifold max X", 1e-4);

      final topPort = occt.port("top");
      check(topPort != null, "rounded_rect top port resolved");
      if (topPort != null) near(topPort.frame.z, 12.0, "rounded_rect top port Z = 12", 1e-3);
    }

    // 2. Procedural `slot` extrude + bulge-arc polygon extrude (semicircle bulge = 1.0)
    {
      final slotBp = Blueprint("test/slot-extrude", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("link", "extrude", [
          "shape" => Text("slot"),
          "length" => Units.lengthMm(60.0),
          "width" => Units.lengthMm(20.0),
          "height" => Units.lengthMm(10.0),
          "holes" => List([
            Record([
              "shape" => Text("circle"),
              "diameter" => Units.lengthMm(8.0),
              "x" => Units.lengthMm(-20.0),
              "y" => Units.lengthMm(0.0)
            ]),
            Record([
              "shape" => Text("circle"),
              "diameter" => Units.lengthMm(8.0),
              "x" => Units.lengthMm(20.0),
              "y" => Units.lengthMm(0.0)
            ])
          ])
        ])
      ]), [], [], []);

      final preview = BlueprintCompiler.compileFastPreviewMesh(slotBp).unwrap();
      final occt = BlueprintCompiler.compile(slotBp).unwrap();
      defer occt.close();
      final expectedVol = (40.0 * 20.0 + Math.PI * 100.0 - 2.0 * Math.PI * 16.0) * 10.0;
      near(occt.part.volume(), expectedVol, "slot link analytical volume (< 0.5%)", expectedVol * 0.005);
      near(preview.volume, occt.part.volume(), "slot link Manifold vs OCCT exact parity", occt.part.volume() * 1e-4);

      // Bulge-arc polygon: D-shaped lug (40x20 rectangle with a 180-deg semicircle arc on the right edge, bulge = 1.0)
      final bulgeBp = Blueprint("test/bulge-arc-lug", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("lug", "extrude", [
          "points" => List([
            List([Number(0.0, "length"), Number(-10.0, "length")]),
            List([Number(30.0, "length"), Number(-10.0, "length"), Number(1.0, "")]),
            List([Number(30.0, "length"), Number(10.0, "length")]),
            List([Number(0.0, "length"), Number(10.0, "length")])
          ]),
          "height" => Units.lengthMm(8.0)
        ])
      ]), [], [], []);
      final bulgePreview = BlueprintCompiler.compileFastPreviewMesh(bulgeBp).unwrap();
      final bulgeOcct = BlueprintCompiler.compile(bulgeBp).unwrap();
      defer bulgeOcct.close();
      final bulgeExpected = (30.0 * 20.0 + 0.5 * Math.PI * 100.0) * 8.0;
      near(bulgeOcct.part.volume(), bulgeExpected, "bulge-arc D-lug analytical volume (< 0.5%)", bulgeExpected * 0.005);
      near(bulgePreview.volume, bulgeOcct.part.volume(), "bulge-arc Manifold vs OCCT exact parity",
        bulgeOcct.part.volume() * 1e-4);
      near(bulgeOcct.part.shape.bounds().get_max().get_x(), 40.0, "bulge-arc max X = 40", 1e-3);
    }

    // 3. Procedural `linear_pattern` (positive ribs fused onto plate) + `circular_pattern` (6 bolt holes cut from flange)
    {
      final ribbedPlateBp = Blueprint("test/linear-pattern-ribs", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("plate", "box", [
          "x" => Units.lengthMm(140.0),
          "y" => Units.lengthMm(60.0),
          "z" => Units.lengthMm(8.0)
        ]),
        BlueprintFeature("rib", "box", [
          "x" => Units.lengthMm(6.0),
          "y" => Units.lengthMm(44.0),
          "z" => Units.lengthMm(12.0),
          "oz" => Units.lengthMm(8.0)
        ]),
        BlueprintFeature("ribs", "linear_pattern", [
          "source" => Text("rib"),
          "count" => Number(5.0, ""),
          "step" => List([Number(24.0, "length"), Number(0.0, "length"), Number(0.0, "length")]),
          "centered" => Boolean(true)
        ]),
        BlueprintFeature("body", "fuse", [
          "first" => Text("plate"),
          "second" => Text("ribs")
        ])
      ]), [], [], []);

      final preview = BlueprintCompiler.compileFastPreviewMesh(ribbedPlateBp).unwrap();
      final occt = BlueprintCompiler.compile(ribbedPlateBp).unwrap();
      defer occt.close();
      final expectedVol = 140.0 * 60.0 * 8.0 + 5.0 * 6.0 * 44.0 * 12.0;
      near(occt.part.volume(), expectedVol, "linear_pattern ribs OCCT volume", 0.05);
      near(preview.volume, expectedVol, "linear_pattern ribs Manifold volume", 0.05);

      final flangeBp = Blueprint("test/circular-pattern-flange", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("flange", "cylinder", [
          "radius" => Units.lengthMm(36.0),
          "from" => Units.lengthMm(0.0),
          "to" => Units.lengthMm(8.0)
        ]),
        BlueprintFeature("drill", "cylinder", [
          "radius" => Units.lengthMm(3.0),
          "x" => Units.lengthMm(25.0),
          "from" => Units.lengthMm(-2.0),
          "to" => Units.lengthMm(10.0)
        ]),
        BlueprintFeature("bolt_circle", "circular_pattern", [
          "source" => Text("drill"),
          "count" => Number(6.0, ""),
          "angle" => Number(360.0, ""),
          "axis" => List([Number(0.0, ""), Number(0.0, ""), Number(1.0, "")])
        ]),
        BlueprintFeature("drilled", "cut", [
          "first" => Text("flange"),
          "second" => Text("bolt_circle")
        ])
      ]), [], [], []);

      final fPreview = BlueprintCompiler.compileFastPreviewMesh(flangeBp, 64).unwrap();
      check(fPreview.watertight && fPreview.triangleCount > 0, "circular_pattern flange preview is watertight");
      final fOcct = BlueprintCompiler.compile(flangeBp).unwrap();
      defer fOcct.close();
      final fExpectedVol = Math.PI * (36.0 * 36.0 - 6.0 * 9.0) * 8.0;
      near(fOcct.part.volume(), fExpectedVol, "circular_pattern flange OCCT volume", 0.2);
      near(fPreview.volume, fOcct.part.volume(), "circular_pattern flange Manifold vs OCCT (< 1%)",
        fOcct.part.volume() * 0.01);
    }

    // 4. `.part.hxon` lowering parity vs DocumentHxon:
    //    (a) real `examples/bolt-circle.part.hxon` (circularPattern + cut)
    //    (b) `sketch(rounded-rectangle)` + `extrude` + `linearPattern` + `boolean fuse`
    //    (c) `sketch(slot)` + `extrude` + partial `circularPattern` (`orient = false`)
    {
      final boltCircleSource = Embed.text("../../examples/bolt-circle.part.hxon");
      final loweredBolt = FeatureGraphLowerer.tryLowerSource(boltCircleSource).unwrap();
      check(loweredBolt != null && loweredBolt.features.length == 4,
        "examples/bolt-circle.part.hxon must lower to native FeatureGraph IR");
      final boltBp = PartComponent.describe("test/hxon-bolt-circle",
        boltCircleSource).unwrap().build(Map()).unwrap();
      final occtBolt = BlueprintCompiler.compile(boltBp).unwrap();
      defer occtBolt.close();
      check(occtBolt.document == null, "lowered bolt-circle executes via native batch");
      final previewBolt = BlueprintCompiler.compileFastPreviewMesh(boltBp, 64).unwrap();
      final legacyBolt = DocumentHxon.parse(boltCircleSource).unwrap();
      defer legacyBolt.close();
      near(occtBolt.part.volume(), legacyBolt.result().volume(), "hxon bolt-circle OCCT vs DocumentHxon volume", 1e-2);
      near(previewBolt.volume, legacyBolt.result().volume(), "hxon bolt-circle Manifold vs DocumentHxon (< 1%)",
        legacyBolt.result().volume() * 0.01);

      final roundedRibsSource =
        '
part "Rounded Ribbed Plate" #rrp1 {
  length_unit = "mm"
  output = #u1
  sketch "Base Profile" #s1 {
    profile = "rounded-rectangle"
    width = 120mm
    height = 70mm
    radius = 10mm
  }
  extrude "Base Plate" #e1 { source = #s1 amount = 10mm }
  sketch "Rib Profile" #s2 {
    profile = "slot"
    width = 40mm
    height = 8mm
    plane = "XY"
    z = 10mm
  }
  extrude "Single Rib" #e2 { source = #s2 amount = 8mm }
  linearPattern "Rib Array" #lp1 {
    source = #e2
    count = 3
    spacing = 20mm
    direction = [0, 1, 0]
  }
  boolean "Combined" #u1 { operation = "fuse" first = #e1 second = #lp1 }
}
';
      final loweredRR = FeatureGraphLowerer.tryLowerSource(roundedRibsSource).unwrap();
      check(loweredRR != null && loweredRR.features.length == 4,
        "rounded-rectangle + slot + linearPattern .part.hxon lowers natively");
      final rrBp = PartComponent.describe("test/hxon-rounded-ribs",
        roundedRibsSource).unwrap().build(Map()).unwrap();
      final occtRR = BlueprintCompiler.compile(rrBp).unwrap();
      defer occtRR.close();
      check(occtRR.document == null, "lowered rounded-ribs executes via native batch");
      final previewRR = BlueprintCompiler.compileFastPreviewMesh(rrBp, 64).unwrap();
      final legacyRR = DocumentHxon.parse(roundedRibsSource).unwrap();
      defer legacyRR.close();
      near(occtRR.part.volume(), legacyRR.result().volume(),
        "hxon rounded-rect+slot+linearPattern OCCT vs DocumentHxon (< 0.5%)", legacyRR.result().volume() * 0.005);
      near(previewRR.volume, occtRR.part.volume(),
        "hxon rounded-rect+slot+linearPattern Manifold vs OCCT exact parity", occtRR.part.volume() * 1e-4);
      final legRRB = legacyRR.result().bounds();
      final ocRRB = occtRR.part.shape.bounds();
      near(ocRRB.get_min().get_x(), legRRB.get_min().get_x(), "rounded-ribs min X", 1e-3);
      near(ocRRB.get_max().get_x(), legRRB.get_max().get_x(), "rounded-ribs max X", 1e-3);
      near(ocRRB.get_min().get_y(), legRRB.get_min().get_y(), "rounded-ribs min Y", 1e-3);
      near(ocRRB.get_max().get_y(), legRRB.get_max().get_y(), "rounded-ribs max Y", 1e-3);
      near(ocRRB.get_min().get_z(), legRRB.get_min().get_z(), "rounded-ribs min Z", 1e-3);
      near(ocRRB.get_max().get_z(), legRRB.get_max().get_z(), "rounded-ribs max Z", 1e-3);

      // Partial circularPattern (180 deg, orient = false) + DocumentHxon parity!
      final partialPatSource =
        '
part "Partial Arc Lugs" #pal1 {
  length_unit = "mm"
  block "Lug" #b1 { x = 6mm y = 10mm z = 8mm }
  circularPattern "Arc" #cp1 {
    source = #b1
    count = 4
    radius = 28mm
    start = 15deg
    span = 180deg
    orient = false
  }
}
';
      final loweredPP = FeatureGraphLowerer.tryLowerSource(partialPatSource).unwrap();
      check(loweredPP != null && loweredPP.features.length == 2, "partial circularPattern lowers natively");
      final ppBp = PartComponent.describe("test/hxon-partial-pat",
        partialPatSource).unwrap().build(Map()).unwrap();
      final occtPP = BlueprintCompiler.compile(ppBp).unwrap();
      defer occtPP.close();
      final previewPP = BlueprintCompiler.compileFastPreviewMesh(ppBp, 64).unwrap();
      final legacyPP = DocumentHxon.parse(partialPatSource).unwrap();
      defer legacyPP.close();
      near(occtPP.part.volume(), legacyPP.result().volume(), "partial circularPattern OCCT vs DocumentHxon", 1e-3);
      near(previewPP.volume, legacyPP.result().volume(), "partial circularPattern Manifold vs DocumentHxon", 1e-3);
      final legPPB = legacyPP.result().bounds();
      final ocPPB = occtPP.part.shape.bounds();
      near(ocPPB.get_min().get_x(), legPPB.get_min().get_x(), "partial circular min X", 1e-3);
      near(ocPPB.get_max().get_x(), legPPB.get_max().get_x(), "partial circular max X", 1e-3);
      near(ocPPB.get_min().get_y(), legPPB.get_min().get_y(), "partial circular min Y", 1e-3);
      near(ocPPB.get_max().get_y(), legPPB.get_max().get_y(), "partial circular max Y", 1e-3);

      // Verify `examples/mounting-plate.part.hxon` (edge-selected chamfer/fillet) still cleanly falls back!
      final mountPlateSource = Embed.text("../../examples/mounting-plate.part.hxon");
      check(FeatureGraphLowerer.tryLowerSource(mountPlateSource).unwrap() == null,
        "mounting-plate with edge-selected chamfer/fillet preserves DocumentHxon fallback");
    }

    // 5. Invalid pattern & shape inputs fail cleanly on both OCCT and Manifold with 0 leaks.
    {
      final badPatternBp = Blueprint("test/bad-pattern-count", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("b", "box", [
          "x" => Units.lengthMm(10.0),
          "y" => Units.lengthMm(10.0),
          "z" => Units.lengthMm(10.0)
        ]),
        BlueprintFeature("p", "linear_pattern", [
          "source" => Text("b"),
          "count" => Number(0.0, ""),
          "step" => List([Number(20.0, "length"), Number(0.0, "length"), Number(0.0, "length")])
        ])
      ]), [], [], []);
      check(BlueprintCompiler.compile(badPatternBp).isErr(), "count=0 linear_pattern fails on OCCT");
      check(BlueprintCompiler.compileFastPreviewMesh(badPatternBp).isErr(), "count=0 linear_pattern fails on Manifold");

      final badRadiusBp = Blueprint("test/bad-rounded-rect", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("p", "extrude", [
          "shape" => Text("rounded_rect"),
          "width" => Units.lengthMm(20.0),
          "height" => Units.lengthMm(20.0),
          "radius" => Units.lengthMm(10.0),
          "depth" => Units.lengthMm(5.0)
        ])
      ]), [], [], []);
      check(BlueprintCompiler.compile(badRadiusBp).isErr(), "oversized rounded_rect radius fails on OCCT");
      check(BlueprintCompiler.compileFastPreviewMesh(badRadiusBp).isErr(),
        "oversized rounded_rect radius fails on Manifold");
    }

    checkNoHandleLeaks(before, "testProfileShapesAndPatternsParity");
    println("Profile shapes (rounded_rect/slot/bulge-arc) & Linear/Circular Patterns parity: PASS!");
  }

  /** Verify shared HxonPartGraph datumPlane + datumAxis lowering matches OCCT DocumentHxon. */
  static function testDatumPlaneAndAxisLoweringParity():Void {
    final before = CadKit.resourceCountsGetChecked();
    final source =
      '
part "Datum Reference Lowering" #drl1 {
  length_unit = "mm"
  output = #u1
  datumPlane "Offset Plane" #dp1 {
    mode = "offset"
    base = "XY"
    offset = 10mm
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
    {
      final lowered = FeatureGraphLowerer.tryLowerSource(source).unwrap();
      if (lowered == null) throw Exception("datumPlane + datumAxis .part.hxon must lower natively");
      check(lowered.features.length == 3,
        "datumPlane + datumAxis .part.hxon lowers natively via HxonPartGraph");
      final preview = BlueprintCompiler.compileLoweredFastPreviewMesh("test/datum-lowered", lowered, 64).unwrap();
      check(preview.watertight && preview.triangleCount > 0, "datum lowered Manifold preview is watertight");
      final legacy = DocumentHxon.parse(source).unwrap();
      defer legacy.close();
      near(preview.volume, legacy.result().volume(), "datum lowered Manifold vs OCCT volume (< 1%)",
        legacy.result().volume() * 0.01);
      final pb = preview.bounds;
      final lb = legacy.result().bounds();
      near(pb.get_min().get_x(), lb.get_min().get_x(), "datum min X", 0.05);
      near(pb.get_max().get_x(), lb.get_max().get_x(), "datum max X", 0.05);
      near(pb.get_min().get_z(), lb.get_min().get_z(), "datum min Z", 0.05);
      near(pb.get_max().get_z(), lb.get_max().get_z(), "datum max Z", 0.05);
    }
    checkNoHandleLeaks(before, "testDatumPlaneAndAxisLoweringParity");
  }

  /** Verify OP_MESH_INPUT prefix caching downstream of an OCCT B-Rep fillet + PreparedManifoldGraph mutation. */
  static function testPrefixMeshInputAndPreparedGraph():Void {
    final before = CadKit.resourceCountsGetChecked();
    {
      // 1. Build a B-Rep-filleted base block in OCCT (unsupported natively by Manifold).
      final filletedSource =
        '
part "Filleted Base" #fb1 {
  length_unit = "mm"
  block "Base" #b1 { x = 60mm y = 40mm z = 12mm }
  fillet "Top Fillet" #f1 {
    source = #b1
    radius = 2mm
    edge_position = "max"
    edge_axis = [0, 0, 1]
    expected_count = 4
  }
}
';
      final occtBase = DocumentHxon.parse(filletedSource).unwrap();
      defer occtBase.close();
      final baseShape = occtBase.result();
      final baseVol = baseShape.volume();
      final parentMesh = baseShape.tessellate(0.08, 0.4);

      // 2. Inject the filleted parent mesh into Manifold via OP_MESH_INPUT and cut a 10x10x5mm pocket.
      final pocketProfile:cadkit.ir.FeatureGraphLowerer.LoweredProfile2D = {
        plane: cadkit.ir.FeatureGraphLowerer.LoweredPlane3D.planeXY(0.0, 0.0, 12.0),
        shapeKind: "",
        isRectangle: false,
        isCircle: false,
        width: 0.0,
        height: 0.0,
        radius: 0.0,
        outer: [
          {x: -5.0, y: -5.0},
          {x: 5.0, y: -5.0},
          {x: 5.0, y: 5.0},
          {x: -5.0, y: 5.0}
        ],
        holes: []
      };
      final prepared = PreparedManifoldGraph.forPrefixExtrude("test/fillet-pocket", parentMesh, pocketProfile, 5.0,
        true).unwrap();
      final fp1 = prepared.execute(32).unwrap();
      check(fp1.watertight && fp1.triangleCount > 0, "Prefix-cached pocket downstream of OCCT fillet is watertight");
      near(fp1.volume, baseVol - 500.0, "Prefix-cached 5mm pocket volume matches filleted base - 500mm^3", 15.0);

      // 3. Mutate pocket depth in-place (zero re-parse / zero re-tessellation) from 5mm -> 8mm and clone().
      final snapshot = prepared.clone();
      final toolIdx = snapshot.opIndex("tool");
      check(toolIdx == 1, "PreparedManifoldGraph tracks tool op index");
      check(snapshot.setExtrudeDepth(toolIdx, -(8.0 + 0.02)), "Mutated pocket depth in-place");
      final fp2 = snapshot.execute(32).unwrap();
      check(fp2.watertight, "Mutated prefix-cached pocket stays watertight");
      near(fp2.volume, baseVol - 800.0, "In-place 8mm pocket volume matches filleted base - 800mm^3", 15.0);

      // 3b. Drag ticks in a session keep the parent mesh and still give the mesh of a tick without one.
      final session = ManifoldPreviewSession();
      defer session.close();
      for (depth in [6.0, 7.0, 8.0]) {
        check(snapshot.setExtrudeDepth(toolIdx, -(depth + 0.02)), "Dragged pocket depth");
        final tick = snapshot.clone().executePreview(session).unwrap();
        check(tick.mesh.toBytes().compare(snapshot.executePreview().unwrap().mesh.toBytes()) == 0,
          "A drag tick in a session is the mesh of a tick without one");
        check(tick.faceOpMap.length == tick.mesh.faceRanges.length
          && [for (op in tick.faceOpMap) FeatureGraph.featureIdForOp(snapshot.idToOpIndex, op)].contains("tool"),
          "A drag tick knows the faces of the pocket");
      }

      // 4. Verify PreparedManifoldGraph from a lowered .part.hxon graph (revolve angle in-place mutation).
      final padSource =
        '
part "Live Pad" #lp1 {
  length_unit = "mm"
  sketch "S1" #s1 { profile = "rectangle" width = 20mm height = 10mm }
  extrude "Pad" #e1 { source = #s1 amount = 10mm }
}
';
      final lowered = FeatureGraphLowerer.tryLowerSource(padSource).unwrap();
      if (lowered == null) throw Exception("Live Pad must lower");
      final prepLowered = BlueprintCompiler.prepareLoweredFastPreview("test/live-pad", lowered, 32).unwrap();
      final r1 = prepLowered.execute(32).unwrap();
      near(r1.volume, 2000.0, "Prepared lowered pad volume = 2000mm^3", 1.0);
    }
    checkNoHandleLeaks(before, "testPrefixMeshInputAndPreparedGraph");
  }

  static function lowerForSession(source:String):LoweredFeatureGraph
    return FeatureGraphLowerer.tryLowerSource(source, null, null, null, true).unwrap()
      ?? throw Exception("FeatureGraphBatchTests failed: the part did not lower");

  static function sessionProgram(lowered:LoweredFeatureGraph):FeatureGraphProgramData
    return FeatureGraphProgram.fromFeatures(lowered.features, 64, lowered.tagPrefix, lowered.outputFeatureId,
      "session", lowered.importedMeshes, lowered.bodies).unwrap();

  /** The feature under a pick on the flat face at height `z`. */
  static function featureAtHeight(preview:ManifoldPreview, program:FeatureGraphProgramData, z:Float):Null<String> {
    final mesh = preview.mesh;
    for (triangle in 0...preview.triangleCount) {
      var flat = true;
      for (corner in 0...3) {
        final vertex = mesh.indices.getInt32((triangle * 3 + corner) * 4);
        if (Math.abs(mesh.vertices.getDouble(vertex * 24 + 16) - z) > 1e-9) flat = false;
      }
      if (flat) return preview.featureIdForFace(program, preview.faceForTriangle(triangle));
    }
    return null;
  }

  /** Drag the last feature of a part: only it runs again, the mesh is that of a full run, and faces know their feature. */
  static function testManifoldPreviewSessionDrag():Void {
    final before = CadKit.resourceCountsGetChecked();
    {
      final filleted =
        (radius:Float) -> '
part "Filleted Pad" #fp1 {
  length_unit = "mm"
  block "Base" #b1 { x = 60mm y = 40mm z = 12mm }
  sketch "Outline" #s1 { profile = "rectangle" width = 20mm height = 16mm plane = "XY" z = 11mm }
  extrude "Pad" #pad1 { source = #s1 amount = 9mm }
  boolean "Joined" #u1 { operation = "fuse" first = #b1 second = #pad1 }
  fillet "Corners" #fillet1 { source = #u1 radius = ${radius}mm edge_parallel = [0, 0, 1] expected_count = 8 }
}
';
      final shelled =
        (thickness:Float) -> '
part "Tray" #tr1 {
  length_unit = "mm"
  block "Base" #b1 { x = 60mm y = 40mm z = 20mm }
  hole "Drain" #hole1 { target = #b1 style = "plain" mode = "through-all" x = 10mm y = 0mm diameter = 8mm }
  shell "Hollow" #shell1 { source = #hole1 face_axis = [0, 0, 1] thickness = -${thickness}mm }
}
';
      for (part in [
        {name: "fillet", source: filleted, reused: 3, ids: ["b1", "pad1", "fillet1"], top: 20.0, topId: "pad1"},
        {name: "shell", source: shelled, reused: 2, ids: ["b1", "hole1", "shell1"], top: 20.0, topId: "b1"}
      ]) {
        final session = ManifoldPreviewSession();
        defer session.close();
        var lastVolume = 0.0;
        for (step in 0...5) {
          final label = '${part.name} drag step $step';
          final lowered = lowerForSession(part.source(1.0 + 0.5 * step));
          final program = sessionProgram(lowered);
          final preview = expectOk(session.execute(program, {circularSegments: 64}), label);
          check(preview.watertight && preview.skippedBrepOps == 0, '$label is complete and watertight');
          check(preview.reusedOps == (step == 0 ? 0 : part.reused), '$label reused ${preview.reusedOps} ops');
          check(preview.reusedOps + preview.executedOps == program.ops.length, '$label accounts for every op');
          check(preview.volume != lastVolume, '$label changes the solid');
          lastVolume = preview.volume;

          final plain = BlueprintCompiler.compileLoweredFastPreviewMesh("session", lowered, 64).unwrap();
          check(preview.volume == plain.volume && preview.triangleCount == plain.triangleCount,
            '$label is the mesh of a full run');
          check(preview.mesh.toBytes().compare(plain.mesh.toBytes()) == 0, '$label streams are those of a full run');
          final shapes = FeatureGraph.executeMultiBody(program).unwrap();
          defer shapes.close();
          final exact = (shapes.body("main") ?? throw Exception("no main body")).volume();
          near(preview.volume / exact, 1.0, '$label volume against OCCT', 0.002);

          final ids:Array<String> = [];
          for (face in 0...preview.mesh.faceRanges.length) {
            final id = preview.featureIdForFace(program, face)
              ?? throw Exception('FeatureGraphBatchTests failed: $label face $face has no feature');
            if (!ids.contains(id)) ids.push(id);
          }
          check(ids.length == part.ids.length, '$label faces come from $ids');
          for (id in part.ids) check(ids.contains(id), '$label has a face of #$id');
          check(featureAtHeight(preview, program, 0.0) == "b1", '$label bottom belongs to #b1');
          check(featureAtHeight(preview, program, part.top) == part.topId, '$label top belongs to #${part.topId}');
          check(preview.faceOpIndexForFace(-1) == -1
            && preview.featureIdForFace(program, preview.mesh.faceRanges.length) == null
            && preview.faceForTriangle(preview.triangleCount) == -1, '$label misses resolve to nothing');
        }
        session.clear();
        final again = expectOk(session.execute(sessionProgram(lowerForSession(part.source(1.0)))), "after clear");
        check(again.reusedOps == 0, "a cleared session starts over");
      }
      // A feature of several ops owns all of them.
      final owners = ["b1" => 0, "pocket1" => 2, "hole1" => 3];
      check([for (op in -1...5) FeatureGraph.featureIdForOp(owners, op) ?? "-"].join(" ")
        == "- b1 pocket1 pocket1 hole1 -", "every op resolves to the feature it is a step of");
    }
    checkNoHandleLeaks(before, "testManifoldPreviewSessionDrag");
  }

  /** Meshing the other body of a master part runs no op. */
  static function testManifoldPreviewSessionBodies():Void {
    final before = CadKit.resourceCountsGetChecked();
    {
      final program =
        sessionProgram(lowerForSession('
part "Master" #m1 {
  length_unit = "mm"
  block "Blank" #blank { x = 60mm y = 40mm z = 30mm }
  hole "Bore" #bore { target = #blank style = "plain" mode = "through-all" x = 0mm y = 0mm diameter = 10mm }
  split "Parting" #cut { origin = [0, 0, 20] keep = "both" body = "lid" secondary_body = "base" }
}
'));
      final session = ManifoldPreviewSession();
      defer session.close();
      final flags = FeatureGraph.LOD_PREVIEW;
      final base = expectOk(session.execute(program, {outputOpIndex: program.bodyOutputs.get("base"), flags: flags}),
        "base");
      final lid = expectOk(session.execute(program, {outputOpIndex: program.bodyOutputs.get("lid"), flags: flags}),
        "lid");
      check(base.executedOps == program.ops.length && lid.executedOps == 0 && lid.reusedOps == program.ops.length,
        'the second body runs no op (ran ${lid.executedOps})');
      near(base.volume / lid.volume, 2.0, "the bodies are parted at two thirds", 1e-9);
    }
    checkNoHandleLeaks(before, "testManifoldPreviewSessionBodies");
  }

  /** Verify multi-section Loft OCCT vs Manifold parity, selective top/bottom/vertical/feature_tag
      Fillet & Chamfer analytical volumes, and `.part.hxon` loft/selective-finish lowering parity. */
  static function testLoftAndSelectiveFinishesParity():Void {
    final before = CadKit.resourceCountsGetChecked();

    // 1. Square-to-circle transition loft: OCCT vs Manifold parity (< 0.2mm bounds, < 1% volume)
    {
      final loftBp = Blueprint("test/square-to-circle-loft", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("duct", "loft", [
          "ruled" => Boolean(true),
          "sections" => List([
            Record([
              "shape" => Text("rect"),
              "width" => Units.lengthMm(40.0),
              "height" => Units.lengthMm(40.0),
              "z" => Units.lengthMm(0.0)
            ]),
            Record([
              "shape" => Text("circle"),
              "radius" => Units.lengthMm(15.0),
              "z" => Units.lengthMm(50.0)
            ])
          ])
        ])
      ]), [], [], []);
      final occt = BlueprintCompiler.compile(loftBp).unwrap();
      defer occt.close();
      final preview = BlueprintCompiler.compileFastPreviewMesh(loftBp, 64).unwrap();
      check(preview.watertight && preview.triangleCount > 0, "square-to-circle loft Manifold mesh watertight");
      near(preview.volume, occt.part.volume(), "square-to-circle loft Manifold vs OCCT volume (< 1%)",
        occt.part.volume() * 0.01);
      final pb = preview.bounds;
      final ob = occt.part.shape.bounds();
      near(pb.get_min().get_x(), ob.get_min().get_x(), "loft min X", 0.2);
      near(pb.get_max().get_x(), ob.get_max().get_x(), "loft max X", 0.2);
      near(pb.get_min().get_z(), ob.get_min().get_z(), "loft min Z", 0.2);
      near(pb.get_max().get_z(), ob.get_max().get_z(), "loft max Z", 0.2);
    }

    // 2. Selective VERTICAL fillet & TOP chamfer analytical volume checks via BlueprintCompiler
    {
      final w = 60.0;
      final d = 40.0;
      final h = 20.0;
      final r = 3.0;
      final vFilBp = Blueprint("test/vertical-fillet", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("body", "box", [
          "x" => Units.lengthMm(w),
          "y" => Units.lengthMm(d),
          "z" => Units.lengthMm(h)
        ]),
        BlueprintFeature("vfil", "fillet", [
          "source" => Text("body"),
          "radius" => Units.lengthMm(r),
          "edges" => Text("vertical")
        ])
      ]), [], [], []);
      final occtV = BlueprintCompiler.compile(vFilBp).unwrap();
      defer occtV.close();
      final expectedV = w * d * h - 4.0 * (1.0 - Math.PI * 0.25) * r * r * h;
      near(occtV.part.volume(), expectedV, "VERTICAL fillet analytical volume", 1e-3);

      final c = 2.0;
      final tChamBp = Blueprint("test/top-chamfer", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("body", "box", [
          "x" => Units.lengthMm(w),
          "y" => Units.lengthMm(d),
          "z" => Units.lengthMm(h)
        ]),
        BlueprintFeature("tcham", "chamfer", [
          "source" => Text("body"),
          "distance" => Units.lengthMm(c),
          "edges" => Text("top")
        ])
      ]), [], [], []);
      final occtT = BlueprintCompiler.compile(tChamBp).unwrap();
      defer occtT.close();
      final expectedT = w * d * h - (w + d) * c * c + (4.0 / 3.0) * c * c * c;
      near(occtT.part.volume(), expectedT, "TOP chamfer analytical volume", 1e-3);

      // FEATURE_TAG + TOP chamfer on a through-hole (countersinks ONLY the hole top rim!)
      final cskBp = Blueprint("test/tag-countersink", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("base", "box", [
          "x" => Units.lengthMm(60.0),
          "y" => Units.lengthMm(40.0),
          "z" => Units.lengthMm(10.0)
        ]),
        BlueprintFeature("bore", "hole", [
          "target" => Text("base"),
          "radius" => Units.lengthMm(5.0),
          "from" => Units.lengthMm(-2.0),
          "to" => Units.lengthMm(12.0)
        ]),
        BlueprintFeature("csk", "chamfer", [
          "source" => Text("bore"),
          "distance" => Units.lengthMm(1.0),
          "edges" => Text("top"),
          "feature" => Text("bore")
        ])
      ]), [], [], []);
      final occtCsk = BlueprintCompiler.compile(cskBp).unwrap();
      defer occtCsk.close();
      final expectedCsk = 60.0 * 40.0 * 10.0 - Math.PI * 25.0 * 10.0 - Math.PI * (16.0 / 3.0);
      near(occtCsk.part.volume(), expectedCsk, "TOP|FEATURE_TAG countersink analytical volume", 1e-3);
      final previewCsk = BlueprintCompiler.compileFastPreviewMesh(cskBp, 64).unwrap();
      check(previewCsk.watertight && previewCsk.skippedBrepOps == 0,
        "TOP|FEATURE_TAG countersink runs in Manifold preview");
      near(previewCsk.volume, expectedCsk, "TOP|FEATURE_TAG countersink Manifold volume", 3.0);
    }

    // 3. `.part.hxon` multi-section loft (examples/transition.part.hxon) lowers natively & matches DocumentHxon!
    {
      final transitionSource = Embed.text("../../examples/transition.part.hxon");
      final lowered = FeatureGraphLowerer.tryLowerSource(transitionSource).unwrap();
      if (lowered == null) throw Exception("transition.part.hxon must lower natively into LOFT");
      check(lowered.features.length == 1 && lowered.features[0].kind == "loft",
        "transition.part.hxon lowers to a single loft feature");
      final bp = PartComponent.describe("test/hxon-transition", transitionSource).unwrap().build(Map()).unwrap();
      final occt = BlueprintCompiler.compile(bp).unwrap();
      defer occt.close();
      final preview = BlueprintCompiler.compileFastPreviewMesh(bp, 64).unwrap();
      final legacy = DocumentHxon.parse(transitionSource).unwrap();
      defer legacy.close();
      check(preview.watertight && preview.triangleCount > 0, "transition.part.hxon Manifold mesh watertight");
      near(occt.part.volume(), legacy.result().volume(), "transition.part.hxon OCCT vs DocumentHxon volume (< 1%)",
        legacy.result().volume() * 0.01);
      near(preview.volume, legacy.result().volume(), "transition.part.hxon Manifold vs DocumentHxon volume (< 2%)",
        legacy.result().volume() * 0.02);
    }

    checkNoHandleLeaks(before, "testLoftAndSelectiveFinishesParity");
    println("Loft & Selective Fillet/Chamfer parity: PASS!");
  }

  static function pt3(x:Float, y:Float, z:Float):Value {
    return List([Number(x, "length"), Number(y, "length"), Number(z, "length")]);
  }

  /** Verify 3D Sweep (L-bend, hollow circular pipe, 3D dogleg, closed frame) OCCT vs Manifold
      parity, OCCT Shell analytical volumes (open-top, U-channel, closed cavity, outward,
      FEATURE_TAG, chained Shell+Hole+Fillet), and `.part.hxon` sweep/shell lowering! */
  static function testSweepAndShellParity():Void {
    final before = CadKit.resourceCountsGetChecked();

    // 1. Hollow circular pipe Sweep (outer R=10, inner bore R=7) along 90-deg elbow: OCCT vs Manifold parity!
    {
      final pipeBp = Blueprint("test/hollow-pipe-sweep", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("pipe", "sweep", [
          "shape" => Text("circle"),
          "radius" => Units.lengthMm(10.0),
          "segments" => Number(48.0, ""),
          "holes" => List([
            Record(["shape" => Text("circle"), "radius" => Units.lengthMm(7.0), "segments" => Number(48.0, "")])
          ]),
          "path" => List([
            pt3(0.0, 0.0, 0.0),
            pt3(60.0, 0.0, 0.0),
            pt3(60.0, 50.0, 0.0)
          ])
        ])
      ]), [], [], []);
      final occt = BlueprintCompiler.compile(pipeBp).unwrap();
      defer occt.close();
      final preview = BlueprintCompiler.compileFastPreviewMesh(pipeBp, 48).unwrap();
      check(preview.watertight && preview.triangleCount > 0, "hollow pipe Sweep Manifold mesh watertight");
      near(preview.volume, occt.part.volume(), "hollow pipe Sweep Manifold vs OCCT volume (< 0.5%)",
        occt.part.volume() * 0.005);
      final pb = preview.bounds;
      final ob = occt.part.shape.bounds();
      near(pb.get_min().get_x(), ob.get_min().get_x(), "pipe min X", 0.1);
      near(pb.get_max().get_x(), ob.get_max().get_x(), "pipe max X", 0.1);
      near(pb.get_min().get_y(), ob.get_min().get_y(), "pipe min Y", 0.1);
      near(pb.get_max().get_y(), ob.get_max().get_y(), "pipe max Y", 0.1);
    }

    // 2. 3D dogleg & closed rectangular frame Sweep: OCCT vs Manifold parity (< 0.1%)
    {
      final doglegBp = Blueprint("test/dogleg-sweep", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("rail", "sweep", [
          "shape" => Text("rect"),
          "width" => Units.lengthMm(8.0),
          "height" => Units.lengthMm(8.0),
          "path" => List([
            pt3(0.0, 0.0, 0.0),
            pt3(40.0, 0.0, 0.0),
            pt3(40.0, 35.0, 0.0),
            pt3(40.0, 35.0, 30.0)
          ])
        ])
      ]), [], [], []);
      final occt = BlueprintCompiler.compile(doglegBp).unwrap();
      defer occt.close();
      final preview = BlueprintCompiler.compileFastPreviewMesh(doglegBp, 32).unwrap();
      check(preview.watertight, "3D dogleg Sweep watertight");
      near(occt.part.volume(), 64.0 * 105.0, "3D dogleg OCCT analytical volume", 1e-2);
      near(preview.volume, occt.part.volume(), "3D dogleg Manifold vs OCCT volume", 1e-2);

      final closedBp = Blueprint("test/closed-frame-sweep", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("frame", "sweep", [
          "shape" => Text("rect"),
          "width" => Units.lengthMm(8.0),
          "height" => Units.lengthMm(8.0),
          "closed" => Boolean(true),
          "path" => List([
            pt3(0.0, 0.0, 0.0),
            pt3(80.0, 0.0, 0.0),
            pt3(80.0, 60.0, 0.0),
            pt3(0.0, 60.0, 0.0)
          ])
        ])
      ]), [], [], []);
      final occtClosed = BlueprintCompiler.compile(closedBp).unwrap();
      defer occtClosed.close();
      final prevClosed = BlueprintCompiler.compileFastPreviewMesh(closedBp, 32).unwrap();
      check(prevClosed.watertight, "closed rectangular frame Sweep watertight");
      near(occtClosed.part.volume(), 64.0 * 280.0, "closed frame OCCT analytical volume", 1e-2);
      near(prevClosed.volume, occtClosed.part.volume(), "closed frame Manifold vs OCCT volume", 1e-2);
    }

    // 3. OCCT Shell analytical volumes via BlueprintCompiler + Manifold skip/strict behavior
    {
      final enclosureBp = Blueprint("test/shell-enclosure", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("body", "box", [
          "x" => Units.lengthMm(60.0),
          "y" => Units.lengthMm(40.0),
          "z" => Units.lengthMm(30.0)
        ]),
        BlueprintFeature("hollow", "shell", [
          "source" => Text("body"),
          "thickness" => Units.lengthMm(3.0),
          "openFaces" => Text("top")
        ])
      ]), [], [], []);
      final occt = BlueprintCompiler.compile(enclosureBp).unwrap();
      defer occt.close();
      near(occt.part.volume(), 22428.0, "open-top shell analytical volume (60*40*30 - 54*34*27 = 22428)", 1e-4);

      final preview = BlueprintCompiler.compileFastPreviewMesh(enclosureBp, 32).unwrap();
      check(preview.watertight && preview.skippedBrepOps == 0, "Shell runs in Manifold preview");
      near(preview.volume, 22428.0, "open-top shell Manifold volume", 1e-3);
      check(BlueprintCompiler.compileFastPreviewMesh(enclosureBp, 32, true).isOk(),
        "strict Manifold preview accepts Shell");
    }

    // 4. `.part.hxon` Sweep & Shell lowering end-to-end compilation!
    {
      final hxonSweep =
        '
part "Bent Square Tube" #bst1 {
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
      final bpSw = PartComponent.describe("test/hxon-sweep", hxonSweep).unwrap().build(Map()).unwrap();
      final occtSw = BlueprintCompiler.compile(bpSw).unwrap();
      defer occtSw.close();
      check(occtSw.document == null, "lowered .part.hxon sweep executes via native batch");
      final prevSw = BlueprintCompiler.compileFastPreviewMesh(bpSw, 32).unwrap();
      near(occtSw.part.volume(), 9000.0, "hxon sweep OCCT exact volume", 1e-2);
      near(prevSw.volume, 9000.0, "hxon sweep Manifold exact volume", 1e-2);

      final hxonShell =
        '
part "Open Box Enclosure" #obe1 {
  length_unit = "mm"
  block "Blank" #b1 { x = 60mm y = 40mm z = 30mm }
  shell "Tray" #sh1 { source = #b1 face_axis = [0, 0, 1] thickness = -3mm }
}
';
      final bpSh = PartComponent.describe("test/hxon-shell", hxonShell).unwrap().build(Map()).unwrap();
      final occtSh = BlueprintCompiler.compile(bpSh).unwrap();
      defer occtSh.close();
      check(occtSh.document == null, "lowered .part.hxon shell executes via native batch");
      near(occtSh.part.volume(), 22428.0, "hxon shell OCCT exact volume 22428 mm^3", 1e-4);
    }

    checkNoHandleLeaks(before, "testSweepAndShellParity");
    println("Sweep & Shell parity: PASS!");
  }

  /** Verify Mirror (copy, KEEP_ORIGINAL, 45-deg plane), tapered drafted Extrude (solid + holed),
      OCCT Draft (all walls + FEATURE_TAG), and `.part.hxon` lowering parity! */
  static function testMirrorAndDraftParity():Void {
    final before = CadKit.resourceCountsGetChecked();

    // 1. Asymmetric L-bracket Mirror (copy & keepOriginal) + 45-deg tilted plane: OCCT vs Manifold < 1e-4 rel vol!
    {
      final mirJoinBp = Blueprint("test/mirror-join-bracket", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("base", "box", [
          "x" => Units.lengthMm(30.0),
          "y" => Units.lengthMm(12.0),
          "z" => Units.lengthMm(10.0),
          "align" => List([Text("min"), Text("min"), Text("min")])
        ]),
        BlueprintFeature("riser", "box", [
          "x" => Units.lengthMm(12.0),
          "y" => Units.lengthMm(12.0),
          "z" => Units.lengthMm(20.0),
          "ox" => Units.lengthMm(18.0),
          "oz" => Units.lengthMm(10.0),
          "align" => List([Text("min"), Text("min"), Text("min")])
        ]),
        BlueprintFeature("half", "fuse", ["first" => Text("base"), "second" => Text("riser")]),
        BlueprintFeature("full", "mirror", [
          "source" => Text("half"),
          "plane" => Text("YZ"),
          "keepOriginal" => Boolean(true)
        ])
      ]), [], [], []);
      final occt = BlueprintCompiler.compile(mirJoinBp).unwrap();
      defer occt.close();
      final preview = BlueprintCompiler.compileFastPreviewMesh(mirJoinBp, 64).unwrap();
      final expectedVol = 2.0 * (30.0 * 12.0 * 10.0 + 12.0 * 12.0 * 20.0);
      check(preview.watertight && preview.triangleCount > 0, "Mirror+Join Manifold mesh watertight");
      near(occt.part.volume(), expectedVol, "Mirror+Join OCCT analytical volume", 1e-4);
      near(preview.volume, occt.part.volume(), "Mirror+Join Manifold vs OCCT volume (< 1e-4 rel)",
        occt.part.volume() * 1e-4);
      final pb = preview.bounds;
      final ob = occt.part.shape.bounds();
      near(pb.get_min().get_x(), ob.get_min().get_x(), "Mirror+Join min X", 1e-3);
      near(pb.get_max().get_x(), ob.get_max().get_x(), "Mirror+Join max X", 1e-3);

      // 45-deg tilted mirror plane
      final tiltedBp = Blueprint("test/mirror-tilted-45", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("arm", "box", [
          "x" => Units.lengthMm(30.0),
          "y" => Units.lengthMm(12.0),
          "z" => Units.lengthMm(10.0),
          "align" => List([Text("min"), Text("min"), Text("min")])
        ]),
        BlueprintFeature("mir", "mirror", [
          "source" => Text("arm"),
          "normal" => List([Number(1.0, ""), Number(1.0, ""), Number(0.0, "")])
        ])
      ]), [], [], []);
      final occtT = BlueprintCompiler.compile(tiltedBp).unwrap();
      defer occtT.close();
      final prevT = BlueprintCompiler.compileFastPreviewMesh(tiltedBp, 64).unwrap();
      check(prevT.watertight, "45-deg Mirror Manifold mesh watertight");
      near(occtT.part.volume(), 3600.0, "45-deg Mirror OCCT positive volume", 1e-4);
      near(prevT.volume, occtT.part.volume(), "45-deg Mirror Manifold vs OCCT volume", occtT.part.volume() * 1e-4);
      near(prevT.bounds.get_min().get_x(), -12.0, "45-deg Mirror min X", 1e-3);
      near(prevT.bounds.get_min().get_y(), -30.0, "45-deg Mirror min Y", 1e-3);
    }

    // 2. Tapered drafted Extrude (40x40, h=20, draft=10deg, with & without 10x10 inner hole)
    {
      final h = 20.0;
      final t = h * Math.tan(10.0 * (Math.PI / 180.0));
      final a1Out = 40.0 * 40.0;
      final a2Out = (40.0 - 2.0 * t) * (40.0 - 2.0 * t);
      final vOut = (h / 3.0) * (a1Out + a2Out + Math.sqrt(a1Out * a2Out));
      final a1Hole = 10.0 * 10.0;
      final a2Hole = (10.0 + 2.0 * t) * (10.0 + 2.0 * t);
      final vHole = (h / 3.0) * (a1Hole + a2Hole + Math.sqrt(a1Hole * a2Hole));

      final holedDraftBp = Blueprint("test/drafted-extrude-holed", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("housing", "extrude", [
          "shape" => Text("rect"),
          "width" => Units.lengthMm(40.0),
          "height" => Units.lengthMm(40.0),
          "amount" => Units.lengthMm(h),
          "draft" => Number(10.0 * (Math.PI / 180.0), "angle"),
          "holes" => List([
            Record([
              "shape" => Text("rect"),
              "width" => Units.lengthMm(10.0),
              "height" => Units.lengthMm(10.0)
            ])
          ])
        ])
      ]), [], [], []);
      final occt = BlueprintCompiler.compile(holedDraftBp).unwrap();
      defer occt.close();
      final preview = BlueprintCompiler.compileFastPreviewMesh(holedDraftBp, 64).unwrap();
      check(preview.watertight && preview.triangleCount > 0, "Drafted holed Extrude Manifold watertight");
      near(occt.part.volume(), vOut - vHole, "Drafted holed Extrude OCCT analytical volume", 1e-3);
      near(preview.volume, occt.part.volume(), "Drafted holed Extrude Manifold vs OCCT (< 1e-4 rel)",
        occt.part.volume() * 1e-4);
    }

    // 3. OCCT Draft (60x40x20 box 5deg + FEATURE_TAG boss draft) + Manifold skip/strict
    {
      final t = 20.0 * Math.tan(5.0 * (Math.PI / 180.0));
      final expectedBoxVol = 20.0 * (60.0 * 40.0 - t * 100.0 + (4.0 / 3.0) * t * t);
      final draftBp = Blueprint("test/draft-box", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("blank", "box", [
          "x" => Units.lengthMm(60.0),
          "y" => Units.lengthMm(40.0),
          "z" => Units.lengthMm(20.0)
        ]),
        BlueprintFeature("taper", "draft", [
          "source" => Text("blank"),
          "angle" => Number(5.0 * (Math.PI / 180.0), "angle"),
          "pull" => List([Number(0.0, ""), Number(0.0, ""), Number(1.0, "")])
        ])
      ]), [], [], []);
      final occt = BlueprintCompiler.compile(draftBp).unwrap();
      defer occt.close();
      near(occt.part.volume(), expectedBoxVol, "Draft 60x40x20 box analytical volume", 1e-3);
      final preview = BlueprintCompiler.compileFastPreviewMesh(draftBp, 32).unwrap();
      check(preview.watertight && preview.skippedBrepOps == 0, "Draft runs in Manifold preview");
      near(preview.volume, expectedBoxVol, "Draft Manifold volume", 1e-3);
      check(BlueprintCompiler.compileFastPreviewMesh(draftBp, 32, true).isOk(),
        "strict Manifold preview accepts Draft");
    }

    // 4. `.part.hxon` mirror, drafted extrude, and all-wall draft lowering parity!
    {
      final hxonMirror =
        '
part "Mirrored Block" #mb01 {
  length_unit = "mm"
  block "Half" #h1 { x = 25mm y = 12mm z = 10mm align = ["min", "min", "min"] }
  mirror "Full" #m1 { source = #h1 normal = [1, 0, 0] offset = 0mm mode = "fuse" }
}
';
      final bpM = PartComponent.describe("test/hxon-mirror", hxonMirror).unwrap().build(Map()).unwrap();
      final occtM = BlueprintCompiler.compile(bpM).unwrap();
      defer occtM.close();
      check(occtM.document == null, "lowered .part.hxon mirror executes via native batch");
      final prevM = BlueprintCompiler.compileFastPreviewMesh(bpM, 32).unwrap();
      final legacyM = DocumentHxon.parse(hxonMirror).unwrap();
      defer legacyM.close();
      near(occtM.part.volume(), legacyM.result().volume(), "hxon mirror OCCT vs DocumentHxon volume", 1e-3);
      near(prevM.volume, legacyM.result().volume(), "hxon mirror Manifold vs DocumentHxon volume", 1e-3);

      final hxonDraftExt =
        '
part "Drafted Cup" #dc01 {
  length_unit = "mm"
  sketch "Base" #s1 { profile = "rectangle" width = 40mm height = 40mm }
  extrude "Taper" #e1 { source = #s1 amount = 20mm draft = 10deg }
}
';
      final bpDE = PartComponent.describe("test/hxon-draft-ext", hxonDraftExt).unwrap().build(Map()).unwrap();
      final occtDE = BlueprintCompiler.compile(bpDE).unwrap();
      defer occtDE.close();
      check(occtDE.document == null, "lowered .part.hxon drafted extrude executes via native batch");
      final prevDE = BlueprintCompiler.compileFastPreviewMesh(bpDE, 32).unwrap();
      near(prevDE.volume, occtDE.part.volume(), "hxon drafted extrude Manifold vs OCCT", occtDE.part.volume() * 1e-4);

      final hxonDraft =
        '
part "Drafted Housing" #dh01 {
  length_unit = "mm"
  block "Blank" #b1 { x = 60mm y = 40mm z = 20mm }
  draft "Taper" #d1 { source = #b1 pull = [0, 0, 1] offset = 0mm angle = 5deg }
}
';
      final bpD = PartComponent.describe("test/hxon-draft", hxonDraft).unwrap().build(Map()).unwrap();
      final occtD = BlueprintCompiler.compile(bpD).unwrap();
      defer occtD.close();
      check(occtD.document == null, "lowered .part.hxon all-wall draft executes via native batch");
      final t5 = 20.0 * Math.tan(5.0 * (Math.PI / 180.0));
      near(occtD.part.volume(), 20.0 * (60.0 * 40.0 - t5 * 100.0 + (4.0 / 3.0) * t5 * t5),
        "hxon all-wall draft OCCT analytical volume", 1e-3);

      // Verify examples/drafted-tray.part.hxon (single-wall named draft) still falls back cleanly to DocumentHxon.
      final traySource = Embed.text("../../examples/drafted-tray.part.hxon");
      check(FeatureGraphLowerer.tryLowerSource(traySource).unwrap() == null,
        "drafted-tray.part.hxon with named single-wall draft preserves DocumentHxon fallback");
    }

    checkNoHandleLeaks(before, "testMirrorAndDraftParity");
    println("Mirror & Draft / Tapered Extrude parity: PASS!");
  }

  /** Sketches on faces that earlier sketches made: each needs the solids before it, and a projected edge of one. */
  static final STAGED_SKETCHES = 'part "Staged" #p1 {
  length_unit = "mm"
  block "Base" #b1 { x = 60mm y = 40mm z = 10mm }
  constrained "Boss outline" #s1 {
    support = #b1
    face_axis = [0, 0, 1]
    point #1 { x = -10mm y = -8mm }
    point #2 { x = 9mm y = -8mm }
    point #3 { x = 10mm y = 7mm }
    point #4 { x = -10mm y = 8mm }
    line #11 { start = "1" end = "2" }
    line #12 { start = "2" end = "3" }
    line #13 { start = "3" end = "4" }
    line #14 { start = "4" end = "1" }
    fixed #21 { point = "1" }
    horizontal #22 { line = "11" }
    vertical #23 { line = "12" }
    horizontal #24 { line = "13" }
    vertical #25 { line = "14" }
    distance "Width" #31 { start = "1" end = "2" length = 20mm }
    distance "Depth" #32 { start = "1" end = "4" length = 16mm }
  }
  extrude "Boss" #e1 { source = #s1 target = #b1 operation = "fuse" amount = 8mm }
  constrained "Bore outline" #s2 {
    support = #e1
    face_axis = [0, 0, 1]
    point #41 { x = 1mm y = 0mm }
    circle #42 { center = "41" radius = 3mm }
    fixed #43 { point = "41" }
    radius "Bore radius" #44 { entity = "42" length = 4mm }
  }
  extrude "Bore" #e2 { source = #s2 target = #e1 operation = "pocket" amount = 5mm }
}
';

  /** A part with every kind of step the desktop and `BlueprintCompiler` have to name alike. */
  static final NAMED_STEPS = 'part "Named" #p1 {
  length_unit = "mm"
  block "Base" #b1 { x = 60mm y = 40mm z = 20mm }
  constrained "Pad outline" #s1 {
    support = #b1
    face_axis = [0, 0, 1]
    point #1 { x = -10mm y = -8mm }
    point #2 { x = 10mm y = -8mm }
    point #3 { x = 10mm y = 8mm }
    point #4 { x = -10mm y = 8mm }
    line #11 { start = "1" end = "2" }
    line #12 { start = "2" end = "3" }
    line #13 { start = "3" end = "4" }
    line #14 { start = "4" end = "1" }
    fixed #21 { point = "1" }
    horizontal #22 { line = "11" }
    vertical #23 { line = "12" }
    horizontal #24 { line = "13" }
    vertical #25 { line = "14" }
    distance "Width" #31 { start = "1" end = "2" length = 20mm }
    distance "Depth" #32 { start = "1" end = "4" length = 16mm }
  }
  extrude "Pad" #e1 { source = #s1 target = #b1 operation = "fuse" amount = 6mm }
  hole "Bore" #h1 { target = #e1 mode = "through-all" x = 0mm y = 0mm diameter = 6mm face_axis = [0, 0, 1] }
  fillet "Round" #f1 { source = #h1 radius = 1mm edge_position = "max" edge_axis = [0, 0, 1] expected_count = 5 }
  shell "Hollow" #sh1 { source = #f1 face_axis = [0, 0, -1] thickness = -0.8mm }
}
';

  /** Upward faces at two heights, so the outermost edges and faces are not all those that face up. */
  static final STEPPED_PICKS =
    'part "Stepped" #p1 {
  length_unit = "mm"
  block "Base" #b1 { x = 60mm y = 40mm z = 20mm }
  chamfer "Corner" #c1 { source = #b1 distance = 1mm edge_geometry = "line" edge_name = "E(hxon-b1:box.+x|hxon-b1:box.-y)" }
  block "Step" #b2 { x = 20mm y = 40mm z = 30mm }
  boolean "Join" #u1 { operation = "fuse" first = #c1 second = #b2 }
  fillet "Top" #f1 { source = #u1 radius = 2mm edge_parallel = [0, 1, 0] edge_position = "max" edge_axis = [0, 0, 1] expected_count = 2 }
}
';

  static function sortedNames(shape:Shape, kind:CadKit.ShapeKind):String {
    final names = shape.elementNames(kind).copy();
    names.sort((a, b) -> std.Comparison.compare(a, b));
    return names.join("\n");
  }

  static function sameSolid(actual:Shape, expected:Shape, label:String):Void {
    near(actual.volume(), expected.volume(), '$label volume', 1e-9 * expected.volume());
    for (kind in [CadKit.ShapeKind.Face, CadKit.ShapeKind.Edge]) {
      final a = sortedNames(actual, kind);
      final b = sortedNames(expected, kind);
      check(a == b, '$label element names:\n$a\n-- expected --\n$b');
    }
  }

  static function lowerNamed(source:String):FeatureGraphCheckpoints {
    final hxon = expectOk(DocumentHxonSchema.open(source, Units.metricMm()), "open the part");
    return FeatureGraphCheckpoints.lower(hxon.binding, {documentNames: true});
  }

  /** The document of `source` evaluated by its own features, without the FeatureGraph's checkpoints. */
  static function evaluatedAlone(source:String):DocumentHxon {
    final doc = expectOk(DocumentHxon.parse(source), "parse the part");
    for (i in 0...doc.document.featureCount()) doc.document.featureAt(i).dirty = true;
    doc.document.recompute();
    return doc;
  }

  /** Each face-attached sketch is solved on the solids lowered before it; no document is evaluated for them. */
  static function testStagedFaceSketches():Void {
    final before = CadKit.resourceCountsGetChecked();
    {
      final lowered = expectOk(FeatureGraphLowerer.tryLowerSourceForPreview(STAGED_SKETCHES), "lower the staged part");
      check(lowered != null, "a part with a sketch on a sketched boss lowers to a FeatureGraph");

      final stages = lowerNamed(STAGED_SKETCHES);
      defer stages.close();
      check(stages.graph != null, "the staged part lowers with the document's names");
      check(stages.solvedSketches.exists("s1") && stages.solvedSketches.exists("s2"), "both sketches are solved");
      _ = expectOk(stages.finish(), "run the staged part");
      final base = 60.0 * 40.0 * 10.0;
      final boss = base + 20.0 * 16.0 * 8.0;
      final bored = boss - Math.PI * 16.0 * 5.0;
      near(expectOk(stages.shape("b1"), "base").volume(), base, "base volume", 1e-6);
      near(expectOk(stages.shape("e1"), "boss").volume(), boss, "boss volume", 1e-6);
      near(expectOk(stages.shape("e2"), "bore").volume(), bored, "bore volume", 1e-6);

      final blueprint = expectOk(expectOk(PartComponent.describe("test/staged", STAGED_SKETCHES),
        "describe").build(Map()),
        "build");
      final compiled = expectOk(BlueprintCompiler.compile(blueprint), "compile the staged part");
      defer compiled.close();
      check(compiled.document == null, "the staged part compiles without a document");
      final alone = evaluatedAlone(STAGED_SKETCHES);
      defer alone.close();
      sameSolid(compiled.part.shape, alone.result(), "staged part");

      final preview = expectOk(BlueprintCompiler.compileFastPreviewMesh(blueprint, 128, true),
        "preview the staged part");
      near(preview.volume, bored, "preview volume", 0.005 * bored);

      // A cut goes out of the face its sketch is on, so this one only touches the solid.
      final missing = STAGED_SKETCHES.replace('"pocket"', '"cut"');
      final missed = lowerNamed(missing);
      defer missed.close();
      check(missed.graph != null && missed.finish().isErr(), "a cut that removes nothing is an error");
      check(DocumentHxon.parse(missing).isErr(), "the document refuses it too");
    }
    checkNoHandleLeaks(before, "testStagedFaceSketches");
  }

  /** `DocumentHxon`, its own feature evaluation and `BlueprintCompiler` agree on every step's solid and names. */
  static function testDocumentCheckpointNames():Void {
    final before = CadKit.resourceCountsGetChecked();
    {
      final checkpoints = lowerNamed(NAMED_STEPS);
      defer checkpoints.close();
      check(checkpoints.graph != null, "every named step lowers");
      _ = expectOk(checkpoints.finish(), "run the named steps");
      final doc = expectOk(DocumentHxon.parse(NAMED_STEPS), "parse the named steps");
      defer doc.close();
      final alone = evaluatedAlone(NAMED_STEPS);
      defer alone.close();
      for (id in ["b1", "e1", "h1", "f1", "sh1"]) {
        final own = alone.featureByBlockId(id)?.currentShape() ?? throw Exception('no solid for $id');
        final kept = doc.featureByBlockId(id)?.currentShape() ?? throw Exception('no checkpoint for $id');
        sameSolid(kept, own, 'document checkpoint $id');
        sameSolid(expectOk(checkpoints.shape(id), id), own, 'FeatureGraph checkpoint $id');
      }
      final blueprint = expectOk(expectOk(PartComponent.describe("test/named", NAMED_STEPS), "describe").build(Map()),
        "build");
      final compiled = expectOk(BlueprintCompiler.compile(blueprint), "compile the named steps");
      defer compiled.close();
      check(compiled.document == null, "the named steps compile through the FeatureGraph");
      sameSolid(compiled.part.shape, doc.result(), "compiled part");

      final picked = lowerNamed(STEPPED_PICKS);
      defer picked.close();
      check(picked.graph != null, "queried and named edges lower");
      final stepped = evaluatedAlone(STEPPED_PICKS);
      defer stepped.close();
      for (id in ["c1", "f1"]) {
        sameSolid(expectOk(picked.shape(id), id), stepped.featureByBlockId(id)?.currentShape()
          ?? throw Exception('no solid for $id'), 'stepped $id');
      }

      // A draft is named by the batch; the hole and the pad keep the document's names beside it.
      final finished =
        NAMED_STEPS.replace('shell "Hollow" #sh1 { source = #f1 face_axis = [0, 0, -1] thickness = -0.8mm }',
        'draft "Taper" #d1 { source = #f1 face_axis = [0, 1, 0] face_name = "hxon-b1:box.+y" pull = [0, 0, 1] offset = 0mm angle = 5deg }');
      final other =
        expectOk(BlueprintCompiler.compile(expectOk(expectOk(PartComponent.describe("test/tapered", finished),
        "describe").build(Map()), "build")), "compile the tapered part");
      defer other.close();
      final faces = other.part.shape.elementNames(CadKit.ShapeKind.Face);
      for (name in ["hxon-h1-tool:bore:cyl.side", "hxon-e1-tool:side(hxon-s1:e.11)"])
        check(faces.contains(name), 'a draft leaves $name: ${faces.join(" ; ")}');
    }
    checkNoHandleLeaks(before, "testDocumentCheckpointNames");
  }

  public static function run():Void {
    testDirectNativeBatchExecution();
    testErrorPathsZeroLeaks();
    testHxonPartLoweringEquivalence();
    testMultiFeatureBlueprintWithIntermediateAnchor();
    testAllMachinePartsBatchParity();
    testManifoldFastPreviewParity();
    testExtrudeAndRevolveOcctManifoldParity();
    testProfileShapesAndPatternsParity();
    testDatumPlaneAndAxisLoweringParity();
    testPrefixMeshInputAndPreparedGraph();
    testManifoldPreviewSessionDrag();
    testManifoldPreviewSessionBodies();
    testLoftAndSelectiveFinishesParity();
    testSweepAndShellParity();
    testMirrorAndDraftParity();
    testHelixAndRibParity();
    testCounterboreCountersinkAndThreadParity();
    testWave6SplitThroughAllAndBoltCircleParity();
    testWave7SketchPrimitivesAndSheetMetalParity();
    testConstrainedSketchOcctBatchConvergence();
    testPostMachinedImportOcctBatchConvergence();
    testStagedFaceSketches();
    testDocumentCheckpointNames();
  }

  /** Wave 4: Parametric Helix Sweep + Structural Rib (OCCT vs Manifold strict parity + .part.hxon). */
  static function testHelixAndRibParity():Void {
    final before = CadKit.resourceCountsGetChecked();

    // 1. Multi-turn coil spring, tapered conical helix, left-handed helix, arbitrary-axis helix
    {
      final springBp = Blueprint("test/helix-spring", "1.0.0", Blueprint.featuresBody([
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
      ]), [], [], []);
      final occt = expectOk(BlueprintCompiler.compile(springBp), "helix spring OCCT");
      defer occt.close();
      final preview = expectOk(BlueprintCompiler.compileFastPreviewMesh(springBp, 32, true),
        "helix spring Manifold strict");
      check(preview.watertight && preview.skippedBrepOps == 0 && preview.triangleCount > 0,
        "helix spring Manifold watertight");
      near(preview.volume, occt.part.volume(), "helix spring OCCT vs Manifold volume", occt.part.volume() * 1e-2);
      final ob = occt.part.shape.bounds();
      near(ob.get_min().get_x(), -17.0, "helix spring min X", 0.25);
      near(ob.get_max().get_x(), 17.0, "helix spring max X", 0.25);
      near(preview.bounds.get_max().get_z(), ob.get_max().get_z(), "helix spring max Z parity", 0.15);

      // Tapered left-handed arbitrary-axis helix
      final taperedBp = Blueprint("test/helix-tapered", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("cone", "helix", [
          "radius" => Units.lengthMm(18.0),
          "endRadius" => Units.lengthMm(8.0),
          "height" => Units.lengthMm(24.0),
          "turns" => Number(2.0, ""),
          "axis" => List([Number(1.0, ""), Number(0.0, ""), Number(0.0, "")]),
          "leftHanded" => Boolean(true),
          "profile" => Record([
            "shape" => Text("rect"),
            "width" => Units.lengthMm(3.0),
            "height" => Units.lengthMm(3.0)
          ]),
          "segmentsPerTurn" => Number(24.0, "")
        ])
      ]), [], [], []);
      final occtT = expectOk(BlueprintCompiler.compile(taperedBp), "tapered helix OCCT");
      defer occtT.close();
      final prevT = expectOk(BlueprintCompiler.compileFastPreviewMesh(taperedBp, 32, true),
        "tapered helix Manifold strict");
      check(prevT.watertight && prevT.skippedBrepOps == 0, "tapered helix watertight");
      near(prevT.volume, occtT.part.volume(), "tapered helix OCCT vs Manifold volume", occtT.part.volume() * 1.5e-2);

      // Subtracted helical thread groove on cylinder
      final threadBp = Blueprint("test/helix-thread", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("shaft", "cylinder", [
          "radius" => Units.lengthMm(12.0),
          "from" => Units.lengthMm(-3.0),
          "to" => Units.lengthMm(23.0)
        ]),
        BlueprintFeature("groove", "helix", [
          "target" => Text("shaft"),
          "boolean" => Text("subtract"),
          "radius" => Units.lengthMm(12.0),
          "turns" => Number(2.0, ""),
          "pitch" => Units.lengthMm(10.0),
          "profile" => Record([
            "shape" => Text("rect"),
            "width" => Units.lengthMm(3.0),
            "height" => Units.lengthMm(3.0)
          ]),
          "segmentsPerTurn" => Number(24.0, "")
        ])
      ]), [], [], []);
      final occtTh = expectOk(BlueprintCompiler.compile(threadBp), "threaded shaft OCCT");
      defer occtTh.close();
      final prevTh = expectOk(BlueprintCompiler.compileFastPreviewMesh(threadBp, 64, true),
        "threaded shaft Manifold strict");
      check(prevTh.watertight && prevTh.skippedBrepOps == 0, "threaded shaft watertight");
      near(prevTh.volume, occtTh.part.volume(), "threaded shaft OCCT vs Manifold volume",
        occtTh.part.volume() * 1.5e-2);
    }

    // 2. Structural Rib: closed triangular gusset (midplane & one-sided) + open-path straight & L-web with draft
    {
      final gussetBp = Blueprint("test/rib-gusset", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("base", "box", [
          "x" => Units.lengthMm(40.0),
          "y" => Units.lengthMm(30.0),
          "z" => Units.lengthMm(5.0),
          "align" => List([Text("min"), Text("centre"), Text("max")])
        ]),
        BlueprintFeature("wall", "box", [
          "x" => Units.lengthMm(5.0),
          "y" => Units.lengthMm(30.0),
          "z" => Units.lengthMm(45.0),
          "oz" => Units.lengthMm(-5.0),
          "align" => List([Text("max"), Text("centre"), Text("min")])
        ]),
        BlueprintFeature("bracket", "fuse", ["first" => Text("base"), "second" => Text("wall")]),
        BlueprintFeature("gusset", "rib", [
          "target" => Text("bracket"),
          "plane" => Text("XZ"),
          "points" => List([
            List([Number(0.0, "length"), Number(0.0, "length")]),
            List([Number(30.0, "length"), Number(0.0, "length")]),
            List([Number(0.0, "length"), Number(30.0, "length")])
          ]),
          "thickness" => Units.lengthMm(6.0)
        ])
      ]), [], [], []);
      final occtG = expectOk(BlueprintCompiler.compile(gussetBp), "gusset rib OCCT");
      defer occtG.close();
      final prevG = expectOk(BlueprintCompiler.compileFastPreviewMesh(gussetBp, 32, true),
        "gusset rib Manifold strict");
      final expectedG = 40.0 * 30.0 * 5.0 + 5.0 * 30.0 * 45.0 + 0.5 * 30.0 * 30.0 * 6.0;
      check(prevG.watertight && prevG.skippedBrepOps == 0, "gusset rib watertight");
      near(occtG.part.volume(), expectedG, "gusset rib OCCT analytical volume", 1e-3);
      near(prevG.volume, occtG.part.volume(), "gusset rib OCCT vs Manifold parity", occtG.part.volume() * 1e-4);

      // Open-path L-web rib with 3 deg draft fused to base plate
      final webBp = Blueprint("test/rib-lweb-draft", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("plate", "box", [
          "x" => Units.lengthMm(60.0),
          "y" => Units.lengthMm(50.0),
          "z" => Units.lengthMm(5.0),
          "ox" => Units.lengthMm(20.0),
          "oy" => Units.lengthMm(15.0),
          "align" => List([Text("centre"), Text("centre"), Text("max")])
        ]),
        BlueprintFeature("web", "rib", [
          "target" => Text("plate"),
          "path" => List([
            List([Number(0.0, "length"), Number(0.0, "length")]),
            List([Number(30.0, "length"), Number(0.0, "length")]),
            List([Number(30.0, "length"), Number(25.0, "length")])
          ]),
          "thickness" => Units.lengthMm(4.0),
          "depth" => Units.lengthMm(12.0),
          "draft" => Number(3.0 * (Math.PI / 180.0), "angle")
        ])
      ]), [], [], []);
      final occtW = expectOk(BlueprintCompiler.compile(webBp), "drafted L-web rib OCCT");
      defer occtW.close();
      final prevW = expectOk(BlueprintCompiler.compileFastPreviewMesh(webBp, 32, true),
        "drafted L-web rib Manifold strict");
      check(prevW.watertight && prevW.skippedBrepOps == 0, "drafted L-web rib watertight");
      near(prevW.volume, occtW.part.volume(), "drafted L-web rib OCCT vs Manifold parity", occtW.part.volume() * 1e-3);
    }

    // 3. Schema-valid `.part.hxon` helix & rib via PartComponent.describe -> BlueprintCompiler (OCCT & Manifold) AND DocumentHxon.parse parity!
    {
      final hxonCases:Array<{id:String, source:String, maxRelErr:Float}> = [
        {
          id: "test/hxon-helix-spring",
          source: 'part "Helical Spring" #hs01 {
  length_unit = "mm"
  helix "Spring" #h1 {
    radius = 14mm
    turns = 2.5
    pitch = 8mm
    wire_radius = 1.8mm
    segments_per_turn = 24
  }
}
',
          maxRelErr: 1e-2
        },
        {
          id: "test/hxon-helix-tapered",
          source: 'part "Tapered Coil" #tc01 {
  length_unit = "mm"
  sketch "Section" #sk1 { profile = "rectangle" width = 3mm height = 2.5mm }
  helix "Cone" #h1 {
    profile = #sk1
    radius = 18mm
    end_radius = 9mm
    height = 24mm
    turns = 2
    axis = [1, 0, 0]
    left_handed = true
    segments_per_turn = 24
  }
}
',
          maxRelErr: 1e-2
        },
        {
          id: "test/hxon-rib-gusset",
          source: 'part "Gusset Bracket" #gb01 {
  length_unit = "mm"
  block "Base" #b1 { x = 40mm y = 30mm z = 5mm align = ["min", "centre", "max"] }
  block "Wall" #w1 { x = 5mm y = 30mm z = 45mm align = ["max", "centre", "min"] }
  boolean "Bracket" #br1 { operation = "fuse" first = #b1 second = #w1 }
  profile "Tri" #pr1 {
    plane = "XZ"
    vertex "v0" { u = 0mm v = 0mm }
    vertex "v1" { u = 28mm v = 0mm }
    vertex "v2" { u = 0mm v = 28mm }
  }
  rib "Gusset" #r1 {
    target = #br1
    profile = #pr1
    thickness = 6mm
    side = "midplane"
  }
}
',
          maxRelErr: 1e-3
        },
        {
          id: "test/hxon-rib-web",
          source: 'part "Ribbed Housing Floor" #rhf01 {
  length_unit = "mm"
  block "Floor" #f1 { x = 80mm y = 60mm z = 5mm align = ["centre", "centre", "max"] }
  constrained "WebSpine" #ws1 {
    open_path = true
    plane = "XY"
    point #p0 { x = -30mm y = 0mm }
    point #p1 { x = 15mm y = 0mm }
    point #p2 { x = 15mm y = 20mm }
    line #l0 { start = "p0" end = "p1" }
    line #l1 { start = "p1" end = "p2" }
  }
  rib "Stiffener" #r1 {
    target = #f1
    path = #ws1
    thickness = 4mm
    depth = 12mm
    draft = 2deg
  }
}
',
          maxRelErr: 1e-3
        },
        {
          id: "test/hxon-helix-wire-dia-clamped",
          source: 'part "Wire Diameter Coil" #wd01 {
  length_unit = "mm"
  helix "Spring" #h1 {
    radius = 12mm
    height = 18mm
    pitch = 9mm
    wire_diameter = 3.2mm
    segments_per_turn = 4
  }
}
',
          maxRelErr: 1e-2
        },
        {
          id: "test/hxon-rib-gusset-reversed-side",
          source: 'part "Reversed Gusset" #rg01 {
  length_unit = "mm"
  block "Base" #b1 { x = 40mm y = 30mm z = 5mm align = ["min", "centre", "max"] }
  profile "Tri" #pr1 {
    plane = "XZ"
    vertex "v0" { u = 0mm v = 0mm }
    vertex "v1" { u = 24mm v = 0mm }
    vertex "v2" { u = 0mm v = 24mm }
  }
  rib "Gusset" #r1 {
    target = #b1
    profile = #pr1
    thickness = 5mm
    side = "left"
    reversed = true
  }
}
',
          maxRelErr: 1e-3
        }
      ];

      for (tc in hxonCases) {
        final desc = expectOk(PartComponent.describe(tc.id, tc.source), '${tc.id} PartComponent.describe');
        final bp = expectOk(desc.build(Map()), '${tc.id} build');
        final occt = expectOk(BlueprintCompiler.compile(bp), '${tc.id} BlueprintCompiler.compile OCCT');
        defer occt.close();
        check(occt.document == null, '${tc.id} lowered .part.hxon executes via native batch');
        final prev = expectOk(BlueprintCompiler.compileFastPreviewMesh(bp, 32, true),
          '${tc.id} Manifold fast-preview strict');
        check(prev.watertight && prev.skippedBrepOps == 0, '${tc.id} Manifold watertight');
        final docHxon = expectOk(DocumentHxon.parse(tc.source), '${tc.id} DocumentHxon.parse');
        defer docHxon.close();
        final docVol = docHxon.result().volume();
        final occtVol = occt.part.volume();
        near(docVol, occtVol, '${tc.id} DocumentHxon vs BlueprintCompiler OCCT volume', occtVol * tc.maxRelErr);
        near(prev.volume, occtVol, '${tc.id} Manifold vs OCCT volume', occtVol * tc.maxRelErr);
        near(prev.volume, docVol, '${tc.id} Manifold vs DocumentHxon volume', docVol * tc.maxRelErr);
        final db = docHxon.result().bounds();
        final ob = occt.part.shape.bounds();
        near(db.get_min().get_x(), ob.get_min().get_x(), '${tc.id} min X parity', 0.1);
        near(db.get_max().get_x(), ob.get_max().get_x(), '${tc.id} max X parity', 0.1);
        near(db.get_min().get_y(), ob.get_min().get_y(), '${tc.id} min Y parity', 0.1);
        near(db.get_max().get_y(), ob.get_max().get_y(), '${tc.id} max Y parity', 0.1);
        near(db.get_min().get_z(), ob.get_min().get_z(), '${tc.id} min Z parity', 0.1);
        near(db.get_max().get_z(), ob.get_max().get_z(), '${tc.id} max Z parity', 0.1);
      }
    }

    checkNoHandleLeaks(before, "testHelixAndRibParity");
  }

  /** Wave 5: Counterbore / Countersink Hole + Physical & Cosmetic Parametric Thread OCCT vs Manifold parity. */
  static function testCounterboreCountersinkAndThreadParity():Void {
    final before = CadKit.resourceCountsGetChecked();
    final cases:Array<{id:String, source:String, maxRelErr:Float}> = [
      {
        id: "test/wave5-cbore-csink-plate",
        source: 'part "Recessed Plate" #rp1 {\n'
          + '  length_unit = "mm"\n'
          + '  block "Base" #b1 { x = 60mm y = 40mm z = 16mm }\n'
          + '  hole "CBore" #h1 { target = #b1 mode = "through-all" x = -15mm y = 0mm diameter = 6mm counterbore_diameter = 12mm counterbore_depth = 5mm }\n'
          + '  hole "CSink" #h2 { target = #h1 mode = "through-all" x = 15mm y = 0mm diameter = 6mm countersink_diameter = 14mm countersink_angle = 82deg }\n'
          + '}\n',
        maxRelErr: 0.005
      },
      {
        id: "test/wave5-m8-ext-thread",
        source: 'part "M8 Bolt" #m8b {\n'
          + '  length_unit = "mm"\n'
          + '  cylinder "Shaft" #s1 { radius = 4mm from = 0mm to = 7.5mm }\n'
          + '  thread "M8" #t1 { target = #s1 major_diameter = 8mm pitch = 1.25mm length = 7.5mm segments_per_turn = 24 }\n'
          + '}\n',
        maxRelErr: 0.01
      },
      {
        id: "test/wave5-m8-int-thread",
        source: 'part "M8 Nut" #m8n {\n'
          + '  length_unit = "mm"\n'
          + '  block "Nut" #n1 { x = 20mm y = 20mm z = 7.5mm }\n'
          + '  hole "TapDrill" #h1 { target = #n1 mode = "through-all" x = 0mm y = 0mm diameter = 6.646835mm }\n'
          + '  thread "M8Int" #t1 { target = #h1 major_diameter = 8mm pitch = 1.25mm length = 7.5mm side = "internal" segments_per_turn = 24 }\n'
          + '}\n',
        maxRelErr: 0.01
      },
      {
        id: "test/wave5-m8-cosmetic-thread",
        source: 'part "Cosmetic M8" #m8c {\n'
          + '  length_unit = "mm"\n'
          + '  cylinder "Shaft" #s1 { radius = 4mm from = 0mm to = 10mm }\n'
          + '  thread "M8" #t1 { target = #s1 nominal_diameter = 8mm pitch = 1.25mm length = 10mm cosmetic = true }\n'
          + '}\n',
        maxRelErr: 0.005
      }
    ];

    for (tc in cases) {
      final desc = expectOk(PartComponent.describe(tc.id, tc.source), '${tc.id} PartComponent.describe');
      final bp = expectOk(desc.build(Map()), '${tc.id} build');
      final occt = expectOk(BlueprintCompiler.compile(bp), '${tc.id} BlueprintCompiler.compile OCCT');
      defer occt.close();
      check(occt.document == null, '${tc.id} lowered .part.hxon executes via native batch');
      final prev = expectOk(BlueprintCompiler.compileFastPreviewMesh(bp, 64, true),
        '${tc.id} Manifold fast-preview strict');
      check(prev.watertight && prev.skippedBrepOps == 0, '${tc.id} Manifold watertight');
      final docHxon = expectOk(DocumentHxon.parse(tc.source), '${tc.id} DocumentHxon.parse');
      defer docHxon.close();
      final docVol = docHxon.result().volume();
      final occtVol = occt.part.volume();
      near(docVol, occtVol, '${tc.id} DocumentHxon vs BlueprintCompiler OCCT volume', occtVol * tc.maxRelErr);
      near(prev.volume, occtVol, '${tc.id} Manifold vs OCCT volume', occtVol * tc.maxRelErr);
      near(prev.volume, docVol, '${tc.id} Manifold vs DocumentHxon volume', docVol * tc.maxRelErr);
    }

    checkNoHandleLeaks(before, "testCounterboreCountersinkAndThreadParity");
    println("Wave 5 Counterbore/Countersink & Parametric Thread parity: PASS!");
  }

  /** Wave 6: Split/Trim by Datum Plane + through_all End Conditions + Bolt-Circle Hole Pattern parity. */
  static function testWave6SplitThroughAllAndBoltCircleParity():Void {
    final before = CadKit.resourceCountsGetChecked();
    final cases:Array<{id:String, source:String, maxRelErr:Float}> = [
      {
        id: "test/wave6-split-datum-plane",
        source: 'part "Split Datum" #w6sd {\n'
          + '  length_unit = "mm"\n'
          + '  datumPlane "TrimPlane" #dp1 { base = "XY" offset = 7mm }\n'
          + '  block "Base" #b1 { x = 40mm y = 30mm z = 20mm }\n'
          + '  split "KeepTop" #s1 { plane = #dp1 keep = "positive" }\n'
          + '}\n',
        maxRelErr: 0.002
      },
      {
        id: "test/wave6-split-oblique-neg",
        source: 'part "Split Oblique" #w6so {\n'
          + '  length_unit = "mm"\n'
          + '  block "Base" #b1 { x = 40mm y = 30mm z = 20mm }\n'
          + '  split "Bevel" #s1 { origin = [0, 0, 10] normal = [1, 0, 1] keep = "negative" }\n'
          + '}\n',
        maxRelErr: 0.002
      },
      {
        id: "test/wave6-extrude-cut-through-all",
        source: 'part "Through Cut" #w6ec {\n'
          + '  length_unit = "mm"\n'
          + '  block "Base" #b1 { x = 60mm y = 40mm z = 22mm }\n'
          + '  sketch "Slot" #sk1 { profile = "slot" width = 24mm height = 10mm plane = "XY" z = 11mm }\n'
          + '  extrude "CutSlot" #e1 { source = #sk1 target = #b1 mode = "cut" through_all = true symmetric = true }\n'
          + '}\n',
        maxRelErr: 0.005
      },
      {
        id: "test/wave6-bolt-circle-flange-split",
        source: 'part "Mounting Flange" #w6mf {\n'
          + '  length_unit = "mm"\n'
          + '  cylinder "Disc" #c1 { radius = 40mm from = 0mm to = 12mm }\n'
          + '  hole "CenterBore" #h0 { target = #c1 diameter = 20mm through_all = true }\n'
          + '  hole "BoltCircle" #h1 { target = #h0 diameter = 6mm counterbore_diameter = 11mm counterbore_depth = 4mm through_all = true bolt_circle_diameter = 56mm count = 6 start_angle = 0deg span_angle = 360deg }\n'
          + '  split "HalfTrim" #s1 { origin = [0, 0, 0] normal = [0, 1, 0] keep = "positive" }\n'
          + '}\n',
        maxRelErr: 0.005
      },
      {
        id: "test/wave6-partial-bolt-circle-csink",
        source: 'part "Partial Bolt Plate" #w6pb {\n'
          + '  length_unit = "mm"\n'
          + '  block "Plate" #b1 { x = 80mm y = 80mm z = 14mm }\n'
          + '  hole "ArcBolts" #h1 { target = #b1 diameter = 5mm countersink_diameter = 10mm countersink_angle = 90deg through_all = true bolt_circle_radius = 25mm count = 4 start_angle = 15deg span_angle = 180deg }\n'
          + '}\n',
        maxRelErr: 0.005
      }
    ];

    for (tc in cases) {
      final desc = expectOk(PartComponent.describe(tc.id, tc.source), '${tc.id} PartComponent.describe');
      final bp = expectOk(desc.build(Map()), '${tc.id} build');
      final occt = expectOk(BlueprintCompiler.compile(bp), '${tc.id} BlueprintCompiler.compile OCCT');
      defer occt.close();
      check(occt.document == null, '${tc.id} lowered .part.hxon executes via native batch');
      final prev = expectOk(BlueprintCompiler.compileFastPreviewMesh(bp, 64, true),
        '${tc.id} Manifold fast-preview strict');
      check(prev.watertight && prev.skippedBrepOps == 0, '${tc.id} Manifold watertight');
      final docHxon = expectOk(DocumentHxon.parse(tc.source), '${tc.id} DocumentHxon.parse');
      defer docHxon.close();
      final docVol = docHxon.result().volume();
      final occtVol = occt.part.volume();
      near(docVol, occtVol, '${tc.id} DocumentHxon vs BlueprintCompiler OCCT volume', occtVol * tc.maxRelErr);
      near(prev.volume, occtVol, '${tc.id} Manifold vs OCCT volume', occtVol * tc.maxRelErr);
      near(prev.volume, docVol, '${tc.id} Manifold vs DocumentHxon volume', docVol * tc.maxRelErr);
      final db = docHxon.result().bounds();
      final ob = occt.part.shape.bounds();
      final mb = prev.bounds;
      near(mb.get_min().get_x(), ob.get_min().get_x(), '${tc.id} Manifold vs OCCT minX', 0.05);
      near(mb.get_max().get_x(), ob.get_max().get_x(), '${tc.id} Manifold vs OCCT maxX', 0.05);
      near(mb.get_min().get_y(), ob.get_min().get_y(), '${tc.id} Manifold vs OCCT minY', 0.05);
      near(mb.get_max().get_y(), ob.get_max().get_y(), '${tc.id} Manifold vs OCCT maxY', 0.05);
      near(mb.get_min().get_z(), ob.get_min().get_z(), '${tc.id} Manifold vs OCCT minZ', 0.05);
      near(mb.get_max().get_z(), ob.get_max().get_z(), '${tc.id} Manifold vs OCCT maxZ', 0.05);
      near(db.get_min().get_z(), ob.get_min().get_z(), '${tc.id} DocHxon vs OCCT minZ', 0.05);
      near(db.get_max().get_z(), ob.get_max().get_z(), '${tc.id} DocHxon vs OCCT maxZ', 0.05);
    }

    checkNoHandleLeaks(before, "testWave6SplitThroughAllAndBoltCircleParity");
    println("Wave 6 Split/through_all/Bolt-Circle parity: PASS!");
  }

  /** Wave 7: Sketch primitives (`slot`, `polygon`, `ellipse` + cutouts) & Sheet-Metal 3-way parity + Flat Pattern. */
  static function testWave7SketchPrimitivesAndSheetMetalParity():Void {
    final before = CadKit.resourceCountsGetChecked();
    {
      // 1. Sketch primitives 3-way parity (DocumentHxon analytical OCCT vs BlueprintCompiler OCCT batch vs Manifold strict)
      final sketchCases:Array<{id:String, source:String, analyticVol:Float, maxRelErr:Float}> = [
        {
          id: "test/wave7-plate-hex-slot-ellipse-cutouts",
          source: 'part "Multi Cutout Plate" #w7mcp {\n'
            + '  length_unit = "mm"\n'
            + '  sketch "Plate" #s1 {\n'
            + '    profile = "rectangle"\n'
            + '    width = 120mm\n'
            + '    height = 60mm\n'
            + '    plane = "XY"\n'
            + '    cutout "HexPocket" #c1 { profile = "polygon" sides = 6 across_flats = 16mm x = 0mm y = 0mm }\n'
            + '    cutout "AdjustSlot" #c2 { profile = "slot" length = 24mm width = 8mm x = -38mm y = 0mm angle = 90deg }\n'
            + '    cutout "OvalCut" #c3 { profile = "ellipse" rx = 12mm ry = 7mm x = 38mm y = 0mm angle = 15deg }\n'
            + '  }\n'
            + '  extrude "Body" #e1 { source = #s1 amount = 8mm }\n'
            + '}\n',
          analyticVol: (120.0 * 60.0 - (Math.sqrt(3.0) * 0.5) * 16.0 * 16.0
            - (Math.PI * 16.0 + 16.0 * 8.0) - Math.PI * 12.0 * 7.0) * 8.0,
          maxRelErr: 0.005
        },
        {
          id: "test/wave7-endpoint-slot-and-through-all-cut",
          source: 'part "Slot Bracket" #w7sb {\n'
            + '  length_unit = "mm"\n'
            + '  sketch "Boss" #s1 { profile = "slot" x1 = -25mm y1 = -10mm x2 = 25mm y2 = 10mm width = 20mm plane = "XY" }\n'
            + '  extrude "Base" #e1 { source = #s1 amount = 10mm }\n'
            + '  sketch "MountSlot" #s2 { profile = "slot" length = 24mm width = 8mm center_to_center = true angle = 21.8014095deg plane = "XY" }\n'
            + '  extrude "CutSlot" #e2 { source = #s2 target = #e1 operation = "cut" through_all = true }\n'
            + '}\n',
          analyticVol: ((Math.PI * 100.0 + Math.sqrt(2900.0) * 20.0) - (Math.PI * 16.0 + 24.0 * 8.0)) * 10.0,
          maxRelErr: 0.005
        },
        {
          id: "test/wave7-polygon-inscribed-and-ellipse-boss",
          source: 'part "Octagon Ellipse" #w7oe {\n'
            + '  length_unit = "mm"\n'
            + '  sketch "Oct" #s1 { profile = "polygon" sides = 8 radius = 15mm inscribed = true plane = "XY" }\n'
            + '  extrude "Base" #e1 { source = #s1 amount = 6mm }\n'
            + '  sketch "Oval" #s2 { profile = "ellipse" major_radius = 12mm minor_radius = 7mm angle = 30deg plane = "XY" z = 6mm }\n'
            + '  extrude "Boss" #e2 { source = #s2 target = #e1 operation = "fuse" amount = 10mm }\n'
            + '}\n',
          analyticVol: (8.0 * 15.0 * 15.0 * Math.tan(Math.PI / 8.0)) * 6.0 + (Math.PI * 12.0 * 7.0) * 10.0,
          maxRelErr: 0.005
        }
      ];

      for (tc in sketchCases) {
        final desc = expectOk(PartComponent.describe(tc.id, tc.source), '${tc.id} PartComponent.describe');
        final bp = expectOk(desc.build(Map()), '${tc.id} build');
        final occt = expectOk(BlueprintCompiler.compile(bp), '${tc.id} BlueprintCompiler.compile OCCT');
        defer occt.close();
        check(occt.document == null, '${tc.id} lowered .part.hxon executes via native batch');
        final prev = expectOk(BlueprintCompiler.compileFastPreviewMesh(bp, 64, true),
          '${tc.id} Manifold fast-preview strict');
        check(prev.watertight && prev.skippedBrepOps == 0, '${tc.id} Manifold watertight');
        final docHxon = expectOk(DocumentHxon.parse(tc.source), '${tc.id} DocumentHxon.parse');
        defer docHxon.close();
        final docVol = docHxon.result().volume();
        final occtVol = occt.part.volume();
        near(docVol, tc.analyticVol, '${tc.id} DocumentHxon vs analytic volume', tc.analyticVol * tc.maxRelErr);
        near(docVol, occtVol, '${tc.id} DocumentHxon vs BlueprintCompiler OCCT volume', occtVol * tc.maxRelErr);
        near(prev.volume, occtVol, '${tc.id} Manifold vs OCCT volume', occtVol * tc.maxRelErr);
        near(prev.volume, docVol, '${tc.id} Manifold vs DocumentHxon volume', docVol * tc.maxRelErr);
        final ob = occt.part.shape.bounds();
        final mb = prev.bounds;
        near(mb.get_min().get_x(), ob.get_min().get_x(), '${tc.id} Manifold vs OCCT minX', 0.1);
        near(mb.get_max().get_x(), ob.get_max().get_x(), '${tc.id} Manifold vs OCCT maxX', 0.1);
        near(mb.get_min().get_y(), ob.get_min().get_y(), '${tc.id} Manifold vs OCCT minY', 0.1);
        near(mb.get_max().get_y(), ob.get_max().get_y(), '${tc.id} Manifold vs OCCT maxY', 0.1);
        near(mb.get_min().get_z(), ob.get_min().get_z(), '${tc.id} Manifold vs OCCT minZ', 0.05);
        near(mb.get_max().get_z(), ob.get_max().get_z(), '${tc.id} Manifold vs OCCT maxZ', 0.05);
      }

      // 2. Sheet-metal U-bracket (sheetBase + 2x 90deg sheetFlange + slot sheetCut + through hole)
      //    Full 3-way parity: SheetHxon (OCCT SheetSolid) vs BlueprintCompiler OCCT batch vs Manifold strict
      //    + FlatPattern unfolded blank dimensions & SVG/DXF export layers (`OUTLINE`, `BEND_UP`, `BEND_DOWN`, `CUTOUTS`)!
      final uBracketSource = 'part "Sheet U-Bracket" #w7ub {\n'
        + '  length_unit = "mm"\n'
        + '  output = "h1"\n'
        + '  sketch "BaseRect" #sb { profile = "rectangle" width = 100mm height = 60mm plane = "XY" }\n'
        + '  sheetBase "BasePlate" #sh1 { source = #sb material = "steel.mild" thickness = 2mm k_factor = 0.4 }\n'
        + '  sheetFlange "LeftFlange" #fl1 { source = #sh1 wall = 1 edge_id = "left" length = 30mm angle = 90deg radius = 2mm }\n'
        + '  sheetFlange "RightFlange" #fl2 { source = #fl1 wall = 1 edge_id = "right" length = 30mm angle = 90deg radius = 2mm }\n'
        + '  sketch "CenterSlot" #ss { profile = "slot" length = 26mm width = 8mm plane = "XY" }\n'
        + '  sheetCut "SlotCut" #sc1 { source = #fl2 profile = #ss wall = 1 }\n'
        + '  hole "MountHole" #h1 { target = #sc1 diameter = 6mm x = 30mm y = 0mm face_axis = [0, 0, -1] face_position = "max" through_all = true }\n'
        + '}\n';
      final uExpectedVol = (100.0 * 60.0 + 2.0 * 30.0 * 60.0) * 2.0
        + 2.0 * (Math.PI * 0.5) * 0.5 * (4.0 * 4.0 - 2.0 * 2.0) * 60.0
        - ((Math.PI * 16.0 + 18.0 * 8.0) + Math.PI * 9.0) * 2.0;

      final uDesc = expectOk(PartComponent.describe("test/wave7-sheet-u-bracket", uBracketSource),
        "sheet U-bracket describe");
      final uBp = expectOk(uDesc.build(Map()), "sheet U-bracket build");
      final uOcctBatch = expectOk(BlueprintCompiler.compile(uBp), "sheet U-bracket OCCT batch");
      defer uOcctBatch.close();
      check(uOcctBatch.document == null, "sheet U-bracket lowered via native FeatureGraph batch");
      final uManifold = expectOk(BlueprintCompiler.compileFastPreviewMesh(uBp, 64, true),
        "sheet U-bracket Manifold strict");
      check(uManifold.watertight && uManifold.skippedBrepOps == 0, "sheet U-bracket Manifold watertight");

      final uSheetDoc = expectOk(SheetHxon.parse(uBracketSource), "sheet U-bracket SheetHxon.parse");
      defer uSheetDoc.close();
      final uSheetVol = uSheetDoc.result().volume();
      final uBatchVol = uOcctBatch.part.volume();
      near(uSheetVol, uExpectedVol, "sheet U-bracket SheetHxon vs analytic volume", uExpectedVol * 0.005);
      near(uBatchVol, uSheetVol, "sheet U-bracket OCCT batch vs SheetHxon volume", uSheetVol * 0.005);
      near(uManifold.volume, uSheetVol, "sheet U-bracket Manifold vs SheetHxon volume", uSheetVol * 0.01);

      final usb = uSheetDoc.result().bounds();
      final umb = uManifold.bounds;
      near(umb.get_min().get_x(), usb.get_min().get_x(), "sheet U-bracket minX", 0.2);
      near(umb.get_max().get_x(), usb.get_max().get_x(), "sheet U-bracket maxX", 0.2);
      near(umb.get_min().get_y(), usb.get_min().get_y(), "sheet U-bracket minY", 0.2);
      near(umb.get_max().get_y(), usb.get_max().get_y(), "sheet U-bracket maxY", 0.2);
      near(umb.get_min().get_z(), usb.get_min().get_z(), "sheet U-bracket minZ", 0.2);
      near(umb.get_max().get_z(), usb.get_max().get_z(), "sheet U-bracket maxZ", 0.2);
      near(umb.get_min().get_x(), -54.0, "sheet U-bracket exact minX -54", 0.2);
      near(umb.get_max().get_x(), 54.0, "sheet U-bracket exact maxX +54", 0.2);
      near(umb.get_max().get_z(), 32.0, "sheet U-bracket exact maxZ +32", 0.2);

      // Flat pattern check: exact unfolded blank width = 100 + 2 * (30 + (pi/2)*(2 + 0.4*2)) = 168.796459... mm
      final uFlat = SheetHxon.flatPattern(uSheetDoc) ?? throw Exception("Missing U-bracket flat pattern");
      check(uFlat.bends().length == 2, 'expected 2 U-bracket bends, got ${uFlat.bends().length}');
      check(uFlat.regions().length == 1 && uFlat.regions()[0].loops().length == 3,
        'expected 1 blank region with outer + 2 cutouts (slot + hole), got ${uFlat.regions()[0].loops().length} loops');
      final uFlatBounds = uFlat.bounds();
      final expectedFlatWidth = 100.0 + 2.0 * (30.0 + (Math.PI * 0.5) * (2.0 + 0.4 * 2.0));
      near(uFlatBounds.maxX - uFlatBounds.minX, expectedFlatWidth, "U-bracket unfolded blank width", 1e-4);
      near(uFlatBounds.maxY - uFlatBounds.minY, 60.0, "U-bracket unfolded blank height", 1e-4);
      final uSvg = SheetHxon.exportFlat(uSheetDoc, true);
      check(uSvg.contains('id="OUTLINE"') && uSvg.contains('id="BEND_UP"') && uSvg.contains('id="BEND_DOWN"')
        && uSvg.contains('id="CUTOUTS"'),
        "U-bracket flat SVG exports OUTLINE, BEND_UP, BEND_DOWN, and CUTOUTS layers");
      final uDxf = SheetHxon.exportFlat(uSheetDoc, false);
      check(uDxf.contains("OUTLINE") && uDxf.contains("BEND_UP") && uDxf.contains("CUTOUTS"),
        "U-bracket flat DXF exports OUTLINE, BEND_UP, and CUTOUTS layers");

      // 3. Sheet-metal Z-bracket (+90deg UP & -90deg DOWN flanges with material-inside + outer-sharp + relief)
      final zBracketSource = 'part "Sheet Z-Bracket" #w7zb {\n'
        + '  length_unit = "mm"\n'
        + '  output = "fl2"\n'
        + '  sketch "BaseRect" #sb { profile = "rectangle" width = 80mm height = 40mm plane = "XY" }\n'
        + '  sheetBase "BasePlate" #sh1 { source = #sb material = "steel.mild" thickness = 2mm k_factor = 0.4 }\n'
        + '  sheetFlange "UpFlange" #fl1 { source = #sh1 wall = 1 edge_id = "right" length = 24mm angle = 90deg radius = 2mm length_spec = "outer-sharp" position = "material-inside" }\n'
        + '  sheetFlange "DownFlange" #fl2 { source = #fl1 wall = 1 edge_id = "left" length = 24mm angle = -90deg radius = 2mm length_spec = "outer-sharp" position = "material-inside" }\n'
        + '}\n';
      final zDesc = expectOk(PartComponent.describe("test/wave7-sheet-z-bracket", zBracketSource),
        "sheet Z-bracket describe");
      final zBp = expectOk(zDesc.build(Map()), "sheet Z-bracket build");
      final zOcctBatch = expectOk(BlueprintCompiler.compile(zBp), "sheet Z-bracket OCCT batch");
      defer zOcctBatch.close();
      final zManifold = expectOk(BlueprintCompiler.compileFastPreviewMesh(zBp, 64, true),
        "sheet Z-bracket Manifold strict");
      check(zManifold.watertight && zManifold.skippedBrepOps == 0, "sheet Z-bracket Manifold watertight");
      final zSheetDoc = expectOk(SheetHxon.parse(zBracketSource), "sheet Z-bracket SheetHxon.parse");
      defer zSheetDoc.close();
      final zSheetVol = zSheetDoc.result().volume();
      near(zOcctBatch.part.volume(), zSheetVol, "sheet Z-bracket OCCT batch vs SheetHxon volume", zSheetVol * 0.005);
      near(zManifold.volume, zSheetVol, "sheet Z-bracket Manifold vs SheetHxon volume", zSheetVol * 0.01);
      final zFlat = SheetHxon.flatPattern(zSheetDoc) ?? throw Exception("Missing Z-bracket flat pattern");
      check(zFlat.bends().length == 2 && zFlat.bends()[0].up() && !zFlat.bends()[1].up(),
        "Z-bracket flat pattern distinguishes UP and DOWN bend directions");
    }

    checkNoHandleLeaks(before, "testWave7SketchPrimitivesAndSheetMetalParity");
    println("Wave 7 Sketch Primitives & Sheet-Metal 3-way parity + FlatPattern: PASS!");
  }

  /** Track S-C4: Solved constrained 2D sketch + extrude + hole compiles via OCCT batch with < 0.1% parity & 0 leaks. */
  static function testConstrainedSketchOcctBatchConvergence():Void {
    final before = CadKit.resourceCountsGetChecked();
    {
      // L-bracket constrained sketch with rough initial coords solved via SketchSolver to exact
      // 80mm x 60mm outer bounds with 25mm leg widths, extruded 14mm, then drilled with a
      // counterbored through-hole and a plain through-hole on the extruded cap face.
      final constrainedPartSource = 'part "Constrained L-Plate" #sc4_l {\n'
        + '  length_unit = "mm"\n'
        + '  param "width" #p_w { value = 80mm export = true min = 40 max = 160 }\n'
        + '  param "height" #p_h { value = 60mm export = true min = 40 max = 160 }\n'
        + '  param "leg" #p_l { value = 25mm export = true min = 12 max = 40 }\n'
        + '  param "thick" #p_t { value = 14mm export = true min = 6 max = 30 }\n'
        + '  constrained "LOutline" #sk1 {\n'
        + '    point #1 { x = 0mm y = 0mm }\n'
        + '    point #2 { x = 72mm y = 2mm }\n'
        + '    point #3 { x = 74mm y = 22mm }\n'
        + '    point #4 { x = 22mm y = 24mm }\n'
        + '    point #5 { x = 24mm y = 55mm }\n'
        + '    point #6 { x = 1mm y = 57mm }\n'
        + '    line #11 { start = "1" end = "2" }\n'
        + '    line #12 { start = "2" end = "3" }\n'
        + '    line #13 { start = "3" end = "4" }\n'
        + '    line #14 { start = "4" end = "5" }\n'
        + '    line #15 { start = "5" end = "6" }\n'
        + '    line #16 { start = "6" end = "1" }\n'
        + '    fixed #21 { point = "1" }\n'
        + '    horizontal #22 { line = "11" }\n'
        + '    vertical #23 { line = "12" }\n'
        + '    horizontal #24 { line = "13" }\n'
        + '    vertical #25 { line = "14" }\n'
        + '    horizontal #26 { line = "15" }\n'
        + '    vertical #27 { line = "16" }\n'
        + '    distance "Width" #31 { start = "1" end = "2" length = param.width.value }\n'
        + '    distance "Height" #32 { start = "1" end = "6" length = param.height.value }\n'
        + '    distance "BottomLeg" #33 { start = "2" end = "3" length = param.leg.value }\n'
        + '    distance "LeftLeg" #34 { start = "5" end = "6" length = param.leg.value }\n'
        + '  }\n'
        + '  extrude "Body" #e1 { source = #sk1 amount = param.thick.value }\n'
        + '  hole "MountHole" #h1 {\n'
        + '    target = #e1\n'
        + '    diameter = 8mm\n'
        + '    counterbore_diameter = 14mm\n'
        + '    counterbore_depth = 5mm\n'
        + '    x = -12mm\n'
        + '    y = -12mm\n'
        + '    through_all = true\n'
        + '    face_axis = [0, 0, 1]\n'
        + '  }\n'
        + '  port "top_face" #pt1 {\n'
        + '    kind = "cadkit.frame"\n'
        + '    anchor = "face"\n'
        + '    feature = #h1\n'
        + '    selector = "max:+z"\n'
        + '  }\n'
        + '  port "bore_axis" #pt2 {\n'
        + '    kind = "cadkit.axis"\n'
        + '    anchor = "axis"\n'
        + '    feature = #h1\n'
        + '    selector = "cylinder:min_radius"\n'
        + '  }\n'
        + '}\n';

      final desc = expectOk(PartComponent.describe("test/sc4-constrained-l-plate", constrainedPartSource),
        "S-C4 constrained L-plate describe");
      final bp = expectOk(desc.build(Map()), "S-C4 constrained L-plate build");

      final occt = expectOk(BlueprintCompiler.compile(bp), "S-C4 constrained L-plate OCCT batch compile");
      defer occt.close();
      check(occt.document == null,
        "S-C4 solved constrained sketch + extrude + hole executes via OCCT cad_feature_graph batch (document == null)");

      final docHxon = expectOk(DocumentHxon.parse(constrainedPartSource), "S-C4 constrained L-plate DocumentHxon");
      defer docHxon.close();

      final fastPrev = expectOk(BlueprintCompiler.compileFastPreviewMesh(bp, 64, true),
        "S-C4 constrained L-plate Manifold strict");
      check(fastPrev.watertight && fastPrev.skippedBrepOps == 0, "S-C4 constrained L-plate Manifold watertight");

      final analyticVol = (80.0 * 60.0 - 55.0 * 35.0) * 14.0
        - (Math.PI * 49.0 * 5.0 + Math.PI * 16.0 * 9.0);
      final occtVol = occt.part.volume();
      final docVol = docHxon.result().volume();
      final relErrDoc = Math.abs(occtVol - docVol) / docVol;
      final relErrManifold = Math.abs(fastPrev.volume - occtVol) / occtVol;
      println('  S-C4 Constrained parity: occtVol=$occtVol, docVol=$docVol (relErr=$relErrDoc), manifoldVol=${fastPrev.volume} (relErr=$relErrManifold)');
      near(occtVol, analyticVol, "S-C4 constrained L-plate analytic volume", analyticVol * 0.001);
      check(relErrDoc < 0.001, 'S-C4 constrained L-plate OCCT batch vs DocumentHxon < 0.1%: relErr=$relErrDoc');
      check(relErrManifold < 0.005, 'S-C4 constrained L-plate Manifold vs OCCT < 0.5%: relErr=$relErrManifold');

      final ob = occt.part.shape.bounds();
      final db = docHxon.result().bounds();
      final mb = fastPrev.bounds;
      near(ob.get_min().get_x(), db.get_min().get_x(), "S-C4 constrained minX", 0.05);
      near(ob.get_max().get_x(), db.get_max().get_x(), "S-C4 constrained maxX", 0.05);
      near(ob.get_min().get_y(), db.get_min().get_y(), "S-C4 constrained minY", 0.05);
      near(ob.get_max().get_y(), db.get_max().get_y(), "S-C4 constrained maxY", 0.05);
      near(ob.get_min().get_z(), db.get_min().get_z(), "S-C4 constrained minZ", 0.05);
      near(ob.get_max().get_z(), db.get_max().get_z(), "S-C4 constrained maxZ", 0.05);
      near(mb.get_max().get_x(), 80.0, "S-C4 constrained Manifold maxX = 80mm", 0.05);
      near(mb.get_max().get_y(), 60.0, "S-C4 constrained Manifold maxY = 60mm", 0.05);
      near(mb.get_max().get_z(), 14.0, "S-C4 constrained Manifold maxZ = 14mm", 0.05);

      final topPort = occt.port("top_face");
      final borePort = occt.port("bore_axis");
      check(topPort != null && topPort.pose.isValid(), "S-C4 constrained top_face port resolved");
      check(borePort != null && borePort.pose.isValid(), "S-C4 constrained bore_axis port resolved");
      if (topPort != null) near(topPort.frame.z, 14.0, "S-C4 constrained top_face Z = 14mm", 0.05);
    }

    checkNoHandleLeaks(before, "testConstrainedSketchOcctBatchConvergence");
    println("Track S-C4 solved constrained sketch OCCT batch convergence: PASS!");
  }

  /** Track S-C4: Post-machined STEP & BREP (import + hole + split + fillet) compiles via OCCT batch with 0 leaks. */
  static function testPostMachinedImportOcctBatchConvergence():Void {
    final before = CadKit.resourceCountsGetChecked();
    final dir = Path.of(std.process.Environment.variable("TMPDIR") ?? "/tmp")
      .join("cadkit-sc4-import-" + std.random.Random.fromEntropy().int(1000000000))
      .toString();
    Files.createDirectory(dir).unwrap();
    defer {
      if (Files.list(dir) is Ok(entries)) {
        for (entry in entries) _ = Files.delete(Path.of(dir).join(entry.name).toString());
      }
      _ = Files.delete(dir);
    }

    final stepFile = Path.of(dir).join("blank.step").toString();
    final brepFile = Path.of(dir).join("blank.brep").toString();
    {
      final raw = Shape.box(40.0, 30.0, 20.0);
      defer raw.close();
      final centered = raw.translate(Geometry.vec3(-20.0, -15.0, 0.0));
      defer centered.close();
      centered.exportStep(stepFile);
      centered.exportBrep(brepFile);
    }

    final stepSha = std.crypto.Sha256.digest(Files.read(stepFile).unwrap()).toHex().toLowerCase();
    final brepSha = std.crypto.Sha256.digest(Files.read(brepFile).unwrap()).toHex().toLowerCase();

    {
      final store = AssetStore.fromDirectory(dir, false);
      defer store.close();

      // 1. Post-machined STEP: scaled 1.5x (60x45x30), rotated +90deg around Z, offset [10,-5,2],
      //    then counterbored through-hole + split at Z=26 (keep negative -> height 24mm) + 1mm vertical fillet.
      final stepSource = 'part "Post-Machined STEP Casting" #sc4_step {\n'
        + '  length_unit = "mm"\n'
        + '  import "Blank" #blank {\n'
        + '    asset = "blank.step"\n'
        + '    sha256 = "$stepSha"\n'
        + '    format = "step"\n'
        + '    origin = [10, -5, 2]\n'
        + '    axis = [0, 0, 1]\n'
        + '    x_axis = [0, 1, 0]\n'
        + '    scale = 1.5\n'
        + '  }\n'
        + '  hole "CenterBore" #h1 {\n'
        + '    target = #blank\n'
        + '    diameter = 12mm\n'
        + '    counterbore_diameter = 20mm\n'
        + '    counterbore_depth = 6mm\n'
        + '    through_all = true\n'
        + '    face_axis = [0, 0, 1]\n'
        + '  }\n'
        + '  split "TrimTop" #s1 {\n'
        + '    target = #h1\n'
        + '    origin = [0, 0, 28]\n'
        + '    normal = [0, 0, 1]\n'
        + '    keep = "negative"\n'
        + '  }\n'
        + '  fillet "BlendEdges" #f1 {\n'
        + '    source = #s1\n'
        + '    radius = 0.8mm\n'
        + '  }\n'
        + '  port "top_face" #pt1 {\n'
        + '    kind = "cadkit.mount"\n'
        + '    anchor = "face"\n'
        + '    feature = #f1\n'
        + '    selector = "max:+z"\n'
        + '  }\n'
        + '  port "blank_bottom" #pt2 {\n'
        + '    kind = "cadkit.datum"\n'
        + '    anchor = "face"\n'
        + '    feature = #blank\n'
        + '    selector = "max:-z"\n'
        + '  }\n'
        + '}\n';

      final stepDesc = expectOk(PartComponent.describe("test/sc4-step-post", stepSource), "STEP describe");
      final stepBp = expectOk(stepDesc.build(Map()), "STEP build");
      final stepOcct = expectOk(BlueprintCompiler.compile(stepBp, store), "STEP OCCT batch compile");
      defer stepOcct.close();
      check(stepOcct.document == null,
        "S-C4 post-machined STEP (import + hole + split + fillet) compiles via OCCT batch (document == null)");

      final stepDoc = expectOk(DocumentHxon.parse(stepSource, null, null, null, null, store), "STEP DocumentHxon");
      defer stepDoc.close();
      final stepFast = expectOk(BlueprintCompiler.compileFastPreviewMesh(stepBp, 64, false, store),
        "STEP Manifold fast-preview");
      check(stepFast.watertight && stepFast.skippedBrepOps == 0,
        "STEP Manifold fast-preview watertight, fillet included");

      final stepOcctVol = stepOcct.part.volume();
      final stepDocVol = stepDoc.result().volume();
      final stepRelDoc = Math.abs(stepOcctVol - stepDocVol) / stepDocVol;
      final stepRelFast = Math.abs(stepFast.volume - stepOcctVol) / stepOcctVol;
      println('  S-C4 STEP parity: occtVol=$stepOcctVol, docVol=$stepDocVol (relErr=$stepRelDoc), manifoldVol=${stepFast.volume} (relErr=$stepRelFast)');
      check(stepRelDoc < 0.001, 'S-C4 STEP OCCT batch vs DocumentHxon < 0.1%: relErr=$stepRelDoc');
      check(stepRelFast < 0.005, 'S-C4 STEP Manifold vs OCCT batch < 0.5%: relErr=$stepRelFast');

      final ob = stepOcct.part.shape.bounds();
      final db = stepDoc.result().bounds();
      final mb = stepFast.bounds;
      near(ob.get_min().get_x(), db.get_min().get_x(), "S-C4 STEP minX", 0.05);
      near(ob.get_max().get_x(), db.get_max().get_x(), "S-C4 STEP maxX", 0.05);
      near(ob.get_min().get_y(), db.get_min().get_y(), "S-C4 STEP minY", 0.05);
      near(ob.get_max().get_y(), db.get_max().get_y(), "S-C4 STEP maxY", 0.05);
      near(ob.get_min().get_z(), db.get_min().get_z(), "S-C4 STEP minZ", 0.05);
      near(ob.get_max().get_z(), db.get_max().get_z(), "S-C4 STEP maxZ", 0.05);
      near(mb.get_min().get_x(), ob.get_min().get_x(), "S-C4 STEP Manifold minX", 0.05);
      near(mb.get_max().get_x(), ob.get_max().get_x(), "S-C4 STEP Manifold maxX", 0.05);
      near(mb.get_min().get_z(), 2.0, "S-C4 STEP minZ = 2mm", 0.05);
      near(mb.get_max().get_z(), 28.0, "S-C4 STEP maxZ = 28mm", 0.05);

      final topPort = stepOcct.port("top_face");
      final blankBottomPort = stepOcct.port("blank_bottom");
      check(topPort != null && topPort.pose.isValid(), "S-C4 STEP top_face port resolved");
      check(blankBottomPort != null && blankBottomPort.pose.isValid(),
        "S-C4 STEP intermediate imported blank_bottom port resolved");
      if (topPort != null) near(topPort.frame.z, 28.0, "S-C4 STEP top_face Z = 28mm", 0.05);
      if (blankBottomPort != null) near(blankBottomPort.frame.z, 2.0, "S-C4 STEP blank_bottom Z = 2mm", 0.05);

      // 2. Post-machined BREP: import + plain hole + split + vertical fillet
      final brepSource = 'part "Post-Machined BREP" #sc4_brep {\n'
        + '  length_unit = "mm"\n'
        + '  import "BrepBlank" #blank {\n'
        + '    asset = "blank.brep"\n'
        + '    sha256 = "$brepSha"\n'
        + '    format = "brep"\n'
        + '  }\n'
        + '  hole "Bore" #h1 {\n'
        + '    target = #blank\n'
        + '    diameter = 10mm\n'
        + '    through_all = true\n'
        + '    face_axis = [0, 0, 1]\n'
        + '  }\n'
        + '  split "TrimTop" #s1 {\n'
        + '    target = #h1\n'
        + '    origin = [0, 0, 16]\n'
        + '    normal = [0, 0, 1]\n'
        + '    keep = "negative"\n'
        + '  }\n'
        + '  fillet "BlendEdges" #f1 {\n'
        + '    source = #s1\n'
        + '    radius = 0.6mm\n'
        + '  }\n'
        + '}\n';

      final brepDesc = expectOk(PartComponent.describe("test/sc4-brep-post", brepSource), "BREP describe");
      final brepBp = expectOk(brepDesc.build(Map()), "BREP build");
      final brepOcct = expectOk(BlueprintCompiler.compile(brepBp, store), "BREP OCCT batch compile");
      defer brepOcct.close();
      check(brepOcct.document == null,
        "S-C4 post-machined BREP (import + hole + split + fillet) compiles via OCCT batch (document == null)");

      final brepDoc = expectOk(DocumentHxon.parse(brepSource, null, null, null, null, store), "BREP DocumentHxon");
      defer brepDoc.close();
      final brepFast = expectOk(BlueprintCompiler.compileFastPreviewMesh(brepBp, 64, false, store),
        "BREP Manifold fast-preview");
      check(brepFast.watertight && brepFast.skippedBrepOps == 0,
        "BREP Manifold fast-preview watertight, fillet included");

      final brepOcctVol = brepOcct.part.volume();
      final brepDocVol = brepDoc.result().volume();
      final brepRelDoc = Math.abs(brepOcctVol - brepDocVol) / brepDocVol;
      final brepRelFast = Math.abs(brepFast.volume - brepOcctVol) / brepOcctVol;
      println('  S-C4 BREP parity: occtVol=$brepOcctVol, docVol=$brepDocVol (relErr=$brepRelDoc), manifoldVol=${brepFast.volume} (relErr=$brepRelFast)');
      check(brepRelDoc < 0.001, 'S-C4 BREP OCCT batch vs DocumentHxon < 0.1%: relErr=$brepRelDoc');
      check(brepRelFast < 0.005, 'S-C4 BREP Manifold vs OCCT batch < 0.5%: relErr=$brepRelFast');
    }

    checkNoHandleLeaks(before, "testPostMachinedImportOcctBatchConvergence");
    println("Track S-C4 post-machined STEP/BREP OCCT batch convergence: PASS!");
  }
}
