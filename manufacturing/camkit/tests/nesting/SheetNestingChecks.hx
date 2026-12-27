import camkit.CamSheetNester;
import camkit.CamSheetNester.CamNestStock;
import camkit.CamSheetProfiles;
import camkit.CamSheetNester.CamNestResult;
import materia.sheet.SheetCutPlan;
import materia.sheet.SheetFreeLayout;
import materia.sheet.SheetInventory;
import materia.sheet.SheetPartRequirement;
import materia.sheet.SheetPlanExporter;
import materia.sheet.SheetPlanValidator;
import materia.sheet.SheetPolygon;
import materia.sheet.SheetPolygon.SheetPoint;
import materia.sheet.SheetProjectCodec;
import materia.sheet.SheetProjectRecord;
import materia.sheet.SheetStockSpec;
import materia.sheet.SheetPolygon.SheetShape;

class SheetNestingChecks {
  static var assertions = 0;
  static var outputDirectory:Null<String> = null;
  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }
  static function rejects(action:() -> Void, label:String):Void {
    var failed = false;
    try action() catch (_:Exception) failed = true;
    check(failed, label);
  }
  static function stock(w:Float, h:Float, materialId:String = "mdf"):SheetStockSpec return {
    id: 'stock-$w-$h',
    revision: 1,
    materialId: materialId,
    lengthUnit: "mm",
    width: w,
    height: h,
    thickness: 18
  };
  static function req(id:String, w:Float, h:Float, quantity:Int = 1, ?shape:SheetShape, ?partId:String,
      partRevision:Int = 1, materialId:String = "mdf", directionConstraint:String = "free",
      ?allowedAngles:Array<Float>):SheetPartRequirement return {
        id: id,
        revision: 1,
        partId: partId ?? id,
        partRevision: partRevision,
        quantity: quantity,
        materialId: materialId,
        lengthUnit: "mm",
        thickness: 18,
        thicknessToleranceMinus: 0.5,
        thicknessTolerancePlus: 0.5,
        blankWidth: w,
        blankHeight: h,
        widthToleranceMinus: 0,
        widthTolerancePlus: 0,
        heightToleranceMinus: 0,
        heightTolerancePlus: 0,
        allowedRotations: [0, 90],
        allowedAngles: allowedAngles,
        directionConstraint: directionConstraint,
        shape: shape
      };
  static function projectWith(stockSpecs:Array<SheetStockSpec>, requirements:Array<SheetPartRequirement>,
      plans:Array<SheetCutPlan>):SheetProjectRecord {
    var empty = SheetProjectCodec.empty();
    return {
      schemaVersion: empty.schemaVersion,
      stockSpecs: stockSpecs,
      requirements: requirements,
      plans: plans,
      stockPieces: empty.stockPieces,
      executions: empty.executions,
      customMaterials: empty.customMaterials
    };
  }
  static function replacePlacement(plan:SheetCutPlan, index:Int,
      replacement:materia.sheet.SheetPolygon.SheetShapePlacement):SheetCutPlan {
    var placements = SheetFreeLayout.placements(plan).copy();
    placements[index] = replacement;
    return {
      schemaVersion: plan.schemaVersion,
      id: plan.id,
      revision: plan.revision,
      stockSpecId: plan.stockSpecId,
      stockSpecRevision: plan.stockSpecRevision,
      stockSpecFingerprint: plan.stockSpecFingerprint,
      lengthUnit: plan.lengthUnit,
      kerf: plan.kerf,
      edgeMargin: plan.edgeMargin,
      requirements: plan.requirements,
      placements: plan.placements,
      cuts: plan.cuts,
      retainedRegionIds: plan.retainedRegionIds,
      layout: plan.layout,
      batchId: plan.batchId,
      sheetIndex: plan.sheetIndex,
      nestGap: plan.nestGap,
      freePlacements: placements,
      remnants: plan.remnants
    };
  }
  static function shiftPlacement(p:materia.sheet.SheetPolygon.SheetShapePlacement, dx:Float,
      dy:Float):materia.sheet.SheetPolygon.SheetShapePlacement return {
        id: p.id,
        requirementId: p.requirementId,
        x: p.x + dx,
        y: p.y + dy,
        angle: p.angle,
        loops: [for (loop in p.loops) [for (pt in loop) new SheetPoint(x: pt.x + dx, y: pt.y + dy)]]
      };
  static function saveLayout(result:CamNestResult, stock:SheetStockSpec, name:String):Void {
    if (outputDirectory == null) return;
    var plan = result.plans[0], checked = SheetPlanValidator.validate(plan, stock, result.requirements);
    std.fs.Files.writeText(outputDirectory + "/" + name + ".svg",
      SheetPlanExporter.svg(plan, stock, result.requirements, checked)).unwrap();
  }
  static function legacyFingerprint():Void {
    var legacy = req("legacy-panel", 700, 750, 3, partId: "panel", partRevision: 2);
    var before = SheetPlanValidator.requirementFingerprint(legacy);
    var expectedRectangular = materia.project.CanonicalJson.digest({
      id: legacy.id,
      revision: legacy.revision,
      partId: legacy.partId,
      partRevision: legacy.partRevision,
      quantity: legacy.quantity,
      materialId: legacy.materialId,
      lengthUnit: legacy.lengthUnit,
      thickness: legacy.thickness,
      thicknessToleranceMinus: legacy.thicknessToleranceMinus,
      thicknessTolerancePlus: legacy.thicknessTolerancePlus,
      blankWidth: legacy.blankWidth,
      blankHeight: legacy.blankHeight,
      widthToleranceMinus: legacy.widthToleranceMinus,
      widthTolerancePlus: legacy.widthTolerancePlus,
      heightToleranceMinus: legacy.heightToleranceMinus,
      heightTolerancePlus: legacy.heightTolerancePlus,
      allowedRotations: legacy.allowedRotations,
      directionConstraint: legacy.directionConstraint
    });
    check(before == expectedRectangular,
      "rectangular fingerprint uses CanonicalJson and omits absent polygon and angle fields");
    var withShape = req("legacy-panel", 700, 750, 3, shape: SheetPolygon.rectangle(0, 0, 700, 750), partId: "panel",
      partRevision: 2);
    var shapeHash = SheetPlanValidator.requirementFingerprint(withShape);
    check(shapeHash != before, "polygon capture participates in staleness fingerprint");
    var withAngles = req("legacy-panel", 700, 750, 3, shape: SheetPolygon.rectangle(0, 0, 700, 750), partId: "panel",
      partRevision: 2, allowedAngles: [0.0, 90.0, 180.0, 270.0]);
    check(SheetPlanValidator.requirementFingerprint(withAngles) != shapeHash,
      "free-form angle policy participates in staleness fingerprint");
  }
  static function basic():Void {
    var s = stock(100, 100),
      r = CamSheetNester.nest([req("panel", 45, 100, 2)],
        [new CamNestStock(stock: s, quantity: 2)],
        {toolDiameter: 6, gap: 4, edgeMargin: 0, seed: 31, minimumRemnantSide: 10});
    check(r.plans.length == 1 && r.guillotineSheets == 1,
      "tight rectangles use at least the guillotine baseline density");
    check(Math.abs(r.utilisation - 0.9) < 1e-10, "true material utilisation");
    CamSheetNester.validateBatch(r, [s]);
    var encoded = projectWith([s], r.requirements, r.plans);
    var restored = SheetProjectCodec.decode(SheetProjectCodec.encode(encoded));
    check(restored.plans[0].schemaVersion == 2 && SheetFreeLayout.placements(restored.plans[0]).length == 2,
      "free-form plan codec preserves placements");
    var angles:Array<Float> = restored.requirements[0].allowedAngles ?? throw new Exception("Missing angles");
    check(restored.requirements[0].shape != null && angles.length == 4, "codec preserves polygon and angle snapshots");
    var checked = SheetPlanValidator.validate(restored.plans[0], s, restored.requirements);
    check(checked.valid, "independent free-form validation after round trip");
    check(SheetPlanExporter.svg(restored.plans[0], s, restored.requirements, checked).contains("fill-rule"),
      "free-form SVG exports polygon geometry");
    check(SheetPlanExporter.csv(restored.plans[0], s, restored.requirements, checked).contains("polygon_loops_json"),
      "free-form CSV preserves geometry instead of claiming guillotine cuts");
    var first = SheetFreeLayout.placements(restored.plans[0])[0],
      second = SheetFreeLayout.placements(restored.plans[0])[1];
    var overlapped = replacePlacement(restored.plans[0], 1, {
      id: second.id,
      requirementId: second.requirementId,
      x: first.x,
      y: first.y,
      angle: first.angle,
      loops: first.loops
    });
    check(!SheetPlanValidator.validate(overlapped, s, restored.requirements).valid,
      "overlap is rejected independently of the nesting engine");
    var moved = SheetProjectCodec.decode(SheetProjectCodec.encode(encoded));
    var outside = shiftPlacement(SheetFreeLayout.placements(moved.plans[0])[0], -1, 0);
    var movedPlan = replacePlacement(moved.plans[0], 0, outside);
    check(!SheetPlanValidator.validate(movedPlan, s, moved.requirements).valid,
      "actual edge margin violation is rejected");
    moved = SheetProjectCodec.decode(SheetProjectCodec.encode(encoded));
    var close = shiftPlacement(SheetFreeLayout.placements(moved.plans[0])[1], -1, 0);
    var closePlan = replacePlacement(moved.plans[0], 1, close);
    check(!SheetPolygon.overlap(SheetFreeLayout.placements(closePlan)[0].loops,
      close.loops) && !SheetPlanValidator.validate(closePlan,
      s,
      moved.requirements).valid,
      "nonoverlapping parts still fail insufficient tool/gap clearance");
    var unsupported = SheetProjectCodec.decode(SheetProjectCodec.encode(encoded));
    var unknown = stock(s.width, s.height, "missing-material");
    var uReq = unsupported.requirements[0];
    var uReqs = [{
      id: uReq.id,
      revision: uReq.revision,
      partId: uReq.partId,
      partRevision: uReq.partRevision,
      quantity: uReq.quantity,
      materialId: unknown.materialId,
      lengthUnit: uReq.lengthUnit,
      thickness: uReq.thickness,
      thicknessToleranceMinus: uReq.thicknessToleranceMinus,
      thicknessTolerancePlus: uReq.thicknessTolerancePlus,
      blankWidth: uReq.blankWidth,
      blankHeight: uReq.blankHeight,
      widthToleranceMinus: uReq.widthToleranceMinus,
      widthTolerancePlus: uReq.widthTolerancePlus,
      heightToleranceMinus: uReq.heightToleranceMinus,
      heightTolerancePlus: uReq.heightTolerancePlus,
      allowedRotations: uReq.allowedRotations,
      allowedAngles: uReq.allowedAngles,
      directionConstraint: uReq.directionConstraint,
      shape: uReq.shape
    }];
    var uPlan0 = unsupported.plans[0];
    var uPlan:SheetCutPlan = {
      schemaVersion: uPlan0.schemaVersion,
      id: uPlan0.id,
      revision: uPlan0.revision,
      stockSpecId: uPlan0.stockSpecId,
      stockSpecRevision: uPlan0.stockSpecRevision,
      stockSpecFingerprint: SheetPlanValidator.stockFingerprint(unknown),
      lengthUnit: uPlan0.lengthUnit,
      kerf: uPlan0.kerf,
      edgeMargin: uPlan0.edgeMargin,
      requirements: SheetPlanValidator.captureRequirements(uReqs),
      placements: uPlan0.placements,
      cuts: uPlan0.cuts,
      retainedRegionIds: uPlan0.retainedRegionIds,
      layout: uPlan0.layout,
      batchId: uPlan0.batchId,
      sheetIndex: uPlan0.sheetIndex,
      nestGap: uPlan0.nestGap,
      freePlacements: uPlan0.freePlacements,
      remnants: uPlan0.remnants
    };
    check(!SheetPlanValidator.validate(uPlan, unknown, uReqs).valid,
      "independent validator rejects uncatalogued material even when fingerprints match");
    var resized = stock(99, 100);
    check(!SheetPlanValidator.validate(r.plans[0], resized, r.requirements).valid,
      "stock change invalidates captured free-form plan");
    var bow:SheetShape = [[
      new SheetPoint(x: 0.0, y: 0.0),
      new SheetPoint(x: 10.0, y: 10.0),
      new SheetPoint(x: 0.0, y: 10.0),
      new SheetPoint(x: 10.0, y: 0.0)
    ]];
    rejects(() -> SheetPolygon.validate(bow), "crossing input outline refused");
  }
  static function shapes():Void {
    var l:SheetShape = [[
      new SheetPoint(x: 0.0, y: 0.0),
      new SheetPoint(x: 80.0, y: 0.0),
      new SheetPoint(x: 80.0, y: 20.0),
      new SheetPoint(x: 20.0, y: 20.0),
      new SheetPoint(x: 20.0, y: 80.0),
      new SheetPoint(x: 0.0, y: 80.0)
    ]];
    var s = stock(105, 105),
      r = CamSheetNester.nest([req("L", 80, 80, 2, l)],
        [new CamNestStock(stock: s, quantity: 1)],
        {toolDiameter: 4, gap: 1, edgeMargin: 0, seed: 31, minimumRemnantSide: 10});
    check(r.plans.length == 1 && SheetFreeLayout.placements(r.plans[0]).length == 2,
      "concave L parts interlock on one sheet");
    var a = SheetFreeLayout.placements(r.plans[0])[0],
      b = SheetFreeLayout.placements(r.plans[0])[1],
      x = SheetPolygon.bounds(a.loops),
      y = SheetPolygon.bounds(b.loops);
    check(x.maxX > y.minX && y.maxX > x.minX && x.maxY > y.minY && y.maxY > x.minY,
      "true-shape nest overlaps bounding boxes");
    check(!SheetPolygon.overlap(a.loops, b.loops) && SheetPolygon.distance(a.loops, b.loops) >= 5 - 1e-7,
      "interlocking polygons have exact edge/containment check and 5 mm clearance");
    saveLayout(r, s, "interlocking-l");
    var ring = SheetPolygon.rectangle(0, 0, 200, 200);
    ring.push(SheetPolygon.rectangle(40, 40, 120, 120)[0]);
    s = stock(200, 200);
    r = CamSheetNester.nest([req("ring", 200, 200, 1, ring), req("plug", 80, 80)],
      [new CamNestStock(stock: s, quantity: 1)],
      {toolDiameter: 6, gap: 1, edgeMargin: 0, seed: 31, minimumRemnantSide: 10});
    check(r.plans.length == 1 && r.stats.decompositions > 0, "material decomposition honors a real hole");
    var ringPlacement = SheetFreeLayout.placements(r.plans[0])[0], plug = SheetFreeLayout.placements(r.plans[0])[1];
    check(SheetPolygon.inside(ringPlacement.loops[1], plug.loops[0][0]) && !SheetPolygon.overlap(ringPlacement.loops,
      plug.loops),
      "small part nests inside the parent's hole");
    check(SheetFreeLayout.remnants(r.plans[0]).length > 0,
      "conservative reusable rectangles are returned from remaining material");
    CamSheetNester.validateBatch(r, [s]);
    saveLayout(r, s, "hole-nest");
    var mapped = CamSheetProfiles.freePart(r.plans[0], ringPlacement.id, 0.018);
    check(mapped.holes.length == 1 && mapped.outer.vertices.length == 4,
      "free-form placement maps into SR11 CAM outer and hole boundaries");
  }
  static function rotationAndSheets():Void {
    var locked = req("grain", 90, 50, directionConstraint: "width-aligned");
    var s = stock(60, 100);
    rejects(() -> CamSheetNester.nest([locked], [new CamNestStock(stock: s, quantity: 1)], {
      toolDiameter: 6,
      gap: 1,
      edgeMargin: 0
    }),
      "grain lock does not rotate a part just to fit");
    var unlocked = req("grain", 90, 50, directionConstraint: "free");
    var r = CamSheetNester.nest([unlocked], [new CamNestStock(stock: s, quantity: 1)], {
      toolDiameter: 6,
      gap: 1,
      edgeMargin: 0
    });
    check(SheetFreeLayout.placements(r.plans[0])[0].angle == 90, "permitted quarter turn fits the narrow sheet");
    s = stock(120, 120);
    r = CamSheetNester.nest([locked], [new CamNestStock(stock: s, quantity: 1)], {
      toolDiameter: 6,
      gap: 1,
      edgeMargin: 5
    });
    check(SheetFreeLayout.placements(r.plans[0])[0].angle == 0, "grain-locked part keeps orientation");
    var free = req("angle", 20, 70, allowedAngles: [45.0]);
    s = stock(100, 100);
    r = CamSheetNester.nest([free], [new CamNestStock(stock: s, quantity: 1)],
      {toolDiameter: 6, gap: 1, edgeMargin: 5});
    check(SheetFreeLayout.placements(r.plans[0])[0].angle == 45 && SheetPlanValidator.validate(r.plans[0],
      s,
      r.requirements).valid,
      "explicit non-quarter angle has the same grid transform in packing and validation");
    var many = req("many", 80, 80, 4);
    r = CamSheetNester.nest([many], [new CamNestStock(stock: s, quantity: 4)],
      {toolDiameter: 6, gap: 1, edgeMargin: 5});
    check(r.plans.length == 4, "batch spans several available sheets");
    rejects(() -> CamSheetNester.nest([many], [new CamNestStock(stock: s, quantity: 3)], {
      toolDiameter: 6,
      gap: 1,
      edgeMargin: 5
    }),
      "insufficient sheets do not return a silently incomplete plan");
    var inventoryRecord = projectWith([s], r.requirements, r.plans);
    var inventory = new SheetInventory(inventoryRecord, null);
    inventory.registerSheet("physical", s.id);
    inventory.allocate("physical", r.plans[0].id);
    rejects(() -> inventory.execute(r.plans[0].id, "physical", "run", true),
      "layout does not consume inventory without a qualified free-form cut sequence");
    check(inventory.piece("physical").state == "allocated", "refused layout-only execution preserves inventory");
  }
  static function cabinet():Array<std.json.JsonValue> {
    var results:Array<std.json.JsonValue> = [];
    for (length in [2600.0, 3150.0]) {
      var count = length > 2800 ? 8 : 6,
        s = stock(1600, length),
        requirements = [
          req("panel", 700, 750, count),
          req("small", 50, 50, 6)
        ];
      var options:camkit.CamSheetNester.CamNestOptions = {
        toolDiameter: 6,
        gap: 1,
        edgeMargin: 10,
        seed: 31,
        minimumRemnantSide: 100
      };
      var a = CamSheetNester.nest(requirements, [new CamNestStock(stock: s, quantity: 3)], options),
        b = CamSheetNester.nest(requirements,
          [new CamNestStock(stock: s, quantity: 3)],
          options);
      var recA = projectWith([s], a.requirements, a.plans);
      var recB = projectWith([s], b.requirements, b.plans);
      var encodedA = SheetProjectCodec.encode(recA);
      check(encodedA == SheetProjectCodec.encode(recB),
        "same seed yields identical complete polygon plans");
      check(a.guillotineSheets != null && a.plans.length <= a.guillotineSheets,
        "cabinet rectangles are no worse than guillotine candidate");
      check(a.plans.length == 1 && a.utilisation > 0.75, "cabinet set fills one sheet with useful material yield");
      CamSheetNester.validateBatch(a, [s]);
      saveLayout(a, s, 'cabinet-${length.toInt()}');
      var projectJson = std.json.Json.parse(encodedA).unwrap().field("project");
      var plansJson = projectJson?.field("plans");
      var reqsJson = projectJson?.field("requirements");
      results.push(std.json.JsonValue.Object(std.json.JsonObject.of([
        new std.json.JsonField("workY", std.json.JsonValue.Number(length)),
        new std.json.JsonField("partCount", std.json.JsonValue.Integer(std.Int64.ofInt(count + 6))),
        new std.json.JsonField("sheets", std.json.JsonValue.Integer(std.Int64.ofInt(a.plans.length))),
        new std.json.JsonField("guillotineSheets",
          a.guillotineSheets == null
          ? std.json.JsonValue.Null : std.json.JsonValue.Integer(std.Int64.ofInt(a.guillotineSheets))),
        new std.json.JsonField("utilisation", std.json.JsonValue.Number(a.utilisation)),
        new std.json.JsonField("seconds", std.json.JsonValue.Number(a.elapsedSeconds)),
        new std.json.JsonField("engine", std.json.JsonValue.Text(a.engine)),
        new std.json.JsonField("stats", std.json.JsonValue.Object(std.json.JsonObject.of([
          new std.json.JsonField("pairs", std.json.JsonValue.Integer(std.Int64.ofInt(a.stats.pairs))),
          new std.json.JsonField("candidates", std.json.JsonValue.Integer(std.Int64.ofInt(a.stats.candidates))),
          new std.json.JsonField("decompositions", std.json.JsonValue.Integer(std.Int64.ofInt(a.stats.decompositions)))
        ]))),
        new std.json.JsonField("plans", plansJson ?? std.json.JsonValue.Null),
        new std.json.JsonField("requirements", reqsJson ?? std.json.JsonValue.Null)
      ])));
      println('SR12 bed=$length parts=${count+6}, sheets=${a.plans.length}, utilisation=${a.utilisation}, seconds=${a.elapsedSeconds}');
    }
    return results;
  }
  public static function run(?outputPath:String):Void {
    assertions = 0;
    outputDirectory = outputPath == null ? null : {var _p = std.fs.Path.of(outputPath).parent();
    _p?.toString() ?? "";
    };
    legacyFingerprint();
    basic();
    shapes();
    rotationAndSheets();
    var results = cabinet();
    if (outputPath != null) {
      std.fs.Files.writeText(outputPath,
        std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
          new std.json.JsonField("assertions", std.json.JsonValue.Integer(std.Int64.ofInt(assertions))),
          new std.json.JsonField("cabinet", std.json.JsonValue.List(results))
        ])), "  ") + "\n").unwrap();
    }
    println('Sheet nesting checks passed ($assertions assertions)');
  }
  static function main():Void {
    var args = std.process.Environment.arguments();
    run(args.length > 0 ? args[0] : null);
  }
}
