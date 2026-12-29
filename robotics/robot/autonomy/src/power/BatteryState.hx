package materia.robot.power;

/** Electrical charge, voltage, current, temperature, and optional energy readings for a battery. */
typedef BatteryElectrical = {
  chargeFraction:Float,
  voltageVolts:Float,
  currentAmps:Float,
  temperatureCelsius:Float,
  ?remainingEnergyWattHours:Float
}

/** Source and receipt timestamps and clocks for a battery observation. */
typedef BatteryStamp = {
  sourceTimestampNs:Int64,
  receivedTimestampNs:Int64,
  sourceClockId:String,
  receivedClockId:String
}

/** Immutable battery observation with charge fraction and clock provenance. */
class BatteryState {
  public final chargeFraction:Float;
  public final voltageVolts:Float;
  /** Positive current means discharge; negative current means charging. */
  public final currentAmps:Float;
  public final temperatureCelsius:Float;
  public final sourceTimestampNs:Int64;
  public final receivedTimestampNs:Int64;
  public final sourceClockId:String;
  public final receivedClockId:String;
  public final remainingEnergyWattHours:Null<Float>;

  public function new(public final batteryId:String,
      electrical:BatteryElectrical,
      stamp:BatteryStamp) {
    final chargeFraction = electrical.chargeFraction;
    final voltageVolts = electrical.voltageVolts;
    final currentAmps = electrical.currentAmps;
    final temperatureCelsius = electrical.temperatureCelsius;
    final remainingEnergyWattHours = electrical.remainingEnergyWattHours;
    final sourceClockId = stamp.sourceClockId;
    final receivedClockId = stamp.receivedClockId;
    if (batteryId == null || batteryId == ""
      || !Math.isFinite(chargeFraction) || chargeFraction < 0.0 || chargeFraction > 1.0 || !Math.isFinite(voltageVolts)
      || voltageVolts < 0.0 || !Math.isFinite(currentAmps) || !Math.isFinite(temperatureCelsius)
      || sourceClockId == null || sourceClockId == "" || receivedClockId == null
      || receivedClockId == "" || (remainingEnergyWattHours != null && (!Math.isFinite(remainingEnergyWattHours)
      || remainingEnergyWattHours < 0.0))) {
      throw "Battery state values are invalid";
    }
    this.chargeFraction = chargeFraction;
    this.voltageVolts = voltageVolts;
    this.currentAmps = currentAmps;
    this.temperatureCelsius = temperatureCelsius;
    this.sourceTimestampNs = stamp.sourceTimestampNs;
    this.receivedTimestampNs = stamp.receivedTimestampNs;
    this.sourceClockId = sourceClockId;
    this.receivedClockId = receivedClockId;
    this.remainingEnergyWattHours = remainingEnergyWattHours;
  }
}
