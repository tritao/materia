package materia.toolpath.motion;

import materia.toolpath.path.HeatSetpoint;
import materia.toolpath.path.HeatSetpoints;

/** Converts a typed heat request to the controller's analog output units. */
class HeaterBinding {
  public final resistance:Null<Float>;

  /** No resistance: a temperature controller. Otherwise an open-loop voltage
      supply, using resistance at the nominal cutting temperature. */
  public function new(?resistance:Float, public final maxVolts:Float = 0, public final maxAmps:Float = 0,
      public final wires:Int = 1) {
    if (resistance != null) {
      for (v in [resistance, maxVolts, maxAmps]) {
        if (!Math.isFinite(v) || v <= 0) throw "Wire heating needs positive resistance, voltage and current limits";
      }
      if (wires < 1) throw "Wire heating needs at least one wire";
    }
    this.resistance = resistance;
  }

  public function command(setpoint:HeatSetpoint):Float {
    HeatSetpoints.validate(setpoint);
    return switch setpoint {
      case Temperature(value):
        if (resistance != null) throw "An open-loop wire supply needs a power setpoint";
        value;
      case Power(watts):
        if (resistance == null) throw "A temperature heater needs a temperature setpoint";
        final volts = Math.sqrt(watts * resistance);
        if (!Math.isFinite(volts) || volts > maxVolts || wires * volts / resistance > maxAmps)
          throw "Wire power exceeds the supply's voltage or current rating";
        volts;
    };
  }

  public function ready(channels:ToolpathChannels, name:String):String
    return resistance == null ? channels.heaterAtTemperature(name) : channels.heaterSettled(name);
}
