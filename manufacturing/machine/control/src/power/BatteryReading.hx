package materia.machine.control.power;

/** Local simulation observation of a battery pack; transport clocks are added by its runtime adapter. */
class BatteryReading {
  /** Positive current means discharge; negative current means charging. */
  public final currentAmps:Float;

  public function new(public final batteryId:String,
      public final chargeFraction:Float,
      public final voltageVolts:Float,
      currentAmps:Float,
      public final temperatureCelsius:Float,
      public final remainingEnergyWattHours:Float,
      public final sourceTimestampNs:Int64) {
    this.currentAmps = currentAmps;
  }
}
