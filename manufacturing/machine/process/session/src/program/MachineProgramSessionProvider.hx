package materia.machine.process.program;

import materia.process.session.AssemblyRobot;
import materia.process.session.SessionBuild;
import materia.process.session.SessionClaim.SessionClaimKind;
import materia.process.session.SessionController;
import materia.process.session.SessionMembers;
import materia.process.session.SessionOrder;
import materia.process.session.SessionProvider;
import materia.project.SceneArtifact.SceneArtifactMachineMotion;

/** Runs the machine's axis program on the controller whose robot has the program's first axis. */
class MachineProgramSessionProvider implements SessionProvider {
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
    final machine = machineOf(build);
    if (machine == null || machine.program == null || machine.program.axes.length == 0) return;
    final program = machine.program;
    if (![for (joint in robot.model.joints) joint.id].contains(program.axes[0])) return;
    build.claim(controller.robotId, SessionClaimKind.AxisProgram);
    final id = controller.id();
    build.add(ID, MachineProgramPlayer(program,
      robot,
      build.session,
      machine.virtualDevice == true,
      build.signals == null || id == null ? null : build.signals.inputFor(id)), SessionOrder.MACHINE_PROGRAM);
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
