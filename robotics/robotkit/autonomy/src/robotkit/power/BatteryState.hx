package robotkit.power;

/** Immutable battery observation with charge fraction and clock provenance. */
class BatteryState {
  /** Positive current means discharge; negative current means charging. */
  public final currentAmps:Float;
  public final remainingEnergyWattHours:Null<Float>;

  public function new(public final batteryId:String,
      public final chargeFraction:Float,
      public final voltageVolts:Float,
      currentAmps:Float,
      public final temperatureCelsius:Float,
      public final sourceTimestampNs:Int64,
      public final receivedTimestampNs:Int64,
      public final sourceClockId:String,
      public final receivedClockId:String,
      ?remainingEnergyWattHours:Float) {
    if (batteryId == null || batteryId == ""
      || !Math.isFinite(chargeFraction) || chargeFraction < 0.0 || chargeFraction > 1.0 || !Math.isFinite(voltageVolts)
      || voltageVolts < 0.0 || !Math.isFinite(currentAmps) || !Math.isFinite(temperatureCelsius)
      || sourceClockId == null || sourceClockId == "" || receivedClockId == null
      || receivedClockId == "" || (remainingEnergyWattHours != null && (!Math.isFinite(remainingEnergyWattHours)
      || remainingEnergyWattHours < 0.0))) {
      throw "Battery state values are invalid";
    }
    this.currentAmps = currentAmps;
    this.remainingEnergyWattHours = remainingEnergyWattHours;
  }
}
