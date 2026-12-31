package materia.machine.sim.runtime;

import materia.component.extensions.DocumentKindContribution.AttachedDocumentRecord;
import materia.component.extensions.ExtensionCapability;
import materia.machine.process.MissionCellAdapters;
import materia.machine.process.SimulatedMobilePower;
import materia.machine.process.perception.LaserProfileSessionProvider;
import materia.process.session.MissionCellServices.ContactSequenceFactory;
import materia.process.session.MissionSessionProvider;
import materia.process.session.RobotSessionBuild;
import materia.scene.SceneRenderer;
import materia.scene.SceneView;
import materia.sim.runtime.SessionBuild;
import materia.sim.runtime.SessionKey;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.sim.runtime.SimulationPoseVisual;

private final class AttachedContributorsSlot {
  public final value:Array<AttachedDocumentRecord>;

  public function new(value:Array<AttachedDocumentRecord>) this.value = value;

  public static function wrap(value:Array<AttachedDocumentRecord>):Any return AttachedContributorsSlot(value);
}

private final class ContactSequenceSlot {
  public final value:ContactSequenceFactory;

  public function new(escaping value:ContactSequenceFactory) this.value = value;

  public static function wrap(escaping value:ContactSequenceFactory):Any return ContactSequenceSlot(value);
}

/** Populates typed domain `SessionKey`s from the host scene and project before providers run. */
class RuntimeSessionProviders {
  /** Typed overlay document attachments active on the open project session (e.g. `.job.hxon`). */
  public static final ATTACHED_CONTRIBUTORS =
    SessionKey<Array<AttachedDocumentRecord>>("materia.machine.sim.runtime.attachedContributors",
    raw -> (raw as? AttachedContributorsSlot)?.value, AttachedContributorsSlot.wrap);

  /** The CAD contact selection a domain contributor installs for missions that find their work. */
  public static final CONTACT_SEQUENCE =
    SessionKey<ContactSequenceFactory>("materia.machine.sim.runtime.contactSequence",
    raw -> (raw as? ContactSequenceSlot)?.value, ContactSequenceSlot.wrap);

  /** The first runtime capability attached to `document` that `extract` accepts. */
  public static function attachment<T>(document:SimulationProjectHost,
      extract:(ExtensionCapability) -> Null<T>):Null<T> {
    for (record in document.attachedContributorRecords()) {
      final payload = record.payload;
      final matched = payload == null ? null : extract(payload);
      if (matched != null) return matched;
    }
    return null;
  }

  /** Shares what the host supplies to its domain session providers before they are asked. */
  public static function prepare(build:SessionBuild,
      scene:SimulationSceneHost,
      document:Null<SimulationProjectHost>,
      escaping ?laserRendererFactory:() -> SceneRenderer,
      escaping ?plantPoses:() -> Array<SimulationPoseVisual>):Void {
    final robots = RobotSessionBuild.of(build);
    if (document != null) {
      build.put(ATTACHED_CONTRIBUTORS, document.attachedContributorRecords().copy());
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
    build.put(MissionSessionProvider.SERVICES, MissionCellAdapters.services(build.get(CONTACT_SEQUENCE)));
    build.put(MissionSessionProvider.POWER,
      (energy, mobileBase, robot, robotIndex, welder) -> SimulatedMobilePower(energy,
      mobileBase,
      robot,
      robots.simulation,
      robotIndex,
      build.timestep,
      welder));
  }
}
