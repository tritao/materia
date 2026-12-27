package materia.tooling.process;

import materia.casting.CastingFeatureCodec;
import materia.casting.CastingRecordCodec;
import materia.tooling.ToolingDiagnostic.ToolingCheckStatus;
import materia.tooling.ToolingDiagnostic.ToolingSeverity;
import materia.tooling.ToolingValidation;
import materia.tooling.process.FillAnalysis.FillModel;
import materia.tooling.process.FillAnalysis.FillReport;

enum abstract MixIngredientKind(String) to String {
  var Resin = "resin";
  var Hardener = "hardener";
  var Aggregate = "aggregate";
  var Additive = "additive";
}

typedef MixIngredient = {
  var id:String;
  var kind:MixIngredientKind;
  var materialReference:String;
  var massFraction:Float;
}

typedef MixComposition = {
  var reference:String;
  var compoundReference:String;
  var ingredients:Array<MixIngredient>;
}

/** Usable wet-mix mass, with sequential mixing, transfer and pouring.
 * Working time runs from the start of mixing. Parallel mixers need another model.
 */
typedef PourMixerSpec = {
  var reference:String;
  var capacityKg:Float;
  var mixingSeconds:Float;
  var transferSeconds:Float;
  var workingTimeSeconds:Float;
  var workingTimeReference:String;
}

typedef PourQuantity = {
  var ingredientId:String;
  var materialReference:String;
  var massKg:Float;
}

typedef PourBatch = {
  var index:Int;
  var massKg:Float;
  var quantities:Array<PourQuantity>;
  var lowerHeightMm:Float;
  var upperHeightMm:Float;
  var mixingStartSeconds:Float;
  var pourStartSeconds:Float;
  var pourEndSeconds:Float;
}

typedef PourSchedule = {
  var batches:Array<PourBatch>;
  var totalElapsedSeconds:Float;
  /** Includes the age at which each following batch first contacts the prior one. */
  var minimumWorkingTimeMarginSeconds:Float;
}

typedef PourAssessment = {
  var sourceFingerprint:String;
  var fillProcessFingerprint:String;
  var mixingFingerprint:String;
  var totalMixMassKg:Float;
  var quantities:Array<PourQuantity>;
  var schedule:Null<PourSchedule>;
  var validation:Array<ToolingValidation>;
}

/** Uses the existing corrected fill curve, not another geometry/fill pipeline.
 * These are planning checks; the process pipeline retains fill, compound and physical
 * qualification checks. No supplier mix ratio, mixer or working time is defaulted.
 */
class PourPlanning {
  public static inline final MAX_BATCHES = 10000;
  static inline final RELATIVE_TOLERANCE = 1e-10;

