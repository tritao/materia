package hobber.session;

import machinekit.process.guard.EnclosureGuardSessionProvider;
import machinekit.process.guard.GuardedProcess;
import processkit.session.AssemblyRobot;
import processkit.session.SessionBuild;
import processkit.session.SessionBuildContext;
import processkit.session.SessionCapabilities.SessionTimestep;
import processkit.session.SessionController;
import processkit.session.SessionMembers;
import processkit.session.SessionOrder;
import processkit.session.SessionProvider;

/** Runs the hobber's cut on the assembly; the session ticks at the hobbing controller's rate. */
class HobbingSessionProvider implements SessionProvider implements SessionTimestep {
  public static inline final ID = "hobbing";

  public function new() {}

  public function id():String return ID;

  /** The live session's hobbing player, or null when the machine does not hob. */
  public static function player(members:SessionMembers):Null<HobbingProgramPlayer> {
    for (member in members.membersOf(ID)) return member as? HobbingProgramPlayer
      ?? throw new Exception("Expected HobbingProgramPlayer session member");
    return null;
  }

  public function timestep(context:Null<SessionBuildContext>):Null<Float> {
    var machine = context == null ? null : context.machineMotion();
    return machine == null || machine.hobbing == null ? null : 1 / machine.hobbing.controllerHz;
  }

  public function channels(build:SessionBuild, controller:SessionController):Void {}

  public function controllerBuilt(build:SessionBuild, controller:SessionController, robot:AssemblyRobot):Void {}

  public function environmentBuilt(build:SessionBuild):Void {
    var context = build.context;
    var machine = context == null ? null : context.machineMotion();
    if (machine == null || machine.hobbing == null) return;
    var assembly = build.assembly;
    if (assembly == null || context == null) throw "Hobbing needs its simulated assembly";
    var player = new HobbingProgramPlayer(machine.hobbing, assembly, build.simulation, build.session, context);
    build.add(ID, player, SessionOrder.HOBBING);
    var guarded:GuardedProcess = player;
    build.put(EnclosureGuardSessionProvider.GUARDED, guarded);
  }

  public function sessionBuilt(build:SessionBuild):Void {}
}
