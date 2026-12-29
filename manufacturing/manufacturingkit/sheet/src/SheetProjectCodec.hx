package materia.sheet;

import materia.material.MaterialDef;
import materia.material.MaterialLibrary;
import materia.project.CanonicalJson;
import materia.sheet.SheetPolygon.SheetPoint;
import materia.spatial.LengthUnit;
import std.Int64;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Versioned JSON codec for authored sheet plans and separate physical inventory history. */
class SheetProjectCodec {
  public static inline final VERSION:Int = 1;
  public static inline final FORMAT:String = "materia.sheet-project";

  public static function empty():SheetProjectRecord return {
    schemaVersion: VERSION,
    stockSpecs: [],
    requirements: [],
    plans: [],
    stockPieces: [],
    executions: []
  };

  public static function encode(record:SheetProjectRecord):String {
    validate(record);
    return Json.print(JsonValue.Object(JsonObject.of([
      JsonField("format", JsonValue.Text(FORMAT)),
      JsonField("version", JsonValue.Integer(Int64.ofInt(VERSION))),
      JsonField("project", CanonicalJson.toJsonValue(record))
    ])), "\t") + "\n";
  }

  public static function decode(text:String):SheetProjectRecord {
    final root = switch Json.parse(text) {
      case Ok(parsed):
        parsed.asObject();
      case Err(error):
        throw "Could not parse sheet project: " + '$error';
    };
    if (root == null) throw "Unsupported sheet project format or version";
    if (textField(root,
      "format") != FORMAT || intField(root, "version") != VERSION) {
      throw "Unsupported sheet project format or version";
    }
    final raw = objectField(root, "project");
    var customMaterials:Null<Array<MaterialDef>> = null;
    final rawCustom = raw.field("customMaterials");
    if (rawCustom != null && rawCustom != JsonValue.Null) {
      customMaterials = [for (item in arrayField(raw,
        "customMaterials")) decodeMaterial(asObject(item, "customMaterials"))];
    }
    final schemaVersion = intField(raw, "schemaVersion");
    final stockSpecs = [for (item in arrayField(raw, "stockSpecs")) decodeStock(asObject(item, "stockSpecs"))];
    final requirements =
      [for (item in arrayField(raw, "requirements")) decodeRequirement(asObject(item, "requirements"))];
    final plans = [for (item in arrayField(raw, "plans")) decodePlan(asObject(item, "plans"))];
    final stockPieces = [for (item in arrayField(raw, "stockPieces")) decodePiece(asObject(item, "stockPieces"))];
    final executions = [for (item in arrayField(raw, "executions")) decodeExecution(asObject(item, "executions"))];
    final record:SheetProjectRecord = customMaterials != null ? {
      schemaVersion: schemaVersion,
      stockSpecs: stockSpecs,
      requirements: requirements,
      plans: plans,
      stockPieces: stockPieces,
      executions: executions,
      customMaterials: customMaterials
    } : {
      schemaVersion: schemaVersion,
      stockSpecs: stockSpecs,
      requirements: requirements,
      plans: plans,
      stockPieces: stockPieces,
      executions: executions
    };
    validate(record);
    return record;
  }

  static function decodeStock(value:JsonObject):SheetStockSpec {
    final supplier = optionalText(value, "supplier");
    final supplierCode = optionalText(value, "supplierCode");
    return {
      id: textField(value, "id"),
      revision: intField(value, "revision"),
      materialId: textField(value, "materialId"),
      lengthUnit: textField(value, "lengthUnit"),
      width: numberField(value, "width"),
      height: numberField(value, "height"),
      thickness: numberField(value, "thickness"),
      supplier: supplier,
      supplierCode: supplierCode
    };
  }

