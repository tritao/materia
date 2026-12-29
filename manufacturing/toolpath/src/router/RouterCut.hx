package materia.toolpath.router;

typedef RouterCutSpec = {
  operation:String,
  bit:RouterBit,
  rpm:Float,
  chipMm:Float,
  minChipMm:Float,
  maxChipMm:Float,
  energyJPerMm3:Float,
  depthMm:Float,
  widthMm:Float,
  maxFeedMPerMinute:Float,
  maxRpm:Float
}

/** Explicit planning inputs: chip loads in mm/tooth; energy in J/mm3.
    Values are assumptions until qualified for the actual bit/material lot. */
class RouterCut {
  public static function evaluate(spec:RouterCutSpec):RouterCutResult {
    final operation = spec.operation;
    final bit = spec.bit;
    final rpm = spec.rpm;
    final chipMm = spec.chipMm;
    final minChipMm = spec.minChipMm;
    final maxChipMm = spec.maxChipMm;
    final energyJPerMm3 = spec.energyJPerMm3;
    final depthMm = spec.depthMm;
    final widthMm = spec.widthMm;
    final maxFeedMPerMinute = spec.maxFeedMPerMinute;
    final maxRpm = spec.maxRpm;
    if (operation == "") throw "Cut needs an operation name";
    for (v in [rpm, chipMm, minChipMm, maxChipMm, energyJPerMm3, depthMm,
      widthMm, maxFeedMPerMinute, maxRpm]) {
      if (!Math.isFinite(v) || v <= 0) throw operation + ": invalid cutting input";
    }
    final flute = bit.tool.fluteLength;
    if (flute == null) throw operation + ": cutter needs flute length";
    if (minChipMm > maxChipMm || depthMm > flute * 1000
      || widthMm > bit.tool.diameter * 1000) {
      throw operation + ": invalid chip range or engagement exceeds cutter";
    }
    final speed = Math.min(rpm, maxRpm);
    final requested = rpm * bit.flutes * chipMm / 1000;
    final feed = Math.min(speed * bit.flutes * chipMm / 1000, maxFeedMPerMinute);
    final actualChip = feed * 1000 / (speed * bit.flutes);
    final power = energyJPerMm3 * depthMm * widthMm * feed * 1000 / 60;
    final omega = speed * 2 * Math.PI / 60;
    final torque = power / omega;
    // Mean tangential cutting force; 2x envelope covers intermittent tooth loading.
    final mean = power / (omega * bit.tool.diameter / 2);
    return {
      operation: operation,
      rpm: speed,
      requestedFeedMPerMinute: requested,
      feedMPerMinute: feed,
      chipMm: actualChip,
      meltingRisk: actualChip < minChipMm,
      aboveChipRange: actualChip > maxChipMm,
      powerW: power,
      torqueNm: torque,
      meanForceN: mean,
      forceEnvelopeN: 2 * mean,
      assumed: true
    };
  }
}
