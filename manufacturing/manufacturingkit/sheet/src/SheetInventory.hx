package materia.sheet;

import materia.project.AtomicWrite;
import materia.project.CanonicalJson;
import materia.sheet.SheetCutExecution.SheetBlankOutput;
import materia.sheet.SheetPlanValidator;
import std.Observable;

/** A record to go back to, and the change that left it. Edits with one `key` in a row share a step. */
private typedef SheetInventoryStep = {
  var label:String;
  var record:SheetProjectRecord;
  var key:Null<String>;
}

/** Optional physical measurements and storage metadata when registering a sheet. */
typedef SheetRegistrationOptions = {
  ?width:Float,
  ?height:Float,
  ?thickness:Float,
  ?lengthUnit:String,
  ?batch:String,
  ?location:String
}

/**
 * Local, atomic inventory workflow for registering, allocating, previewing and executing cuts. Every change is saved at
 * once and replaces `record`, so a view that reads `record` follows every change, undo and redo.
 */
class SheetInventory implements Observable {
  static inline final MAX_UNDO_STEPS = 100;

  public private(set) var record:SheetProjectRecord;
  public private(set) var path:Null<String>;

  final undoSteps:Array<SheetInventoryStep> = [];
  final redoSteps:Array<SheetInventoryStep> = [];

  public function new(record:SheetProjectRecord, path:Null<String>) {
    this.record = SheetProjectCodec.decode(SheetProjectCodec.encode(record));
    this.path = path == null ? null : absolutePath(path);
  }

  public static function open(path:String):SheetInventory {
    final text = switch std.fs.Files.readText(path) {
      case Ok(content): content;
      case Err(e): throw 'Cannot read sheet inventory "$path": ${e.describe()}';
    };
    return SheetInventory(SheetProjectCodec.decode(text), path);
  }

  public function save(?destination:String):Void {
    final target = destination == null ? path : absolutePath(destination);
    if (target == null) throw "Sheet inventory has no save path";
    AtomicWrite.text(target, SheetProjectCodec.encode(record));
    path = target;
  }

  public function stockSpec(id:String):SheetStockSpec {
    for (item in record.stockSpecs) {
      if (item.id == id) return item;
    }
    throw 'Unknown sheet stock specification "$id"';
  }

  public function requirement(id:String):SheetPartRequirement {
    for (item in record.requirements) {
      if (item.id == id) return item;
    }
    throw 'Unknown sheet part requirement "$id"';
  }

  public function plan(id:String):SheetCutPlan {
    for (item in record.plans) {
      if (item.id == id) return item;
    }
    throw 'Unknown sheet cut plan "$id"';
  }

  public function piece(id:String):StockPiece {
    for (item in record.stockPieces) {
      if (item.id == id) return item;
    }
    throw 'Unknown physical stock piece "$id"';
  }

  /** Registration changes inventory only after the complete candidate record validates. */
  public function registerSheet(id:String, stockSpecId:String, ?options:SheetRegistrationOptions):StockPiece {
    final spec = stockSpec(stockSpecId);
    for (item in record.stockPieces) {
      if (item.id == id) throw 'Duplicate physical stock ID "$id"';
    }
    final created:StockPiece = {
      id: id,
      stockSpecId: spec.id,
      materialId: spec.materialId,
      lengthUnit: options?.lengthUnit ?? spec.lengthUnit,
      width: options?.width ?? spec.width,
      height: options?.height ?? spec.height,
      thickness: options?.thickness ?? spec.thickness,
      state: "available",
      batch: options?.batch,
      location: options?.location
    };
    final next = cloneRecord(record);
    next.stockPieces.push(created);
    commit(next, 'Register $id');
    return piece(id);
  }

  public function allocate(pieceId:String, planId:String):Void {
    final source = piece(pieceId);
    final targetPlan = plan(planId);
    if (source.stockSpecId != targetPlan.stockSpecId) throw 'Stock piece "$pieceId" does not match plan "$planId"';
    if (source.state == "allocated" && source.allocationPlanId == targetPlan.id) return;
    if (source.state != "available") throw 'Stock piece "$pieceId" is not available';
    final next = cloneRecord(record);
    final index = findPieceIndex(next, pieceId);
    final candidate = next.stockPieces[index];
    next.stockPieces[index] = withPieceState(candidate, "allocated", targetPlan.id, sourceFingerprint(source));
    commit(next, 'Allocate $pieceId');
  }

  public function cancelAllocation(pieceId:String, planId:String):Void {
    final source = piece(pieceId);
    if (source.state != "allocated"
      || source.allocationPlanId != planId) {
      throw 'Stock piece "$pieceId" is not allocated to plan "$planId"';
    }
    final next = cloneRecord(record);
    final index = findPieceIndex(next, pieceId);
    final candidate = next.stockPieces[index];
    next.stockPieces[index] = withPieceState(candidate, "available", null, null);
    commit(next, 'Release $pieceId');
  }

