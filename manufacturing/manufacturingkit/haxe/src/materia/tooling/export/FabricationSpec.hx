package materia.tooling.export;

import materia.tooling.ToolingIds;

enum abstract ResinSolvent(String) to String {
  var Unknown = "unknown";
  var StyreneBearing = "styrene-bearing";
  var StyreneFree = "styrene-free";
}

/** Declared load/material inputs. Evidence is tied to this package's input fingerprint. */
typedef PlateSupport = {
  var panelId:String;
  var spanXmm:Float;
  var spanYmm:Float;
  var youngPa:Float;
  var poisson:Float;
  var allowableStressPa:Float;
  var maximumDeflectionMm:Float;
  var evidence:Array<String>;
}

typedef BraceSupport = {
  var id:String;
  var panelIds:Array<String>;
  var spanMm:Float;
  var tributaryWidthMm:Float;
  var widthMm:Float;
  var depthMm:Float;
  var youngPa:Float;
  var allowableStressPa:Float;
  var maximumDeflectionMm:Float;
  var evidence:Array<String>;
}

typedef FastenerCapacity = {
  var id:String;
  var loadIds:Array<String>;
  var hardwareIds:Array<String>;
  var allowableN:Float;
  var evidence:Array<String>;
}

typedef CoreRestraint = {
  var coreId:String;
  var allowableN:Float;
  var bearingAreaMm2:Float;
  var allowableBearingPa:Float;
  var evidence:Array<String>;
}

typedef RigidToolingRestraint = {
  var memberId:String;
  var upliftCapacityN:Float;
  var lateralXCapacityN:Float;
  var lateralYCapacityN:Float;
  var evidence:Array<String>;
}

typedef FabricationSpec = {
  var revision:Int;
  var sheetMaterialId:String;
  var solvent:ResinSolvent;
  var adhesiveContainsEPS:Null<Bool>;

  var resinReference:String;
  /** Allowable cured-composite bearing stress and tensile strength, MPa.
   * These are mix inputs, not neat-resin properties or guessed capacities. */
  var mixBearingStressMPa:Null<Float>;
  var mixTensileStrengthMPa:Null<Float>;

  /** Passing physical resin/EPS/adhesive/release coupon-trial references.
   * Product declarations or datasheets alone are not compatibility evidence. */
  var compatibilityEvidence:Array<String>;
  var gravityMps2:Float;
  var loadFactor:Float;

  /** Additional peak pressure above hydrostatic, not a guessed vibration multiplier. */
  var compactionPressurePa:Null<Float>;

  var compactionEvidence:Array<String>;
  var plates:Array<PlateSupport>;
  var braces:Array<BraceSupport>;
  var fasteners:Array<FastenerCapacity>;
  var coreRestraints:Array<CoreRestraint>;
  var rigidRestraints:Array<RigidToolingRestraint>;
  var blankMarginMm:Float;
  var blankKerfMm:Float;
  var couponClearancesMm:Array<Float>;
}

/** Validate and copy the in-memory shop inputs; no independent storage format. */
class FabricationSpecs {
  static function hasNul(s:String):Bool {
    for (code in s.codePoints()) {
      if (code == 0) return true;
    }
    return false;
  }

  static function object(v:std.json.JsonValue, names:Array<String>):std.json.JsonObject {
    final o = v.asObject();
    if (o == null) throw "Invalid fabrication object";
    for (entry in o) {
      if (!names.contains(entry.name)) throw "Unknown fabrication field: " + entry.name;
    }
    for (k in names) {
      if (!o.has(k)) throw "Missing fabrication field: " + k;
    }
    return o;
  }

  static function number(v:Null<std.json.JsonValue>):Void {
    final n = v?.asNumber();
    if (n == null || !Math.isFinite(n) || Math.abs(n) > 1e12) throw "Invalid fabrication number";
  }

  static function list(v:Null<std.json.JsonValue>):Array<std.json.JsonValue> {
    final a = v?.asList();
    if (a == null) throw "Invalid fabrication array";
    if (a.length > 1000) throw "Fabrication array exceeds limit";
    return a;
  }

  static function strings(v:Null<std.json.JsonValue>, ids:Bool = false):Void {
    final seen = new Map<String, Bool>();
    for (x in list(v)) {
      final s = x.asText();
      if (s == null) throw "Invalid fabrication text";
      if (s.trim() == ""
        || s.byteLength() > 1000 || hasNul(s) || seen.exists(s)) {
        throw "Invalid/duplicate fabrication text";
      }
      seen.set(s, true);
      if (ids) ToolingIds.validate(s);
    }
  }

