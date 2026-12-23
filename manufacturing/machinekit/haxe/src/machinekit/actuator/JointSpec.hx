package machinekit.actuator;

/** Requirements, not a reducer design. Duty samples are consecutive and repeat.
 * Torque and speed are signed at the joint output; opposite signs indicate regeneration. */
struct DutySample implements Hashable {
  public final torqueNm:Float;
  public final speedRpm:Float;
  public final durationS:Float;

  public function new(torqueNm:Float, speedRpm:Float, durationS:Float) {
    this.torqueNm = torqueNm;
    this.speedRpm = speedRpm;
    this.durationS = durationS;
  }
}
typedef ReducerPreference = {
  var kind:String;
  var options:Null<std.json.JsonValue>;
}
typedef JointSpec = {
  var ratedTorqueNm:Float;
  var peakTorqueNm:Float;
  var shockTorqueNm:Float;
  var speedAtRatedRpm:Float;
  var maxSpeedRpm:Float;
  var dutyProfile:Array<DutySample>;
  var outputBearingRadialLoadN:Float;
  var outputBearingAxialLoadN:Float;
  var outputBearingMomentNm:Float;
  var maxOuterDiameterMm:Float;
  var maxLengthMm:Float;
  var minBoreMm:Float;
  var massTargetKg:Float;
  var style:String;
  var mountPattern:String;
  var maxBacklashArcmin:Float;
  var minTorsionalStiffnessNmPerArcmin:Float;
  var maxPositionErrorArcmin:Float;
  var busVoltageV:Float;
  /** Short-time phase current limit in sinusoidal RMS amps (peak amplitude = sqrt(2) * RMS). */
  var maxPhaseCurrentRmsA:Float;
  var pwmKhz:Float;
  var brake:Bool;
  var outputEncoder:Bool;
  var torqueSensing:Bool;
  var ipRating:String;
  var reducerPreference:ReducerPreference;
}
