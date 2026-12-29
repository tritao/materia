package materia.machine.assembly;

import materia.machine.motion.RotaryAxisSpec;

/** RA-D8: interchangeable bought and built rotary axes, without exposing their internal parts. */
interface PrecisionRotaryAxis {
  function assembly():MachineAssembly;
  function specification():RotaryAxisSpec;
}
