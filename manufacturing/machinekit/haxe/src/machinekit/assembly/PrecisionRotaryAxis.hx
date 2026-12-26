package machinekit.assembly;

import machinekit.motion.RotaryAxisSpec;

/** RA-D8: interchangeable bought and built rotary axes, without exposing their internal parts. */
interface PrecisionRotaryAxis {
  function assembly():MachineAssembly;
  function specification():RotaryAxisSpec;
}