  public static function analyze(sourceId:String,
      fill:FillReport,
      composition:Null<MixComposition>,
      mixer:Null<PourMixerSpec>):PourAssessment {
    materia.tooling.ToolingIds.validate(sourceId);
    final mass = validateCurve(fill);
    final recipe = composition == null ? null : copyComposition(materia.project.CanonicalJson.toJsonValue(composition));
    final equipment = mixer == null ? null : copyMixer(materia.project.CanonicalJson.toJsonValue(mixer));
    final result:PourAssessment = {
      sourceFingerprint: fill.sourceFingerprint,
      fillProcessFingerprint: fill.processFingerprint,
      mixingFingerprint: materia.tooling.ToolingCodec.digest({
        composition: recipe,
        mixer: equipment
      }),
      totalMixMassKg: mass,
      quantities: quantities(recipe, mass),
      schedule: null,
      validation: []
    };
    result.validation.push(check(sourceId,
      "mix-quantities",
      recipe == null ? ToolingCheckStatus.Pending : ToolingCheckStatus.Pass,
      recipe == null ? "Declare the mix ingredients and fractions by weight."
      : "Material quantities use the declared fractions by weight."));
    if (equipment == null) {
      result.validation.push(check(sourceId,
        "batch-schedule",
        ToolingCheckStatus.Pending,
        "Declare usable mixer capacity, mixing/transfer times and working time."));
      return result;
    }
    final declaredMixer:PourMixerSpec = equipment;
    if (fill.model != FillModel.Orthogonal) {
      result.validation.push(check(sourceId,
        "batch-schedule",
        ToolingCheckStatus.Unsupported,
        "Batch level inversion requires an exact volume evaluator for this fill model; no linear approximation is used."));
      return result;
    }
    final end = fill.levels[fill.levels.length - 1];
    final duration = end.timeSeconds;
    if (duration == null) {
      result.validation.push(check(sourceId,
        "batch-schedule",
        ToolingCheckStatus.Pending,
        "Declare a pour rate to budget batch working time."));
      return result;
    }
    if (duration <= 0 || !Math.isFinite(duration)) throw "Invalid fill duration for batch planning";
    final durationSeconds:Float = duration;
    final flow = mass / durationSeconds;
    if (!Math.isFinite(flow) || flow <= 0) throw "Invalid fill mass flow";
    for (level in fill.levels) {
      final time = level.timeSeconds;
      if (time == null || !near(time * flow,
        level.mixMassKg, mass)) {
        throw "Fill times disagree with the declared mass flow";
      }
    }
    final dead = declaredMixer.mixingSeconds + declaredMixer.transferSeconds;
    final finalCapacity = Math.min(declaredMixer.capacityKg, flow * (declaredMixer.workingTimeSeconds - dead));
    if (finalCapacity <= 0) {
      result.validation.push(check(sourceId,
        "batch-schedule",
        ToolingCheckStatus.Fail,
        "Mixing and transfer consume the declared working time."));
      return result;
    }
    var regularCapacity = finalCapacity;
    if (mass > finalCapacity + RELATIVE_TOLERANCE * mass) {
      // The next fresh batch must arrive before the previous batch's deadline.
      regularCapacity = Math.min(declaredMixer.capacityKg, flow * (declaredMixer.workingTimeSeconds - 2 * dead));
      if (regularCapacity <= 0) {
        result.validation.push(check(sourceId,
          "batch-schedule",
          ToolingCheckStatus.Fail,
          "A sequential mixer cannot bring the next batch to the interface within the declared working time."));
        return result;
      }
    }
    final nonfinalRatio = mass
      <= finalCapacity + RELATIVE_TOLERANCE * mass ? 0.0 : (mass - finalCapacity) / regularCapacity;
    // Math.ceil returns Int in Haxe: bound the ratio before that conversion.
    if (!Math.isFinite(nonfinalRatio) || nonfinalRatio > MAX_BATCHES - 1 + RELATIVE_TOLERANCE) {
      result.validation.push(check(sourceId,
        "batch-schedule",
        ToolingCheckStatus.Unsupported,
        "Batch count exceeds the supported planning limit."));
      return result;
    }
    final count = 1 + Math.ceil(Math.max(0, nonfinalRatio - RELATIVE_TOLERANCE));
    final batches:Array<PourBatch> = [];
    var cumulative = 0.0;
    var elapsed = 0.0;
    var margin = declaredMixer.workingTimeSeconds;
    for (i in 0...count) {
      final amount = i == count - 1 ? mass - cumulative : Math.min(regularCapacity, mass - cumulative);
      final start = elapsed + dead;
      final endTime = start + amount / flow;
      if (amount <= 0
        || amount > declaredMixer.capacityKg + RELATIVE_TOLERANCE * mass) {
        throw "Invalid computed batch mass";
      }
      margin = Math.min(margin, declaredMixer.workingTimeSeconds - (endTime - elapsed));
      if (i > 0) {
        margin = Math.min(margin,
          declaredMixer.workingTimeSeconds - (start - batches[i - 1].mixingStartSeconds));
      }
      batches.push({
        index: i + 1,
        massKg: amount,
        quantities: quantities(recipe, amount),
        lowerHeightMm: heightAtMass(fill, cumulative),
        upperHeightMm: heightAtMass(fill, cumulative + amount),
        mixingStartSeconds: elapsed,
        pourStartSeconds: start,
        pourEndSeconds: endTime
      });
      cumulative += amount;
      elapsed = endTime;
    }
    if (!near(cumulative, mass, mass) || margin < -RELATIVE_TOLERANCE
      * declaredMixer.workingTimeSeconds) {
      throw "Computed batch schedule exceeds its mass or working-time budget";
    }
    final schedule:PourSchedule = {
      batches: batches,
      totalElapsedSeconds: elapsed,
      minimumWorkingTimeMarginSeconds: Math.max(0, margin)
    };
    final validation = result.validation.copy();
    validation.push(check(sourceId,
      "batch-schedule",
      ToolingCheckStatus.Pass,
      "Batch masses and sequential arrival times fit the declared capacity and working time; thermal/gel and physical qualification remain separate."));
    return {
      sourceFingerprint: result.sourceFingerprint,
      fillProcessFingerprint: result.fillProcessFingerprint,
      mixingFingerprint: result.mixingFingerprint,
      totalMixMassKg: result.totalMixMassKg,
      quantities: result.quantities,
      schedule: schedule,
      validation: validation
    };
  }

