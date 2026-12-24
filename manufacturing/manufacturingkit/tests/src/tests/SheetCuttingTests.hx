package tests;

import materia.project.MaterialDef;
import materia.sheet.SheetCutExecution;
import materia.sheet.SheetCutPlan;
import materia.sheet.SheetInventory;
import materia.sheet.SheetPartPlacement;
import materia.sheet.SheetPartRequirement;
import materia.sheet.SheetPlanExporter;
import materia.sheet.SheetPlanValidation;
import materia.sheet.SheetPlanValidator;
import materia.sheet.SheetProjectCodec;
import materia.sheet.SheetProjectRecord;
import materia.sheet.SheetStockSpec;

class SheetCuttingTests {
  static var assertions = 0;

  public static function run():Void {
    assertions = 0;
    codecUnitsAndAreaBalance();
    planningWithoutPhysicalStock();
    invalidPlansAndStaleness();
    requirementRevisionOwnership();
    inventoryAtomicityAndRemnantReuse();
    undoAndCutReversal();
    println('Sheet cutting tests passed ($assertions assertions)');
  }

  static function main():Int {
    try {
      run();
      return 0;
    } catch (error:Exception) {
      _ = std.io.Stdio.stderr().writeText("Sheet cutting tests failed: " + '$error' + "\n");
      return 1;
    }
  }

  static function planningWithoutPhysicalStock():Void {
    var record = fixture();
    check(record.stockPieces.length == 0 && record.executions.length == 0,
      "planning fixture has no physical inventory or execution history");
    var inventory = new SheetInventory(record, null);
    var nominal = inventory.preview("plan-one");
    check(nominal.valid, "nominal stock dimensions validate without a physical sheet");
    near(nominal.sourceAreaMm2, 10000, "nominal preview uses stock-spec dimensions");
    var plan = inventory.plan("plan-one"), stock = inventory.stockSpec(plan.stockSpecId);
    var requirements = [for (reference in plan.requirements) inventory.requirement(reference.id)];
    var csv = SheetPlanExporter.csv(plan, stock, requirements, nominal);
    var svg = SheetPlanExporter.svg(plan, stock, requirements, nominal);
    check(csv.indexOf("picking-part") >= 0 && csv.indexOf(",,") >= 0,
      "nominal-stock cut list exports blanks without a source-piece ID");
    check(svg.indexOf("Stock 100 × 100 mm") >= 0 && svg.indexOf("Planning drawing") >= 0,
      "nominal-stock SVG uses specification dimensions and planning label");

    inventory.registerSheet("measured-sheet", "small-sheet", 9, 9, 1.8, "cm");
    var measured = inventory.preview("plan-one", "measured-sheet");
    check(measured.valid, "the same plan validates against measured physical dimensions");
    near(measured.sourceAreaMm2, 8100, "physical preview switches to measured sheet dimensions");
    var nominalRight:Null<materia.sheet.SheetCutRegion> = null;
    var measuredRight:Null<materia.sheet.SheetCutRegion> = null;
    for (region in nominal.regions) if (region.id == "right") nominalRight = region;
    for (region in measured.regions) if (region.id == "right") measuredRight = region;
    check(nominalRight != null && measuredRight != null,
      "nominal and measured validation expose the same remnant region identity");
    var nominalRegion:materia.sheet.SheetCutRegion = nominalRight ?? throw new Exception("Missing nominal region");
    var measuredRegion:materia.sheet.SheetCutRegion = measuredRight ?? throw new Exception("Missing measured region");
    near(nominalRegion.widthMm, 58, "nominal remnant geometry follows the stock specification");
    near(measuredRegion.widthMm, 48, "measured remnant geometry follows the physical sheet");
  }

