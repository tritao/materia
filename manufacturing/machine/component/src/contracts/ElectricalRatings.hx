package materia.machine.contracts;

/** DC volts. Raw values enter at recipe and native boundaries explicitly. */
abstract DcVoltage(Float) {
  public function new(volts:Float) {
    if (!(volts > 0) || !Math.isFinite(volts)) throw "DC voltage must be finite and positive";
    this = volts;
  }

  public function volts():Float return this;
}

/** DC supply amperes; distinct from a motor winding's phase RMS current. */
abstract DcCurrent(Float) {
  public function new(amps:Float) {
    if (!(amps > 0) || !Math.isFinite(amps)) throw "DC current must be finite and positive";
    this = amps;
  }

  public function amps():Float return this;
}

/** Motor winding phase RMS amperes; distinct from DC supply current. */
abstract PhaseRmsCurrent(Float) {
  public function new(amps:Float) {
    if (!(amps > 0) || !Math.isFinite(amps)) throw "Phase RMS current must be finite and positive";
    this = amps;
  }

  public function amps():Float return this;
}

/** Continuous DC output and regenerative absorption capacity. */
typedef ElectricalSupplyRating = {
  var voltage:DcVoltage;
  var current:DcCurrent;
  var regenerativePower:Float;
}

/** A part that states the DC voltage available at a supply port. */
interface ElectricalSource {
  function outputRating(port:String):ElectricalSupplyRating;
}

/** Assumed three-phase winding data. */
typedef ServoElectricalRating = {
  final torqueConstant:Float;
  final backEmfConstant:Float;
  final phaseResistance:Float;
  final mechanicalEfficiency:Float;
}

/** Mounting flange interface every motor mount and plate receives. */
typedef MotorFlange = {
  var face:Float;
  var flangeThickness:Float;
  var pilotDiameter:Float;
  var pilotHeight:Float;
  var holeDiameter:Float;
  var holes:Array<{x:Float, y:Float}>;
  @:optional var thread:String;
  @:optional var screw:String;
  @:optional var threadDepth:Float;
}

/** Input/output shaft reduction, independent of its housing geometry. */
typedef ReducerSpec = {
  var ratio:Float;
  var efficiency:Float;
  var inputInertia:Float;
  @:optional var outputStiffness:Float;
  @:optional var stiffnessAssumed:Bool;
  var inertiaAssumed:Bool;
  var assumed:Bool;
  var diameter:Float;
  var length:Float;
  var bore:Float;
}

/** Physical spring-applied brake data, independent of the controller release policy. */
interface MotorBrakeSpec {
  function holdingTorque():Float;
  function releaseDelaySeconds():Float;
  function applicationDelaySeconds():Float;
}