  static function checkTexts(values:Null<Array<String>>, ids:Bool = false):Array<String> {
    if (values == null) throw "Invalid fabrication array";
    if (values.length > 1000) throw "Fabrication array exceeds limit";
    final seen = new Map<String, Bool>();
    for (s in values) {
      if (s == null || s.trim() == "" || s.byteLength() > 1000 || hasNul(s) || seen.exists(s))
        throw "Invalid/duplicate fabrication text";
      seen.set(s, true);
      if (ids) ToolingIds.validate(s);
    }
    final result = values.copy();
    std.Comparison.sort(result);
    return result;
  }

  static function checkNum(n:Null<Float>):Float {
    if (n == null || !Math.isFinite(n) || Math.abs(n) > 1e12) throw "Invalid fabrication number";
    return n;
  }

  static function checkId(s:Null<String>):String {
    if (s == null) throw "Invalid fabrication identifier";
    ToolingIds.validate(s);
    return s;
  }

  static function rows(v:Null<std.json.JsonValue>, ids:Array<String>, nums:Array<String>,
      references:Array<String>):Void {
    for (row in list(v)) {
      final o = object(row, ids.concat(nums).concat(references).concat(["evidence"]));
      for (k in ids) {
        final x = o.string(k);
        if (x == null) throw "Invalid fabrication identifier";
        ToolingIds.validate(x);
      }
      for (k in nums) number(o.field(k));
      for (k in references) strings(o.field(k), true);
      strings(o.field("evidence"));
    }
  }