  /** Persist a manual layout edit and advance its plan revision. Edits in a row with one `coalesceKey` undo together. */
  public function editPlan(planId:String, edit:(SheetCutPlan) -> SheetCutPlan, ?coalesceKey:String):Void {
    final next = cloneRecord(record);
    var index = -1;
    for (i in 0...next.plans.length) {
      if (next.plans[i].id == planId) index = i;
    }
    if (index < 0) throw 'Unknown sheet cut plan "$planId"';
    final selected:SheetCutPlan = edit(next.plans[index]);
    next.plans[index] = withPlan(selected,
      selected.revision + 1,
      selected.stockSpecRevision,
      selected.stockSpecFingerprint,
      selected.requirements);
    commit(next, 'Edit $planId', coalesceKey);
  }

  /** Persist changed part requirements. Existing plan fingerprints then report as stale. */
  public function editRequirement(requirementId:String, edit:(SheetPartRequirement) -> SheetPartRequirement,
      ?coalesceKey:String):Void {
    final next = cloneRecord(record);
    var index = -1;
    for (i in 0...next.requirements.length) {
      if (next.requirements[i].id == requirementId) index = i;
    }
    if (index < 0) throw 'Unknown sheet part requirement "$requirementId"';
    final selected:SheetPartRequirement = edit(next.requirements[index]);
    next.requirements[index] = withRequirementRevision(selected, selected.revision + 1);
    commit(next, 'Edit $requirementId', coalesceKey);
  }

  /** Accept current stock and part revisions as the new basis for a cut plan. */
  public function revalidatePlan(planId:String):Void {
    final next = cloneRecord(record);
    var index = -1;
    for (i in 0...next.plans.length) {
      if (next.plans[i].id == planId) index = i;
    }
    if (index < 0) throw 'Unknown sheet cut plan "$planId"';
    final target = next.plans[index];
    final stock = stockSpec(target.stockSpecId);
    final current:Array<SheetPartRequirement> = [];
    for (reference in target.requirements) current.push(requirement(reference.id));
    next.plans[index] = withPlan(target,
      target.revision + 1,
      stock.revision,
      SheetPlanValidator.stockFingerprint(stock),
      SheetPlanValidator.captureRequirements(current));
    commit(next, 'Refresh $planId');
  }

  /** Preview is side-effect free and recomputes every material, dimension, and cut check. */
  public function preview(planId:String, ?pieceId:String):SheetPlanValidation {
    final targetPlan = plan(planId);
    final stock = stockSpec(targetPlan.stockSpecId);
    final requirements = [for (reference in targetPlan.requirements) requirement(reference.id)];
    final source:Null<StockPiece> = pieceId == null || pieceId == "" ? null : piece(pieceId);
    final result = SheetPlanValidator.validate(targetPlan, stock, requirements, source, record.customMaterials);
    if (source != null
      && (source.state == "consumed" || (source.state == "allocated" && source.allocationPlanId != planId))) {
      final messages = result.messages.copy();
      messages.push('Stock piece "${source.id}" is unavailable for this plan');
      return {
        valid: false,
        messages: messages,
        regions: result.regions,
        cutLines: result.cutLines,
        kerfLossAreaMm2: result.kerfLossAreaMm2,
        marginWasteAreaMm2: result.marginWasteAreaMm2,
        discardedAreaMm2: result.discardedAreaMm2,
        retainedAreaMm2: result.retainedAreaMm2,
        partAreaMm2: result.partAreaMm2,
        sourceAreaMm2: result.sourceAreaMm2,
        areaBalanceErrorMm2: result.areaBalanceErrorMm2
      };
    }
    return result;
  }