  static function validateCurve(fill:FillReport):Float {
    if (fill == null || fill.levels == null || fill.levels.length < 2 || fill.totalMixVolumeMm3 <= 0
      || !Math.isFinite(fill.totalMixVolumeMm3)) {
      throw "Invalid fill curve for batch planning";
    }
    final end = fill.levels[fill.levels.length - 1];
    final mass = end.mixMassKg;
    if (!Math.isFinite(mass) || mass <= 0 || !near(end.mixVolumeMm3,
      fill.totalMixVolumeMm3, fill.totalMixVolumeMm3)) {
      throw "Fill curve does not reach its declared total";
    }
    var previousHeight = fill.levels[0].heightMm - 1;
    var previousMass = 0.0;
    for (level in fill.levels) {
      if (!Math.isFinite(level.heightMm) || level.heightMm <= previousHeight || !Math.isFinite(level.mixMassKg)
        || level.mixMassKg < previousMass || !Math.isFinite(level.mixVolumeMm3) || level.mixVolumeMm3 < 0
        || !near(level.mixMassKg,
        mass * level.mixVolumeMm3 / fill.totalMixVolumeMm3,
        mass)) {
        throw "Invalid monotone fill mass curve";
      }
      previousHeight = level.heightMm;
      previousMass = level.mixMassKg;
    }
    if (!near(fill.levels[0].mixMassKg, 0, mass)) throw "Batch fill curve must start empty";
    return mass;
  }

  static function heightAtMass(fill:FillReport, mass:Float):Float {
    if (mass <= 0) return fill.levels[0].heightMm;
    for (i in 1...fill.levels.length) {
      final a = fill.levels[i - 1];
      final b = fill.levels[i];
      if (mass <= b.mixMassKg) {
        if (b.mixMassKg == a.mixMassKg) return a.heightMm;
        return a.heightMm + (b.heightMm - a.heightMm) * (mass - a.mixMassKg) / (b.mixMassKg - a.mixMassKg);
      }
    }
    final end = fill.levels[fill.levels.length - 1];
    if (near(mass, end.mixMassKg, end.mixMassKg)) return end.heightMm;
    throw "Batch mass exceeds the corrected fill curve";
  }

  static function quantities(composition:Null<MixComposition>,
      mass:Float):Array<PourQuantity> return composition == null ? [] : [for (i in composition.ingredients) {
        ingredientId: i.id, materialReference: i.materialReference, massKg: mass * i.massFraction
      }];