  static function codecUnitsAndAreaBalance():Void {
    var record = fixture(), roundTrip = SheetProjectCodec.decode(SheetProjectCodec.encode(record));
    check(roundTrip.schemaVersion == 1 && roundTrip.plans.length == 2 && roundTrip.requirements.length == 2,
      "versioned project records roundtrip");
    near(SheetPlanValidator.millimetres(1, "in"), 25.4, "inch conversion uses shared project units");
    near(SheetPlanValidator.millimetres(10, "cm"), 100, "centimetres convert to millimetres");
    var plan = record.plans[0], stock = record.stockSpecs[0], requirement = record.requirements[0];
    var stockWithNull = {
      id: stock.id,
      revision: stock.revision,
      materialId: stock.materialId,
      lengthUnit: stock.lengthUnit,
      width: stock.width,
      height: stock.height,
      thickness: stock.thickness,
      supplier: null,
      supplierCode: null
    };
    check(SheetPlanValidator.stockFingerprint(stock) == materia.project.CanonicalJson.digest(stockWithNull),
      "stock fingerprint uses CanonicalJson and treats absent and null fields identically");
    check(SheetPlanValidator.requirementFingerprint(requirement)
      == materia.project.CanonicalJson.digest({
        id: requirement.id,
        revision: requirement.revision,
        partId: requirement.partId,
        partRevision: requirement.partRevision,
        quantity: requirement.quantity,
        materialId: requirement.materialId,
        lengthUnit: requirement.lengthUnit,
        thickness: requirement.thickness,
        thicknessToleranceMinus: requirement.thicknessToleranceMinus,
        thicknessTolerancePlus: requirement.thicknessTolerancePlus,
        blankWidth: requirement.blankWidth,
        blankHeight: requirement.blankHeight,
        widthToleranceMinus: requirement.widthToleranceMinus,
        widthTolerancePlus: requirement.widthTolerancePlus,
        heightToleranceMinus: requirement.heightToleranceMinus,
        heightTolerancePlus: requirement.heightTolerancePlus,
        allowedRotations: requirement.allowedRotations,
        directionConstraint: requirement.directionConstraint
      }),
      "requirement fingerprint uses CanonicalJson");
    var result = SheetPlanValidator.validate(plan, stock, [requirement]);
    check(result.valid, "hand-authored plan validates after unit conversion: " + result.messages.join("; "));
    near(result.sourceAreaMm2, 10000, "source sheet area is normalized to square millimetres");
    near(result.kerfLossAreaMm2, 240, "all ordered cuts account for 2 mm kerf");
    near(result.marginWasteAreaMm2, 1900, "edge margins are recorded as discarded area");
    near(result.areaBalanceErrorMm2, 0, "parts, remnants, kerf and edge waste balance");
    var right:Null<materia.sheet.SheetCutRegion> = null;
    for (region in result.regions) if (region.id == "right") right = region;
    check(right != null, "selected stock tail is an explicit reusable remnant");
    var retainedRight:materia.sheet.SheetCutRegion = right ?? throw new Exception("Missing retained right");
    check(retainedRight.retained, "selected stock tail is an explicit reusable remnant");
    near(retainedRight.widthMm, 58, "first remnant width includes kerf geometry");
    near(retainedRight.heightMm, 90, "first remnant height follows the cut tree");
    var csv = SheetPlanExporter.csv(plan, stock, [requirement], result);
    var svg = SheetPlanExporter.svg(plan, stock, [requirement], result);
    check(csv.indexOf("picking-part") >= 0 && csv.indexOf("cut") >= 0,
      "cut-list export includes part and cut identities");
    check(svg.indexOf("30 × 20 mm") >= 0 && svg.indexOf("not a machine toolpath") >= 0,
      "SVG labels dimensions and its planning-drawing status");

    var inchRecord = fixture();
    inchRecord.stockSpecs[0] = withStock(inchRecord.stockSpecs[0], null, "m", 0.1, 0.1, 0.018);
    inchRecord.plans[0] = withPlan(inchRecord.plans[0], SheetPlanValidator.stockFingerprint(inchRecord.stockSpecs[0]));
    var inchResult = SheetPlanValidator.validate(inchRecord.plans[0],
      inchRecord.stockSpecs[0],
      [inchRecord.requirements[0]]);
    check(inchResult.valid, "stock specifications may use a different supported unit");

    var customBase = fixture();
    customBase.stockSpecs[0] = withStock(customBase.stockSpecs[0], "shop-plywood");
    customBase.requirements[0] = withRequirement(customBase.requirements[0], "shop-plywood");
    customBase.plans[0] = withPlan(customBase.plans[0],
      SheetPlanValidator.stockFingerprint(customBase.stockSpecs[0]),
      SheetPlanValidator.captureRequirements([customBase.requirements[0]]));
    var customRecord:SheetProjectRecord = {
      schemaVersion: customBase.schemaVersion,
      stockSpecs: customBase.stockSpecs,
      requirements: customBase.requirements,
      plans: customBase.plans,
      stockPieces: customBase.stockPieces,
      executions: customBase.executions,
      customMaterials: [{
        id: "shop-plywood",
        name: "Shop plywood",
        visual: {baseColor: [0.7, 0.55, 0.34], metallic: 0, roughness: 0.7},
        physical: {density: 650, spec: "custom shop plywood", friction: 0.45}
      }]
    };
    var customRoundTrip = SheetProjectCodec.decode(SheetProjectCodec.encode(customRecord));
    var customMaterials:Array<MaterialDef> = customRoundTrip.customMaterials
      ?? throw new Exception("Missing custom materials");
    var customResult = SheetPlanValidator.validate(customRoundTrip.plans[0],
      customRoundTrip.stockSpecs[0],
      [customRoundTrip.requirements[0]],
      null,
      customRoundTrip.customMaterials);
    check(customResult.valid && customMaterials.length == 1,
      "project-local MaterialDef records survive persistence and resolve requirements");
  }

