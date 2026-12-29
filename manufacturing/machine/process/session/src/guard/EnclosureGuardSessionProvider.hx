package materia.machine.process.guard;

import materia.process.session.AssemblyRobot;
import materia.process.session.SessionBuild;
import materia.process.session.SessionController;
import materia.process.session.SessionKey;
import materia.process.session.SessionMembers;
import materia.process.session.SessionOrder;
import materia.process.session.SessionProvider;

/** Runs the machine's enclosure guard on the assembly, over the guarded process another provider shares. */
class EnclosureGuardSessionProvider implements SessionProvider {
  public static inline final ID = "enclosure-guard";
  /** The process the guard stops while its door is open; a provider of such a process puts it here. */
  public static final GUARDED = SessionKey<GuardedProcess>("enclosure-guard.guarded",
    raw -> raw as? GuardedProcess);

  public function new() {}

  public function id():String return ID;

  /** The live session's guard, or null when the machine has none. */
  public static function player(members:SessionMembers):Null<EnclosureGuardPlayer> {
    for (member in members.membersOf(ID)) {
      return member as? EnclosureGuardPlayer
        ?? throw Exception("Expected EnclosureGuardPlayer session member");
    }
    return null;
  }

  public function channels(build:SessionBuild, controller:SessionController):Void {}

  public function controllerBuilt(build:SessionBuild, controller:SessionController, robot:AssemblyRobot):Void {}

  public function environmentBuilt(build:SessionBuild):Void {
    final context = build.context;
    final machine = context?.machineMotion();
    if (context == null || machine == null || machine.enclosureGuard == null) return;
    final assembly = build.assembly;
    if (assembly == null) throw "Enclosure guard needs one assembled machine runtime";
    build.add(ID, EnclosureGuardPlayer(machine.enclosureGuard,
      assembly,
      build.session,
      context,
      build.simulation,
      build.get(GUARDED)), SessionOrder.GUARD);
  }

  public function sessionBuilt(build:SessionBuild):Void {}
}
