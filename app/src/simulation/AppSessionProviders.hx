package app.simulation;

import app.project.ProjectDocumentSession;
import app.simulation.ApplicationSimulation.SimulationPoseVisual;
import app.ui.EditorScene;
import componentkit.commands.DocumentKindContribution.AttachedDocumentRecord;
import componentkit.commands.MachiningJobExtension.MachiningJobAttachment;
import componentkit.commands.MissionJobExtension.MissionJobAttachment;
import componentkit.commands.PressBrakeJobExtension.PressBrakeJobAttachment;
import componentkit.commands.PrintJobExtension.PrintJobAttachment;
import componentkit.commands.WireCutJobExtension.WireCutJobAttachment;
import humankit.sim.HumanWorkforce.WorkforceWorker;
import humankit.sim.WorkerSceneTargets;
import humankit.sim.WorkforceSessionProvider;
import humankit.sim.WorkforceSessionProvider.WorkforceSessionInput;
import machinekit.process.MissionCellAdapters;
import machinekit.process.SimulatedMobilePower;
import machinekit.process.foam.WireCutProjectSource;
import machinekit.process.foam.WireCutSessionProvider;
import machinekit.process.perception.LaserProfileSessionProvider;
import machinekit.process.pressbrake.PressBrakeSessionProvider;
import nativekit.scene.SceneRenderer;
import nativekit.scene.SceneView;
import processkit.session.MissionSessionProvider;
import processkit.session.SessionBuild;
import processkit.session.SessionKey;
import projectkit.scene.RepositoryFiles;
import toolpathkit.motion.CncSessionProvider;
import toolpathkit.motion.PrintSessionProvider;

private final class AttachedContributorsSlot {
  public final value:Array<AttachedDocumentRecord>;

  public function new(value:Array<AttachedDocumentRecord>) this.value = value;

  public static function wrap(value:Array<AttachedDocumentRecord>):Any return AttachedContributorsSlot(value);
}

/** Populates typed domain `SessionKey`s from the editor scene and document before providers run. */
class AppSessionProviders {
  /** Typed overlay document attachments active on the open project session (e.g. `.job.hxon`). */
  public static final ATTACHED_CONTRIBUTORS = SessionKey<Array<AttachedDocumentRecord>>("app.attachedContributors",
    raw -> (raw as? AttachedContributorsSlot)?.value, AttachedContributorsSlot.wrap);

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
      build.put(ATTACHED_CONTRIBUTORS, document.attachedContributors.copy());
      final cncJob = document.cncJob;
      if (cncJob != null) {
        build.put(CncSessionProvider.JOB, cncJob);
        build.put(CncSessionProvider.RESOLVE_SCENE_ID, document.assemblySceneId);
      } else {
        final machining = document.findAttachedPayload(cap -> cap as? MachiningJobAttachment);
        if (machining != null) {
          build.put(CncSessionProvider.DECLARATIVE_JOB, DeclarativeJobBridge.toCncJob(machining));
          build.put(CncSessionProvider.RESOLVE_SCENE_ID, document.assemblySceneId);
        }
      }
      final printJob = document.printJob;
      if (printJob != null) {
        build.put(PrintSessionProvider.JOB, printJob);
      } else {
        final printAtt = document.findAttachedPayload(cap -> cap as? PrintJobAttachment);
        if (printAtt != null) {
          build.put(PrintSessionProvider.DECLARATIVE_JOB, DeclarativeJobBridge.toPrintJob(printAtt));
        }
      }
      final wireJob = document.wireJob;
      if (wireJob != null) {
        build.put(WireCutSessionProvider.JOB, wireJob);
        build.put(WireCutSessionProvider.PROJECT, (document:WireCutProjectSource));
      } else {
        final wireAtt = document.findAttachedPayload(cap -> cap as? WireCutJobAttachment);
        if (wireAtt != null) {
          build.put(WireCutSessionProvider.DECLARATIVE_JOB, DeclarativeJobBridge.toWireCutJob(wireAtt));
          build.put(WireCutSessionProvider.PROJECT, (document:WireCutProjectSource));
        }
      }
      final missionAtt = document.findAttachedPayload(cap -> cap as? MissionJobAttachment);
      if (missionAtt != null) {
        build.put(MissionSessionProvider.DECLARATIVE_JOB, DeclarativeJobBridge.toMissionJob(missionAtt));
      }
      final pressAtt = document.findAttachedPayload(cap -> cap as? PressBrakeJobAttachment);
      if (pressAtt != null) {
        build.put(PressBrakeSessionProvider.DECLARATIVE_JOB, DeclarativeJobBridge.toPressBrakeJob(pressAtt));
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
