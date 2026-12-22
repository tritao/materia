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
    for (i in 0...s.length) if (s.charCodeAt(i) == 0) return true;
    return false;
  }

  static function object(v:Dynamic, names:Array<String>):std.json.JsonObject {
    var o = materia.casting.CastingRecordCodec.asObject(v);
    if (o == null) throw "Invalid fabrication object";
    for (entry in o) if (names.indexOf(entry.name) < 0) throw "Unknown fabrication field: " + entry.name;
    for (k in names) if (!o.has(k)) throw "Missing fabrication field: " + k;
    return o;
  }

  static function number(v:Dynamic):Void {
    var n = materia.casting.CastingRecordCodec.asNumber(v);
    if (n == null || !Math.isFinite(n) || Math.abs(n) > 1e12) throw "Invalid fabrication number";
  }

  static function list(v:Dynamic):Array<Dynamic> {
    var a = materia.casting.CastingRecordCodec.asList(v);
    if (a == null) throw "Invalid fabrication array";
    if (a.length > 1000) throw "Fabrication array exceeds limit";
    return a;
  }

  static function strings(v:Dynamic, ids:Bool = false):Void {
    var seen = new Map<String, Bool>();
    for (x in list(v)) {
      var s = materia.casting.CastingRecordCodec.asString(x);
      if (s == null) throw "Invalid fabrication text";
      if (s.trim().length == 0
        || s.length > 1000 || hasNul(s) || seen.exists(s)) throw "Invalid/duplicate fabrication text";
      seen.set(s, true);
      if (ids) ToolingIds.validate(s);
    }
  }

  static function rows(v:Dynamic, ids:Array<String>, nums:Array<String>, references:Array<String>):Void {
    for (row in list(v)) {
      var o = object(row, ids.concat(nums).concat(references).concat(["evidence"]));
      for (k in ids) {
        var x = o.string(k);
        if (x == null) throw "Invalid fabrication identifier";
        ToolingIds.validate(x);
      }
      for (k in nums) number(o.field(k));
      for (k in references) strings(o.field(k), true);
      strings(o.field("evidence"));
    }
  }

  static function texts(v:Dynamic):Array<String> {
    var result:Array<String> = [for (x in list(v)) materia.casting.CastingRecordCodec.asString(x) ?? ""];
    std.Comparison.sort(result);
    return result;
  }

  public static function copy(input:FabricationSpec):FabricationSpec {
    var v:Dynamic = input;
    var obj = object(v,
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
    strings([obj.field("resinReference")]);
    for (k in ["mixBearingStressMPa", "mixTensileStrengthMPa"]) {
      var strengthField = obj.field(k);
      if (strengthField != null && strengthField != std.json.JsonValue.Null) {
        number(strengthField);
        var val = strengthField.asNumber();
        if (val == null || val <= 0) throw "Mix anchor strength must be positive or unresolved";
      }
    }
    var rev = obj.int("revision");
    if (rev == null || rev < 1) throw "Invalid fabrication revision";
    var solvent = obj.string("solvent");
    if (solvent != "unknown"
      && solvent != "styrene-bearing" && solvent != "styrene-free") throw "Invalid resin solvent family";
    for (k in ["gravityMps2", "loadFactor", "blankMarginMm", "blankKerfMm"]) number(obj.field(k));
    var compPressure = obj.field("compactionPressurePa");
    if (compPressure != null && compPressure != std.json.JsonValue.Null) number(compPressure);
    for (k in ["compatibilityEvidence", "compactionEvidence"]) strings(obj.field(k));
    for (x in list(obj.field("couponClearancesMm"))) number(x);
    if (v.blankMarginMm < 0 || v.blankKerfMm < 0 || list(obj.field("couponClearancesMm")).length == 0
      || list(obj.field("couponClearancesMm")).length > 8) throw "Invalid fabrication blank/coupon settings";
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
    var adhesiveField = obj.field("adhesiveContainsEPS");
    if (adhesiveField != null && adhesiveField != std.json.JsonValue.Null && adhesiveField.asBool() == null)
      throw "Invalid adhesive EPS declaration";
    var sheetMaterialId = obj.string("sheetMaterialId");
    if (sheetMaterialId == null) throw "Invalid sheet material reference";
    materia.tooling.ToolingIds.validate(sheetMaterialId);
    if (materia.project.MaterialLibrary.get(sheetMaterialId) == null) throw "Unknown sheet material reference";
    var result:FabricationSpec = {
      revision: v.revision,
      sheetMaterialId: v.sheetMaterialId,
      solvent: cast v.solvent,
      adhesiveContainsEPS: v.adhesiveContainsEPS,
      resinReference: cast v.resinReference,
      mixBearingStressMPa: v.mixBearingStressMPa,
      mixTensileStrengthMPa: v.mixTensileStrengthMPa,
      compatibilityEvidence: texts(v.compatibilityEvidence),
      gravityMps2: v.gravityMps2,
      loadFactor: v.loadFactor,
      compactionPressurePa: v.compactionPressurePa,
      compactionEvidence: texts(v.compactionEvidence),
      blankMarginMm: v.blankMarginMm,
      blankKerfMm: v.blankKerfMm,
      couponClearancesMm: [for (x in list(v.couponClearancesMm)) cast(x,
        Float)],
      plates: [for (row in list(v.plates)) {
        panelId: cast(row.panelId,
          String), spanXmm: cast(row.spanXmm, Float), spanYmm: cast(row.spanYmm, Float), youngPa: cast(row.youngPa,
          Float), poisson: cast(row.poisson,
          Float), allowableStressPa: cast(row.allowableStressPa,
          Float), maximumDeflectionMm: cast(row.maximumDeflectionMm,
          Float), evidence: texts(row.evidence)
      }],
      braces: [for (row in list(v.braces)) {
        id: cast(row.id, String), panelIds: texts(row.panelIds), spanMm: cast(row.spanMm, Float),
        tributaryWidthMm: cast(row.tributaryWidthMm,
          Float), widthMm: cast(row.widthMm,
          Float), depthMm: cast(row.depthMm,
          Float), youngPa: cast(row.youngPa,
          Float), allowableStressPa: cast(row.allowableStressPa,
          Float), maximumDeflectionMm: cast(row.maximumDeflectionMm,
          Float), evidence: texts(row.evidence)
      }],
      fasteners: [for (row in list(v.fasteners)) {
        id: cast(row.id, String), loadIds: texts(row.loadIds), hardwareIds: texts(row.hardwareIds),
        allowableN: cast(row.allowableN,
          Float), evidence: texts(row.evidence)
      }],
      rigidRestraints: [for (row in list(v.rigidRestraints)) {
        memberId: cast(row.memberId, String), upliftCapacityN: cast(row.upliftCapacityN, Float),
        lateralXCapacityN: cast(row.lateralXCapacityN,
          Float), lateralYCapacityN: cast(row.lateralYCapacityN,
          Float), evidence: texts(row.evidence)
      }],
      coreRestraints: [for (row in list(v.coreRestraints)) {
        coreId: cast(row.coreId, String), allowableN: cast(row.allowableN, Float),
        bearingAreaMm2: cast(row.bearingAreaMm2,
          Float), allowableBearingPa: cast(row.allowableBearingPa,
          Float), evidence: texts(row.evidence)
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
