package materia.toolpath.path;

class HeatSetpoints {
  public static function value(setpoint:HeatSetpoint):Float return switch setpoint {
    case Temperature(value), Power(value):
      value;
  };

  public static function temperature(setpoint:HeatSetpoint):Float return switch setpoint {
    case Temperature(value):
      value;
    case Power(_):
      throw "A printer heater needs a temperature setpoint, not wire power";
  };

  public static function validate(setpoint:HeatSetpoint):Void {
    if (setpoint == null) throw "Heat needs a setpoint";
    final number = value(setpoint);
    if (!Math.isFinite(number) || number < 0) throw "Heat needs a finite non-negative temperature or power";
  }
}
