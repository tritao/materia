package app;

import materia.machine.sim.runtime.SimulatedCameras;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.process.session.MissionPerception;
import materia.process.session.MissionPerception.LookSkill;
import materia.robot.streams.CameraImage;
import materia.spatial.Quat;
import std.Int64;
import std.bytes.Bytes;

/** A registered place must control handling orientation independently of physical truth. */
@:access(materia.process.session.MissionHandling)
@:access(materia.process.session.MissionPerception)
class TendingVisionFrameTests {
  public static function run(root:String):Void {
    final cell = MachineTendingProjectTests.openTendingCell(root, "offset-trays");
    defer {
      cell.simulation.dispose();
      cell.session.dispose();
    }
    final mission = materia.process.session.MissionSessionProvider.player(cell.simulation);
    if (mission == null) throw "Vision frame fixture lost its mission";
    MachineTendingProjectTests.checkTendingHandlingOrientations(mission);
    final handling = mission.handling;
    final perception = handling.perception;
    if (perception == null) throw "Vision frame fixture lost its perception";
    final places = [
      for (step in mission.mission.steps)
        if (step.kind == "place" && step.at != null && step.at.occurrence.startsWith("outfeedTray/"))
        step
    ];
    if (places.length != 4) throw "Vision frame fixture needs four deliveries";
    final step = places[0];
    final at = step.at;
    final channel = step.tool;
    if (at == null || channel == null) throw "Vision frame fixture lost its selected place/tool";
    final truth = handling.designFrame(at.occurrence);
    final delta = AssemblyFrame(0.0, 0.0, 0.0, 0.0, 0.0, Math.sin(0.1), Math.cos(0.1));
    final estimated = AssemblyFrames.compose(delta, truth);
    final connector = handling.connectorFrame(at);
    perception.registeredPlaces.set(MissionPerception.key(at), AssemblyFrames.compose(estimated, connector));
    handling.heldToolRotations.set(channel, Quat.identity());
    handling.heldToolYaws.remove(channel);
    // A null roll leaves just the registered carrier and the retained grasp rotation.
    final place:materia.project.SceneArtifact.SceneArtifactMissionStep = {kind: "place", at: at, tool: channel};
    final orientation = handling.orientation(place, channel);
    if (orientation == null) throw "Gripper placement lost its orientation callback";
    final actual = orientation();
    final expected = Quat(estimated.qx, estimated.qy, estimated.qz, estimated.qw);
    ProjectSourceTestSupport.check(actual.angularDistance(expected) < 1e-7,
      "Placement follows registered heading instead of physical truth");
    final physical = Quat(truth.qx, truth.qy, truth.qz, truth.qw);
    ProjectSourceTestSupport.check(actual.angularDistance(physical) > 0.19,
      "The orientation fixture distinguishes registration from truth");
    perception.registeredPlaces.remove(MissionPerception.key(at));
    ProjectSourceTestSupport.check(orientation().angularDistance(physical) < 1e-7,
      "Unregistered placements retain their ordinary carrier heading");
    // Advance the camera clock without running or triggering the mission.
    Present.of(cell.simulation.activeSession()).step();
    final looks = [for (planned in mission.mission.steps) if (planned.kind == "look"
      && planned.look != null) planned.look];
    if (looks.length == 0) throw "Vision frame fixture needs a look";
    checkFrames(perception, looks[0]);
  }

  static function checkFrames(perception:MissionPerception, view:materia.project.SceneArtifact.SceneArtifactLook):Void {
    final runtime = perception.robot.runtime;
    final snapshot = perception.robot.robot.snapshot();
    final model = perception.sensor(view.camera).camera;
    if (model == null || Int64.compare(snapshot.sourceTimestampNs, Int64.ofInt(0)) <= 0)
      throw "Frame pairing fixture needs camera intrinsics and an advanced clock";
    final rgb = CameraImage(model.width, model.height, "rgb8", Bytes.alloc(model.width * model.height * 3));
    final depth = CameraImage(model.width, model.height, "depth32f", Bytes.alloc(model.width * model.height * 4));
    var sequence = Int64.ofInt(0);
    for (id in [SimulatedCameras.COLOR, SimulatedCameras.DEPTH]) {
      final prior = perception.latest(view.camera + "/" + id);
      if (prior != null && Int64.compare(prior.sequence, sequence) > 0) sequence = prior.sequence;
    }
    function publish(id:String, number:Int, stamp:Int64):Void
      runtime.publishSensorFrame(view.camera + "/" + id,
        [],
        Int64.add(sequence, Int64.ofInt(number)),
        stamp,
        snapshot.sourceClockId,
        id == SimulatedCameras.COLOR ? rgb : depth);
    final trigger = perception.trigger;
    perception.trigger = _ -> {};
    try {
      final look = LookSkill(perception, view);
      look.start();
      final earlier = Int64.sub(snapshot.sourceTimestampNs, Int64.ofInt(1));
      publish(SimulatedCameras.COLOR, 1, earlier);
      publish(SimulatedCameras.DEPTH, 1, earlier);
      look.update(snapshot, 0.01);
      ProjectSourceTestSupport.check(look.failure == null,
        "A pending exposure from before this look cannot register at its new mount pose");
      publish(SimulatedCameras.COLOR, 2, snapshot.sourceTimestampNs);
      publish(SimulatedCameras.DEPTH, 3, snapshot.sourceTimestampNs);
      look.update(snapshot, 0.01);
      ProjectSourceTestSupport.check(look.failure == null,
        "Different colour and depth exposure sequences wait for their matching pair");
      publish(SimulatedCameras.COLOR, 3, earlier);
      look.update(snapshot, 0.01);
      ProjectSourceTestSupport.check(look.failure == null,
        "Matching counters with different capture times cannot form one exposure");
      publish(SimulatedCameras.COLOR, 4, snapshot.sourceTimestampNs);
      publish(SimulatedCameras.DEPTH, 4, snapshot.sourceTimestampNs);
      look.update(snapshot, 0.01);
      ProjectSourceTestSupport.check(look.failure != null && look.failure.message.contains("markers"),
        "A fresh matching pair reaches marker registration and reports the deliberately blank image");
    } catch (error:Exception) {
      perception.trigger = trigger;
      throw error;
    }
    perception.trigger = trigger;
  }
}
