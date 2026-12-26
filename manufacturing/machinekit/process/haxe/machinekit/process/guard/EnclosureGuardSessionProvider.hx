package machinekit.process.guard;

import processkit.session.AssemblyRobot;
import processkit.session.SessionBuild;
import processkit.session.SessionController;
import processkit.session.SessionKey;
import processkit.session.SessionMembers;
import processkit.session.SessionOrder;
import processkit.session.SessionProvider;

/** Runs the machine's enclosure guard on the assembly, over the guarded process another provider shares. */
class EnclosureGuardSessionProvider implements SessionProvider {
  public static inline final ID = "enclosure-guard";
  /** The process the guard stops while its door is open; a provider of such a process puts it here. */
  public static final GUARDED = new SessionKey<GuardedProcess>("enclosure-guard.guarded",
    raw -> raw as? GuardedProcess);

  public function new() {}

  public function id():String return ID;

  /** The live session's guard, or null when the machine has none. */
  public static function player(members:SessionMembers):Null<EnclosureGuardPlayer> {
    for (member in members.membersOf(ID)) return member as? EnclosureGuardPlayer
      ?? throw new Exception("Expected EnclosureGuardPlayer session member");
    return null;
  }

  public function channels(build:SessionBuild, controller:SessionController):Void {}

  public function controllerBuilt(build:SessionBuild, controller:SessionController, robot:AssemblyRobot):Void {}

  public function environmentBuilt(build:SessionBuild):Void {
    var context = build.context;
    var machine = context == null ? null : context.machineMotion();
    if (context == null || machine == null || machine.enclosureGuard == null) return;
    var assembly = build.assembly;
    if (assembly == null) throw "Enclosure guard needs one assembled machine runtime";
    build.add(ID, new EnclosureGuardPlayer(machine.enclosureGuard,
      assembly,
      build.session,
      context,
      build.simulation,
      build.get(GUARDED)), SessionOrder.GUARD);
  }

  public function sessionBuilt(build:SessionBuild):Void {}
}
