package machinekit.fluid;

/** Directional spool behaviour exposed by a fluid valve component. */
enum ValveControlSpec {
  PressureEffort(doubleSolenoid:Bool, normallyToA:Bool);
  /** Directional valve with cross-piloted 3:1 non-return checks on both cylinder ports. */
  PressureHeld(doubleSolenoid:Bool, normallyToA:Bool);
  ClosedCentre;
}
