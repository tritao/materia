import haxeon.animation.AnimationAsset;
import haxeon.animation.rig.HumanoidRig;
import materia.automation.facility.Facility;
import materia.automation.facility.Lane;
import materia.automation.facility.Rack;
import materia.automation.facility.RackSlot;
import materia.automation.facility.RackSlotPose;
import materia.automation.facility.Station;
import materia.automation.facility.Surface;
import materia.automation.facility.Zone;
import materia.human.HumanBodyProxy;
import materia.human.HumanCharacter;
import materia.human.HumanDescription;
import materia.human.HumanLimb;
import materia.human.HumanTargetBox;
import materia.human.facility.FacilityJobs;
import materia.human.sim.HumanWorker;
import materia.robot.mobile.Footprint;
import materia.robot.navigation.Path;
import materia.spatial.Pose2;
import materia.spatial.Transform3;
import nativekit.scene.Scene;
import nativekit.sim.MotionType;
import nativekit.sim.MujocoSimWorld;
import nativekit.sim.SimObject;
import nativekit.sim.SimSession;
import nativekit.sim.SimShape;

/** Where the station stands and the lane between rack and station, and how high the surfaces are. */
typedef FacilityLayout = {
  /** The table's floor position; the rack stands at (0.9, -0.2). The station is where the worker stands at it. */
  var station:Array<Float>;
  /** Floor points the lane passes through between rack and station, in order. */
  var via:Array<Array<Float>>;
  /** Height of the rack's and station's tops, in metres. */
  var surface:Float;
}

/** A facility fetch-and-deliver job built from a Facility, run on a bare session. */
class FacilityScenario {

  function new(public final session:SimSession,
      final world:MujocoSimWorld,
      public final worker:HumanWorker,
      public final part:SimObject,
      public final placePoint:Array<Float>,
      public final surfaces:Array<HumanTargetBox>) {}

  public function limb():HumanLimb return ArmR;

  /** `describe` says how the job learns what the worker stands at and picks up. */
  public static function build(layout:FacilityLayout, describe:FacilityDescription = Modelled):FacilityScenario {
    final asset = AnimationAsset.load("../../../anim/assets/quaternius/worker-ual.glb");
    final scene = Scene.create();
    final world = MujocoSimWorld.create(scene, {timestep: 1.0 / 60.0, physicsSubsteps: 4, gravity: [0.0, 0.0, -9.81]});
    final session = SimSession(scene, world.nativeHandle());
    final human = HumanCharacter(scene, asset, HumanoidRig.detect(asset), null, "facility worker");
    human.advance(0.0);
    final proxy = HumanBodyProxy.standard(human.pose, HumanDescription.measure(human.pose, human.height()));
    final worker = HumanWorker(session, human, proxy, Transform3(0, 0, 0));
    final surface = layout.surface;
    final station = layout.station;
    final slotPoint = [0.9, -0.2, surface + 0.09];
    final placePoint = [station[0], station[1], surface + 0.04];
    // A facility station is where a worker stands at the table, not the table itself: short of it along
    // the lane's last leg, where the worker steps back to once the part is down.
    final last = layout.via.length == 0 ? [0.9, -0.2] : layout.via[layout.via.length - 1];
    final leg = [station[0] - last[0], station[1] - last[1]];
    final legLength = Math.sqrt(leg[0] * leg[0] + leg[1] * leg[1]);
    final stand = [station[0] - 0.65 * leg[0] / legLength, station[1] - 0.65 * leg[1] / legLength];
    final modelled = describe == Modelled;
    final facility = Facility("sweep", "Sweep");
    facility.addZone(Zone("floor", "Floor", "map", Footprint.rectangle(12, 12)));
    final rack = Rack("rack",
      "Rack",
      "floor",
      "map",
      Pose2(0.9, -0.2),
      [RackSlot("part", RackSlotPose(0, 0, slotPoint[2]), modelled ? [0.04, 0.04, 0.04] : null)],
      modelled ? Surface(0.2, 0.2, surface) : null);
    // The table lies 0.65 m ahead of where the worker stands, along the lane's last leg.
    final facing = Math.atan2(leg[1], leg[0]);
    final table = Station("table",
      "Table",
      "floor",
      "map",
      Pose2(stand[0], stand[1], facing),
      modelled ? Surface(0.2, 0.2, surface, 0.65) : null);
    facility.addRack(rack);
    facility.addStation(table);
    final lane = [rack.pose];
    for (point in layout.via) lane.push(Pose2(point[0], point[1]));
    lane.push(table.pose);
    facility.addLane(Lane("carry", "rack", "table", Path(lane, "map"), 1, 1));
    final part = session.createObject(MotionType.Dynamic,
      SimShape.box(0.04, 0.04, 0.04),
      Transform3(0.9, -0.2, surface + 0.04),
      0.1);
    session.createObject(MotionType.Static, SimShape.box(0.2, 0.2, 0.05), Transform3(0.9, -0.2, surface - 0.05));
    session.createObject(MotionType.Static,
      SimShape.box(0.2, 0.2, 0.05),
      Transform3(station[0], station[1], surface - 0.05));
    session.createObject(MotionType.Static, SimShape.box(6, 6, 0.1), Transform3(0, 0, -0.05));
    final surfaces:Array<HumanTargetBox> = [
      {center: [0.9, -0.2, surface - 0.05], halfExtents: [0.2, 0.2, 0.05], yaw: 0.0},
      {center: [station[0], station[1], surface - 0.05], halfExtents: [0.2, 0.2, 0.05], yaw: 0.0}
    ];
    final partBox:HumanTargetBox = {center: slotPoint, halfExtents: [0.04, 0.04, 0.04], yaw: 0.0};
    final fetch = FacilityJobs.fetch(facility, "rack", "part");
    // A facility that describes its surface and item lets the job find where to set the part down itself.
    final job = if (describe == Explicit) fetch.deliver("table",
      placePoint, surfaces[0], surfaces[1],
      partBox) else if (describe == Modelled) fetch.deliver("table") else fetch.deliver("table",
      placePoint);
    final actions = job.orderedActions();
    worker.bindPick(cast(actions[1], materia.human.action.Pick), part, slotPoint);
    worker.bindPlace(cast(actions[4], materia.human.action.Place), part, slotPoint);
    worker.run(job);
    return FacilityScenario(session, world, worker, part, placePoint, surfaces);
  }

  /** Feeds the worker and runs one tick; returns where the part is afterwards. */
  public function tick():Array<Float> {
    worker.advance();
    session.step();
    final captured = session.capture();
    final pose = captured.objectPose(part);
    captured.dispose();
    return [pose.x, pose.y, pose.z];
  }
}