  /** Confirmed execution consumes the allocated source and creates all outputs in one atomic save. */
  public function execute(planId:String, pieceId:String, executionId:String, confirmed:Bool):SheetCutExecution {
    if (!confirmed) throw "Cut completion needs explicit confirmation";
    if (executionId == null || executionId.trim() == "") throw "Cut execution needs a unique ID";
    final targetPlan = plan(planId);
    final source = piece(pieceId);
    if (targetPlan.schemaVersion
      == 2) {
      throw "Free-form nesting is a layout; confirmed inventory execution needs its qualified CNC cut sequence";
    }
    final validation = preview(planId, pieceId);
    final currentRequirements = [for (reference in targetPlan.requirements) requirement(reference.id)];
    final fingerprint = executionFingerprint(targetPlan, source, currentRequirements);
    for (existing in record.executions) {
      if (existing.id == executionId) {
        if (existing.planId != planId || existing.consumedPieceId != pieceId || existing.planFingerprint
          != fingerprint) {
          throw 'Execution ID "$executionId" was already used for different cutting details';
        }
        return existing;
      }
    }
    if (source.state != "allocated" || source.allocationPlanId
      != targetPlan.id) {
      throw 'Stock piece "$pieceId" must be allocated to plan "$planId" before execution';
    }
    if (source.allocationFingerprint
      != sourceFingerprint(source)) {
      throw 'Stock piece "$pieceId" changed after it was allocated';
    }
    if (!validation.valid) throw "Cut plan failed validation: " + validation.messages.join("; ");

    final next = cloneRecord(record);
    final nextIndex = findPieceIndex(next, pieceId);
    final nextSource = next.stockPieces[nextIndex];
    next.stockPieces[nextIndex] = withPieceState(nextSource, "consumed", null, null);
    final requirements = Map<String, SheetPartRequirement>();
    for (item in currentRequirements) requirements.set(item.id, item);
    final blanks:Array<SheetBlankOutput> = [];
    for (placement in targetPlan.placements) {
      final requirement = requirements.get(placement.requirementId);
      if (requirement == null) throw 'Missing requirement "${placement.requirementId}" during execution';
      blanks.push({
        id: '$executionId/${placement.id}',
        placementId: placement.id,
        requirementId: requirement.id,
        partId: requirement.partId,
        partRevision: requirement.partRevision,
        sourcePieceId: pieceId,
        sourceStockSpecId: source.stockSpecId,
        widthMm: SheetPlanValidator.millimetres(placement.width, targetPlan.lengthUnit),
        heightMm: SheetPlanValidator.millimetres(placement.height, targetPlan.lengthUnit),
        thicknessMm: SheetPlanValidator.millimetres(source.thickness, source.lengthUnit),
        materialId: requirement.materialId
      });
    }
    final remnantIds:Array<String> = [];
    for (region in validation.regions) {
      if (region.retained) {
        final remnantId = '$executionId/remnant/${region.id}';
        remnantIds.push(remnantId);
        next.stockPieces.push({
          id: remnantId,
          stockSpecId: source.stockSpecId,
          materialId: source.materialId,
          lengthUnit: "mm",
          width: region.widthMm,
          height: region.heightMm,
          thickness: SheetPlanValidator.millimetres(source.thickness, source.lengthUnit),
          state: "available",
          location: source.location,
          parentPieceId: source.id,
          sourceExecutionId: executionId
        });
      }
    }
    final execution:SheetCutExecution = {
      id: executionId,
      planId: targetPlan.id,
      planRevision: targetPlan.revision,
      planFingerprint: fingerprint,
      consumedPieceId: pieceId,
      blanks: blanks,
      remnantPieceIds: remnantIds,
      kerfLossAreaMm2: validation.kerfLossAreaMm2,
      marginWasteAreaMm2: validation.marginWasteAreaMm2,
      discardedAreaMm2: Math.max(0, validation.discardedAreaMm2 - validation.marginWasteAreaMm2),
      completedAtUnixMilliseconds: std.time.DateTime.now().unixSeconds() * 1000.0
    };
    next.executions.push(execution);
    commit(next, 'Record $executionId');
    return execution;
  }

  /** Takes back the newest recorded cut: its source is allocated to the plan again and its remnants are removed. */
  public function revertLastExecution():SheetCutExecution {
    if (record.executions.length == 0) throw "No cut has been recorded";
    final last = record.executions[record.executions.length - 1];
    for (id in last.remnantPieceIds) {
      if (piece(id).state != "available")
        throw 'Remnant "$id" is already ${piece(id).state}. Release it before reverting the cut';
    }
    final next = cloneRecord(record);
    _ = next.executions.pop();
    for (id in last.remnantPieceIds) next.stockPieces.splice(findPieceIndex(next, id), 1);
    final index = findPieceIndex(next, last.consumedPieceId);
    final source = next.stockPieces[index];
    next.stockPieces[index] = withPieceState(source, "allocated", last.planId, sourceFingerprint(source));
    commit(next, 'Revert ${last.id}');
    return last;
  }

  /** What `undo` would take back, or null. */
  public function undoLabel():Null<String>
    return undoSteps.length == 0 ? null : undoSteps[undoSteps.length - 1].label;

  /** What `redo` would repeat, or null. */
  public function redoLabel():Null<String>
    return redoSteps.length == 0 ? null : redoSteps[redoSteps.length - 1].label;

  /** Restores and saves the record from before the newest change. */
  public function undo():Void travel(undoSteps, redoSteps);

  /** Restores and saves the record the last `undo` left. */
  public function redo():Void travel(redoSteps, undoSteps);

  function travel(from:Array<SheetInventoryStep>, to:Array<SheetInventoryStep>):Void {
    if (from.length == 0) return;
    final step = from[from.length - 1];
    final left = record;
    install(step.record);
    _ = from.pop();
    // Without a key, a later edit of the same field starts a step of its own.
    to.push({label: step.label, record: left, key: null});
  }