  static function decodeRequirement(value:JsonObject):SheetPartRequirement {
    final rawShape = value.field("shape");
    final angles = value.field("allowedAngles");
    return {
      id: textField(value, "id"),
      revision: intField(value, "revision"),
      partId: textField(value, "partId"),
      partRevision: intField(value, "partRevision"),
      quantity: intField(value, "quantity"),
      materialId: textField(value, "materialId"),
      lengthUnit: textField(value, "lengthUnit"),
      thickness: numberField(value, "thickness"),
      thicknessToleranceMinus: numberField(value, "thicknessToleranceMinus"),
      thicknessTolerancePlus: numberField(value, "thicknessTolerancePlus"),
      blankWidth: numberField(value, "blankWidth"),
      blankHeight: numberField(value, "blankHeight"),
      widthToleranceMinus: numberField(value, "widthToleranceMinus"),
      widthTolerancePlus: numberField(value, "widthTolerancePlus"),
      heightToleranceMinus: numberField(value, "heightToleranceMinus"),
      heightTolerancePlus: numberField(value, "heightTolerancePlus"),
      allowedRotations: [for (item in arrayField(value, "allowedRotations")) integerValue(item, "allowedRotations")],
      directionConstraint: textField(value, "directionConstraint"),
      shape: rawShape != null && rawShape != JsonValue.Null ? decodeShape(rawShape) : null,
      allowedAngles: angles != null && angles != JsonValue.Null ? floatArray(angles) : null
    };
  }

  static function decodePlan(value:JsonObject):SheetCutPlan {
    final schemaVersion = intField(value, "schemaVersion");
    final id = textField(value, "id");
    final revision = intField(value, "revision");
    final stockSpecId = textField(value, "stockSpecId");
    final stockSpecRevision = intField(value, "stockSpecRevision");
    final stockSpecFingerprint = textField(value, "stockSpecFingerprint");
    final lengthUnit = textField(value, "lengthUnit");
    final kerf = numberField(value, "kerf");
    final edgeMargin = numberField(value, "edgeMargin");
    final requirements = [for (itemValue in arrayField(value, "requirements")) {
      final item = asObject(itemValue, "requirements");
      {
        id: textField(item, "id"),
        revision: intField(item, "revision"),
        fingerprint: textField(item, "fingerprint")
      };
    }];
    final placements = [for (itemValue in arrayField(value, "placements")) {
      final item = asObject(itemValue, "placements");
      {
        id: textField(item, "id"),
        requirementId: textField(item, "requirementId"),
        x: numberField(item, "x"),
        y: numberField(item, "y"),
        width: numberField(item, "width"),
        height: numberField(item, "height"),
        rotation: intField(item, "rotation"),
        regionId: textField(item, "regionId")
      };
    }];
    final cuts = [for (itemValue in arrayField(value, "cuts")) {
      final item = asObject(itemValue, "cuts");
      {
        id: textField(item, "id"),
        regionId: textField(item, "regionId"),
        axis: textField(item, "axis"),
        position: numberField(item, "position"),
        firstRegionId: textField(item, "firstRegionId"),
        secondRegionId: textField(item, "secondRegionId")
      };
    }];
    final retainedRegionIds = [for (item in arrayField(value, "retainedRegionIds")) textValue(item,
      "retainedRegionIds")];
    if (schemaVersion == 2) {
      return {schemaVersion: schemaVersion,
        id: id,
        revision: revision,
        stockSpecId: stockSpecId,
        stockSpecRevision: stockSpecRevision,
        stockSpecFingerprint: stockSpecFingerprint,
        lengthUnit: lengthUnit,
        kerf: kerf,
        edgeMargin: edgeMargin,
        requirements: requirements,
        placements: placements,
        cuts: cuts,
        retainedRegionIds: retainedRegionIds,
        layout: textField(value, "layout"),
        batchId: textField(value, "batchId"),
        sheetIndex: intField(value, "sheetIndex"),
        nestGap: numberField(value, "nestGap"),
        freePlacements: [for (pValue in arrayField(value, "freePlacements")) {
          final p = asObject(pValue, "freePlacements");
          {
            id: textField(p, "id"),
            requirementId: textField(p, "requirementId"),
            x: numberField(p, "x"),
            y: numberField(p, "y"),
            angle: numberField(p, "angle"),
            loops: decodeShape(field(p, "loops"))
          };
        }],
          remnants: [for (rValue in arrayField(value, "remnants")) {
        final r = asObject(rValue, "remnants");
        {
          id: textField(r, "id"),
          x: numberField(r, "x"),
          y: numberField(r, "y"),
          width: numberField(r, "width"),
          height: numberField(r, "height")
        };
      }]};
    }
    final fp = value.field("freePlacements");
    final lay = value.field("layout");
    if ((fp != null && fp != JsonValue.Null) || (lay != null && lay != JsonValue.Null))
      throw "Legacy sheet plan cannot contain free-form geometry";
    return {
      schemaVersion: schemaVersion,
      id: id,
      revision: revision,
      stockSpecId: stockSpecId,
      stockSpecRevision: stockSpecRevision,
      stockSpecFingerprint: stockSpecFingerprint,
      lengthUnit: lengthUnit,
      kerf: kerf,
      edgeMargin: edgeMargin,
      requirements: requirements,
      placements: placements,
      cuts: cuts,
      retainedRegionIds: retainedRegionIds
    };
  }

