package materia.sim.runtime;

import materia.component.extensions.DocumentKindContribution.AttachedDocumentRecord;
import materia.machine.process.MissionCellAdapters;
import materia.machine.process.SimulatedMobilePower;
import materia.machine.process.perception.LaserProfileSessionProvider;
import materia.human.sim.HumanWorkforce.WorkforceWorker;
import materia.human.sim.WorkerObjectData.WorkerObjectDataCodec;
import materia.human.sim.WorkerSceneTargets;
import materia.human.sim.WorkforceSessionProvider;
import materia.human.sim.WorkforceSessionProvider.WorkforceSessionInput;
import materia.process.session.MissionSessionProvider;
import materia.process.session.SessionBuild;
import materia.process.session.SessionKey;
import materia.sim.runtime.RuntimePresentationSnapshot.SimulationPoseVisual;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.scene.SceneRenderer;
import materia.scene.SceneView;
import materia.project.scene.RepositoryFiles;

private final class AttachedContributorsSlot {
  public final value:Array<AttachedDocumentRecord>;

  public function new(value:Array<AttachedDocumentRecord>) this.value = value;

  public static function wrap(value:Array<AttachedDocumentRecord>):Any return AttachedContributorsSlot(value);
}

/** Populates typed domain `SessionKey`s from the host scene and project before providers run. */
class RuntimeSessionProviders {
  /** Typed overlay document attachments active on the open project session (e.g. `.job.hxon`). */
  public static final ATTACHED_CONTRIBUTORS =
    SessionKey<Array<AttachedDocumentRecord>>("materia.sim.runtime.attachedContributors",
    raw -> (raw as? AttachedContributorsSlot)?.value, AttachedContributorsSlot.wrap);

  /** Shares what the host supplies to its domain session providers before they are asked. */
  public static function prepare(build:SessionBuild,
      scene:SimulationSceneHost,
      document:Null<SimulationProjectHost>,
      escaping ?laserRendererFactory:() -> SceneRenderer,
      escaping ?plantPoses:() -> Array<SimulationPoseVisual>):Void {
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
      WorkforceSessionInput(scene, workers, WorkerSceneTargets(environmentRecords, scene)));

    if (document != null) {
      build.put(ATTACHED_CONTRIBUTORS, document.attachedContributorRecords().copy());
      DeclarativeJobBridge.populate(build, document);
    }

    if (laserRendererFactory != null) build.put(LaserProfileSessionProvider.RENDERER, laserRendererFactory);
    if (plantPoses != null) {
      final readPlantPoses = plantPoses;
      build.put(LaserProfileSessionProvider.CAPTURE, (source, now, renderer, cameraWorld, context) -> {
        final plant = readPlantPoses();
        scene.prepareFrame();
        final view = scene.configurePosedView(SceneView(), source.sensor.viewProjection(cameraWorld), plant);
        source.capture(now, renderer, scene.renderSnapshot(), cameraWorld, view, context);
      });
    }
    build.put(MissionSessionProvider.SERVICES, MissionCellAdapters.services);
    build.put(MissionSessionProvider.POWER,
      (energy, mobileBase, robot, robotIndex, welder) -> SimulatedMobilePower(energy,
      mobileBase,
      robot,
      build.simulation,
      robotIndex,
      build.timestep,
      welder));
  }
}
