package app;

import humankit.sim.HumanWorker;
import humankit.sim.HumanWorkerSignals;
import humankit.sim.HumanWorkforce;
import nativekit.sim.SimObject;
import processkit.session.AssemblyRobot;
import processkit.session.SessionBuild;
import processkit.session.SessionController;
import processkit.session.SessionMembers;
import processkit.session.SessionOrder;
import processkit.session.SessionProvider;

/** Puts the scene's human workers into the session, each running its job among the cell's robots. */
class WorkforceSessionProvider implements SessionProvider {
  public static inline final ID = "workforce";

  public function new() {}

  public function id():String return ID;

  static function workforce(members:SessionMembers):Null<HumanWorkforce> {
    for (member in members.membersOf(ID)) return member as? HumanWorkforce
      ?? throw new Exception("Expected HumanWorkforce session member");
    return null;
  }

  @:borrowed public static function worker(members:SessionMembers, id:String):Null<HumanWorker> {
    var workforce = workforce(members);
    return workforce == null ? null : workforce.worker(id);
  }

  public static function signals(members:SessionMembers, id:String):Null<HumanWorkerSignals> {
    var workforce = workforce(members);
    return workforce == null ? null : workforce.signals(id);
  }

  public static function warnings(members:SessionMembers, id:String):Array<String> {
    var workforce = workforce(members);
    return workforce == null ? [] : workforce.warningsFor(id);
  }

  public static function workerIds(members:SessionMembers):Array<String> {
    var workforce = workforce(members);
    return workforce == null ? [] : workforce.ids();
  }

  public function channels(build:SessionBuild, controller:SessionController):Void {}

  public function controllerBuilt(build:SessionBuild, controller:SessionController, robot:AssemblyRobot):Void {}

  public function environmentBuilt(build:SessionBuild):Void {}

  public function sessionBuilt(build:SessionBuild):Void {
    var scene = build.get(AppSessionProviders.SCENE);
    if (scene == null) throw "Workers need the editor scene";
    var environmentRecords = scene.records();
    environmentRecords.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    var objectsById:Map<String, SimObject> = new Map();
    for (entry in build.objects) objectsById.set(entry.id, entry.object);
    var workforce = HumanWorkforce.build(build.session,
      scene,
      [for (record in scene.records()) if (record.type == "human-worker") {
        var data = record.worker;
        if (data == null) throw 'Worker "${record.id}" has no worker data';
        {
          id: record.id,
          x: record.x,
          y: record.y,
          rotation: record.rotation,
          assetPath: RepositoryFiles.resolve(data.asset),
          job: data.job,
          zones: data.zones
        };
      }],
        new app.editor.WorkerSceneTargets(environmentRecords, scene),
        objectsById,
        build.robotIds,
        build.robotModels,
        build.simulation);
    for (warning in workforce.warnings) build.warnings.push(warning);
    build.add(ID, workforce, SessionOrder.WORKFORCE);
  }
}
