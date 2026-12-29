package materia.robot.runtime;

/** The physical quantity selected by the shared cylinder process binding. */
enum CylinderControl {
  PressureEffort;
  /** Pressure effort with ideal cross-piloted 3:1 load checks. */
  PressureHeld;
  FlowLimited;
}
