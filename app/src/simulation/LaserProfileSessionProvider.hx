package app.simulation;

import processkit.session.MissionPlayer;
import processkit.session.MissionSessionProvider;
import processkit.session.SessionBuild;
import processkit.session.SessionController;
import processkit.session.SessionMembers;
import processkit.session.SessionOrder;
import processkit.session.SessionProvider;
import processkit.session.WeldBeads;

/** Hosts GPU-rendered laser line profilers for cells that declare CAD laser sensors. */
class LaserProfileSessionProvider implements SessionProvider {
  public static inline final ID = "laser-profiles";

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
      robot:processkit.session.AssemblyRobot):Void {}

  public function environmentBuilt(build:SessionBuild):Void {}

  public function sessionBuilt(build:SessionBuild):Void {
    final context = build.context;
    final assembly = build.assembly;
    if (context == null || assembly == null) return;
    final lasers = [for (sensor in context.robotSensors()) if (sensor.kind == "laser") sensor];
    if (lasers.length == 0) return;
    final makeRenderer = build.get(AppSessionProviders.LASER_RENDERER);
    final names = [for (laser in lasers) '"${laser.id}"'].join(", ");
    if (makeRenderer == null) throw 'Laser sensor $names cannot be simulated: it needs a window with GPU rendering';
    final scene = build.get(AppSessionProviders.SCENE);
    final plantPoses = build.get(AppSessionProviders.PLANT_POSES);
    if (scene == null || plantPoses == null)
      throw 'Laser sensor $names cannot be simulated: the simulation has no scene for it to measure';
    final readPlantPoses = plantPoses;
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
    final combinedPoses = () -> {
      final currentBeads = activeBeads;
      currentBeads?.publishGeometry();
      return readPlantPoses();
    };
    final captureRenderer = makeRenderer();
    var host:SimulatedLaserProfiles;
    try host = SimulatedLaserProfiles(assembly,
      build.simulation,
      build.assemblyIndex,
      scene,
      captureRenderer,
      lasers,
      combinedPoses,
      activeMission.trackingRootEstimate)
    catch (error:Exception) {
      captureRenderer.dispose();
      throw error;
    }
    build.put(MissionSessionProvider.LASER_HOST, (host:processkit.session.MissionLaserHost));
    activeMission.setLaserHost(host);
    build.add(ID, host, SessionOrder.LASERS);
  }
}
