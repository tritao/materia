package materia.machine.pressbrake.planning;

import materia.machine.assembly.MachineAssembly;
import materia.machine.pressbrake.PressBrakeProfile;
import materia.machine.pressbrake.ToolLayout;

/** An assembly declares where its physical press datums live; planning reads their evaluated poses. */
interface PressGeometrySource {
  public function pressAssembly():MachineAssembly;
  public function pressGeometryDatums():PressGeometryDatums;
  public function pressProfile():PressBrakeProfile;
  public function pressCapacityN():Float;
  public function pressToolLayout():ToolLayout;
}
