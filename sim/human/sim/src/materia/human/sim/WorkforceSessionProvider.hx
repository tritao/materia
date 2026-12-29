package materia.human.sim;

import materia.human.job.HumanJobTargets;
import materia.human.sim.HumanWorkforce.WorkforceWorker;
import materia.process.session.AssemblyRobot;
import materia.process.session.SessionBuild;
import materia.process.session.SessionController;
import materia.process.session.SessionKey;
import materia.process.session.SessionMembers;
import materia.process.session.SessionOrder;
import materia.process.session.SessionProvider;
import nativekit.sim.SimObject;

/** Host-provided scene, worker definitions, and job targets for `WorkforceSessionProvider`. */
final class WorkforceSessionInput {
  public function new(public final scene:WorkforceScene, public final workers:Array<WorkforceWorker>,
      public final targets:HumanJobTargets) {}
}

/** Puts the scene's human workers into the session, each running its job among the cell's robots. */
class WorkforceSessionProvider implements SessionProvider {
  public static inline final ID = "workforce";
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

  public function channels(build:SessionBuild, controller:SessionController):Void {}

  public function controllerBuilt(build:SessionBuild, controller:SessionController, robot:AssemblyRobot):Void {}

  public function environmentBuilt(build:SessionBuild):Void {}

  public function sessionBuilt(build:SessionBuild):Void {
    final input = build.get(INPUT);
    if (input == null) throw "Workers need the workforce session input";
    final objectsById:Map<String, SimObject> = Map();
    for (entry in build.objects) objectsById.set(entry.id, entry.object);
    final workforce = HumanWorkforce.build(build.session,
      input.scene,
      input.workers,
      input.targets,
      objectsById, {
        ids: build.robotIds,
        models: build.robotModels,
        simulation: build.simulation
      });
    for (warning in workforce.warnings) build.warnings.push(warning);
    build.add(ID, workforce, SessionOrder.WORKFORCE);
  }
}