  function commit(next:SheetProjectRecord, label:String, ?key:String):Void {
    final before = record;
    install(next);
    redoSteps.truncate(0);
    if (key != null && undoSteps.length > 0 && undoSteps[undoSteps.length - 1].key == key) return;
    undoSteps.push({label: label, record: before, key: key});
    if (undoSteps.length > MAX_UNDO_STEPS) _ = undoSteps.shift();
  }

  function install(next:SheetProjectRecord):Void {
    SheetProjectCodec.validate(next);
    if (path != null) AtomicWrite.text(path, SheetProjectCodec.encode(next));
    record = next;
  }

  static function cloneRecord(value:SheetProjectRecord):SheetProjectRecord return SheetProjectCodec.decode(SheetProjectCodec.encode(value));

  static function absolutePath(value:String):String return materia.project.LaunchPaths
    .normalize(std.fs.Path.of(value).isAbsolute()
    ? value : std.fs.Path.of(std.fs.Files.workingDirectory().toString()).join(value).toString());

  static function findPieceIndex(value:SheetProjectRecord, id:String):Int {
    for (i in 0...value.stockPieces.length) {
      if (value.stockPieces[i].id == id) return i;
    }
    throw 'Unknown physical stock piece "$id"';
  }

  static function withPieceState(source:StockPiece,
      state:String,
      allocationPlanId:Null<String>,
      allocationFingerprint:Null<String>):StockPiece return {
        id: source.id,
        stockSpecId: source.stockSpecId,
        materialId: source.materialId,
        lengthUnit: source.lengthUnit,
        width: source.width,
        height: source.height,
        thickness: source.thickness,
        state: state,
        batch: source.batch,
        location: source.location,
        parentPieceId: source.parentPieceId,
        sourceExecutionId: source.sourceExecutionId,
        allocationPlanId: allocationPlanId,
        allocationFingerprint: allocationFingerprint
      };

  static function withPlan(source:SheetCutPlan,
      revision:Int,
      stockSpecRevision:Int,
      stockSpecFingerprint:String,
      requirements:Array<SheetRequirementReference>):SheetCutPlan return {
        schemaVersion: source.schemaVersion,
        id: source.id,
        revision: revision,
        stockSpecId: source.stockSpecId,
        stockSpecRevision: stockSpecRevision,
        stockSpecFingerprint: stockSpecFingerprint,
        lengthUnit: source.lengthUnit,
        kerf: source.kerf,
        edgeMargin: source.edgeMargin,
        requirements: requirements,
        placements: source.placements,
        cuts: source.cuts,
        retainedRegionIds: source.retainedRegionIds,
        layout: source.layout,
        batchId: source.batchId,
        sheetIndex: source.sheetIndex,
        nestGap: source.nestGap,
        freePlacements: source.freePlacements,
        remnants: source.remnants
      };

  static function withRequirementRevision(source:SheetPartRequirement, revision:Int):SheetPartRequirement return {
    id: source.id,
    revision: revision,
    partId: source.partId,
    partRevision: source.partRevision,
    quantity: source.quantity,
    materialId: source.materialId,
    lengthUnit: source.lengthUnit,
    thickness: source.thickness,
    thicknessToleranceMinus: source.thicknessToleranceMinus,
    thicknessTolerancePlus: source.thicknessTolerancePlus,
    blankWidth: source.blankWidth,
    blankHeight: source.blankHeight,
    widthToleranceMinus: source.widthToleranceMinus,
    widthTolerancePlus: source.widthTolerancePlus,
    heightToleranceMinus: source.heightToleranceMinus,
    heightTolerancePlus: source.heightTolerancePlus,
    allowedRotations: source.allowedRotations,
    directionConstraint: source.directionConstraint,
    shape: source.shape,
    allowedAngles: source.allowedAngles
  };

  static function executionFingerprint(plan:SheetCutPlan,
      source:StockPiece, requirements:Array<SheetPartRequirement>):String {
    final requirementFingerprints:Array<String> = [];
    for (item in requirements) requirementFingerprints.push(SheetPlanValidator.requirementFingerprint(item));
    final stableSource = sourceFingerprint(source);
    return CanonicalJson.digest({
      plan: plan,
      source: stableSource,
      requirements: requirementFingerprints
    });
  }

  static function sourceFingerprint(source:StockPiece):String return CanonicalJson.digest({
    id: source.id,
    stockSpecId: source.stockSpecId,
    materialId: source.materialId,
    lengthUnit: source.lengthUnit,
    width: source.width,
    height: source.height,
    thickness: source.thickness,
    batch: source.batch,
    location: source.location,
    parentPieceId: source.parentPieceId,
    sourceExecutionId: source.sourceExecutionId
  });

}