  static function invalidPlansAndStaleness():Void {
    var record = fixture();
    var bad = clone(record);
    bad.requirements[0] = withRequirement(bad.requirements[0], "aluminium");
    bad.plans[0] = withPlan(bad.plans[0], null, SheetPlanValidator.captureRequirements([bad.requirements[0]]));
    var result = SheetPlanValidator.validate(bad.plans[0], bad.stockSpecs[0], [bad.requirements[0]]);
    check(!result.valid && contains(result.messages, "material"), "incompatible sheet and part materials fail");

    bad = clone(record);
    bad.stockSpecs[0] = withStock(bad.stockSpecs[0], null, null, null, null, 1.2);
    bad.plans[0] = withPlan(bad.plans[0], SheetPlanValidator.stockFingerprint(bad.stockSpecs[0]));
    result = SheetPlanValidator.validate(bad.plans[0], bad.stockSpecs[0], [bad.requirements[0]]);
    check(!result.valid && contains(result.messages, "thickness"), "incompatible stock thickness fails");

    bad = clone(record);
    bad.plans[0].placements[0] = withPlacement(bad.plans[0].placements[0], -1);
    result = validateFirst(bad);
    check(!result.valid && contains(result.messages, "outside the usable"), "parts cannot cross the stock boundary");

    bad = clone(record);
    var original = bad.plans[0].placements[0];
    var duplicate:SheetPartPlacement = {
      id: "overlap-copy",
      requirementId: original.requirementId,
      x: original.x,
      y: original.y,
      width: original.width,
      height: original.height,
      rotation: original.rotation,
      regionId: original.regionId
    };
    bad.plans[0].placements.push(duplicate);
    result = validateFirst(bad);
    check(!result.valid && contains(result.messages, "overlap"), "overlapping placements fail validation");

    bad = clone(record);
    bad.requirements[0] = withRequirement(bad.requirements[0], null, null, [0]);
    bad.plans[0] = withPlan(bad.plans[0], null, SheetPlanValidator.captureRequirements([bad.requirements[0]]));
    bad.plans[0].placements[0] = withPlacement(bad.plans[0].placements[0], null, 90);
    result = validateFirst(bad);
    check(!result.valid && contains(result.messages, "rotation"), "disallowed part rotation fails validation");

    bad = clone(record);
    bad.plans[0].cuts[1] = withCutRegion(bad.plans[0].cuts[1], "left-lower-before-it-is-cut");
    result = validateFirst(bad);
    check(!result.valid && contains(result.messages, "not available at that step"),
      "a layout needs a supported ordered cut sequence");

    bad = clone(record);
    bad.requirements[0] = withRequirement(bad.requirements[0], null, 3.1);
    result = validateFirst(bad);
    check(!result.valid && contains(result.messages, "stale"),
      "changing part dimensions invalidates the prior requirement fingerprint");
  }

