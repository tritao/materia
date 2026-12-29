package materia.machine.screwdriving;

import materia.machine.assembly.MachineAssembly;
import materia.machine.robotics.ArmTool;
import materia.machine.robotics.EndEffector;
import materia.machine.robotics.EndEffectorPlate;
import materia.machine.robotics.RobotFlange;

/** Straight spindle with compliant feed, mounted on the arm's flange adapter. */
class ArmScrewdrivingTool implements ArmTool {
  public final spindle:ScrewdriverSpindle;

  public function new(bit:ScrewdriverBit) spindle = ScrewdriverSpindle(bit);

  public function build(flange:RobotFlange):EndEffector {
    final result = EndEffector();
    result.addComponent("plate", EndEffectorPlate(flange));
    result.include("driver", spindle);
    result.mount("plate", "robot");
    result.addMate("driver-mount", "fixed", "plate", "tool", "driver/body", "mount");
    result.exposePort("power", "driver/body", "power");
    result.exposePort("control", "driver/body", "control");
    result.exposePort("vacuum", "driver/body", "vacuum");
    result.workingFrame("tcp", "driver/carrier", "tcp", true);
    return result;
  }
  public function expose(arm:MachineAssembly):Void {
    arm.exposeConnector("toolTcp", "tool/driver/carrier", "tcp");
    arm.exposePort("driverPower", "tool/driver/body", "power");
    arm.exposePort("driverControl", "tool/driver/body", "control");
    arm.exposePort("driverVacuum", "tool/driver/body", "vacuum");
  }
}