  public static function copy(input:FabricationSpec):FabricationSpec {
    final obj = object(materia.project.CanonicalJson.toJsonValue(input),
      [
        "revision",
        "sheetMaterialId",
        "solvent",
        "adhesiveContainsEPS",
        "resinReference",
        "mixBearingStressMPa",
        "mixTensileStrengthMPa",
        "compatibilityEvidence",
        "gravityMps2",
        "loadFactor",
        "compactionPressurePa",
        "compactionEvidence",
        "plates",
        "braces",
        "fasteners",
        "coreRestraints",
        "rigidRestraints",
        "blankMarginMm",
        "blankKerfMm",
        "couponClearancesMm"
      ]);
    final resinRef = obj.field("resinReference");
    strings(std.json.JsonValue.List([resinRef ?? std.json.JsonValue.Null]));
    for (k in ["mixBearingStressMPa", "mixTensileStrengthMPa"]) {
      final strengthField = obj.field(k);
      if (strengthField != null && strengthField != std.json.JsonValue.Null) {
        number(strengthField);
        final val = strengthField.asNumber();
        if (val == null || val <= 0) throw "Mix anchor strength must be positive or unresolved";
      }
    }
    final rev = obj.int("revision");
    if (rev == null || rev < 1) throw "Invalid fabrication revision";
    final solvent = obj.string("solvent");
    if (solvent != "unknown"
      && solvent != "styrene-bearing" && solvent != "styrene-free") {
      throw "Invalid resin solvent family";
    }
    for (k in ["gravityMps2", "loadFactor", "blankMarginMm", "blankKerfMm"]) number(obj.field(k));
    final compPressure = obj.field("compactionPressurePa");
    if (compPressure != null && compPressure != std.json.JsonValue.Null) number(compPressure);
    for (k in ["compatibilityEvidence", "compactionEvidence"]) strings(obj.field(k));
    for (x in list(obj.field("couponClearancesMm"))) number(x);
    if (input.blankMarginMm < 0 || input.blankKerfMm < 0 || input.couponClearancesMm.length == 0
      || input.couponClearancesMm.length > 8) {
      throw "Invalid fabrication blank/coupon settings";
    }
    rows(obj.field("plates"),
      ["panelId"],
      ["spanXmm", "spanYmm", "youngPa", "poisson", "allowableStressPa", "maximumDeflectionMm"],
      []);
    rows(obj.field("braces"),
      ["id"],
      ["spanMm", "tributaryWidthMm", "widthMm", "depthMm", "youngPa", "allowableStressPa", "maximumDeflectionMm"],
      ["panelIds"]);
    rows(obj.field("fasteners"), ["id"], ["allowableN"], ["loadIds", "hardwareIds"]);
    rows(obj.field("rigidRestraints"), ["memberId"], ["upliftCapacityN", "lateralXCapacityN", "lateralYCapacityN"], []);
    rows(obj.field("coreRestraints"), ["coreId"], ["allowableN", "bearingAreaMm2", "allowableBearingPa"], []);
    final adhesiveField = obj.field("adhesiveContainsEPS");
    if (adhesiveField != null && adhesiveField != std.json.JsonValue.Null && adhesiveField.asBool() == null)
      throw "Invalid adhesive EPS declaration";
    final sheetMaterialId = obj.string("sheetMaterialId");
    if (sheetMaterialId == null) throw "Invalid sheet material reference";
    ToolingIds.validate(sheetMaterialId);
    if (materialkit.MaterialLibrary.get(sheetMaterialId) == null) throw "Unknown sheet material reference";
    final result:FabricationSpec = {
      revision: rev,
      sheetMaterialId: sheetMaterialId,
      solvent: input.solvent,
      adhesiveContainsEPS: input.adhesiveContainsEPS,
      resinReference: input.resinReference,
      mixBearingStressMPa: input.mixBearingStressMPa,
      mixTensileStrengthMPa: input.mixTensileStrengthMPa,
      compatibilityEvidence: checkTexts(input.compatibilityEvidence),
      gravityMps2: checkNum(input.gravityMps2),
      loadFactor: checkNum(input.loadFactor),
      compactionPressurePa: input.compactionPressurePa == null ? null : checkNum(input.compactionPressurePa),
      compactionEvidence: checkTexts(input.compactionEvidence),
      blankMarginMm: checkNum(input.blankMarginMm),
      blankKerfMm: checkNum(input.blankKerfMm),
      couponClearancesMm: [for (x in input.couponClearancesMm) checkNum(x)],
      plates: [for (row in input.plates) {
        panelId: checkId(row.panelId),
        spanXmm: checkNum(row.spanXmm),
        spanYmm: checkNum(row.spanYmm),
        youngPa: checkNum(row.youngPa),
        poisson: checkNum(row.poisson),
        allowableStressPa: checkNum(row.allowableStressPa),
        maximumDeflectionMm: checkNum(row.maximumDeflectionMm),
        evidence: checkTexts(row.evidence)
      }],
      braces: [for (row in input.braces) {
        id: checkId(row.id),
        panelIds: checkTexts(row.panelIds, true),
        spanMm: checkNum(row.spanMm),
        tributaryWidthMm: checkNum(row.tributaryWidthMm),
        widthMm: checkNum(row.widthMm),
        depthMm: checkNum(row.depthMm),
        youngPa: checkNum(row.youngPa),
        allowableStressPa: checkNum(row.allowableStressPa),
        maximumDeflectionMm: checkNum(row.maximumDeflectionMm),
        evidence: checkTexts(row.evidence)
      }],
      fasteners: [for (row in input.fasteners) {
        id: checkId(row.id),
        loadIds: checkTexts(row.loadIds, true),
        hardwareIds: checkTexts(row.hardwareIds, true),
        allowableN: checkNum(row.allowableN),
        evidence: checkTexts(row.evidence)
      }],
      rigidRestraints: [for (row in input.rigidRestraints) {
        memberId: checkId(row.memberId),
        upliftCapacityN: checkNum(row.upliftCapacityN),
        lateralXCapacityN: checkNum(row.lateralXCapacityN),
        lateralYCapacityN: checkNum(row.lateralYCapacityN),
        evidence: checkTexts(row.evidence)
      }],
      coreRestraints: [for (row in input.coreRestraints) {
        coreId: checkId(row.coreId),
        allowableN: checkNum(row.allowableN),
        bearingAreaMm2: checkNum(row.bearingAreaMm2),
        allowableBearingPa: checkNum(row.allowableBearingPa),
        evidence: checkTexts(row.evidence)
      }]
    };
    result.plates.sort((a, b) -> std.Comparison.compare(a.panelId, b.panelId));
    result.braces.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    result.fasteners.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    result.rigidRestraints.sort((a, b) -> std.Comparison.compare(a.memberId, b.memberId));
    result.coreRestraints.sort((a, b) -> std.Comparison.compare(a.coreId, b.coreId));
    result.couponClearancesMm.sort((a, b) -> std.Comparison.compare(a, b));
    return result;
  }

}