  static function decodeShape(value:JsonValue):materia.sheet.SheetPolygon.SheetShape {
    function array(raw:JsonValue):Array<JsonValue> {
      final list = raw.asList();
      if (list == null) throw "Sheet shape loops must be arrays";
      return list;
    }
    return [for (loop in array(value)) [for (pValue in array(loop)) {
      final p = asObject(pValue, "shape point");
      SheetPoint(x: numberField(p, "x"), y: numberField(p, "y"));
    }]];
  }

  static function decodePiece(value:JsonObject):StockPiece {
    return {
      id: textField(value, "id"),
      stockSpecId: textField(value, "stockSpecId"),
      materialId: textField(value, "materialId"),
      lengthUnit: textField(value, "lengthUnit"),
      width: numberField(value, "width"),
      height: numberField(value, "height"),
      thickness: numberField(value, "thickness"),
      state: textField(value, "state"),
      batch: optionalText(value, "batch"),
      location: optionalText(value, "location"),
      parentPieceId: optionalText(value, "parentPieceId"),
      sourceExecutionId: optionalText(value, "sourceExecutionId"),
      allocationPlanId: optionalText(value, "allocationPlanId"),
      allocationFingerprint: optionalText(value, "allocationFingerprint")
    };
  }

  static function decodeExecution(value:JsonObject):SheetCutExecution {
    return {id: textField(value, "id"),
      planId: textField(value, "planId"),
      planRevision: intField(value,
      "planRevision"),
      planFingerprint: textField(value,
      "planFingerprint"),
      consumedPieceId: textField(value,
      "consumedPieceId"),
      blanks: [for (itemValue in arrayField(value,
      "blanks")) {
        final item = asObject(itemValue, "blanks");
        {
          id: textField(item, "id"), placementId: textField(item, "placementId"), requirementId: textField(item,
            "requirementId"), partId: textField(item,
            "partId"), partRevision: intField(item,
            "partRevision"), sourcePieceId: textField(item,
            "sourcePieceId"), sourceStockSpecId: textField(item,
            "sourceStockSpecId"), widthMm: numberField(item,
            "widthMm"), heightMm: numberField(item,
            "heightMm"), thicknessMm: numberField(item,
            "thicknessMm"), materialId: textField(item,
            "materialId")
        };
      }],
        remnantPieceIds: [for (item in arrayField(value,
        "remnantPieceIds")) textValue(item, "remnantPieceIds")],
        kerfLossAreaMm2: numberField(value,
        "kerfLossAreaMm2"),
        marginWasteAreaMm2: numberField(value,
        "marginWasteAreaMm2"),
        discardedAreaMm2: numberField(value,
        "discardedAreaMm2"),
        completedAtUnixMilliseconds: numberField(value,
        "completedAtUnixMilliseconds")};
  }

