package materia.machine.process.program;

import materia.process.session.AssemblyRobot;
import materia.process.session.ProcessClaims;
import materia.process.session.ProcessSessionOrder;
import materia.process.session.RobotSessionProvider;
import materia.sim.runtime.SessionBuild;
import materia.sim.runtime.SessionController;
import materia.sim.runtime.SessionMembers;

/** Runs the machine's digital program on the assembly, which it must have to itself. */
class MachineDigitalProgramSessionProvider implements RobotSessionProvider {
  public static inline final ID = "machine-digital-program";

  public function new() {}

  public function id():String return ID;

  /** The live session's digital program player, or null when the machine has none. */
  public static function player(members:SessionMembers):Null<MachineDigitalProgramPlayer> {
    for (member in members.membersOf(ID)) {
      return member as? MachineDigitalProgramPlayer
        ?? throw Exception("Expected MachineDigitalProgramPlayer session member");
    }
    return null;
  }

  public function channels(build:SessionBuild, controller:SessionController):Void {}

  public function controllerBuilt(build:SessionBuild, controller:SessionController, robot:AssemblyRobot):Void {
    final machine = MachineProgramSessionProvider.machineOf(build);
    if (machine == null || machine.digitalProgram == null) return;
    final digital = machine.digitalProgram;
    // The robot's other work claims it too; a conflict with it is reported by the claim.
    build.claim(controller.robotId, ProcessClaims.DIGITAL_PROGRAM);
    final context = build.context;
    if (controller.controllerCount > 1 || machine.program != null || (context != null && context.missions() != null)
      || robot.mobile != null) {
      throw "Machine digital program needs exclusive assembly execution ownership";
    }
    build.add(ID, MachineDigitalProgramPlayer(digital, robot), ProcessSessionOrder.DIGITAL_PROGRAM);
  }

  public function environmentBuilt(build:SessionBuild):Void {}

  public function sessionBuilt(build:SessionBuild):Void {}
}
