package hobber.session;

import materia.machine.process.guard.EnclosureGuardSessionProvider;
import materia.machine.process.guard.GuardedProcess;
import materia.process.session.AssemblyRobot;
import materia.process.session.SessionBuild;
import materia.process.session.SessionBuildContext;
import materia.process.session.SessionCapabilities.SessionTimestep;
import materia.process.session.SessionController;
import materia.process.session.SessionMembers;
import materia.process.session.SessionOrder;
import materia.process.session.SessionProvider;

/** Runs the hobber's cut on the assembly; the session ticks at the hobbing controller's rate. */
class HobbingSessionProvider implements SessionProvider implements SessionTimestep {
  public static inline final ID = "hobbing";

  public function new() {}

  public function id():String return ID;

  /** The live session's hobbing player, or null when the machine does not hob. */
  public static function player(members:SessionMembers):Null<HobbingProgramPlayer> {
    for (member in members.membersOf(ID)) {
      return member as? HobbingProgramPlayer
        ?? throw Exception("Expected HobbingProgramPlayer session member");
    }
    return null;
  }

  public function timestep(context:Null<SessionBuildContext>):Null<Float> {
    final machine = context?.machineMotion();
    return machine == null || machine.hobbing == null ? null : 1 / machine.hobbing.controllerHz;
  }

  public function channels(build:SessionBuild, controller:SessionController):Void {}

  public function controllerBuilt(build:SessionBuild, controller:SessionController, robot:AssemblyRobot):Void {}

  public function environmentBuilt(build:SessionBuild):Void {
    final context = build.context;
    final machine = context?.machineMotion();
    if (machine == null || machine.hobbing == null) return;
    final assembly = build.assembly;
    if (assembly == null || context == null) throw "Hobbing needs its simulated assembly";
    final player = HobbingProgramPlayer(machine.hobbing, assembly, build.simulation, build.session, context);
    build.add(ID, player, SessionOrder.HOBBING);
    final guarded:GuardedProcess = player;
    build.put(EnclosureGuardSessionProvider.GUARDED, guarded);
  }

  public function sessionBuilt(build:SessionBuild):Void {}
}
