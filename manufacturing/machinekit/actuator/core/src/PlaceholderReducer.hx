package machinekit.actuator;

import machinekit.actuator.ReducerGenerator.ReducerProposal;

/** A fixed, explicitly assumed reducer; no geometry or manufacturing claims. */
class PlaceholderReducer implements ReducerGenerator {
  public function kind():String return candidate.kind;
  final candidate:ReducerCandidate;
  public function new(candidate:ReducerCandidate) {
    this.candidate = candidate;
    var c = candidate;
    if (!(c.ratio.value > 0 && c.efficiency(0, 0).value > 0 && c.efficiency(0, 0).value <= 1
      && c.envelope.outerDiameterMm.value > c.envelope.boreMm.value && c.envelope.boreMm.value >= 0
      && c.envelope.lengthMm.value > 0 && c.massKg.value >= 0 && c.inertiaInputKgM2.value >= 0
      && c.torsionalStiffnessNmPerRad.value > 0 && c.backlashArcmin.value >= 0
      && c.ratedTorqueNm.value > 0 && c.peakTorqueNm.value >= c.ratedTorqueNm.value
      && c.shockTorqueNm.value >= c.peakTorqueNm.value)) {
      throw "invalid reducer";
    }
  }
  public function propose(space:ReducerSpace, load:ReducerLoad, opts:Null<std.json.JsonValue>):ReducerProposal {
    var c = candidate, reasons:Array<String> = [];
    if (opts != null) reasons.push("placeholder has no options");
    if (c.envelope.outerDiameterMm.value > space.outerDiameterMm || c.envelope.lengthMm.value > space.lengthMm
      || c.envelope.boreMm.value < space.boreMm) {
      reasons.push("reducer envelope");
    }
    if (c.ratio.value < space.targetRatioMin || c.ratio.value > space.targetRatioMax) reasons.push("reducer ratio");
    if (space.inputSpeedMaxRpm <= 0
      || !Math.isFinite(space.inputSpeedMaxRpm)) {
      reasons.push("input speed must be finite and positive");
    }
    else if (c.maxInputSpeedRpm == null) reasons.push("reducer input speed rating unknown");
    else if (space.inputSpeedMaxRpm > c.maxInputSpeedRpm.value) reasons.push("reducer input speed");
    if (c.ratedTorqueNm.value < load.ratedTorqueNm || c.peakTorqueNm.value < load.peakTorqueNm
      || c.shockTorqueNm.value < load.shockTorqueNm) {
      reasons.push("reducer load");
    }
    return {candidates: reasons.length == 0 ? [c] : [], reasons: reasons};
  }
}