  static function requirementRevisionOwnership():Void {
    var inventory = new SheetInventory(fixture(), null);
    var requirement = inventory.requirement("req-a");
    var partRevision = requirement.partRevision, revision = requirement.revision;
    inventory.editRequirement("req-a", item -> {
      id: item.id,
      revision: item.revision,
      partId: item.partId,
      partRevision: item.partRevision,
      quantity: item.quantity,
      materialId: item.materialId,
      lengthUnit: item.lengthUnit,
      thickness: item.thickness,
      thicknessToleranceMinus: item.thicknessToleranceMinus,
      thicknessTolerancePlus: item.thicknessTolerancePlus,
      blankWidth: item.blankWidth + 0.1,
      blankHeight: item.blankHeight,
      widthToleranceMinus: item.widthToleranceMinus,
      widthTolerancePlus: item.widthTolerancePlus,
      heightToleranceMinus: item.heightToleranceMinus,
      heightTolerancePlus: item.heightTolerancePlus,
      allowedRotations: item.allowedRotations,
      directionConstraint: item.directionConstraint,
      shape: item.shape,
      allowedAngles: item.allowedAngles
    });
    var edited = inventory.requirement("req-a");
    check(edited.revision == revision + 1, "editing a blank requirement advances the requirement revision");
    check(edited.partRevision == partRevision,
      "editing a blank requirement preserves the referenced CAD part revision");
    var result = inventory.preview("plan-one");
    check(!result.valid && contains(result.messages, "stale"),
      "requirement edits still invalidate plans based on the previous requirement revision");
  }

