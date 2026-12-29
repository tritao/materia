import materia.motion.robot.PlanCheck;
import materia.toolpath.router.RouterBit;
import materia.toolpath.router.RouterCut;
import materia.toolpath.router.RouterCutResult;
import materia.toolpath.router.RouterMaterialCatalog;

/** Qualified-input seam for SR4/SR8; all numeric cutting inputs remain assumptions. */
class SheetRouterCutting {
  public static function bit():RouterBit return RouterBit({
    number: 1,
    diameter: 0.006,
    cuttingLength: 0.025,
    stickOut: 0.060,
    gaugeLength: 0.120,
    flutes: 2,
    helix: "compression",
    collet: "ER32-6",
    holder: "ISO30",
    holderDiameter: 0.050,
    holderLength: 0.060
  });
  public static function cut(material:String, depthMm:Float, widthMm:Float, ?feedChipMm:Float):RouterCutResult {
    final data = RouterMaterialCatalog.get(material);
    if (data == null) throw "No router cutting data: " + material;
    final row = data.chipLoads[0];
    final result = RouterCut.evaluate({
      operation: material + " profile",
      bit: bit(),
      rpm: 18000,
      chipMm: feedChipMm ?? row.nominalChipMm,
      minChipMm: row.minChipMm,
      maxChipMm: row.maxChipMm,
      energyJPerMm3: data.specificEnergyJPerMm3,
      depthMm: depthMm,
      widthMm: widthMm,
      maxFeedMPerMinute: 20,
      maxRpm: 24000
    });
    // Assumed 6 kW constant-torque spindle below 24 krpm: 2.387 Nm.
    final torque = 6000 / (24000 * 2 * Math.PI / 60);
    if (result.forceEnvelopeN
      > 300) {
      throw result.operation + ": exceeds 300 N process envelope; reduce axial depth/feed";
    }
    PlanCheck.spindle(result.operation, result.powerW, result.torqueNm, torque * result.rpm * 2 * Math.PI / 60, torque);
    return result;
  }
  public static function forceEnvelopeN():Float {
    var maximum = 0.0;
    for (id in ["plywood-birch", "mdf", "acrylic"]) {
      final c = cut(id, 6, 6);
      maximum = Math.max(maximum, c.forceEnvelopeN);
    }
    return maximum;
  }
}
