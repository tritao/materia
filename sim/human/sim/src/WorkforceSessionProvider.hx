package materia.human.sim;

import materia.human.job.HumanJobTargets;
import materia.human.sim.HumanWorkforce.WorkforceWorker;
import materia.sim.SimObject;
import materia.sim.runtime.DynamicObstacles;
import materia.sim.runtime.SessionBuild;
import materia.sim.runtime.SessionKey;
import materia.sim.runtime.SessionMembers;
import materia.sim.runtime.SessionProvider;
import materia.sim.runtime.SessionSlot;
import materia.sim.runtime.SessionSlot.SessionClearPhase;
import materia.sim.runtime.SessionSlot.SessionReplacePhase;

/** Host-provided scene, worker definitions, and job targets for `WorkforceSessionProvider`. */
final class WorkforceSessionInput {
  public function new(public final scene:WorkforceScene, public final workers:Array<WorkforceWorker>,
      public final targets:HumanJobTargets) {}
}

/** Puts the scene's human workers into the session, each running its job among the cell's robots. */
class WorkforceSessionProvider implements SessionProvider {
  public static inline final ID = "workforce";
  /** Workers act after every machine of the tick, and leave first when the session is cleared. */
  public static final SLOT = SessionSlot(18, SessionReplacePhase.AfterVisuals, SessionClearPhase.AfterParticipants, 0,
    true);
  /** Scene, workers, and job targets supplied by the host before `sessionBuilt`. */
  public static final INPUT = SessionKey<WorkforceSessionInput>("workforce.input",
    raw -> raw as? WorkforceSessionInput);

  public function new() {}

  public function id():String return ID;

  static function workforce(members:SessionMembers):Null<HumanWorkforce> {
    for (member in members.membersOf(ID)) {
      return member as? HumanWorkforce
        ?? throw Exception("Expected HumanWorkforce session member");
    }
    return null;
  }

  @:borrowed public static function worker(members:SessionMembers, id:String):Null<HumanWorker> {
    final workforce = workforce(members);
    return workforce?.worker(id);
  }

  public static function signals(members:SessionMembers, id:String):Null<HumanWorkerSignals> {
    final workforce = workforce(members);
    return workforce?.signals(id);
  }

  public static function warnings(members:SessionMembers, id:String):Array<String> {
    final workforce = workforce(members);
    return workforce?.warningsFor(id) ?? [];
  }

  public static function workerIds(members:SessionMembers):Array<String> {
    final workforce = workforce(members);
    return workforce?.ids() ?? [];
  }

  public function environmentBuilt(build:SessionBuild):Void {}

  public function sessionBuilt(build:SessionBuild):Void {
    // Absent in a cell without machines: the workers then have nothing to stay clear of.
    final source = build.get(DynamicObstacles.KEY);
    final input = build.get(INPUT);
    if (input == null) throw "Workers need the workforce session input";
    final objectsById:Map<String, SimObject> = Map();
    for (entry in build.objects) objectsById.set(entry.id, entry.object);
    final workforce = HumanWorkforce.build(build.session,
      input.scene,
      input.workers,
      input.targets,
      objectsById,
      source == null ? [] : source.obstacles());
    for (warning in workforce.warnings) build.warnings.push(warning);
    build.add(ID, workforce, SLOT);
  }
}