  static function decodeMaterial(value:JsonObject):MaterialDef {
    final visual = objectField(value, "visual");
    final physical = objectField(value, "physical");
    final frictionField = physical.field("friction");
    final emissiveField = visual.field("emissive");
    final alphaField = visual.field("alpha");
    return {
      id: textField(value, "id"),
      name: textField(value, "name"),
      visual: {
        baseColor: floatArray(field(visual, "baseColor")),
        metallic: numberField(visual, "metallic"),
        roughness: numberField(visual, "roughness"),
        emissive: emissiveField != null && emissiveField != JsonValue.Null ? floatArray(emissiveField) : null,
        alpha: alphaField != null && alphaField != JsonValue.Null ? numberField(visual, "alpha") : null
      },
      physical: {
        density: numberField(physical, "density"),
        spec: textField(physical, "spec"),
        friction: frictionField != null && frictionField != JsonValue.Null
          ? numberField(physical, "friction") : null
      }
    };
  }

  public static function validate(record:SheetProjectRecord):Void {
    if (record == null || record.schemaVersion != VERSION || record.stockSpecs == null || record.requirements == null
      || record.plans == null || record.stockPieces == null || record.executions == null || record.stockSpecs.length
      > 10000 || record.requirements.length > 100000 || record.plans.length > 10000 || record.stockPieces.length
      > 1000000 || record.executions.length > 1000000) {
      throw "Sheet project has an invalid schema or record count";
    }
    MaterialLibrary.validateCustom(record.customMaterials ?? []);
    final specs:Map<String, SheetStockSpec> = Map();
    for (item in record.stockSpecs) {
      if (item == null || !validText(item.id) || item.revision < 1 || specs.exists(item.id)
        || !validMaterial(item.materialId,
        record.customMaterials) || !positive(item.width) || !positive(item.height)
        || !positive(item.thickness)) {
        throw "Sheet project has an invalid or duplicate stock specification";
      }
      checkUnit(item.lengthUnit);
      if (item.supplier != null && !validText(item.supplier)) throw "Invalid sheet supplier reference";
      specs.set(item.id, item);
    }
    final requirements:Map<String, SheetPartRequirement> = Map();
    for (item in record.requirements) {
      if (item == null || !validText(item.id) || item.revision < 1 || requirements.exists(item.id)
        || !validText(item.partId) || item.partRevision < 1 || item.quantity < 1 || !validMaterial(item.materialId,
        record.customMaterials) || !positive(item.thickness)
        || !positive(item.blankWidth) || !positive(item.blankHeight) || item.allowedRotations == null
        || item.allowedRotations.length == 0) {
        throw "Sheet project has an invalid or duplicate part requirement";
      }
      checkUnit(item.lengthUnit);
      for (value in [
        item.thicknessToleranceMinus,
        item.thicknessTolerancePlus,
        item.widthToleranceMinus,
        item.widthTolerancePlus,
        item.heightToleranceMinus,
        item.heightTolerancePlus
      ]) {
        if (!nonNegative(value)) throw "Sheet project has invalid dimensional tolerances";
      }
      if (item.thicknessToleranceMinus >= item.thickness
        || item.widthToleranceMinus >= item.blankWidth || item.heightToleranceMinus
        >= item.blankHeight) {
        throw "Sheet project has a lower tolerance that consumes a nominal dimension";
      }
      for (rotation in item.allowedRotations) {
        if (rotation != 0
          && rotation != 90) {
          throw "Sheet project has an unsupported allowed rotation";
        }
      }
      if (item.directionConstraint != "free"
        && item.directionConstraint != "width-aligned") {
        throw "Sheet project has an unsupported direction constraint";
      }
      final shape = item.shape;
      if (shape != null) {
        final scale = LengthUnit.metresPerUnit(item.lengthUnit) * 1000;
        SheetPolygon.validate([for (loop in shape) [for (p in loop) SheetPolygon.point(p.x * scale, p.y * scale)]]);
      }
      if (item.allowedAngles != null) {
        if (item.allowedAngles.length == 0 || item.allowedAngles.length > 360) throw "Invalid free-form angles";
        final seen:Array<Float> = [];
        for (angle in item.allowedAngles) {
          if (!Math.isFinite(angle)
            || angle < 0 || angle >= 360 || seen.contains(angle)) {
            throw "Invalid free-form angle";
          }
          seen.push(angle);
        }
      }
      requirements.set(item.id, item);
    }
    final plans:Map<String, SheetCutPlan> = Map();
    for (plan in record.plans) {
      if (plan == null
        || (plan.schemaVersion != SheetPlanValidator.VERSION && plan.schemaVersion != 2) || !validText(plan.id)
        || plan.revision < 1 || plan.stockSpecRevision < 1 || !validText(plan.stockSpecFingerprint)
        || plans.exists(plan.id) || !specs.exists(plan.stockSpecId) || plan.requirements == null
        || plan.placements == null || plan.cuts == null || plan.retainedRegionIds == null || !nonNegative(plan.kerf)
        || !nonNegative(plan.edgeMargin)) {
        throw "Sheet project has an invalid or duplicate cut plan";
      }
      checkUnit(plan.lengthUnit);
      final planReferences:Map<String, Bool> = Map();
      for (reference in plan.requirements) {
        if (reference == null
          || !requirements.exists(reference.id) || !validText(reference.fingerprint) || reference.revision < 1
          || planReferences.exists(reference.id)) {
          throw "Cut plan has an invalid requirement reference";
        }
        planReferences.set(reference.id, true);
      }
      if (plan.schemaVersion == 2) SheetFreeLayout.checkData(plan);
      else if (plan.freePlacements != null || plan.layout != null) throw "Legacy plan contains free-form geometry";
      plans.set(plan.id, plan);
    }
    final pieces:Map<String, StockPiece> = Map();
    for (piece in record.stockPieces) {
      if (piece == null
        || !validText(piece.id) || pieces.exists(piece.id) || !specs.exists(piece.stockSpecId)
        || !validMaterial(piece.materialId,
        record.customMaterials) || !positive(piece.width) || !positive(piece.height)
        || !positive(piece.thickness) || (piece.state != "available" && piece.state != "allocated"
        && piece.state != "consumed")) {
        throw "Sheet project has an invalid or duplicate stock piece";
      }
      checkUnit(piece.lengthUnit);
      if (piece.state == "allocated"
        && !validText(piece.allocationPlanId)) {
        throw "Allocated sheet is missing its plan reference";
      }
      if (piece.state == "allocated"
        && !validText(piece.allocationFingerprint)) {
        throw "Allocated sheet is missing its physical snapshot";
      }
      if (piece.state != "allocated" && (piece.allocationPlanId != null
        || piece.allocationFingerprint != null)) {
        throw "Unavailable sheet contains a stale allocation reference";
      }
      if (piece.parentPieceId != null
        && !validText(piece.parentPieceId)) {
        throw "Stock remnant has an invalid parent reference";
      }
      pieces.set(piece.id, piece);
    }
    for (piece in record.stockPieces) {
      if (piece.parentPieceId != null
        && !pieces.exists(piece.parentPieceId)) {
        throw "Stock remnant refers to a missing parent piece";
      }
    }
    final executionIds:Map<String, Bool> = Map();
    for (execution in record.executions) {
      if (execution == null || !validText(execution.id)
        || executionIds.exists(execution.id) || !plans.exists(execution.planId) || execution.planRevision < 1
        || !validText(execution.planFingerprint) || !pieces.exists(execution.consumedPieceId)
        || execution.blanks == null || execution.remnantPieceIds == null || !nonNegative(execution.kerfLossAreaMm2)
        || !nonNegative(execution.marginWasteAreaMm2) || !nonNegative(execution.discardedAreaMm2)
        || !positive(execution.completedAtUnixMilliseconds)) {
        throw "Sheet project has an invalid or duplicate cut execution";
      }
      executionIds.set(execution.id, true);
      final consumedPiece = pieces.get(execution.consumedPieceId);
      if (consumedPiece == null
        || consumedPiece.state != "consumed") {
        throw "Executed input sheet is not marked consumed";
      }
      for (blank in execution.blanks) {
        if (blank == null || !validText(blank.id) || !validText(blank.placementId)
          || !requirements.exists(blank.requirementId) || !validText(blank.partId) || blank.partRevision < 1
          || blank.sourcePieceId != execution.consumedPieceId || blank.sourceStockSpecId != consumedPiece.stockSpecId
          || !positive(blank.widthMm) || !positive(blank.heightMm) || !positive(blank.thicknessMm)
          || !validMaterial(blank.materialId,
          record.customMaterials)) {
          throw "Sheet project has an invalid produced blank";
        }
      }
      for (pieceId in execution.remnantPieceIds) {
        final remnant = pieces.get(pieceId);
        if (remnant == null || remnant.parentPieceId != execution.consumedPieceId
          || remnant.sourceExecutionId != execution.id) {
          throw "Sheet execution has a missing remnant record";
        }
      }
    }
  }

