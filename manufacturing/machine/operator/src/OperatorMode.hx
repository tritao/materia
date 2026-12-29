package materia.machine.operator;

/** Operating modes the machine offers; the HMI and pendant refuse motion outside them. */
enum OperatorMode {
  Auto;
  Mdi;
  Jog;
}
