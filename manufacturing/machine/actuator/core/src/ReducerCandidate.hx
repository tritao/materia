package materia.machine.actuator;

typedef ReducerEnvelope = {
  var outerDiameterMm:Value;
  var lengthMm:Value;
  var boreMm:Value;
}
typedef ReducerCandidate = {
  var kind:String;
  var ratio:Value;
  /** Output torque Nm and input speed rpm. */
  var efficiency:(Float, Float) -> Value;
  var torsionalStiffnessNmPerRad:Value;
  var backlashArcmin:Value;
  var hysteresisArcmin:Value;
  var ratedTorqueNm:Value;
  var peakTorqueNm:Value;
  var shockTorqueNm:Value;
  var lifeHours:Null<Value>;
  /** Input speed rating; null means unverified, not infinite. */
  var maxInputSpeedRpm:Null<Value>;
  var massKg:Value;
  var inertiaInputKgM2:Value;
  var envelope:ReducerEnvelope;
  var inputInterface:Null<std.json.JsonValue>;
  var outputInterface:Null<std.json.JsonValue>;
  var design:Null<std.json.JsonValue>;
  var warnings:Array<String>;
}
