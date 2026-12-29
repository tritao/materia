package materia.process.pressbrake;

/** Measured handshake phases, independent of controller or simulation hosting. */
enum PressBrakePhase {
  Idle;
  Positioning;
  ClosingToClamp;
  Clamped;
  Withdrawing;
  Working;
  Bottom;
  Decompressing;
  Opening;
  Fault;
  /** Decompressed and stationary while the robot performs a checked extraction. */
  AwaitingExtraction;
}
