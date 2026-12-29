package materia.machine.process.perception;

import materia.machine.process.perception.SimulatedLaserProfiles.LaserFrameCapture;
import materia.process.session.AssemblyRobot;
import materia.process.session.MissionLaserHost;
import materia.process.session.MissionPlayer;
import materia.process.session.MissionSessionProvider;
import materia.process.session.SessionBuild;
import materia.process.session.SessionController;
import materia.process.session.SessionKey;
import materia.process.session.SessionMembers;
import materia.process.session.SessionOrder;
import materia.process.session.SessionProvider;
import materia.process.session.WeldBeads;
import nativekit.scene.SceneRenderer;

private final class LaserRendererSlot {
  public final value:() -> SceneRenderer;

  public function new(escaping value:() -> SceneRenderer) this.value = value;

  public static function wrap(escaping value:() -> SceneRenderer):Any return LaserRendererSlot(value);
}

private final class LaserCaptureSlot {
  public final value:LaserFrameCapture;

  public function new(escaping value:LaserFrameCapture) this.value = value;

  public static function wrap(escaping value:LaserFrameCapture):Any return LaserCaptureSlot(value);
}

/** Hosts GPU-rendered laser line profilers for cells that declare CAD laser sensors. */
class LaserProfileSessionProvider implements SessionProvider {
  public static inline final ID = "laser-profiles";
  /** Factory for a scene depth renderer bound to the host's GPU device. */
  public static final RENDERER = SessionKey<() -> SceneRenderer>("laser.renderer",
    raw -> (raw as? LaserRendererSlot)?.value, LaserRendererSlot.wrap);
  /** Host callback capturing one depth frame of the scene with live simulation poses. */
  public static final CAPTURE = SessionKey<LaserFrameCapture>("laser.capture",
    raw -> (raw as? LaserCaptureSlot)?.value, LaserCaptureSlot.wrap);

  public function new() {}

  public function id():String return ID;

  /** The cell's rendered laser profiler host, or null when the project mounts no laser sensor. */
  public static function host(members:SessionMembers):Null<SimulatedLaserProfiles> {
    for (member in members.membersOf(ID)) {
      return member as? SimulatedLaserProfiles
        ?? throw Exception("Expected SimulatedLaserProfiles session member");
    }
    return null;
  }

  public function channels(build:SessionBuild, controller:SessionController):Void {}

  public function controllerBuilt(build:SessionBuild,
      controller:SessionController,
      robot:AssemblyRobot):Void {}

  public function environmentBuilt(build:SessionBuild):Void {}

  public function sessionBuilt(build:SessionBuild):Void {
    final context = build.context;
    final assembly = build.assembly;
    if (context == null || assembly == null) return;
    final lasers = [for (sensor in context.robotSensors()) if (sensor.kind == "laser") sensor];
    if (lasers.length == 0) return;
    final makeRenderer = build.get(RENDERER);
    final names = [for (laser in lasers) '"${laser.id}"'].join(", ");
    if (makeRenderer == null) throw 'Laser sensor $names cannot be simulated: it needs a window with GPU rendering';
    final captureScene = build.get(CAPTURE);
    if (captureScene == null)
      throw 'Laser sensor $names cannot be simulated: the simulation has no scene for it to measure';
    final missions = [for (member in build.membersOf(MissionSessionProvider.ID)) member as? MissionPlayer
      ?? throw Exception("Expected MissionPlayer session member")];
    if (missions.length != 1) {
      throw 'Laser sensor $names cannot be simulated: the project must have exactly one mission, '
        + 'which locates the robot, but it has ${missions.length}';
    }
    final activeMission = missions[0];
    var beads:Null<WeldBeads> = null;
    for (member in build.membersOf(MissionSessionProvider.BEADS_ID))
      beads = member as? WeldBeads ?? throw Exception("Expected WeldBeads session member");
    final activeBeads = beads;
    final captureWithBeads:LaserFrameCapture = (source, now, renderer, cameraWorld, frameContext) -> {
      final currentBeads = activeBeads;
      currentBeads?.publishGeometry();
      captureScene(source, now, renderer, cameraWorld, frameContext);
    };
    final captureRenderer = makeRenderer();
    var host:SimulatedLaserProfiles;
    try host = SimulatedLaserProfiles(assembly,
      build.simulation,
      build.assemblyIndex,
      captureRenderer,
      lasers,
      captureWithBeads,
      activeMission.trackingRootEstimate)
    catch (error:Exception) {
      captureRenderer.dispose();
      throw error;
    }
    build.put(MissionSessionProvider.LASER_HOST, (host:MissionLaserHost));
    activeMission.setLaserHost(host);
    build.add(ID, host, SessionOrder.LASERS);
  }
}
