package materia.human.ui;

import materia.human.sim.HumanWorkforce.WorkforceWorker;
import materia.human.sim.WorkerObjectData.WorkerObjectDataCodec;
import materia.human.sim.WorkerSceneTargets;
import materia.human.sim.WorkforceScene;
import materia.human.sim.WorkforceSessionProvider;
import materia.human.sim.WorkforceSessionProvider.WorkforceSessionInput;
import materia.process.session.SessionBuild;
import materia.project.scene.RepositoryFiles;
import materia.scene.ChangeSet;
import materia.scene.NodeId;
import materia.scene.Scene;
import materia.sim.runtime.SimulationDomainContributor;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;

private class WorkerScene implements WorkforceScene {
  public function new(final scene:SimulationSceneHost) {}

  public function runtimeContentScene():Scene return scene.runtimeContentScene();

  public function publishRuntimeNodes(nodes:Array<NodeId>, ?changes:ChangeSet):Void scene.publishRuntimeNodes(nodes,
    changes);
}

class HumanSimulationContributor implements SimulationDomainContributor {
  public function new() {}

  public function actorProvider(scene:SimulationSceneHost):Null<String>
    return scene.records().any(record -> record.type == "human-worker") ? WorkforceSessionProvider.ID : null;

  public function showAuthored(scene:SimulationSceneHost, visible:Bool):Void scene.setWorkerVisualsVisible(visible);

  public function prepare(build:SessionBuild, scene:SimulationSceneHost, project:Null<SimulationProjectHost>):Void {
    final adapter = WorkerScene(scene);
    final environmentRecords = scene.records();
    environmentRecords.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    final workers:Array<WorkforceWorker> = [for (record in scene.records()) if (record.type == "human-worker") {
      final data = WorkerObjectDataCodec.read(record);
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
    }];
    build.put(WorkforceSessionProvider.INPUT,
      WorkforceSessionInput(adapter, workers, WorkerSceneTargets(environmentRecords, scene)));
  }
}
