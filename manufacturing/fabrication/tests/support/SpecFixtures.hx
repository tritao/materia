package materia.fabrication.testing;

import materia.tooling.export.FabricationSpec;
import materia.tooling.process.CastingProcessSpec;

/** The fabrication and casting-process specs the tooling tests start from: nothing measured, so nothing is ready. */
class SpecFixtures {
  public static function fabrication():FabricationSpec return {
    revision: 1,
    sheetMaterialId: "tooling-coated-board",
    solvent: Unknown,
    adhesiveContainsEPS: null,
    resinReference: "test-only resin",
    compatibilityEvidence: [],
    gravityMps2: 9.80665,
    loadFactor: 1.5,
    mixBearingStressMPa: null,
    mixTensileStrengthMPa: null,
    compactionPressurePa: null,
    compactionEvidence: [],
    plates: [],
    braces: [],
    fasteners: [],
    coreRestraints: [],
    rigidRestraints: [],
    blankMarginMm: 10,
    blankKerfMm: 3.2,
    couponClearancesMm: [0.2, 0.3, 0.4]
  };

  public static function process():CastingProcessSpec return {
    id: "process-test",
    revision: 1,
    recipeFingerprint: std.crypto.Sha256.digest(std.bytes.Bytes.ofString("test-recipe")).toHex(),
    pourRateMm3PerSecond: null,
    maximumAirEscapeWidthMm: null,
    mixComposition: null,
    mixer: null,
    castability: {
      maximumAggregateSizeMm: null,
      minimumPassageAggregateRatio: null,
      minimumWallAggregateRatio: 5,
      steelAggregateMarginMm: 5,
      steelSpacingAggregateRatio: 4.0 / 3.0,
      evidence: []
    },
    compound: {
      reference: materia.casting.CastingInput.CastingTextInput.Unresolved("Production compound and datasheet"),
      thickness: CompoundThicknessLimit.Unresolved("Compound section/layer thickness"),
      maximumMassPerLiftKg: materia.casting.CastingInput.Unresolved("Compound mass per lift")
    }
  };
}
