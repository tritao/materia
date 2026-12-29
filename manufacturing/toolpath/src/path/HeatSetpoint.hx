package materia.toolpath.path;

/** The physical quantity a heater is asked to hold or deliver. Zero is off. */
enum HeatSetpoint {
  Temperature(celsius:Float);
  /** Watts per wire, not the combined supply power. */
  Power(watts:Float);
}
