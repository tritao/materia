package app;

import processkit.session.AssemblyRobot;
import processkit.session.SessionBuild;
import processkit.session.SessionClaim.SessionClaimKind;
import processkit.session.SessionClaim.SessionClaims;
import processkit.session.SessionController;
import processkit.session.SessionMembers;
import processkit.session.SessionOrder;
import processkit.session.SessionProvider;
import toolpathkit.motion.PrintProgramPlayer;

/** Runs the project's print job on the robot with the heaters. A bad print program fails the build here. */
class PrintSessionProvider implements SessionProvider {
  public static inline final ID = "print";
  /** Why the project's print job does not run in a simulation that was built without it. */
  public static inline final SKIPPED = "This print job needs a heated printer, and no machine here has heaters for it. "
    + "The simulation runs without printing.";

  public function new() {}

  public function id():String return ID;

  /** The project's print job player, or null when the project has none. */
  public static function player(members:SessionMembers):Null<PrintProgramPlayer> {
    for (member in members.membersOf(ID)) return member as? PrintProgramPlayer
      ?? throw new Exception("Expected PrintProgramPlayer session member");
    return null;
  }

  /** Why the project's print stopped, or null while it runs or when there is none. */
  public static function failure(members:SessionMembers):Null<String> {
    var print = player(members);
    return print == null ? null : print.failure;
  }

  public function channels(build:SessionBuild, controller:SessionController):Void {}

  public function controllerBuilt(build:SessionBuild, controller:SessionController, robot:AssemblyRobot):Void {
    var document = build.get(AppSessionProviders.DOCUMENT);
    var job = document == null ? null : document.printJob;
    var context = build.context;
    if (document == null || context == null || job == null || robot.heaters == null) return;
    build.claim(controller.robotId, SessionClaimKind.Print);
    build.claim(SessionClaims.CELL, SessionClaimKind.Print);
    build.add(ID, new PrintProgramPlayer(job, robot, build.simulation, context, build.session), SessionOrder.PRINT);
  }

  public function environmentBuilt(build:SessionBuild):Void {}

  /** A print job that no robot took is told: Play would otherwise run a simulation that never prints. */
  public function sessionBuilt(build:SessionBuild):Void {
    var document = build.get(AppSessionProviders.DOCUMENT);
    if (document == null || document.printJob == null || build.membersOf(ID).length > 0) return;
    build.warnings.push(SKIPPED);
  }
}
