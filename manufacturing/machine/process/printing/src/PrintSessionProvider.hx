package materia.machine.process.printing;

import materia.machine.process.printing.DeclarativePrintPlayer.DeclarativePrintJob;
import materia.process.session.AssemblyRobot;
import materia.process.session.ProcessClaims;
import materia.process.session.ProcessSessionOrder;
import materia.process.session.RobotSessionBuild;
import materia.process.session.RobotSessionProvider;
import materia.sim.runtime.SessionBuild;
import materia.sim.runtime.SessionClaim.SessionClaims;
import materia.sim.runtime.SessionController;
import materia.sim.runtime.SessionKey;
import materia.sim.runtime.SessionMembers;
import materia.toolpath.printing.ScenePrinting.SceneArtifactPrinting;

private final class PrintJobSlot {
  public final value:SceneArtifactPrinting;

  public function new(value:SceneArtifactPrinting) this.value = value;

  public static function wrap(value:SceneArtifactPrinting):Any return PrintJobSlot(value);
}

private final class DeclarativePrintJobSlot {
  public final value:DeclarativePrintJob;

  public function new(value:DeclarativePrintJob) this.value = value;

  public static function wrap(value:DeclarativePrintJob):Any return DeclarativePrintJobSlot(value);
}

/** Runs the project's generated or declarative print job on the simulated printer. */
class PrintSessionProvider implements RobotSessionProvider {
  public static inline final ID = "print";
  public static inline final DECLARATIVE_ID = "print-declarative";
  /** Print job supplied by the host document, when the project has one. */
  public static final JOB = SessionKey<SceneArtifactPrinting>("print.job",
    raw -> (raw as? PrintJobSlot)?.value, PrintJobSlot.wrap);
  /** Declarative `printJob` overlay supplied by an attached `.job.hxon` document. */
  public static final DECLARATIVE_JOB = SessionKey<DeclarativePrintJob>("print.declarativeJob",
    raw -> (raw as? DeclarativePrintJobSlot)?.value, DeclarativePrintJobSlot.wrap);
  /** Why the project's print job does not run in a simulation that was built without it. */
  public static inline final SKIPPED = "This print job needs a heated printer, and no machine here has heaters for it. "
    + "The simulation runs without printing.";

  public function new() {}

  public function id():String return ID;

  /** The project's print job player, or null when the project has none. */
  public static function player(members:SessionMembers):Null<PrintProgramPlayer> {
    for (member in members.membersOf(ID)) {
      return member as? PrintProgramPlayer
        ?? throw Exception("Expected PrintProgramPlayer session member");
    }
    return null;
  }

  /** The project's declarative print job player, or null when none is active. */
  public static function declarativePlayer(members:SessionMembers):Null<DeclarativePrintPlayer> {
    for (member in members.membersOf(DECLARATIVE_ID)) {
      return member as? DeclarativePrintPlayer
        ?? throw Exception("Expected DeclarativePrintPlayer session member");
    }
    return null;
  }

  /** Why the project's print stopped, or null while it runs or when there is none. */
  public static function failure(members:SessionMembers):Null<String> {
    final print = player(members);
    if (print != null) return print.failure;
    return declarativePlayer(members)?.failure;
  }

  public function channels(build:SessionBuild, controller:SessionController):Void {}

  public function controllerBuilt(build:SessionBuild, controller:SessionController, robot:AssemblyRobot):Void {
    final robots = RobotSessionBuild.of(build);
    final job = build.get(JOB);
    final context = build.context;
    if (context != null && job != null && robot.heaters != null) {
      build.claim(controller.robotId, ProcessClaims.PRINT);
      build.claim(SessionClaims.CELL, ProcessClaims.PRINT);
      build.add(ID, PrintProgramPlayer(job, robot, robots.simulation, context, build.session),
        ProcessSessionOrder.PRINT);
      return;
    }
    final declarative = build.get(DECLARATIVE_JOB);
    if (declarative != null && build.membersOf(DECLARATIVE_ID).length == 0) {
      build.claim(controller.robotId, ProcessClaims.PRINT);
      build.claim(SessionClaims.CELL, ProcessClaims.PRINT);
      build.add(DECLARATIVE_ID, DeclarativePrintPlayer(declarative, robot, build.session), ProcessSessionOrder.PRINT);
    }
  }

  public function environmentBuilt(build:SessionBuild):Void {}

  /** A print job that no robot took is told: Play would otherwise run a simulation that never prints. */
  public function sessionBuilt(build:SessionBuild):Void {
    if (build.get(JOB) == null || build.membersOf(ID).length > 0 || build.membersOf(DECLARATIVE_ID).length > 0) return;
    build.warnings.push(SKIPPED);
  }
}
