package materia.machine.design;

import materia.cad.threads.ThreadSpec;

typedef InsertMaterial = materia.casting.InsertMaterial;

/** Nominal thread paired with its declared machining and clearance sizes. */
typedef ThreadedHoleChoice = {
  var thread:ThreadSpec;
  var tapDrill:Float;
  var clearanceDiameter:Float;
}

typedef HoleLimitOverrides = {
  @:optional var minEngagement:Float;
  @:optional var minTipGap:Float;
  @:optional var minBack:Float;
  @:optional var minWall:Float;
  @:optional var minClearance:Float;
}

typedef ResolvedHoleLimits = {
  var policyId:String;
  var minEngagement:Float;
  var minTipGap:Float;
  var minBack:Float;
  var minWall:Float;
  var minClearance:Float;
  var overrides:HoleLimitOverrides;
}

/** Design minima, independent of anchorage or coupon evidence. Distances are mm. */
class ThreadedHolePolicy {
  public static inline final CLEARANCE_POLICY_ID = "c45-clearance-hole-v2";
  public static inline final STEEL_POLICY_ID = "c45-class8.8-vdi2230-v3";
  /** Existing published maximum assembly preload, class 8.8, mu=0.125.
   * This is the demand/sizing reference, not measured tightening evidence.
   * The table source is Optimas; VDI 2230 is the engagement basis below. */
  public static inline final ASSEMBLY_PRELOAD_REFERENCE = materia.machine.standard.FastenerTightening.STEEL_SOURCE;
  public static function assemblyPreloadN(thread:ThreadSpec):Float return materia.machine.standard.FastenerTightening
    .forThread(thread,
    materia.machine.standard.PropertyClass.Steel88).preloadN;
  /** VDI 2230 Part 1 theoretical 1.3D for Rm >500 MPa / class 8.8,
   * conservatively using that strength band for C45 bright Rm >=580 MPa.
   * Bossard, Length of engaged thread, 01-2025, bracketed VDI values:
   * https://assets.eu.ctfassets.net/0vp0u5uh75zd/3wPlDC2XQOYT3XOdwCk6lz/9a9282ffd29746a7a7f6b0149509f1cf/052_Length_engaged_thread_Fastening_EN_01_2025.pdf
   * Effective full-thread overlap excludes runout and chamfer.
   */
  public static inline final STEEL_ENGAGEMENT_DIAMETERS = 1.3;
  /** In-house machining allowance: two pitches for a bottoming tap runout.
   * Usable full thread ends before this zone; drill depth includes it. */
  public static inline final TAP_RUNOUT_PITCHES = 2.0;
  /** In-house: one pitch of free usable thread beyond the screw tip. */
  public static inline final TIP_GAP_PITCHES = 1.0;
  /** In-house: a quarter diameter of intact steel closes the resin path. */
  public static inline final BACK_WALL_DIAMETERS = 0.25;
  /** In-house: one diameter of radial steel limits edge breakout and dilation;
   * this geometric rule does not establish anchorage capacity in the casting. */
  public static inline final RADIAL_WALL_DIAMETERS = 1.0;
  /** In-house minimum separation between machined features; not bolt clearance. */
  public static inline final CLEARANCE_DIAMETERS = 0.1;

  public static function neutral(limits:ResolvedHoleLimits):materia.casting.InsertHole.InsertHoleLimits {
    final overrides:Array<{name:String, value:Float}> = [];
    final ov = limits.overrides;
    if (ov.minBack != null) overrides.push({name: "minBack", value: ov.minBack});
    if (ov.minClearance != null) overrides.push({name: "minClearance", value: ov.minClearance});
    if (ov.minEngagement != null) overrides.push({name: "minEngagement", value: ov.minEngagement});
    if (ov.minTipGap != null) overrides.push({name: "minTipGap", value: ov.minTipGap});
    if (ov.minWall != null) overrides.push({name: "minWall", value: ov.minWall});
    return {
      policyId: limits.policyId,
      threaded: {minEngagement: limits.minEngagement, minTipGap: limits.minTipGap},
      minBack: limits.minBack,
      minWall: limits.minWall,
      minClearance: limits.minClearance,
      overrides: overrides
    };
  }

