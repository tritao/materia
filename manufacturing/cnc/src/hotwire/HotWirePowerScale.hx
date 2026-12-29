package materia.cnc.hotwire;

/** Meaning of S/fullScaleS in the configured controller output. */
enum HotWirePowerScale {
  /** Fraction of nominal hot-resistance voltage; watts scale quadratically. */
  Voltage;
  /** Fraction of watts, for a controller configured with that mapping. */
  Power;
}
