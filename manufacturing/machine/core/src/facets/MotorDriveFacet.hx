package materia.machine.facets;

import materia.component.Blueprint;
import std.expression.Value;
import std.units.AngularVelocity;
import std.units.Current;
import std.units.Power;
import std.units.Torque;
import std.units.Voltage;

/**
 * Pure-data motor drive rating facet (`machinekit.motor-rating`).
 *
 * Uses `std.units` (`Power`, `Torque`, `AngularVelocity`, `Voltage`, `Current`) for typed
 * engineering calculations while encoding into a standard `materia.component.BlueprintFacet`.
 */
struct MotorDriveFacet {
  public static inline final KIND = "machinekit.motor-rating";

  public final series:String;
  public final power:Power;
  public final ratedTorque:Torque;
  public final peakTorque:Torque;
  public final ratedSpeed:AngularVelocity;
  public final maxSpeed:AngularVelocity;
  public final brake:Bool;
  public final sealing:String;
  public final busVoltage:Null<Voltage> = null;
  public final ratedCurrent:Null<Current> = null;
  public final shaftPort:Null<String> = null;
  public final flangePort:Null<String> = null;

  public function validate():Result<Void, String> {
    if (series.trim() == "") return Err("MotorDriveFacet needs a non-empty series");
    if (!power.isFinite() || power <= Power.zero()) return Err("MotorDriveFacet power must be positive");
    if (!ratedTorque.isFinite() || ratedTorque <= Torque.zero())
      return Err("MotorDriveFacet ratedTorque must be positive");
    if (!peakTorque.isFinite() || peakTorque < ratedTorque)
      return Err("MotorDriveFacet peakTorque must be >= ratedTorque");
    if (!ratedSpeed.isFinite() || ratedSpeed <= AngularVelocity.zero())
      return Err("MotorDriveFacet ratedSpeed must be positive");
    if (!maxSpeed.isFinite() || maxSpeed < ratedSpeed)
      return Err("MotorDriveFacet maxSpeed must be >= ratedSpeed");
    if (sealing.trim() == "") return Err("MotorDriveFacet needs a non-empty sealing rating");
    if (busVoltage != null && (!busVoltage.isFinite() || busVoltage <= Voltage.zero()))
      return Err("MotorDriveFacet busVoltage must be positive");
    if (ratedCurrent != null && (!ratedCurrent.isFinite() || ratedCurrent <= Current.zero()))
      return Err("MotorDriveFacet ratedCurrent must be positive");
    return Ok();
  }

  /** Mechanical power implied by `ratedTorque * ratedSpeed`. */
  public function shaftPower():Power return ratedTorque * ratedSpeed;

  /** Encode to a pure-data `BlueprintFacet` compatible with existing `machinekit.motor-rating` consumers. */
  public function toFacet():BlueprintFacet {
    final fields:Map<String, Value> = [
      "series" => Text(series),
      "power" => FacetCodec.powerValue(power),
      "ratedTorque" => FacetCodec.torqueValue(ratedTorque),
      "peakTorque" => FacetCodec.torqueValue(peakTorque),
      "ratedRpm" => FacetCodec.rpmValue(ratedSpeed),
      "maxRpm" => FacetCodec.rpmValue(maxSpeed),
      "brake" => Boolean(brake),
      "sealing" => Text(sealing)
    ];
    if (busVoltage != null) fields.set("busVoltage", FacetCodec.voltageValue(busVoltage));
    if (ratedCurrent != null) fields.set("ratedCurrent", FacetCodec.currentValue(ratedCurrent));
    if (shaftPort != null && shaftPort.trim() != "") fields.set("shaftPort", Text(shaftPort));
    if (flangePort != null && flangePort.trim() != "") fields.set("flangePort", Text(flangePort));
    return BlueprintFacet(KIND, fields);
  }

  public static function fromFacet(facet:BlueprintFacet):Result<MotorDriveFacet, String> {
    _ = try FacetCodec.requireKind(facet, KIND);
    final f = facet.fields;
    final decoded = MotorDriveFacet(try FacetCodec.requireText(f, "series"),
      try FacetCodec.requirePower(f, "power"), try FacetCodec.requireTorque(f, "ratedTorque"),
      try FacetCodec.requireTorque(f, "peakTorque"), try FacetCodec.requireRpm(f, "ratedRpm"),
      try FacetCodec.requireRpm(f, "maxRpm"), try FacetCodec.requireBool(f, "brake"),
      try FacetCodec.requireText(f, "sealing"), try FacetCodec.optionalVoltage(f, "busVoltage"),
      try FacetCodec.optionalCurrent(f, "ratedCurrent"), try FacetCodec.optionalText(f, "shaftPort"),
      try FacetCodec.optionalText(f, "flangePort"));
    _ = try decoded.validate();
    return Ok(decoded);
  }

  public static function fromBlueprint(blueprint:Blueprint):Result<Null<MotorDriveFacet>, String> {
    final facet = blueprint.facet(KIND);
    if (facet == null) return Ok(null);
    return Ok(try fromFacet(facet));
  }
}