  /** Unthreaded bores carry only applicable geometric rules. */
  public static function clearance(diameter:Float):materia.casting.InsertHole.InsertHoleLimits {
    if (!Math.isFinite(diameter) || diameter <= 0) throw "Clearance hole policy requires a positive diameter";
    return {
      policyId: CLEARANCE_POLICY_ID,
      threaded: null,
      minBack: diameter * BACK_WALL_DIAMETERS,
      minWall: diameter * RADIAL_WALL_DIAMETERS,
      minClearance: diameter * CLEARANCE_DIAMETERS,
      overrides: []
    };
  }

  public static function resolve(spec:ThreadSpec,
      material:InsertMaterial, ?overrides:HoleLimitOverrides):ResolvedHoleLimits {
    if (material != materia.casting.InsertMaterial.C45Bright && material != materia.casting.InsertMaterial.C45Ground) {
      throw "C45 threaded hole policy requires C45 stock; purchased sockets need their own declared policy";
    }
    if (spec == null || !spec.internal || !Math.isFinite(spec.majorDiameter) || !Math.isFinite(spec.pitch)
      || spec.majorDiameter <= 0 || spec.pitch <= 0) {
      throw "Threaded hole policy requires a valid internal thread";
    }
    if (materia.casting.InsertMaterial.InsertMaterials.specification(material).minimumTensileStrengthMPa
      <= 500) {
      throw "Threaded hole policy requires steel with Rm >500 MPa";
    }
    var recEngagement:Null<Float> = null;
    var recTipGap:Null<Float> = null;
    var recBack:Null<Float> = null;
    var recWall:Null<Float> = null;
    var recClearance:Null<Float> = null;
    var minEngagement = spec.majorDiameter * STEEL_ENGAGEMENT_DIAMETERS;
    var minTipGap = spec.pitch * TIP_GAP_PITCHES;
    var minBack = spec.majorDiameter * BACK_WALL_DIAMETERS;
    var minWall = spec.majorDiameter * RADIAL_WALL_DIAMETERS;
    var minClearance = spec.majorDiameter * CLEARANCE_DIAMETERS;
    final supplied:HoleLimitOverrides = overrides ?? {
      minEngagement: null,
      minTipGap: null,
      minBack: null,
      minWall: null,
      minClearance: null
    };
    final suppliedObj = materia.project.CanonicalJson.toJsonValue(supplied).asObject();
    if (suppliedObj != null) {
      for (entry in suppliedObj) {
        final field = entry.name;
        if ((switch field {
          case "minEngagement" | "minTipGap" | "minBack" | "minWall" | "minClearance": false;
          default: true;
        })) {
          throw "Unknown threaded hole limit override: " + field;
        }
        if (entry.value == std.json.JsonValue.Null) continue;
        final value = entry.value.asNumber();
        if (value == null || !Math.isFinite(value)
          || value <= 0) {
          throw "Threaded hole limit override must be finite and positive: " + field;
        }
        switch field {
          case "minEngagement":
            recEngagement = value;
            minEngagement = value;
          case "minTipGap":
            recTipGap = value;
            minTipGap = value;
          case "minBack":
            recBack = value;
            minBack = value;
          case "minWall":
            recWall = value;
            minWall = value;
          case "minClearance":
            recClearance = value;
            minClearance = value;
          default:
        }
      }
    }
    return {
      policyId: STEEL_POLICY_ID,
      minEngagement: minEngagement,
      minTipGap: minTipGap,
      minBack: minBack,
      minWall: minWall,
      minClearance: minClearance,
      overrides: {
        minEngagement: recEngagement,
        minTipGap: recTipGap,
        minBack: recBack,
        minWall: recWall,
        minClearance: recClearance
      }
    };
  }
}
