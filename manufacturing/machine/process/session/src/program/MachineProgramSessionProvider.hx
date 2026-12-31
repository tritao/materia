package materia.machine.process.program;

import materia.process.session.AssemblyRobot;
import materia.process.session.ProcessClaims;
import materia.process.session.ProcessSessionOrder;
import materia.process.session.RobotSessionBuild;
import materia.process.session.RobotSessionProvider;
import materia.project.SceneArtifact.SceneArtifactMachineMotion;
import materia.sim.runtime.SessionBuild;
import materia.sim.runtime.SessionController;
import materia.sim.runtime.SessionMembers;

/** Runs the machine's axis program on the controller whose robot has the program's first axis. */
class MachineProgramSessionProvider implements RobotSessionProvider {
  public static inline final ID = "machine-program";

  public function new() {}

  public function id():String return ID;

  /** The live session's axis program player, or null when the machine has none. */
  public static function player(members:SessionMembers):Null<MachineProgramPlayer> {
    for (member in members.membersOf(ID)) {
      return member as? MachineProgramPlayer
        ?? throw Exception("Expected MachineProgramPlayer session member");
    }
    return null;
  }

  public function channels(build:SessionBuild, controller:SessionController):Void {}

  public function controllerBuilt(build:SessionBuild, controller:SessionController, robot:AssemblyRobot):Void {
    final robots = RobotSessionBuild.of(build);
    final machine = machineOf(build);
    if (machine == null || machine.program == null || machine.program.axes.length == 0) return;
    final program = machine.program;
    if (![for (joint in robot.model.joints) joint.id].contains(program.axes[0])) return;
    build.claim(controller.robotId, ProcessClaims.AXIS_PROGRAM);
    final id = controller.id();
    build.add(ID, MachineProgramPlayer(program,
      robot,
      build.session,
      machine.virtualDevice == true,
      robots.signals == null || id == null ? null : robots.signals.inputFor(id)), ProcessSessionOrder.MACHINE_PROGRAM);
  }

  public function environmentBuilt(build:SessionBuild):Void {
    final machine = machineOf(build);
    if (machine != null && machine.program != null
      && build.membersOf(ID).length == 0) {
      throw "Machine axis program has no controller owning its axes";
    }
  }

  public function sessionBuilt(build:SessionBuild):Void {}

  public static function machineOf(build:SessionBuild):Null<SceneArtifactMachineMotion> {
    final context = build.context;
    return context?.machineMotion();
  }
}