  public static function copyComposition(raw:std.json.JsonValue):MixComposition {
    final obj = CastingRecordCodec.requireObject(raw, "mix composition");
    CastingRecordCodec.jsonFields(obj, ["reference", "compoundReference", "ingredients"]);
    final ingredients:Array<MixIngredient> = [];
    final ids:Map<String, Bool> = [];
    var total = 0.0;
    final rows = CastingRecordCodec.jsonArray(obj, "ingredients");
    if (rows.length == 0 || rows.length > 128) throw "Invalid mix ingredient count";
    for (rowValue in rows) {
      final row = CastingRecordCodec.requireObject(rowValue, "mix ingredient");
      CastingRecordCodec.jsonFields(row, ["id", "kind", "materialReference", "massFraction"]);
      final id = CastingRecordCodec.jsonString(row, "id");
      final fraction = CastingRecordCodec.jsonNumber(row, "massFraction");
      CastingFeatureCodec.identifier(id);
      if (ids.exists(id) || fraction <= 0 || fraction > 1) throw "Invalid or duplicate mix ingredient: " + id;
      ids.set(id, true);
      final kind:MixIngredientKind = switch CastingRecordCodec.jsonString(row, "kind") {
        case "resin":
          MixIngredientKind.Resin;
        case "hardener":
          MixIngredientKind.Hardener;
        case "aggregate":
          MixIngredientKind.Aggregate;
        case "additive":
          MixIngredientKind.Additive;
        default:
          throw "Unknown mix ingredient kind";
      };
      ingredients.push({id: id, kind: kind, materialReference: text(row, "materialReference"), massFraction: fraction});
      total += fraction;
    }
    if (Math.abs(total - 1) > RELATIVE_TOLERANCE) throw "Mix mass fractions must sum to one";
    ingredients.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    return {
      reference: text(obj, "reference"),
      compoundReference: text(obj, "compoundReference"),
      ingredients: ingredients
    };
  }

  public static function copyMixer(raw:std.json.JsonValue):PourMixerSpec {
    final obj = CastingRecordCodec.requireObject(raw, "pour mixer");
    CastingRecordCodec.jsonFields(obj,
      ["reference", "capacityKg", "mixingSeconds", "transferSeconds", "workingTimeSeconds", "workingTimeReference"]);
    final result:PourMixerSpec = {
      reference: text(obj, "reference"),
      capacityKg: CastingRecordCodec.jsonNumber(obj, "capacityKg"),
      mixingSeconds: CastingRecordCodec.jsonNumber(obj, "mixingSeconds"),
      transferSeconds: CastingRecordCodec.jsonNumber(obj, "transferSeconds"),
      workingTimeSeconds: CastingRecordCodec.jsonNumber(obj, "workingTimeSeconds"),
      workingTimeReference: text(obj, "workingTimeReference")
    };
    if (result.capacityKg <= 0 || result.mixingSeconds <= 0
      || result.transferSeconds < 0 || result.workingTimeSeconds <= 0) {
      throw "Invalid mixer capacity or times";
    }
    return result;
  }
  static function text(obj:std.json.JsonObject, field:String):String {
    final value = CastingRecordCodec.jsonString(obj, field);
    if (value.trim() == ""
      || materia.assembly.AssemblyCodec.containsNul(value)) {
      throw "Invalid pour specification reference";
    }
    return value;
  }
  static function near(a:Float, b:Float, scale:Float):Bool return Math.abs(a - b) <= RELATIVE_TOLERANCE * Math.max(1,
    scale);
  static function check(id:String, suffix:String, status:ToolingCheckStatus, message:String):ToolingValidation return {
    rule: "process.pour." + suffix,
    affectedIds: [id],
    status: status,
    severity: if (status == ToolingCheckStatus.Pass) ToolingSeverity.Info else if (status == ToolingCheckStatus.Pending)
      ToolingSeverity.Warning else ToolingSeverity.Error,
    message: message,
    evidence: []
  };
}