  static function inventoryAtomicityAndRemnantReuse():Void {
    var path = "/tmp/materia-sheet-cut-" + std.process.Environment.id() + ".json";
    if (std.fs.Files.metadata(path).isOk()) std.fs.Files.delete(path).unwrap();
    try {
      var inventory = new SheetInventory(fixture(), path);
      inventory.registerSheet("sheet-a", "small-sheet");
      inventory.allocate("sheet-a", "plan-one");
      var savedBeforePreview = SheetProjectCodec.encode(inventory.record);
      var preview = inventory.preview("plan-one", "sheet-a");
      check(preview.valid && SheetProjectCodec.encode(inventory.record) == savedBeforePreview,
        "preview validates without changing inventory");
      var unchanged = SheetProjectCodec.encode(inventory.record);
      expectThrow(() -> inventory.execute("plan-one", "sheet-a", "exec-1", false), "confirmation");
      check(SheetProjectCodec.encode(inventory.record) == unchanged, "unconfirmed cutting leaves inventory unchanged");
      var first:SheetCutExecution = inventory.execute("plan-one", "sheet-a", "exec-1", true);
      check(first.blanks.length == 1 && first.remnantPieceIds.length == 2,
        "confirmed cut records one blank and two physical remnants");
      check(inventory.piece("sheet-a").state == "consumed", "source sheet is consumed on success");
      var reopened = SheetInventory.open(path);
      check(reopened.record.executions.length == 1 && reopened.piece("sheet-a").state == "consumed",
        "input and outputs persist together");
      var replay = reopened.execute("plan-one", "sheet-a", "exec-1", true);
      check(replay.id == "exec-1" && reopened.record.executions.length == 1, "repeating an execution ID is idempotent");
      expectThrow(() -> reopened.execute("plan-two", "sheet-a", "exec-1", true), "already used");

      var remnantId = "exec-1/remnant/right";
      reopened.allocate(remnantId, "plan-two");
      var secondPreview = reopened.preview("plan-two", remnantId);
      check(secondPreview.valid, "recorded remnant fits a second plan");
      var second = reopened.execute("plan-two", remnantId, "exec-2", true);
      check(second.blanks.length == 1 && reopened.piece(remnantId).state == "consumed",
        "remnant can be allocated and consumed by a second plan");
      reopened = SheetInventory.open(path);
      check(reopened.record.executions.length == 2 && reopened.record.stockPieces.length == 5,
        "reopened project retains the complete two-step stock history");
      reopened.allocate("exec-2/remnant/right-b", "plan-two");
      reopened.cancelAllocation("exec-2/remnant/right-b", "plan-two");
      check(reopened.piece("exec-2/remnant/right-b").state == "available",
        "cancelling an allocation releases the remnant");
    } catch (error:Exception) {
      if (std.fs.Files.metadata(path).isOk()) std.fs.Files.delete(path).unwrap();
      throw error;
    }
    if (std.fs.Files.metadata(path).isOk()) std.fs.Files.delete(path).unwrap();

    var changed = new SheetInventory(fixture(), null);
    changed.registerSheet("sheet-changed", "small-sheet");
    changed.allocate("sheet-changed", "plan-one");
    changed.record.stockPieces[0] = withPiece(changed.record.stockPieces[0], 9);
    expectThrow(() -> changed.execute("plan-one", "sheet-changed", "exec-changed", true),
      "changed after it was allocated");
    check(changed.record.executions.length == 0 && changed.piece("sheet-changed").state == "allocated",
      "a changed allocated source is rejected without creating outputs");

    var moved = new SheetInventory(fixture(), null);
    moved.registerSheet("sheet-moved", "small-sheet", null, null, null, null, null, "rack-a");
    moved.allocate("sheet-moved", "plan-one");
    moved.record.stockPieces[0] = withPiece(moved.record.stockPieces[0], null, "rack-b");
    expectThrow(() -> moved.execute("plan-one", "sheet-moved", "exec-moved", true),
      "changed after it was allocated");
    check(moved.record.executions.length == 0 && moved.piece("sheet-moved").state == "allocated",
      "moving stock after allocation also rejects execution atomically");

    var invalid = new SheetInventory(fixture(), null);
    invalid.registerSheet("sheet-invalid", "small-sheet");
    invalid.allocate("sheet-invalid", "plan-one");
    invalid.plan("plan-one").placements[0] = withPlacement(invalid.plan("plan-one").placements[0], -1);
    var before = SheetProjectCodec.encode(invalid.record);
    expectThrow(() -> invalid.execute("plan-one", "sheet-invalid", "exec-invalid", true), "failed validation");
    check(SheetProjectCodec.encode(invalid.record) == before,
      "failed validation leaves the complete inventory record unchanged");
  }

