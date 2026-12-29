package materia.machine.actuator;

/** Provenance of an engineering value, independent of the transmission package.
 * Ordered by epistemic strength: Assumed < Stated < Derived < Measured. */
enum Basis {
  Assumed;
  Stated;
  Derived;
  Measured;
}
