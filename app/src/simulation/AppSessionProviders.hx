package app.simulation;

import app.editor.machine.WorkerSceneTargets;
import app.project.ProjectDocumentSession;
import app.simulation.ApplicationSimulation.SimulationPoseVisual;
import app.ui.EditorScene;
import humankit.sim.HumanWorkforce.WorkforceWorker;
import humankit.sim.WorkforceSessionProvider;
import humankit.sim.WorkforceSessionProvider.WorkforceSessionInput;
import machinekit.process.MissionCellAdapters;
import machinekit.process.SimulatedMobilePower;
import machinekit.process.foam.WireCutProjectSource;
import machinekit.process.foam.WireCutSessionProvider;
import machinekit.process.perception.LaserProfileSessionProvider;
import nativekit.scene.SceneRenderer;
import nativekit.scene.SceneView;
import processkit.session.MissionSessionProvider;
import processkit.session.SessionBuild;
import projectkit.scene.RepositoryFiles;
import toolpathkit.motion.CncSessionProvider;
import toolpathkit.motion.PrintSessionProvider;

/** Populates typed domain `SessionKey`s from the editor scene and document before providers run. */
class AppSessionProviders {
  /** Shares what the application supplies to its domain session providers before they are asked. */
  public static function prepare(build:SessionBuild,
      scene:EditorScene,
      document:Null<ProjectDocumentSession>,
      escaping ?laserRendererFactory:() -> SceneRenderer,
      escaping ?plantPoses:() -> Array<SimulationPoseVisual>):Void {
    final environmentRecords = scene.records();
    environmentRecords.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    final workers:Array<WorkforceWorker> = [for (record in scene.records()) if (record.type == "human-worker") {
      final data = record.worker;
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
      final cncJob = document.cncJob;
      if (cncJob != null) {
        build.put(CncSessionProvider.JOB, cncJob);
        build.put(CncSessionProvider.RESOLVE_SCENE_ID, document.assemblySceneId);
      }
      final printJob = document.printJob;
      if (printJob != null) build.put(PrintSessionProvider.JOB, printJob);
      final wireJob = document.wireJob;
      if (wireJob != null) {
        build.put(WireCutSessionProvider.JOB, wireJob);
        build.put(WireCutSessionProvider.PROJECT, (document:WireCutProjectSource));
      }
    }

    if (laserRendererFactory != null) build.put(LaserProfileSessionProvider.RENDERER, laserRendererFactory);
    if (plantPoses != null) {
      final readPlantPoses = plantPoses;
      build.put(LaserProfileSessionProvider.CAPTURE, (source, now, renderer, cameraWorld, context) -> {
        final plant = readPlantPoses();
        scene.prepareFrame();
        final view = scene.configureRenderView(SceneView(), source.sensor.viewProjection(cameraWorld), plant);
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