  static function undoAndCutReversal():Void {
    var path = "/tmp/materia-sheet-undo-" + std.process.Environment.id() + ".json";
    var inventory = new SheetInventory(fixture(), path);
    var kerf = inventory.plan("plan-one").kerf;
    function saved():SheetInventory return SheetInventory.open(path);
    try {
      check(inventory.undoLabel() == null && inventory.redoLabel() == null, "a new inventory has nothing to undo");
      function withKerf(plan:SheetCutPlan, value:Float):SheetCutPlan return {
        schemaVersion: plan.schemaVersion,
        id: plan.id,
        revision: plan.revision,
        stockSpecId: plan.stockSpecId,
        stockSpecRevision: plan.stockSpecRevision,
        stockSpecFingerprint: plan.stockSpecFingerprint,
        lengthUnit: plan.lengthUnit,
        kerf: value,
        edgeMargin: plan.edgeMargin,
        requirements: plan.requirements,
        placements: plan.placements,
        cuts: plan.cuts,
        retainedRegionIds: plan.retainedRegionIds,
        layout: plan.layout,
        batchId: plan.batchId,
        sheetIndex: plan.sheetIndex,
        nestGap: plan.nestGap,
        freePlacements: plan.freePlacements,
        remnants: plan.remnants
      };
      inventory.editPlan("plan-one", plan -> withKerf(plan, kerf + 0.01), "slider:kerf");
      inventory.editPlan("plan-one", plan -> withKerf(plan, kerf + 0.02), "slider:kerf");
      inventory.undo();
      near(saved().plan("plan-one").kerf, kerf, "one undo takes back a whole drag and saves it");
      check(inventory.undoLabel() == null, "a drag is one undo step");
      inventory.redo();
      near(saved().plan("plan-one").kerf, kerf + 0.02, "redo restores and saves the last value of the drag");
      inventory.editPlan("plan-one", plan -> withKerf(plan, kerf + 0.03), "slider:kerf");
      inventory.undo();
      near(inventory.plan("plan-one").kerf, kerf + 0.02, "a drag after redo is a step of its own");
      inventory.undo();
      inventory.registerSheet("sheet-a", "small-sheet");
      check(inventory.redoLabel() == null, "a new change drops the redo steps");

      expectThrow(() -> inventory.revertLastExecution(), "No cut");
      inventory.allocate("sheet-a", "plan-one");
      var allocated = SheetProjectCodec.encode(inventory.record);
      var cut = inventory.execute("plan-one", "sheet-a", "cut-1", true);
      inventory.undo();
      check(SheetProjectCodec.encode(inventory.record) == allocated, "undo takes back a recorded cut");
      inventory.redo();

      // Reverting works from the file alone, after the undo steps are gone.
      var reopened = saved();
      reopened.allocate(cut.remnantPieceIds[0], "plan-two");
      expectThrow(() -> reopened.revertLastExecution(), "already allocated");
      reopened.cancelAllocation(cut.remnantPieceIds[0], "plan-two");
      check(reopened.revertLastExecution().id == "cut-1", "the newest cut is reverted");
      check(SheetProjectCodec.encode(saved().record) == allocated,
        "reverting restores the allocated sheet and removes the cut and its remnants");
      _ = reopened.execute("plan-one", "sheet-a", "cut-2", true);
      check(reopened.piece("sheet-a").state == "consumed", "a reverted sheet can be cut again");
    } catch (error:Exception) {
      if (std.fs.Files.metadata(path).isOk()) std.fs.Files.delete(path).unwrap();
      throw error;
    }
    std.fs.Files.delete(path).unwrap();
  }

  static function validateFirst(record:SheetProjectRecord):SheetPlanValidation return SheetPlanValidator.validate(record.plans[0],
    record.stockSpecs[0],
    [record.requirements[0]]);