  static function asObject(value:JsonValue, name:String):JsonObject {
    final obj = value.asObject();
    if (obj == null) throw 'Sheet record field "$name" must be an object';
    return obj;
  }
  static function field(value:JsonObject, name:String):JsonValue {
    final result = value.field(name);
    if (result == null) throw 'Sheet record is missing "$name"';
    return result;
  }
  static function objectField(value:JsonObject, name:String):JsonObject return asObject(field(value, name), name);
  static function arrayField(value:JsonObject, name:String):Array<JsonValue> {
    final result = field(value, name).asList();
    if (result == null) throw 'Sheet record field "$name" must be an array';
    return result;
  }
  static function textField(value:JsonObject, name:String):String {
    return textValue(field(value, name), name);
  }
  static function intField(value:JsonObject, name:String):Int {
    return integerValue(field(value, name), name);
  }
  static function textValue(value:JsonValue, name:String):String {
    final result = value.asText();
    if (result == null) throw 'Sheet record field "$name" must be text';
    return result;
  }
  static function integerValue(value:JsonValue, name:String):Int {
    final result:Null<Int> = switch value {
      case Integer(v) if (v >= -2147483648 && v <= 2147483647): v.toInt();
      case Number(v) if (v >= -2147483648.0 && v <= 2147483647.0 && v.truncate() == v): v.toInt();
      case _: null;
    };
    if (result == null) throw 'Sheet record field "$name" must be an integer';
    return result;
  }
  static function numberField(value:JsonObject, name:String):Float {
    final number = field(value, name).asNumber();
    if (number == null) throw 'Sheet record field "$name" must be a number';
    if (!Math.isFinite(number)) throw 'Sheet record field "$name" must be finite';
    return number;
  }
  static function optionalText(value:JsonObject, name:String):Null<String> {
    final raw = value.field(name);
    if (raw == null || raw == JsonValue.Null) return null;
    return textValue(raw, name);
  }
  static function floatArray(value:JsonValue):Array<Float> {
    final raw = value.asList();
    if (raw == null) throw "Sheet material color must be an array";
    final result:Array<Float> = [];
    for (item in raw) {
      final channel = item.asNumber();
      if (channel == null) throw "Sheet material color channels must be numbers";
      result.push(channel);
    }
    return result;
  }
  static function checkUnit(unit:String):Void try LengthUnit.metresPerUnit(unit) catch (_:Exception)
    throw 'Unsupported sheet length unit "$unit"';
  static function validMaterial(id:String, custom:Null<Array<MaterialDef>>):Bool {
    if (id == null) return false;
    if (MaterialLibrary.get(id) != null) return true;
    if (custom != null) {
      for (item in custom) {
        if (item.id == id) return true;
      }
    }
    return false;
  }
  static function validText(value:Null<String>):Bool return value != null && value.trim() != "";
  static function positive(value:Float):Bool return Math.isFinite(value) && value > 0;
  static function nonNegative(value:Float):Bool return Math.isFinite(value) && value >= 0;
}