  static function fixture():SheetProjectRecord {
    var stock:SheetStockSpec = {
      id: "small-sheet",
      revision: 1,
      materialId: "plywood-birch",
      lengthUnit: "cm",
      width: 10,
      height: 10,
      thickness: 1.8
    };
    var first:SheetPartRequirement = {
      id: "req-a",
      revision: 1,
      partId: "picking-part",
      partRevision: 1,
      quantity: 1,
      materialId: "plywood-birch",
      lengthUnit: "cm",
      thickness: 1.8,
      thicknessToleranceMinus: 0.03,
      thicknessTolerancePlus: 0.03,
      blankWidth: 3,
      blankHeight: 2,
      widthToleranceMinus: 0.05,
      widthTolerancePlus: 0.05,
      heightToleranceMinus: 0.05,
      heightTolerancePlus: 0.05,
      allowedRotations: [0, 90],
      directionConstraint: "free"
    };
    var second:SheetPartRequirement = {
      id: "req-b",
      revision: 1,
      partId: "remnant-part",
      partRevision: 1,
      quantity: 1,
      materialId: "plywood-birch",
      lengthUnit: "mm",
      thickness: 18,
      thicknessToleranceMinus: 0.3,
      thicknessTolerancePlus: 0.3,
      blankWidth: 20,
      blankHeight: 20,
      widthToleranceMinus: 0.5,
      widthTolerancePlus: 0.5,
      heightToleranceMinus: 0.5,
      heightTolerancePlus: 0.5,
      allowedRotations: [0],
      directionConstraint: "free"
    };
    var firstPlan:SheetCutPlan = {
      schemaVersion: 1,
      id: "plan-one",
      revision: 1,
      stockSpecId: stock.id,
      stockSpecRevision: stock.revision,
      stockSpecFingerprint: SheetPlanValidator.stockFingerprint(stock),
      lengthUnit: "mm",
      kerf: 2,
      edgeMargin: 5,
      requirements: SheetPlanValidator.captureRequirements([first]),
      placements: [{
        id: "blank-a",
        requirementId: first.id,
        x: 5,
        y: 5,
        width: 30,
        height: 20,
        rotation: 0,
        regionId: "part-a"
      }],
      cuts: [
        {id: "cut-1",
          regionId: "stock", axis: "vertical", position: 30, firstRegionId: "left", secondRegionId: "right"},
        {
          id: "cut-2",
          regionId: "left",
          axis: "horizontal",
          position: 20,
          firstRegionId: "part-a",
          secondRegionId: "drop-a"
        }
      ],
      retainedRegionIds: ["drop-a", "right"]
    };
    var secondPlan:SheetCutPlan = {
      schemaVersion: 1,
      id: "plan-two",
      revision: 1,
      stockSpecId: stock.id,
      stockSpecRevision: stock.revision,
      stockSpecFingerprint: SheetPlanValidator.stockFingerprint(stock),
      lengthUnit: "mm",
      kerf: 2,
      edgeMargin: 2,
      requirements: SheetPlanValidator.captureRequirements([second]),
      placements: [{
        id: "blank-b",
        requirementId: second.id,
        x: 2,
        y: 2,
        width: 20,
        height: 20,
        rotation: 0,
        regionId: "part-b"
      }],
      cuts: [
        {
          id: "cut-b1",
          regionId: "stock",
          axis: "vertical",
          position: 20,
          firstRegionId: "column",
          secondRegionId: "right-b"
        },
        {
          id: "cut-b2",
          regionId: "column",
          axis: "horizontal",
          position: 20,
          firstRegionId: "part-b",
          secondRegionId: "drop-b"
        }
      ],
      retainedRegionIds: ["drop-b", "right-b"]
    };
    return {
      schemaVersion: 1,
      stockSpecs: [stock],
      requirements: [first, second],
      plans: [firstPlan, secondPlan],
      stockPieces: [],
      executions: []
    };
  }

  static function withStock(s:SheetStockSpec, ?materialId:String, ?lengthUnit:String, ?width:Float, ?height:Float,
      ?thickness:Float):SheetStockSpec return {
        id: s.id,
        revision: s.revision,
        materialId: materialId != null ? materialId : s.materialId,
        lengthUnit: lengthUnit != null ? lengthUnit : s.lengthUnit,
        width: width != null ? width : s.width,
        height: height != null ? height : s.height,
        thickness: thickness != null ? thickness : s.thickness,
        supplier: s.supplier,
        supplierCode: s.supplierCode
      };
  static function withRequirement(r:SheetPartRequirement, ?materialId:String, ?blankWidth:Float,
      ?allowedRotations:Array<Int>):SheetPartRequirement return {
        id: r.id,
        revision: r.revision,
        partId: r.partId,
        partRevision: r.partRevision,
        quantity: r.quantity,
        materialId: materialId != null ? materialId : r.materialId,
        lengthUnit: r.lengthUnit,
        thickness: r.thickness,
        thicknessToleranceMinus: r.thicknessToleranceMinus,
        thicknessTolerancePlus: r.thicknessTolerancePlus,
        blankWidth: blankWidth != null ? blankWidth : r.blankWidth,
        blankHeight: r.blankHeight,
        widthToleranceMinus: r.widthToleranceMinus,
        widthTolerancePlus: r.widthTolerancePlus,
        heightToleranceMinus: r.heightToleranceMinus,
        heightTolerancePlus: r.heightTolerancePlus,
        allowedRotations: allowedRotations != null ? allowedRotations : r.allowedRotations,
        directionConstraint: r.directionConstraint,
        shape: r.shape,
        allowedAngles: r.allowedAngles
      };
  static function withPlan(p:SheetCutPlan, ?stockSpecFingerprint:String,
      ?requirements:Array<materia.sheet.SheetRequirementReference>):SheetCutPlan return {
        schemaVersion: p.schemaVersion,
        id: p.id,
        revision: p.revision,
        stockSpecId: p.stockSpecId,
        stockSpecRevision: p.stockSpecRevision,
        stockSpecFingerprint: stockSpecFingerprint != null ? stockSpecFingerprint : p.stockSpecFingerprint,
        lengthUnit: p.lengthUnit,
        kerf: p.kerf,
        edgeMargin: p.edgeMargin,
        requirements: requirements != null ? requirements : p.requirements,
        placements: p.placements,
        cuts: p.cuts,
        retainedRegionIds: p.retainedRegionIds,
        layout: p.layout,
        batchId: p.batchId,
        sheetIndex: p.sheetIndex,
        nestGap: p.nestGap,
        freePlacements: p.freePlacements,
        remnants: p.remnants
      };
  static function withPlacement(p:SheetPartPlacement, ?x:Float, ?rotation:Int):SheetPartPlacement return {
    id: p.id,
    requirementId: p.requirementId,
    x: x != null ? x : p.x,
    y: p.y,
    width: p.width,
    height: p.height,
    rotation: rotation != null ? rotation : p.rotation,
    regionId: p.regionId
  };
  static function withCutRegion(c:materia.sheet.SheetCut, regionId:String):materia.sheet.SheetCut return {
    id: c.id,
    regionId: regionId,
    axis: c.axis,
    position: c.position,
    firstRegionId: c.firstRegionId,
    secondRegionId: c.secondRegionId
  };
  static function withPiece(p:materia.sheet.StockPiece, ?width:Float,
      ?location:String):materia.sheet.StockPiece return {
        id: p.id,
        stockSpecId: p.stockSpecId,
        materialId: p.materialId,
        lengthUnit: p.lengthUnit,
        width: width != null ? width : p.width,
        height: p.height,
        thickness: p.thickness,
        state: p.state,
        batch: p.batch,
        location: location != null ? location : p.location,
        parentPieceId: p.parentPieceId,
        sourceExecutionId: p.sourceExecutionId,
        allocationPlanId: p.allocationPlanId,
        allocationFingerprint: p.allocationFingerprint
      };
  static function clone(record:SheetProjectRecord):SheetProjectRecord return SheetProjectCodec.decode(SheetProjectCodec.encode(record));
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  static function near(value:Float, expected:Float, message:String):Void check(Math.abs(value - expected) < 0.00001,
    '$message (expected $expected, got $value)');
  static function contains(items:Array<String>, needle:String):Bool {
    for (item in items) if (item.indexOf(needle) >= 0) return true;
    return false;
  }
  static function expectThrow(action:Void->Void, text:String):Void {
    var thrown = false;
    try {
      action();
    } catch (error:Exception) {
      thrown = true;
      if ('$error'.indexOf(text) < 0) throw 'Expected "$text", got: ' + '$error';
    }
    check(thrown, 'operation throws "$text"');
  }
}
